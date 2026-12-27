-- QA. Preserve the snapshot contract and the original linear similarity.
-- Do not make a winner from the order of the size chart or a single garment.
do $$ begin
  if (select md5(prosrc) from pg_proc where oid='fitmatch_vnext.personal_size_decide_v1(text,text,jsonb,jsonb)'::regprocedure)
      is distinct from 'b393256ae199df4b7eb12dfbdd774619' then raise exception 'Review existing size policy'; end if;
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
), same_cut as materialized (
  select * from tier where same_type or not exists(select from tier where same_type)
), dominant_fit as (
  -- A strict majority of explicitly well-fitting garments can support one
  -- cut. Never pool cuts or use unknown fit as evidence of a preference.
  select fit from same_cut where comfort='good' and fit is not null
  group by fit having 2*count(*)>(select count(*) from same_cut)
), cohort as materialized (
  select * from same_cut where fit in (select fit from dominant_fit)
    or not exists(select from dominant_fit)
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
), per_item as (
  -- Explanation only. Never open a detailed comparison or create a reference.
  -- Use the exact same shared axes and weights for each garment and size.
  select p.id,t.size_id,
    round(sum(p.weight*greatest(0,round(100-5*abs(t.value-p.owned))))/sum(p.weight)) score,
    sum(p.weight*abs(t.value-p.owned))/sum(p.weight) distance,
    bool_or(a.code in ('chest_width','chest_circumference','waist_width','waist_circumference','hip_width','hip_circumference')
        and abs(t.value-p.owned)>a.step) extreme
  from target_axis t join axes a using(code) join complete_axis p using(code,basis,weight)
    join same_cut c on c.id=p.id
    join raw ref on ref.id=p.id and ref.code=p.code and ref.basis=p.basis and ref.weight=p.weight
      and ref.size_id=t.size_id and ref.target=t.value
  where (select core from decision) and exists(select from scored) and p.id not in (select id from outliers)
  group by p.id,t.size_id having count(*)=(select count(*) from axes)
), closest as (
  select *,dense_rank() over(partition by id order by score desc,distance) pos,
    count(*) over(partition by id) as sizes_compared from per_item
), matches as (
  select c.id,c.size_id,c.distance from closest c where c.pos=1 and not c.extreme and sizes_compared=(select count(*) from targets)
    and (select count(*) from closest o where o.id=c.id and o.pos=1)=1
), wardrobe as (
  -- Every candidate uses every member and exactly the same approved axes.
  select t.size_id,
    sum(abs(t.value-p.owned)*p.weight)/sum(p.weight) as wardrobe_distance
  from target_axis t join axes a using(code)
    join (population p join members using(id)) on p.code=t.code
  where (select reason='dispersed' from decision)
  group by t.size_id
), ranked as (
  select s.*,t.label,w.wardrobe_distance,dense_rank() over(order by score desc,distance) as ranking
  from summaries s join targets t on s.size_id=t.id left join wardrobe w using(size_id)
), consensus as (
  -- When the closet varies, require both a unique central winner and the
  -- unique smallest mean absolute error across the entire eligible closet.
  select r.size_id from ranked r
  where (select reason='dispersed' and n>=3 from decision)
    and r.ranking=1 and (select count(*) from ranked where ranking=1)=1
    and (select count(*) from ranked)>=2
    and r.wardrobe_distance < all(select other.wardrobe_distance from ranked other where other.size_id<>r.size_id)
    and not exists (
      select 1 from scored s where s.size_id=r.size_id
        and (s.target<s.lo-s.step or s.target>s.hi+s.step or
          (s.code in ('chest_width','chest_circumference','waist_width','waist_circumference','hip_width','hip_circumference')
           and (s.warning or 2*(select count(*) from population p join members using(id)
                 where p.code=s.code and abs(p.owned-s.target)<=s.step)<(select n from decision))))
    )
), verdict as (
  select d.*,case
    when exists(select from consensus) then case when positive then 'recommended' else 'reference' end
    when reason<>'eligible' then reason
    when (select count(*) from ranked where ranking=1)<>1 then 'tie'
    when exists(select from ranked where ranking=1 and extreme) then 'large_difference'
    when positive then 'recommended' else 'reference' end as outcome
  from decision d
)
select jsonb_build_object(
  'policy','personal-size-v1','status',v.outcome,
  'selected_size_id',case when v.outcome in ('recommended','reference') then
    (select size_id from ranked where ranking=1) end,
  'decision_method',case when v.reason='dispersed' then 'wardrobe-distance-v1' end,
  'matches',coalesce((select jsonb_agg(to_jsonb(m) order by m.distance,m.id) from matches m),'[]'::jsonb),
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
    when i.id in (select id from same_cut) then 'other_fit'
    else 'other_subtype' end) order by i.id) from eligible i
    where i.id not in(select id from members)),'[]'::jsonb),
  'axes',coalesce((select jsonb_agg(to_jsonb(a) order by code) from axes a),'[]'::jsonb),
  'results',coalesce((select jsonb_agg(to_jsonb(r) order by ranking,size_id) from ranked r),'[]'::jsonb)
) from verdict v
$$;
