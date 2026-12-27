-- QA. Keep the previously accepted decisions, history and single-item permits intact.
-- Only resolve a previously blocked spread when one size minimizes the measured
-- difference across the whole cohort and is supported by the actual widths.
do $migration$
declare
  fn regprocedure := 'fitmatch_vnext.personal_size_decide_v1(text,text,jsonb,jsonb)'::regprocedure;
  definition text;
begin
  if (select md5(prosrc) from pg_proc where oid=fn) is distinct from '2d2ec71f940121ce0da9b64cd552a2ff'
    then raise exception 'Review existing size policy'; end if;
  definition := pg_get_functiondef(fn);
  definition := replace(definition, E'  from decision d\n)\nselect jsonb_build_object(', $balance$  from decision d
), balanced as (
  select r.*,dense_rank() over(order by round(r.wardrobe_distance,6)) as balance_rank
  from ranked r
  where (select outcome='dispersed' and n>=2 from verdict) and r.wardrobe_distance is not null
), width_support as (
  -- Count whole garments meeting ALL core widths, not one vote per measurement.
  select s.size_id,p.id
  from scored s join (population p join members using(id)) on p.code=s.code
  where s.code in ('chest_width','chest_circumference','waist_width','waist_circumference','hip_width','hip_circumference')
    and s.size_id in (select size_id from balanced where balance_rank=1)
  group by s.size_id,p.id having bool_and(abs(s.target-p.owned)<=s.step)
), pick as (
  select r.size_id,count(*) nearby_count
  from balanced r join width_support using(size_id)
  where r.balance_rank=1 and (select count(*) from balanced where balance_rank=1)=1
    and (select count(*) from balanced)=(select count(*) from targets)
    and (select count(*) from targets)>1
    and not exists(select from scored s where s.size_id=r.size_id and (
      s.target<s.lo-s.step or s.target>s.hi+s.step
      or (s.code in ('chest_width','chest_circumference','waist_width','waist_circumference','hip_width','hip_circumference')
        and s.warning)))
  group by r.size_id having count(*)>=2 and count(*)*2>=(select n from verdict)
)
select jsonb_build_object($balance$);
  -- New optional fields keep the QA23 decoder compatible. Its wardrobe-distance-v1
  -- means both old tests passed. Never attach that method to a different decision.
  definition := replace(definition, ') from verdict v', $payload$) || coalesce((
    select jsonb_build_object(
      'status',case when v.positive then 'recommended' else 'reference' end,
      'selected_size_id',p.size_id,'decision_method',null,
      'balance',jsonb_build_object('method','wardrobe-balance-v1','nearby_count',p.nearby_count),
      'results',(select jsonb_agg((to_jsonb(r)-'wardrobe_distance'-'balance_rank') ||
        jsonb_build_object('ranking',r.balance_rank,'balance_distance',r.wardrobe_distance)
        order by r.balance_rank,r.size_id) from balanced r)
    ) from pick p
  ),'{}'::jsonb) from verdict v$payload$);
  if position('width_support as (' in definition)=0 or position('wardrobe-balance-v1' in definition)=0
    then raise exception 'Unexpected size definition'; end if;
  execute definition;
end $migration$;
