-- Run on the disposable local fitmatch_qa_regression database populated by
-- qa_retailer_comparison_20261223.sql, after applying the alias migration.

\set ON_ERROR_STOP on
select current_database() = 'fitmatch_qa_regression'
   and inet_server_addr() is null as disposable_fixture \gset
\if :disposable_fixture
\else
  \echo 'Use only the named disposable fixture through a local Unix socket.'
  \quit 1
\endif

begin;

select set_config('fitmatch.fixture_owner', '00000000-0000-4000-8000-000000000901', true);

insert into fitmatch_catalog.source_category_comparison_groups
  (policy_version, source_code, source_category_key, group_code, disposition, category_path)
values
  ('retailer-comparison-groups-v3-seven-20260911', 'uniqlo', 'uniqlo:57893:57966:98234:98344',
   'B', 'COMPARABLE', array['MEN', '아우터', '다운 & 패딩', '심리스']),
  ('retailer-comparison-groups-v3-seven-20260911', 'uniqlo', 'uniqlo:57892:57958:98230:98265',
   'B', 'COMPARABLE', array['WOMEN', '아우터', '다운 & 패딩', '심리스']),
  ('retailer-comparison-groups-v3-seven-20260911', 'uniqlo', 'uniqlo:57893:57966:98234:98347',
   'B', 'COMPARABLE', array['MEN', '아우터', '다운 & 패딩', '재킷']),
  ('retailer-comparison-groups-v3-seven-20260911', 'uniqlo', 'uniqlo:57892:57958:98230:98268',
   'B', 'COMPARABLE', array['WOMEN', '아우터', '다운 & 패딩', '재킷']),
  ('retailer-comparison-groups-v3-seven-20260911', 'uniqlo', 'fixture:seamless-innerwear',
   'F', 'COMPARABLE', array['WOMEN', '이너웨어', '언더웨어', '심리스']);

insert into fitmatch_vnext.products
  (id, source_code, source_product_key, product_name, audience_code, product_structure_code, source_extra)
values
  ('00000000-0000-4000-8000-000000000511', 'uniqlo', 'E492179', 'Synthetic jacket', 'MEN', 'SINGLE',
   '{"source_category_path":"아우터 > 다운 > 재킷","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
  ('00000000-0000-4000-8000-000000000512', 'uniqlo', 'FIXTURE-LEAF', 'Seamless down jacket', 'MEN', 'SINGLE',
   '{"source_category_path":"심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
  ('00000000-0000-4000-8000-000000000513', 'musinsa', 'FIXTURE-OTHER-SOURCE', 'Synthetic jacket', 'MEN', 'SINGLE',
   '{"source_category_path":"아우터 > 다운 > 심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
  ('00000000-0000-4000-8000-000000000514', 'uniqlo', 'FIXTURE-GENDERED', 'Synthetic jacket', 'WOMEN', 'SINGLE',
   '{"source_category_path":"WOMEN > 아우터 > 다운 > 심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
  ('00000000-0000-4000-8000-000000000515', 'uniqlo', 'FIXTURE-ALIASED-SET', 'Synthetic set', 'MEN', 'SET',
   '{"source_category_path":"아우터 > 다운 > 심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
  ('00000000-0000-4000-8000-000000000516', 'uniqlo', 'FIXTURE-UNVERIFIED-PARENT', 'Seamless down jacket', 'MEN', 'SINGLE',
   '{"source_category_path":"아우터 > 솜옷 > 심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
  ('00000000-0000-4000-8000-000000000517', 'uniqlo', 'FIXTURE-INNERWEAR', 'Synthetic underwear', 'WOMEN', 'SINGLE',
   '{"source_category_path":"이너웨어 > 언더웨어 > 심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'),
  ('00000000-0000-4000-8000-000000000518', 'uniqlo', 'FIXTURE-OVERRIDE', 'Synthetic jacket', 'MEN', 'SINGLE',
   '{"source_category_path":"아우터 > 다운 > 심리스","comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}');

insert into fitmatch_catalog.product_comparison_group_overrides
  (policy_version, source_code, external_product_id, source_category_key, disposition)
values
  ('retailer-comparison-groups-v3-seven-20260911', 'uniqlo', 'FIXTURE-OVERRIDE', 'fixture:override', 'EXCLUDED');

do $regression$
declare
  product constant uuid := '00000000-0000-4000-8000-000000000001';
  variant constant uuid := '00000000-0000-4000-8000-000000000019';
  unrelated_variant constant uuid := '00000000-0000-4000-8000-000000000020';
  another_color_size constant uuid := '00000000-0000-4000-8000-000000000109';
  shop_jacket constant uuid := '00000000-0000-4000-8000-000000000511';
  leaf_only constant uuid := '00000000-0000-4000-8000-000000000512';
  other_source constant uuid := '00000000-0000-4000-8000-000000000513';
  gendered constant uuid := '00000000-0000-4000-8000-000000000514';
  garment_set constant uuid := '00000000-0000-4000-8000-000000000515';
  unverified_parent constant uuid := '00000000-0000-4000-8000-000000000516';
  innerwear constant uuid := '00000000-0000-4000-8000-000000000517';
  forced_exclusion constant uuid := '00000000-0000-4000-8000-000000000518';
  own_closet constant text := '00000000-0000-4000-8000-000000000201';
  result jsonb;
  context jsonb;
  preview jsonb;
  candidate_size jsonb;
begin
  result := fitmatch_vnext.product_comparison_group(product);
  if result->>'group_code' is distinct from 'B'
     or result->>'mapping_source' is distinct from 'RETAILER_CATEGORY'
     or result->>'mapping_method' is distinct from 'VERIFIED_CATEGORY_ALIAS'
     or result->>'source_category_key' is not null
     or (select p.source_extra->>'source_category_path' from fitmatch_vnext.products p where p.id=product)
       is distinct from '아우터 > 다운 > 심리스' then
    raise exception 'Alias lost retailer authority, ambiguity, or original path: %', result;
  end if;

  if fitmatch_vnext.product_comparison_group(shop_jacket)->>'group_code' is distinct from 'B'
     or fitmatch_vnext.product_comparison_group(gendered)->>'source_category_key'
       is distinct from 'uniqlo:57892:57958:98230:98265'
     or fitmatch_vnext.product_comparison_group(leaf_only)->>'mapping_source' is distinct from 'UNMAPPED'
     or fitmatch_vnext.product_comparison_group(other_source)->>'mapping_source' is distinct from 'UNMAPPED'
     or fitmatch_vnext.product_comparison_group(unverified_parent)->>'mapping_source' is distinct from 'UNMAPPED'
     or fitmatch_vnext.product_comparison_group(innerwear)->>'group_code' is distinct from 'F'
     or fitmatch_vnext.product_comparison_group(forced_exclusion)->>'mapping_source' is distinct from 'PRODUCT_OVERRIDE'
     or fitmatch_vnext.product_comparison_group(forced_exclusion)->>'status' is distinct from 'EXCLUDED' then
    raise exception 'Alias escaped the reviewed retailer hierarchy or bypassed an override';
  end if;

  context := fitmatch_vnext.comparison_target_context(product, variant, null);
  if context->>'status' is distinct from 'READY'
     or context#>>'{target_comparison_group,source}' is distinct from 'RETAILER_CATEGORY' then
    raise exception 'Native target context still requires manual entry: %', context;
  end if;

  begin
    perform fitmatch_vnext.comparison_target_context(product, unrelated_variant, null);
    raise exception 'Native comparison accepted another product variant';
  exception when raise_exception then
    if sqlerrm <> 'Target variant hierarchy mismatch' then raise; end if;
  end;

  begin
    perform fitmatch_vnext.comparison_target_context(product, variant, 'A');
    raise exception 'Native comparison let an explicit group replace a reviewed alias';
  exception when raise_exception then
    if sqlerrm <> 'Requested comparison group is allowed only when retailer mapping is missing' then raise; end if;
  end;

  begin
    perform fitmatch_vnext.comparison_target_context(garment_set, null, null);
    raise exception 'An alias bypassed the garment-set check';
  exception when raise_exception then
    if sqlerrm <> 'Target product structure is not comparable' then raise; end if;
  end;

  result := public.fitmatch_vnext_find_reference_candidates(product, variant, null);
  preview := result#>'{candidates,0,comparison_preview}';
  if result->>'status' is distinct from 'READY'
     or result#>>'{comparison_group,group_code}' is distinct from 'B'
     or jsonb_array_length(result->'candidates') is distinct from 1
     or result#>>'{candidates,0,closet_item_id}' is distinct from own_closet
     or jsonb_array_length(preview->'authorized_candidate_product_size_ids') is distinct from 7
     or preview->'authorized_candidate_product_size_ids' ? another_color_size::text
     or exists (select from public.fitmatch_ai_product_analyses) then
    raise exception 'Native candidate scope or size identity changed: %', result;
  end if;
  for candidate_size in select value from jsonb_array_elements(preview->'candidates') loop
    if jsonb_array_length(candidate_size->'comparison_measurements') is distinct from 4 then
      raise exception 'Expected all four owner-authorized, same-basis axes: %', candidate_size;
    end if;
  end loop;

  -- A disagreement between the canonical audience branches requires review.
  update fitmatch_catalog.source_category_comparison_groups
  set group_code = 'F'
  where source_category_key = 'uniqlo:57892:57958:98230:98265';
  if fitmatch_vnext.product_comparison_group(product)->>'mapping_source' is distinct from 'UNMAPPED'
     or fitmatch_vnext.comparison_target_context(product, variant, null)->>'status'
       is distinct from 'COMPARISON_GROUP_REQUIRED'
     or fitmatch_vnext.comparison_target_context(product, variant, 'B')->>'status'
       is distinct from 'READY' then
    raise exception 'Conflicting official paths should preserve explicit review';
  end if;

  raise notice 'PASS verified aliases: original facts, precedence, scope, ambiguity, exact color, 7 approved sizes, 4 measurements each, zero AI analysis';
end
$regression$;

rollback;
