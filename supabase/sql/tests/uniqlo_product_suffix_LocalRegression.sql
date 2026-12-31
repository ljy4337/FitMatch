-- Isolated PG fixture with the 1.2 catalog and 1.3 identity change. No accounts.
begin;
do $test$
declare
  item record;
  product_id uuid;
  decision jsonb;
  result_group jsonb;
  invalid boolean;
begin
  for item in select * from (values
    -- Stored key, details ID, measurement ID, valid details, composite chart.
    ('E900001',     'E900001-000', 'E900001-000', true,  true),
    ('E900001-001', 'E900001-001', 'E900001-001', true,  true),
    ('E900001-002', 'E900001-002', 'E900001-001', true,  false),
    ('E900002-001', 'E900002-000', 'E900002-001', false, false),
    ('E900002',     'E900002-001', 'E900002-001', false, false),
    ('E900003-001', null,           null,         false, false),
    ('E900003-000', null,           null,         false, false)
  ) as fixtures(k, details_id, chart_id, valid, composite)
  loop
    insert into fitmatch_vnext.products
      (source_code, source_product_key, product_name, audience_code, last_fetched_at, source_extra)
    values ('uniqlo', item.k, '샘플', 'MEN', now(), jsonb_build_object(
      'latest_ingestion_fingerprint', repeat('a',64), 'latest_ingestion_observed_at', now(),
      'source_category_path', 'Special Collaborations > Uniqlo U > Outerwear',
      'structured_facts', jsonb_build_object('retailer_api', jsonb_build_object(
        'contract_version', 'fitmatch-retailer-api-v1', 'source_code', 'uniqlo', 'source_product_key', item.k,
        'requests', '{"details":{"http_status":200},"measurements":{"http_status":200}}'::jsonb,
        'details', jsonb_build_object('status', 'ok', 'result', jsonb_build_object(
          'name', '샘플', 'productId', item.details_id, 'genderCategory', 'MEN', 'tags', '[]'::jsonb,
          'breadcrumbs', '{"gender":{"id":"57892"},"class":{"id":"107542","name":"pajamas"},
            "category":{"id":"107545"},"subcategory":{"id":"107556"}}'::jsonb)),
        'measurements', jsonb_build_object('status', 'ok', 'result', jsonb_build_array(jsonb_build_object(
          'productId', item.chart_id, 'sizeChart', '[{"sizeParts":[{"code":"body-width"},
            {"code":"waist-product-size-bottoms"},{"code":"shoulder-width"}]}]'::jsonb)))
      )))) returning id into product_id;
    decision := fitmatch_vnext.classification_decision('uniqlo', item.k);
    result_group := fitmatch_vnext.product_comparison_group(product_id);
    invalid := (decision #> '{retailer_fact_decision,reason_codes}') ? 'INVALID_CURRENT_RETAILER_FACTS';
    if invalid is distinct from (not item.valid)
       or (decision->>'classification_status' = 'NOT_APPLICABLE') is distinct from item.composite
       or (result_group->>'group_code') is distinct from (case when item.valid then 'B' end)
    then
      raise exception 'UNIQLO % invalid %, status %, group %', item.k, invalid,
        decision->>'classification_status', result_group->>'group_code';
    end if;
  end loop;
end
$test$;
rollback;
