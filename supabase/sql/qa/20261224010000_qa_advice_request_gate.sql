-- QA only. This additive migration is deliberately outside the promotion directory.
begin;
do $$ begin
  if to_regclass('fitmatch_vnext.ai_advice_daily') is null or
     to_regprocedure('public.fitmatch_qa_ai_usage_v2()') is null then
    raise exception 'FitMatch QA diagnostic prerequisites missing';
  end if;
end $$;

create table fitmatch_vnext.ai_advice_hold (
  scope text primary key,
  kind text not null check (kind in (
    'rate_limit','quota','credit_balance','organization_budget','project_budget','key_budget','unknown_429'
  )),
  next_at timestamptz not null,
  probe_lease uuid,
  probe_until timestamptz
);

-- No raw requests, account attributes, auth tokens or provider errors.
-- Hashes are scoped to this QA project and expire with a short lease.
create table fitmatch_vnext.ai_advice_lease (
  scope text not null,
  work text not null,
  lease uuid not null,
  deadline timestamptz not null,
  primary key (scope,work)
);
create index on fitmatch_vnext.ai_advice_lease(deadline);
alter table fitmatch_vnext.ai_advice_hold enable row level security;
alter table fitmatch_vnext.ai_advice_lease enable row level security;
revoke all on fitmatch_vnext.ai_advice_hold,fitmatch_vnext.ai_advice_lease from public,anon,authenticated,service_role;

create function public.fitmatch_qa_advice_claim(p_scope text,p_work text,p_lease uuid,p_recheck boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  ts timestamptz;
  hold fitmatch_vnext.ai_advice_hold%rowtype;
  leased uuid;
begin
  if p_scope is null or p_scope !~ '^[0-9a-f]{64}$'
     or p_work is null or p_work !~ '^[0-9a-f]{64}$'
     or p_lease is null or p_recheck is null then raise exception 'Invalid advice claim'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_scope,830251));
  ts := clock_timestamp();
  select * into hold from fitmatch_vnext.ai_advice_hold where scope=p_scope;
  if found and hold.next_at > ts then
    if hold.kind in ('rate_limit','unknown_429') or not p_recheck or hold.probe_until > ts then
      return jsonb_build_object('kind',hold.kind,'delay',
        case when isfinite(hold.next_at)
          then ceil(extract(epoch from hold.next_at-ts))::integer end);
    end if;
    -- One manual billing recovery probe can run across Edge instances.
    update fitmatch_vnext.ai_advice_hold
      set probe_lease=p_lease,probe_until=ts+interval '2 minutes' where scope=p_scope;
  end if;
  delete from fitmatch_vnext.ai_advice_lease where deadline <= ts;
  insert into fitmatch_vnext.ai_advice_lease as current_lease values
    (p_scope,p_work,p_lease,ts+interval '2 minutes')
  on conflict (scope,work) do nothing
  returning current_lease.lease into leased;
  if leased is null then
    update fitmatch_vnext.ai_advice_hold
      set probe_lease=null,probe_until=null where scope=p_scope and probe_lease=p_lease;
    return jsonb_build_object('kind','duplicate');
  end if;
  return jsonb_build_object('kind','granted');
end $$;

create function public.fitmatch_qa_advice_finish(
  p_scope text,p_work text,p_lease uuid,p_kind text,p_delay integer,p_success boolean
) returns void language plpgsql security definer set search_path='' as $$
declare
  ts timestamptz;
  deadline timestamptz;
begin
  if p_scope is null or p_scope !~ '^[0-9a-f]{64}$'
     or p_work is null or p_work !~ '^[0-9a-f]{64}$'
     or p_lease is null or p_success is null
     or p_delay is not null and (p_kind is null or p_kind not in ('rate_limit','unknown_429')
       or p_delay < 0 or p_delay > 31622400)
     then raise exception 'Invalid advice outcome'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_scope,830251));
  ts := clock_timestamp();
  delete from fitmatch_vnext.ai_advice_lease
    where scope=p_scope and work=p_work and lease=p_lease;
  if not found then return; end if;
  if p_kind is not null then
    deadline := case when p_delay is null then 'infinity'::timestamptz
      else ts+make_interval(secs=>p_delay) end;
    insert into fitmatch_vnext.ai_advice_hold as hold values (p_scope,p_kind,deadline,null,null)
    on conflict (scope) do update set kind=excluded.kind,next_at=excluded.next_at,
      probe_lease=null,probe_until=null
      where hold.next_at <= excluded.next_at or hold.probe_lease=p_lease;
  elsif p_success then
    delete from fitmatch_vnext.ai_advice_hold where scope=p_scope and probe_lease=p_lease;
  else
    update fitmatch_vnext.ai_advice_hold set probe_lease=null,probe_until=null
      where scope=p_scope and probe_lease=p_lease;
  end if;
end $$;

revoke all on function public.fitmatch_qa_advice_claim(text,text,uuid,boolean),
  public.fitmatch_qa_advice_finish(text,text,uuid,text,integer,boolean) from public,anon,authenticated;
grant execute on function public.fitmatch_qa_advice_claim(text,text,uuid,boolean),
  public.fitmatch_qa_advice_finish(text,text,uuid,text,integer,boolean) to service_role;

-- A coalesced success is a skipped external attempt. Existing QA 19–21 readers
-- keep the same fields and allowed actions. Missing billed usage stays incomplete.
create or replace function public.fitmatch_qa_record_ai_usage(p_user_id uuid,p_action text,p_meta jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare
  attempted boolean := (p_meta->>'provider_attempted')::boolean;
  ok boolean := (p_meta->>'outcome')='success';
  hit boolean := (p_meta->>'cache')='hit';
  coalesced boolean := coalesce((p_meta->>'coalesced')::boolean,false);
  mock boolean := coalesce((p_meta->>'mock')::boolean,false);
  tin bigint := (p_meta->>'input_tokens')::bigint;
  tout bigint := (p_meta->>'output_tokens')::bigint;
begin
  if attempted is null or ok is null or hit is null or p_meta->>'outcome' not in ('success','failure')
     or (hit and (attempted or not ok or coalesced or mock))
     or (attempted and (coalesced or mock)) or (coalesced and mock)
     or (ok and not attempted and not hit and not coalesced and not mock)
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
