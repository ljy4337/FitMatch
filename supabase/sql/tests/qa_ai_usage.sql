-- Disposable PG17 harness only, following qa_retailer_comparison_20261223.sql.
\set ON_ERROR_STOP on
select current_database()='fitmatch_qa_regression' and inet_server_addr() is null as disposable \gset
\if :disposable
\else
  \quit 1
\endif
begin;
create table auth.users(id uuid primary key);
grant usage on schema fitmatch_vnext to authenticated;
create table public.fitmatch_ai_primary_requests(id uuid);
create table fitmatch_vnext.personal_size_history(id uuid);
create function auth.jwt() returns jsonb language sql stable as $$select jsonb_build_object('is_anonymous',current_setting('test.anonymous',true))$$;
\ir ../qa/20261223181000_qa_ai_diagnostics.sql
\ir ../qa/20261223220100_qa_garment_context.sql
insert into auth.users values(md5('A')::uuid),(md5('B')::uuid);
set local role service_role;
do $$ declare a uuid:=md5('A')::uuid; begin
perform public.fitmatch_qa_record_ai_usage(a,'garment_context','{"provider_attempted":true,"outcome":"success","cache":"none","input_tokens":5,"output_tokens":4}');
perform public.fitmatch_qa_record_ai_usage(a,'compare','{"provider_attempted":true,"outcome":"success","cache":"none","input_tokens":123,"output_tokens":45,"raw":"discard"}');
perform public.fitmatch_qa_record_ai_usage(a,'compare','{"provider_attempted":true,"outcome":"failure","cache":"none"}');
perform public.fitmatch_qa_record_ai_usage(a,'catalog_style','{"provider_attempted":false,"outcome":"success","cache":"hit"}');
perform public.fitmatch_qa_record_ai_usage(a,'catalog_style','{"provider_attempted":false,"outcome":"failure","cache":"none"}');
begin
perform public.fitmatch_qa_record_ai_usage(a,'invalid','{"provider_attempted":true,"outcome":"success","cache":"none"}');
raise exception 'invalid action'; exception when check_violation then null; end;
end $$;
reset role;
insert into fitmatch_vnext.ai_advice_daily values (md5('A')::uuid,'2001-01-01','compare',1,1,0,0,0,1,1,0);
set local role authenticated;
do $$ declare r jsonb; begin
assert not has_function_privilege('anon','public.fitmatch_qa_ai_usage()','execute');
assert not has_function_privilege('authenticated','public.fitmatch_qa_record_ai_usage(uuid,text,jsonb)','execute');
assert not has_table_privilege('authenticated','fitmatch_vnext.ai_advice_daily','select');
perform set_config('fitmatch.fixture_owner',md5('A')::uuid::text,true);
perform set_config('test.anonymous','true',true);
begin perform public.fitmatch_qa_ai_usage(); raise exception 'anonymous'; exception when insufficient_privilege then null; end;
perform set_config('test.anonymous','false',true);
assert not has_function_privilege('anon','public.fitmatch_qa_ai_usage_v2()','execute');
assert public.fitmatch_qa_ai_usage_v2()@>'[{"period":"today","action":"garment_context","calls":1,"successes":1,"input_tokens":5,"output_tokens":4}]';
r:=public.fitmatch_qa_ai_usage();
assert jsonb_array_length(r)=4 and r::text not like '%discard%' and r::text not like '%owner%';
assert r@>'[{"period":"month","action":"compare","calls":2,"successes":1,"failures":1,"input_tokens":123,"output_tokens":45,"incomplete":1},{"period":"today","action":"catalog_style","hits":1,"calls":0,"skipped":1}]';
perform set_config('fitmatch.fixture_owner',md5('B')::uuid::text,true);
assert public.fitmatch_qa_ai_usage()='[]'::jsonb and public.fitmatch_qa_ai_usage_v2()='[]'::jsonb;
end $$;
reset role;
delete from auth.users where id=md5('A')::uuid;
do $$ begin assert not exists(select from fitmatch_vnext.ai_advice_daily); end $$;
rollback;
\echo PASS QA metrics, grants, anonymous, incomplete usage, day/month, isolation and deletion
