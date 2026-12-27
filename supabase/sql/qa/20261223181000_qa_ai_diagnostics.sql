-- QA only. Intentionally outside the promotable migration directory.
-- Never store raw requests, model output, account attributes, or arbitrary strings.
do $$ begin
  if to_regclass('public.fitmatch_ai_primary_requests') is null or
     to_regclass('fitmatch_vnext.personal_size_history') is null then
    raise exception 'Missing QA prerequisites';
  end if;
end $$;

create table fitmatch_vnext.ai_advice_daily (
  owner_id uuid references auth.users(id) on delete cascade,
  day date not null,
  action text not null check (action in ('compare','recommend','catalog_style','diagnostic_probe')),
  calls bigint not null, successes bigint not null, failures bigint not null,
  hits bigint not null, skipped bigint not null,
  input_tokens bigint not null, output_tokens bigint not null, incomplete bigint not null,
  primary key (owner_id,day,action)
);
alter table fitmatch_vnext.ai_advice_daily enable row level security;
revoke all on fitmatch_vnext.ai_advice_daily from public,anon,authenticated,service_role;

create function public.fitmatch_qa_record_ai_usage(p_user_id uuid,p_action text,p_meta jsonb)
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
revoke all on function public.fitmatch_qa_record_ai_usage(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.fitmatch_qa_record_ai_usage(uuid,text,jsonb) to service_role;

create function public.fitmatch_qa_ai_usage()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  caller uuid:=auth.uid();
  today date:=(now() at time zone 'Asia/Seoul')::date;
begin
  if caller is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,true)
     then raise insufficient_privilege; end if;
  return (select coalesce(jsonb_agg(to_jsonb(t) order by t.period,t.action),'[]'::jsonb)
    from (select p.period,d.action,sum(d.calls) calls,sum(d.successes) successes,
      sum(d.failures) failures,sum(d.hits) hits,sum(d.skipped) skipped,
      sum(d.input_tokens) input_tokens,sum(d.output_tokens) output_tokens,sum(d.incomplete) incomplete
    from fitmatch_vnext.ai_advice_daily d cross join (values ('today',today),
      ('month',date_trunc('month',today::timestamp)::date)) p(period,first_day)
    where d.owner_id=caller and d.day between p.first_day and today
    group by p.period,d.action) t);
end $$;
revoke all on function public.fitmatch_qa_ai_usage() from public,anon,service_role;
grant execute on function public.fitmatch_qa_ai_usage() to authenticated;
