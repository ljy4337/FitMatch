-- Official QA product measurements + synthetic garments. No account or history queries.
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
    null::text
  ) as context
  from target t
), target_rows as materialized (
  select s.id as size_id, s.size_label,s.sort_order, case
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
, chart as (
 select sort_order n,size_label label,
  max((m->>'value')::numeric) filter(where m->>'fitmatch_measurement_code'='chest_width' and m->>'basis_code'='chest_pit_to_pit') chest,
  max((m->>'value')::numeric) filter(where m->>'fitmatch_measurement_code'='back_length' and m->>'basis_code'='back_neck_to_hem') back,
  max((m->>'value')::numeric) filter(where m->>'fitmatch_measurement_code'='shoulder_width' and m->>'basis_code'='shoulder_seam_to_seam') shoulder,
  max((m->>'value')::numeric) filter(where m->>'fitmatch_measurement_code'='sleeve_center_back_length' and m->>'basis_code'='sleeve_center_back_to_cuff') sleeve
 from target_rows,jsonb_array_elements(canonical->'measurements') m where lower(m->>'unit_code')='cm'
 group by sort_order,size_label
),
scenarios(which) as (values ('four_unrated'),('one_good_model'),('aligned_good_model')),
garments(n,comfort,fit,chest,back,shoulder,sleeve) as (values (1,null::text,null::text,65,67,54,null),(2,null::text,null::text,74,77,58,92),
  (3,null::text,null::text,78,78,60,93),(4,null::text,null::text,70,76,56,91)),
cases as (select scenarios.which, (with sizes as (select *,md5('size'||n)::uuid id from chart)
 select fitmatch_vnext.personal_size_decide_v1('B','comparison_group_outerwear',
   (select jsonb_agg(jsonb_build_object('id',id,'label',label)) from sizes),
   coalesce((select jsonb_agg(jsonb_build_object('id',md5('item'||a.n)::uuid,
     'comfort',a.comfort,'fit',a.fit,'measurements',(
       select jsonb_agg(jsonb_build_object('size_id',s.id,'code',m.code,'basis',m.basis,
         'unit','cm','mode','CANONICAL','owned',m.owned,'target',m.target,'weight',m.weight))
       from sizes s cross join lateral (values
        ('chest_width','chest_pit_to_pit',a.chest,s.chest,1.5),
        ('back_length','back_neck_to_hem',a.back,s.back,0.8),
        ('shoulder_width','shoulder_seam_to_seam',a.shoulder,s.shoulder,1.1),
        ('sleeve_center_back_length','sleeve_center_back_to_cuff',a.sleeve,s.sleeve,1)
       ) m(code,basis,owned,target,weight) where m.owned is not null and m.target is not null
     ))) from (select n,case when which='one_good_model' and n=1 or which='aligned_good_model' then 'good' end comfort,fit,case when which='aligned_good_model' then 69+n*0.5 else chest end chest,case when which='aligned_good_model' then 71 else back end back,case when which='aligned_good_model' then 60 else shoulder end shoulder,sleeve from garments) a),'[]'))
) r from scenarios)
select which,r->>'status' outcome, jsonb_array_length(r->'used_ids') n,
  (select s->>'label' from jsonb_array_elements(r->'results') s
    where s->>'size_id'=r->>'selected_size_id') as selected,
  r->>'decision_method' as method,
  (select jsonb_object_agg(m->>'code',m->'delta') from jsonb_array_elements(r->'results') s,
     jsonb_array_elements(s->'metrics') m where s->>'size_id'=r->>'selected_size_id') as deltas,
  (select jsonb_agg(jsonb_build_object('size',s->>'label','score',s->'score',
    'all_cm',round((s->>'wardrobe_distance')::numeric,2)) order by (s->>'ranking')::int)
    from jsonb_array_elements(r->'results') s where (s->>'ranking')::int<=2) as leading,
  (select jsonb_object_agg('item_'||a.n,s->>'label') from jsonb_array_elements(r->'matches') m
    join garments a on md5('item'||a.n)::uuid::text=m->>'id'
    join jsonb_array_elements(r->'results') s on s->>'size_id'=m->>'size_id') as nearest
from cases;
