-- Disposable fixture only. Set up the previous deployed schema, then upgrade it.
\set ON_ERROR_STOP on
\ir qa_advice_request_gate.sql
\ir ../qa/20261226020100_qa_personal_style_consent.sql

begin;
insert into auth.users values (md5('A')::uuid), (md5('B')::uuid);
insert into fitmatch_vnext.ai_shopping_intent_consent (owner_id, reviewed_until)
  values (md5('A')::uuid, clock_timestamp() + interval '1 day');

set local role service_role;
do $$ begin
  assert not has_function_privilege('service_role', 'public.fitmatch_qa_grant_shopping_intent(text)', 'execute');
  assert public.fitmatch_qa_shopping_intent_request(md5('A')::uuid, repeat('a',64), md5('first')::uuid, true)
    = '{"status":"unavailable"}'::jsonb, 'Legacy consent enabled a new transmission';
end $$;
reset role;

set local role authenticated;
do $$
declare
  receipt jsonb;
  expected jsonb := '{"version":"qa_personal_style_v1","until":null}'::jsonb;
begin
  perform set_config('fitmatch.fixture_owner',md5('A')::uuid::text,true);
  perform set_config('test.anonymous','true',true);
  begin
    perform public.fitmatch_qa_grant_shopping_intent('qa_personal_style_v1');
    raise exception 'Anonymous grant unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.fitmatch_qa_shopping_intent_consent();
    raise exception 'Anonymous status unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  perform set_config('test.anonymous','false',true);
  assert public.fitmatch_qa_shopping_intent_consent() = expected;
  begin
    perform public.fitmatch_qa_grant_shopping_intent('unknown');
    raise exception 'Wrong version unexpectedly succeeded';
  exception when invalid_parameter_value then null;
  end;
  receipt := public.fitmatch_qa_grant_shopping_intent('qa_personal_style_v1');
  assert receipt->>'version' = 'qa_personal_style_v1';
  assert (receipt->>'until')::timestamptz between clock_timestamp() + interval '29 days'
    and clock_timestamp() + interval '30 days';
  assert public.fitmatch_qa_shopping_intent_consent() = receipt;
  perform set_config('fitmatch.fixture_owner',md5('B')::uuid::text,true);
  assert public.fitmatch_qa_shopping_intent_consent() = expected, 'Account read another account consent';
  assert not has_table_privilege('authenticated','fitmatch_vnext.ai_shopping_intent_consent','select');
  assert not has_function_privilege('anon','public.fitmatch_qa_grant_shopping_intent(text)','execute');
end $$;
reset role;

set local role service_role;
do $$
declare
  owner uuid := md5('A')::uuid;
  trace uuid := md5('first')::uuid;
  fingerprint text := repeat('a',64);
  claim jsonb;
  next_attempt jsonb;
  output jsonb := '{"longTerm":"denim","recentIntent":null,"preferredFit":"regular","evidence":["L1","F1"],"abstain":true}';
begin
  claim := public.fitmatch_qa_shopping_intent_request(owner,fingerprint,trace,true);
  assert claim->>'status' = 'ready';
  assert (claim->>'validUntil')::timestamptz between clock_timestamp() + interval '23 hours'
    and clock_timestamp() + interval '24 hours';
  next_attempt := public.fitmatch_qa_shopping_intent_request(owner,repeat('b',64),trace,false);
  assert next_attempt = jsonb_build_object('status','unavailable','validUntil',claim->'validUntil');
  assert not public.fitmatch_qa_shopping_intent_publish(md5('B')::uuid,trace,output);
  assert public.fitmatch_qa_shopping_intent_publish(owner,trace,output);
  assert public.fitmatch_qa_shopping_intent_request(owner,fingerprint,trace,false) =
    jsonb_build_object('status','cached','validUntil',claim->'validUntil','result',output);
end $$;
reset role;

set local role authenticated;
do $$ begin
  perform set_config('fitmatch.fixture_owner',md5('A')::uuid::text,true);
  perform public.fitmatch_qa_revoke_shopping_intent();
  assert public.fitmatch_qa_shopping_intent_consent()->>'until' is null;
end $$;
reset role;

set local role service_role;
do $$
declare
  owner uuid := md5('A')::uuid;
  trace uuid := md5('first')::uuid;
  output jsonb := '{"longTerm":"denim","recentIntent":null,"preferredFit":"regular","evidence":["L1","F1"],"abstain":true}';
begin
  assert public.fitmatch_qa_shopping_intent_request(owner,repeat('a',64),trace,false)
    = '{"status":"unavailable"}'::jsonb, 'Revoked consent accessed result';
  assert not public.fitmatch_qa_shopping_intent_publish(owner,trace,output), 'Revoked consent accepted late result';
end $$;
reset role;

set local role authenticated;
do $$ begin
  perform public.fitmatch_qa_grant_shopping_intent('qa_personal_style_v1');
end $$;
reset role;

set local role service_role;
do $$ begin
  assert public.fitmatch_qa_shopping_intent_request(md5('A')::uuid,repeat('a',64),md5('second')::uuid,true)->>'status'
    = 'unavailable', 'Reauthorization bypassed daily budget';
end $$;
reset role;

update fitmatch_vnext.ai_shopping_intent_consent set reviewed_until = clock_timestamp() - interval '1 second'
  where owner_id = md5('A')::uuid;
set local role authenticated;
do $$ begin
  assert public.fitmatch_qa_shopping_intent_consent()->>'until' is null;
end $$;
reset role;
set local role service_role;
do $$ begin
  assert public.fitmatch_qa_shopping_intent_request(md5('A')::uuid,repeat('a',64),md5('first')::uuid,false)
    = '{"status":"unavailable"}'::jsonb;
end $$;
rollback;
\echo PASS QA personal style consent requires current policy, owner, scope, age, and authoritative daily budget
