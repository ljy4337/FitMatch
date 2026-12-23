-- Add an owner-scoped sync receipt. Existing list and write RPCs stay available
-- for clients that predate deletion receipts.
begin;

do $preflight$
begin
    if to_regprocedure('public.fitmatch_vnext_list_closet_items()') is null then
        raise exception 'FM_CLOSET_SYNC_REQUIRES_ACTIVE_LIST';
    end if;
    perform item.id, item.client_item_id, item.user_id, item.deleted_at
    from fitmatch_vnext.closet_items item
    where false;
end;
$preflight$;

create or replace function fitmatch_vnext.closet_sync()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
    caller_id uuid := auth.uid();
    active_items jsonb;
    removed_items jsonb;
begin
    if caller_id is null then
        raise exception 'FM_CLOSET_SYNC_AUTH_REQUIRED' using errcode = '42501';
    end if;

    active_items := public.fitmatch_vnext_list_closet_items();
    if jsonb_typeof(active_items) is distinct from 'array' then
        raise exception 'FM_CLOSET_SYNC_INVALID_ACTIVE_LIST';
    end if;

    select coalesce(jsonb_agg(
        jsonb_build_object(
            'client_item_id', item.client_item_id,
            'closet_item_id', item.id,
            'deleted_at', item.deleted_at
        ) order by item.deleted_at, item.id
    ), '[]'::jsonb)
    into removed_items
    from fitmatch_vnext.closet_items item
    where item.user_id = caller_id
      and item.client_item_id is not null
      and item.deleted_at is not null;

    return jsonb_build_object(
        'items', active_items,
        'deletion_receipt', jsonb_build_object(
            'owner_id', caller_id,
            'tombstones', removed_items
        )
    );
end;
$function$;

create or replace function public.fitmatch_vnext_closet_sync()
returns jsonb
language sql
security invoker
set search_path = ''
as $function$
    select fitmatch_vnext.closet_sync()
$function$;

revoke all on function fitmatch_vnext.closet_sync()
from public, anon, authenticated, service_role;
revoke all on function public.fitmatch_vnext_closet_sync()
from public, anon, authenticated, service_role;
grant execute on function fitmatch_vnext.closet_sync() to authenticated, service_role;
grant execute on function public.fitmatch_vnext_closet_sync() to authenticated, service_role;

notify pgrst, 'reload schema';

commit;
