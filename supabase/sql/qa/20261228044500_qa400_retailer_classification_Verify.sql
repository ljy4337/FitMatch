-- SQL editor has no authenticated shopper context. Use a real QA session
-- for the readiness field. Never impersonate a shopper.
-- Read-only verification for the QA application. READY still depends on
-- the product-unit contract, the active comparison policy, and current sizes.
SELECT source_code, group_code, count(*) AS verified_category_rows
FROM fitmatch_catalog.source_category_comparison_groups
WHERE policy_version = 'retailer-comparison-groups-v3-seven-20260911' AND mapping_basis = 'QA400_EXACT_CATEGORY_20261228'
GROUP BY 1, 2 ORDER BY 1, 2;

SELECT p.source_code, p.source_product_key,
       fitmatch_vnext.product_comparison_group(p.id)->>'group_code' AS assigned_group,
       CASE WHEN auth.uid() IS NOT NULL THEN
         fitmatch_vnext.get_product_runtime(p.source_code,p.source_product_key) #>> '{readiness,status}'
       END AS readiness
FROM fitmatch_vnext.products p
WHERE (p.source_code,p.source_product_key) IN (
  ('eight_seconds','GM0026101251636'), -- verified long skirt
  -- After 20261228080000: individually reviewed skorts C, skirts D and long-sleeve dress E.
  ('eight_seconds','GM0026091416465'), ('eight_seconds','GM0026091416464'),
  ('eight_seconds','GM0026092835932'), ('eight_seconds','GM0026080770243'),
  ('eight_seconds','GM0026102770874'),
  ('eight_seconds','GM0026081879288'),
  ('musinsa','6411854'), ('musinsa','5698169'), ('musinsa','6716192'),
  ('musinsa','6430808'), -- multi-component chart still NOT_APPLICABLE
  ('uniqlo','E490443'), ('uniqlo','E487882'), ('uniqlo','E488083'),
  ('zara','545407572'), ('zara','545439077')
)
ORDER BY 1, 2;
