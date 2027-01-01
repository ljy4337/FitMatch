-- Read-only apparel evidence. Compatibility with historical ranking and selected-item comparison is maintained.
-- Verify the known source/canonical contract on the target database before this additional migration.

create function fitmatch_vnext.fit_evidence_component_v2(p_code text)
returns text language sql immutable set search_path='' as $$
  select case
    when left(p_code,7)='lining_' then 'lining'
    when left(p_code,10)='petticoat_' then 'petticoat'
    else 'main'
  end
$$;

-- Accept only structured retailer fields attached to the already verified
-- ingested source identity. Free descriptions and inferred discovery tags are
-- outside the fit-evidence attribute vocabulary.
create function fitmatch_vnext.fit_evidence_retailer_attributes_v2(
  p_source text, p_product_key text, p_variant_key text, p_api jsonb
)
returns jsonb language plpgsql immutable set search_path='' as $$
declare
  attributes jsonb;
begin
  if p_product_key is null or p_api->>'source_product_key' is distinct from p_product_key
      or p_api->>'source_code' is distinct from p_source then
    return '{}'::jsonb;
  end if;
  if p_source='musinsa' and p_api->>'contract_version'='fitmatch-retailer-api-v1'
    and p_api#>>'{details,data,goodsNo}'=p_product_key then
    with official_choices(raw_field,raw_value,attribute,value) as (
      values
        ('핏','스키니','fit','skinny'),('핏','슬림','fit','slim'),('핏','레귤러','fit','regular'),
        ('핏','루즈','fit','relaxed'),('핏','오버|사이즈','fit','oversize'),
        ('신축성','없음','stretch','nonStretch'),('신축성','거의 없음','stretch','negligible'),
        ('신축성','약간 있음','stretch','slight'),('신축성','보통','stretch','standard'),
        ('신축성','있음','stretch','present'),
        ('두께','얇음','thickness','thin'),('두께','약간 얇음','thickness','somewhatThin'),
        ('두께','보통','thickness','standard'),('두께','약간|두꺼움','thickness','somewhatThick'),
        ('두께','두꺼움','thickness','thick')
    ), fields as (
      select m->>'name' raw_field,m->'items' items
      from jsonb_array_elements(case when jsonb_typeof(p_api#>'{details,data,goodsMaterial,materials}')='array'
        then p_api#>'{details,data,goodsMaterial,materials}' else '[]'::jsonb end) m
      where m->>'name' in ('핏','신축성','두께')
    ), unambiguous_fields as (
      select raw_field,min(items::text)::jsonb items from fields
      group by raw_field having count(*)=1
    ), selected as (
      select f.raw_field,min(i->>'name') filter(where i->'isSelected'='true'::jsonb) raw_value
      from unambiguous_fields f cross join lateral jsonb_array_elements(
        case when jsonb_typeof(f.items)='array' then f.items else '[]'::jsonb end) i
      group by f.raw_field
      having count(*) filter(where i->'isSelected'='true'::jsonb)=1
        and bool_and(jsonb_typeof(i->'isSelected') is not distinct from 'boolean')
        and bool_and(jsonb_typeof(i->'name') is not distinct from 'string')
    )
    select coalesce(jsonb_object_agg(o.attribute,jsonb_build_object('value',o.value,'source','retailer')),'{}'::jsonb)
    into attributes from selected s join official_choices o using(raw_field,raw_value);
    return attributes;
  end if;

  if p_source='zara' and p_api->>'contract_version'='fitmatch-retailer-api-v2'
    and p_api->>'identity_scheme'='provider_parent_with_selected_variant'
    and p_api#>>'{details,product,id}'=p_product_key
    and p_api->>'selected_variant_key'=p_variant_key
    and p_api#>'{details,product,detail,detailedComposition,exceptions}'='[]'::jsonb then
    with material_names(raw,code) as (
      values ('면','cotton'),('마','linen'),('대마','hemp'),('나일론','nylon'),('폴리에스터','polyester'),
        ('모','wool'),('캐시미어','cashmere'),('리오셀','lyocell'),('모달','modal'),('비스코스','viscose'),
        ('폴리우레탄','polyurethane'),('아세테이트','acetate'),('아크릴','acrylic'),('기타섬유','otherFiber'),
        ('천연가죽(돼지가죽)','pigLeather'),('천연가죽(소가죽)','cowLeather'),('천연가죽(양가죽)','sheepLeather')
    ), parts as (
      select case j->>'description'
        when '겉감' then 'shell' when '안감' then 'lining' when '충전재' then 'filling' end as part,
        j->'components' components,
        j->'areas'='[]'::jsonb and j->'microcontents'='[]'::jsonb and j->'reinforcements'='[]'::jsonb as whole_part
      from jsonb_array_elements(case
        when jsonb_typeof(p_api#>'{details,product,detail,detailedComposition,parts}')='array'
        then p_api#>'{details,product,detail,detailedComposition,parts}' else '[]'::jsonb end) j
    ), unambiguous_parts as (
      -- Local composition or repeated part labels cannot establish a whole-part total.
      select part,min(components::text)::jsonb components from parts where part is not null
      group by part having count(*)=1 and bool_and(whole_part is true)
    ), fibers as (
      select p.part,m.code,
        case when c->>'percentage' ~ '^[0-9]{1,3}([.,][0-9]{1,2})?%$'
        then replace(rtrim(c->>'percentage','%'),',','.')::numeric end as percent
      from unambiguous_parts p
      cross join lateral jsonb_array_elements(case when jsonb_typeof(p.components)='array'
        then p.components else '[]'::jsonb end) c
      left join material_names m on m.raw=c->>'material'
    ), complete_parts as (
      select part,jsonb_agg(jsonb_build_object('material',code,'percent',percent) order by code) fibers
      from fibers group by part having count(*)=count(distinct code) and count(*)=count(percent)
        and sum(percent)=100 and min(percent)>0 and max(percent)<=100
    )
    select coalesce(jsonb_build_object('materials',jsonb_agg(jsonb_build_object(
      'part',part,'source','retailer','fibers',fibers) order by part)),'{}'::jsonb)
      into attributes from complete_parts having count(*)>0;
    return coalesce(attributes,'{}'::jsonb);
  end if;
  return '{}'::jsonb;
end
$$;

create function fitmatch_vnext.fit_evidence_v2(
  p_request_id uuid, p_product_id uuid, p_variant_id uuid, p_requested_group text
)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  caller_id uuid := auth.uid();
  product_row fitmatch_vnext.products%rowtype;
  variant_row fitmatch_vnext.product_variants%rowtype;
  detailed fitmatch_vnext.garment_types%rowtype;
  target_group jsonb;
  classification jsonb;
  comparison_context jsonb;
  comparison_unit jsonb;
  group_code text;
  target_audience text;
  applicability text := 'apparel';
  size_rows jsonb;
  garment_rows jsonb;
  blocked_rows jsonb;
  retailer_api jsonb;
  product_attributes jsonb;
  result jsonb;
begin
  if caller_id is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_request_id is null or p_product_id is null or p_variant_id is null then
    raise exception 'Fit evidence identity required' using errcode='22023';
  end if;

  select * into product_row from fitmatch_vnext.products p where p.id=p_product_id;
  if not found then raise exception 'Fit evidence target not found' using errcode='22023'; end if;
  select * into variant_row from fitmatch_vnext.product_variants v
    where v.id=p_variant_id and v.product_id=p_product_id;
  if not found then raise exception 'Fit evidence target variant mismatch' using errcode='22023'; end if;

  target_group := fitmatch_vnext.product_comparison_group(product_row.id);
  group_code := target_group->>'group_code';
  comparison_unit := fitmatch_vnext.product_comparison_unit_decision(product_row.id);
  classification := fitmatch_vnext.effective_target_classification(product_row.id);
  if product_row.classification_status='CONFIRMED' then
    select * into detailed from fitmatch_vnext.garment_types g
      where g.is_active and g.garment_type_code=product_row.garment_type_code;
  end if;

  if p_requested_group is not null then
    if p_requested_group not in ('A','B','C','D','E','F','G') then
      raise exception 'Invalid requested comparison group' using errcode='22023';
    end if;
    comparison_context := fitmatch_vnext.comparison_target_context(product_row.id, variant_row.id, p_requested_group);
    if comparison_context->>'status' is distinct from 'READY'
        or comparison_context#>>'{target_comparison_group,group_code}' is distinct from p_requested_group
        or (comparison_context->>'target_product_id')::uuid is distinct from product_row.id
        or (comparison_context->>'target_variant_id')::uuid is distinct from variant_row.id then
      raise exception 'Fit evidence session group mismatch' using errcode='22023';
    end if;
    classification := comparison_context->'effective_classification';
    group_code := p_requested_group;
  end if;

  if detailed.category_code in ('shoes','accessories')
      or (target_group->>'status' in ('EXCLUDED','NOT_APPLICABLE')
          and product_row.classification_status='NOT_APPLICABLE'
          and product_row.product_structure_code is distinct from 'SET'
          and comparison_unit->>'measurement_contract' is distinct from 'MULTIPLE_COMPONENT') then
    applicability := 'nonApparel';
    group_code := null;
  elsif comparison_unit->>'measurement_contract'='MULTIPLE_COMPONENT'
      or product_row.product_structure_code='SET' then
    applicability := 'limitedComponents';
  end if;
  target_audience := coalesce(classification->>'audience_code',product_row.audience_code);
  classification := coalesce(classification,'{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(
    'detailed_garment_type_code',detailed.garment_type_code,'detailed_category_code',detailed.category_code,
    'audience_code',target_audience,
    'body_length_code',case when detailed.uses_body_length then product_row.body_length_code end,
    'lower_length_code',case when detailed.uses_lower_length then product_row.lower_length_code end,
    'sleeve_length_code',case when detailed.uses_sleeve_length then product_row.sleeve_length_code end
  ));

  with authoritative_sizes as materialized (
    select s.*
    from fitmatch_vnext.comparison_product_sizes(false) s
    where s.variant_id=variant_row.id
  ), size_facts as (
    select s.id, s.sort_order, s.size_label, s.updated_at,
      case
        when product_row.source_status='DELETED' or s.availability_status='DISCONTINUED'
          or variant_row.availability_status='DISCONTINUED' then 'stopped'
        when obs.valid_until<=statement_timestamp() or obs.valid_until is null then 'unknown'
        when obs.availability_status='AVAILABLE' then 'available'
        when obs.availability_status='SOLD_OUT' then 'soldOut'
        else 'unknown'
      end as stock,
      obs.observed_at,obs.valid_until,obs.evidence_fingerprint,
      case
        when classification->>'classification_status' is distinct from 'CONFIRMED'
          or group_code is null or applicability='nonApparel' then '{}'::jsonb
        when p_requested_group is not null then
          fitmatch_vnext.canonical_measurements_for_session_group(s.id, classification)
        else fitmatch_vnext.canonical_measurements_for_size_with_context(s.id, classification)
      end canonical_snapshot
    from authoritative_sizes s
    left join lateral (
      select a.availability_status,a.observed_at,a.valid_until,a.evidence_fingerprint
      from fitmatch_vnext.size_availability_observations a
      where a.product_size_id=s.id and a.source_code=product_row.source_code
        and a.observed_at<=statement_timestamp()
      order by a.observed_at desc,a.id desc limit 1
    ) obs on true
  ), canonical_rows as (
    select s.id,fm.measurement_code code,fm.canonical_basis_code basis,
      lower(fm.canonical_unit_code) unit,fm.representation_code representation,
      fitmatch_vnext.fit_evidence_component_v2(fm.measurement_code) component,
      (j.entry->>'value')::numeric value,
      case when raw.id is null then 'manualCanonical' else 'canonical' end provenance
    from size_facts s
    cross join lateral jsonb_array_elements(coalesce(s.canonical_snapshot->'measurements','[]'::jsonb)) j(entry)
    join fitmatch_vnext.fitmatch_measurements fm
      on fm.measurement_code=j.entry->>'fitmatch_measurement_code' and fm.is_active
      and fm.canonical_basis_code=j.entry->>'basis_code'
      and lower(fm.canonical_unit_code)=lower(j.entry->>'unit_code')
    left join fitmatch_vnext.product_size_measurements raw
      on raw.id=(j.entry->>'product_size_measurement_id')::uuid and raw.product_size_id=s.id and raw.is_current
    left join fitmatch_vnext.source_measurements source
      on source.source_measurement_code=j.entry->>'source_measurement_code'
      and source.source_code=product_row.source_code and source.is_active and source.is_comparable
      and source.measurement_kind='GARMENT_ACTUAL'
    where (j.entry->>'value')::numeric>0
      and j.entry->>'value' not in ('NaN','Infinity','-Infinity')
      and (
        (source.source_measurement_code is not null and raw.id is not null
         and lower(raw.raw_unit_code)=lower(source.native_unit_code))
        or (raw.id is null and j.entry->>'product_size_measurement_id' is null
            and (s.canonical_snapshot->>'owner_user_id')::uuid=caller_id
            and s.canonical_snapshot->>'recovery_request_id' is not null)
      )
      -- For multipart products, a bare apparel axis cannot identify its component.
      and (applicability<>'limitedComponents'
        or fitmatch_vnext.fit_evidence_component_v2(fm.measurement_code)<>'main')
  ), normalized_rows as (
    select id,code,basis,unit,representation,component,min(value) value,min(provenance) provenance
    from canonical_rows
    group by id,code,basis,unit,representation,component
    having count(distinct value)=1
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',s.id,'label',s.size_label,'stock',s.stock,'stock_observed_at',s.observed_at,
    'stock_valid_until',s.valid_until,'stock_version',s.evidence_fingerprint,
    'revision',s.updated_at,
    'original_measurements',coalesce((select jsonb_agg(jsonb_build_object(
      'key',m.raw_measurement_key,'label',m.raw_label,'value',m.raw_value,'unit',m.raw_unit_code,
      'source',product_row.source_code,'parser',m.parser_code,
      'uncomparable_reason',case when not exists (
        select 1 from jsonb_array_elements(coalesce(s.canonical_snapshot->'measurements','[]')) resolved
        join normalized_rows accepted
          on accepted.id=s.id and accepted.code=resolved->>'fitmatch_measurement_code'
        where resolved->>'product_size_measurement_id'=m.id::text
      ) then 'unverifiedOrIncompatibleMethod' end
    ) order by m.raw_measurement_key,m.id) from fitmatch_vnext.product_size_measurements m
      where m.product_size_id=s.id and m.is_current),'[]'::jsonb)
      || coalesce((select r.original_rows from fitmatch_vnext.user_size_recoveries r
        where r.owner_id=caller_id and r.request_id=(s.canonical_snapshot->>'recovery_request_id')::uuid),'[]'::jsonb),
    'normalized_measurements',coalesce((select jsonb_agg(to_jsonb(m)-'id' order by m.code,m.basis,m.component)
      from normalized_rows m where m.id=s.id),'[]'::jsonb)
  ) order by s.sort_order,s.id),'[]'::jsonb) into size_rows from size_facts s;

  with owner_group as materialized (
    select c0.* from fitmatch_vnext.closet_items c0
    where c0.user_id=caller_id and c0.deleted_at is null and group_code is not null
      and fitmatch_vnext.closet_comparison_group(c0.id)->>'group_code'=group_code
  ), audience_match as (
    select c.* from owner_group c
    where
      case
        when target_audience in ('KIDS','BABY') or c.audience_code in ('KIDS','BABY')
          then target_audience=c.audience_code
        when target_audience in ('MEN','WOMEN') and c.audience_code in ('MEN','WOMEN')
          then target_audience=c.audience_code
        else true
      end
  ), closet_canonical as (
    select c.id,fm.measurement_code code,fm.canonical_basis_code basis,lower(fm.canonical_unit_code) unit,
      fm.representation_code representation,fitmatch_vnext.fit_evidence_component_v2(fm.measurement_code) component,
      m.value,
      case when m.value_source='RETAILER_SNAPSHOT' then 'canonical' else 'manualCanonical' end provenance
    from audience_match c
    join fitmatch_vnext.closet_item_measurements m on m.closet_item_id=c.id
    join fitmatch_vnext.fitmatch_measurements fm on fm.measurement_code=m.fitmatch_measurement_code
      and fm.is_active and lower(fm.canonical_unit_code)=lower(m.unit_code)
    where m.value>0 and m.value::text not in ('NaN','Infinity','-Infinity')
      and (m.value_source in ('USER_MANUAL','USER_ADJUSTED')
        or (m.value_source='RETAILER_SNAPSHOT' and exists (
          select 1 from fitmatch_vnext.source_measurement_mappings smm
          join fitmatch_vnext.source_measurements sm on sm.source_measurement_code=smm.source_measurement_code
            and sm.is_active and sm.is_comparable and sm.measurement_kind='GARMENT_ACTUAL'
          where smm.is_active and smm.is_verified and smm.fitmatch_measurement_code=fm.measurement_code
            and smm.source_measurement_code=coalesce(m.source_measurement_code_snapshot,m.source_measurement_code)
            and sm.source_code=c.source_code_snapshot
        )))
  ), compatible_closet_axes as (
    select id,code,basis,unit,representation,component,min(value) value,min(provenance) provenance
    from closet_canonical
    group by id,code,basis,unit,representation,component
    having count(distinct value)=1
  )
  select
    coalesce((select jsonb_agg(jsonb_build_object(
      'id',c.id,'name',c.item_name,'size',c.size_label,'subtype',gt.garment_type_code,
      'category',gt.category_code,'audience',c.audience_code,'comfort',c.wear_comfort,'fit',c.wear_fit,
      'body_length_code',c.body_length_code,'lower_length_code',c.lower_length_code,
      'sleeve_length_code',c.sleeve_length_code,'revision',c.updated_at,
      'normalized_measurements',coalesce((select jsonb_agg(to_jsonb(m)-'id' order by m.code,m.basis,m.component)
        from compatible_closet_axes m where m.id=c.id),'[]'::jsonb)
    ) order by c.id) from audience_match c
      left join fitmatch_vnext.product_variants linked_variant on linked_variant.id=c.product_variant_id
        and linked_variant.product_id=c.product_id
      left join fitmatch_vnext.product_sizes linked_size on linked_size.id=c.product_size_id
        and linked_size.variant_id=linked_variant.id
      left join fitmatch_vnext.products linked on linked.id=linked_variant.product_id
        and linked_size.id is not null and linked.classification_status='CONFIRMED'
      left join fitmatch_vnext.garment_types gt on gt.is_active
        and gt.garment_type_code=coalesce(linked.garment_type_code,c.garment_type_code)),'[]'::jsonb),
    coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'reason','audienceMismatch') order by c.id)
      from owner_group c where not exists (select 1 from audience_match a where a.id=c.id)),'[]'::jsonb)
  into garment_rows,blocked_rows;

  select r.retailer_facts#>'{structured_facts,retailer_api}' into retailer_api
  from fitmatch_vnext.product_ingestion_receipts r
  where r.product_id=product_row.id and r.source_code=product_row.source_code
    and r.source_product_key=product_row.source_product_key and r.processing_status='PROCESSED'
    and r.payload_fingerprint=product_row.source_extra->>'latest_ingestion_fingerprint'
    and r.retailer_facts#>'{structured_facts,retailer_api}'=
      product_row.source_extra#>'{structured_facts,retailer_api}';
  product_attributes:=fitmatch_vnext.fit_evidence_retailer_attributes_v2(
    product_row.source_code,product_row.source_product_key,variant_row.source_variant_key,retailer_api);

  result:=jsonb_build_object(
    'schema_version','fit_evidence_v2','owner_id',caller_id,
    'product_id',product_row.id,'variant_id',variant_row.id,'requested_group',p_requested_group,'group_code',group_code,
    'product_name',product_row.product_name,'source',product_row.source_code,'source_url',product_row.canonical_url,
    'product_key',product_row.source_product_key,'variant_key',variant_row.source_variant_key,'color',variant_row.color_code,
    'classification',classification,'applicability',applicability,'product_attributes',product_attributes,
    -- This app stores per-garment wear_fit, with no owner-level explicit fit setting.
    'user_preference',null,
    'revision',greatest(product_row.updated_at,variant_row.updated_at),
    'sizes',size_rows,'garments',garment_rows,'blocked',blocked_rows
  );
  return result || jsonb_build_object(
    'request_id',p_request_id,'input_version',encode(extensions.digest(result::text,'sha256'),'hex')
  );
end
$$;

create function public.fitmatch_fit_evidence_v2(
  p_request_id uuid, p_product_id uuid, p_variant_id uuid, p_requested_group text default null
)
returns jsonb language sql stable security invoker set search_path='' as $$
  select fitmatch_vnext.fit_evidence_v2(p_request_id,p_product_id,p_variant_id,p_requested_group)
$$;

revoke all on function fitmatch_vnext.fit_evidence_component_v2(text),
  fitmatch_vnext.fit_evidence_retailer_attributes_v2(text,text,text,jsonb),
  fitmatch_vnext.fit_evidence_v2(uuid,uuid,uuid,text),
  public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function fitmatch_vnext.fit_evidence_v2(uuid,uuid,uuid,text),
  public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text) to authenticated;
notify pgrst, 'reload schema';
