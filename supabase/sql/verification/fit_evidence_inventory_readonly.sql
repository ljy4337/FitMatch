-- Catalog-only inventory queries for FitMatch QA and production.
-- Run with a read-only SQL connection and compare to Docs/QA/FitMatch_FitEvidenceInventory.json.
-- Production and QA each identify their own catalog and product group state.
select c.category_code,
  coalesce(jsonb_agg(jsonb_build_object(
    'id',g.garment_type_code,'pol',g.comparison_policy_code,'sleeve',g.uses_sleeve_length,
    'lower',g.uses_lower_length,'body',g.uses_body_length
  ) order by g.garment_type_code) filter (where g.garment_type_code is not null),'[]'::jsonb) as codes
from fitmatch_vnext.fitmatch_categories c
left join fitmatch_vnext.garment_types g on g.category_code=c.category_code and g.is_active
where c.is_active group by c.category_code order by c.category_code;

select source_code,source_category_key,category_path,disposition,group_code
from fitmatch_catalog.source_category_comparison_groups
where policy_version='retailer-comparison-groups-v3-seven-20260911'
order by source_code,source_category_key;

select axis_code,array_agg(value_code order by sort_order,value_code) as active_verified_values
from fitmatch_vnext.classification_axis_value_authority where is_active and is_verified
group by axis_code order by axis_code;

select measurement_code,canonical_unit_code,canonical_basis_code,representation_code,body_region_code
from fitmatch_vnext.fitmatch_measurements where is_active order by measurement_code;

select source_code,signal_kind,count(*) active_signals
from fitmatch_vnext.source_classification_signals where is_active
group by source_code,signal_kind order by source_code,signal_kind;

select source_code,coalesce(resolution->>'status','UNKNOWN') disposition,
  resolution->>'group_code' as group_code,count(*) non_deleted_products
from (
  select p.source_code,fitmatch_vnext.product_comparison_group(p.id) as resolution
  from fitmatch_vnext.products p where p.source_status is distinct from 'DELETED'
) groups group by source_code,disposition,group_code
order by source_code,disposition,group_code;
