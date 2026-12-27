-- Read-only QA preflight/postflight. Select the FitMatch-QA project first.
-- Do not print user rows, configuration secrets, request fingerprints or usage.
with api(name, should_allow, fn) as (
  values
  ('usage_v1','authenticated',to_regprocedure('public.fitmatch_qa_ai_usage()')),
  ('usage_v2','authenticated',to_regprocedure('public.fitmatch_qa_ai_usage_v2()')),
  ('usage_v3','authenticated',to_regprocedure('public.fitmatch_qa_ai_usage_v3()')),
  ('usage_writer','service_role',to_regprocedure('public.fitmatch_qa_record_ai_usage(uuid,text,jsonb)')),
  ('lease_claim','service_role',to_regprocedure('public.fitmatch_qa_advice_claim(text,text,uuid,boolean)')),
  ('lease_finish','service_role',to_regprocedure('public.fitmatch_qa_advice_finish(text,text,uuid,text,integer,boolean)')),
  ('intent_claim','service_role',to_regprocedure('public.fitmatch_qa_shopping_intent_request(uuid,text,uuid,boolean)')),
  ('intent_publish','service_role',to_regprocedure('public.fitmatch_qa_shopping_intent_publish(uuid,uuid,jsonb)')),
  ('intent_revoke','authenticated',to_regprocedure('public.fitmatch_qa_revoke_shopping_intent()'))
), tables(name, oid) as (
  values
  ('advice_daily',to_regclass('fitmatch_vnext.ai_advice_daily')),
  ('provider_hold',to_regclass('fitmatch_vnext.ai_advice_hold')),
  ('provider_lease',to_regclass('fitmatch_vnext.ai_advice_lease')),
  ('intent_consent',to_regclass('fitmatch_vnext.ai_shopping_intent_consent')),
  ('intent_budget',to_regclass('fitmatch_vnext.ai_shopping_intent_budget'))
)
select 'function' as object_type,name,fn is not null as installed,
  coalesce(has_function_privilege(should_allow,fn,'execute'),false) as expected_grant,
  coalesce(has_function_privilege('anon',fn,'execute') or
    has_function_privilege(case when should_allow='service_role' then 'authenticated' else 'service_role' end,
      fn,'execute'),false) as unexpected_access
from api
union all
select 'table',t.name,t.oid is not null,coalesce(c.relrowsecurity,false),
  coalesce(has_table_privilege('anon',t.oid,'select,insert,update,delete') or
    has_table_privilege('authenticated',t.oid,'select,insert,update,delete') or
    has_table_privilege('service_role',t.oid,'select,insert,update,delete'),false)
from tables t left join pg_class c using (oid)
order by object_type,name;
