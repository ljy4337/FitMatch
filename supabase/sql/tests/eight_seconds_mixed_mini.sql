-- Disposable PostgreSQL only. Load QA400's original QA guards and controls first.
\set ON_ERROR_STOP on
\ir qa400_retailer_classification.sql
ALTER TABLE fitmatch_catalog.product_comparison_group_overrides
  ADD PRIMARY KEY (policy_version,source_code,external_product_id);

WITH sample(gm,sku,dress) AS (VALUES
  ('GM0026091416464','356X27WM14',false),('GM0026091416465','356X27WM15',false),
  ('GM0026092835932','356X27WM4D',false),('GM0026080770243','356827SX6Y',false),
  ('GM0026102770874','356Y71WCW4',true),('UNKNOWN-MINI','TEST1',false),
  ('OTHER-DRESS','TEST2',true),('CODE-CONFLICT','TEST3',true)
), inserted AS (
  INSERT INTO fitmatch_vnext.products(id,source_code,source_product_key,source_extra)
  SELECT gen_random_uuid(),'eight_seconds',gm,jsonb_build_object(
    'source_category_path',CASE WHEN dress THEN '여성 > 원피스 > 긴소매 원피스' ELSE '여성 > 스커트 > 미니' END,
    'structured_facts',jsonb_build_object(
      'ssf_category_codes', CASE WHEN dress AND gm <> 'CODE-CONFLICT'
        THEN 'SFMA41|SFMA41A06|SFMA41A06A02' ELSE 'SFMA41|SFMA41A05|SFMA41A05A02' END,
      'ssf_ruler_url',CASE WHEN dress THEN 'https://img.ssfshop.com/size_gd/pc_01_size_dress_kr_230523.png'
        ELSE 'https://img.ssfshop.com/size_gd/pc_07_size_skirt_kr_230523.png' END))
  FROM sample RETURNING id,source_product_key
)
INSERT INTO fitmatch_vnext.product_variants(id,product_id,source_variant_key)
SELECT gen_random_uuid(),i.id,s.sku FROM sample s JOIN inserted i ON i.source_product_key=s.gm;

WITH sizes AS (
  INSERT INTO fitmatch_vnext.product_sizes(id,variant_id,source_size_key,size_label)
  SELECT gen_random_uuid(),id,'SSF-S','S' FROM fitmatch_vnext.product_variants
  WHERE source_variant_key IN ('356X27WM14','356X27WM15','356X27WM4D','356827SX6Y','356Y71WCW4')
  RETURNING id,variant_id
)
INSERT INTO fitmatch_vnext.product_size_measurements(product_size_id,raw_label,raw_unit_code,raw_value)
SELECT s.id,CASE WHEN v.source_variant_key IN ('356X27WM14','356X27WM15') THEN '허벅지너비'
                 WHEN v.source_variant_key='356Y71WCW4' THEN '소매길이' ELSE '밑단너비' END,'cm',38
FROM sizes s JOIN fitmatch_vnext.product_variants v ON v.id=s.variant_id;

\ir ../qa/20261228080000_eight_seconds_mixed_mini.sql
\ir ../qa/20261228080000_eight_seconds_mixed_mini.sql
DO $regression$
BEGIN
  IF (SELECT count(*) FROM fitmatch_catalog.product_comparison_group_overrides
      WHERE evidence->>'source'='ssf_category_and_construction_20261228') <> 4
    OR (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups
      WHERE source_record->>'source'='ssf_category_and_construction_20261228') <> 1
    OR EXISTS (SELECT FROM fitmatch_vnext.products p
      WHERE p.source_code='eight_seconds' AND p.source_product_key IN ('UNKNOWN-MINI','OTHER-DRESS','CODE-CONFLICT')
        AND fitmatch_vnext.product_comparison_group(p.id)->>'group_code' IS DISTINCT FROM
            (CASE WHEN p.source_product_key='OTHER-DRESS' THEN 'E' END))
  THEN RAISE EXCEPTION 'SSF ambiguous products, code mismatch or reviewed counts failed'; END IF;
  RAISE NOTICE 'PASS SSF distinct types, exact path, unknown mini hold and repeat apply';
END
$regression$;

BEGIN;
\ir ../qa/20261228080000_eight_seconds_mixed_mini_Rollback.sql
DO $verify_undo$
BEGIN
  IF EXISTS (SELECT FROM fitmatch_catalog.product_comparison_group_overrides
               WHERE evidence->>'source'='ssf_category_and_construction_20261228')
    OR (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups
        WHERE mapping_basis='QA400_EXACT_CATEGORY_20261228') <> 49 THEN
    RAISE EXCEPTION 'QA400 references not restored';
  END IF;
  RAISE NOTICE 'PASS SSF rollback to previous 49 categories';
END
$verify_undo$;
ROLLBACK;
