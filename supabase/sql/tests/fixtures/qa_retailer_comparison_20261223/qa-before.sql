-- apply_closet_comparison_group(p_closet_item_id uuid, p_requested_group_code text, p_explicit boolean)
CREATE OR REPLACE FUNCTION fitmatch_vnext.apply_closet_comparison_group(p_closet_item_id uuid, p_requested_group_code text, p_explicit boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  caller_id uuid:=auth.uid();
  item_row fitmatch_vnext.closet_items%rowtype;
  suggested jsonb;
  chosen_code text;
  chosen_source text;
begin
  if caller_id is null then raise exception 'Authentication required'; end if;
  select * into item_row
  from fitmatch_vnext.closet_items ci
  where ci.id=p_closet_item_id
    and ci.user_id=caller_id
    and ci.deleted_at is null;
  if not found then raise exception 'Closet item is missing or not owned'; end if;

  if p_explicit and p_requested_group_code is not null
     and p_requested_group_code not in ('A','B','C','D','E','F','G') then
    raise exception 'Unsupported comparison group';
  end if;

  if p_explicit and p_requested_group_code is not null then
    chosen_code:=p_requested_group_code;
    chosen_source:='USER_SELECTED';
  elsif not p_explicit and item_row.comparison_group_source='USER_SELECTED' then
    return jsonb_build_object(
      'group_code',item_row.comparison_group_code,
      'display_name',(select display_name
        from fitmatch_catalog.comparison_groups
        where group_code=item_row.comparison_group_code),
      'source',item_row.comparison_group_source,
      'policy_version',item_row.comparison_group_policy_version
    );
  else
    suggested:=fitmatch_vnext.product_comparison_group(item_row.product_id);
    chosen_code:=suggested->>'group_code';
    chosen_source:=case when chosen_code is null
      then null else suggested->>'mapping_source' end;
  end if;

  update fitmatch_vnext.closet_items
  set comparison_group_code=chosen_code,
      comparison_group_source=chosen_source,
      comparison_group_policy_version=case when chosen_code is null then null
        else case when chosen_source='AI_RAW_EVIDENCE' then 'fitmatch-raw-ai-v3' else 'retailer-comparison-groups-v3-seven-20260911' end end,
      updated_at=now()
  where id=item_row.id and user_id=caller_id;

  return jsonb_build_object(
    'group_code',chosen_code,
    'display_name',(select display_name
      from fitmatch_catalog.comparison_groups
      where group_code=chosen_code),
    'source',chosen_source,
    'policy_version',case when chosen_code is null then null
      else case when chosen_source='AI_RAW_EVIDENCE' then 'fitmatch-raw-ai-v3' else 'retailer-comparison-groups-v3-seven-20260911' end end
  );
end
$function$;

-- begin_comparison(p_request jsonb)
CREATE OR REPLACE FUNCTION fitmatch_vnext.begin_comparison(p_request jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  caller_id uuid := auth.uid();
  requested_code text := nullif(upper(btrim(
    p_request->>'requested_comparison_group_code'
  )), '');
  client_id uuid;
  ref_id uuid;
  target_id uuid;
  target_variant uuid;
  authorization_size uuid;
  manual_explicit boolean;
  request_hash text;
  existing fitmatch_vnext.comparisons%rowtype;
  ref fitmatch_vnext.closet_items%rowtype;
  reference_product fitmatch_vnext.products%rowtype;
  target fitmatch_vnext.products%rowtype;
  context_value jsonb;
  effective_value jsonb;
  candidate_authority jsonb;
  candidates jsonb;
  authz jsonb;
  authorized_ids uuid[];
  authorized_ids_sorted uuid[];
  client_candidate_ids uuid[];
  client_candidate_ids_sorted uuid[];
  comparison_id uuid;
  policy_data jsonb;
  reference_data jsonb;
  target_data jsonb;
begin
  if requested_code is null then
    return fitmatch_vnext.begin_comparison_legacy_20260914(p_request);
  end if;
  if caller_id is null then raise exception 'Authentication required'; end if;
  if p_request is null or jsonb_typeof(p_request) <> 'object' then
    raise exception 'Request must be a JSON object';
  end if;
  if requested_code not in ('A','B','C','D','E','F','G') then
    raise exception 'Invalid requested comparison group';
  end if;
  if p_request ?| array[
    'garment_type_code','audience_code','category_code','sleeve_length_code',
    'lower_length_code','body_length_code','comparison_policy_code','override_id'
  ] then
    raise exception 'Raw classification authority is not accepted at begin';
  end if;

  client_id := (p_request->>'client_comparison_id')::uuid;
  ref_id := (p_request->>'reference_closet_item_id')::uuid;
  target_id := (p_request->>'target_product_id')::uuid;
  target_variant := (p_request->>'target_variant_id')::uuid;
  authorization_size := nullif(
    btrim(p_request->>'authorization_product_size_id'), ''
  )::uuid;
  manual_explicit := coalesce((p_request->>'manual_explicit')::boolean, false);
  if client_id is null or ref_id is null or target_id is null
     or target_variant is null then
    raise exception 'Comparison identity, reference, target, and variant are required';
  end if;

  request_hash := encode(extensions.digest(p_request::text, 'sha256'), 'hex');
  perform pg_advisory_xact_lock(hashtextextended(
    caller_id::text || ':' || client_id::text, 0
  ));
  select * into existing from fitmatch_vnext.comparisons
  where user_id = caller_id and client_comparison_id = client_id for update;
  if found then
    if existing.request_payload_hash is distinct from request_hash then
      raise exception 'Idempotency conflict for client_comparison_id';
    end if;
    return jsonb_build_object(
      'comparison_id', existing.id, 'created', false, 'idempotent', true,
      'result_status', existing.result_status,
      'authorized_candidate_product_size_ids',
        existing.target_snapshot->'authorized_candidate_product_size_ids'
    );
  end if;

  select * into ref from fitmatch_vnext.closet_items
  where id = ref_id and user_id = caller_id and deleted_at is null;
  if not found then raise exception 'Reference is missing or not owned'; end if;
  if ref.product_id is not null then
    select * into reference_product from fitmatch_vnext.products
    where id = ref.product_id;
  end if;
  select * into target from fitmatch_vnext.products where id = target_id;
  if not found then raise exception 'Target product not found'; end if;

  context_value := fitmatch_vnext.comparison_target_context(
    target.id, target_variant, requested_code
  );
  effective_value := context_value->'effective_classification';
  if nullif(p_request->>'effective_authority_fingerprint', '')
     is distinct from effective_value->>'effective_authority_fingerprint' then
    raise exception 'Stale requested comparison group authority fingerprint';
  end if;
  if context_value->'target_comparison_group'->>'group_code'
     is distinct from requested_code then
    raise exception 'Requested comparison group authority mismatch';
  end if;

  candidate_authority := fitmatch_vnext.eligible_candidate_sizes(
    ref_id, target_id, target_variant, manual_explicit, requested_code
  );
  if not coalesce((candidate_authority->>'allowed')::boolean, false) then
    raise exception 'Comparison has no eligible candidate sizes: %',
      candidate_authority->>'reason';
  end if;
  if nullif(p_request->>'candidate_authority_fingerprint', '')
     is distinct from candidate_authority->>'candidate_authority_fingerprint' then
    raise exception 'Stale candidate authority fingerprint';
  end if;
  if candidate_authority->'target_comparison_group'->>'group_code'
     is distinct from requested_code then
    raise exception 'Candidate authority comparison group mismatch';
  end if;
  candidates := candidate_authority->'candidates';
  select coalesce(array_agg(value::uuid order by ordinal), '{}'::uuid[])
    into authorized_ids
  from jsonb_array_elements_text(
    candidate_authority->'authorized_candidate_product_size_ids'
  ) with ordinality item(value, ordinal);
  select coalesce(array_agg(id order by id), '{}'::uuid[])
    into authorized_ids_sorted from unnest(authorized_ids) id;
  if cardinality(authorized_ids) = 0 then
    raise exception 'Candidate authority returned an empty set';
  end if;
  if p_request ? 'candidate_product_size_ids' then
    select coalesce(array_agg(value::uuid order by ordinal), '{}'::uuid[])
      into client_candidate_ids
    from jsonb_array_elements_text(p_request->'candidate_product_size_ids')
      with ordinality item(value, ordinal);
    select coalesce(array_agg(id order by id), '{}'::uuid[])
      into client_candidate_ids_sorted from unnest(client_candidate_ids) id;
    if client_candidate_ids_sorted is distinct from authorized_ids_sorted then
      raise exception 'Client candidate sizes do not equal the DB-authorized set';
    end if;
  end if;
  if authorization_size is null then
    authorization_size := authorized_ids[1];
  elsif not authorization_size = any(authorized_ids) then
    raise exception 'authorization_product_size_id is not DB-authorized';
  end if;
  select candidate->'authorization' into authz
  from jsonb_array_elements(candidates) candidate
  where (candidate->>'product_size_id')::uuid = authorization_size limit 1;
  if authz is null or not coalesce((authz->>'allowed')::boolean, false) then
    raise exception 'Selected authorization is invalid';
  end if;

  reference_data := jsonb_build_object(
    'closet_item_id', ref.id,
    'source_code', reference_product.source_code,
    'source_product_key', reference_product.source_product_key,
    'product_id', ref.product_id,
    'variant_id', ref.product_variant_id,
    'product_size_id', ref.product_size_id,
    'item_name', ref.item_name,
    'size_label', ref.size_label,
    'garment_type_code', ref.garment_type_code,
    'audience_code', ref.audience_code,
    'classification_source', ref.classification_source,
    'classification_fingerprint', ref.classification_fingerprint,
    'measurements', case when ref.product_id is not null then fitmatch_vnext.ai_closet_measurements(ref.id) else coalesce((select jsonb_agg(jsonb_build_object(
      'fitmatch_measurement_code', cm.fitmatch_measurement_code,
      'value', cm.value, 'unit_code', cm.unit_code,
      'value_source', cm.value_source,
      'raw_label_snapshot', cm.raw_label_snapshot
    ) order by cm.fitmatch_measurement_code)
    from fitmatch_vnext.closet_item_measurements cm
    where cm.closet_item_id = ref.id), '[]'::jsonb) end
  );
  target_data := jsonb_build_object(
    'product_id', target.id, 'source_code', target.source_code,
    'source_product_key', target.source_product_key,
    'variant_id', target_variant,
    'candidate_product_size_ids', to_jsonb(authorized_ids),
    'authorized_candidate_product_size_ids', to_jsonb(authorized_ids),
    'candidate_authority_fingerprint',
      candidate_authority->>'candidate_authority_fingerprint',
    'candidate_authority_version',
      candidate_authority->>'candidate_authority_version',
    'classification_status', effective_value->>'classification_status',
    'classification_source', effective_value->>'effective_source',
    'category_code', effective_value->>'category_code',
    'product_structure_code', target.product_structure_code,
    'garment_type_code', effective_value->>'garment_type_code',
    'audience_code', effective_value->>'audience_code',
    'classification_fingerprint',
      effective_value->>'effective_authority_fingerprint',
    'comparison_group', context_value->'target_comparison_group',
    'candidates', candidates
  );
  select to_jsonb(cp) || jsonb_build_object(
    'metrics', coalesce((select jsonb_agg(jsonb_build_object(
      'metric_mode', cm.metric_mode,
      'fitmatch_measurement_code', cm.fitmatch_measurement_code,
      'source_measurement_code', cm.source_measurement_code,
      'weight', cm.weight, 'requirement_mode', cm.requirement_mode,
      'priority', cm.priority, 'is_active', cm.is_active
    ) order by cm.priority, cm.fitmatch_measurement_code,
      cm.source_measurement_code)
    from fitmatch_vnext.comparison_metrics cm
    where cm.comparison_policy_code = cp.policy_code and cm.is_active),
      '[]'::jsonb)
  ) into policy_data from fitmatch_vnext.comparison_policies cp
  where cp.policy_code = authz->>'policy_code' and cp.is_active;
  if policy_data is null then
    raise exception 'Active policy disappeared during comparison begin';
  end if;

  insert into fitmatch_vnext.comparisons (
    user_id, client_comparison_id, reference_closet_item_id,
    target_product_id, target_variant_id,
    comparison_policy_code_snapshot, comparison_mode,
    reference_source_code_snapshot, target_source_code_snapshot,
    reference_item_name_snapshot, target_product_name_snapshot,
    target_image_url_snapshot, reference_garment_type_snapshot,
    target_garment_type_snapshot, reference_audience_snapshot,
    target_audience_snapshot, reference_sleeve_length_snapshot,
    target_sleeve_length_snapshot, reference_lower_length_snapshot,
    target_lower_length_snapshot, reference_body_length_snapshot,
    target_body_length_snapshot, result_status, engine_version,
    snapshot_schema_version, detail_snapshot, request_payload_hash,
    authorization_mode, excluded_measurement_codes, reference_snapshot,
    target_snapshot, authority_snapshot, policy_snapshot,
    authorization_snapshot, input_snapshot
  ) values (
    caller_id, client_id, ref.id, target.id, target_variant,
    authz->>'policy_code', 'CANONICAL',
    coalesce(reference_product.source_code, ref.source_code_snapshot),
    target.source_code, ref.item_name, target.product_name, target.image_url,
    ref.garment_type_code, effective_value->>'garment_type_code',
    ref.audience_code, effective_value->>'audience_code',
    ref.sleeve_length_code, effective_value->>'sleeve_length_code',
    ref.lower_length_code, effective_value->>'lower_length_code',
    ref.body_length_code, effective_value->>'body_length_code',
    'PENDING', 'pending', 4,
    jsonb_build_object('phase', 'BEGIN'), request_hash,
    authz->>'mode', array(select jsonb_array_elements_text(
      authz->'excluded_measurement_codes'
    )), reference_data, target_data,
    jsonb_build_object(
      'effective_classification_at_begin', effective_value,
      'comparison_group_at_begin', context_value->'target_comparison_group',
      'authority_version',
        context_value->'target_comparison_group'->>'authority_version',
      'authority_fingerprint',
        context_value->'target_comparison_group'->>'authority_fingerprint'
    ),
    policy_data, authz,
    jsonb_build_object(
      'client_request', p_request,
      'candidate_authority_fingerprint',
        candidate_authority->>'candidate_authority_fingerprint',
      'authorized_candidate_product_size_ids', to_jsonb(authorized_ids),
      'effective_authority_fingerprint',
        effective_value->>'effective_authority_fingerprint',
      'requested_comparison_group_code', requested_code,
      'began_at', now()
    )
  ) returning id into comparison_id;

  return jsonb_build_object(
    'comparison_id', comparison_id, 'created', true, 'idempotent', false,
    'result_status', 'PENDING', 'authorization', authz,
    'authorized_candidate_product_size_ids', to_jsonb(authorized_ids),
    'candidate_authority_fingerprint',
      candidate_authority->>'candidate_authority_fingerprint',
    'effective_authority_fingerprint',
      effective_value->>'effective_authority_fingerprint',
    'target_comparison_group', context_value->'target_comparison_group',
    'snapshot_schema_version', 4
  );
end
$function$;

-- begin_comparison_legacy_20260914(p_request jsonb)
CREATE OR REPLACE FUNCTION fitmatch_vnext.begin_comparison_legacy_20260914(p_request jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
    caller_id uuid := auth.uid();
    client_id uuid;
    ref_id uuid;
    target_id uuid;
    target_variant uuid;
    authorization_size uuid;
    manual_explicit boolean;
    request_hash text;
    existing fitmatch_vnext.comparisons%rowtype;
    ref fitmatch_vnext.closet_items%rowtype;
    reference_product fitmatch_vnext.products%rowtype;
    target fitmatch_vnext.products%rowtype;
    selected_mapping fitmatch_vnext.classification_signal_mappings%rowtype;
    effective_value jsonb;
    candidate_authority jsonb;
    candidates jsonb;
    authz jsonb;
    authorized_ids uuid[];
    authorized_ids_sorted uuid[];
    client_candidate_ids uuid[];
    client_candidate_ids_sorted uuid[];
    comparison_id uuid;
    taxonomy_checksum text;
    mapping_authority_checksum text;
    reference_data jsonb;
    target_data jsonb;
    policy_data jsonb;
    global_classification_snapshot jsonb;
    personal_projection_snapshot jsonb;
    effective_classification_snapshot jsonb;
begin
    if caller_id is null then raise exception 'Authentication required'; end if;
    if p_request is null or jsonb_typeof(p_request) <> 'object' then
        raise exception 'Request must be a JSON object';
    end if;
    if p_request ?| array[
        'garment_type_code', 'audience_code', 'category_code',
        'sleeve_length_code', 'lower_length_code', 'body_length_code',
        'comparison_policy_code', 'override_id'
    ] then
        raise exception 'Raw classification authority is not accepted at begin';
    end if;

    client_id := (p_request ->> 'client_comparison_id')::uuid;
    ref_id := (p_request ->> 'reference_closet_item_id')::uuid;
    target_id := (p_request ->> 'target_product_id')::uuid;
    target_variant := (p_request ->> 'target_variant_id')::uuid;
    authorization_size := nullif(
        btrim(p_request ->> 'authorization_product_size_id'), ''
    )::uuid;
    manual_explicit := coalesce(
        (p_request ->> 'manual_explicit')::boolean, false
    );
    if client_id is null or ref_id is null or target_id is null
       or target_variant is null then
        raise exception 'Comparison identity, reference, target, and variant are required';
    end if;

    request_hash := encode(extensions.digest(p_request::text, 'sha256'), 'hex');
    perform pg_advisory_xact_lock(hashtextextended(
        caller_id::text || ':' || client_id::text, 0
    ));
    select * into existing from fitmatch_vnext.comparisons
    where user_id = caller_id and client_comparison_id = client_id
    for update;
    if found then
        if existing.request_payload_hash is distinct from request_hash then
            raise exception 'Idempotency conflict for client_comparison_id';
        end if;
        return jsonb_build_object(
            'comparison_id', existing.id,
            'created', false,
            'idempotent', true,
            'result_status', existing.result_status,
            'authorized_candidate_product_size_ids',
                existing.target_snapshot ->
                    'authorized_candidate_product_size_ids'
        );
    end if;

    select * into ref from fitmatch_vnext.closet_items
    where id = ref_id and user_id = caller_id and deleted_at is null;
    if not found then raise exception 'Reference is missing or not owned'; end if;
    if ref.product_id is not null then
        select * into reference_product from fitmatch_vnext.products
        where id = ref.product_id;
    end if;
    select * into target from fitmatch_vnext.products where id = target_id;
    if not found then raise exception 'Target product not found'; end if;
    if not exists (
        select 1 from fitmatch_vnext.product_variants pv
        where pv.id = target_variant and pv.product_id = target_id
    ) then
        raise exception 'Target variant hierarchy mismatch';
    end if;

    effective_value := fitmatch_vnext.effective_target_classification(target.id);
    if effective_value ->> 'classification_status' <> 'CONFIRMED' then
        raise exception 'Target effective classification is not confirmed';
    end if;
    if effective_value ->> 'effective_source' = 'USER_EXPLICIT' then
        if nullif(p_request ->> 'effective_authority_fingerprint', '')
           is distinct from
           effective_value ->> 'effective_authority_fingerprint' then
            raise exception 'Stale personal classification authority fingerprint';
        end if;
        if nullif(p_request ->> 'personal_override_revision', '')::integer
           is distinct from
           (effective_value ->> 'override_revision')::integer then
            raise exception 'Stale personal classification revision';
        end if;
    end if;

    candidate_authority := fitmatch_vnext.eligible_candidate_sizes(
        ref_id, target_id, target_variant, manual_explicit
    );
    if not coalesce((candidate_authority ->> 'allowed')::boolean, false) then
        raise exception 'Comparison has no eligible candidate sizes: %',
            candidate_authority ->> 'reason';
    end if;
    if candidate_authority ->> 'effective_authority_fingerprint'
       is distinct from effective_value ->> 'effective_authority_fingerprint' then
        raise exception 'Candidate authority classification drift';
    end if;
    candidates := candidate_authority -> 'candidates';
    select coalesce(array_agg(value::uuid order by ordinal), '{}'::uuid[])
    into authorized_ids
    from jsonb_array_elements_text(
        candidate_authority -> 'authorized_candidate_product_size_ids'
    ) with ordinality item(value, ordinal);
    select coalesce(array_agg(id order by id), '{}'::uuid[])
    into authorized_ids_sorted from unnest(authorized_ids) id;
    if cardinality(authorized_ids) = 0 then
        raise exception 'Candidate authority returned an empty set';
    end if;

    if p_request ? 'candidate_product_size_ids' then
        if jsonb_typeof(p_request -> 'candidate_product_size_ids') <> 'array' then
            raise exception 'candidate_product_size_ids must be an array';
        end if;
        select coalesce(array_agg(value::uuid order by ordinal), '{}'::uuid[])
        into client_candidate_ids
        from jsonb_array_elements_text(
            p_request -> 'candidate_product_size_ids'
        ) with ordinality item(value, ordinal);
        if cardinality(client_candidate_ids) <>
           (select count(distinct id) from unnest(client_candidate_ids) id) then
            raise exception 'Client candidate sizes contain duplicates';
        end if;
        select coalesce(array_agg(id order by id), '{}'::uuid[])
        into client_candidate_ids_sorted from unnest(client_candidate_ids) id;
        if client_candidate_ids_sorted is distinct from authorized_ids_sorted then
            raise exception 'Client candidate sizes do not equal the DB-authorized set';
        end if;
    end if;

    if authorization_size is null then
        authorization_size := authorized_ids[1];
    elsif not authorization_size = any(authorized_ids) then
        raise exception 'authorization_product_size_id is not DB-authorized';
    end if;
    select candidate -> 'authorization' into authz
    from jsonb_array_elements(candidates) candidate
    where (candidate ->> 'product_size_id')::uuid = authorization_size
    limit 1;
    if authz is null or not coalesce((authz ->> 'allowed')::boolean, false) then
        raise exception 'Selected authorization is invalid';
    end if;

    select * into selected_mapping
    from fitmatch_vnext.classification_signal_mappings m
    where m.id = target.classification_mapping_id;
    select encode(extensions.digest(coalesce(string_agg(concat_ws('|',
        gt.garment_type_code, gt.category_code, gt.comparison_policy_code,
        gt.uses_sleeve_length::text, gt.uses_lower_length::text,
        gt.uses_body_length::text, gt.is_active::text
    ), E'\n' order by gt.garment_type_code), ''), 'sha256'), 'hex')
    into taxonomy_checksum from fitmatch_vnext.garment_types gt;
    select encode(extensions.digest(coalesce(string_agg(concat_ws('|',
        m.id::text, m.mapping_version, m.mapping_checksum
    ), E'\n' order by m.id), ''), 'sha256'), 'hex')
    into mapping_authority_checksum
    from fitmatch_vnext.classification_signal_mappings m
    where m.is_active and m.is_verified;

    reference_data := jsonb_build_object(
        'closet_item_id', ref.id,
        'source_code', reference_product.source_code,
        'source_product_key', reference_product.source_product_key,
        'product_id', ref.product_id,
        'variant_id', ref.product_variant_id,
        'product_size_id', ref.product_size_id,
        'item_name', ref.item_name,
        'size_label', ref.size_label,
        'garment_type_code', ref.garment_type_code,
        'audience_code', ref.audience_code,
        'sleeve_length_code', ref.sleeve_length_code,
        'lower_length_code', ref.lower_length_code,
        'body_length_code', ref.body_length_code,
        'classification_source', ref.classification_source,
        'classification_fingerprint', ref.classification_fingerprint,
        'classification_resolver_version', ref.classification_resolver_version,
        'measurements', case when ref.product_id is not null then fitmatch_vnext.ai_closet_measurements(ref.id) else coalesce((select jsonb_agg(jsonb_build_object(
            'fitmatch_measurement_code', cm.fitmatch_measurement_code,
            'value', cm.value,
            'unit_code', cm.unit_code,
            'value_source', cm.value_source,
            'raw_label_snapshot', cm.raw_label_snapshot
        ) order by cm.fitmatch_measurement_code)
        from fitmatch_vnext.closet_item_measurements cm
        where cm.closet_item_id = ref.id), '[]'::jsonb) end
    );
    target_data := jsonb_build_object(
        'product_id', target.id,
        'source_code', target.source_code,
        'source_product_key', target.source_product_key,
        'variant_id', target_variant,
        'candidate_product_size_ids', to_jsonb(authorized_ids),
        'authorized_candidate_product_size_ids', to_jsonb(authorized_ids),
        'candidate_authority_fingerprint',
            candidate_authority ->> 'candidate_authority_fingerprint',
        'candidate_authority_version',
            candidate_authority ->> 'candidate_authority_version',
        'classification_status',
            effective_value ->> 'classification_status',
        'classification_source', effective_value ->> 'effective_source',
        'product_structure_code', target.product_structure_code,
        'garment_type_code', effective_value ->> 'garment_type_code',
        'audience_code', effective_value ->> 'audience_code',
        'sleeve_length_code', effective_value ->> 'sleeve_length_code',
        'lower_length_code', effective_value ->> 'lower_length_code',
        'body_length_code', effective_value ->> 'body_length_code',
        'classification_fingerprint',
            effective_value ->> 'effective_authority_fingerprint',
        'global_classification_fingerprint', target.input_fingerprint,
        'classification_evidence_fingerprint', target.evidence_fingerprint,
        'resolver_version', target.resolver_version,
        'ingestion_evidence_fingerprint',
            target.source_extra ->> 'latest_ingestion_fingerprint',
        'candidates', candidates
    );

    select to_jsonb(cp) || jsonb_build_object(
        'metrics', coalesce((select jsonb_agg(jsonb_build_object(
            'metric_mode', cm.metric_mode,
            'fitmatch_measurement_code', cm.fitmatch_measurement_code,
            'source_measurement_code', cm.source_measurement_code,
            'weight', cm.weight,
            'requirement_mode', cm.requirement_mode,
            'priority', cm.priority,
            'is_active', cm.is_active
        ) order by cm.priority, cm.fitmatch_measurement_code,
                 cm.source_measurement_code)
        from fitmatch_vnext.comparison_metrics cm
        where cm.comparison_policy_code = cp.policy_code and cm.is_active),
            '[]'::jsonb)
    ) into policy_data from fitmatch_vnext.comparison_policies cp
    where cp.policy_code = authz ->> 'policy_code' and cp.is_active;
    if policy_data is null then
        raise exception 'Active policy disappeared during comparison begin';
    end if;

    global_classification_snapshot :=
        effective_value -> 'global_classification';
    personal_projection_snapshot :=
        effective_value -> 'personal_projection';
    effective_classification_snapshot := jsonb_strip_nulls(jsonb_build_object(
        'source', effective_value ->> 'effective_source',
        'state', effective_value ->> 'state',
        'category_code', effective_value ->> 'category_code',
        'garment_type_code', effective_value ->> 'garment_type_code',
        'audience_code', effective_value ->> 'audience_code',
        'sleeve_length_code', effective_value ->> 'sleeve_length_code',
        'lower_length_code', effective_value ->> 'lower_length_code',
        'body_length_code', effective_value ->> 'body_length_code',
        'comparison_policy_code', effective_value ->> 'comparison_policy_code',
        'effective_authority_fingerprint',
            effective_value ->> 'effective_authority_fingerprint'
    ));

    insert into fitmatch_vnext.comparisons (
        user_id, client_comparison_id, reference_closet_item_id,
        target_product_id, target_variant_id,
        comparison_policy_code_snapshot, comparison_mode,
        reference_source_code_snapshot, target_source_code_snapshot,
        reference_item_name_snapshot, target_product_name_snapshot,
        target_image_url_snapshot, reference_garment_type_snapshot,
        target_garment_type_snapshot, reference_audience_snapshot,
        target_audience_snapshot, reference_sleeve_length_snapshot,
        target_sleeve_length_snapshot, reference_lower_length_snapshot,
        target_lower_length_snapshot, reference_body_length_snapshot,
        target_body_length_snapshot, result_status, engine_version,
        snapshot_schema_version, detail_snapshot, request_payload_hash,
        authorization_mode, excluded_measurement_codes, reference_snapshot,
        target_snapshot, authority_snapshot, policy_snapshot,
        authorization_snapshot, input_snapshot
    ) values (
        caller_id, client_id, ref.id, target.id, target_variant,
        authz ->> 'policy_code', 'CANONICAL',
        coalesce(reference_product.source_code, ref.source_code_snapshot),
        target.source_code, ref.item_name, target.product_name, target.image_url,
        ref.garment_type_code, effective_value ->> 'garment_type_code',
        ref.audience_code, effective_value ->> 'audience_code',
        ref.sleeve_length_code, effective_value ->> 'sleeve_length_code',
        ref.lower_length_code, effective_value ->> 'lower_length_code',
        ref.body_length_code, effective_value ->> 'body_length_code',
        'PENDING', 'pending', 4, jsonb_build_object('phase', 'BEGIN'),
        request_hash, authz ->> 'mode',
        array(select jsonb_array_elements_text(
            authz -> 'excluded_measurement_codes'
        )),
        reference_data, target_data,
        jsonb_build_object(
            'global_classification_at_begin', global_classification_snapshot,
            'personal_projection_at_begin', personal_projection_snapshot,
            'effective_classification_at_begin',
                effective_classification_snapshot,
            'classification_resolver_version', target.resolver_version,
            'classification_fingerprint', target.input_fingerprint,
            'classification_evidence_fingerprint', target.evidence_fingerprint,
            'classification_mapping_id', target.classification_mapping_id,
            'selected_mapping_version', selected_mapping.mapping_version,
            'selected_mapping_checksum', selected_mapping.mapping_checksum,
            'mapping_authority_checksum', mapping_authority_checksum,
            'taxonomy_schema_version', 'fitmatch-vnext-taxonomy-v1',
            'taxonomy_checksum', taxonomy_checksum,
            'ingestion_evidence_fingerprint',
                target.source_extra ->> 'latest_ingestion_fingerprint',
            'manual_cross_rule_at_begin', authz -> 'manual_cross_rule'
        ),
        policy_data, authz,
        jsonb_build_object(
            'client_request', p_request,
            'candidate_authority_fingerprint',
                candidate_authority ->> 'candidate_authority_fingerprint',
            'authorized_candidate_product_size_ids', to_jsonb(authorized_ids),
            'effective_authority_fingerprint',
                effective_value ->> 'effective_authority_fingerprint',
            'personal_override_revision', effective_value -> 'override_revision',
            'began_at', now()
        )
    ) returning id into comparison_id;

    return jsonb_build_object(
        'comparison_id', comparison_id,
        'created', true,
        'idempotent', false,
        'result_status', 'PENDING',
        'authorization', authz,
        'authorized_candidate_product_size_ids', to_jsonb(authorized_ids),
        'candidate_authority_fingerprint',
            candidate_authority ->> 'candidate_authority_fingerprint',
        'effective_authority_fingerprint',
            effective_value ->> 'effective_authority_fingerprint',
        'snapshot_schema_version', 4
    );
end
$function$;

-- canonical_measurements_for_size(p_product_size_id uuid)
CREATE OR REPLACE FUNCTION fitmatch_vnext.canonical_measurements_for_size(p_product_size_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select fitmatch_vnext.ai_canonical_measurements(p_product_size_id);
$function$;

-- canonical_measurements_for_size_with_context(p_product_size_id uuid, p_effective_classification jsonb)
CREATE OR REPLACE FUNCTION fitmatch_vnext.canonical_measurements_for_size_with_context(p_product_size_id uuid, p_effective_classification jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare r fitmatch_vnext.user_size_recoveries%rowtype; original jsonb; result_rows jsonb;
begin
 select recovery.* into r from fitmatch_vnext.user_size_recoveries recovery
 join fitmatch_vnext.active_user_size_recoveries a on a.owner_id=recovery.owner_id and a.request_id=recovery.request_id
 where recovery.owner_id=auth.uid() and coalesce(recovery.official_size_id,recovery.recovery_size_id)=p_product_size_id;
 if not found then
  return fitmatch_vnext.canonical_measurements_for_size_with_context_before_user_recovery(p_product_size_id,p_effective_classification);
 end if;
 if r.product_id is distinct from (p_effective_classification->>'product_id')::uuid then raise exception 'Measurement context product mismatch'; end if;
 if p_effective_classification->>'classification_status' is distinct from 'CONFIRMED' then raise exception 'Current server classification required'; end if;
 if r.official_size_id is not null then
  original:=fitmatch_vnext.canonical_measurements_for_size_with_context_before_user_recovery(p_product_size_id,p_effective_classification);
 else original:=jsonb_build_object('measurements','[]'::jsonb,'raw_measurement_count',0,'semantic_conflict_count',0,'unresolved_count',0); end if;
 -- Explicit canonical identities supplement only the caller's projection; retailer rows remain immutable.
 select coalesce(jsonb_agg(value),'[]'::jsonb) into result_rows from (
  select value from jsonb_array_elements(original->'measurements') official
  where not exists(select 1 from jsonb_array_elements(r.canonical_measurements) user_row
    where user_row->>'fitmatch_measurement_code'=official->>'fitmatch_measurement_code')
  union all select value from jsonb_array_elements(r.canonical_measurements)
 ) combined;
 return original||jsonb_build_object('product_size_id',p_product_size_id,'measurements',result_rows,
 'raw_measurement_count',coalesce((original->>'raw_measurement_count')::int,0)+jsonb_array_length(r.original_rows),
 'classification_context_source',p_effective_classification->>'effective_source',
 'resolver_version','fitmatch-vnext-user-size-recovery-v1','identity_kind',case when r.official_size_id is null then 'USER_RECOVERY' else 'RETAILER_SIZE' end,
 'recovery_request_id',r.request_id,'owner_user_id',r.owner_id,'input_source',r.input_source,'source_observation_id',r.source_observation_id);
end $function$;

-- canonical_measurements_for_size_with_context_before_user_recove(p_product_size_id uuid, p_effective_classification jsonb)
CREATE OR REPLACE FUNCTION fitmatch_vnext.canonical_measurements_for_size_with_context_before_user_recove(p_product_size_id uuid, p_effective_classification jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare actual uuid; raw_count integer;
begin
 select pv.product_id into actual from fitmatch_vnext.product_sizes ps join fitmatch_vnext.product_variants pv on pv.id=ps.variant_id where ps.id=p_product_size_id;
 if actual is null or actual is distinct from (p_effective_classification->>'product_id')::uuid then raise exception 'Measurement context product mismatch'; end if;
 if p_effective_classification->>'classification_status' is distinct from 'CONFIRMED' then
  select count(*) into raw_count from fitmatch_vnext.product_size_measurements where product_size_id=p_product_size_id and is_current;
  return jsonb_build_object('product_size_id',p_product_size_id,'resolver_version','fitmatch-raw-ai-v3',
   'measurements','[]'::jsonb,'raw_measurement_count',raw_count,'unresolved_count',raw_count,
   'semantic_conflict_count',0,'ai_analysis_id',null,'analysis_status','AI_ANALYSIS_REQUIRED',
   'classification_context_source',p_effective_classification->>'effective_source');
 end if;
 return fitmatch_vnext.ai_canonical_measurements(p_product_size_id)||jsonb_build_object('classification_context_source',p_effective_classification->>'effective_source');
end $function$;

-- closet_comparison_group(p_closet_item_id uuid)
CREATE OR REPLACE FUNCTION fitmatch_vnext.closet_comparison_group(p_closet_item_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare item_row fitmatch_vnext.closet_items%rowtype; result_value jsonb; code text;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 select * into item_row from fitmatch_vnext.closet_items where id=p_closet_item_id and user_id=auth.uid() and deleted_at is null;
 if not found then return null; end if;
 if item_row.product_id is null or item_row.comparison_group_source='USER_SELECTED' then
  return jsonb_build_object('group_code',item_row.comparison_group_code,
   'display_name',(select display_name from fitmatch_catalog.comparison_groups where group_code=item_row.comparison_group_code),
   'source',item_row.comparison_group_source,'policy_version',item_row.comparison_group_policy_version);
 end if;
 select a.result into result_value from fitmatch_vnext.closet_item_source_measurement_snapshots snap
 join public.fitmatch_ai_product_analyses a on a.observation_id=snap.source_observation_id
 where snap.closet_item_id=item_row.id and a.status='completed' and a.version='fitmatch-raw-ai-v3'
 order by a.created_at desc,a.id desc limit 1;
 code:=result_value->>'group_code';
 return jsonb_build_object('group_code',code,
 'display_name',(select display_name from fitmatch_catalog.comparison_groups where group_code=code),
 'source','AI_RAW_EVIDENCE','policy_version','fitmatch-raw-ai-v3');
end $function$;

-- comparison_evidence_20260908(p_reference_closet_item_id uuid, p_policy text, p_canonical jsonb)
CREATE OR REPLACE FUNCTION fitmatch_vnext.comparison_evidence_20260908(p_reference_closet_item_id uuid, p_policy text, p_canonical jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with owned as (select * from fitmatch_vnext.closet_items where id=p_reference_closet_item_id and user_id=auth.uid() and deleted_at is null),
reference_rows as (
 select m->>'fitmatch_measurement_code' code,(m->>'value')::numeric value,m->>'unit_code' unit,m->>'basis_code' basis
 from owned c cross join lateral jsonb_array_elements(fitmatch_vnext.ai_closet_measurements(c.id)) m where c.product_id is not null
 union all
 select m.fitmatch_measurement_code,m.value,m.unit_code,fm.canonical_basis_code
 from owned c join fitmatch_vnext.closet_item_measurements m on m.closet_item_id=c.id
 join fitmatch_vnext.fitmatch_measurements fm on fm.measurement_code=m.fitmatch_measurement_code
 where c.product_id is null
), target_rows as (
 select m->>'fitmatch_measurement_code' code,(m->>'value')::numeric value,m->>'unit_code' unit,m->>'basis_code' basis
 from jsonb_array_elements(coalesce(p_canonical->'measurements','[]')) m
 where coalesce((p_canonical->>'semantic_conflict_count')::int,0)=0
), evidence as (
 select fm.measurement_code,r.value reference_value,t.value target_value,t.value-r.value difference,
 abs(t.value-r.value) absolute_difference,fm.canonical_unit_code unit_code,fm.canonical_basis_code basis_code,
 cm.weight,cm.requirement_mode,cm.priority,
 (select d.definition from fitmatch_vnext.ai_measurement_definitions d where d.measurement_code=fm.measurement_code) dynamic_definition
 from reference_rows r join target_rows t on t.code=r.code and t.unit=r.unit and t.basis=r.basis
 join fitmatch_vnext.fitmatch_measurements fm on fm.measurement_code=r.code and fm.is_active
 and fm.canonical_unit_code=r.unit and fm.canonical_basis_code=r.basis
 join fitmatch_vnext.comparison_metrics cm on cm.fitmatch_measurement_code=r.code
 and cm.comparison_policy_code=p_policy and cm.metric_mode='CANONICAL' and cm.is_active
 where r.value>0 and t.value>0 and cm.weight>0
)
select coalesce(jsonb_agg(to_jsonb(e) order by priority,measurement_code),'[]'::jsonb) from evidence e;
$function$;

-- comparison_target_context(p_target_product_id uuid, p_target_variant_id uuid, p_requested_group_code text)
CREATE OR REPLACE FUNCTION fitmatch_vnext.comparison_target_context(p_target_product_id uuid, p_target_variant_id uuid, p_requested_group_code text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  product_row fitmatch_vnext.products%rowtype;
  requested_code text := nullif(upper(btrim(p_requested_group_code)), '');
  grouped jsonb;
  resolved jsonb;
  effective_value jsonb;
  garment_row fitmatch_vnext.garment_types%rowtype;
  policy_row fitmatch_vnext.comparison_policies%rowtype;
  unit_value jsonb;
  source_value text;
  authority_version constant text := 'fitmatch-raw-ai-v3';
  authority_fingerprint text;
  group_value jsonb;
begin
  select * into product_row
  from fitmatch_vnext.products p
  where p.id = p_target_product_id;
  if not found then raise exception 'Target product not found'; end if;

  if p_target_variant_id is not null and not exists (
    select 1 from fitmatch_vnext.product_variants pv
    where pv.id = p_target_variant_id and pv.product_id = product_row.id
  ) then
    raise exception 'Target variant hierarchy mismatch';
  end if;

  resolved := fitmatch_vnext.product_comparison_group(product_row.id);
  if resolved->>'status' in ('EXCLUDED', 'NOT_APPLICABLE') then
    raise exception 'Target product is not applicable for comparison';
  end if;
  if requested_code is not null and resolved->>'group_code' is not null then
    raise exception 'Requested comparison group is allowed only when retailer mapping is missing';
  end if;

  grouped := fitmatch_vnext.comparison_group_tuple(
    product_row.id, requested_code
  );
  if grouped is null then
    return jsonb_build_object(
      'status', 'COMPARISON_GROUP_REQUIRED',
      'effective_classification',
        fitmatch_vnext.effective_target_classification(product_row.id),
      'target_comparison_group', null
    );
  end if;
  if requested_code is not null
     and requested_code not in ('A','B','C','D','E','F','G') then
    raise exception 'Invalid requested comparison group';
  end if;

  select * into garment_row
  from fitmatch_vnext.garment_types gt
  where gt.garment_type_code = grouped->>'garment_type_code'
    and gt.category_code = grouped->>'category_code'
    and gt.is_active;
  if not found or nullif(btrim(garment_row.comparison_policy_code), '') is null then
    raise exception 'Active comparison group policy is missing';
  end if;

  select * into policy_row
  from fitmatch_vnext.comparison_policies cp
  where cp.policy_code = garment_row.comparison_policy_code
    and cp.is_active;
  if not found then raise exception 'Active comparison policy is missing'; end if;

  unit_value := fitmatch_vnext.product_comparison_unit_decision(product_row.id);
  if not coalesce((unit_value->>'eligible')::boolean, false) then
    raise exception 'Target product structure is not comparable';
  end if;

  if requested_code is null then
    source_value := resolved->>'mapping_source';
    if source_value is null
       or source_value not in ('RETAILER_CATEGORY', 'PRODUCT_OVERRIDE', 'AI_RAW_EVIDENCE') then
      raise exception 'Invalid comparison group mapping source' using errcode = '22023';
    end if;
  else
    source_value := 'SESSION_USER_SELECTED';
  end if;
  authority_fingerprint := encode(extensions.digest(concat_ws('|',
    product_row.id::text,
    coalesce(p_target_variant_id::text, 'none'),
    grouped->>'group_code',
    coalesce(resolved->>'analysis_id','none'),
    source_value,
    garment_row.comparison_policy_code,
    policy_row.policy_version,
    policy_row.policy_checksum,
    coalesce(product_row.input_fingerprint, 'none'),
    coalesce(product_row.evidence_fingerprint, 'none'),
    authority_version
  ), 'sha256'), 'hex');

  group_value := jsonb_build_object(
    'status', 'COMPARABLE',
    'group_code', grouped->>'group_code',
    'display_name', case grouped->>'group_code'
      when 'A' then '상의' when 'B' then '아우터' when 'C' then '바지'
      when 'D' then '스커트' when 'E' then '원피스·한벌옷'
      when 'F' then '이너웨어' when 'G' then '홈웨어·파자마' end,
    'source', source_value,
    'category_code', garment_row.category_code,
    'garment_type_code', garment_row.garment_type_code,
    'comparison_policy_code', garment_row.comparison_policy_code,
    'policy_version', policy_row.policy_version,
    'policy_checksum', policy_row.policy_checksum,
    'authority_version', authority_version,
    'authority_fingerprint', authority_fingerprint
  );

  if requested_code is null then
    effective_value := fitmatch_vnext.effective_target_classification(
      product_row.id
    );
  else
    effective_value := jsonb_build_object(
      'product_id', product_row.id,
      'target_variant_id', p_target_variant_id,
      'state', 'SESSION_GROUP_CONFIRMED',
      'classification_status', 'CONFIRMED',
      'effective_source', source_value,
      'category_code', garment_row.category_code,
      'garment_type_code', garment_row.garment_type_code,
      'audience_code', case
        when product_row.audience_code in ('MEN','WOMEN','UNISEX','KIDS','BABY')
          then product_row.audience_code else 'UNKNOWN' end,
      'sleeve_length_code', null,
      'lower_length_code', null,
      'body_length_code', null,
      'comparison_policy_code', garment_row.comparison_policy_code,
      'comparison_group_code', grouped->>'group_code',
      'comparison_group_source', source_value,
      'comparison_group_policy_version', policy_row.policy_version,
      'requested_comparison_group_code', requested_code,
      'product_structure_code', coalesce(
        nullif(product_row.product_structure_code, ''), 'UNKNOWN'
      ),
      'override_revision', 0,
      'effective_authority_fingerprint', authority_fingerprint,
      'effective_contract_version', authority_version
    );
  end if;

  return jsonb_build_object(
    'status', 'READY',
    'target_product_id', product_row.id,
    'target_variant_id', p_target_variant_id,
    'effective_classification', effective_value,
    'target_comparison_group', group_value,
    'comparison_unit', unit_value
  );
end
$function$;

-- effective_target_classification(p_product_id uuid)
CREATE OR REPLACE FUNCTION fitmatch_vnext.effective_target_classification(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  product_row fitmatch_vnext.products%rowtype;
  resolved jsonb;
  grouped jsonb;
  status_value text;
  state_value text;
  source_value text;
  group_policy text;
  fingerprint text;
begin
  select * into product_row
  from fitmatch_vnext.products p
  where p.id=p_product_id;
  if not found then raise exception 'Product not found'; end if;

  resolved:=fitmatch_vnext.product_comparison_group(product_row.id);
  grouped:=fitmatch_vnext.comparison_group_tuple(product_row.id,null);

  if grouped is not null then
    select gt.comparison_policy_code into group_policy
    from fitmatch_vnext.garment_types gt
    where gt.garment_type_code=grouped->>'garment_type_code'
      and gt.category_code=grouped->>'category_code'
      and gt.is_active;
  end if;

  if grouped is not null and nullif(btrim(group_policy),'') is not null then
    status_value:='CONFIRMED';
    state_value:='CATEGORY_GROUP_CONFIRMED';
    source_value:='CATEGORY_GROUP';
  elsif resolved->>'status' in ('EXCLUDED','NOT_APPLICABLE') then
    status_value:='NOT_APPLICABLE';
    state_value:='GLOBAL_NOT_APPLICABLE';
    source_value:='GLOBAL_NOT_APPLICABLE';
  else
    status_value:='REVIEW_REQUIRED';
    state_value:='REVIEW_REQUIRED';
    source_value:='NONE';
  end if;

  fingerprint:=encode(extensions.digest(concat_ws('|',
    product_row.id::text,state_value,status_value,source_value,
    coalesce(grouped->>'group_code','none'),
    coalesce(resolved->>'analysis_id','none'),
    coalesce(grouped->>'policy_version','none'),
    coalesce(product_row.input_fingerprint,'none'),
    'fitmatch-vnext-group-only-effective-v1'
  ),'sha256'),'hex');

  return jsonb_strip_nulls(jsonb_build_object(
    'product_id',product_row.id,
    'state',state_value,
    'classification_status',status_value,
    'effective_source',source_value,
    'category_code',case when status_value='CONFIRMED'
      then grouped->>'category_code' end,
    'garment_type_code',case when status_value='CONFIRMED'
      then grouped->>'garment_type_code' end,
    'audience_code',coalesce(grouped->>'audience_code',
      nullif(product_row.audience_code,''),'UNKNOWN'),
    'sleeve_length_code',null,
    'lower_length_code',null,
    'body_length_code',null,
    'comparison_policy_code',case when status_value='CONFIRMED'
      then group_policy end,
    'comparison_group_code',case when status_value='CONFIRMED'
      then grouped->>'group_code' end,
    'comparison_group_policy_version',case when status_value='CONFIRMED'
      then grouped->>'policy_version' end,
    'product_structure_code',coalesce(
      nullif(product_row.product_structure_code,''),'UNKNOWN'
    ),
    'override_revision',0,
    'effective_authority_fingerprint',fingerprint,
    'effective_contract_version','fitmatch-vnext-group-only-effective-v1'
  ));
end
$function$;

-- product_comparison_group(p_product_id uuid)
CREATE OR REPLACE FUNCTION fitmatch_vnext.product_comparison_group(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a jsonb;
begin
 a:=fitmatch_vnext.ai_current_analysis(p_product_id);
 return jsonb_build_object('status',case when a->>'group_code' is not null then 'COMPARABLE' else 'REVIEW' end,
 'group_code',a->>'group_code','display_name',(select display_name from fitmatch_catalog.comparison_groups where group_code=a->>'group_code'),
 'policy_version','fitmatch-raw-ai-v3','mapping_source','AI_RAW_EVIDENCE','analysis_id',a->>'analysis_id');
end $function$;

-- product_comparison_unit_decision(p_product_id uuid)
CREATE OR REPLACE FUNCTION fitmatch_vnext.product_comparison_unit_decision(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('found',exists(select 1 from fitmatch_vnext.products where id=p_product_id),
 'product_id',p_product_id,'eligible',coalesce((a->>'coherent_garment')::boolean,false),
 'reason',coalesce(a->>'structure_reason','AI_ANALYSIS_REQUIRED'),'analysis_id',a->>'analysis_id')
 from (select fitmatch_vnext.ai_current_analysis(p_product_id) a) q;
$function$;
