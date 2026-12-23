-- Read-only QA postflight for the exact color of the reported product.
with target as materialized (
  select p.id as product_id, v.id as variant_id,
         fitmatch_vnext.product_comparison_group(p.id) as mapped,
         fitmatch_vnext.product_comparison_unit_decision(p.id) as comparison_unit
  from fitmatch_vnext.products p
  join fitmatch_vnext.product_variants v on v.product_id = p.id
  where p.source_code = 'uniqlo' and p.source_product_key = 'E492561'
    and v.source_variant_key = '19' and v.color_code = '19'
), verified as materialized (
  select t.*, fitmatch_vnext.comparison_target_context(
    t.product_id, t.variant_id,
    case when t.mapped->>'group_code' is null then 'B' end
  ) as context
  from target t
), sizes as materialized (
  select s.id as size_id, case
    when t.context#>>'{target_comparison_group,source}' = 'SESSION_USER_SELECTED'
      then fitmatch_vnext.canonical_measurements_for_session_group(
        s.id, t.context->'effective_classification')
    else fitmatch_vnext.canonical_measurements_for_size_with_context(
      s.id, t.context->'effective_classification')
    end as canonical
  from verified t
  join fitmatch_vnext.product_sizes s on s.variant_id = t.variant_id
  where t.context->>'status' = 'READY'
)
select (select count(*) from verified) as exact_variant_count,
       (select max(mapped->>'mapping_source') from verified) as retailer_mapping,
       (select bool_and((comparison_unit->>'eligible')::boolean) from verified) as coherent_garment,
       (select max(context->>'status') from verified) as comparison_context,
       (select max(context#>>'{target_comparison_group,group_code}') from verified) as comparison_group,
       count(*) as approved_variant_sizes,
       min(jsonb_array_length(canonical->'measurements')) as min_canonical_measurements,
       count(*) filter (where coalesce((canonical->>'semantic_conflict_count')::integer, 0) > 0)
         as conflicted_sizes
from sizes;
