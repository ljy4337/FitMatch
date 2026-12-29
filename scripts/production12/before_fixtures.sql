-- Two synthetic closet owners existing before the migration.
INSERT INTO auth.users(id) VALUES
('01200000-0000-4000-8000-000000000001'), ('01200000-0000-4000-8000-000000000002');
INSERT INTO fitmatch_vnext.closet_items
    (id,user_id,client_item_id,item_name,audience_code,garment_type_code,classification_source,measurement_mode)
VALUES
    ('01200000-0000-4000-8000-000000000101','01200000-0000-4000-8000-000000000001',
     '01200000-0000-4000-8000-000000000201','Legacy synthetic jacket A','MEN','comparison_group_outerwear','USER_EXPLICIT','CANONICAL'),
    ('01200000-0000-4000-8000-000000000102','01200000-0000-4000-8000-000000000002',
     '01200000-0000-4000-8000-000000000202','Legacy synthetic jacket B','MEN','comparison_group_outerwear','USER_EXPLICIT','CANONICAL');

INSERT INTO fitmatch_vnext.products(id,source_code,source_product_key,product_name)
VALUES ('01200000-0000-4000-8000-000000000401','uniqlo','SYNTHETIC-LEGACY','Synthetic legacy product');
INSERT INTO fitmatch_vnext.product_variants(id,product_id,source_variant_key)
VALUES ('01200000-0000-4000-8000-000000000402','01200000-0000-4000-8000-000000000401','synthetic-color');
INSERT INTO fitmatch_vnext.product_sizes(id,variant_id,source_size_key,size_label)
VALUES ('01200000-0000-4000-8000-000000000403','01200000-0000-4000-8000-000000000402','synthetic-M','M');

INSERT INTO fitmatch_vnext.comparisons(
  id,user_id,client_comparison_id,reference_closet_item_id,target_product_id,target_variant_id,
  comparison_mode,reference_item_name_snapshot,target_product_name_snapshot,reference_garment_type_snapshot,
  target_garment_type_snapshot,reference_audience_snapshot,target_audience_snapshot,result_status,
  engine_version,recommended_product_size_id,recommended_size_label,fit_score,reliability_level,coverage_ratio,
  result_payload_hash,completed_at,reference_snapshot,target_snapshot,authority_snapshot,policy_snapshot,
  result_evidence,deleted_at
)
SELECT
  fixture.id::uuid,fixture.owner_id::uuid,fixture.client_id::uuid,
  '01200000-0000-4000-8000-000000000101','01200000-0000-4000-8000-000000000401',
  '01200000-0000-4000-8000-000000000402','CANONICAL','Legacy synthetic jacket A','Synthetic legacy product',
  'comparison_group_outerwear','comparison_group_outerwear','MEN','MEN','COMPLETED','fitmatch-v1',
  '01200000-0000-4000-8000-000000000403','M',93,3,1,
  'synthetic-result',now(),'{"fixture":true}','{"fixture":true}','{"fixture":true}','{"fixture":true}',
  '{"recommended_product_size_id":"01200000-0000-4000-8000-000000000403","score":93,"coverage":1,"reliability":3,"engine_version":"fitmatch-v1","candidate_size_ranking":[{"rank":1,"size_label":"M"}],"metric_evidence":[{"code":"chest_circumference"}]}',
  CASE WHEN fixture.hidden THEN now() ELSE NULL END
FROM (VALUES
 ('01200000-0000-4000-8000-000000000411','01200000-0000-4000-8000-000000000001','01200000-0000-4000-8000-000000000421',false),
 ('01200000-0000-4000-8000-000000000412','01200000-0000-4000-8000-000000000001','01200000-0000-4000-8000-000000000422',true)
) fixture(id,owner_id,client_id,hidden);

INSERT INTO fitmatch_vnext.comparison_result_heads(user_id,target_product_id,comparison_id)
VALUES ('01200000-0000-4000-8000-000000000001',
 '01200000-0000-4000-8000-000000000401','01200000-0000-4000-8000-000000000411');
