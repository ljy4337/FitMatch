-- Keep comparison snapshots for request replay and purchase feedback.
-- Hide only the caller's record from the existing history responses.
alter table fitmatch_vnext.personal_size_history add column hidden_at timestamptz;

create or replace function fitmatch_vnext.personal_size_history_v1(p_offset integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if p_offset is null or p_offset < 0 then raise exception 'Invalid offset'; end if;
  return (
    select coalesce(jsonb_agg(h.snapshot order by h.created_at desc, h.request_id), '[]')
      from (
        select snapshot, created_at, request_id
          from fitmatch_vnext.personal_size_history
         where owner_id = auth.uid() and hidden_at is null
           and not (snapshot ? 'single_reference')
         order by created_at desc, request_id limit 10 offset p_offset
      ) h
  );
end
$$;

create or replace function fitmatch_vnext.personal_size_history_v2(p_offset integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if p_offset is null or p_offset < 0 then raise exception 'Invalid offset'; end if;
  return (
    select coalesce(jsonb_agg(h.snapshot order by h.created_at desc, h.request_id), '[]')
      from (
        select snapshot, created_at, request_id
          from fitmatch_vnext.personal_size_history
         where owner_id = auth.uid() and hidden_at is null
         order by created_at desc, request_id limit 10 offset p_offset
      ) h
  );
end
$$;

create function fitmatch_vnext.personal_size_hide_history_v1(p_request_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  caller uuid := auth.uid();
  hidden_request uuid;
begin
  if caller is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if p_request_id is null then raise exception 'Invalid request ID' using errcode = '22023'; end if;

  update fitmatch_vnext.personal_size_history
     set hidden_at = coalesce(hidden_at, statement_timestamp())
   where owner_id = caller and request_id = p_request_id
   returning request_id into hidden_request;
  return hidden_request;
end
$$;

create function public.fitmatch_personal_size_hide_history_v1(p_request_id uuid)
returns uuid language sql security invoker set search_path='' as $$
  select fitmatch_vnext.personal_size_hide_history_v1(p_request_id)
$$;

revoke all on function fitmatch_vnext.personal_size_hide_history_v1(uuid),
  public.fitmatch_personal_size_hide_history_v1(uuid)
  from public, anon, authenticated, service_role;
grant execute on function fitmatch_vnext.personal_size_hide_history_v1(uuid),
  public.fitmatch_personal_size_hide_history_v1(uuid) to authenticated;
notify pgrst, 'reload schema';
