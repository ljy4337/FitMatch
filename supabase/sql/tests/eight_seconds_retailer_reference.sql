-- Run with psql in an empty fitmatch_qa_regression database via local Unix socket.
-- Existing fixture loads the retailer-authoritative comparison procedures.
-- Product IDs and measurements in the exercises below are synthetic.

\set ON_ERROR_STOP on
\ir qa_retailer_comparison_20261223.sql
\ir ../../migrations/20261223220000_auto_retailer_groups.sql

create table fitmatch_catalog.comparison_group_policies (policy_version text primary key);
insert into fitmatch_catalog.comparison_group_policies
values ('retailer-comparison-groups-v3-seven-20260911');

create table fitmatch_vnext.sources (
    source_code text primary key check (source_code ~ '^[a-z0-9][a-z0-9_-]*$'),
    display_name text not null, base_url text, is_active boolean default true
);
insert into fitmatch_vnext.sources values ('uniqlo', 'Synthetic existing retailer', null, true);

insert into fitmatch_catalog.comparison_groups (group_code, display_name, active)
values ('C', '바지', true);

insert into fitmatch_vnext.comparison_policies
  (policy_code, is_active, policy_version, policy_checksum, min_common_measurements,
   required_any_min, audience_policy_code, sleeve_mismatch_policy,
   lower_length_mismatch_policy, body_length_mismatch_policy)
values ('standard_pants', true, 'fixture-v1', 'fixture-pants', 1, 0,
   'ADULT_ANY', 'IGNORE', 'IGNORE', 'IGNORE');
insert into fitmatch_vnext.garment_types
  (garment_type_code, category_code, comparison_policy_code, is_active)
values ('comparison_group_bottom', 'bottoms', 'standard_pants', true);

insert into fitmatch_vnext.fitmatch_measurements (
    measurement_code, canonical_unit_code, canonical_basis_code,
    representation_code, body_region_code, is_active
) values
    ('waist_circumference', 'cm', 'garment_waist_circumference', 'CIRCUMFERENCE', 'WAIST', true),
    ('hip_circumference', 'cm', 'garment_hip_circumference', 'CIRCUMFERENCE', 'HIP', true),
    ('front_rise', 'cm', 'front_crotch_to_waist', 'LENGTH', 'RISE', true),
    ('outseam', 'cm', 'waist_to_outer_hem', 'LENGTH', 'BODY_LENGTH', true),
    ('hem_width', 'cm', 'hem_edge_to_edge', 'FLAT_WIDTH', 'HEM', true),
    ('chest_circumference', 'cm', 'garment_chest_circumference', 'CIRCUMFERENCE', 'CHEST', true),
    ('sleeve_length', 'cm', 'sleeve_shoulder_seam_to_cuff', 'LENGTH', 'SLEEVE', true),
    ('hem_circumference', 'cm', 'garment_hem_circumference', 'CIRCUMFERENCE', 'HEM', true);

\ir ../qa/20261227100000_eight_seconds_retailer_reference.sql

insert into fitmatch_vnext.products (
    id, source_code, source_product_key, product_name, audience_code,
    product_structure_code, classification_status, source_extra
)
select test.id, 'eight_seconds', 'FIXTURE-' || test.suffix,
    'Synthetic ' || test.suffix, test.audience, 'UNKNOWN', 'REVIEW_REQUIRED',
    jsonb_build_object('source_category_path', test.path,
      'comparison_measurement_contract', jsonb_build_object('effective_value', 'SINGLE_COHERENT'))
from (values
    ('00000000-0000-4000-8000-800000000001'::uuid,'BOTTOM','MEN','아울렛 > 남성 > 팬츠 > 캐주얼 > 롱팬츠'),
    ('00000000-0000-4000-8000-800000000002'::uuid,'CARDIGAN','WOMEN','여성 > 니트 > 카디건'),
    ('00000000-0000-4000-8000-800000000003'::uuid,'UNMAPPED','MEN','남성 > 상의 > 롱팬츠')
) test(id,suffix,audience,path);

insert into fitmatch_vnext.product_variants (id, product_id, source_variant_key)
values
    ('00000000-0000-4000-8000-800000000011','00000000-0000-4000-8000-800000000001','PANTS-NAVY'),
    ('00000000-0000-4000-8000-800000000022','00000000-0000-4000-8000-800000000002','CARDIGAN-BEIGE');

insert into fitmatch_vnext.product_sizes (id, variant_id, source_size_key, size_label)
values
    ('00000000-0000-4000-8000-800000000111','00000000-0000-4000-8000-800000000011','fixture-076','076'),
    ('00000000-0000-4000-8000-800000000222','00000000-0000-4000-8000-800000000022','fixture-M','M');

insert into fitmatch_vnext.product_size_measurements
    (product_size_id, parser_code, raw_code, raw_label, raw_value, raw_unit_code, evidence_fingerprint, is_current)
select ps.id, 'eight_seconds', axis.label, axis.label, axis.value, 'cm',
    test.key || ':' || axis.label, true
from (values
    ('fixture-076','허리둘레',78), ('fixture-076','엉덩이둘레',106),
    ('fixture-076','앞 밑위길이',33), ('fixture-076','옷길이(아웃심)',102),
    ('fixture-076','밑단너비',23), ('fixture-076','허벅지너비',35),
    ('fixture-M','가슴둘레',111), ('fixture-M','어깨너비',45),
    ('fixture-M','소매길이',56), ('fixture-M','밑단둘레',106), ('fixture-M','옷길이',64)
) axis(size_key, label, value)
join fitmatch_vnext.product_sizes ps on ps.source_size_key=axis.size_key
cross join (values ('ssf-size-test')) test(key);

do $verify$
declare
    bottoms constant uuid := '00000000-0000-4000-8000-800000000001';
    bottoms_variant constant uuid := '00000000-0000-4000-8000-800000000011';
    bottoms_size constant uuid := '00000000-0000-4000-8000-800000000111';
    cardigan constant uuid := '00000000-0000-4000-8000-800000000002';
    cardigan_variant constant uuid := '00000000-0000-4000-8000-800000000022';
    cardigan_size constant uuid := '00000000-0000-4000-8000-800000000222';
    unmapped constant uuid := '00000000-0000-4000-8000-800000000003';
    old_owner constant uuid := '00000000-0000-4000-8000-000000000901';
    other_owner constant uuid := '00000000-0000-4000-8000-000000000902';
    reference_jacket constant uuid := '00000000-0000-4000-8000-000000000201';
    ctx jsonb;
    native jsonb;
    compared jsonb;
begin
    if (select count(*) from fitmatch_vnext.sources
        where source_code in ('eight_seconds','uniqlo') and is_active) <> 2 then
        raise exception 'New retailer was not activated or existing retailer changed';
    end if;
    if (select count(*) from fitmatch_catalog.source_category_comparison_groups
        where source_code = 'eight_seconds' and disposition = 'COMPARABLE') <> 6 then
        raise exception 'Expected six observed group paths';
    end if;

    ctx := fitmatch_vnext.comparison_target_context(bottoms, bottoms_variant);
    if ctx->>'status' is distinct from 'READY'
       or ctx#>>'{target_comparison_group,group_code}' is distinct from 'C'
       or ctx#>>'{target_comparison_group,source}' is distinct from 'RETAILER_CATEGORY'
    then raise exception 'Exact official pants path was not authorized'; end if;

    native := fitmatch_vnext.canonical_measurements_for_size_with_context(
        bottoms_size, ctx->'effective_classification');
    if native->>'raw_measurement_count' is distinct from '6'
       or native->>'unresolved_count' is distinct from '1'
       or jsonb_array_length(native->'measurements') is distinct from 5
       or not (native->'measurements' @> '[{"fitmatch_measurement_code":"waist_circumference","value":78,"unit_code":"cm","basis_code":"garment_waist_circumference"}]')
       or not (native->'measurements' @> '[{"fitmatch_measurement_code":"outseam","value":102,"basis_code":"waist_to_outer_hem"}]')
    then raise exception 'Verified bottoms mapping lost raw rows or changed semantics: %', native; end if;

    ctx := fitmatch_vnext.comparison_target_context(cardigan, cardigan_variant);
    if ctx->>'status' is distinct from 'READY'
       or ctx#>>'{target_comparison_group,group_code}' is distinct from 'B'
       or ctx#>>'{target_comparison_group,source}' is distinct from 'RETAILER_CATEGORY'
    then raise exception 'Exact official cardigan path was not authorized'; end if;
    native := fitmatch_vnext.canonical_measurements_for_size_with_context(
        cardigan_size, ctx->'effective_classification');
    if native->>'raw_measurement_count' is distinct from '5'
       or native->>'unresolved_count' is distinct from '1'
       or jsonb_array_length(native->'measurements') is distinct from 4
       or not (native->'measurements' @> '[{"fitmatch_measurement_code":"chest_circumference","value":111,"unit_code":"cm"}]')
    then raise exception 'Verified cardigan mapping lost raw rows or changed semantics: %', native; end if;

    perform set_config('fitmatch.fixture_owner', old_owner::text, false);
    compared := fitmatch_vnext.comparison_evidence_20260908(reference_jacket, 'unclassified_outerwear', native);
    if jsonb_array_length(compared) is distinct from 1
       or not (compared @> '[{"measurement_code":"shoulder_width","target_value":45}]') then
        raise exception 'Expected only the common cross-shop shoulder basis: %', compared;
    end if;

    perform set_config('fitmatch.fixture_owner', other_owner::text, false);
    if fitmatch_vnext.comparison_evidence_20260908(reference_jacket, 'unclassified_outerwear', native)
       is distinct from '[]'::jsonb then raise exception 'Cross-account comparison leaked evidence'; end if;

    if fitmatch_vnext.comparison_target_context(unmapped,null)->>'status' is distinct from 'COMPARISON_GROUP_REQUIRED'
       or fitmatch_vnext.resolve_measurement('eight_seconds','other_parser','허리둘레','허리둘레',null,'bottoms',78)->>'resolution_status' is distinct from 'UNMAPPED'
       or fitmatch_vnext.resolve_measurement('eight_seconds','eight_seconds','허리둘레','허리둘레',null,'outerwear',78)->>'resolution_status' is distinct from 'UNMAPPED'
       or fitmatch_vnext.resolve_measurement('eight_seconds','eight_seconds','raw_unknown','허리둘레',null,'bottoms',78)->>'resolution_status' is distinct from 'UNMAPPED'
    then raise exception 'An unknown route or measurement basis was approved'; end if;

    begin
        perform fitmatch_vnext.comparison_target_context(bottoms,cardigan_variant);
        raise exception 'Accepted a variant from a different product';
    exception when raise_exception then
        if sqlerrm <> 'Target variant hierarchy mismatch' then raise; end if;
    end;
    raise notice 'PASS SSF retailer group authority, retained raw measurements, exact canonical evidence and account isolation';
end
$verify$;
