-- QA reference data only. Apply after QA400 in a single transaction with
-- SET LOCAL fitmatch.qa_target_ref = 'hnkplvyegonlhumlejst'.
-- SSF groups both shorts with skirt overlays and skirts under one breadcrumb.
-- The public description and realSize chart were reviewed together on 2026-12-28.
-- No category-wide mini mapping, measurement aliases or changes to the resolver.
DO $ssf$
DECLARE
  policy constant text := 'retailer-comparison-groups-v3-seven-20260911';
  mini_key constant text := 'eight_seconds:SFMA41A05A02';
  dress_key constant text := 'eight_seconds:SFMA41A06A02';
  reviewed record;
  proof jsonb;
  resolved jsonb;
  product_id_ uuid;
BEGIN
  IF current_setting('fitmatch.qa_target_ref',true) IS DISTINCT FROM 'hnkplvyegonlhumlejst'
    OR NOT EXISTS (SELECT FROM fitmatch_vnext.products
        WHERE id='b368519e-4296-409c-bc73-cfd21325547c'
          AND source_code='eight_seconds' AND source_product_key='GM0026101251636')
    OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='fitmatch_vnext.product_comparison_group(uuid)'::regprocedure)
        IS DISTINCT FROM '66ccc6238f82a74f008e43e696398c92'
  THEN RAISE EXCEPTION 'Expected QA400 reference dataset and group resolver'; END IF;

  IF EXISTS (SELECT FROM fitmatch_catalog.source_category_comparison_groups
      WHERE policy_version=policy AND source_code='eight_seconds'
        AND (source_category_key=mini_key OR category_path=ARRAY['여성','스커트','미니']))
  THEN RAISE EXCEPTION 'Mixed SSF path must be reviewed per product'; END IF;

  FOR reviewed IN SELECT * FROM (VALUES
    ('GM0026091416464','356X27WM14','C','치마바지 구조','허벅지너비'),
    ('GM0026091416465','356X27WM15','C','치마바지 구조','허벅지너비'),
    ('GM0026092835932','356X27WM4D','D','미니스커트','밑단너비'),
    ('GM0026080770243','356827SX6Y','D','스커트','밑단너비'),
    ('GM0026102770874','356Y71WCW4','E','긴소매 원피스','소매길이')
  ) v(gm,sku,grp,construction,chart_label)
  LOOP
    SELECT p.id INTO STRICT product_id_
    FROM fitmatch_vnext.products p JOIN fitmatch_vnext.product_variants v ON v.product_id=p.id
    WHERE p.source_code='eight_seconds' AND p.source_product_key=reviewed.gm
      AND v.source_variant_key=reviewed.sku
      AND EXISTS (SELECT FROM fitmatch_vnext.product_sizes z
          JOIN fitmatch_vnext.product_size_measurements m ON m.product_size_id=z.id
          WHERE z.variant_id=v.id AND m.raw_label=reviewed.chart_label
            AND m.raw_unit_code='cm' AND m.raw_value>0)
      AND p.source_extra->>'source_category_path' = CASE WHEN reviewed.grp='E'
        THEN '여성 > 원피스 > 긴소매 원피스' ELSE '여성 > 스커트 > 미니' END
      AND p.source_extra#>>'{structured_facts,ssf_category_codes}' = CASE WHEN reviewed.grp='E'
        THEN 'SFMA41|SFMA41A06|SFMA41A06A02' ELSE 'SFMA41|SFMA41A05|SFMA41A05A02' END
      AND p.source_extra#>>'{structured_facts,ssf_ruler_url}' = CASE WHEN reviewed.grp='E'
        THEN 'https://img.ssfshop.com/size_gd/pc_01_size_dress_kr_230523.png'
        ELSE 'https://img.ssfshop.com/size_gd/pc_07_size_skirt_kr_230523.png' END;

    proof := jsonb_build_object('source','ssf_category_and_construction_20261228',
        'product_url','https://www.ssfshop.com/8-seconds/' || reviewed.gm || '/good',
        'sku',reviewed.sku,'construction',reviewed.construction,'chart_label',reviewed.chart_label);
    IF reviewed.grp='E' THEN
      INSERT INTO fitmatch_catalog.source_category_comparison_groups (
        policy_version,source_code,source_category_key,group_code,disposition,
        category_path,source_ids,source_names,audience_codes,product_count,
        sample_products,mapping_basis,notes,source_record
      ) VALUES (
        policy,'eight_seconds',dress_key,'E','COMPARABLE',
        ARRAY['여성','원피스','긴소매 원피스'],
        '{"breadcrumb_ids":"SFMA41|SFMA41A06|SFMA41A06A02","dspCtgryNo":"SFMA41A06A02"}',
        '{"breadcrumb":["여성","원피스","긴소매 원피스"]}',ARRAY['WOMEN'],1,
        jsonb_build_array(jsonb_build_object('product_id',reviewed.gm,'product_url',proof->>'product_url','audience','WOMEN')),
        'QA400_EXACT_CATEGORY_20261228',ARRAY[]::text[],proof
      ) ON CONFLICT (policy_version,source_code,source_category_key,group_code) DO NOTHING;
      IF (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups
          WHERE policy_version=policy AND source_code='eight_seconds' AND source_category_key=dress_key) <> 1
        OR NOT EXISTS (SELECT FROM fitmatch_catalog.source_category_comparison_groups
          WHERE policy_version=policy AND source_code='eight_seconds' AND source_category_key=dress_key
            AND mapping_basis='QA400_EXACT_CATEGORY_20261228' AND source_record=proof
            AND source_ids->>'dspCtgryNo'='SFMA41A06A02')
      THEN RAISE EXCEPTION 'Conflicting SSF long-sleeve dress mapping'; END IF;
    ELSE
      INSERT INTO fitmatch_catalog.product_comparison_group_overrides (
        policy_version,source_code,external_product_id,source_category_key,
        group_code,disposition,reason,evidence
      ) VALUES (policy,'eight_seconds',reviewed.gm,mini_key,reviewed.grp,
          'COMPARABLE','SSF 미니 혼합 분류. 공식 상품 구조 및 실측표 개별 검토',proof)
      ON CONFLICT (policy_version,source_code,external_product_id) DO NOTHING;
      IF NOT EXISTS (SELECT FROM fitmatch_catalog.product_comparison_group_overrides
        WHERE policy_version=policy AND source_code='eight_seconds' AND external_product_id=reviewed.gm
          AND source_category_key=mini_key AND evidence=proof)
      THEN RAISE EXCEPTION 'Conflicting SSF product review for %',reviewed.gm; END IF;
    END IF;
    resolved := fitmatch_vnext.product_comparison_group(product_id_);
    IF resolved->>'group_code' IS DISTINCT FROM reviewed.grp
      OR resolved->>'status' IS DISTINCT FROM 'COMPARABLE'
      OR resolved->>'mapping_source' IS DISTINCT FROM (CASE WHEN reviewed.grp='E'
            THEN 'RETAILER_CATEGORY' ELSE 'PRODUCT_OVERRIDE' END)
    THEN RAISE EXCEPTION 'Unexpected group for %',reviewed.gm; END IF;
  END LOOP;
END
$ssf$;
