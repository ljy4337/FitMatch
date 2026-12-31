-- Run against the isolated FitMatch 1.2 rehearsal database copied for local
-- testing. Uses synthetic UUIDs, products and test auth claims. All rows roll
-- back. Apply both 20261229182000 and 20261229184000 locally first.
\set ON_ERROR_STOP on
begin;

do $verify$
declare
    owner_id constant uuid := 'a632b273-1cb4-4b47-acdc-a51c1951d41b';
    other_id constant uuid := 'e02aadad-54c8-46c6-a6ee-d68db46dc717';
    browser_request jsonb;
    context jsonb;
    payload jsonb;
    receipt jsonb;
    variant record;
    product_id_value uuid;
    comparison_product_id uuid;
    comparison_variant_id uuid;
    comparison_size_id uuid;
    observed_id uuid;
    target_size record;
    closet_id uuid;
    saved jsonb;
    resolved jsonb;
begin
    if inet_server_addr() is not null
       or current_database() is distinct from 'fitmatch_qa28_production_rehearsal' then
        raise exception 'Run only against the isolated local rehearsal database over a Unix socket';
    end if;

    if not exists (
        select 1 from fitmatch_vnext.sources
        where source_code = 'andar' and base_url = 'https://andar.co.kr' and is_active
    ) or exists (
        select 1 from fitmatch_catalog.source_category_comparison_groups where source_code = 'andar'
    ) or exists (
        select 1 from fitmatch_catalog.product_comparison_group_overrides where source_code = 'andar'
    ) then
        raise exception 'Unexpected Andar source or assigned group';
    end if;
    if has_function_privilege('authenticated','public.fitmatch_vnext_ingest_product_observation(jsonb,uuid)','EXECUTE')
       or has_function_privilege('anon','public.fitmatch_vnext_ingest_product_observation(jsonb,uuid)','EXECUTE')
       or not has_function_privilege('service_role','public.fitmatch_vnext_ingest_product_observation(jsonb,uuid)','EXECUTE')
    then raise exception 'Unexpected retailer ingestion access'; end if;

    resolved := fitmatch_vnext.resolve_measurement('andar','andar','허리둘레','허리둘레',null,'bottoms',63);
    if (resolved->>'canonical_value')::numeric is distinct from 63
       or resolved->>'canonical_unit_code' is distinct from 'cm'
       or resolved->>'canonical_basis_code' is distinct from 'garment_waist_circumference'
       or resolved->>'representation_code' is distinct from 'CIRCUMFERENCE'
       or fitmatch_vnext.resolve_measurement('andar','andar','앞밑위','앞밑위',null,'bottoms',19)
          ->>'resolution_status' is distinct from 'UNMAPPED'
       or fitmatch_vnext.resolve_measurement('andar','andar','허리둘레','허리둘레',null,'outerwear',63)
          ->>'resolution_status' is distinct from 'UNMAPPED'
       or fitmatch_vnext.resolve_measurement('andar','andar','소매기장','소매기장',null,'outerwear',53)
          ->>'resolution_status' is distinct from 'UNMAPPED'
       or fitmatch_vnext.resolve_measurement('andar','andar_shoulder_seam','소매기장','소매기장',null,'outerwear',53)
          ->>'canonical_basis_code' is distinct from 'sleeve_shoulder_seam_to_cuff'
       or fitmatch_vnext.resolve_measurement('andar','other','허리둘레','허리둘레',null,'bottoms',63)
          ->>'resolution_status' is distinct from 'UNMAPPED'
    then raise exception 'Andar raw measurement semantics and source scoping changed'; end if;

    insert into auth.users (id, raw_user_meta_data) values (owner_id, '{}'), (other_id, '{}');
    perform set_config('request.jwt.claims', jsonb_build_object('role','service_role')::text, true);
    payload := jsonb_build_object(
        'source','andar','external_product_id','999990001',
        'product_name','Synthetic Andar zip-up',
        'brand_name','안다르','source_url','https://andar.co.kr/product/detail.html?product_no=999990001',
        'audience','WOMEN','observed_at', now(), 'product_structure','SINGLE',
        'comparison_measurement_contract','SINGLE_COHERENT',
        'structured_facts', jsonb_build_object('measurement_parser_code','andar'),
        'variants', (select jsonb_agg(jsonb_build_object(
            'external_variant_id', option.source_variant_key, 'color_code', option.source_variant_key,
            'sizes', jsonb_build_array(jsonb_build_object(
                'size_identity', option.source_size_key, 'size_label', 'M',
                'availability_status', option.stock,
                'measurements', (select jsonb_agg(jsonb_build_object(
                    'measurement_identity', axis.label,'raw_code',axis.label,'raw_label',axis.label,
                    'raw_value',axis.cm,'raw_unit','cm','parser_code',
                    case when axis.label = '소매기장' and option.source_variant_key = 'FM-ANDAR-IVORY'
                         then 'andar_shoulder_seam' else 'andar' end
                ) order by axis.label) from (values
                    ('가슴둘레',112), ('어깨너비',58), ('소매기장',53),
                    ('밑단둘레',96), ('총기장',62), ('카라높이',7)
                ) axis(label,cm))
            ))
        ) order by option.source_variant_key) from (values
            ('FM-ANDAR-IVORY','SKU-IV-M','AVAILABLE'), ('FM-ANDAR-BLACK','SKU-BK-M','SOLD_OUT')
        ) option(source_variant_key,source_size_key,stock))
    );

    receipt := public.fitmatch_vnext_ingest_product_observation(payload, owner_id);
    product_id_value := (receipt#>>'{processing,product_id}')::uuid;
    observed_id := (receipt#>>'{observation,observation_id}')::uuid;
    if product_id_value is null or observed_id is null
       or receipt#>>'{observation,raw_measurement_count}' is distinct from '12'
    then raise exception 'Retailer receipt missing exact raw measurements'; end if;
    if (public.fitmatch_vnext_ingest_product_observation(payload, owner_id)#>>'{observation,idempotent}')
        is distinct from 'true'
    then raise exception 'Identical retailer observation did not reuse its immutable receipt'; end if;

    select * into strict variant from fitmatch_vnext.product_variants
      where product_id = product_id_value and source_variant_key = 'FM-ANDAR-IVORY';
    select * into strict target_size from fitmatch_vnext.product_sizes
      where variant_id = variant.id and source_size_key = 'SKU-IV-M';

    if fitmatch_vnext.comparison_target_context(product_id_value, variant.id, null)->>'status'
        is distinct from 'COMPARISON_GROUP_REQUIRED'
    then raise exception 'Andar was assigned to a group without user selection'; end if;

    context := fitmatch_vnext.comparison_target_context(product_id_value, variant.id, 'B');
    if context->>'status' is distinct from 'READY'
       or context#>>'{target_comparison_group,source}' is distinct from 'SESSION_USER_SELECTED'
    then raise exception 'User-selected group was not authorized'; end if;

    resolved := fitmatch_vnext.canonical_measurements_for_session_group(
        target_size.id, context->'effective_classification');
    if resolved->>'raw_measurement_count' is distinct from '6'
       or resolved->>'unresolved_count' is distinct from '2'
       or jsonb_array_length(resolved->'measurements') is distinct from 4
       or not (resolved->'measurements' @> '[{"fitmatch_measurement_code":"chest_circumference","value":112,"unit_code":"cm"}]')
       or not (resolved->'measurements' @> '[{"fitmatch_measurement_code":"shoulder_width","value":58,"unit_code":"cm"}]')
    then raise exception 'Unexpected raw retention or canonical comparison data'; end if;

    browser_request := jsonb_build_object(
        'client_item_id','f121ff05-ee4e-44c4-8ade-bd1f96bcb9a9',
        'product_id',product_id_value,'product_variant_id',variant.id,'product_size_id',target_size.id,
        'source_observation_id',observed_id,'item_name','Synthetic Andar item',
        'size_label','M','audience_code','WOMEN','comparison_group_code','B',
        'measurements','[]'::jsonb,'use_server_measurements',true
    );
    perform set_config('request.jwt.claims', jsonb_build_object('role','authenticated','sub',owner_id)::text, true);
    saved := public.fitmatch_vnext_upsert_closet_item(browser_request);
    closet_id := coalesce(saved->>'closet_item_id',saved->>'item_id')::uuid;
    if not exists (
        select 1 from fitmatch_vnext.closet_item_source_measurement_snapshots
        where closet_item_id = closet_id and source_observation_id = observed_id
           and product_variant_id = variant.id and product_size_id = target_size.id
           and source_measurement_count = 6
    ) or not exists (
        select 1 from fitmatch_vnext.closet_items
        where id = closet_id and user_id = owner_id
           and comparison_group_code = 'B' and comparison_group_source = 'USER_SELECTED'
    ) then raise exception 'Andar linked Closet snapshot and group provenance failed'; end if;

    saved := public.fitmatch_vnext_get_closet_item(closet_id);
    if jsonb_array_length(saved) is distinct from 1
       or saved#>>'{0,id}' is distinct from closet_id::text
       or jsonb_array_length(saved#>'{0,source_measurements}') is distinct from 6
    then raise exception 'Owner did not receive the exact linked Andar Closet snapshot'; end if;
    perform set_config('request.jwt.claims', jsonb_build_object('role','service_role')::text, true);
    receipt := public.fitmatch_vnext_ingest_product_observation(
        payload || '{"external_product_id":"999990002","product_name":"Synthetic Andar comparison target"}',
        owner_id);
    comparison_product_id := (receipt#>>'{processing,product_id}')::uuid;
    select v.id, s.id into strict comparison_variant_id, comparison_size_id
    from fitmatch_vnext.product_variants v
    join fitmatch_vnext.product_sizes s on s.variant_id = v.id
    where v.product_id = comparison_product_id and v.source_variant_key = 'FM-ANDAR-IVORY'
      and s.source_size_key = 'SKU-IV-M';

    perform set_config('request.jwt.claims', jsonb_build_object('role','authenticated','sub',owner_id)::text, true);
    -- The reduced rehearsal snapshot has no comparison metric rows. Supply
    -- one canonical fixture metric without changing any retailer catalog.
    insert into fitmatch_vnext.comparison_metrics (
        comparison_policy_code, metric_mode, fitmatch_measurement_code, weight, requirement_mode
    ) select 'unclassified_outerwear', 'CANONICAL', 'shoulder_width', 1, 'OPTIONAL'
    where not exists (
        select 1 from fitmatch_vnext.comparison_metrics
        where comparison_policy_code = 'unclassified_outerwear'
    );

    resolved := public.fitmatch_vnext_eligible_candidate_sizes(
        closet_id, comparison_product_id, comparison_variant_id, true, 'B');
    if resolved->>'allowed' is distinct from 'true'
       or resolved->>'reference_closet_item_id' is distinct from closet_id::text
       or resolved->>'target_variant_id' is distinct from comparison_variant_id::text
       or resolved->'authorized_candidate_product_size_ids' is distinct from jsonb_build_array(comparison_size_id)
    then raise exception 'Comparison did not authorize the exact Closet item and target variant/size: %', resolved->>'reason_code'; end if;

    perform set_config('request.jwt.claims', jsonb_build_object('role','authenticated','sub',other_id)::text, true);
    if public.fitmatch_vnext_get_closet_item(closet_id) is distinct from '[]'::jsonb then
        raise exception 'Another account could read the linked Andar Closet item';
    end if;
    raise notice 'PASS Andar ingestion, exact raw snapshot, explicit group, comparison metrics and account isolation';
end
$verify$;
rollback;
