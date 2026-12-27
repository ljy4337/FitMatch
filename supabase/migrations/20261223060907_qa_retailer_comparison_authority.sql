-- Restore retailer-authoritative comparison for the standard QA app.
-- Keep the existing user-size recovery wrapper and the explicit raw AI routes.
-- Replacing existing functions preserves their owners and access grants.

DO $require_qa_baseline$
DECLARE
  drifted text;
BEGIN
  IF pg_catalog.to_regprocedure('public.fitmatch_ai_raw_reserve(uuid,uuid,text)') IS NULL
     OR pg_catalog.to_regclass('fitmatch_vnext.bugfix1012_recovery_backups') IS NULL THEN
    RAISE EXCEPTION 'The expected FitMatch QA comparison baseline is required';
  END IF;

  SELECT pg_catalog.string_agg(expected.signature, ', ' ORDER BY expected.signature)
  INTO drifted
  FROM (VALUES
      ('fitmatch_vnext.apply_closet_comparison_group(uuid,text,boolean)', 'fa8247267256e68fc1362476b2fdda5f'),
      ('fitmatch_vnext.begin_comparison(jsonb)', 'b70482930e5bb0869927497278cdf275'),
      ('fitmatch_vnext.begin_comparison_legacy_20260914(jsonb)', '745b3dfc6c24aa2d16c2e94affa23e8d'),
      ('fitmatch_vnext.canonical_measurements_for_size(uuid)', '262d7f8d41284fff788f91283f506de2'),
      ('fitmatch_vnext.canonical_measurements_for_size_with_context(uuid,jsonb)', '4193bd80f3cdb32c62d719c62cc94733'),
      ('fitmatch_vnext.canonical_measurements_for_size_with_context_before_user_recove(uuid,jsonb)', '6561d2078ae38ec239e52a1b11924d9c'),
      ('fitmatch_vnext.closet_comparison_group(uuid)', '2e0d18c75c22be8f03fcb4c609573e6e'),
      ('fitmatch_vnext.comparison_evidence_20260908(uuid,text,jsonb)', '85adc660893ff20632e920a5a4b39ad8'),
      ('fitmatch_vnext.comparison_target_context(uuid,uuid,text)', '7e7482fc9af488c9cd3d543eea342b40'),
      ('fitmatch_vnext.effective_target_classification(uuid)', '1d167a413535043c079c445b17a485cd'),
      ('fitmatch_vnext.product_comparison_group(uuid)', 'c1a807eae9f16f58ace1cbb03e9660ea'),
      ('fitmatch_vnext.product_comparison_unit_decision(uuid)', 'bd8247f3bef4c64897eeab9506c9fe23')
  ) AS expected(signature, body_fingerprint)
  LEFT JOIN pg_catalog.pg_proc deployed
    ON deployed.oid = pg_catalog.to_regprocedure(expected.signature)
  WHERE pg_catalog.md5(deployed.prosrc) IS DISTINCT FROM expected.body_fingerprint;

  IF drifted IS NOT NULL THEN
    RAISE EXCEPTION 'FitMatch QA comparison baseline changed for %', drifted;
  END IF;
END;
$require_qa_baseline$;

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
      then null else 'RETAILER_CATEGORY' end;
  end if;

  update fitmatch_vnext.closet_items
  set comparison_group_code=chosen_code,
      comparison_group_source=chosen_source,
      comparison_group_policy_version=case when chosen_code is null then null
        else 'retailer-comparison-groups-v3-seven-20260911' end,
      updated_at=now()
  where id=item_row.id and user_id=caller_id;

  return jsonb_build_object(
    'group_code',chosen_code,
    'display_name',(select display_name
      from fitmatch_catalog.comparison_groups
      where group_code=chosen_code),
    'source',chosen_source,
    'policy_version',case when chosen_code is null then null
      else 'retailer-comparison-groups-v3-seven-20260911' end
  );
end
$function$;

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
    'measurements', coalesce((select jsonb_agg(jsonb_build_object(
      'fitmatch_measurement_code', cm.fitmatch_measurement_code,
      'value', cm.value, 'unit_code', cm.unit_code,
      'value_source', cm.value_source,
      'raw_label_snapshot', cm.raw_label_snapshot
    ) order by cm.fitmatch_measurement_code)
    from fitmatch_vnext.closet_item_measurements cm
    where cm.closet_item_id = ref.id), '[]'::jsonb)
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
        'measurements', coalesce((select jsonb_agg(jsonb_build_object(
            'fitmatch_measurement_code', cm.fitmatch_measurement_code,
            'value', cm.value,
            'unit_code', cm.unit_code,
            'value_source', cm.value_source,
            'raw_label_snapshot', cm.raw_label_snapshot
        ) order by cm.fitmatch_measurement_code)
        from fitmatch_vnext.closet_item_measurements cm
        where cm.closet_item_id = ref.id), '[]'::jsonb)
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

CREATE OR REPLACE FUNCTION fitmatch_vnext.canonical_measurements_for_size(p_product_size_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with raw_rows as (
    select m.*, p.source_code, p.garment_type_code, gt.category_code
    from fitmatch_vnext.product_size_measurements m
    join fitmatch_vnext.product_sizes ps on ps.id = m.product_size_id
    join fitmatch_vnext.product_variants pv on pv.id = ps.variant_id
    join fitmatch_vnext.products p on p.id = pv.product_id
    left join fitmatch_vnext.garment_types gt
      on gt.garment_type_code = p.garment_type_code
    where m.product_size_id = p_product_size_id
      and m.is_current
      and m.raw_value > 0
), decisions as (
    select r.*,
           fitmatch_vnext.resolve_measurement(
               r.source_code, r.parser_code, r.raw_code, r.raw_label,
               r.garment_type_code, r.category_code, r.raw_value
           ) decision
    from raw_rows r
), resolved as (
    select *, decision ->> 'fitmatch_measurement_code' canonical_code,
           (decision ->> 'canonical_value')::numeric canonical_value
    from decisions
    where decision ->> 'resolution_status' = 'RESOLVED'
), conflicts as (
    select canonical_code
    from resolved
    group by canonical_code
    having count(distinct canonical_value) > 1
)
select jsonb_build_object(
    'product_size_id', p_product_size_id,
    'resolver_version', 'fitmatch-vnext-measurement-resolver-v1',
    'measurements', coalesce((
        select jsonb_agg(
            jsonb_build_object(
                'product_size_measurement_id', r.id,
                'fitmatch_measurement_code', r.canonical_code,
                'value', r.canonical_value,
                'unit_code', r.decision ->> 'canonical_unit_code',
                'basis_code', r.decision ->> 'canonical_basis_code',
                'source_measurement_code', r.decision ->> 'source_measurement_code',
                'resolution_path', r.decision ->> 'resolution_path',
                'raw_evidence_fingerprint', r.evidence_fingerprint
            ) order by r.canonical_code, r.id
        )
        from resolved r
        where not exists (
            select 1 from conflicts c where c.canonical_code = r.canonical_code
        )
    ), '[]'::jsonb),
    'raw_measurement_count', (select count(*) from raw_rows),
    'unresolved_count', (select count(*) from decisions
        where decision ->> 'resolution_status' <> 'RESOLVED'),
    'semantic_conflict_count', (select count(*) from conflicts)
);
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.canonical_measurements_for_size_with_context_before_user_recove(p_product_size_id uuid, p_effective_classification jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
    actual_product_id uuid;
    context_source text;
begin
    select pv.product_id into actual_product_id
    from fitmatch_vnext.product_sizes ps
    join fitmatch_vnext.product_variants pv on pv.id = ps.variant_id
    where ps.id = p_product_size_id;

    if actual_product_id is null then
        raise exception 'Product size not found';
    end if;

    if actual_product_id is distinct from
       (p_effective_classification ->> 'product_id')::uuid then
        raise exception 'Measurement context product mismatch';
    end if;

    context_source := p_effective_classification ->> 'effective_source';
    if context_source = 'GLOBAL_CONFIRMED' then
        return fitmatch_vnext.canonical_measurements_for_size(p_product_size_id);
    end if;

    if context_source not in ('USER_EXPLICIT', 'CATEGORY_GROUP') then
        return jsonb_build_object(
            'product_size_id', p_product_size_id,
            'resolver_version', 'fitmatch-vnext-measurement-resolver-v1',
            'measurements', '[]'::jsonb,
            'raw_measurement_count', 0,
            'unresolved_count', 0,
            'semantic_conflict_count', 0,
            'classification_context_source', context_source
        );
    end if;

    -- Product-native aliases decide semantics first.  A verified context
    -- fallback is retained only for truly UNMAPPED native rows, preserving
    -- the existing detailed-category-missing recovery path without allowing a
    -- comparison group to overwrite a resolved raw measurement.
    return (
        with raw_rows as (
            select m.*, p.source_code,
                   p.garment_type_code native_garment_type_code,
                   native_gt.category_code native_category_code,
                   p_effective_classification ->> 'garment_type_code' context_garment_type_code,
                   p_effective_classification ->> 'category_code' context_category_code
            from fitmatch_vnext.product_size_measurements m
            join fitmatch_vnext.product_sizes ps on ps.id = m.product_size_id
            join fitmatch_vnext.product_variants pv on pv.id = ps.variant_id
            join fitmatch_vnext.products p on p.id = pv.product_id
            left join fitmatch_vnext.garment_types native_gt
              on native_gt.garment_type_code = p.garment_type_code
            where m.product_size_id = p_product_size_id and m.is_current
      and m.raw_value > 0
        ), decisions as (
            select r.*,
                   fitmatch_vnext.resolve_measurement(
                     r.source_code, r.parser_code, r.raw_code, r.raw_label,
                     r.native_garment_type_code, r.native_category_code, r.raw_value
                   ) native_decision,
                   fitmatch_vnext.resolve_measurement(
                     r.source_code, r.parser_code, r.raw_code, r.raw_label,
                     r.context_garment_type_code, r.context_category_code, r.raw_value
                   ) context_decision
            from raw_rows r
        ), selected as (
            select d.*,
                   case when d.native_decision ->> 'resolution_status' = 'UNMAPPED'
                         and d.context_decision ->> 'resolution_status' = 'RESOLVED'
                        then d.context_decision
                        else d.native_decision
                   end decision
            from decisions d
        ), resolved as (
            select *, decision ->> 'fitmatch_measurement_code' canonical_code,
                   (decision ->> 'canonical_value')::numeric canonical_value
            from selected
            where decision ->> 'resolution_status' = 'RESOLVED'
        ), conflicts as (
            select canonical_code from resolved group by canonical_code
            having count(distinct canonical_value) > 1
        )
        select jsonb_build_object(
            'product_size_id', p_product_size_id,
            'resolver_version', 'fitmatch-vnext-measurement-resolver-v1',
            'measurements', coalesce((select jsonb_agg(jsonb_build_object(
                'product_size_measurement_id', r.id,
                'fitmatch_measurement_code', r.canonical_code,
                'value', r.canonical_value,
                'unit_code', r.decision ->> 'canonical_unit_code',
                'basis_code', r.decision ->> 'canonical_basis_code',
                'source_measurement_code', r.decision ->> 'source_measurement_code',
                'resolution_path', r.decision ->> 'resolution_path',
                'raw_evidence_fingerprint', r.evidence_fingerprint
            ) order by r.canonical_code, r.id)
            from resolved r
            where not exists (select 1 from conflicts c
                              where c.canonical_code = r.canonical_code)),
                '[]'::jsonb),
            'raw_measurement_count', (select count(*) from raw_rows),
            'unresolved_count', (select count(*) from selected
                where decision ->> 'resolution_status' <> 'RESOLVED'),
            'semantic_conflict_count', (select count(*) from conflicts),
            'classification_context_source', context_source
        )
    );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.closet_comparison_group(p_closet_item_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  caller_id uuid := auth.uid();
  item_row fitmatch_vnext.closet_items%rowtype;
begin
  if caller_id is null then raise exception 'Authentication required'; end if;
  select * into item_row from fitmatch_vnext.closet_items ci
  where ci.id=p_closet_item_id and ci.user_id=caller_id and ci.deleted_at is null;
  if not found then return null; end if;
  return jsonb_build_object(
    'group_code', item_row.comparison_group_code,
    'display_name', (select display_name from fitmatch_catalog.comparison_groups
      where group_code=item_row.comparison_group_code),
    'source', item_row.comparison_group_source,
    'policy_version', item_row.comparison_group_policy_version
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.comparison_evidence_20260908(p_reference_closet_item_id uuid, p_policy text, p_canonical jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with target_rows as (
    select e->>'fitmatch_measurement_code' code,
           e->>'source_measurement_code' source_code,
           (e->>'value')::numeric value,
           lower(e->>'unit_code') unit,
           e->>'basis_code' basis
    from jsonb_array_elements(coalesce(p_canonical->'measurements','[]'::jsonb)) e
    where coalesce((p_canonical->>'semantic_conflict_count')::integer,0)=0
), targets as (
    select code, min(source_code) source_code,
           count(distinct source_code) source_count, min(value) value,
           min(unit) unit, min(basis) basis
    from target_rows
    group by code
    having count(distinct (value,unit,basis))=1
), canonical_evidence as (
    select cm.fitmatch_measurement_code measurement_code,
           r.value reference_value, t.value target_value,
           t.value-r.value difference, abs(t.value-r.value) absolute_difference,
           fm.canonical_unit_code unit_code, fm.canonical_basis_code basis_code,
           cm.weight, cm.requirement_mode, cm.priority,
           fm.body_region_code
    from fitmatch_vnext.comparison_metrics cm
    join fitmatch_vnext.fitmatch_measurements fm
      on fm.measurement_code=cm.fitmatch_measurement_code and fm.is_active
    join fitmatch_vnext.closet_item_measurements r
      on r.closet_item_id=p_reference_closet_item_id
     and r.fitmatch_measurement_code=cm.fitmatch_measurement_code
    join fitmatch_vnext.closet_items ci
      on ci.id=r.closet_item_id and ci.deleted_at is null
     and ci.user_id=auth.uid()
    join targets t on t.code=cm.fitmatch_measurement_code
    where cm.comparison_policy_code=p_policy and cm.is_active
      and cm.metric_mode='CANONICAL'
      and r.value>0 and r.value::text not in ('NaN','Infinity','-Infinity')
      and t.value>0 and t.value::text not in ('NaN','Infinity','-Infinity')
      and cm.weight>0 and cm.weight::text not in ('NaN','Infinity','-Infinity')
      and lower(r.unit_code)=lower(fm.canonical_unit_code)
      and t.unit=lower(fm.canonical_unit_code)
      and t.basis=fm.canonical_basis_code
), native_candidates as (
    select smm.fitmatch_measurement_code measurement_code,
           r.value reference_value, t.value target_value,
           t.value-r.value difference, abs(t.value-r.value) absolute_difference,
           fm.canonical_unit_code unit_code, fm.canonical_basis_code basis_code,
           cm.weight, cm.requirement_mode, cm.priority,
           fm.body_region_code,
           row_number() over (
               partition by fm.body_region_code
               order by cm.priority, cm.source_measurement_code
           ) choice_rank
    from fitmatch_vnext.comparison_metrics cm
    join fitmatch_vnext.source_measurements sm
      on sm.source_measurement_code=cm.source_measurement_code
     and sm.is_active and sm.is_comparable
    join fitmatch_vnext.source_measurement_mappings smm
      on smm.source_measurement_code=sm.source_measurement_code
     and smm.is_active and smm.is_verified
     and smm.scale_factor=1 and smm.offset_value=0
    join fitmatch_vnext.fitmatch_measurements fm
      on fm.measurement_code=smm.fitmatch_measurement_code and fm.is_active
     and fm.canonical_basis_code=sm.measurement_basis_code
     and fm.representation_code=sm.representation_code
    join fitmatch_vnext.closet_item_measurements r
      on r.closet_item_id=p_reference_closet_item_id
     and r.fitmatch_measurement_code=smm.fitmatch_measurement_code
     and coalesce(r.source_measurement_code_snapshot,
                  r.source_measurement_code)=cm.source_measurement_code
    join fitmatch_vnext.closet_items ci
      on ci.id=r.closet_item_id and ci.deleted_at is null
     and ci.user_id=auth.uid()
    join fitmatch_vnext.products reference_product
      on reference_product.id=ci.product_id
     and reference_product.source_code=sm.source_code
    join fitmatch_vnext.product_sizes target_size
      on target_size.id=(p_canonical->>'product_size_id')::uuid
    join fitmatch_vnext.product_variants target_variant
      on target_variant.id=target_size.variant_id
    join fitmatch_vnext.products target_product
      on target_product.id=target_variant.product_id
     and target_product.source_code=sm.source_code
    join targets t
      on t.code=smm.fitmatch_measurement_code
     and t.source_code=cm.source_measurement_code
     and t.source_count=1
    where cm.comparison_policy_code=p_policy and cm.is_active
      and cm.metric_mode='SOURCE_NATIVE_OVERRIDE'
      and r.value>0 and r.value::text not in ('NaN','Infinity','-Infinity')
      and t.value>0 and t.value::text not in ('NaN','Infinity','-Infinity')
      and cm.weight>0 and cm.weight::text not in ('NaN','Infinity','-Infinity')
      and lower(r.unit_code)=lower(fm.canonical_unit_code)
      and t.unit=lower(fm.canonical_unit_code)
      and t.basis=fm.canonical_basis_code
      and exists (
          select 1
          from fitmatch_vnext.comparison_metrics policy_metric
          join fitmatch_vnext.fitmatch_measurements policy_measurement
            on policy_measurement.measurement_code=policy_metric.fitmatch_measurement_code
           and policy_measurement.is_active
          where policy_metric.comparison_policy_code=p_policy
            and policy_metric.metric_mode='CANONICAL'
            and policy_metric.is_active
            and policy_measurement.body_region_code=fm.body_region_code
      )
      and not exists (
          select 1 from canonical_evidence existing
          where existing.body_region_code=fm.body_region_code
      )
), evidence as (
    select measurement_code, reference_value, target_value, difference,
           absolute_difference, unit_code, basis_code, weight,
           requirement_mode, priority
    from canonical_evidence
    union all
    select measurement_code, reference_value, target_value, difference,
           absolute_difference, unit_code, basis_code, weight,
           requirement_mode, priority
    from native_candidates where choice_rank=1
)
select coalesce(jsonb_agg(to_jsonb(e) order by priority,measurement_code),'[]'::jsonb)
from evidence e;
$function$;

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
  authority_version constant text := 'fitmatch-vnext-session-group-context-v1';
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
       or source_value not in ('RETAILER_CATEGORY', 'PRODUCT_OVERRIDE') then
      raise exception 'Invalid comparison group mapping source' using errcode = '22023';
    end if;
  else
    source_value := 'SESSION_USER_SELECTED';
  end if;
  authority_fingerprint := encode(extensions.digest(concat_ws('|',
    product_row.id::text,
    coalesce(p_target_variant_id::text, 'none'),
    grouped->>'group_code',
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

CREATE OR REPLACE FUNCTION fitmatch_vnext.product_comparison_group(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  product_row fitmatch_vnext.products%rowtype;
  mapping_row record;
  legacy_zara_key text;
begin
  select * into product_row
  from fitmatch_vnext.products p where p.id = p_product_id;
  if not found then return null; end if;

  select o.group_code, o.disposition, o.source_category_key,
         'PRODUCT_OVERRIDE'::text as mapping_source
    into mapping_row
  from fitmatch_catalog.product_comparison_group_overrides o
  where o.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
    and o.source_code = product_row.source_code
    and o.external_product_id = product_row.source_product_key
  limit 1;

  if not found then
    if product_row.source_code='zara'
       and nullif(product_row.source_extra->>'family_id','') is not null
       and nullif(product_row.source_extra->>'subfamily_id','') is not null then
      legacy_zara_key := 'zara-legacy:'
        || (product_row.source_extra->>'family_id') || ':'
        || (product_row.source_extra->>'subfamily_id');
    end if;

    select m.group_code, m.disposition, m.source_category_key,
           'RETAILER_CATEGORY'::text as mapping_source
      into mapping_row
    from fitmatch_catalog.source_category_comparison_groups m
    where m.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
      and m.source_code = product_row.source_code
      and (
        -- Exact official category IDs precede presentation-path compatibility.
        (product_row.source_code = 'zara'
         and product_row.source_extra #>> '{structured_facts,retailer_api,details,product,id}' = product_row.source_product_key
         and m.source_category_key = concat('zara:',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,section}', ':',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,familyId}', ':',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,subfamilyId}'))
        or array_to_string(m.category_path, ' > ') =
          product_row.source_extra ->> 'source_category_path'
        or array_to_string(
          m.category_path[2:cardinality(m.category_path)], ' > '
        ) = product_row.source_extra ->> 'source_category_path'
        -- Exact compatibility for two verified UNIQLO breadcrumb renames.
        -- Keep original paths and product overrides; never infer from a leaf/name.
        or (
          product_row.source_code = 'uniqlo'
          and m.source_category_key in (
            'uniqlo:57892:95354:95362:95381',
            'uniqlo:57892:95354:95362:95388'
          )
          and m.category_path[1:3] =
            ARRAY['WOMEN','셔츠 & 블라우스','셔츠 & 블라우스']::text[]
          and product_row.source_extra ->> 'source_category_path' in (
            array_to_string(ARRAY['셔츠 & 블라우스 & 폴로셔츠']
              || m.category_path[3:cardinality(m.category_path)], ' > '),
            array_to_string(ARRAY['WOMEN','셔츠 & 블라우스 & 폴로셔츠']
              || m.category_path[3:cardinality(m.category_path)], ' > ')
          )
        )
        or m.source_category_key = legacy_zara_key
      )
    order by case
      when product_row.source_code = 'zara'
        and product_row.source_extra #>> '{structured_facts,retailer_api,details,product,id}' = product_row.source_product_key
        and m.source_category_key = concat('zara:',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,section}', ':',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,familyId}', ':',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,subfamilyId}') then 0
      when m.source_category_key=legacy_zara_key then 1 else 2 end
    limit 1;
  end if;

  if not found then
    return jsonb_build_object(
      'status', 'REVIEW', 'group_code', null, 'display_name', null,
      'policy_version', 'retailer-comparison-groups-v3-seven-20260911',
      'mapping_source', 'UNMAPPED'
    );
  end if;

  return jsonb_build_object(
    'status', mapping_row.disposition,
    'group_code', case when mapping_row.group_code in ('A','B','C','D','E','F','G')
      then mapping_row.group_code else null end,
    'display_name', (select g.display_name from fitmatch_catalog.comparison_groups g
      where g.group_code = mapping_row.group_code),
    'policy_version', 'retailer-comparison-groups-v3-seven-20260911',
    'mapping_source', mapping_row.mapping_source,
    'source_category_key', mapping_row.source_category_key
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.product_comparison_unit_decision(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with product_row as (
    select p.id, upper(coalesce(p.product_structure_code, 'UNKNOWN')) structure_code,
           upper(coalesce(
               p.source_extra -> 'comparison_measurement_contract' ->> 'effective_value',
               p.source_extra -> 'structured_facts' ->> 'comparison_measurement_contract',
               'ABSENT'
           )) measurement_contract
    from fitmatch_vnext.products p
    where p.id = p_product_id
), decision as (
    select p.*,
           case
             when p.structure_code = 'SET' then false
             when p.measurement_contract = 'MULTIPLE_COMPONENT' then false
             when p.structure_code in ('SINGLE','MULTIPACK','UNKNOWN')
                and p.measurement_contract = 'SINGLE_COHERENT' then true
             else false
           end eligible,
           case
             when p.structure_code = 'SET' then 'MIXED_GARMENT_SET'
             when p.measurement_contract = 'MULTIPLE_COMPONENT'
                then 'MULTIPLE_COMPONENT_MEASUREMENT_CONTRACT'
             when p.structure_code = 'SINGLE'
                and p.measurement_contract = 'SINGLE_COHERENT'
                then 'EXPLICIT_SINGLE_ONE_COHERENT_CONTRACT'
             when p.structure_code = 'SINGLE'
                then 'SINGLE_CONTRACT_UNVERIFIED'
             when p.structure_code = 'MULTIPACK'
                and p.measurement_contract = 'SINGLE_COHERENT'
                then 'HOMOGENEOUS_MULTIPACK_ONE_COHERENT_CONTRACT'
             when p.structure_code = 'UNKNOWN'
                and p.measurement_contract = 'SINGLE_COHERENT'
                then 'UNKNOWN_STRUCTURE_ONE_COHERENT_CONTRACT'
             when p.structure_code = 'MULTIPACK' then 'MULTIPACK_CONTRACT_UNVERIFIED'
             else 'STRUCTURE_OR_MEASUREMENT_CONTRACT_UNVERIFIED'
           end reason
    from product_row p
)
select coalesce((
    select jsonb_build_object(
        'found', true,
        'product_id', id,
        'product_structure_code', structure_code,
        'measurement_contract', measurement_contract,
        'eligible', eligible,
        'reason', reason
    ) from decision
), jsonb_build_object('found', false, 'eligible', false,
    'reason', 'UNKNOWN_PRODUCT'));
$function$;
