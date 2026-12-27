-- QA only. Installs the self-service consent format without granting consent.
begin;

alter table fitmatch_vnext.ai_shopping_intent_consent add column version text
  check (version = 'qa_personal_style_v1');

create function public.fitmatch_qa_shopping_intent_consent()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  owner uuid := auth.uid();
  expiry timestamptz;
begin
  if owner is null or (auth.jwt()->>'is_anonymous') is distinct from 'false'
    then raise insufficient_privilege; end if;
  select reviewed_until into expiry from fitmatch_vnext.ai_shopping_intent_consent
    where owner_id = owner and version = 'qa_personal_style_v1'
      and reviewed_until > statement_timestamp();
  return jsonb_build_object('version', 'qa_personal_style_v1', 'until', expiry);
end $$;

create function public.fitmatch_qa_grant_shopping_intent(p_version text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  owner uuid := auth.uid();
  expiry timestamptz;
begin
  if owner is null or (auth.jwt()->>'is_anonymous') is distinct from 'false'
    then raise insufficient_privilege; end if;
  if p_version is distinct from 'qa_personal_style_v1'
    then raise invalid_parameter_value; end if;
  perform pg_advisory_xact_lock(hashtextextended(owner::text,830252));
  expiry := clock_timestamp() + interval '30 days';
  if not exists(select from fitmatch_vnext.ai_shopping_intent_consent
      where owner_id = owner and version = p_version and reviewed_until > clock_timestamp()) then
    update fitmatch_vnext.ai_shopping_intent_budget
      set result = null, fingerprint = null where owner_id = owner;
  end if;
  insert into fitmatch_vnext.ai_shopping_intent_consent (owner_id, reviewed_until, version)
    values (owner, expiry, p_version)
    on conflict (owner_id) do update set reviewed_until = excluded.reviewed_until, version = excluded.version;
  return jsonb_build_object('version', p_version, 'until', expiry);
end $$;

revoke all on function public.fitmatch_qa_shopping_intent_consent(),
  public.fitmatch_qa_grant_shopping_intent(text) from public,anon,service_role;
grant execute on function public.fitmatch_qa_shopping_intent_consent(),
  public.fitmatch_qa_grant_shopping_intent(text) to authenticated;

create or replace function public.fitmatch_qa_shopping_intent_request(
  p_user_id uuid,p_fingerprint text,p_trace_id uuid,p_claim boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  ts timestamptz;
  previous fitmatch_vnext.ai_shopping_intent_budget%rowtype;
  consent_until timestamptz;
  next_attempt timestamptz;
begin
  if p_user_id is null or p_trace_id is null or p_claim is null
    or p_fingerprint is null or p_fingerprint !~ '^[0-9a-f]{64}$'
  then raise exception 'Invalid shopping intent input'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,830252));
  ts := clock_timestamp();
  select reviewed_until into consent_until from fitmatch_vnext.ai_shopping_intent_consent
    where owner_id = p_user_id and version = 'qa_personal_style_v1' and reviewed_until > ts;
  if not found then
    update fitmatch_vnext.ai_shopping_intent_budget
      set result = null, fingerprint = null where owner_id = p_user_id;
    return jsonb_build_object('status', 'unavailable');
  end if;
  select * into previous from fitmatch_vnext.ai_shopping_intent_budget where owner_id = p_user_id;
  if found and previous.last_attempt + interval '24 hours' > ts then
    next_attempt := previous.last_attempt + interval '24 hours';
    if not p_claim and previous.fingerprint = p_fingerprint and previous.result is not null then
      return jsonb_build_object('status', 'cached', 'result', previous.result,
        'validUntil', least(next_attempt, consent_until));
    end if;
    return jsonb_build_object('status', 'unavailable', 'validUntil', next_attempt);
  end if;
  if p_claim then
    insert into fitmatch_vnext.ai_shopping_intent_budget values (p_user_id,ts,p_trace_id,p_fingerprint,null)
    on conflict (owner_id) do update set last_attempt=excluded.last_attempt,trace_id=excluded.trace_id,
      fingerprint=excluded.fingerprint,result=null;
  elsif previous.result is not null then
    update fitmatch_vnext.ai_shopping_intent_budget set result=null,fingerprint=null where owner_id=p_user_id;
  end if;
  return jsonb_build_object('status', 'ready', 'validUntil',
    case when p_claim then least(ts + interval '24 hours', consent_until) end);
end $$;

create or replace function public.fitmatch_qa_shopping_intent_publish(p_user_id uuid,p_trace_id uuid,p_result jsonb)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,830252));
  if not exists(select from fitmatch_vnext.ai_shopping_intent_consent
     where owner_id = p_user_id and version = 'qa_personal_style_v1' and reviewed_until > clock_timestamp()) then return false; end if;
  -- The Edge validates the per-input evidence and enums before publishing.
  if p_result is null or octet_length(p_result::text)>512
    or jsonb_typeof(p_result)<>'object' or not (p_result ?& array['longTerm','recentIntent','evidence','abstain'])
    or (p_result - array['longTerm','recentIntent','evidence','abstain','preferredFit']) <> '{}'::jsonb
    or (p_result ? 'preferredFit' and not (p_result->'preferredFit' = 'null'::jsonb or
      p_result->>'preferredFit' in ('slim','regular','semi_over','over')))
    then raise exception 'Invalid shopping intent output'; end if;
  update fitmatch_vnext.ai_shopping_intent_budget set result=p_result
    where owner_id=p_user_id and trace_id=p_trace_id and fingerprint is not null
      and last_attempt+interval '24 hours'>clock_timestamp() and result is null;
  return found;
end $$;

commit;
