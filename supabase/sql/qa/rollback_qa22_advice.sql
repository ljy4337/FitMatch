-- QA only, after reverting Edge to the saved v6 source and retiring v3 readers.
-- Prefer leaving the additive schema in place. Never remove active holds,
-- history, consent or budgets. Stop if there is any data to preserve.
begin;
lock table fitmatch_vnext.ai_advice_daily, fitmatch_vnext.ai_advice_hold,
 fitmatch_vnext.ai_advice_lease, fitmatch_vnext.ai_shopping_intent_consent,
 fitmatch_vnext.ai_shopping_intent_budget in access exclusive mode nowait;
do $$ begin
 if to_regprocedure('public.fitmatch_qa_ai_usage_v3()') is null
    or exists(select from fitmatch_vnext.ai_advice_daily where action='shopping_intent_v1')
    or exists(select from fitmatch_vnext.ai_advice_hold)
    or exists(select from fitmatch_vnext.ai_advice_lease)
    or exists(select from fitmatch_vnext.ai_shopping_intent_consent)
    or exists(select from fitmatch_vnext.ai_shopping_intent_budget)
 then raise exception 'Stop rollback. Keep QA22 schema and retained data.'; end if;
end $$;
drop function public.fitmatch_qa_ai_usage_v2();
alter function public.fitmatch_qa_ai_usage_v3() rename to fitmatch_qa_ai_usage_v2;
alter table fitmatch_vnext.ai_advice_daily drop constraint ai_advice_daily_action_check,
  add constraint ai_advice_daily_action_check check (
    action in ('compare','recommend','catalog_style','diagnostic_probe','garment_context'));
drop function public.fitmatch_qa_revoke_shopping_intent(),
 public.fitmatch_qa_shopping_intent_request(uuid,text,uuid,boolean),
 public.fitmatch_qa_shopping_intent_publish(uuid,uuid,jsonb),
 public.fitmatch_qa_advice_claim(text,text,uuid,boolean),
 public.fitmatch_qa_advice_finish(text,text,uuid,text,integer,boolean);
drop table fitmatch_vnext.ai_shopping_intent_consent, fitmatch_vnext.ai_shopping_intent_budget,
 fitmatch_vnext.ai_advice_hold, fitmatch_vnext.ai_advice_lease;
create or replace function public.fitmatch_qa_record_ai_usage(p_user_id uuid,p_action text,p_meta jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare
  attempted boolean := (p_meta->>'provider_attempted')::boolean;
  ok boolean := (p_meta->>'outcome')='success';
  hit boolean := (p_meta->>'cache')='hit';
  tin bigint := (p_meta->>'input_tokens')::bigint;
  tout bigint := (p_meta->>'output_tokens')::bigint;
begin
  if attempted is null or ok is null or hit is null or p_meta->>'outcome' not in ('success','failure')
     or (hit and (attempted or not ok)) or (ok and not attempted and not hit)
     or tin<0 or tout<0 then raise exception 'Invalid AI counters'; end if;
  insert into fitmatch_vnext.ai_advice_daily as d
  values (p_user_id,(now() at time zone 'Asia/Seoul')::date,p_action,
    attempted::int,(attempted and ok)::int,(attempted and not ok)::int,
    hit::int,(not attempted and not hit)::int,
    case when attempted then coalesce(tin,0) else 0 end,
    case when attempted then coalesce(tout,0) else 0 end,
    (attempted and (tin is null or tout is null))::int)
  on conflict (owner_id,day,action) do update set
    calls=d.calls+excluded.calls, successes=d.successes+excluded.successes,
    failures=d.failures+excluded.failures, hits=d.hits+excluded.hits,
    skipped=d.skipped+excluded.skipped, input_tokens=d.input_tokens+excluded.input_tokens,
    output_tokens=d.output_tokens+excluded.output_tokens, incomplete=d.incomplete+excluded.incomplete;
end $$;
commit;
