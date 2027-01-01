-- QA catalog facts only. Use the FitMatch development project connection.
-- The UUID pair below selects UNIQLO E492561 color 19.
-- Substitute target/variant pairs from the frozen sample to verify additional rows.
-- This query reads retailer rows. It does not inspect individual Closet data.
with requested(product_id,variant_id) as (
 values ('1f14ca40-c730-41b9-b5a1-d119e36e601b'::uuid,'4dc74e68-f7c3-433f-bdec-bd0ae3307fcb'::uuid)
), target as materialized (
select p.id,v.id variant_id,p.source_code,p.source_product_key,p.product_name,
 p.canonical_url,p.garment_type_code,p.classification_status,p.audience_code,
 p.source_extra->>'source_category_path' source_category_path,
 p.sleeve_length_code,p.lower_length_code,p.body_length_code,p.product_structure_code,
 fitmatch_vnext.product_comparison_group(p.id)->>'group_code' group_code,
 v.source_variant_key,v.color_code,v.variant_label,v.color_name,
 fitmatch_vnext.effective_target_classification(p.id) effective
from requested q join fitmatch_vnext.products p on p.id=q.product_id
join fitmatch_vnext.product_variants v on v.id=q.variant_id and v.product_id=p.id
), sr as materialized (
select t.id,t.variant_id,s.id size_id,s.source_size_key,s.size_label,s.sort_order,
  case when o.valid_until>statement_timestamp() and o.availability_status='AVAILABLE' then 'available'
    when o.valid_until>statement_timestamp() and o.availability_status='SOLD_OUT' then 'soldOut'
    when s.availability_status='DISCONTINUED' then 'stopped' else 'unknown' end stock,
case when t.effective->>'classification_status'='CONFIRMED'
then fitmatch_vnext.canonical_measurements_for_size_with_context(s.id,t.effective) else '{}'::jsonb end c
from target t join fitmatch_vnext.product_sizes s on s.variant_id=t.variant_id
left join lateral (select a.availability_status,a.valid_until from fitmatch_vnext.size_availability_observations a
where a.product_size_id=s.id and a.source_code=t.source_code and a.observed_at<=statement_timestamp()
order by a.observed_at desc,a.id desc limit 1) o on true
), facts as (
select s.id,s.variant_id,s.size_id,s.source_size_key,s.size_label,s.sort_order,s.stock,
coalesce((select jsonb_agg(jsonb_build_object('key',raw_measurement_key,'code',raw_code,
'label',raw_label,'value',raw_value,'unit',raw_unit_code,'parser',parser_code) order by raw_measurement_key,m.id)
from fitmatch_vnext.product_size_measurements m where m.product_size_id=s.size_id and m.is_current),'[]') original_measurements,
coalesce((select jsonb_agg(jsonb_build_object('code',fm.measurement_code,'basis',fm.canonical_basis_code,
'unit',fm.canonical_unit_code,'representation',fm.representation_code,'value',x.val->'value',
'component',case when left(fm.measurement_code,7)='lining_' then 'lining' when left(fm.measurement_code,10)='petticoat_' then 'petticoat' else 'main' end,
'provenance','canonical')
order by fm.measurement_code,raw.id) from jsonb_array_elements(coalesce(s.c->'measurements','[]')) x(val)
join fitmatch_vnext.fitmatch_measurements fm on fm.measurement_code=x.val->>'fitmatch_measurement_code'
and fm.is_active and fm.canonical_basis_code=x.val->>'basis_code'
and lower(fm.canonical_unit_code)=lower(x.val->>'unit_code')
join fitmatch_vnext.product_size_measurements raw on raw.id=(x.val->>'product_size_measurement_id')::uuid
and raw.product_size_id=s.size_id and raw.is_current
join fitmatch_vnext.source_measurements sm on sm.source_measurement_code=x.val->>'source_measurement_code'
and sm.is_active and sm.is_comparable and sm.measurement_kind='GARMENT_ACTUAL'
and lower(sm.native_unit_code)=lower(raw.raw_unit_code)
where (x.val->>'value')::numeric>0 and x.val->>'value' not in ('NaN','Infinity','-Infinity')),'[]') normalized_measurements
from sr s
)
select (to_jsonb(t)-'effective') || jsonb_build_object('sizes',coalesce(
(select jsonb_agg(to_jsonb(s)-'id'-'variant_id' order by s.sort_order,s.size_id) from facts s where s.id=t.id and s.variant_id=t.variant_id),'[]')) evidence
from target t order by t.source_code,t.source_product_key,t.source_variant_key;
