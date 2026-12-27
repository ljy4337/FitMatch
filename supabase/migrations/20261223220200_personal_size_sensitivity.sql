-- Additive sensitivity evidence only. Keep owner, persistence and final decision contract v1.
do $$ begin
  if (select md5(prosrc) from pg_proc where oid='fitmatch_vnext.personal_size_decide_v1(text,text,jsonb,jsonb)'::regprocedure)
      is distinct from 'fc8e627a958de0c245d5ad43a183c9c1' then raise exception 'Review existing size policy'; end if;
end $$;
create or replace function fitmatch_vnext.personal_size_decide_v1(g text, target_type text, sizes jsonb, garments jsonb)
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
  where (select reason from decision) in ('eligible','dispersed')
), summaries as (
  select size_id,round(sum(weight*points)/sum(weight)) score,
    sum(weight*abs(delta))/sum(weight) distance,
    bool_or(abs(delta)>2*step) as extreme,
    jsonb_agg(to_jsonb(s)-'size_id' order by weight desc,code) metrics
  from scored s group by size_id
), ranked as (
  select s.*,t.label,dense_rank() over(order by score desc,distance) as ranking
  from summaries s join targets t on s.size_id=t.id
), -- Sensitivity only. Preserve the same approved axes for every omission.
-- Cap quadratic work. Each vote must be unique, with no tie-breaking by ID.
omissions as (
  select m.id as omitted,p.code,p.weight,
    (percentile_cont(0.5) within group(order by p.owned))::numeric center
  from members m cross join (population p join members using(id))
  where p.id<>m.id and (select n between 3 and 24 and reason in ('dispersed','eligible') from decision)
  group by m.id,p.code,p.weight
), trials as (
  select omitted,t.size_id,
    round(sum(o.weight*greatest(0,round(100-5*abs(t.value-o.center))))/sum(o.weight)) score,
    sum(o.weight*abs(t.value-o.center))/sum(o.weight) distance
  from omissions o join target_axis t using(code)
  group by omitted,t.size_id
), votes as (
  select omitted,size_id from (
    select *,dense_rank() over(partition by omitted order by score desc,distance) place from trials
  ) t where place=1
), leaders as (
  select v.size_id,count(*) wins
  from votes v where (select count(*) from votes x where x.omitted=v.omitted)=1
  group by v.size_id
), -- No single recommendation in a split cohort. Explore a pair only when
-- all omissions agree on the leading two adjacent chart sizes, and the
-- central width is within one observed grade of both. Warn on other axes.
pair as (
  select array_agg(l.size_id order by pos) ids from leaders l join ranked r using(size_id)
    join jsonb_array_elements(sizes) with ordinality chart(item,pos)
      on (item->>'id')::uuid=l.size_id
  where (select reason='dispersed' from decision)
    and not exists(select from scored s where s.size_id=l.size_id and s.warning
       and s.code in ('chest_width','waist_width','chest_circumference','waist_circumference'))
  having count(*)=2 and max(pos)-min(pos)=1 and sum(l.wins)=(select n from decision)
    and bool_and(r.ranking<=2) and (select count(*) from ranked where ranking<=2)=2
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
  'sensitivity',jsonb_build_object('method','omit-one-v1',
      'trials',(select count(distinct omitted) from trials),
      'wins',coalesce((select jsonb_agg(to_jsonb(l) order by l.size_id) from leaders l),'[]'::jsonb),
      'options',coalesce((select to_jsonb(ids) from pair),'[]'::jsonb)),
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
