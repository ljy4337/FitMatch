-- Separate opt-in intent from feedback on garments. An unset value does not
-- change the pre-existing cache key or any stored analysis.
create table fitmatch_vnext.fit_preferences_v2 (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  fit text check (fit in ('slim','regular','semi_over','over'))
);
alter table fitmatch_vnext.fit_preferences_v2 enable row level security;
revoke all on fitmatch_vnext.fit_preferences_v2 from public,anon,authenticated,service_role;

create function public.fitmatch_fit_preference_v2(p_fit text)
returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2();
begin
  insert into fitmatch_vnext.fit_preferences_v2(owner_id,fit) values(u,p_fit)
    on conflict(owner_id) do update set fit=excluded.fit;
  return true;
end $$;
revoke all on function public.fitmatch_fit_preference_v2(text) from public,anon,service_role;
grant execute on function public.fitmatch_fit_preference_v2(text) to authenticated;

create or replace function public.fitmatch_fit_evidence_v2(
  p_request_id uuid, p_product_id uuid, p_variant_id uuid, p_requested_group text default null
)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=fitmatch_vnext.fit_caller_v2(); payload jsonb; preference text;
begin
  payload:=fitmatch_vnext.fit_evidence_v2(p_request_id,p_product_id,p_variant_id,p_requested_group);
  if (payload->>'owner_id')::uuid is distinct from u then raise exception 'owner mismatch'; end if;
  select fit into preference from fitmatch_vnext.fit_preferences_v2 where owner_id=u;
  if preference is null then return payload; end if;
  payload:=jsonb_set(payload-'request_id'-'input_version','{user_preference}',
    jsonb_build_object('source','ownerExplicit','value',preference));
  return payload || jsonb_build_object('request_id',p_request_id,
    'input_version',encode(extensions.digest(payload::text,'sha256'),'hex'));
end $$;
revoke all on function public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text) from public,anon,service_role;
grant execute on function public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text) to authenticated;
notify pgrst,'reload schema';
