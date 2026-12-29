-- Exercise the imported resolver against real production table definitions.
BEGIN;
INSERT INTO fitmatch_vnext.products(id,source_code,source_product_key,product_name,source_extra)
VALUES
('01200000-0000-4000-8000-000000000301','eight_seconds','SYNTHETIC-DENIM','Synthetic SSF denim',
 '{"source_category_path":"여성 > 스커트 > 롱/미디","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A01"}}'),
('01200000-0000-4000-8000-000000000302','eight_seconds','SYNTHETIC-CONFLICT','Synthetic SSF conflict',
 '{"source_category_path":"여성 > 스커트 > 롱/미디","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A02"}}'),
('01200000-0000-4000-8000-000000000303','eight_seconds','GM0026091416464','Synthetic known SSF shorts',
 '{"source_category_path":"여성 > 스커트 > 미니","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A02"}}'),
('01200000-0000-4000-8000-000000000304','eight_seconds','GM0026092835932','Synthetic known SSF skirt',
 '{"source_category_path":"여성 > 스커트 > 미니","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A02"}}'),
('01200000-0000-4000-8000-000000000305','eight_seconds','SYNTHETIC-UNKNOWN-MINI','Synthetic SSF mini',
 '{"source_category_path":"여성 > 스커트 > 미니","structured_facts":{"ssf_category_codes":"SFMA41|SFMA41A05|SFMA41A05A02"}}');
DO $checks$
DECLARE tested record;
BEGIN
  FOR tested IN SELECT * FROM (VALUES
    ('01200000-0000-4000-8000-000000000301'::uuid, 'D', 'RETAILER_CATEGORY'),
    ('01200000-0000-4000-8000-000000000302', NULL, 'UNMAPPED'),
    ('01200000-0000-4000-8000-000000000303', 'C', 'PRODUCT_OVERRIDE'),
    ('01200000-0000-4000-8000-000000000304', 'D', 'PRODUCT_OVERRIDE'),
    ('01200000-0000-4000-8000-000000000305', NULL, 'UNMAPPED')
  ) AS x(id, group_code, mapping_source)
  LOOP
    IF fitmatch_vnext.product_comparison_group(tested.id)->>'group_code' IS DISTINCT FROM tested.group_code
      OR fitmatch_vnext.product_comparison_group(tested.id)->>'mapping_source' IS DISTINCT FROM tested.mapping_source
    THEN RAISE EXCEPTION 'Wrong group or mapping source for fixture %', tested.id;
    END IF;
  END LOOP;

  IF fitmatch_vnext.resolve_measurement(
      'eight_seconds','eight_seconds','엉덩이둘레','엉덩이둘레','comparison_group_skirt','skirts',96
    )->>'fitmatch_measurement_code' IS DISTINCT FROM 'hip_circumference'
    OR fitmatch_vnext.resolve_measurement(
      'eight_seconds','eight_seconds_unverified_ruler','엉덩이둘레','엉덩이둘레','comparison_group_skirt','skirts',96
    )->>'resolution_status' IS DISTINCT FROM 'UNMAPPED'
  THEN RAISE EXCEPTION 'Verified/unverified ruler policy differed';
  END IF;
END
$checks$;
ROLLBACK;
