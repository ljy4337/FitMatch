-- Local named QA regression database via Unix socket.
\set ON_ERROR_STOP on
\ir eight_seconds_retailer_reference.sql

alter table fitmatch_catalog.source_category_comparison_groups
  add primary key (policy_version, source_code, source_category_key, group_code);
insert into fitmatch_catalog.comparison_groups (group_code, display_name, active)
values ('D', '스커트', true), ('E', '원피스·한벌옷', true);

insert into fitmatch_vnext.products (id, source_code, source_product_key, source_extra)
values
  ('b368519e-4296-409c-bc73-cfd21325547c','eight_seconds','GM0026101251636',
   '{"source_category_path":"여성 > 스커트 > 롱/미디","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A01"}}'),
  ('0ed4da08-eae9-476b-b6df-782d9bdadf6f','musinsa','6411854',
   '{"source_category_path":"원피스/스커트 > 미니원피스","structured_facts":{"retailer_api":{"details":{"data":{"goodsNo":6411854,"baseCategory":"029013003","category":{"categoryDepth1Code":"100","categoryDepth2Code":"100001"}}}}}}'),
  ('00000000-0000-4000-8000-000000000011','eight_seconds','SYNTHETIC-CONFLICT',
   '{"source_category_path":"여성 > 스커트 > 롱/미디","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A02"}}'),
  ('00000000-0000-4000-8000-000000000012','eight_seconds','SYNTHETIC-INCOMPLETE',
   '{"source_category_path":"스커트 > 롱/미디","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A01"}}'),
  ('00000000-0000-4000-8000-000000000013','musinsa','SYNTHETIC-MIXED',
   '{"source_category_path":"원피스/스커트 > 미니스커트","structured_facts":{"retailer_api":{"details":{"data":{"goodsNo":"SYNTHETIC-MIXED","baseCategory":"029014003","category":{"categoryDepth1Code":"100","categoryDepth2Code":"100004"}}}}}}'),
  ('00000000-0000-4000-8000-000000000014','uniqlo','E490443',
   '{"source_category_path":"아우터 > 파카 & 블루종 > 윈드블럭","structured_facts":{"retailer_api":{"details":{"result":{"productId":"E490443-000","breadcrumbs":{"gender":{"id":"57893"},"class":{"id":"57966"},"category":{"id":"58035"},"subcategory":{"id":"112644"}}}}}}}'),
  ('00000000-0000-4000-8000-000000000015','zara','545407572',
   '{"source_category_path":"ZARA > 여성 > 치마 > KNIT SKIRT","structured_facts":{"retailer_api":{"details":{"product":{"id":545407572,"section":1,"familyId":75,"subfamilyId":11281}}}}}'),
  ('00000000-0000-4000-8000-000000000016','zara','FAKE-DIFFERENT-ID',
   '{"source_category_path":"ZARA > 여성 > 치마 > KNIT SKIRT","structured_facts":{"retailer_api":{"details":{"product":{"id":545407572,"section":1,"familyId":75,"subfamilyId":11281}}}}}');

set fitmatch.qa_target_ref = 'hnkplvyegonlhumlejst';
\ir ../qa/20261228044500_qa400_retailer_classification.sql
\ir ../qa/20261228044500_qa400_retailer_classification.sql

DO $checks$
DECLARE
  tested record;
  resolved jsonb;
BEGIN
  IF (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups
      WHERE mapping_basis='QA400_EXACT_CATEGORY_20261228') <> 49 THEN
    RAISE EXCEPTION 'Expected all 49 categories once';
  END IF;
  IF (SELECT count(*) FROM fitmatch_vnext.source_measurement_aliases
      WHERE source_code='eight_seconds') <> 17 THEN
    RAISE EXCEPTION 'Expected 9 old + 8 new exact measurement aliases';
  END IF;
  IF fitmatch_vnext.resolve_measurement(
       'eight_seconds','eight_seconds','엉덩이둘레','엉덩이둘레',
       'comparison_group_skirt','skirts',96
     )->>'fitmatch_measurement_code' IS DISTINCT FROM 'hip_circumference'
     OR fitmatch_vnext.resolve_measurement(
       'eight_seconds','eight_seconds','가슴둘레','가슴둘레',
       'comparison_group_onepiece','dresses',96
     )->'canonical_value' IS DISTINCT FROM '96'::jsonb
     OR fitmatch_vnext.resolve_measurement(
       'eight_seconds','eight_seconds_unverified_ruler','엉덩이둘레','엉덩이둘레',
       'comparison_group_skirt','skirts',96
     )->>'resolution_status' IS DISTINCT FROM 'UNMAPPED'
     OR fitmatch_vnext.resolve_measurement(
       'eight_seconds','eight_seconds','옷길이','옷길이',
       'comparison_group_onepiece','dresses',96
     )->>'resolution_status' IS DISTINCT FROM 'UNMAPPED' THEN
    RAISE EXCEPTION 'Canonical projection mixed scope, basis or unverified rulers';
  END IF;
  FOR tested IN SELECT * FROM (VALUES
    ('b368519e-4296-409c-bc73-cfd21325547c'::uuid,'D'),
    ('0ed4da08-eae9-476b-b6df-782d9bdadf6f','E'),
    ('00000000-0000-4000-8000-000000000011',NULL),
    ('00000000-0000-4000-8000-000000000012',NULL),
    ('00000000-0000-4000-8000-000000000013',NULL),
    ('00000000-0000-4000-8000-000000000014','B'),
    ('00000000-0000-4000-8000-000000000015','D'),
    ('00000000-0000-4000-8000-000000000016',NULL),
    ('00000000-0000-4000-8000-800000000001','C')
  ) t(id, expected_group)
  LOOP
    resolved := fitmatch_vnext.product_comparison_group(tested.id);
    IF resolved->>'group_code' IS DISTINCT FROM tested.expected_group THEN
      RAISE EXCEPTION 'Group mismatch: expected % got %', tested.expected_group, resolved->>'group_code';
    END IF;
  END LOOP;
END
$checks$;
