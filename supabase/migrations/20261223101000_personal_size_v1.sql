-- Requires QA retailer comparison authority and closet_wear_feedback.
-- No direct-comparison, raw measurement or AI tables are changed.
create table fitmatch_vnext.personal_size_history (
  owner_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  created_at timestamptz not null default now(),
  snapshot jsonb not null,
  primary key(owner_id, request_id)
);
create index personal_size_history_recent on fitmatch_vnext.personal_size_history(owner_id,created_at desc,request_id);
alter table fitmatch_vnext.personal_size_history enable row level security;
revoke all on fitmatch_vnext.personal_size_history from public, anon, authenticated;

-- The argument is assembled exclusively by the server from authorized previews.
-- No callable API takes client measurements, garment IDs, results or owner IDs.
create function fitmatch_vnext.personal_size_core_v1(g text, axes text[])
returns boolean language sql immutable strict set search_path='' as $$
 select case
  when g in ('A','B','E') then
    axes && array['chest_width','chest_circumference']
    and axes && array['back_length','total_length','front_length_shoulder_to_hem','source_total_length']
    and (g <> 'E' or axes && array['waist_width','waist_circumference','hip_width','hip_circumference'])
  when g in ('C','D') then
    axes && array['waist_width','waist_circumference']
    and axes && array['hip_width','hip_circumference']
    and axes && array['total_length','outseam','source_total_length']
  else false end
$$;

create function fitmatch_vnext.personal_size_decide_v1(g text, target_type text, sizes jsonb, garments jsonb)
returns jsonb language sql immutable set search_path='' as $$
with
targets as (
  select id, label from jsonb_to_recordset(sizes) as t(id uuid,label text)
), items as (
  select * from jsonb_to_recordset(garments)
    as i(id uuid,comfort text,fit text,subtype text,measurements jsonb)
), raw as materialized (
  select i.id, m.*, t.label
  from items i cross join lateral jsonb_to_recordset(i.measurements) as m(
    size_id uuid,code text,basis text,unit text,weight numeric,owned numeric,target numeric,mode text)
  join targets t on t.id=m.size_id
  where m.unit='cm' and m.basis<>'' and m.code<>'' and m.mode in ('CANONICAL','SOURCE_NATIVE_OVERRIDE')
    and (m.code not in ('source_total_length','source_rise_length') or m.mode='SOURCE_NATIVE_OVERRIDE')
    and m.weight>0 and m.owned>0 and m.target>0
    and m.weight < 'Infinity'::numeric and m.owned < 'Infinity'::numeric and m.target < 'Infinity'::numeric
), complete_axis as (
  select id,code,basis,weight,min(owned) as owned
  from raw group by id,code,basis,weight
  having count(*)=(select count(*) from targets)
    and count(distinct size_id)=count(*) and min(owned)=max(owned)
), eligible as (
  select i.*, fitmatch_vnext.personal_size_core_v1(g,
      array(select code from complete_axis a where a.id=i.id)) as full_core,
    (i.subtype=target_type and target_type not like 'comparison_group_%') is true as same_type
  from items i
), relevant as (
  select * from eligible where full_core and (comfort='good' or comfort is null)
), tier as (
  select * from relevant where comfort='good' or not exists(select from relevant where comfort='good')
), cohort as materialized (
  select * from tier where same_type or not exists(select from tier where same_type)
), common as (
  select a.code,a.basis,a.weight
  from complete_axis a join cohort using(id)
  group by a.code,a.basis,a.weight having count(*)=(select count(*) from cohort)
), shared as materialized (
  select r.* from raw r join cohort using(id) join common using(code,basis,weight)
), target_axis as (
  select size_id,code,min(target) as value
  from shared group by size_id,code
  having count(distinct target)=1 and count(*)=(select count(*) from cohort)
), gaps as (
  select code,value-lag(value) over(partition by code order by value) gap
  from target_axis
), -- Estimate a step per axis from this product, never convert one axis to another.
limits as (
  select code,greatest(2::numeric,(percentile_cont(0.5) within group(order by gap)
      filter(where gap>0))::numeric) step
  from gaps group by code having count(*)=(select count(*) from targets)
), population as (
  select a.* from complete_axis a join cohort using(id) join common using(code,basis,weight) join limits using(code)
), distribution as (
  select code,(percentile_cont(0.5) within group(order by owned))::numeric center
  from population group by code
), -- Remove only isolated extreme observations among >=4 positively rated garments.
outliers as (
  select distinct p.id from population p join distribution d using(code) join limits l using(code)
  where (select count(distinct coalesce(fit,'unknown')) from cohort)=1
    and (select count(*) from cohort)>=4 and exists(select from cohort where comfort='good')
    and abs(p.owned-d.center)>2*l.step
    and (select count(*) from population a where a.code=p.code and abs(a.owned-d.center)<=l.step)
      >= (select count(*)-1 from cohort)
), members as (
  select * from cohort where id not in (select id from outliers)
), axes as (
  select p.code,p.basis,p.weight,min(p.owned) lo,max(p.owned) hi,
    (percentile_cont(0.5) within group(order by p.owned))::numeric center,l.step
  from population p join members using(id) join limits l using(code)
  group by p.code,p.basis,p.weight,l.step
), facts as (
  select count(*) as n, count(distinct coalesce(fit,'unknown')) as fits,
    coalesce(bool_and(comfort is not null and comfort='good'),false) as positive,
    fitmatch_vnext.personal_size_core_v1(g,array(select code from axes)) as core
  from members
), decision as (
  select *,case
    when not exists(select from items) then 'no_garments'
    when not exists(select from items where comfort is null or comfort='good') then 'direction_only'
    when n=0 or not core then 'missing_core'
    when fits>1 then 'mixed_fit'
    when not positive and n<2 then 'unrated_single'
    when exists(select from axes where hi-lo > step * (case when positive then 2 else 1 end)) then 'dispersed'
    else 'eligible' end reason
  from facts
), scored as (
  select t.size_id,a.*,t.value as target,t.value-a.center delta,
    greatest(0,round(100-5*abs(t.value-a.center))) points,
    abs(t.value-a.center)>a.step as warning
  from target_axis t join axes a using(code)
  where (select reason from decision)='eligible'
), summaries as (
  select size_id,round(sum(weight*points)/sum(weight)) score,
    sum(weight*abs(delta))/sum(weight) distance,
    bool_or(abs(delta)>2*step) as extreme,
    jsonb_agg(to_jsonb(s)-'size_id' order by weight desc,code) metrics
  from scored s group by size_id
), ranked as (
  select s.*,t.label,dense_rank() over(order by score desc,distance) as ranking
  from summaries s join targets t on s.size_id=t.id
), verdict as (
  select d.*,case when reason<>'eligible' then reason
    when (select count(*) from ranked where ranking=1)<>1 then 'tie'
    when exists(select from ranked where ranking=1 and extreme) then 'large_difference'
    when positive then 'recommended' else 'reference' end as outcome
  from decision d
)
select jsonb_build_object(
  'policy','personal-size-v1','status',v.outcome,
  'selected_size_id',case when v.outcome in ('recommended','reference') then
    (select size_id from ranked where ranking=1) end,
  'used_ids',array(select id from members order by id),
  'excluded_metrics',coalesce((select jsonb_agg(jsonb_build_object('code',k.code,'reason',
    case when not exists(select from common c where c.code=k.code) then 'not_shared_by_all'
         else 'inconsistent_target' end) order by k.code)
    from (select distinct code from raw join cohort using(id)) k
    where not exists(select from axes a where a.code=k.code)),'[]'::jsonb),
  'excluded',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'reason',case
    when i.comfort in ('small','large') then i.comfort
    when not i.full_core then 'missing_core'
    when i.id in (select id from outliers) then 'outlier'
    when i.id not in (select id from tier) then 'unrated'
    else 'other_subtype' end) order by i.id) from eligible i
    where i.id not in(select id from members)),'[]'::jsonb),
  'axes',coalesce((select jsonb_agg(to_jsonb(a) order by code) from axes a),'[]'::jsonb),
  'results',coalesce((select jsonb_agg(to_jsonb(r) order by ranking,size_id) from ranked r),'[]'::jsonb)
) from verdict v
$$;

create function fitmatch_vnext.personal_size_v1(p_request_id uuid, p_product_id uuid,
    p_variant_id uuid, p_requested_group text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  caller uuid:=auth.uid();
  target jsonb;
  approved jsonb;
  g text;
  batch jsonb;
  members jsonb;
  result jsonb;
  previous jsonb;
begin
  if caller is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_request_id is null or p_product_id is null or p_variant_id is null then
    raise exception 'Missing request identity';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(caller::text||p_request_id::text,0));
  select snapshot into previous from fitmatch_vnext.personal_size_history
    where owner_id=caller and request_id=p_request_id;
  if found then
    if (previous->>'product_id')::uuid<>p_product_id or (previous->>'variant_id')::uuid<>p_variant_id
        or previous->>'requested_group' is distinct from p_requested_group then
      raise exception 'Request identity mismatch';
    end if;
    return previous;
  end if;
  select jsonb_build_object('product_id',p.id,'variant_id',v.id,'product_name',p.product_name,
    'source',p.source_code,'color',v.color_code,'product_key',p.source_product_key,
    'variant_key',v.source_variant_key,'requested_group',p_requested_group),
    jsonb_agg(jsonb_build_object('id',s.id,'label',s.size_label) order by s.sort_order,s.id)
    into target,batch
    from fitmatch_vnext.products p join fitmatch_vnext.product_variants v on v.product_id=p.id
    join fitmatch_vnext.product_sizes s on s.variant_id=v.id
    where p.id=p_product_id and v.id=p_variant_id group by p.id,v.id,p.product_name,p.source_code,
      v.color_code,p.source_product_key,v.source_variant_key;
  if target is null then raise exception 'Invalid target'; end if;

  -- Only inspect preview authority. No reference is selected and no single-item
  -- authorization, BEGIN, completion or direct history is fabricated.
  approved:=fitmatch_vnext.find_reference_candidates_filtered(p_product_id,p_variant_id,p_requested_group,null);
  g:=approved#>>'{comparison_group,group_code}';
  if g is null or g not in ('A','B','C','D','E','F','G')
      or (p_requested_group is not null and g<>p_requested_group)
      or (approved->>'target_product_id')::uuid is distinct from p_product_id
      or (approved->>'target_variant_id')::uuid is distinct from p_variant_id then
    raise exception 'Target authority mismatch';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',ci.id,'client_id',ci.client_item_id,'product_id',ci.product_id,
    'variant_id',ci.product_variant_id,'size_id',ci.product_size_id,
    'name',ci.item_name,'size',ci.size_label,'subtype',ci.garment_type_code,
    'comfort',ci.wear_comfort,'fit',ci.wear_fit,'authority',preview->>'candidate_authority_fingerprint',
    'measurements',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'size_id',s.id,'code',m->>'measurement_code','basis',m->>'basis_code',
        'unit',lower(m->>'unit_code'),'owned',m->'reference_value','target',m->'target_value',
        'weight',m->'weight','policy_code',z#>>'{authorization,policy_code}',
        'policy_version',z#>>'{authorization,policy_version}',
        'policy_checksum',z#>>'{authorization,policy_checksum}',
        'mode',case when exists(
          select from fitmatch_vnext.comparison_metrics cm
          where cm.comparison_policy_code=z#>>'{authorization,policy_code}' and cm.is_active
            and cm.metric_mode='CANONICAL' and cm.fitmatch_measurement_code=m->>'measurement_code'
        ) then 'CANONICAL' else 'SOURCE_NATIVE_OVERRIDE' end
      ) order by s.id,m->>'measurement_code'),'[]'::jsonb)
      from jsonb_array_elements(preview->'candidates') z
      join fitmatch_vnext.product_sizes s on s.id=(z->>'product_size_id')::uuid and s.variant_id=p_variant_id
      cross join lateral jsonb_array_elements(z->'comparison_measurements') m
      where z#>'{authorization,allowed}'='true'::jsonb
        and preview->'authorized_candidate_product_size_ids' ? s.id::text
        and not (z#>'{authorization,excluded_measurement_codes}' ? (m->>'measurement_code'))
        and exists (select from fitmatch_vnext.fitmatch_measurements fm
          where fm.measurement_code=m->>'measurement_code' and fm.is_active
            and fm.canonical_basis_code=m->>'basis_code' and fm.canonical_unit_code=m->>'unit_code')
      )
    ) order by ci.id),'[]'::jsonb) into members
  from jsonb_array_elements(approved->'candidates') c
  cross join lateral (select c->'comparison_preview' as preview) q
  join fitmatch_vnext.closet_items ci on ci.id=(c->>'closet_item_id')::uuid
    and ci.user_id=caller and ci.deleted_at is null
  where c->'allowed'='true'::jsonb and c#>>'{comparison_group,group_code}'=g
    and preview->'allowed'='true'::jsonb and (preview->>'reference_closet_item_id')::uuid=ci.id
    and (preview->>'target_product_id')::uuid=p_product_id and (preview->>'target_variant_id')::uuid=p_variant_id;

  result:=target || jsonb_build_object('request_id',p_request_id,'owner_id',caller,'created_at',now(),
    'group_code',g,'classification',approved->'effective_classification',
    'sizes',batch,'garments',members,'blocked',
      (select coalesce(jsonb_agg(jsonb_build_object('id',b->'closet_item_id','reason',b->'reason_code')),'[]')
        from jsonb_array_elements(approved->'blocked') b where b#>>'{comparison_group,group_code}'=g))
    || fitmatch_vnext.personal_size_decide_v1(g,approved#>>'{effective_classification,garment_type_code}',batch,members);
  if result->>'status' in ('recommended','reference') then
    insert into fitmatch_vnext.personal_size_history(owner_id,request_id,snapshot) values(caller,p_request_id,result);
  end if;
  return result;
end
$$;

create function public.fitmatch_personal_size_v1(p_request_id uuid,p_product_id uuid,p_variant_id uuid,p_requested_group text default null)
returns jsonb language sql security invoker set search_path='' as $$
  select fitmatch_vnext.personal_size_v1(p_request_id,p_product_id,p_variant_id,p_requested_group)
$$;

create function fitmatch_vnext.personal_size_history_v1(p_offset integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_offset is null or p_offset<0 then raise exception 'Invalid offset'; end if;
  return (select coalesce(jsonb_agg(h.snapshot order by h.created_at desc,h.request_id),'[]')
    from (select snapshot,created_at,request_id from fitmatch_vnext.personal_size_history
      where owner_id=auth.uid() order by created_at desc,request_id limit 10 offset p_offset) h);
end
$$;
create function public.fitmatch_personal_size_history_v1(p_offset integer default 0)
returns jsonb language sql stable security invoker set search_path='' as $$
  select fitmatch_vnext.personal_size_history_v1(p_offset)
$$;
revoke all on function fitmatch_vnext.personal_size_core_v1(text,text[]),
  fitmatch_vnext.personal_size_decide_v1(text,text,jsonb,jsonb),
  fitmatch_vnext.personal_size_v1(uuid,uuid,uuid,text),public.fitmatch_personal_size_v1(uuid,uuid,uuid,text),
  fitmatch_vnext.personal_size_history_v1(integer),public.fitmatch_personal_size_history_v1(integer)
  from public, anon, authenticated, service_role;
grant execute on function fitmatch_vnext.personal_size_v1(uuid,uuid,uuid,text),
  public.fitmatch_personal_size_v1(uuid,uuid,uuid,text),
  fitmatch_vnext.personal_size_history_v1(integer),public.fitmatch_personal_size_history_v1(integer)
  to authenticated;
notify pgrst, 'reload schema';
