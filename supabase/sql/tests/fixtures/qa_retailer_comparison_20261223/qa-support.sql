CREATE OR REPLACE FUNCTION fitmatch_vnext.authorize_comparison_with_context(p_reference_closet_item_id uuid, p_target_product_id uuid, p_target_product_size_id uuid, p_manual_explicit boolean, p_effective_classification jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
    unit_value jsonb;
begin
    unit_value := fitmatch_vnext.product_comparison_unit_decision(
        p_target_product_id
    );
    if not coalesce((unit_value ->> 'eligible')::boolean, false) then
        return jsonb_build_object(
            'decision', 'BLOCKED', 'allowed', false, 'mode', 'NONE',
            'reason_code', 'STRUCTURALLY_NOT_COMPARABLE',
            'excluded_measurement_codes', '[]'::jsonb,
            'excluded_measurement_reasons', '[]'::jsonb,
            'reason', unit_value ->> 'reason',
            'comparison_unit', unit_value
        );
    end if;
    return fitmatch_vnext.authorize_comparison_with_context_v1(
        p_reference_closet_item_id, p_target_product_id,
        p_target_product_size_id, p_manual_explicit, p_effective_classification
    );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.authorize_comparison_with_context(p_reference_closet_item_id uuid, p_target_product_id uuid, p_target_product_size_id uuid, p_manual_explicit boolean, p_effective_classification jsonb, p_requested_group_code text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select fitmatch_vnext.authorize_comparison_with_context_v1(
    p_reference_closet_item_id, p_target_product_id,
    p_target_product_size_id, p_manual_explicit,
    p_effective_classification, p_requested_group_code
  )
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.authorize_comparison_with_context_v1(p_reference_closet_item_id uuid, p_target_product_id uuid, p_target_product_size_id uuid, p_manual_explicit boolean, p_effective_classification jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 caller_id uuid := auth.uid();
 ref fitmatch_vnext.closet_items%rowtype;
 target fitmatch_vnext.products%rowtype;
 ref_gt fitmatch_vnext.garment_types%rowtype;
 target_gt fitmatch_vnext.garment_types%rowtype;
 policy fitmatch_vnext.comparison_policies%rowtype;
 effective_value jsonb;
 unit_value jsonb;
 canonical_value jsonb;
 evidence_value jsonb;
 ref_domain text;
 target_domain text;
 audience_ok boolean;
 common_count integer := 0;
 required_count integer := 0;
 reason_code_value text := 'INVALID_AUTHORITY';
 reason_value text := 'Invalid comparison authority';
 decision_value text := 'BLOCKED';
 result_value jsonb;
BEGIN
 IF caller_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 <<evaluate_pair>>
 BEGIN
  SELECT * INTO ref FROM fitmatch_vnext.closet_items ci
  WHERE ci.id=p_reference_closet_item_id AND ci.user_id=caller_id AND ci.deleted_at IS NULL;
  IF NOT FOUND THEN
   reason_value := 'Reference is missing or not owned'; EXIT evaluate_pair;
  END IF;
  SELECT * INTO target FROM fitmatch_vnext.products p WHERE p.id=p_target_product_id;
  IF NOT FOUND THEN reason_value := 'Target product not found'; EXIT evaluate_pair; END IF;
  -- Reject forged context even when this internal entry point is called directly.
  effective_value := fitmatch_vnext.effective_target_classification(target.id);
  IF p_effective_classification IS DISTINCT FROM effective_value THEN
   reason_value := 'Stale or invalid effective classification context'; EXIT evaluate_pair;
  END IF;
  IF effective_value->>'classification_status' IS DISTINCT FROM 'CONFIRMED' THEN
   reason_code_value := 'CLASSIFICATION_REQUIRED';
   reason_value := 'Target effective classification is not CONFIRMED'; EXIT evaluate_pair;
  END IF;
  unit_value := fitmatch_vnext.product_comparison_unit_decision(target.id);
  IF NOT coalesce((unit_value->>'eligible')::boolean,false) THEN
   reason_code_value := 'STRUCTURALLY_NOT_COMPARABLE';
   reason_value := unit_value->>'reason'; EXIT evaluate_pair;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM fitmatch_vnext.comparison_product_sizes() ps
   JOIN fitmatch_vnext.product_variants pv ON pv.id=ps.variant_id
   WHERE ps.id=p_target_product_size_id AND pv.product_id=target.id) THEN
   reason_code_value := 'NO_ELIGIBLE_TARGET_SIZE';
   reason_value := 'Target size hierarchy mismatch'; EXIT evaluate_pair;
  END IF;
  SELECT * INTO ref_gt FROM fitmatch_vnext.garment_types
  WHERE garment_type_code=ref.garment_type_code AND is_active;
  SELECT * INTO target_gt FROM fitmatch_vnext.garment_types
  WHERE garment_type_code=effective_value->>'garment_type_code' AND is_active;
  IF ref_gt.garment_type_code IS NULL OR target_gt.garment_type_code IS NULL THEN
   reason_value := 'Unsupported garment'; EXIT evaluate_pair;
  END IF;
  SELECT * INTO policy FROM fitmatch_vnext.comparison_policies
  WHERE policy_code=target_gt.comparison_policy_code AND is_active;
  IF NOT FOUND THEN reason_value := 'Comparison policy unavailable'; EXIT evaluate_pair; END IF;
  ref_domain := fitmatch_vnext.comparison_domain_20260908(ref_gt.comparison_policy_code);
  target_domain := fitmatch_vnext.comparison_domain_20260908(target_gt.comparison_policy_code);
  -- Same FitMatch comparison group is required before policy evidence is evaluated.
  IF fitmatch_vnext.closet_comparison_group(ref.id)->>'group_code'
       IS DISTINCT FROM effective_value->>'comparison_group_code' THEN
    reason_code_value := 'COMPARISON_GROUP_REQUIRED';
    reason_value := 'Reference comparison group does not match target group';
    EXIT evaluate_pair;
  END IF;
  IF ref_gt.comparison_policy_code IS DISTINCT FROM target_gt.comparison_policy_code
     AND NOT (ref_domain=target_domain AND ref_domain IN ('UPPER_BODY','LOWER_BODY')) THEN
   reason_code_value := 'INCOMPATIBLE_BODY_REGION';
   reason_value := 'Comparison domains are incompatible'; EXIT evaluate_pair;
  END IF;
  -- Existing audience policy remains in force; no new audience policy is invented.
  audience_ok := CASE policy.audience_policy_code
   WHEN 'IGNORE' THEN true
   WHEN 'ADULT_ANY' THEN ref.audience_code IN ('MEN','WOMEN','UNISEX')
     AND effective_value->>'audience_code' IN ('MEN','WOMEN','UNISEX')
   WHEN 'SAME_ONLY' THEN ref.audience_code=effective_value->>'audience_code'
   ELSE ref.audience_code=effective_value->>'audience_code'
     OR ref.audience_code='UNISEX' OR effective_value->>'audience_code'='UNISEX' END;
  IF NOT coalesce(audience_ok,false) THEN
   reason_code_value := 'INCOMPATIBLE_AUDIENCE';
   reason_value := 'Audience is incompatible'; EXIT evaluate_pair;
  END IF;
  canonical_value := fitmatch_vnext.canonical_measurements_for_size_with_context(
    p_target_product_size_id,effective_value);
  IF coalesce((canonical_value->>'semantic_conflict_count')::integer,0)>0 THEN
   reason_value := 'Canonical measurement semantic conflict'; EXIT evaluate_pair;
  END IF;
  evidence_value := fitmatch_vnext.comparison_evidence_20260908(ref.id,policy.policy_code,canonical_value);
  common_count := jsonb_array_length(evidence_value);
  SELECT count(*) INTO required_count FROM jsonb_array_elements(evidence_value) e
   WHERE e->>'requirement_mode'='REQUIRED_ANY';
  IF common_count<1 THEN
   decision_value := 'MEASUREMENTS_REQUIRED'; reason_code_value := 'NO_COMMON_MEASUREMENTS';
   reason_value := 'No usable common canonical policy measurement'; EXIT evaluate_pair;
  END IF;
  -- Automatic mode requires a designated reference in the existing policy family.
  -- Axis differences are scored, not excluded or blocked, in BOTH modes.
  IF NOT coalesce(p_manual_explicit,false) AND
    (NOT coalesce(ref.is_reference,false) OR ref_gt.comparison_policy_code<>target_gt.comparison_policy_code) THEN
   reason_code_value := 'NO_AUTOMATIC_REFERENCE';
   reason_value := 'Explicit user selection is required'; EXIT evaluate_pair;
  END IF;
  IF coalesce(p_manual_explicit,false) THEN
   decision_value := 'MANUAL_EXTENDED'; reason_code_value := 'USER_SELECTED_REFERENCE';
   reason_value := 'User-selected comparison with at least one common canonical measurement';
  ELSE
   decision_value := 'AUTOMATIC'; reason_code_value := 'AUTOMATIC_MATCH';
   reason_value := 'Designated reference with at least one common canonical measurement';
  END IF;
 END evaluate_pair;
 result_value := jsonb_build_object(
  'decision',decision_value,'allowed',decision_value IN ('AUTOMATIC','MANUAL_EXTENDED'),
  'mode',CASE WHEN decision_value IN ('AUTOMATIC','MANUAL_EXTENDED') THEN decision_value ELSE 'NONE' END,
  'reason_code',reason_code_value,'reason',reason_value,
  'reference_measurement_domain',ref_domain,'target_measurement_domain',target_domain,
  'excluded_measurement_codes','[]'::jsonb,'excluded_measurement_reasons','[]'::jsonb,
  'required_measurement_codes','[]'::jsonb,'minimum_common',1,
  'common_measurement_count',common_count,'required_any_count',required_count,
  'required_any_min',0,'policy_minimum_common',policy.min_common_measurements,
  'policy_required_any_min',policy.required_any_min,
  'used_measurement_codes',coalesce((SELECT jsonb_agg(e->'measurement_code' ORDER BY e->>'measurement_code')
    FROM jsonb_array_elements(coalesce(evidence_value,'[]'::jsonb)) e),'[]'::jsonb),
  'policy_code',policy.policy_code,'policy_version',policy.policy_version,'policy_checksum',policy.policy_checksum,
  'authorization_version','fitmatch-vnext-authorization-20260908-user-policy-v1');
 IF effective_value->>'effective_source'='USER_EXPLICIT' THEN
  result_value := result_value || jsonb_build_object('classification_source','USER_EXPLICIT',
   'effective_authority_fingerprint',effective_value->>'effective_authority_fingerprint',
   'override_revision',effective_value->'override_revision');
 END IF;
 RETURN result_value;
END;
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.authorize_comparison_with_context_v1(p_reference_closet_item_id uuid, p_target_product_id uuid, p_target_product_size_id uuid, p_manual_explicit boolean, p_effective_classification jsonb, p_requested_group_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  caller_id uuid := auth.uid();
  ref fitmatch_vnext.closet_items%rowtype;
  target fitmatch_vnext.products%rowtype;
  ref_gt fitmatch_vnext.garment_types%rowtype;
  target_gt fitmatch_vnext.garment_types%rowtype;
  policy fitmatch_vnext.comparison_policies%rowtype;
  context_value jsonb;
  effective_value jsonb;
  canonical_value jsonb;
  evidence_value jsonb;
  unit_value jsonb;
  target_variant_id uuid;
  ref_domain text;
  target_domain text;
  audience_ok boolean;
  common_count integer := 0;
  reason_code_value text := 'INVALID_AUTHORITY';
  reason_value text := 'Invalid comparison authority';
  decision_value text := 'BLOCKED';
begin
  if caller_id is null then raise exception 'Authentication required'; end if;
  <<evaluate_pair>>
  begin
    select * into ref from fitmatch_vnext.closet_items ci
    where ci.id = p_reference_closet_item_id
      and ci.user_id = caller_id and ci.deleted_at is null;
    if not found then
      reason_value := 'Reference is missing or not owned'; exit evaluate_pair;
    end if;
    select * into target from fitmatch_vnext.products p
    where p.id = p_target_product_id;
    if not found then reason_value := 'Target product not found'; exit evaluate_pair; end if;

    select pv.id into target_variant_id
    from fitmatch_vnext.comparison_product_sizes() ps
    join fitmatch_vnext.product_variants pv on pv.id = ps.variant_id
    where ps.id = p_target_product_size_id and pv.product_id = target.id;
    if not found then
      reason_code_value := 'NO_ELIGIBLE_TARGET_SIZE';
      reason_value := 'Target size hierarchy mismatch'; exit evaluate_pair;
    end if;
    context_value := fitmatch_vnext.comparison_target_context(
      target.id, target_variant_id, p_requested_group_code
    );
    effective_value := context_value->'effective_classification';
    if p_effective_classification is distinct from effective_value then
      reason_value := 'Stale or invalid effective classification context';
      exit evaluate_pair;
    end if;
    if effective_value->>'classification_status' is distinct from 'CONFIRMED' then
      reason_code_value := 'CLASSIFICATION_REQUIRED';
      reason_value := 'Target effective classification is not CONFIRMED';
      exit evaluate_pair;
    end if;
    unit_value := fitmatch_vnext.product_comparison_unit_decision(target.id);
    if not coalesce((unit_value->>'eligible')::boolean, false) then
      reason_code_value := 'STRUCTURALLY_NOT_COMPARABLE';
      reason_value := unit_value->>'reason'; exit evaluate_pair;
    end if;
    select * into ref_gt from fitmatch_vnext.garment_types
    where garment_type_code = ref.garment_type_code and is_active;
    select * into target_gt from fitmatch_vnext.garment_types
    where garment_type_code = effective_value->>'garment_type_code' and is_active;
    if ref_gt.garment_type_code is null or target_gt.garment_type_code is null then
      reason_value := 'Unsupported garment'; exit evaluate_pair;
    end if;
    if fitmatch_vnext.closet_comparison_group(ref.id)->>'group_code'
       is distinct from effective_value->>'comparison_group_code' then
      reason_code_value := 'INCOMPATIBLE_BODY_REGION';
      reason_value := 'Reference comparison group does not match requested group';
      exit evaluate_pair;
    end if;
    select * into policy from fitmatch_vnext.comparison_policies
    where policy_code = target_gt.comparison_policy_code and is_active;
    if not found then reason_value := 'Comparison policy unavailable'; exit evaluate_pair; end if;

    ref_domain := fitmatch_vnext.comparison_domain_20260908(
      ref_gt.comparison_policy_code
    );
    target_domain := fitmatch_vnext.comparison_domain_20260908(
      target_gt.comparison_policy_code
    );
    if ref_gt.comparison_policy_code is distinct from target_gt.comparison_policy_code
       and not (ref_domain = target_domain and ref_domain in ('UPPER_BODY','LOWER_BODY')) then
      reason_code_value := 'INCOMPATIBLE_BODY_REGION';
      reason_value := 'Comparison domains are incompatible'; exit evaluate_pair;
    end if;
    audience_ok := case policy.audience_policy_code
      when 'IGNORE' then true
      when 'ADULT_ANY' then ref.audience_code in ('MEN','WOMEN','UNISEX')
        and effective_value->>'audience_code' in ('MEN','WOMEN','UNISEX')
      when 'SAME_ONLY' then ref.audience_code = effective_value->>'audience_code'
      else ref.audience_code = effective_value->>'audience_code'
        or ref.audience_code = 'UNISEX'
        or effective_value->>'audience_code' = 'UNISEX' end;
    if not coalesce(audience_ok, false) then
      reason_code_value := 'INCOMPATIBLE_AUDIENCE';
      reason_value := 'Audience is incompatible'; exit evaluate_pair;
    end if;

    canonical_value := fitmatch_vnext.canonical_measurements_for_session_group(
      p_target_product_size_id, effective_value
    );
    if coalesce((canonical_value->>'semantic_conflict_count')::integer, 0) > 0 then
      reason_value := 'Canonical measurement semantic conflict'; exit evaluate_pair;
    end if;
    evidence_value := fitmatch_vnext.comparison_evidence_20260908(
      ref.id, policy.policy_code, canonical_value
    );
    common_count := jsonb_array_length(evidence_value);
    if common_count < 1 then
      decision_value := 'MEASUREMENTS_REQUIRED';
      reason_code_value := 'NO_COMMON_MEASUREMENTS';
      reason_value := 'No usable common canonical policy measurement';
      exit evaluate_pair;
    end if;
    if not coalesce(p_manual_explicit, false) then
      reason_code_value := 'NO_AUTOMATIC_REFERENCE';
      reason_value := 'Explicit user selection is required'; exit evaluate_pair;
    end if;
    decision_value := 'MANUAL_EXTENDED';
    reason_code_value := 'USER_SELECTED_REFERENCE';
    reason_value := 'User-selected comparison with server-validated session group';
  end evaluate_pair;

  return jsonb_build_object(
    'decision', decision_value,
    'allowed', decision_value = 'MANUAL_EXTENDED',
    'mode', case when decision_value = 'MANUAL_EXTENDED'
      then decision_value else 'NONE' end,
    'reason_code', reason_code_value,
    'reason', reason_value,
    'reference_measurement_domain', ref_domain,
    'target_measurement_domain', target_domain,
    'excluded_measurement_codes', '[]'::jsonb,
    'excluded_measurement_reasons', '[]'::jsonb,
    'required_measurement_codes', '[]'::jsonb,
    'minimum_common', 1,
    'common_measurement_count', common_count,
    'policy_code', policy.policy_code,
    'policy_version', policy.policy_version,
    'policy_checksum', policy.policy_checksum,
    'classification_source', effective_value->>'effective_source',
    'effective_authority_fingerprint',
      effective_value->>'effective_authority_fingerprint',
    'override_revision', effective_value->'override_revision',
    'target_comparison_group', context_value->'target_comparison_group',
    'authorization_version', 'fitmatch-vnext-session-group-authorization-v1'
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.canonical_measurements_for_session_group(p_product_size_id uuid, p_effective_classification jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_effective_classification->>'effective_source'
     is distinct from 'SESSION_USER_SELECTED' then
    raise exception 'Session comparison-group measurement context required';
  end if;

  -- The existing CATEGORY_GROUP resolver already performs the canonical
  -- source-alias, unit, and semantic-conflict checks. Only its transient
  -- dispatch source is adapted; the returned/session authority stays intact.
  return fitmatch_vnext.canonical_measurements_for_size_with_context(
    p_product_size_id,
    p_effective_classification || jsonb_build_object(
      'effective_source', 'CATEGORY_GROUP'
    )
  ) || jsonb_build_object(
    'classification_context_source', 'SESSION_USER_SELECTED'
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.comparison_group_tuple(p_product_id uuid, p_requested_group_code text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p fitmatch_vnext.products%rowtype;
  resolved jsonb;
  code text;
  garment text;
  category text;
begin
  select * into p from fitmatch_vnext.products where id=p_product_id;
  if not found then return null; end if;
  resolved:=fitmatch_vnext.product_comparison_group(p.id);
  code:=coalesce(nullif(btrim(p_requested_group_code),''),resolved->>'group_code');
  -- SQL NOT IN alone does not reject NULL for an unmapped category.
  if code is null or code not in ('A','B','C','D','E','F','G') then
    return null;
  end if;
  garment:=case code
    when 'A' then 'comparison_group_top'
    when 'B' then 'comparison_group_outerwear'
    when 'C' then 'comparison_group_bottom'
    when 'D' then 'comparison_group_skirt'
    when 'E' then 'comparison_group_onepiece'
    when 'F' then 'comparison_group_innerwear'
    when 'G' then 'comparison_group_homewear' end;
  select category_code into category from fitmatch_vnext.garment_types
  where garment_type_code=garment;
  return jsonb_build_object(
    'group_code',code,'category_code',category,'garment_type_code',garment,
    'audience_code',case when p.audience_code in ('MEN','WOMEN','UNISEX','KIDS','BABY')
      then p.audience_code else 'UNKNOWN' end,
    'sleeve_length_code',null,'lower_length_code',null,'body_length_code',null,
    'policy_version','retailer-comparison-groups-v3-seven-20260911'
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.comparison_history()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
    caller_id uuid := auth.uid();
begin
    if caller_id is null then raise exception 'Authentication required'; end if;
    return coalesce((
        select jsonb_agg(
            to_jsonb(comparison_value) || jsonb_build_object(
                'recommended_product_size_id',coalesce(comparison_value.recommended_product_size_id,comparison_value.recommended_user_recovery_size_id),
                'reference_client_item_id', closet_value.client_item_id,
                'target_source_product_key', product_value.source_product_key,
                'target_category_code', garment_value.category_code
            )
            order by comparison_value.created_at desc, comparison_value.id
        )
        from fitmatch_vnext.comparisons comparison_value
        left join fitmatch_vnext.comparison_result_heads head
          on head.user_id = comparison_value.user_id
         and head.target_product_id = comparison_value.target_product_id
         and head.comparison_id = comparison_value.id
        left join fitmatch_vnext.closet_items closet_value
          on closet_value.id = comparison_value.reference_closet_item_id
         and closet_value.user_id = comparison_value.user_id
        left join fitmatch_vnext.products product_value
          on product_value.id = comparison_value.target_product_id
        left join fitmatch_vnext.garment_types garment_value
          on garment_value.garment_type_code = product_value.garment_type_code
        where comparison_value.user_id = caller_id
          and comparison_value.deleted_at is null
          and (
              comparison_value.result_status <> 'COMPLETED'
              or head.comparison_id is not null
          )
    ), '[]'::jsonb);
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.comparison_product_sizes(p_include_inactive boolean DEFAULT false)
 RETURNS SETOF fitmatch_vnext.product_sizes
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select ps.* from fitmatch_vnext.product_sizes ps
 union all
 select r.recovery_size_id,r.variant_id,'user-recovery:'||r.request_id::text,r.size_label,
 null::text,'UNKNOWN'::text,2147483647,r.created_at,r.created_at,r.created_at
 from fitmatch_vnext.user_size_recoveries r
 where r.owner_id=auth.uid() and r.official_size_id is null
 and (p_include_inactive or exists(select 1 from fitmatch_vnext.active_user_size_recoveries a
 where a.owner_id=r.owner_id and a.product_id=r.product_id and a.variant_id=r.variant_id and a.request_id=r.request_id))
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.eligible_candidate_sizes(p_reference_closet_item_id uuid, p_target_product_id uuid, p_target_variant_id uuid, p_manual_explicit boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
    caller_id uuid := auth.uid();
    reference_row fitmatch_vnext.closet_items%rowtype;
    target_row fitmatch_vnext.products%rowtype;
    effective_value jsonb;
    size_row record;
    canonical_value jsonb;
    authorization_value jsonb;
    comparison_measurements_value jsonb;
    candidates_value jsonb := '[]'::jsonb;
    fingerprint_candidates_value jsonb := '[]'::jsonb;
    candidate_value jsonb;
    total_size_count_value integer := 0;
    available_count_value integer := 0;
    sold_out_count_value integer := 0;
    unknown_count_value integer := 0;
    expired_available_count_value integer := 0;
    semantic_conflict_count_value integer := 0;
    authorization_rejected_count_value integer := 0;
    authority_fingerprint_value text;
    authority_version_value text;
    rejected_reason_code_value text;
begin
    if caller_id is null then
        raise exception 'Authentication required';
    end if;

    select * into reference_row
    from fitmatch_vnext.closet_items ci
    where ci.id = p_reference_closet_item_id
      and ci.user_id = caller_id
      and ci.deleted_at is null;

    if not found then
        raise exception 'Reference is missing or not owned';
    end if;

    select * into target_row
    from fitmatch_vnext.products p
    where p.id = p_target_product_id;

    if not found then
        raise exception 'Target product not found';
    end if;

    effective_value := fitmatch_vnext.effective_target_classification(
        target_row.id
    );

    if effective_value ->> 'classification_status' <> 'CONFIRMED' then
        return jsonb_build_object(
            'allowed', false,
            'decision', 'BLOCKED',
            'reason', 'Target effective classification is not CONFIRMED',
            'effective_classification', effective_value,
            'authorized_candidate_product_size_ids', '[]'::jsonb,
            'candidates', '[]'::jsonb,
            'candidate_authority_version', 'fitmatch-vnext-candidates-20260908-effective-v1'
        );
    end if;

    if not exists (
        select 1
        from fitmatch_vnext.product_variants pv
        where pv.id = p_target_variant_id
          and pv.product_id = p_target_product_id
    ) then
        raise exception 'Target variant hierarchy mismatch';
    end if;

    for size_row in
        select
            ps.id as product_size_id,
            ps.size_label,
            ps.sort_order,
            availability.availability_status,
            availability.observed_at as availability_observed_at,
            availability.valid_until as availability_valid_until,
            availability.evidence_fingerprint as availability_evidence_fingerprint
        from fitmatch_vnext.comparison_product_sizes() ps
        left join lateral (
            select
                o.availability_status,
                o.observed_at,
                o.valid_until,
                o.evidence_fingerprint
            from fitmatch_vnext.size_availability_observations o
            where o.product_size_id = ps.id
            order by o.observed_at desc, o.id desc
            limit 1
        ) availability on true
        where ps.variant_id = p_target_variant_id
        order by ps.sort_order, ps.id
    loop
        total_size_count_value := total_size_count_value + 1;

        -- Inventory is diagnostic/presentation data only.
        -- IMPORTANT: no inventory state below is allowed to `continue` the loop.
        case size_row.availability_status
            when 'AVAILABLE' then
                available_count_value := available_count_value + 1;
            when 'SOLD_OUT' then
                sold_out_count_value := sold_out_count_value + 1;
            else
                unknown_count_value := unknown_count_value + 1;
        end case;

        if size_row.availability_status = 'AVAILABLE'
           and (
               size_row.availability_valid_until is null
               or size_row.availability_valid_until < now()
           ) then
            expired_available_count_value := expired_available_count_value + 1;
        end if;

        canonical_value :=
            fitmatch_vnext.canonical_measurements_for_size_with_context(
                size_row.product_size_id,
                effective_value
            );

        if coalesce(
            (canonical_value ->> 'semantic_conflict_count')::integer,
            0
        ) > 0 then
            semantic_conflict_count_value :=
                semantic_conflict_count_value + 1;
            continue;
        end if;

        authorization_value :=
            fitmatch_vnext.authorize_comparison_with_context(
                reference_row.id,
                target_row.id,
                size_row.product_size_id,
                p_manual_explicit,
                effective_value
            );

        if not coalesce(
            (authorization_value ->> 'allowed')::boolean,
            false
        ) then
            rejected_reason_code_value := coalesce(rejected_reason_code_value, authorization_value->>'reason_code');
            authorization_rejected_count_value :=
                authorization_rejected_count_value + 1;
            continue;
        end if;

        comparison_measurements_value :=
            fitmatch_vnext.comparison_evidence_20260908(
                reference_row.id, authorization_value ->> 'policy_code', canonical_value
            );
        if jsonb_array_length(comparison_measurements_value) < 1 then
            authorization_rejected_count_value := authorization_rejected_count_value + 1;
            continue;
        end if;

        candidate_value := jsonb_build_object(
            'product_size_id', size_row.product_size_id,
            'size_label', size_row.size_label,
            'availability', jsonb_build_object(
                'status', size_row.availability_status,
                'observed_at', size_row.availability_observed_at,
                'valid_until', size_row.availability_valid_until,
                'evidence_fingerprint',
                    size_row.availability_evidence_fingerprint
            ),
            'canonical_measurements', canonical_value,
            'comparison_measurements', comparison_measurements_value,
            'authorization', authorization_value
        );

        candidate_value := candidate_value || fitmatch_vnext.user_size_recovery_metadata(size_row.product_size_id);

        candidates_value :=
            candidates_value || jsonb_build_array(candidate_value);

        -- Candidate authority intentionally excludes inventory metadata.
        -- A SOLD_OUT <-> AVAILABLE change must not invalidate fit authority.
        fingerprint_candidates_value :=
            fingerprint_candidates_value || jsonb_build_array(
                jsonb_build_object(
                    'product_size_id', size_row.product_size_id,
                    'size_label', size_row.size_label,
                    'canonical_measurements', canonical_value,
                    'comparison_measurements', comparison_measurements_value,
                    'authorization', authorization_value
                )
            );
    end loop;

    if effective_value ->> 'effective_source' = 'GLOBAL_CONFIRMED' then
        authority_version_value := 'fitmatch-vnext-candidates-20260908-global-v1';
        authority_fingerprint_value := encode(
            extensions.digest(
                concat_ws(
                    '|',
                    reference_row.id::text,
                    target_row.id::text,
                    p_target_variant_id::text,
                    p_manual_explicit::text,
                    fingerprint_candidates_value::text,
                    authority_version_value
                ),
                'sha256'
            ),
            'hex'
        );
    else
        authority_version_value := 'fitmatch-vnext-candidates-20260908-effective-v1';
        authority_fingerprint_value := encode(
            extensions.digest(
                concat_ws(
                    '|',
                    reference_row.id::text,
                    target_row.id::text,
                    p_target_variant_id::text,
                    p_manual_explicit::text,
                    effective_value ->> 'effective_authority_fingerprint',
                    effective_value ->> 'override_revision',
                    fingerprint_candidates_value::text,
                    authority_version_value
                ),
                'sha256'
            ),
            'hex'
        );
    end if;

    return jsonb_build_object(
        'allowed', jsonb_array_length(candidates_value) > 0,
        'decision', case
            when jsonb_array_length(candidates_value) > 0 then
                coalesce(
                    candidates_value -> 0 -> 'authorization' ->> 'decision',
                    'BLOCKED'
                )
            else 'BLOCKED'
        end,
        'reason_code', case when jsonb_array_length(candidates_value)>0
            then candidates_value->0->'authorization'->>'reason_code'
            else coalesce(rejected_reason_code_value,'NO_ELIGIBLE_TARGET_SIZE') end,
        'mode', case
            when jsonb_array_length(candidates_value) > 0 then
                coalesce(
                    candidates_value -> 0 -> 'authorization' ->> 'mode',
                    'NONE'
                )
            else 'NONE'
        end,
        'reason', case
            when jsonb_array_length(candidates_value) > 0
                then 'Database-generated eligible candidate set'
            when total_size_count_value = 0
                then 'Target variant has no sizes'
            when semantic_conflict_count_value > 0
                then 'Canonical measurement semantic conflict'
            else 'No size satisfies comparison authorization and measurement minimums'
        end,
        'reference_closet_item_id', reference_row.id,
        'target_product_id', target_row.id,
        'target_variant_id', p_target_variant_id,
        'manual_explicit', p_manual_explicit,
        'classification_source', effective_value ->> 'effective_source',
        'effective_authority_fingerprint',
            effective_value ->> 'effective_authority_fingerprint',
        'override_revision', effective_value -> 'override_revision',
        'authorized_candidate_product_size_ids', coalesce((
            select jsonb_agg(candidate -> 'product_size_id')
            from jsonb_array_elements(candidates_value) candidate
        ), '[]'::jsonb),
        'candidates', candidates_value,
        'diagnostics', jsonb_build_object(
            'total_size_count', total_size_count_value,
            'latest_available_count', available_count_value,
            'latest_sold_out_count', sold_out_count_value,
            'latest_unknown_or_missing_count', unknown_count_value,
            'expired_or_unbounded_available_count',
                expired_available_count_value,
            'semantic_conflict_count', semantic_conflict_count_value,
            'authorization_rejected_count',
                authorization_rejected_count_value,
            'inventory_ignored_for_eligibility', true
        ),
        'candidate_authority_fingerprint', authority_fingerprint_value,
        'candidate_authority_version', authority_version_value
    );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.eligible_candidate_sizes(p_reference_closet_item_id uuid, p_target_product_id uuid, p_target_variant_id uuid, p_manual_explicit boolean, p_requested_group_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  caller_id uuid := auth.uid();
  reference_row fitmatch_vnext.closet_items%rowtype;
  context_value jsonb;
  effective_value jsonb;
  size_row record;
  canonical_value jsonb;
  authorization_value jsonb;
  comparison_measurements_value jsonb;
  candidates_value jsonb := '[]'::jsonb;
  fingerprint_candidates_value jsonb := '[]'::jsonb;
  candidate_value jsonb;
  semantic_conflict_count_value integer := 0;
  rejected_reason_code_value text;
  authority_version_value constant text :=
    'fitmatch-vnext-session-group-candidates-v1';
  authority_fingerprint_value text;
begin
  if p_requested_group_code is null then
    return fitmatch_vnext.eligible_candidate_sizes(
      p_reference_closet_item_id, p_target_product_id,
      p_target_variant_id, p_manual_explicit
    );
  end if;
  if caller_id is null then raise exception 'Authentication required'; end if;
  select * into reference_row from fitmatch_vnext.closet_items ci
  where ci.id = p_reference_closet_item_id
    and ci.user_id = caller_id and ci.deleted_at is null;
  if not found then raise exception 'Reference is missing or not owned'; end if;

  context_value := fitmatch_vnext.comparison_target_context(
    p_target_product_id, p_target_variant_id, p_requested_group_code
  );
  effective_value := context_value->'effective_classification';
  if effective_value->>'classification_status' is distinct from 'CONFIRMED' then
    return jsonb_build_object(
      'allowed', false, 'decision', 'BLOCKED',
      'reason_code', 'CLASSIFICATION_REQUIRED',
      'reason', 'Target comparison context is not confirmed',
      'authorized_candidate_product_size_ids', '[]'::jsonb,
      'candidates', '[]'::jsonb,
      'target_comparison_group', context_value->'target_comparison_group'
    );
  end if;

  for size_row in
    select ps.id as product_size_id, ps.size_label, ps.sort_order,
      availability.availability_status,
      availability.observed_at as availability_observed_at,
      availability.valid_until as availability_valid_until,
      availability.evidence_fingerprint as availability_evidence_fingerprint
    from fitmatch_vnext.comparison_product_sizes() ps
    left join lateral (
      select o.availability_status, o.observed_at, o.valid_until,
        o.evidence_fingerprint
      from fitmatch_vnext.size_availability_observations o
      where o.product_size_id = ps.id
      order by o.observed_at desc, o.id desc limit 1
    ) availability on true
    where ps.variant_id = p_target_variant_id
    order by ps.sort_order, ps.id
  loop
    canonical_value := fitmatch_vnext.canonical_measurements_for_session_group(
      size_row.product_size_id, effective_value
    );
    if coalesce((canonical_value->>'semantic_conflict_count')::integer, 0) > 0 then
      semantic_conflict_count_value := semantic_conflict_count_value + 1;
      continue;
    end if;
    authorization_value := fitmatch_vnext.authorize_comparison_with_context(
      reference_row.id, p_target_product_id, size_row.product_size_id,
      p_manual_explicit, effective_value, p_requested_group_code
    );
    if not coalesce((authorization_value->>'allowed')::boolean, false) then
      rejected_reason_code_value := coalesce(
        rejected_reason_code_value, authorization_value->>'reason_code'
      );
      continue;
    end if;
    comparison_measurements_value := fitmatch_vnext.comparison_evidence_20260908(
      reference_row.id, authorization_value->>'policy_code', canonical_value
    );
    if jsonb_array_length(comparison_measurements_value) < 1 then continue; end if;
    candidate_value := jsonb_build_object(
      'product_size_id', size_row.product_size_id,
      'size_label', size_row.size_label,
      'availability', jsonb_build_object(
        'status', size_row.availability_status,
        'observed_at', size_row.availability_observed_at,
        'valid_until', size_row.availability_valid_until,
        'evidence_fingerprint', size_row.availability_evidence_fingerprint
      ),
      'canonical_measurements', canonical_value,
      'comparison_measurements', comparison_measurements_value,
      'authorization', authorization_value
    );
    candidate_value := candidate_value || fitmatch_vnext.user_size_recovery_metadata(size_row.product_size_id);
    candidates_value := candidates_value || jsonb_build_array(candidate_value);
    fingerprint_candidates_value := fingerprint_candidates_value
      || jsonb_build_array(candidate_value - 'availability');
  end loop;

  authority_fingerprint_value := encode(extensions.digest(concat_ws('|',
    reference_row.id::text, p_target_product_id::text,
    p_target_variant_id::text, p_manual_explicit::text,
    effective_value->>'effective_authority_fingerprint',
    fingerprint_candidates_value::text, authority_version_value
  ), 'sha256'), 'hex');

  return jsonb_build_object(
    'allowed', jsonb_array_length(candidates_value) > 0,
    'decision', case when jsonb_array_length(candidates_value) > 0
      then 'MANUAL_EXTENDED' else 'BLOCKED' end,
    'reason_code', case when jsonb_array_length(candidates_value) > 0
      then 'USER_SELECTED_REFERENCE'
      else coalesce(rejected_reason_code_value, 'NO_ELIGIBLE_TARGET_SIZE') end,
    'mode', case when jsonb_array_length(candidates_value) > 0
      then 'MANUAL_EXTENDED' else 'NONE' end,
    'reason', case when jsonb_array_length(candidates_value) > 0
      then 'Database-generated eligible candidate set'
      when semantic_conflict_count_value > 0
      then 'Canonical measurement semantic conflict'
      else 'No size satisfies comparison authorization and measurement minimums' end,
    'reference_closet_item_id', reference_row.id,
    'target_product_id', p_target_product_id,
    'target_variant_id', p_target_variant_id,
    'manual_explicit', p_manual_explicit,
    'classification_source', effective_value->>'effective_source',
    'effective_authority_fingerprint',
      effective_value->>'effective_authority_fingerprint',
    'override_revision', effective_value->'override_revision',
    'authorized_candidate_product_size_ids', coalesce((
      select jsonb_agg(candidate->'product_size_id')
      from jsonb_array_elements(candidates_value) candidate
    ), '[]'::jsonb),
    'candidates', candidates_value,
    'target_comparison_group', context_value->'target_comparison_group',
    'candidate_authority_fingerprint', authority_fingerprint_value,
    'candidate_authority_version', authority_version_value,
    'diagnostics', jsonb_build_object(
      'semantic_conflict_count', semantic_conflict_count_value,
      'inventory_ignored_for_eligibility', true
    )
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.find_reference_candidates_filtered(p_target_product_id uuid, p_target_variant_id uuid, p_reference_closet_item_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  eligible_value jsonb;
  eligible_size_ids_value jsonb;
  eligible_common_count integer;
  checked_variant record;
  eligibility_reason text;
  caller_id uuid := auth.uid();
  target_row fitmatch_vnext.products%rowtype;
  target_group jsonb;
  target_group_code text;
  closet_row fitmatch_vnext.closet_items%rowtype;
  closet_group jsonb;
  closet_group_code text;
  same_group_count integer;
  decision_value text;
  allowed_value boolean;
  reason_code_value text;
  reason_value text;
  item_value jsonb;
  candidates_value jsonb := '[]'::jsonb;
  blocked_value jsonb := '[]'::jsonb;
  all_items_value jsonb := '[]'::jsonb;
begin
  if caller_id is null then raise exception 'Authentication required'; end if;

  select * into target_row from fitmatch_vnext.products p
  where p.id=p_target_product_id;
  if not found then raise exception 'Target product not found'; end if;

  if p_target_variant_id is not null and not exists (
    select 1 from fitmatch_vnext.product_variants pv
    where pv.id=p_target_variant_id and pv.product_id=target_row.id
  ) then
    raise exception 'Target variant hierarchy mismatch';
  end if;

  target_group := fitmatch_vnext.product_comparison_group(target_row.id);
  target_group_code := target_group->>'group_code';

  select count(*) into same_group_count
  from fitmatch_vnext.closet_items ci
  where ci.user_id=caller_id and ci.deleted_at is null
    and ci.comparison_group_code=target_group_code;

  for closet_row in
    select * from fitmatch_vnext.closet_items ci
    where ci.user_id=caller_id and ci.deleted_at is null
      and (p_reference_closet_item_id is null or ci.id=p_reference_closet_item_id)
    order by ci.updated_at desc,ci.id
  loop
    closet_group := fitmatch_vnext.closet_comparison_group(closet_row.id);
    closet_group_code := closet_group->>'group_code';

    if target_group_code is null then
      decision_value := 'BLOCKED';
      allowed_value := false;
      reason_code_value := 'COMPARISON_GROUP_REQUIRED';
      reason_value := '상품의 비교 그룹을 먼저 선택해 주세요.';
    elsif closet_group_code=target_group_code then
      decision_value := 'MANUAL_EXTENDED';
      allowed_value := true;
      reason_code_value := 'USER_SELECTED_REFERENCE';
      reason_value := '같은 그룹에서 직접 선택할 수 있습니다.';
    elsif closet_group_code is distinct from target_group_code then
      decision_value := 'BLOCKED';
      allowed_value := false;
      reason_code_value := 'COMPARISON_GROUP_REQUIRED';
      reason_value := 'Reference comparison group does not match target group';
    else
      decision_value := 'BLOCKED';
      allowed_value := false;
      reason_code_value := 'COMPARISON_GROUP_REQUIRED';
      reason_value := '옷의 비교 그룹을 먼저 확인해 주세요.';
    end if;

    eligible_value := null;
    eligible_size_ids_value := '[]'::jsonb;
    eligible_common_count := 0;
    eligibility_reason := null;
    if allowed_value then
      for checked_variant in
        select pv.id from fitmatch_vnext.product_variants pv
        where pv.product_id=target_row.id
          and (p_target_variant_id is null or pv.id=p_target_variant_id)
        order by pv.sort_order,pv.id
      loop
        eligible_value := fitmatch_vnext.eligible_candidate_sizes(
          closet_row.id,target_row.id,checked_variant.id,true
        );
        if coalesce((eligible_value->>'allowed')::boolean,false) then
          eligible_size_ids_value := eligible_size_ids_value ||
            coalesce(eligible_value->'authorized_candidate_product_size_ids','[]'::jsonb);
          eligible_common_count := greatest(eligible_common_count,
            jsonb_array_length(coalesce(
              eligible_value->'candidates'->0->'comparison_measurements','[]'::jsonb)));
        else
          eligibility_reason := coalesce(eligibility_reason,eligible_value->>'reason_code');
        end if;
      end loop;
      if jsonb_array_length(eligible_size_ids_value)=0 then
        allowed_value := false;
        decision_value := 'BLOCKED';
        reason_code_value := coalesce(eligibility_reason,'NO_ELIGIBLE_TARGET_SIZE');
        reason_value := '공통 실측 등 비교 조건을 충족하는 사이즈가 없습니다.';
      end if;
    end if;

    item_value := jsonb_build_object(
      'closet_item_id',closet_row.id,
      'item_name',closet_row.item_name,
      'size_label',closet_row.size_label,
      'product_id',closet_row.product_id,
      'variant_id',closet_row.product_variant_id,
      'product_size_id',closet_row.product_size_id,
      'is_current_reference',closet_row.is_reference,
      'decision',decision_value,
      'allowed',allowed_value,
      'mode',case when decision_value='AUTOMATIC' then 'AUTOMATIC'
                  when decision_value='MANUAL_EXTENDED' then 'MANUAL_EXTENDED'
                  else 'NONE' end,
      'manual_explicit_required',decision_value='MANUAL_EXTENDED',
      'reason_code',reason_code_value,
      'reason',reason_value,
      'common_measurement_count',eligible_common_count,
      'comparison_preview',case when allowed_value and p_target_variant_id is not null then eligible_value else null end,
      'excluded_measurement_codes','[]'::jsonb,
      'required_measurement_codes','[]'::jsonb,
      'eligible_product_size_ids',case when allowed_value
        then eligible_size_ids_value else '[]'::jsonb end,
      'comparison_group',closet_group,
      'same_comparison_group',closet_group_code=target_group_code
    );

    all_items_value := all_items_value || jsonb_build_array(item_value);
    if allowed_value then
      candidates_value := candidates_value || jsonb_build_array(item_value);
    else
      blocked_value := blocked_value || jsonb_build_array(item_value);
    end if;
  end loop;

  return jsonb_build_object(
    'target_product_id',target_row.id,
    'target_variant_id',p_target_variant_id,
    'effective_classification',fitmatch_vnext.effective_target_classification(target_row.id),
    'comparison_group',target_group,
    'candidates',candidates_value,
    'blocked',blocked_value,
    'fallback_closet_items',case when same_group_count=0
      then all_items_value else '[]'::jsonb end,
    'candidate_count',jsonb_array_length(candidates_value),
    'blocked_count',jsonb_array_length(blocked_value),
    'same_group_count',same_group_count,
    'status',case when jsonb_array_length(candidates_value)>0
      then 'READY' else 'NO_REFERENCE_CANDIDATE' end,
    'selection_policy','GROUP_WITH_EXPLICIT_CROSS_GROUP',
    'measurements_used_for_candidate_selection',true,
    'reference_candidate_version','fitmatch-vnext-explicit-candidates-v3'
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.find_reference_candidates_filtered(p_target_product_id uuid, p_target_variant_id uuid, p_requested_group_code text, p_reference_closet_item_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  caller_id uuid := auth.uid();
  context_value jsonb;
  target_group_code text;
  closet_row fitmatch_vnext.closet_items%rowtype;
  closet_group jsonb;
  eligible_value jsonb;
  item_value jsonb;
  candidates_value jsonb := '[]'::jsonb;
  blocked_value jsonb := '[]'::jsonb;
begin
  if p_requested_group_code is null then
    return fitmatch_vnext.find_reference_candidates_filtered(
      p_target_product_id, p_target_variant_id, p_reference_closet_item_id
    );
  end if;
  if caller_id is null then raise exception 'Authentication required'; end if;
  context_value := fitmatch_vnext.comparison_target_context(
    p_target_product_id, p_target_variant_id, p_requested_group_code
  );
  target_group_code := context_value->'target_comparison_group'->>'group_code';
  if target_group_code is null then
    raise exception 'Requested comparison group was not validated';
  end if;

  for closet_row in
    select * from fitmatch_vnext.closet_items ci
    where ci.user_id = caller_id and ci.deleted_at is null
      and (p_reference_closet_item_id is null or ci.id = p_reference_closet_item_id)
    order by ci.updated_at desc, ci.id
  loop
    closet_group := fitmatch_vnext.closet_comparison_group(closet_row.id);
    if closet_group->>'group_code' is distinct from target_group_code then
      item_value := jsonb_build_object(
        'closet_item_id', closet_row.id,
        'item_name', closet_row.item_name,
        'size_label', closet_row.size_label,
        'product_id', closet_row.product_id,
        'variant_id', closet_row.product_variant_id,
        'product_size_id', closet_row.product_size_id,
        'is_current_reference', closet_row.is_reference,
        'decision', 'BLOCKED', 'allowed', false, 'mode', 'NONE',
        'manual_explicit_required', true,
        'reason_code', 'INCOMPATIBLE_BODY_REGION',
        'reason', 'Reference comparison group does not match requested group',
        'common_measurement_count', 0,
        'eligible_product_size_ids', '[]'::jsonb,
        'comparison_group', closet_group,
        'same_comparison_group', false
      );
      blocked_value := blocked_value || jsonb_build_array(item_value);
      continue;
    end if;

    eligible_value := fitmatch_vnext.eligible_candidate_sizes(
      closet_row.id, p_target_product_id, p_target_variant_id,
      true, p_requested_group_code
    );
    item_value := jsonb_build_object(
      'closet_item_id', closet_row.id,
      'item_name', closet_row.item_name,
      'size_label', closet_row.size_label,
      'product_id', closet_row.product_id,
      'variant_id', closet_row.product_variant_id,
      'product_size_id', closet_row.product_size_id,
      'is_current_reference', closet_row.is_reference,
      'decision', eligible_value->>'decision',
      'allowed', coalesce((eligible_value->>'allowed')::boolean, false),
      'mode', eligible_value->>'mode',
      'manual_explicit_required', true,
      'comparison_preview',case when coalesce((eligible_value->>'allowed')::boolean,false) then eligible_value else null end,
      'reason_code', eligible_value->>'reason_code',
      'reason', eligible_value->>'reason',
      'common_measurement_count', case
        when jsonb_array_length(coalesce(eligible_value->'candidates','[]'::jsonb)) > 0
        then jsonb_array_length(coalesce(
          eligible_value->'candidates'->0->'comparison_measurements','[]'::jsonb
        )) else 0 end,
      'eligible_product_size_ids', coalesce(
        eligible_value->'authorized_candidate_product_size_ids','[]'::jsonb
      ),
      'comparison_group', closet_group,
      'same_comparison_group', true
    );
    if coalesce((eligible_value->>'allowed')::boolean, false) then
      candidates_value := candidates_value || jsonb_build_array(item_value);
    else
      blocked_value := blocked_value || jsonb_build_array(item_value);
    end if;
  end loop;

  return jsonb_build_object(
    'target_product_id', p_target_product_id,
    'target_variant_id', p_target_variant_id,
    'effective_classification', context_value->'effective_classification',
    'comparison_group', context_value->'target_comparison_group',
    'target_comparison_group', context_value->'target_comparison_group',
    'candidates', candidates_value,
    'blocked', blocked_value,
    'candidate_count', jsonb_array_length(candidates_value),
    'blocked_count', jsonb_array_length(blocked_value),
    'status', case when jsonb_array_length(candidates_value) > 0
      then 'READY' else 'NO_REFERENCE_CANDIDATE' end,
    'selection_policy', 'SESSION_REQUESTED_GROUP_ONLY',
    'measurements_used_for_candidate_selection', true,
    'reference_candidate_version',
      'fitmatch-vnext-session-group-candidates-v1'
  );
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.normalize_measurement_label(p_label text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
    select nullif(lower(regexp_replace(btrim(coalesce(p_label, '')), '\s+', ' ', 'g')), '');
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.resolve_measurement(p_source_code text, p_parser_code text, p_raw_measurement_code text, p_raw_label text, p_garment_type_code text DEFAULT NULL::text, p_fitmatch_category_code text DEFAULT NULL::text, p_raw_value numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with exact_candidate as (
    select sm.source_measurement_code, 2147483647 effective_priority,
           'EXACT_CODE' resolution_path
    from fitmatch_vnext.source_measurements sm
    where p_raw_measurement_code is not null
      and sm.source_measurement_code = p_raw_measurement_code
      and sm.source_code = p_source_code
      and sm.is_active
), alias_candidates as (
    select a.source_measurement_code, a.priority::integer effective_priority,
           case when a.raw_code is not null then 'ALIAS_CODE' else 'ALIAS_LABEL' end
               resolution_path
    from fitmatch_vnext.source_measurement_aliases a
    where a.source_code = p_source_code
      and a.parser_code = p_parser_code
      and a.is_active and a.is_verified
      and (a.garment_type_code is null or a.garment_type_code = p_garment_type_code)
      and (a.fitmatch_category_code is null
           or a.fitmatch_category_code = p_fitmatch_category_code)
      and (
          (p_raw_measurement_code is not null and a.raw_code = p_raw_measurement_code)
          or
          (a.raw_code is null and a.normalized_label =
              fitmatch_vnext.normalize_measurement_label(p_raw_label))
      )
), candidates as (
    select * from exact_candidate
    union all
    select * from alias_candidates
    where not exists (select 1 from exact_candidate)
), top_candidates as (
    select c.*
    from candidates c
    where c.effective_priority = (select max(effective_priority) from candidates)
), candidate_summary as (
    select count(*) candidate_count,
           count(distinct source_measurement_code) outcome_count
    from top_candidates
), chosen as (
    select * from top_candidates order by source_measurement_code limit 1
), resolved as (
    select c.source_measurement_code, c.resolution_path,
           smm.fitmatch_measurement_code, smm.scale_factor, smm.offset_value,
           fm.canonical_unit_code, fm.canonical_basis_code,
           fm.representation_code, fm.body_region_code,
           s.candidate_count, s.outcome_count
    from candidate_summary s
    left join chosen c on true
    left join fitmatch_vnext.source_measurement_mappings smm
      on smm.source_measurement_code = c.source_measurement_code
     and smm.is_active and smm.is_verified
    left join fitmatch_vnext.fitmatch_measurements fm
      on fm.measurement_code = smm.fitmatch_measurement_code
     and fm.is_active
)
select jsonb_strip_nulls(jsonb_build_object(
    'resolution_status', case
        when candidate_count = 0 then 'UNMAPPED'
        when outcome_count > 1 then 'AMBIGUOUS'
        when fitmatch_measurement_code is null then 'MAPPING_REQUIRED'
        else 'RESOLVED' end,
    'resolution_path', case when outcome_count = 1 then resolution_path end,
    'source_measurement_code', case when outcome_count = 1 then source_measurement_code end,
    'fitmatch_measurement_code', case when outcome_count = 1 then fitmatch_measurement_code end,
    'canonical_value', case when outcome_count = 1 and fitmatch_measurement_code is not null
        and p_raw_value is not null then p_raw_value * scale_factor + offset_value end,
    'canonical_unit_code', case when outcome_count = 1 then canonical_unit_code end,
    'canonical_basis_code', case when outcome_count = 1 then canonical_basis_code end,
    'representation_code', case when outcome_count = 1 then representation_code end,
    'body_region_code', case when outcome_count = 1 then body_region_code end,
    'scale_factor', case when outcome_count = 1 then scale_factor end,
    'offset_value', case when outcome_count = 1 then offset_value end,
    'candidate_count', candidate_count,
    'resolver_version', 'fitmatch-vnext-measurement-resolver-v1'
))
from resolved;
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.user_size_recovery_metadata(p_size_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce((select jsonb_build_object(
 'identity_kind',case when r.official_size_id is null then 'USER_RECOVERY' else 'RETAILER_SIZE' end,
 'recovery_request_id',r.request_id,'owner_user_id',r.owner_id,'input_source',r.input_source,
 'source_observation_id',r.source_observation_id)
 from fitmatch_vnext.user_size_recoveries r join fitmatch_vnext.active_user_size_recoveries a
 on a.owner_id=r.owner_id and a.request_id=r.request_id
 where r.owner_id=auth.uid() and coalesce(r.official_size_id,r.recovery_size_id)=p_size_id),'{}'::jsonb)
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.validate_size_decision_v3(p_target jsonb, p_result jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
    candidate_count integer;
    common_codes jsonb;
    expected_ranking jsonb;
    supplied_ranking jsonb;
    expected_score numeric;
    expected_id uuid;
begin
    if jsonb_typeof(p_target->'candidates') is distinct from 'array'
       or jsonb_typeof(p_result->'ranking_measurement_codes') is distinct from 'array' then
        raise exception 'V3 requires candidates and ranking measurement codes';
    end if;
    candidate_count := jsonb_array_length(p_target->'candidates');
    if candidate_count = 0 then raise exception 'V3 has no candidates'; end if;

    if exists (
        select 1 from jsonb_array_elements(p_target->'candidates') c
        cross join jsonb_array_elements(c->'comparison_measurements') m
        group by c->>'product_size_id', m->>'measurement_code'
        having count(*) <> 1
    ) then raise exception 'V3 duplicate candidate measurement'; end if;

    with common as (
        select m->>'measurement_code' code
        from jsonb_array_elements(p_target->'candidates') c
        cross join jsonb_array_elements(c->'comparison_measurements') m
        group by m->>'measurement_code'
        having count(distinct c->>'product_size_id') = candidate_count
    )
    select coalesce(jsonb_agg(code order by code), '[]'::jsonb) into common_codes from common;
    if jsonb_array_length(common_codes) = 0 or
       common_codes is distinct from p_result->'ranking_measurement_codes' then
        raise exception 'V3 ranking codes must equal the full common intersection';
    end if;

    if exists (
        select 1
        from jsonb_array_elements(p_target->'candidates') c
        cross join jsonb_array_elements(c->'comparison_measurements') m
        where common_codes ? (m->>'measurement_code')
        group by m->>'measurement_code'
        having count(distinct lower(m->>'unit_code')) <> 1
            or count(distinct m->>'basis_code') <> 1
            or count(distinct (m->>'weight')::numeric) <> 1
            or count(distinct (m->>'reference_value')::numeric) <> 1
            or count(m->>'unit_code') <> candidate_count
            or count(m->>'basis_code') <> candidate_count
            or min((m->>'weight')::numeric) <= 0
    ) then raise exception 'V3 common measurement semantics differ between sizes'; end if;

    with values_to_score as (
        select (c->>'product_size_id')::uuid size_id,
               (m->>'weight')::numeric weight,
               abs((m->>'target_value')::numeric - (m->>'reference_value')::numeric) delta
        from jsonb_array_elements(p_target->'candidates') c
        cross join jsonb_array_elements(c->'comparison_measurements') m
        where common_codes ? (m->>'measurement_code')
    ), scores as (
        select size_id,
               round(sum(weight * greatest(0, least(100, round(100 - 5 * delta)))) / sum(weight)) score,
               round(sum(weight * delta) / sum(weight), 6) mean_difference
        from values_to_score group by size_id
    ), ranked as (
        select *, row_number() over(order by score desc, mean_difference asc, size_id asc) rank
        from scores
    )
    select jsonb_agg(jsonb_build_object('product_size_id', size_id, 'rank', rank, 'score', score) order by rank)
    into expected_ranking from ranked;

    expected_id := (expected_ranking->0->>'product_size_id')::uuid;
    expected_score := (expected_ranking->0->>'score')::numeric;
    -- Swift encodes UUID strings in uppercase; compare UUID identities, not
    -- textual casing, and normalize array order to the explicit ranks.
    select jsonb_agg(jsonb_build_object(
        'product_size_id', (r->>'product_size_id')::uuid,
        'rank', (r->>'rank')::numeric, 'score', (r->>'score')::numeric
    ) order by (r->>'rank')::numeric)
    into supplied_ranking from jsonb_array_elements(p_result->'candidate_size_ranking') r;
    if expected_ranking is distinct from supplied_ranking
       or expected_id is distinct from (p_result->>'recommended_product_size_id')::uuid
       or expected_score is distinct from (p_result->>'score')::numeric
       or least(5, jsonb_array_length(common_codes))::numeric is distinct from (p_result->>'reliability')::numeric then
        raise exception 'V3 score, rank or summary differs from the immutable common evidence';
    end if;
    return jsonb_array_length(common_codes);
end
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.ai_current_analysis(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select a.result||jsonb_build_object('analysis_id',a.id,'observation_id',a.observation_id)
 from public.fitmatch_ai_product_analyses a
 join fitmatch_vnext.product_ingestion_receipts r on r.id=a.observation_id
 join fitmatch_vnext.products p on p.id=a.product_id
 where a.product_id=p_product_id and a.status='completed' and a.version='fitmatch-raw-ai-v3'
 and r.payload_fingerprint=p.source_extra->>'latest_ingestion_fingerprint'
 order by a.created_at desc,a.id desc limit 1;
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.comparison_domain_20260908(p_policy text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
SELECT CASE
 WHEN p_policy IN ('anorak','base_layer_top','blazer','blouson','bodysuit_top',
 'cardigan','coat','fleece_jacket','homewear_top','hoodie','jacket','knit_sweater',
 'knit_vest','ma1','mouton','outer_vest','polo_shirt','puffer_jacket','puffer_vest',
 'shirt_blouse','sleeveless_tshirt','sports_top','sweatshirt','tank_top','tshirt',
 'windbreaker','zip_hoodie','unclassified_outerwear') THEN 'UPPER_BODY'
 WHEN p_policy IN ('homewear_bottom','leggings','skirt','standard_pants') THEN 'LOWER_BODY'
 WHEN p_policy='dress' THEN 'FULL_BODY'
 WHEN p_policy IN ('men_briefs','men_trunks','men_undershirt','women_bra',
 'women_camisole','women_panty','women_slip') THEN 'OTHER'
 ELSE 'UNKNOWN' END;
$function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.find_reference_candidates(p_target_product_id uuid, p_target_variant_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT fitmatch_vnext.find_reference_candidates_filtered(p_target_product_id,p_target_variant_id,NULL::uuid) $function$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.find_reference_candidates(p_target_product_id uuid, p_target_variant_id uuid, p_requested_group_code text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT fitmatch_vnext.find_reference_candidates_filtered(p_target_product_id,p_target_variant_id,p_requested_group_code,NULL::uuid) $function$;

CREATE OR REPLACE FUNCTION public.fitmatch_vnext_begin_comparison(p_request jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
    caller_id uuid := auth.uid();
    result_value jsonb;
    comparison_value fitmatch_vnext.comparisons%rowtype;
begin
    if caller_id is null then raise exception 'Authentication required'; end if;
    result_value := fitmatch_vnext.begin_comparison(p_request);
    select * into comparison_value
    from fitmatch_vnext.comparisons c
    where c.id = (result_value ->> 'comparison_id')::uuid
      and c.user_id = caller_id;
    if not found then raise exception 'Comparison snapshot is not owned'; end if;

    return result_value || jsonb_build_object(
        'snapshot', jsonb_build_object(
            'snapshot_schema_version', comparison_value.snapshot_schema_version,
            'reference_snapshot', comparison_value.reference_snapshot,
            'target_snapshot', comparison_value.target_snapshot,
            'authority_snapshot', comparison_value.authority_snapshot,
            'policy_snapshot', comparison_value.policy_snapshot,
            'authorization_snapshot', comparison_value.authorization_snapshot,
            'input_snapshot', comparison_value.input_snapshot,
            'excluded_measurement_codes',
                to_jsonb(comparison_value.excluded_measurement_codes)
        )
    );
end
$function$;

CREATE OR REPLACE FUNCTION public.fitmatch_vnext_find_reference_candidates(p_target_product_id uuid, p_target_variant_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  result_value jsonb;
  target_group jsonb;
  candidates_value jsonb;
  blocked_value jsonb;
begin
  result_value := fitmatch_vnext.find_reference_candidates(
    p_target_product_id,p_target_variant_id
  );
  target_group := fitmatch_vnext.product_comparison_group(p_target_product_id);

  select coalesce(jsonb_agg(enriched order by
      case when enriched->'comparison_group'->>'group_code'=target_group->>'group_code'
           then 0 else 1 end,
      ordinal), '[]'::jsonb)
    into candidates_value
  from (
    select item || jsonb_build_object(
      'comparison_group',fitmatch_vnext.closet_comparison_group(
        (item->>'closet_item_id')::uuid
      ),
      'same_comparison_group',
        fitmatch_vnext.closet_comparison_group((item->>'closet_item_id')::uuid)
          ->>'group_code'=target_group->>'group_code'
    ) as enriched, ordinal
    from jsonb_array_elements(coalesce(result_value->'candidates','[]'::jsonb))
      with ordinality rows(item,ordinal)
  ) q;

  select coalesce(jsonb_agg(item || jsonb_build_object(
      'comparison_group',fitmatch_vnext.closet_comparison_group(
        (item->>'closet_item_id')::uuid
      )
    ) order by ordinal),'[]'::jsonb)
    into blocked_value
  from jsonb_array_elements(coalesce(result_value->'blocked','[]'::jsonb))
    with ordinality rows(item,ordinal);

  return result_value || jsonb_build_object(
    'comparison_group',target_group,
    'candidates',candidates_value,
    'blocked',blocked_value,
    'group_selection_policy','same_group_then_all_explicit'
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.fitmatch_vnext_find_reference_candidates(p_target_product_id uuid, p_target_variant_id uuid, p_requested_group_code text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  select fitmatch_vnext.find_reference_candidates(
    p_target_product_id, p_target_variant_id, p_requested_group_code
  )
$function$;
CREATE OR REPLACE FUNCTION public.fitmatch_ai_raw_reserve(p_user_id uuid, p_observation_id uuid, p_model text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r fitmatch_vnext.product_ingestion_receipts%rowtype; a public.fitmatch_ai_product_analyses%rowtype; payload jsonb;
begin
 if coalesce(auth.jwt()->>'role','')<>'service_role' then raise exception 'Service role required'; end if;
 if not exists(select 1 from auth.users where id=p_user_id and not coalesce(is_anonymous,false)) then raise exception 'Signed-in user required'; end if;
 if p_model is null or length(p_model)>100 then raise exception 'Invalid model'; end if;
 select * into r from fitmatch_vnext.product_ingestion_receipts where id=p_observation_id and processing_status='PROCESSED';
 if not found then return jsonb_build_object('status','not_found'); end if;
 -- Shared catalog facts are public retailer data; no Closet names or private user notes leave the server.
 perform pg_advisory_xact_lock(hashtextextended('fitmatch-raw-ai-budget',0));
 select * into a from public.fitmatch_ai_product_analyses where observation_id=r.id and version='fitmatch-raw-ai-v3' and model=p_model;
 if found then
  return jsonb_build_object('status',case when a.status='pending' and a.created_at<now()-interval '4 minutes' then 'expired' else a.status end,'analysis_id',a.id,'result',a.result);
 end if;
 if (select count(*) from public.fitmatch_ai_product_analyses where created_at>now()-interval '24 hours')>=100
 or (select count(*) from public.fitmatch_ai_product_analyses where requested_by=p_user_id and created_at>now()-interval '24 hours')>=30 then
  return jsonb_build_object('status','rate_limited'); end if;
 payload:=fitmatch_vnext.ai_observation_input(r.id);
 if payload is null then raise exception 'Raw observation unavailable'; end if;
 insert into public.fitmatch_ai_product_analyses(observation_id,product_id,requested_by,version,model,status,input)
 values(r.id,r.product_id,p_user_id,'fitmatch-raw-ai-v3',p_model,'pending',payload) returning * into a;
 return jsonb_build_object('status','reserved','analysis_id',a.id,'input',a.input);
end $function$;
CREATE OR REPLACE FUNCTION fitmatch_vnext.complete_comparison(p_comparison_id uuid, p_result jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
    caller_id uuid := auth.uid();
    row_value fitmatch_vnext.comparisons%rowtype;
    result_hash text;
    recommended_id uuid;
    recommended_label text;
    score_value numeric;
    reliability_value smallint;
    coverage_value numeric;
    expected_coverage numeric;
    authorized_count integer;
    ranking_count integer;
    expected_evidence_count integer;
    recommended_evidence_count integer;
    policy_metric_count integer;
begin
    if caller_id is null then
        raise exception 'Authentication required';
    end if;
    if p_result is null or jsonb_typeof(p_result) <> 'object' then
        raise exception 'Result must be a JSON object';
    end if;

    result_hash := encode(extensions.digest(p_result::text, 'sha256'), 'hex');
    select * into row_value
    from fitmatch_vnext.comparisons
    where id = p_comparison_id and user_id = caller_id
    for update;
    if not found then
        raise exception 'Comparison not found or not owned';
    end if;
    if row_value.result_status = 'COMPLETED' then
        if row_value.result_payload_hash is distinct from result_hash then
            raise exception 'Completion idempotency conflict';
        end if;
        return jsonb_build_object(
            'comparison_id', row_value.id,
            'completed', true,
            'idempotent', true,
            'recommended_product_size_id', coalesce(row_value.recommended_product_size_id,row_value.recommended_user_recovery_size_id),
            'recommended_size_label', row_value.recommended_size_label
        );
    end if;
    if row_value.result_status <> 'PENDING' then
        raise exception 'Comparison is not pending';
    end if;

    if jsonb_typeof(p_result -> 'recommended_product_size_id') <> 'string'
       or jsonb_typeof(p_result -> 'score') <> 'number'
       or jsonb_typeof(p_result -> 'reliability') <> 'number'
       or jsonb_typeof(p_result -> 'coverage') <> 'number'
       or nullif(btrim(p_result ->> 'engine_version'), '') is null then
        raise exception 'Recommendation, score, reliability, coverage, and engine_version are required';
    end if;
    recommended_id := (p_result ->> 'recommended_product_size_id')::uuid;
    score_value := (p_result ->> 'score')::numeric;
    reliability_value := (p_result ->> 'reliability')::smallint;
    coverage_value := (p_result ->> 'coverage')::numeric;
    if score_value < 0 or score_value > 100
       or reliability_value < 1 or reliability_value > 5
       or coverage_value < 0 or coverage_value > 1
       or length(p_result ->> 'engine_version') > 128 then
        raise exception 'Result summary values are outside the engine contract';
    end if;

    if jsonb_typeof(row_value.target_snapshot ->
           'authorized_candidate_product_size_ids') <> 'array'
       or jsonb_array_length(row_value.target_snapshot ->
           'authorized_candidate_product_size_ids') = 0 then
        raise exception 'Begin snapshot has no authorized candidate set';
    end if;
    if jsonb_typeof(p_result -> 'candidate_size_ranking') <> 'array'
       or jsonb_array_length(p_result -> 'candidate_size_ranking') = 0
       or jsonb_typeof(p_result -> 'metric_evidence') <> 'array'
       or jsonb_array_length(p_result -> 'metric_evidence') = 0 then
        raise exception 'Candidate ranking and metric evidence are required';
    end if;

    if exists (
        select 1 from jsonb_array_elements(p_result -> 'candidate_size_ranking') ranking
        where jsonb_typeof(ranking) <> 'object'
           or jsonb_typeof(ranking -> 'product_size_id') <> 'string'
           or jsonb_typeof(ranking -> 'rank') <> 'number'
           or jsonb_typeof(ranking -> 'score') <> 'number'
           or (ranking ->> 'rank')::integer < 1
           or (ranking ->> 'score')::numeric < 0
           or (ranking ->> 'score')::numeric > 100
    ) then
        raise exception 'Every ranking entry needs product_size_id, positive rank, and score';
    end if;

    authorized_count := jsonb_array_length(
        row_value.target_snapshot -> 'authorized_candidate_product_size_ids'
    );
    ranking_count := jsonb_array_length(p_result -> 'candidate_size_ranking');
    if ranking_count <> authorized_count then
        raise exception 'Ranking set must exactly cover the authorized candidate set';
    end if;
    if exists (
        select 1
        from jsonb_array_elements(p_result -> 'candidate_size_ranking') ranking
        group by ranking ->> 'product_size_id'
        having count(*) > 1
    ) or exists (
        select 1
        from jsonb_array_elements(p_result -> 'candidate_size_ranking') ranking
        group by (ranking ->> 'rank')::integer
        having count(*) > 1
    ) then
        raise exception 'Duplicate candidate size or rank';
    end if;
    if (
        select min((ranking ->> 'rank')::integer) <> 1
            or max((ranking ->> 'rank')::integer) <> ranking_count
        from jsonb_array_elements(p_result -> 'candidate_size_ranking') ranking
    ) then
        raise exception 'Ranks must be contiguous from one';
    end if;
    if exists (
        select 1
        from jsonb_array_elements(p_result -> 'candidate_size_ranking') higher
        cross join jsonb_array_elements(p_result -> 'candidate_size_ranking') lower
        where (higher ->> 'rank')::integer < (lower ->> 'rank')::integer
          and (higher ->> 'score')::numeric < (lower ->> 'score')::numeric
    ) then
        raise exception 'Candidate ranking order contradicts candidate scores';
    end if;
    if exists (
        select 1
        from jsonb_array_elements(p_result -> 'candidate_size_ranking') ranking
        where not exists (
            select 1
            from jsonb_array_elements_text(row_value.target_snapshot ->
                'authorized_candidate_product_size_ids') authorized(id)
            where authorized.id::uuid = (ranking ->> 'product_size_id')::uuid
        )
    ) or exists (
        select 1
        from jsonb_array_elements_text(row_value.target_snapshot ->
            'authorized_candidate_product_size_ids') authorized(id)
        where not exists (
            select 1
            from jsonb_array_elements(p_result -> 'candidate_size_ranking') ranking
            where (ranking ->> 'product_size_id')::uuid = authorized.id::uuid
        )
    ) then
        raise exception 'Ranking contains an unauthorized or missing candidate';
    end if;
    if not exists (
        select 1
        from jsonb_array_elements(p_result -> 'candidate_size_ranking') ranking
        where (ranking ->> 'product_size_id')::uuid = recommended_id
          and (ranking ->> 'rank')::integer = 1
          and (ranking ->> 'score')::numeric = score_value
    ) then
        raise exception 'Recommended size must be rank one and match the result score';
    end if;

    select ps.size_label into recommended_label
    from fitmatch_vnext.comparison_product_sizes(true) ps
    join fitmatch_vnext.product_variants pv on pv.id = ps.variant_id
    where ps.id = recommended_id
      and pv.id = row_value.target_variant_id
      and pv.product_id = row_value.target_product_id;
    if recommended_label is null then
        raise exception 'Recommended size hierarchy mismatch';
    end if;

    if exists (
        select 1 from jsonb_array_elements(p_result -> 'metric_evidence') evidence
        where jsonb_typeof(evidence) <> 'object'
           or jsonb_typeof(evidence -> 'product_size_id') <> 'string'
           or nullif(btrim(evidence ->> 'measurement_code'), '') is null
           or jsonb_typeof(evidence -> 'reference_value') <> 'number'
           or jsonb_typeof(evidence -> 'target_value') <> 'number'
           or jsonb_typeof(evidence -> 'difference') <> 'number'
           or jsonb_typeof(evidence -> 'absolute_difference') <> 'number'
           or jsonb_typeof(evidence -> 'weight') <> 'number'
    ) then
        raise exception 'Metric evidence is missing required semantic fields';
    end if;
    if exists (
        select 1
        from jsonb_array_elements(p_result -> 'metric_evidence') evidence
        group by evidence ->> 'product_size_id', evidence ->> 'measurement_code'
        having count(*) > 1
    ) then
        raise exception 'Duplicate size and metric evidence';
    end if;
    if exists (
        select 1 from jsonb_array_elements(p_result -> 'metric_evidence') evidence
        where evidence ->> 'measurement_code' = any(row_value.excluded_measurement_codes)
    ) then
        raise exception 'Excluded measurement evidence is forbidden';
    end if;

    with expected as (
        select (candidate ->> 'product_size_id')::uuid product_size_id,
               metric ->> 'measurement_code' measurement_code,
               (metric ->> 'reference_value')::numeric reference_value,
               (metric ->> 'target_value')::numeric target_value,
               (metric ->> 'difference')::numeric difference,
               (metric ->> 'absolute_difference')::numeric absolute_difference,
               (metric ->> 'weight')::numeric weight
        from jsonb_array_elements(row_value.target_snapshot -> 'candidates') candidate
        cross join jsonb_array_elements(candidate -> 'comparison_measurements') metric
    ), evidence as (
        select (item ->> 'product_size_id')::uuid product_size_id,
               item ->> 'measurement_code' measurement_code,
               (item ->> 'reference_value')::numeric reference_value,
               (item ->> 'target_value')::numeric target_value,
               (item ->> 'difference')::numeric difference,
               (item ->> 'absolute_difference')::numeric absolute_difference,
               (item ->> 'weight')::numeric weight
        from jsonb_array_elements(p_result -> 'metric_evidence') item
    )
    select count(*) into expected_evidence_count from expected;
    if expected_evidence_count = 0 then
        raise exception 'Begin snapshot contains no comparable metric evidence';
    end if;
    if jsonb_array_length(p_result -> 'metric_evidence') <> expected_evidence_count then
        raise exception 'Metric evidence set must exactly match the begin snapshot';
    end if;
    if exists (
        with expected as (
            select (candidate ->> 'product_size_id')::uuid product_size_id,
                   metric ->> 'measurement_code' measurement_code,
                   (metric ->> 'reference_value')::numeric reference_value,
                   (metric ->> 'target_value')::numeric target_value,
                   (metric ->> 'weight')::numeric weight
            from jsonb_array_elements(row_value.target_snapshot -> 'candidates') candidate
            cross join jsonb_array_elements(candidate -> 'comparison_measurements') metric
        )
        select 1
        from jsonb_array_elements(p_result -> 'metric_evidence') evidence
        left join expected on expected.product_size_id =
                (evidence ->> 'product_size_id')::uuid
            and expected.measurement_code = evidence ->> 'measurement_code'
        where expected.product_size_id is null
           or (evidence ->> 'reference_value')::numeric <> expected.reference_value
           or (evidence ->> 'target_value')::numeric <> expected.target_value
           or (evidence ->> 'weight')::numeric <> expected.weight
           or (evidence ->> 'difference')::numeric <>
                expected.target_value - expected.reference_value
           or (evidence ->> 'absolute_difference')::numeric <>
                abs(expected.target_value - expected.reference_value)
    ) then
        raise exception 'Metric evidence does not match begin values, policy weight, or difference';
    end if;
    if exists (
        with supplied as (
            select (evidence ->> 'product_size_id')::uuid product_size_id,
                   evidence ->> 'measurement_code' measurement_code
            from jsonb_array_elements(p_result -> 'metric_evidence') evidence
        )
        select 1
        from jsonb_array_elements(row_value.target_snapshot -> 'candidates') candidate
        cross join jsonb_array_elements(candidate -> 'comparison_measurements') metric
        where not exists (
            select 1 from supplied
            where supplied.product_size_id = (candidate ->> 'product_size_id')::uuid
              and supplied.measurement_code = metric ->> 'measurement_code'
        )
    ) then
        raise exception 'Metric evidence omits a begin-snapshot metric';
    end if;

    select count(*) into recommended_evidence_count
    from jsonb_array_elements(p_result -> 'metric_evidence') evidence
    where (evidence ->> 'product_size_id')::uuid = recommended_id;
    if p_result ->> 'engine_version' = 'fitmatch-ios-vnext-snapshot-v3' then
        recommended_evidence_count := fitmatch_vnext.validate_size_decision_v3(row_value.target_snapshot, p_result);
    end if;
    select count(*) into policy_metric_count
    from jsonb_array_elements(row_value.policy_snapshot -> 'metrics') metric
    where metric ->> 'metric_mode' = 'CANONICAL'
      and coalesce((metric ->> 'is_active')::boolean, false)
      and not (metric ->> 'fitmatch_measurement_code' =
          any(row_value.excluded_measurement_codes));
    if policy_metric_count = 0 then
        raise exception 'Policy snapshot has no active canonical metrics';
    end if;
    expected_coverage := round(
        recommended_evidence_count::numeric / policy_metric_count::numeric, 5
    );
    if round(coverage_value, 5) <> expected_coverage then
        raise exception 'Coverage does not match begin-snapshot metric coverage';
    end if;

    update fitmatch_vnext.comparisons
    set recommended_product_size_id = case when exists(select 1 from fitmatch_vnext.product_sizes where id=recommended_id) then recommended_id end,
        recommended_user_recovery_size_id = case when not exists(select 1 from fitmatch_vnext.product_sizes where id=recommended_id) then recommended_id end,
        recommended_size_label = recommended_label,
        fit_score = score_value,
        reliability_level = reliability_value,
        coverage_ratio = coverage_value,
        result_status = 'COMPLETED',
        engine_version = p_result ->> 'engine_version',
        detail_snapshot = jsonb_build_object(
            'phase', 'COMPLETED',
            'result', p_result,
            'validated_against_snapshot_schema_version', row_value.snapshot_schema_version
        ),
        result_evidence = p_result,
        result_payload_hash = result_hash,
        completed_at = now()
    where id = row_value.id;

    return jsonb_build_object(
        'comparison_id', row_value.id,
        'completed', true,
        'idempotent', false,
        'recommended_product_size_id', recommended_id,
        'recommended_size_label', recommended_label,
        'validated_evidence_count', expected_evidence_count,
        'coverage', expected_coverage
    );
end
$function$;
