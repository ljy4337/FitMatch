-- Local-only QA comparison regression. Run through a local Unix socket in an
-- empty database named fitmatch_qa_regression with ON_ERROR_STOP.
-- The captures contain the original QA functions, unchanged dependencies
-- including the v3 completion validator, and table shapes. All data below is synthetic.

\set ON_ERROR_STOP on
select current_database() = 'fitmatch_qa_regression'
  and inet_server_addr() is null as disposable_fixture \gset
\if :disposable_fixture
\else
  \echo 'Use only the named disposable fixture through a local Unix socket.'
  \quit 1
\endif

create schema auth;
create schema extensions;
create schema fitmatch_vnext;
create schema fitmatch_catalog;
create extension pgcrypto with schema extensions;

create function auth.uid() returns uuid
language sql stable
as $$ select nullif(current_setting('fitmatch.fixture_owner', true), '')::uuid $$;

\ir 20260924_performance_tables_fixture.sql
\ir fixtures/qa_retailer_comparison_20261223/qa-tables.sql

-- Load the exact production-shaped SQL bodies into the synthetic fixture.
-- Some unexercised branches refer to tables outside this fixture.
set check_function_bodies = off;
\ir fixtures/qa_retailer_comparison_20261223/qa-support.sql
\ir fixtures/qa_retailer_comparison_20261223/qa-before.sql
reset check_function_bodies;

insert into fitmatch_catalog.comparison_groups (group_code, display_name, active)
values ('A', '상의', true), ('B', '아우터', true);

insert into fitmatch_catalog.source_category_comparison_groups
  (policy_version, source_code, source_category_key, group_code, disposition, category_path)
values ('retailer-comparison-groups-v3-seven-20260911', 'uniqlo', 'fixture:verified-outerwear',
  'B', 'COMPARABLE', array['MEN', '공식 경로', '아우터']);

insert into fitmatch_vnext.comparison_policies
  (policy_code, is_active, policy_version, policy_checksum, min_common_measurements,
   required_any_min, audience_policy_code, sleeve_mismatch_policy,
   lower_length_mismatch_policy, body_length_mismatch_policy)
values ('unclassified_outerwear', true, 'fixture-v1', 'fixture-policy', 1, 0,
   'ADULT_ANY', 'IGNORE', 'IGNORE', 'IGNORE');

insert into fitmatch_vnext.garment_types
  (garment_type_code, category_code, comparison_policy_code, is_active)
values ('comparison_group_outerwear', 'outerwear', 'unclassified_outerwear', true),
       ('puffer_jacket', 'outerwear', 'unclassified_outerwear', true);

-- The code/axis joins match the official color-19 evidence. Numbers and
-- identities below are synthetic and do not represent a user's garments.
create temporary table fixture_axes (
  raw_code text, measurement_code text, basis text, region text,
  representation text, reference_value numeric, weight numeric
);
insert into fixture_axes values
  ('body-length', 'back_length', 'back_neck_to_hem', 'BODY_LENGTH', 'LENGTH', 70, 0.8),
  ('body-width', 'chest_width', 'chest_pit_to_pit', 'CHEST', 'FLAT_WIDTH', 55, 1.5),
  ('shoulder-width', 'shoulder_width', 'shoulder_seam_to_seam', 'SHOULDER', 'FLAT_WIDTH', 48, 1.1),
  ('sleeve-length-cb', 'sleeve_center_back_length', 'sleeve_center_back_to_cuff', 'SLEEVE', 'LENGTH', 84, 1.0);

insert into fitmatch_vnext.fitmatch_measurements
  (measurement_code, canonical_unit_code, canonical_basis_code, representation_code, body_region_code, is_active)
select measurement_code, 'cm', basis, representation, region, true from fixture_axes;

insert into fitmatch_vnext.source_measurements
  (source_measurement_code, source_code, measurement_basis_code, representation_code, is_comparable, is_active)
select 'fixture.uniqlo.' || raw_code, 'uniqlo', basis, representation, true, true from fixture_axes;

insert into fitmatch_vnext.source_measurement_aliases
  (source_code, parser_code, raw_code, garment_type_code, source_measurement_code, priority, is_verified, is_active)
select 'uniqlo', 'fixture-parser', raw_code, 'puffer_jacket', 'fixture.uniqlo.' || raw_code, 100, true, true
from fixture_axes;

insert into fitmatch_vnext.source_measurement_mappings
  (source_measurement_code, fitmatch_measurement_code, scale_factor, offset_value, is_verified, is_active)
select 'fixture.uniqlo.' || raw_code, measurement_code, 1, 0, true, true from fixture_axes;

insert into fitmatch_vnext.comparison_metrics
  (comparison_policy_code, metric_mode, fitmatch_measurement_code, weight, requirement_mode, priority, is_active)
select 'unclassified_outerwear', 'CANONICAL', measurement_code, weight,
  case when measurement_code = 'chest_width' then 'REQUIRED_ANY' else 'OPTIONAL' end, 0, true
from fixture_axes;

insert into fitmatch_vnext.products
  (id, source_code, source_product_key, product_name, audience_code,
   product_structure_code, garment_type_code, classification_status, source_extra)
values
 ('00000000-0000-4000-8000-000000000001', 'uniqlo', 'E492561', 'Synthetic seamless jacket', 'MEN',
  'UNKNOWN', 'puffer_jacket', 'CONFIRMED',
  '{"source_category_path":"아우터 > 다운 > 심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
 ('00000000-0000-4000-8000-000000000002', 'uniqlo', 'FIXTURE-MAPPED', 'Synthetic mapped jacket', 'MEN',
  'SINGLE', 'puffer_jacket', 'CONFIRMED',
  '{"source_category_path":"공식 경로 > 아우터","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
 ('00000000-0000-4000-8000-000000000003', 'uniqlo', 'FIXTURE-SET', 'Synthetic mixed set', 'MEN',
  'SET', 'puffer_jacket', 'CONFIRMED', '{"comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
 ('00000000-0000-4000-8000-000000000004', 'uniqlo', 'FIXTURE-UNVERIFIED', 'Synthetic unknown structure', 'MEN',
  'UNKNOWN', 'puffer_jacket', 'CONFIRMED', '{}');

insert into fitmatch_vnext.product_variants (id, product_id, source_variant_key, color_code, sort_order)
values
 ('00000000-0000-4000-8000-000000000019', '00000000-0000-4000-8000-000000000001', '19', '19', 0),
 ('00000000-0000-4000-8000-000000000009', '00000000-0000-4000-8000-000000000001', '09', '09', 1),
 ('00000000-0000-4000-8000-000000000020', '00000000-0000-4000-8000-000000000002', '00', '00', 0);

insert into fitmatch_vnext.product_sizes (id, variant_id, source_size_key, size_label, availability_status, sort_order)
select ('00000000-0000-4000-8000-' || lpad((100 + n)::text, 12, '0'))::uuid,
  '00000000-0000-4000-8000-000000000019', n::text,
  (array['XS', 'S', 'M', 'L', 'XL', 'XXL', '3XL'])[n], 'AVAILABLE', n
from generate_series(1, 7) n;

insert into fitmatch_vnext.product_sizes (id, variant_id, source_size_key, size_label, availability_status, sort_order)
values ('00000000-0000-4000-8000-000000000109', '00000000-0000-4000-8000-000000000009', '4', 'L', 'AVAILABLE', 4),
       ('00000000-0000-4000-8000-000000000120', '00000000-0000-4000-8000-000000000020', '4', 'L', 'AVAILABLE', 4);

insert into fitmatch_vnext.product_size_measurements
  (product_size_id, parser_code, raw_code, raw_label, raw_value, raw_unit_code, evidence_fingerprint, is_current)
select ps.id, 'fixture-parser', a.raw_code, a.raw_code, a.reference_value + ps.sort_order / 2.0, 'cm',
  ps.id::text || ':' || a.raw_code, true
from fitmatch_vnext.product_sizes ps cross join fixture_axes a;

insert into fitmatch_vnext.closet_items
  (id, user_id, product_id, product_variant_id, product_size_id, item_name, size_label, garment_type_code,
   audience_code, deleted_at, comparison_group_code, comparison_group_source,
   comparison_group_policy_version, is_reference)
values
 ('00000000-0000-4000-8000-000000000201','00000000-0000-4000-8000-000000000901',
  '00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000009',
  '00000000-0000-4000-8000-000000000109','Synthetic owned outerwear','L','puffer_jacket','MEN',
  null,'B','RETAILER_CATEGORY','retailer-comparison-groups-v3-seven-20260911',false),
 ('00000000-0000-4000-8000-000000000202','00000000-0000-4000-8000-000000000901',
  '00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000009',
  '00000000-0000-4000-8000-000000000109','Synthetic legacy group A','L','puffer_jacket','MEN',
  null,'A','AI_RAW_EVIDENCE','fitmatch-raw-ai-v3',false),
 ('00000000-0000-4000-8000-000000000203','00000000-0000-4000-8000-000000000902',
  '00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000009',
  '00000000-0000-4000-8000-000000000109','Synthetic other owner','L','puffer_jacket','MEN',
  null,'B','RETAILER_CATEGORY','retailer-comparison-groups-v3-seven-20260911',false),
 ('00000000-0000-4000-8000-000000000204','00000000-0000-4000-8000-000000000901',
  '00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000009',
  '00000000-0000-4000-8000-000000000109','Synthetic deleted','L','puffer_jacket','MEN',
  now(),'B','RETAILER_CATEGORY','retailer-comparison-groups-v3-seven-20260911',false);

insert into fitmatch_vnext.closet_item_measurements
  (closet_item_id, source_measurement_code, fitmatch_measurement_code, value, unit_code, value_source)
select ci.id, 'fixture.uniqlo.' || a.raw_code, a.measurement_code, a.reference_value, 'cm', 'CANONICAL'
from fitmatch_vnext.closet_items ci cross join fixture_axes a;

select set_config('fitmatch.fixture_owner', '00000000-0000-4000-8000-000000000901', false);

do $before$
declare
  product constant uuid := '00000000-0000-4000-8000-000000000001';
  color_19 constant uuid := '00000000-0000-4000-8000-000000000019';
begin
  if fitmatch_vnext.product_comparison_unit_decision(product)->>'reason'
      is distinct from 'AI_ANALYSIS_REQUIRED' then
    raise exception 'Fixture did not reproduce existing AI authority requirement';
  end if;
  begin
    perform public.fitmatch_vnext_find_reference_candidates(product, color_19, 'B');
    raise exception 'Old QA accepted an absent AI analysis';
  exception when raise_exception then
    if sqlerrm <> 'Target product structure is not comparable' then raise; end if;
  end;
  raise notice 'PASS before: same QA structure blocker through candidate API';
end
$before$;

\if :{?setup_only}
  \quit
\endif

\ir ../../migrations/20261223060907_qa_retailer_comparison_authority.sql

do $after$
declare
  product constant uuid := '00000000-0000-4000-8000-000000000001';
  color_19 constant uuid := '00000000-0000-4000-8000-000000000019';
  other_product_variant constant uuid := '00000000-0000-4000-8000-000000000020';
  other_color_size constant uuid := '00000000-0000-4000-8000-000000000109';
  mapped_product constant uuid := '00000000-0000-4000-8000-000000000002';
  owned_closet constant uuid := '00000000-0000-4000-8000-000000000201';
  legacy_ai_closet constant uuid := '00000000-0000-4000-8000-000000000202';
  foreign_closet constant uuid := '00000000-0000-4000-8000-000000000203';
  deleted_closet constant uuid := '00000000-0000-4000-8000-000000000204';
  client_comparison constant uuid := '00000000-0000-4000-8000-000000000301';
  result jsonb;
  candidate jsonb;
  eligible jsonb;
  request jsonb;
  started jsonb;
  completion jsonb;
  receipt jsonb;
  stored fitmatch_vnext.comparisons%rowtype;
  checked_size jsonb;
begin
  if fitmatch_vnext.product_comparison_group(product)->>'mapping_source'
      is distinct from 'UNMAPPED'
     or fitmatch_vnext.product_comparison_group(mapped_product)->>'group_code'
      is distinct from 'B'
     or fitmatch_vnext.product_comparison_unit_decision(product)->>'reason'
      is distinct from 'UNKNOWN_STRUCTURE_ONE_COHERENT_CONTRACT'
     or fitmatch_vnext.product_comparison_unit_decision('00000000-0000-4000-8000-000000000003')->>'reason'
      is distinct from 'MIXED_GARMENT_SET'
     or (fitmatch_vnext.product_comparison_unit_decision('00000000-0000-4000-8000-000000000004')->>'eligible')::boolean
      is distinct from false then
    raise exception 'Retailer mapping or single-garment proof was bypassed';
  end if;

  begin
    perform public.fitmatch_vnext_find_reference_candidates(product, other_product_variant, 'B');
    raise exception 'Accepted another product variant';
  exception when raise_exception then
    if sqlerrm <> 'Target variant hierarchy mismatch' then raise; end if;
  end;

  result := public.fitmatch_vnext_find_reference_candidates(product, color_19, 'B');
  if result->>'status' is distinct from 'READY'
     or result#>>'{target_comparison_group,source}' is distinct from 'SESSION_USER_SELECTED'
     or jsonb_array_length(result->'candidates') is distinct from 1
     or jsonb_array_length(result->'blocked') is distinct from 1
     or result#>>'{blocked,0,closet_item_id}' is distinct from legacy_ai_closet::text
     or result#>>'{blocked,0,reason_code}' is distinct from 'INCOMPATIBLE_BODY_REGION'
     or fitmatch_vnext.closet_comparison_group(legacy_ai_closet)->>'source'
      is distinct from 'AI_RAW_EVIDENCE'
     or fitmatch_vnext.closet_comparison_group(foreign_closet) is not null
     or fitmatch_vnext.closet_comparison_group(deleted_closet) is not null then
    raise exception 'Wrong group, scope, or frozen Closet provenance: %', result;
  end if;

  candidate := result->'candidates'->0;
  eligible := candidate->'comparison_preview';
  if candidate->>'closet_item_id' is distinct from owned_closet::text
     or jsonb_array_length(eligible->'authorized_candidate_product_size_ids') is distinct from 7
     or eligible->'authorized_candidate_product_size_ids' ? other_color_size::text then
    raise exception 'Candidate identity or selected color sizes changed: %', candidate;
  end if;
  for checked_size in select value from jsonb_array_elements(eligible->'candidates') loop
    if jsonb_array_length(checked_size->'comparison_measurements') is distinct from 4 then
      raise exception 'Expected four matching frozen canonical measurements: %', checked_size;
    end if;
  end loop;

  request := jsonb_build_object(
    'client_comparison_id', client_comparison, 'reference_closet_item_id', owned_closet,
    'target_product_id', product, 'target_variant_id', color_19,
    'requested_comparison_group_code', 'B', 'manual_explicit', true,
    'effective_authority_fingerprint', eligible->>'effective_authority_fingerprint',
    'candidate_authority_fingerprint', eligible->>'candidate_authority_fingerprint',
    'candidate_product_size_ids', eligible->'authorized_candidate_product_size_ids'
  );
  begin
    perform fitmatch_vnext.begin_comparison(request || jsonb_build_object('authorization_product_size_id', other_color_size));
    raise exception 'BEGIN accepted evidence from a different color';
  exception when raise_exception then
    if sqlerrm <> 'authorization_product_size_id is not DB-authorized' then raise; end if;
  end;

  started := fitmatch_vnext.begin_comparison(request);
  select * into strict stored from fitmatch_vnext.comparisons where client_comparison_id = client_comparison;
  if started->>'result_status' is distinct from 'PENDING'
     or stored.reference_closet_item_id is distinct from owned_closet
     or stored.target_variant_id is distinct from color_19
     or jsonb_array_length(stored.reference_snapshot->'measurements') is distinct from 4
     or jsonb_array_length(stored.target_snapshot->'authorized_candidate_product_size_ids') is distinct from 7 then
    raise exception 'BEGIN failed to freeze the reviewed retailer comparison: %', started;
  end if;

  if fitmatch_vnext.begin_comparison(request)->>'idempotent' is distinct from 'true' then
    raise exception 'BEGIN retry did not reuse the saved snapshot';
  end if;

  -- The fixture ranks XS first. Each successive size adds 0.5cm to all
  -- four positive measurements, so the shared case scores are deterministic.
  with ranked as (
    select (c->>'product_size_id')::uuid product_size_id, ps.sort_order,
       round(100 - ps.sort_order * 2.5) score, c->'comparison_measurements' rows
    from jsonb_array_elements(stored.target_snapshot->'candidates') c
    join fitmatch_vnext.product_sizes ps on ps.id = (c->>'product_size_id')::uuid
  )
  select jsonb_build_object(
    'recommended_product_size_id', (select product_size_id from ranked where sort_order = 1),
    'score', 98, 'reliability', 4, 'coverage', 1,
    'engine_version', 'fitmatch-ios-vnext-snapshot-v3',
    'ranking_measurement_codes', (select jsonb_agg(measurement_code order by measurement_code) from fixture_axes),
    'candidate_size_ranking', (select jsonb_agg(
      jsonb_build_object('product_size_id', product_size_id, 'rank', sort_order, 'score', score) order by sort_order
    ) from ranked),
    'metric_evidence', (select jsonb_agg(m || jsonb_build_object('product_size_id', product_size_id))
                        from ranked cross join lateral jsonb_array_elements(rows) m)
  ) into completion;

  begin
    perform fitmatch_vnext.complete_comparison(stored.id, completion || '{"ranking_measurement_codes":["chest_width"]}'::jsonb);
    raise exception 'Completion accepted a forged v3 ranking-axis set';
  exception when raise_exception then
    if sqlerrm not like 'V3 %' then raise; end if;
  end;

  receipt := fitmatch_vnext.complete_comparison(stored.id, completion);
  if receipt->>'completed' is distinct from 'true'
     or receipt->>'validated_evidence_count' is distinct from '28'
     or fitmatch_vnext.complete_comparison(stored.id, completion)->>'idempotent' is distinct from 'true'
     or not exists (
       select 1 from fitmatch_vnext.comparisons c
       where c.id = stored.id and c.result_status = 'COMPLETED'
         and c.fit_score = 98
         and c.recommended_product_size_id = '00000000-0000-4000-8000-000000000101'
         and c.reference_snapshot is not distinct from stored.reference_snapshot
         and c.target_snapshot is not distinct from stored.target_snapshot
     ) then
    raise exception 'V3 completion lost score evidence, frozen snapshots, or idempotency: %', receipt;
  end if;
  if exists (select 1 from public.fitmatch_ai_product_analyses)
     or (select count(*) from fitmatch_vnext.closet_item_measurements) <> 16 then
    raise exception 'Comparison modified the AI or frozen Closet measurements';
  end if;
  raise notice 'PASS after: retailer group/structure gates, candidate API, exact color, frozen BEGIN, and v3 completion with zero AI analysis';
end
$after$;

do $recovery$
declare
  product constant uuid := '00000000-0000-4000-8000-000000000001';
  color_19 constant uuid := '00000000-0000-4000-8000-000000000019';
  official_size constant uuid := '00000000-0000-4000-8000-000000000103';
  owner constant uuid := '00000000-0000-4000-8000-000000000901';
  other_owner constant uuid := '00000000-0000-4000-8000-000000000902';
  request_id constant uuid := '00000000-0000-4000-8000-000000000401';
  session_context jsonb;
  canonical jsonb;
  chest numeric;
begin
  session_context := fitmatch_vnext.comparison_target_context(product, color_19, 'B')->'effective_classification';
  insert into fitmatch_vnext.user_size_recoveries
    (owner_id, request_id, product_id, variant_id, official_size_id,
     size_label, input_source, canonical_measurements, original_rows, created_at)
  values (owner, request_id, product, color_19, official_size, 'M', 'USER_MANUAL',
    '[{"fitmatch_measurement_code":"chest_width","unit_code":"cm","basis_code":"chest_pit_to_pit","value":77}]',
    '[{"value":77}]', now());
  insert into fitmatch_vnext.active_user_size_recoveries values (owner, product, color_19, request_id);

  canonical := fitmatch_vnext.canonical_measurements_for_session_group(official_size, session_context);
  select (m->>'value')::numeric into chest
  from jsonb_array_elements(canonical->'measurements') m
  where m->>'fitmatch_measurement_code' = 'chest_width';
  if chest is distinct from 77 or canonical->>'recovery_request_id' is distinct from request_id::text
     or canonical->>'classification_context_source' is distinct from 'SESSION_USER_SELECTED'
     or jsonb_array_length(canonical->'measurements') is distinct from 4 then
    raise exception 'Existing owner-scoped recovery wrapper no longer merges official measurements';
  end if;

  perform set_config('fitmatch.fixture_owner', other_owner::text, true);
  canonical := fitmatch_vnext.canonical_measurements_for_session_group(official_size, session_context);
  select (m->>'value')::numeric into chest
  from jsonb_array_elements(canonical->'measurements') m
  where m->>'fitmatch_measurement_code' = 'chest_width';
  if chest is distinct from 56.5 or canonical ? 'recovery_request_id' then
    raise exception 'Comparison used another owner recovery';
  end if;
  if jsonb_array_length(fitmatch_vnext.comparison_evidence_20260908(
       '00000000-0000-4000-8000-000000000201', 'unclassified_outerwear', canonical)) is distinct from 0 then
    raise exception 'Comparison evidence exposed another owner frozen measurements';
  end if;
  raise notice 'PASS recovery: owner-specific overlay and frozen reference isolation preserved';
end
$recovery$;
