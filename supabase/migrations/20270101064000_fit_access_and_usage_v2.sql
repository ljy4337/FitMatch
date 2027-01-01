-- Default closed. Operator-created grants, never JWT user metadata or client flags.
create table fitmatch_vnext.fit_access_v2 (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  model text not null check(model ~ '^[a-z0-9._-]{1,80}$'),
  expires_at timestamptz not null,
  request_limit integer not null check(request_limit between 1 and 500000)
);
alter table fitmatch_vnext.fit_access_v2 enable row level security;
revoke all on fitmatch_vnext.fit_access_v2 from public,anon,authenticated,service_role;

alter table fitmatch_vnext.fit_calls_v2
  add column requested_model text,
  add column response_model text,
  add column attempted boolean,
  add column input_tokens integer,
  add column output_tokens integer,
  add column cached_input integer,
  add column cache_write_input integer,
  add column provider_ms integer,
  add column provider_http integer;

create function public.fitmatch_fit_allowed_v2(p_owner uuid,p_model text)
returns boolean language sql stable security definer set search_path='' as $$
  select public.fitmatch_fit_enabled_v2() and exists (
    select from fitmatch_vnext.fit_access_v2 a
    where a.owner_id=p_owner and a.model=p_model and a.expires_at>statement_timestamp())
$$;

-- Wrap the existing atomic claim, including its join/cache/consent behavior.
-- Direct access to the old service path would bypass the rollout filter.
revoke all on function public.fitmatch_fit_claim_v2(uuid,uuid,uuid,text,uuid,integer,boolean,boolean) from service_role;
create function public.fitmatch_fit_reserve_v2(p_owner uuid,p_request uuid,p_grant uuid,p_work text,
  p_trace uuid,p_tokens integer,p_fresh boolean,p_joining boolean,p_model text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cap integer; lease jsonb;
begin
  select request_limit into cap from fitmatch_vnext.fit_access_v2
    where owner_id=p_owner and model=p_model and expires_at>clock_timestamp() for share;
  if not found then return '{"kind":"disabled"}'; end if;
  if p_tokens > cap then return '{"kind":"tooLarge"}'; end if;
  lease := public.fitmatch_fit_claim_v2(p_owner,p_request,p_grant,p_work,p_trace,p_tokens,p_fresh,p_joining);
  if lease->>'kind'='granted' then
    update fitmatch_vnext.fit_calls_v2 set requested_model=p_model where owner_id=p_owner and trace_id=p_trace;
  end if;
  return lease;
end $$;

create function public.fitmatch_fit_settle_v2(p_owner uuid,p_trace uuid,p_outcome text,p_result jsonb,
 p_tokens integer,p_usage jsonb)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  if not public.fitmatch_fit_finish_v2(p_owner,p_trace,p_outcome,p_result,p_tokens) then return false; end if;
  update fitmatch_vnext.fit_calls_v2 set
    response_model=case when p_usage->>'model' ~ '^[a-zA-Z0-9._-]{1,96}$' then p_usage->>'model' end,
    attempted=(p_usage->>'attempted')::boolean,
    input_tokens=(p_usage->>'input')::integer,output_tokens=(p_usage->>'output')::integer,
    cached_input=(p_usage->>'cached')::integer,cache_write_input=(p_usage->>'writes')::integer,
    provider_ms=(p_usage->>'ms')::integer,provider_http=(p_usage->>'http')::integer
    where owner_id=p_owner and trace_id=p_trace;
  return found;
end $$;
revoke all on function public.fitmatch_fit_finish_v2(uuid,uuid,text,jsonb,integer) from service_role;
revoke all on function public.fitmatch_fit_allowed_v2(uuid,text),
 public.fitmatch_fit_reserve_v2(uuid,uuid,uuid,text,uuid,integer,boolean,boolean,text),
 public.fitmatch_fit_settle_v2(uuid,uuid,text,jsonb,integer,jsonb) from public,anon,authenticated;
grant execute on function public.fitmatch_fit_allowed_v2(uuid,text),
 public.fitmatch_fit_reserve_v2(uuid,uuid,uuid,text,uuid,integer,boolean,boolean,text),
 public.fitmatch_fit_settle_v2(uuid,uuid,text,jsonb,integer,jsonb) to service_role;
notify pgrst,'reload schema';
