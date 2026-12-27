-- QA postflight. All statements are read-only. No account access or mutation.
select (select count(*) from fitmatch_vnext.closet_items where deleted_at is null) as active,
       (select count(*) from fitmatch_vnext.closet_items where wear_comfort is not null or wear_fit is not null) as set_wear,
       (select count(*) from fitmatch_vnext.personal_size_history) as snapshots,
       (select relrowsecurity from pg_class where oid='fitmatch_vnext.personal_size_history'::regclass) as rls,
       has_table_privilege('authenticated','fitmatch_vnext.personal_size_history','select') as direct_read,
       has_function_privilege('anon','public.fitmatch_personal_size_v1(uuid,uuid,uuid,text)','execute') as anon_exec,
       has_function_privilege('authenticated','public.fitmatch_personal_size_history_v1(int)','execute') as user_history,
       (select array_agg(version||'_'||name order by version) from supabase_migrations.schema_migrations where name in ('closet_deletion_sync','closet_wear_feedback','personal_size_v1','single_size_purchase','personal_size_known_fit')) as installed;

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
select (select max(mapped->>'mapping_method') from verified) as mapping_method,
       (select count(*) from verified) as exact_variant_count,
       (select max(mapped->>'mapping_source') from verified) as retailer_mapping,
       (select bool_and((comparison_unit->>'eligible')::boolean) from verified) as coherent_garment,
       (select max(context->>'status') from verified) as comparison_context,
       (select max(context#>>'{target_comparison_group,group_code}') from verified) as comparison_group,
       count(*) as approved_variant_sizes,
       min(jsonb_array_length(canonical->'measurements')) as min_canonical_measurements,
       count(*) filter (where coalesce((canonical->>'semantic_conflict_count')::integer, 0) > 0)
         as conflicted_sizes
from sizes;


-- Deterministic model checks, independent of any live auth session. The first
-- case reproduces measurement ranges. The two "model" rows alter inputs.
with chart(n,label,chest,back,shoulder,sleeve) as (values
 (1,'S',60,64.5,55,85),(2,'M',63,66.5,56.5,87.5),(3,'L',66,68.5,58,90),
 (4,'XL',70,71.5,60,92.5),(5,'XXL',74,72.5,62,93.5),(6,'3XL',78,73.5,64,94.5),(7,'4XL',82,74.5,66,95.5)),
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
  (select jsonb_agg(jsonb_build_object('size',s->>'label','score',s->'score',
    'all_cm',round((s->>'wardrobe_distance')::numeric,2)) order by (s->>'ranking')::int)
    from jsonb_array_elements(r->'results') s where (s->>'ranking')::int<=2) as leading,
  (select jsonb_object_agg('item_'||a.n,s->>'label') from jsonb_array_elements(r->'matches') m
    join garments a on md5('item'||a.n)::uuid::text=m->>'id'
    join jsonb_array_elements(r->'results') s on s->>'size_id'=m->>'size_id') as nearest
from cases;
