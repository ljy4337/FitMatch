-- Run on an isolated local database after personal_size_history_visibility.
begin;
reset role;
insert into auth.users(id) values ('60000000-0000-4000-8000-000000000001'), ('60000000-0000-4000-8000-000000000002');
insert into fitmatch_vnext.personal_size_history(owner_id, request_id, created_at, snapshot)
values
  ('60000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000030', now(), '{"name":"new"}'),
  ('60000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000020', now() - interval '1 day', '{"name":"old"}'),
  ('60000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000021', now() - interval '12 hours', '{"name":"reference","single_reference":true}'),
  ('60000000-0000-4000-8000-000000000002', '60000000-0000-4000-8000-000000000010', now(), '{"name":"other"}');

set local role anon;
do $$
begin
  if has_function_privilege(current_user, 'public.fitmatch_personal_size_hide_history_v1(uuid)', 'EXECUTE')
  then raise exception 'Anonymous role can hide history'; end if;
end
$$;

set local role authenticated;
do $$
begin
  begin
    perform public.fitmatch_personal_size_hide_history_v1('60000000-0000-4000-8000-000000000030');
    raise exception 'Unauthenticated request was accepted';
  exception when insufficient_privilege then null;
  end;
end
$$;
select set_config('request.jwt.claim.sub', '60000000-0000-4000-8000-000000000001', true);
do $$
declare
  own uuid := '60000000-0000-4000-8000-000000000030';
  other uuid := '60000000-0000-4000-8000-000000000010';
begin
  if public.fitmatch_personal_size_hide_history_v1(other) is not null then raise exception 'Foreign request accepted'; end if;
  if public.fitmatch_personal_size_history_v2(0)->0->>'name' is distinct from 'new' then raise exception 'Wrong initial order'; end if;
  if public.fitmatch_personal_size_hide_history_v1(own) is distinct from own then raise exception 'Missing receipt'; end if;
  if public.fitmatch_personal_size_hide_history_v1(own) is distinct from own then raise exception 'Retry was rejected'; end if;
  if public.fitmatch_personal_size_history_v1(0) is distinct from '[{"name":"old"}]'::jsonb then raise exception 'V1 history includes hidden record'; end if;
  if public.fitmatch_personal_size_history_v2(0) is distinct from '[{"name":"reference","single_reference":true},{"name":"old"}]'::jsonb then raise exception 'V2 history includes hidden record'; end if;
  if public.fitmatch_personal_size_history_v2(1) is distinct from '[{"name":"old"}]'::jsonb then raise exception 'Hidden row altered pagination'; end if;
end
$$;
select set_config('request.jwt.claim.sub', '60000000-0000-4000-8000-000000000002', true);
do $$
begin
  if public.fitmatch_personal_size_history_v2(0) is distinct from '[{"name":"other"}]'::jsonb
  then raise exception 'Other account history changed'; end if;
end
$$;
reset role;
do $$
begin
  if not exists (
    select 1 from fitmatch_vnext.personal_size_history
     where request_id = '60000000-0000-4000-8000-000000000030'
       and snapshot = '{"name":"new"}'::jsonb
       and hidden_at is not null
  ) then raise exception 'Saved snapshot is no longer intact'; end if;
end
$$;
rollback;
