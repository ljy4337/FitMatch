-- Run only in a disposable clone of the existing PG17 FitMatch QA regression
-- database. This suite uses the actual deployed-scope SQL and synthetic users.
\set ON_ERROR_STOP on
select current_database()='fitmatch_qa22_gate_fixture' and inet_server_addr() is null as disposable \gset
\if :disposable
\else
  \quit 1
\endif
create table auth.users(id uuid primary key);
grant usage on schema fitmatch_vnext to authenticated;
create table public.fitmatch_ai_primary_requests(id uuid);
create table fitmatch_vnext.personal_size_history(id uuid);
create function auth.jwt() returns jsonb language sql stable as $$
  select jsonb_build_object('is_anonymous',coalesce(current_setting('test.anonymous',true),'false'))
$$;
\ir ../qa/20261223181000_qa_ai_diagnostics.sql
\ir ../qa/20261223220100_qa_garment_context.sql
\ir ../qa/20261224010000_qa_advice_request_gate.sql
\ir ../qa/20261224010100_qa_shopping_intent_gate.sql

begin;
insert into auth.users values(md5('A')::uuid),(md5('B')::uuid);

set local role service_role;
do $$ declare
  scope text := repeat('a',64);
  other text := repeat('b',64);
  work text := repeat('c',64);
  variant text := repeat('e',64);
  a uuid := md5('A')::uuid;
  b uuid := md5('B')::uuid;
  c uuid := md5('C')::uuid;
  r jsonb;
begin
  assert public.fitmatch_qa_advice_claim(scope,work,a,false)->>'kind' = 'granted';
  assert public.fitmatch_qa_advice_claim(scope,work,b,false)->>'kind' = 'duplicate';
  perform public.fitmatch_qa_advice_finish(scope,work,b,'quota',null,false);
  assert public.fitmatch_qa_advice_claim(scope,work,b,false)->>'kind' = 'duplicate';
  perform public.fitmatch_qa_advice_finish(scope,work,a,'rate_limit',30,false);
  r := public.fitmatch_qa_advice_claim(scope,work,b,true);
  assert r->>'kind' = 'rate_limit' and (r->>'delay')::int between 29 and 30;
  assert public.fitmatch_qa_advice_claim(other,work,b,true)->>'kind' = 'granted';
  perform public.fitmatch_qa_advice_finish(other,work,b,'credit_balance',null,false);
  assert public.fitmatch_qa_advice_claim(other,work,c,false) =
    '{"kind":"credit_balance","delay":null}'::jsonb;
  assert public.fitmatch_qa_advice_claim(other,work,c,true)->>'kind'='granted';
  assert public.fitmatch_qa_advice_claim(other,variant,a,true)->>'kind'='credit_balance';
  perform public.fitmatch_qa_advice_finish(other,work,c,null,null,false);
  assert public.fitmatch_qa_advice_claim(other,work,a,false)->>'kind'='credit_balance';
  assert public.fitmatch_qa_advice_claim(other,work,c,true)->>'kind'='granted';
  perform public.fitmatch_qa_advice_finish(other,work,c,null,null,true);
  assert public.fitmatch_qa_advice_claim(other,work,a,false)->>'kind'='granted';
  perform public.fitmatch_qa_advice_finish(other,work,a,null,null,true);
  assert public.fitmatch_qa_shopping_intent_request(a,work,c,true)->>'status'='unavailable';

  perform public.fitmatch_qa_record_ai_usage(a,'compare',
    '{"provider_attempted":true,"outcome":"failure","cache":"none"}');
  perform public.fitmatch_qa_record_ai_usage(a,'compare',
    '{"provider_attempted":false,"outcome":"success","cache":"none","coalesced":true}');
  perform public.fitmatch_qa_record_ai_usage(a,'shopping_intent_v1',
    '{"provider_attempted":false,"outcome":"success","cache":"none","mock":true}');
end $$;
reset role;

update fitmatch_vnext.ai_advice_hold set next_at=clock_timestamp()-interval '1 second'
  where scope=repeat('a',64);
insert into fitmatch_vnext.ai_shopping_intent_consent
  values (md5('A')::uuid,clock_timestamp()+interval '1 hour');

set local role service_role;
do $$ declare
  a uuid := md5('A')::uuid;
  b uuid := md5('B')::uuid;
  c uuid := md5('C')::uuid;
  work text := repeat('c',64);
  result jsonb := '{"longTerm":"denim","recentIntent":"slacks","evidence":["L1","R1"],"abstain":false}';
begin
  assert public.fitmatch_qa_advice_claim(repeat('a',64),work,a,false)->>'kind'='granted';
  perform public.fitmatch_qa_advice_finish(repeat('a',64),work,a,null,null,true);
  assert public.fitmatch_qa_shopping_intent_request(a,work,c,false)->>'status'='ready';
  assert public.fitmatch_qa_shopping_intent_request(a,work,c,true)->>'status'='ready';
  assert public.fitmatch_qa_shopping_intent_request(a,repeat('d',64),b,true)->>'status'='unavailable';
  assert not public.fitmatch_qa_shopping_intent_publish(a,b,result);
  assert public.fitmatch_qa_shopping_intent_publish(a,c,result);
  assert public.fitmatch_qa_shopping_intent_request(a,work,c,false)->'result'=result;
  assert public.fitmatch_qa_shopping_intent_request(b,work,c,false)->>'status'='unavailable';
end $$;
reset role;

set local role authenticated;
do $$ declare owner uuid := md5('A')::uuid; begin
  perform set_config('fitmatch.fixture_owner',owner::text,true);
  assert not has_function_privilege('authenticated','public.fitmatch_qa_advice_claim(text,text,uuid,boolean)','execute');
  assert not has_function_privilege('authenticated','public.fitmatch_qa_shopping_intent_request(uuid,text,uuid,boolean)','execute');
  assert not has_table_privilege('authenticated','fitmatch_vnext.ai_shopping_intent_budget','select');
  assert public.fitmatch_qa_ai_usage_v2() @> '[{"action":"compare","calls":1,"skipped":1,"incomplete":1}]'::jsonb;
  assert public.fitmatch_qa_ai_usage_v2()::text not like '%shopping_intent_v1%';
  assert public.fitmatch_qa_ai_usage()::text not like '%shopping_intent_v1%';
  assert public.fitmatch_qa_ai_usage_v3() @> '[{"action":"shopping_intent_v1","calls":0,"skipped":1}]'::jsonb;
  perform public.fitmatch_qa_revoke_shopping_intent();
end $$;
reset role;

do $$ begin
  assert not exists(select from fitmatch_vnext.ai_shopping_intent_consent);
  assert exists(select from fitmatch_vnext.ai_shopping_intent_budget
     where owner_id=md5('A')::uuid and last_attempt is not null and result is null and fingerprint is null);
end $$;
delete from auth.users where id=md5('A')::uuid;
do $$ begin
  assert not exists(select from fitmatch_vnext.ai_shopping_intent_budget);
  assert not exists(select from fitmatch_vnext.ai_advice_daily);
end $$;

rollback;
\ir ../qa/verify_qa22_advice.sql
\echo PASS QA22 database lease, cooldown, budget, consent, account isolation, cache, usage compatibility and deletion
