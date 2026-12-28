-- Only after explicit rollback approval. Run in a single transaction on QA
-- before the earlier QA400 rollback. Keep all observations and user history.
DO $undo$
DECLARE
  policy constant text := 'retailer-comparison-groups-v3-seven-20260911';
  origin constant text := 'ssf_category_and_construction_20261228';
  removed integer;
BEGIN
  IF current_setting('fitmatch.qa_target_ref',true) IS DISTINCT FROM 'hnkplvyegonlhumlejst'
    OR NOT EXISTS (SELECT FROM fitmatch_vnext.products
        WHERE id='b368519e-4296-409c-bc73-cfd21325547c'
          AND source_code='eight_seconds' AND source_product_key='GM0026101251636')
    OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='fitmatch_vnext.product_comparison_group(uuid)'::regprocedure)
        IS DISTINCT FROM '66ccc6238f82a74f008e43e696398c92'
  THEN RAISE EXCEPTION 'Expected QA400 reference dataset and group resolver'; END IF;

  DELETE FROM fitmatch_catalog.product_comparison_group_overrides
  WHERE policy_version=policy AND source_code='eight_seconds' AND disposition='COMPARABLE'
    AND source_category_key='eight_seconds:SFMA41A05A02'
    AND evidence->>'source'=origin
    AND (external_product_id,group_code,evidence->>'sku') IN (
      ('GM0026091416464','C','356X27WM14'),('GM0026091416465','C','356X27WM15'),
      ('GM0026092835932','D','356X27WM4D'),('GM0026080770243','D','356827SX6Y'));
  GET DIAGNOSTICS removed=ROW_COUNT;
  IF removed <> 4 THEN RAISE EXCEPTION 'Unexpected product reviews. Cancel rollback.'; END IF;

  DELETE FROM fitmatch_catalog.source_category_comparison_groups
  WHERE policy_version=policy AND source_code='eight_seconds' AND disposition='COMPARABLE'
    AND source_category_key='eight_seconds:SFMA41A06A02' AND group_code='E'
    AND category_path=ARRAY['여성','원피스','긴소매 원피스']
    AND source_ids->>'breadcrumb_ids'='SFMA41|SFMA41A06|SFMA41A06A02'
    AND mapping_basis='QA400_EXACT_CATEGORY_20261228'
    AND source_record->>'source'=origin AND source_record->>'sku'='356Y71WCW4';
  IF NOT FOUND THEN RAISE EXCEPTION 'Unexpected dress mapping. Cancel rollback.'; END IF;
END
$undo$;
