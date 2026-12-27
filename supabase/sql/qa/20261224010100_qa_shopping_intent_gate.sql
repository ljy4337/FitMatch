-- QA only. Operators must record documented, time-limited QA test consent
-- after review. This migration grants no consent and makes no provider calls.
begin;
do $$ begin
  if to_regprocedure('public.fitmatch_qa_advice_claim(text,text,uuid,boolean)') is null then
    raise exception 'FitMatch QA request gate prerequisite missing';
  end if;
end $$;

create table fitmatch_vnext.ai_shopping_intent_consent (
  owner_id uuid primary key references auth.users on delete cascade,
  reviewed_until timestamptz not null
);
create table fitmatch_vnext.ai_shopping_intent_budget (
  owner_id uuid primary key references auth.users on delete cascade,
  last_attempt timestamptz not null,
  trace_id uuid not null,
  fingerprint text,
  result jsonb
);
alter table fitmatch_vnext.ai_shopping_intent_consent enable row level security;
alter table fitmatch_vnext.ai_shopping_intent_budget enable row level security;
revoke all on fitmatch_vnext.ai_shopping_intent_consent,fitmatch_vnext.ai_shopping_intent_budget
  from public,anon,authenticated,service_role;

create function public.fitmatch_qa_shopping_intent_request(
  p_user_id uuid,p_fingerprint text,p_trace_id uuid,p_claim boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  ts timestamptz;
  previous fitmatch_vnext.ai_shopping_intent_budget%rowtype;
begin
  if p_user_id is null or p_trace_id is null or p_claim is null
    or p_fingerprint is null or p_fingerprint !~ '^[0-9a-f]{64}$'
  then raise exception 'Invalid shopping intent input'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,830252));
  ts := clock_timestamp();
  if not exists (select from fitmatch_vnext.ai_shopping_intent_consent
    where owner_id=p_user_id and reviewed_until>ts) then
    update fitmatch_vnext.ai_shopping_intent_budget set result=null,fingerprint=null where owner_id=p_user_id;
    return jsonb_build_object('status','unavailable');
  end if;
  select * into previous from fitmatch_vnext.ai_shopping_intent_budget where owner_id=p_user_id;
  if found and previous.last_attempt+interval '24 hours' > ts then
    if not p_claim and previous.fingerprint=p_fingerprint and previous.result is not null then
      return jsonb_build_object('status','cached','result',previous.result);
    end if;
    return jsonb_build_object('status','unavailable');
  end if;
  if p_claim then
    insert into fitmatch_vnext.ai_shopping_intent_budget values (p_user_id,ts,p_trace_id,p_fingerprint,null)
    on conflict (owner_id) do update set last_attempt=excluded.last_attempt,trace_id=excluded.trace_id,
      fingerprint=excluded.fingerprint,result=null;
  elsif previous.result is not null then
    update fitmatch_vnext.ai_shopping_intent_budget set result=null,fingerprint=null where owner_id=p_user_id;
  end if;
  return jsonb_build_object('status','ready');
end $$;

create function public.fitmatch_qa_shopping_intent_publish(p_user_id uuid,p_trace_id uuid,p_result jsonb)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,830252));
  if not exists(select from fitmatch_vnext.ai_shopping_intent_consent
     where owner_id=p_user_id and reviewed_until>clock_timestamp()) then return false; end if;
  -- The Edge validates the per-input evidence and enums before publishing.
  if p_result is null or octet_length(p_result::text)>512
    or jsonb_typeof(p_result)<>'object' or not (p_result ?& array['longTerm','recentIntent','evidence','abstain'])
    or (p_result - array['longTerm','recentIntent','evidence','abstain'])<>'{}'::jsonb
    then raise exception 'Invalid shopping intent output'; end if;
  update fitmatch_vnext.ai_shopping_intent_budget set result=p_result
    where owner_id=p_user_id and trace_id=p_trace_id and fingerprint is not null
      and last_attempt+interval '24 hours'>clock_timestamp() and result is null;
  return found;
end $$;

create function public.fitmatch_qa_revoke_shopping_intent()
returns void language plpgsql security definer set search_path='' as $$
declare owner uuid := auth.uid();
begin
  if owner is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,true)
    then raise insufficient_privilege; end if;
  perform pg_advisory_xact_lock(hashtextextended(owner::text,830252));
  delete from fitmatch_vnext.ai_shopping_intent_consent where owner_id=owner;
  -- Retain the timestamp alone for the remaining daily request budget.
  update fitmatch_vnext.ai_shopping_intent_budget set result=null,fingerprint=null where owner_id=owner;
end $$;

revoke all on function public.fitmatch_qa_shopping_intent_request(uuid,text,uuid,boolean),
  public.fitmatch_qa_shopping_intent_publish(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.fitmatch_qa_shopping_intent_request(uuid,text,uuid,boolean),
  public.fitmatch_qa_shopping_intent_publish(uuid,uuid,jsonb) to service_role;
revoke all on function public.fitmatch_qa_revoke_shopping_intent() from public,anon,service_role;
grant execute on function public.fitmatch_qa_revoke_shopping_intent() to authenticated;

-- v2 remains QA 20–21's closed action enum. v1 already filters garment_context.
alter table fitmatch_vnext.ai_advice_daily drop constraint ai_advice_daily_action_check,
  add constraint ai_advice_daily_action_check check (
    action in ('compare','recommend','catalog_style','diagnostic_probe','garment_context','shopping_intent_v1')
  );
alter function public.fitmatch_qa_ai_usage_v2() rename to fitmatch_qa_ai_usage_v3;
create function public.fitmatch_qa_ai_usage_v2()
returns jsonb language sql stable security invoker set search_path='' as $$
  select coalesce(jsonb_agg(item),'[]'::jsonb)
  from jsonb_array_elements(public.fitmatch_qa_ai_usage_v3()) item
  where item->>'action'<>'shopping_intent_v1'
$$;
revoke all on function public.fitmatch_qa_ai_usage_v2() from public,anon,service_role;
grant execute on function public.fitmatch_qa_ai_usage_v2() to authenticated;
commit;
