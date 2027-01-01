-- Additive. Old clients keep their original contracts. The Edge alone stages
-- decisions. A caller can acknowledge an exact snapshot, never upload a verdict.
create table fitmatch_vnext.fit_consent_v2 (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  grant_id uuid, changed_at timestamptz not null default clock_timestamp()
);
create table fitmatch_vnext.fit_budget_v2 (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false,
  user_daily integer not null check(user_daily>=0),
  monthly_calls integer not null check(monthly_calls>=0),
  monthly_tokens bigint not null check(monthly_tokens>=0)
);
-- Inactive until explicit test or production configuration.
insert into fitmatch_vnext.fit_budget_v2(enabled,user_daily,monthly_calls,monthly_tokens) values(false,0,0,0);
create table fitmatch_vnext.fit_calls_v2 (
  owner_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  work text not null check(length(work)=64),
  grant_id uuid not null, trace_id uuid not null unique,
  created_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz, outcome text, token_debit integer not null check(token_debit>0),
  model_result jsonb,
  primary key(owner_id,request_id)
);
create index fit_calls_work_v2 on fitmatch_vnext.fit_calls_v2(owner_id,work,created_at desc);
create index fit_calls_time_v2 on fitmatch_vnext.fit_calls_v2(created_at);
create table fitmatch_vnext.fit_results_v2 (
  owner_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null, product_id uuid not null, variant_id uuid not null,
  grant_id uuid, input_version text not null check(length(input_version)=64),
  snapshot jsonb not null,
  staged_at timestamptz not null default clock_timestamp(),
  saved_at timestamptz, hidden_at timestamptz,
  primary key(owner_id,request_id),
  check ((snapshot->>'schemaVersion'='fit_decision_v2'
    and (snapshot->>'ownerId')::uuid=owner_id and (snapshot->>'requestId')::uuid=request_id
    and (snapshot->>'productId')::uuid=product_id and (snapshot->>'variantId')::uuid=variant_id
    and snapshot->>'inputVersion'=input_version
    and jsonb_array_length(snapshot->'sizes')>0
    and ((snapshot->>'origin'='ai' and grant_id is not null and snapshot->>'state'='ready'
          and snapshot#>>'{decision,schemaVersion}'='fit_decision_v2'
          and snapshot#>>'{decision,verdict}' in ('recommend','conditional','tryOn','hold','insufficientEvidence'))
       or (snapshot->>'origin'='measurementsOnly' and snapshot->>'state' in ('consentRequired','unavailable')
          and snapshot->'decision'='null'::jsonb))) is true)
);
create index fit_results_history_v2 on fitmatch_vnext.fit_results_v2(owner_id,saved_at desc,request_id)
  where saved_at is not null and hidden_at is null;
create table fitmatch_vnext.fit_direct_links_v2 (
  owner_id uuid not null, request_id uuid not null, direct_id uuid not null,
  primary key(owner_id,direct_id),
  foreign key(owner_id,request_id) references fitmatch_vnext.fit_results_v2(owner_id,request_id) on delete cascade
);
create index fit_direct_by_request_v2 on fitmatch_vnext.fit_direct_links_v2(owner_id,request_id);
alter table fitmatch_vnext.fit_consent_v2 enable row level security;
alter table fitmatch_vnext.fit_budget_v2 enable row level security;
alter table fitmatch_vnext.fit_calls_v2 enable row level security;
alter table fitmatch_vnext.fit_results_v2 enable row level security;
alter table fitmatch_vnext.fit_direct_links_v2 enable row level security;
revoke all on fitmatch_vnext.fit_consent_v2,fitmatch_vnext.fit_budget_v2,fitmatch_vnext.fit_calls_v2,
  fitmatch_vnext.fit_results_v2,fitmatch_vnext.fit_direct_links_v2 from public,anon,authenticated,service_role;

create function fitmatch_vnext.fit_immutable_v2() returns trigger language plpgsql set search_path='' as $$
begin
  if (to_jsonb(new)-'saved_at'-'hidden_at') is distinct from (to_jsonb(old)-'saved_at'-'hidden_at')
    or old.saved_at is not null and new.saved_at is distinct from old.saved_at
    or old.hidden_at is not null and new.hidden_at is distinct from old.hidden_at then
    raise exception 'immutable analysis';
  end if;
  return new;
end $$;
create trigger immutable_fit_v2 before update on fitmatch_vnext.fit_results_v2
  for each row execute function fitmatch_vnext.fit_immutable_v2();

create function fitmatch_vnext.fit_caller_v2() returns uuid language plpgsql stable set search_path='' as $$
begin
  if auth.uid() is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then
    raise exception 'not authorized' using errcode='42501';
  end if;
  return auth.uid();
end $$;

create function fitmatch_vnext.fit_consent_change_v2(p_on boolean) returns uuid
language plpgsql security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2(); receipt uuid;
begin
  insert into fitmatch_vnext.fit_consent_v2 as g(owner_id,grant_id)
    values(u,case when p_on then gen_random_uuid() end)
    on conflict(owner_id) do update set grant_id=case when p_on then coalesce(g.grant_id,excluded.grant_id) end,
      changed_at=clock_timestamp() returning grant_id into receipt;
  return receipt;
end $$;

-- The consent prompt is shown only when the service is configured.
create function public.fitmatch_fit_enabled_v2() returns boolean
language sql stable security definer set search_path='' as $$
  select enabled and user_daily>0 and monthly_calls>0 and monthly_tokens>0
  from fitmatch_vnext.fit_budget_v2 where singleton
$$;
revoke all on function public.fitmatch_fit_enabled_v2() from public,anon,authenticated;
grant execute on function public.fitmatch_fit_enabled_v2() to service_role;

-- Called only by Edge with the owner validated through Auth. A single locked
-- budget row serializes short claims, never provider network waits.
create function public.fitmatch_fit_claim_v2(p_owner uuid,p_request uuid,p_grant uuid,p_work text,
  p_trace uuid,p_tokens integer,p_fresh boolean default false,p_joining boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  config fitmatch_vnext.fit_budget_v2%rowtype;
  prior fitmatch_vnext.fit_calls_v2%rowtype;
  month_start timestamptz:=date_trunc('month',now(),'UTC');
  day_start timestamptz:=date_trunc('day',now(),'UTC');
begin
  select * into strict config from fitmatch_vnext.fit_budget_v2 where singleton for update;
  if not config.enabled then return '{"kind":"disabled"}'; end if;
  perform 1 from fitmatch_vnext.fit_consent_v2 where owner_id=p_owner and grant_id=p_grant for share;
  if not found then return '{"kind":"consentRequired"}'; end if;
  if p_tokens is null or p_tokens not between 1 and 500000 or length(p_work)<>64 then raise exception 'invalid claim'; end if;
  select * into prior from fitmatch_vnext.fit_calls_v2 where owner_id=p_owner and request_id=p_request;
  if found then
    if prior.work<>p_work or prior.grant_id<>p_grant then return '{"kind":"stale"}'; end if;
    if prior.model_result is not null then return jsonb_build_object('kind','cached','value',prior.model_result,'trace',prior.trace_id); end if;
    if prior.finished_at is not null or prior.created_at<clock_timestamp()-interval '40 seconds'
      then return '{"kind":"duplicate"}'; end if;
    return '{"kind":"pending"}';
  end if;
  select * into prior from fitmatch_vnext.fit_calls_v2
   where owner_id=p_owner and work=p_work and grant_id=p_grant and created_at>clock_timestamp()-interval '24 hours'
   order by created_at desc limit 1;
  if found then
    if prior.finished_at is null and prior.created_at>clock_timestamp()-interval '40 seconds'
      then return '{"kind":"pending"}'; end if;
    if prior.model_result is not null and not p_fresh
      then return jsonb_build_object('kind','cached','value',prior.model_result,'trace',prior.trace_id); end if;
  end if;
  -- Polling a failed or expired leader must never trigger another paid call.
  if p_joining or exists(select 1 from fitmatch_vnext.fit_results_v2 where owner_id=p_owner and request_id=p_request)
    then return '{"kind":"duplicate"}'; end if;
  if (select count(*) from fitmatch_vnext.fit_calls_v2 where owner_id=p_owner and created_at>=day_start)>=config.user_daily
    or (select count(*)>=config.monthly_calls or coalesce(sum(token_debit),0)+p_tokens>config.monthly_tokens
          from fitmatch_vnext.fit_calls_v2 where created_at>=month_start) then return '{"kind":"quota"}'; end if;
  insert into fitmatch_vnext.fit_calls_v2(owner_id,request_id,grant_id,work,trace_id,token_debit)
    values(p_owner,p_request,p_grant,p_work,p_trace,p_tokens);
  return '{"kind":"granted"}';
end $$;
create function public.fitmatch_fit_finish_v2(p_owner uuid,p_trace uuid,p_outcome text,p_result jsonb,p_tokens integer)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  update fitmatch_vnext.fit_calls_v2 c set finished_at=clock_timestamp(),
    outcome=left(p_outcome,32),token_debit=case when p_tokens>0 then p_tokens else c.token_debit end,
    model_result=case when p_outcome='ready' and exists(select 1 from fitmatch_vnext.fit_consent_v2 g
      where g.owner_id=c.owner_id and g.grant_id=c.grant_id) then p_result end
  where c.owner_id=p_owner and c.trace_id=p_trace and c.finished_at is null;
  return found;
end $$;
create function public.fitmatch_fit_stage_v2(p_owner uuid,p_grant uuid,p_snapshot jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  r uuid:=(p_snapshot->>'requestId')::uuid;
  existing fitmatch_vnext.fit_results_v2%rowtype;
begin
  if p_snapshot->>'origin'='ai' then
    perform 1 from fitmatch_vnext.fit_budget_v2 where enabled for share;
    if not found then return null; end if;
    perform 1 from fitmatch_vnext.fit_consent_v2 where owner_id=p_owner and grant_id=p_grant for share;
    if not found then return null; end if;
  end if;
  insert into fitmatch_vnext.fit_results_v2(owner_id,request_id,product_id,variant_id,input_version,grant_id,snapshot)
    values(p_owner,r,(p_snapshot->>'productId')::uuid,(p_snapshot->>'variantId')::uuid,
      p_snapshot->>'inputVersion',p_grant,p_snapshot) on conflict do nothing;
  select * into strict existing from fitmatch_vnext.fit_results_v2 where owner_id=p_owner and request_id=r;
  if existing.input_version is distinct from p_snapshot->>'inputVersion' or existing.hidden_at is not null
     or existing.grant_id is distinct from p_grant or existing.snapshot->'decision' is distinct from p_snapshot->'decision'
     or existing.snapshot->>'origin' is distinct from p_snapshot->>'origin' then return null; end if;
  return existing.snapshot;
end $$;

-- Results become visible only after the originating screen accepts them. Repeat
-- acknowledgements do not read today's Closet or create a second history item.
create function fitmatch_vnext.fit_save_v2(p_request_id uuid,p_input_version text)
returns boolean language plpgsql security definer set search_path='' as $$
declare
  u uuid:=fitmatch_vnext.fit_caller_v2();
  r fitmatch_vnext.fit_results_v2%rowtype;
  current_input jsonb;
begin
  select * into r from fitmatch_vnext.fit_results_v2
    where owner_id=u and request_id=p_request_id and hidden_at is null for update;
  if not found or r.input_version is distinct from p_input_version then return false; end if;
  if r.saved_at is not null then return true; end if;
  if r.staged_at<clock_timestamp()-interval '10 minutes' then return false; end if;
  if r.snapshot->>'origin'='ai' then
    perform 1 from fitmatch_vnext.fit_budget_v2 where enabled for share;
    if not found then return false; end if;
    perform 1 from fitmatch_vnext.fit_consent_v2 where owner_id=u and grant_id=r.grant_id for share;
    if not found then return false; end if;
  end if;
  current_input:=public.fitmatch_fit_evidence_v2(r.request_id,r.product_id,r.variant_id,r.snapshot->>'requestedGroup');
  if current_input->>'input_version' is distinct from r.input_version
    or (current_input->>'owner_id')::uuid is distinct from u then return false; end if;
  update fitmatch_vnext.fit_results_v2 set saved_at=clock_timestamp()
    where owner_id=u and request_id=p_request_id;
  return found;
end $$;
create function fitmatch_vnext.fit_history_v2(p_offset integer)
returns jsonb language sql stable security definer set search_path='' as $$
  with page as (
    select * from fitmatch_vnext.fit_results_v2
    where owner_id=fitmatch_vnext.fit_caller_v2() and saved_at is not null and hidden_at is null
    order by saved_at desc,request_id limit 40 offset greatest(0,p_offset)
  )
  select coalesce(jsonb_agg(snapshot || jsonb_build_object('directRecordIds',
    coalesce((select jsonb_agg(d.direct_id order by d.direct_id)
      from fitmatch_vnext.fit_direct_links_v2 d
      where d.owner_id=r.owner_id and d.request_id=r.request_id),'[]'::jsonb))
    order by r.saved_at desc,r.request_id),'[]'::jsonb) from page r
$$;
create function fitmatch_vnext.fit_hide_v2(p_request_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2();
begin
  update fitmatch_vnext.fit_results_v2 set hidden_at=coalesce(hidden_at,clock_timestamp())
    where owner_id=u and request_id=p_request_id and saved_at is not null;
  if found then return p_request_id; end if;
  return null;
end $$;
create function fitmatch_vnext.fit_link_direct_v2(p_request_id uuid,p_direct_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2();
begin
  -- The specific direct comparison is selected after the analysis. Never infer
  -- an association by URL, display name, size, or nearest historical date.
  insert into fitmatch_vnext.fit_direct_links_v2(owner_id,request_id,direct_id)
  select u,r.request_id,c.client_comparison_id from fitmatch_vnext.fit_results_v2 r
    join fitmatch_vnext.comparisons c on c.user_id=r.owner_id and c.target_product_id=r.product_id
      and c.target_variant_id=r.variant_id and c.client_comparison_id=p_direct_id
      and c.result_status='COMPLETED' and c.deleted_at is null and c.created_at>=r.staged_at
    where r.owner_id=u and r.request_id=p_request_id and r.saved_at is not null and r.hidden_at is null
    on conflict do nothing;
  return exists(select 1 from fitmatch_vnext.fit_direct_links_v2
    where owner_id=u and request_id=p_request_id and direct_id=p_direct_id);
end $$;
create function public.fitmatch_fit_grant_v2() returns uuid language sql security invoker set search_path='' as $$
  select fitmatch_vnext.fit_consent_change_v2(true)
$$;
create function public.fitmatch_fit_revoke_v2() returns boolean language sql security invoker set search_path='' as $$
  select fitmatch_vnext.fit_consent_change_v2(false) is null
$$;
create function public.fitmatch_fit_save_v2(p_request_id uuid,p_input_version text)
returns boolean language sql security invoker set search_path='' as $$
  select fitmatch_vnext.fit_save_v2(p_request_id,p_input_version)
$$;
create function public.fitmatch_fit_history_v2(p_offset integer default 0)
returns jsonb language sql stable security invoker set search_path='' as $$
  select fitmatch_vnext.fit_history_v2(p_offset)
$$;
create function public.fitmatch_fit_hide_v2(p_request_id uuid)
returns uuid language sql security invoker set search_path='' as $$
  select fitmatch_vnext.fit_hide_v2(p_request_id)
$$;
create function public.fitmatch_fit_link_direct_v2(p_request_id uuid,p_direct_id uuid)
returns boolean language sql security invoker set search_path='' as $$
  select fitmatch_vnext.fit_link_direct_v2(p_request_id,p_direct_id)
$$;
revoke all on function fitmatch_vnext.fit_immutable_v2(),fitmatch_vnext.fit_caller_v2(),
  public.fitmatch_fit_claim_v2(uuid,uuid,uuid,text,uuid,integer,boolean,boolean),
  public.fitmatch_fit_finish_v2(uuid,uuid,text,jsonb,integer),
  public.fitmatch_fit_stage_v2(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.fitmatch_fit_claim_v2(uuid,uuid,uuid,text,uuid,integer,boolean,boolean),
  public.fitmatch_fit_finish_v2(uuid,uuid,text,jsonb,integer),
  public.fitmatch_fit_stage_v2(uuid,uuid,jsonb) to service_role;
revoke all on function fitmatch_vnext.fit_consent_change_v2(boolean),
  fitmatch_vnext.fit_save_v2(uuid,text),fitmatch_vnext.fit_history_v2(integer),
  fitmatch_vnext.fit_hide_v2(uuid),fitmatch_vnext.fit_link_direct_v2(uuid,uuid),
  public.fitmatch_fit_grant_v2(),public.fitmatch_fit_revoke_v2(),
  public.fitmatch_fit_save_v2(uuid,text),public.fitmatch_fit_history_v2(integer),
  public.fitmatch_fit_hide_v2(uuid),public.fitmatch_fit_link_direct_v2(uuid,uuid)
  from public,anon,authenticated,service_role;
grant execute on function fitmatch_vnext.fit_consent_change_v2(boolean),
  fitmatch_vnext.fit_save_v2(uuid,text),fitmatch_vnext.fit_history_v2(integer),
  fitmatch_vnext.fit_hide_v2(uuid),fitmatch_vnext.fit_link_direct_v2(uuid,uuid),
  public.fitmatch_fit_grant_v2(),public.fitmatch_fit_revoke_v2(),
  public.fitmatch_fit_save_v2(uuid,text),public.fitmatch_fit_history_v2(integer),
  public.fitmatch_fit_hide_v2(uuid),public.fitmatch_fit_link_direct_v2(uuid,uuid) to authenticated;
notify pgrst,'reload schema';
