-- Disposable local copy of the PostgreSQL 17 comparison regression fixture.
\set ON_ERROR_STOP on
select current_database()='fitmatch_qa_regression' and inet_server_addr() is null
  and current_setting('server_version_num')::int >= 170000 as disposable \gset
\if :disposable
\else
  \quit 1
\endif
set client_min_messages=warning;
begin;
create table auth.users(id uuid primary key);
insert into auth.users select distinct user_id from fitmatch_vnext.closet_items;
alter table fitmatch_vnext.closet_items add column wear_comfort text,add column wear_fit text;
delete from fitmatch_vnext.active_user_size_recoveries;
grant usage on schema fitmatch_vnext to authenticated;
\ir ../../migrations/20261223101000_personal_size_v1.sql
\ir ../../migrations/20261223220200_personal_size_sensitivity.sql
\ir ../../migrations/20261223224500_single_size_purchase.sql
\ir ../../migrations/20261223225500_personal_size_known_fit.sql
\ir ../../migrations/20261226152300_wardrobe_balance.sql
\ir ../../migrations/20261226193500_personal_size_single_reference.sql

select set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000901',false);
set local role authenticated;
do $test$
declare
  p uuid:='00000000-0000-4000-8000-000000000001';
  v uuid:='00000000-0000-4000-8000-000000000019';
  req uuid:='00000000-0000-4000-8000-000000000301';
  old_result jsonb;
  new_result jsonb;
begin
  assert not has_function_privilege('anon','public.fitmatch_personal_size_v2(uuid,uuid,uuid,text)','execute');
  assert not has_function_privilege('anon','public.fitmatch_personal_size_history_v2(integer)','execute');
  assert not has_function_privilege('authenticated','fitmatch_vnext.personal_size_decide_v2(text,text,jsonb,jsonb,boolean)','execute');
  assert not has_table_privilege('authenticated','fitmatch_vnext.personal_size_history','SELECT');
  old_result := public.fitmatch_personal_size_v1(req,p,v,'B');
  assert old_result->>'status'='unrated_single',old_result->>'status';
  assert old_result->>'selected_size_id' is null;
  new_result := public.fitmatch_personal_size_v2(req,p,v,'B');
  assert new_result->>'status'='reference',new_result->>'status';
  assert new_result->>'single_reference'='single-measurements-v1';
  assert jsonb_array_length(new_result->'used_ids')=1 and new_result#>>'{garments,0,comfort}' is null;
  assert jsonb_array_length(new_result->'matches')=1
    and new_result#>>'{matches,0,size_id}'=new_result->>'selected_size_id';
  assert new_result#>>'{results,0,score}'='98';
  assert public.fitmatch_personal_size_v2(req,p,v,'B')=new_result;
  assert public.fitmatch_personal_size_v1(req,p,v,'B')=old_result;
  assert public.fitmatch_personal_size_history_v1()='[]'::jsonb;
  assert public.fitmatch_personal_size_history_v2()->0=new_result;
  begin
    perform public.fitmatch_personal_size_v2(req,p,gen_random_uuid(),'B');
    raise exception 'changed variant accepted';
  exception when others then if sqlerrm<>'Request identity mismatch' then raise; end if; end;
  begin
    perform public.fitmatch_personal_size_v2(req,p,v,'C');
    raise exception 'changed group accepted';
  exception when others then if sqlerrm<>'Request identity mismatch' then raise; end if; end;
end
$test$;
reset role;
savepoint blocked_width;
update fitmatch_vnext.closet_item_measurements set value=53
  where closet_item_id='00000000-0000-4000-8000-000000000201' and fitmatch_measurement_code='chest_width';
set local role authenticated;
do $test$
declare
  result jsonb;
begin
  result := public.fitmatch_personal_size_v2(gen_random_uuid(),'00000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000019','B');
  assert result->>'status'='large_difference' and result->>'selected_size_id' is null, result->>'status';
  assert not (result ? 'single_reference') and jsonb_array_length(result->'results')=7;
  assert exists(select from jsonb_array_elements(result#>'{results,0,metrics}') m
    where m->>'code'='chest_width' and m->'warning'='true'::jsonb and (m->>'delta')::numeric=2.5);
  assert jsonb_array_length(public.fitmatch_personal_size_history_v2())=1;
end
$test$;
rollback to blocked_width;
update fitmatch_vnext.closet_items set wear_comfort='good', wear_fit='over'
  where id='00000000-0000-4000-8000-000000000201';
set local role authenticated;
do $test$
declare
  p uuid:='00000000-0000-4000-8000-000000000001';
  v uuid:='00000000-0000-4000-8000-000000000019';
  req uuid:='00000000-0000-4000-8000-000000000302';
  new_result jsonb;
begin
  new_result := public.fitmatch_personal_size_v2(req,p,v,'B');
  assert new_result->>'status'='recommended' and not (new_result ? 'single_reference');
  assert public.fitmatch_personal_size_history_v1()=jsonb_build_array(new_result);
  assert public.fitmatch_personal_size_history_v1(1)='[]'::jsonb;
  assert jsonb_array_length(public.fitmatch_personal_size_history_v2())=2;
  assert jsonb_array_length(public.fitmatch_personal_size_history_v2(1))=1;
  assert public.fitmatch_personal_size_v1(req,p,v,'B')=new_result;
end
$test$;
reset role;
update fitmatch_vnext.closet_items set deleted_at=now() where id='00000000-0000-4000-8000-000000000201';
set local role authenticated;
do $test$
declare
  p uuid:='00000000-0000-4000-8000-000000000001';
  v uuid:='00000000-0000-4000-8000-000000000019';
  req uuid:='00000000-0000-4000-8000-000000000301';
  old_result jsonb;
  new_result jsonb;
begin
  assert public.fitmatch_personal_size_v2(gen_random_uuid(),p,v,'B')->>'status'='no_garments';
  old_result := public.fitmatch_personal_size_v1(req,p,v,'B');
  new_result := public.fitmatch_personal_size_v2(req,p,v,'B');
  assert old_result->>'status'='unrated_single';
  assert new_result->>'status'='reference' and new_result#>>'{garments,0,comfort}' is null;
  perform set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000902',true);
  assert public.fitmatch_personal_size_history_v2()='[]'::jsonb;
  old_result := public.fitmatch_personal_size_v2(req,p,v,'B');
  assert old_result->>'owner_id'='00000000-0000-4000-8000-000000000902';
  assert not (old_result->'used_ids' @> (new_result->'used_ids'));
  perform set_config('fitmatch.fixture_owner','',true);
  begin
    perform public.fitmatch_personal_size_history_v2();
    raise exception 'signed out history access';
  exception when insufficient_privilege then null; end;
  begin
    perform public.fitmatch_personal_size_v2(req,p,v,'B');
    raise exception 'signed out recommendation access';
  exception when insufficient_privilege then null; end;
end
$test$;
reset role;

-- Synthetic garment measurements in cm. Only exact axis identity and the
-- declared source authorization determine what the engine can compare.
create function pg_temp.pants(
  allow_unrated_single boolean,
  allow_hip boolean default true,
  tie boolean default false,
  owned_waist numeric default 40
)
returns jsonb language sql as $$
  with sizes as (
    select n,md5('pants-size-'||n)::uuid id,
      (array['29','30','31'])[n] label from generate_series(1,3) as n
  ), facts as (
    select jsonb_build_object('size_id',s.id,'code',m.code,'basis',m.basis,
      'owned',m.owned,'target',m.target,'unit','cm','weight',m.weight,'mode','CANONICAL') as fact
    from sizes s cross join lateral (values
      ('waist_width','waist_flat',owned_waist,case when tie then 40 else 36+2*s.n end,2),
      ('hip_width','hip_flat',51,case when tie then 51 else 47+2*s.n end,1),
      ('outseam','outer_waist_to_hem',100,case when tie then 100 when owned_waist>50 and s.n=3 then 106 else 96+2*s.n end,1)
    ) m(code,basis,owned,target,weight)
    where allow_hip or m.code <> 'hip_width' or s.n <> 1
  )
  select fitmatch_vnext.personal_size_decide_v2('C','denim',
    (select jsonb_agg(jsonb_build_object('id',id,'label',label)) from sizes),
    jsonb_build_array(jsonb_build_object('id',md5('pants-one')::uuid,'subtype','denim',
      'measurements',(select jsonb_agg(fact) from facts))),allow_unrated_single)
$$;
do $test$
declare
  result jsonb;
begin
  assert pg_temp.pants(false)->>'status'='unrated_single';
  result := pg_temp.pants(true);
  assert result->>'status'='reference' and result#>>'{results,0,label}'='30';
  assert result#>>'{results,0,score}'='100' and jsonb_array_length(result#>'{results,0,metrics}')=3;
  assert pg_temp.pants(true,false)->>'status'='missing_core';
  result := pg_temp.pants(true,true,true);
  assert result->>'status'='tie' and result->>'selected_size_id' is null;
  result := pg_temp.pants(true,true,false,55);
  assert result->>'status'='large_difference' and result->>'selected_size_id' is null, result->>'status';
end
$test$;
rollback;
\echo PASS one unrated reference, complete pants evidence, ties, extremes, idempotency, mixed versions, frozen history, ACL and ownership
