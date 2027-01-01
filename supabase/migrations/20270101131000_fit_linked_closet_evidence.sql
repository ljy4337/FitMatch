-- Some CANONICAL registrations store retailer identity in the owned raw
-- snapshot only. Revalidate those rows against that snapshot, never against
-- today's size chart. No write to closet items, history, grants or model policy.
do $migration$
declare
  fn regprocedure := 'fitmatch_vnext.fit_evidence_v2(uuid,uuid,uuid,text)'::regprocedure;
  original text := pg_get_functiondef(fn);
  anchor text := '  ), closet_canonical as (';
  predicate text := $old$        or (m.value_source='RETAILER_SNAPSHOT' and exists ($old$;
begin
  -- Exact body of the 20270101010000 internal function. Abort on drift.
  if (select md5(prosrc) from pg_proc where oid=fn) is distinct from '2f3c1a4503766edac46d683f2c615dee'
     or position(anchor in original)=0 or position(predicate in original)=0 then
    raise exception 'Unexpected fit_evidence_v2 definition. Review the installed function first.';
  end if;
  original:=replace(original,anchor,$cte$  ), linked_raw as materialized (
    select c.id, r.raw_unit_code, r.source_code, r.source_measurement_code,
      fitmatch_vnext.resolve_measurement(r.source_code,r.parser_code,r.raw_code,r.raw_label,
        c.garment_type_code,gt.category_code,r.raw_value) as resolved
    from audience_match c
    join fitmatch_vnext.closet_item_source_measurement_snapshots s
      on s.closet_item_id=c.id and s.product_id=c.product_id
      and s.product_variant_id=c.product_variant_id and s.product_size_id=c.product_size_id
    join fitmatch_vnext.product_sizes ps on ps.id=s.product_size_id and ps.variant_id=s.product_variant_id
    join fitmatch_vnext.product_variants pv on pv.id=ps.variant_id and pv.product_id=s.product_id
    join fitmatch_vnext.products p on p.id=pv.product_id
    join fitmatch_vnext.product_ingestion_receipts receipt
      on receipt.id=s.source_observation_id and receipt.product_id=p.id
      and receipt.source_code=p.source_code and receipt.source_product_key=p.source_product_key
      and receipt.processing_status='PROCESSED'
    join fitmatch_vnext.closet_item_source_measurements r
      on r.closet_item_id=c.id and r.source_code=receipt.source_code
    join fitmatch_vnext.garment_types gt on gt.garment_type_code=c.garment_type_code and gt.is_active
    where c.measurement_mode='CANONICAL' and c.source_code_snapshot is null
      and exists (select 1 from fitmatch_vnext.closet_item_measurements cm
        where cm.closet_item_id=c.id and cm.value_source='RETAILER_SNAPSHOT')
      and s.source_measurement_count=(select count(*) from fitmatch_vnext.closet_item_source_measurements sr
        where sr.closet_item_id=c.id and sr.source_code=receipt.source_code)
      and r.resolution_status in ('RESOLVED','UNMAPPED') and r.raw_value>0
      and r.raw_value::text not in ('NaN','Infinity','-Infinity')
  ), linked_axes as (
    select r.*, count(*) over (partition by r.id,r.resolved->>'fitmatch_measurement_code') as matches
    from linked_raw r where r.resolved->>'resolution_status'='RESOLVED'
  ), closet_canonical as ($cte$);
  original:=replace(original,predicate,$new$        or (m.value_source='RETAILER_SNAPSHOT' and exists (
          select 1 from linked_axes r
          join fitmatch_vnext.source_measurements sm
            on sm.source_measurement_code=r.resolved->>'source_measurement_code'
            and sm.source_code=r.source_code and sm.is_active and sm.is_comparable
            and sm.measurement_kind='GARMENT_ACTUAL' and lower(sm.native_unit_code)=lower(r.raw_unit_code)
          join fitmatch_vnext.source_measurement_mappings smm
            on smm.source_measurement_code=sm.source_measurement_code
            and smm.fitmatch_measurement_code=fm.measurement_code and smm.is_active and smm.is_verified
          where r.id=c.id and r.matches=1
            and r.resolved->>'fitmatch_measurement_code'=fm.measurement_code
            and r.resolved->>'canonical_basis_code'=fm.canonical_basis_code
            and lower(r.resolved->>'canonical_unit_code')=lower(m.unit_code)
            and (r.resolved->>'canonical_value')::numeric=m.value
            and (r.source_measurement_code is null or r.source_measurement_code=sm.source_measurement_code)
            and (m.source_measurement_code is null or m.source_measurement_code=sm.source_measurement_code)
            and (m.source_measurement_code_snapshot is null or m.source_measurement_code_snapshot=sm.source_measurement_code)
        ))
        or (m.value_source='RETAILER_SNAPSHOT' and exists ($new$);
  execute original;
end
$migration$;
