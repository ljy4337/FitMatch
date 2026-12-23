-- Run with psql in a disposable local PostgreSQL instance.
\set ON_ERROR_STOP on

-- The fixture creates its own auth harness. Stop if either application
-- schema already exists so this file cannot replace a live contract.
do $fixture_guard$
begin
    if to_regnamespace('fitmatch_vnext') is not null
       or to_regnamespace('auth') is not null then
        raise exception 'Use an empty disposable PostgreSQL database';
    end if;
end;
$fixture_guard$;

create role anon;
create role authenticated;
create role service_role;
create schema auth;
create schema fitmatch_vnext;
grant usage on schema auth, fitmatch_vnext to authenticated, service_role;

create function auth.uid() returns uuid
language sql stable
as $$
    select nullif(current_setting('fitmatch.test_owner_id', true), '')::uuid
$$;

create table fitmatch_vnext.closet_items (
    id uuid primary key,
    client_item_id uuid not null,
    user_id uuid not null,
    item_name text not null,
    deleted_at timestamptz,
    unique (user_id, client_item_id)
);

create function public.fitmatch_vnext_list_closet_items() returns jsonb
language sql security definer
set search_path = ''
as $$
    select coalesce(jsonb_agg(jsonb_build_object(
        'id', item.id,
        'client_item_id', item.client_item_id,
        'item_name', item.item_name
    )), '[]'::jsonb)
    from fitmatch_vnext.closet_items item
    where item.user_id = auth.uid() and item.deleted_at is null
$$;

insert into fitmatch_vnext.closet_items (id, client_item_id, user_id, item_name)
values
    ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
     '30000000-0000-4000-8000-000000000001', 'A deleted'),
    ('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
     '30000000-0000-4000-8000-000000000001', 'A active'),
    ('10000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001',
     '30000000-0000-4000-8000-000000000002', 'B same client UUID'),
    ('10000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000004',
     '30000000-0000-4000-8000-000000000002', 'B deleted');

update fitmatch_vnext.closet_items
set deleted_at = '2026-12-22T12:00:00Z'
where item_name in ('A deleted', 'B deleted');

\ir ../../migrations/20261222220000_closet_deletion_sync.sql

set role authenticated;

do $signed_out$
begin
    begin
        perform public.fitmatch_vnext_closet_sync();
        raise exception 'Expected a signed-out call to be rejected';
    exception
        when insufficient_privilege then
            if sqlerrm <> 'FM_CLOSET_SYNC_AUTH_REQUIRED' then
                raise;
            end if;
    end;
end;
$signed_out$;

set fitmatch.test_owner_id = '30000000-0000-4000-8000-000000000001';

do $owner_a$
declare
    payload jsonb := public.fitmatch_vnext_closet_sync();
    deleted_item jsonb := payload #> '{deletion_receipt,tombstones,0}';
begin
    if payload -> 'items' is distinct from public.fitmatch_vnext_list_closet_items()
       or payload #>> '{items,0,item_name}' is distinct from 'A active'
       or payload #>> '{deletion_receipt,owner_id}' is distinct from auth.uid()::text
       or jsonb_array_length(payload #> '{deletion_receipt,tombstones}') is distinct from 1
       or deleted_item ->> 'client_item_id' is distinct from '20000000-0000-4000-8000-000000000001'
       or deleted_item ->> 'closet_item_id' is distinct from '10000000-0000-4000-8000-000000000001'
       or (deleted_item ->> 'deleted_at')::timestamptz is distinct from '2026-12-22T12:00:00Z'::timestamptz then
        raise exception 'Owner A active list or deletion receipt differs from fixture';
    end if;
end;
$owner_a$;

set fitmatch.test_owner_id = '30000000-0000-4000-8000-000000000002';

do $owner_b$
declare
    payload jsonb := public.fitmatch_vnext_closet_sync();
begin
    if not (payload @> '{"items":[{"item_name":"B same client UUID"}]}')
       or payload #>> '{deletion_receipt,owner_id}' is distinct from auth.uid()::text
       or jsonb_array_length(payload #> '{deletion_receipt,tombstones}') is distinct from 1
       or payload #>> '{deletion_receipt,tombstones,0,closet_item_id}' is distinct from
            '10000000-0000-4000-8000-000000000004' then
        raise exception 'Owner B must not inherit A deletion for the shared client UUID';
    end if;
end;
$owner_b$;

set fitmatch.test_owner_id = '30000000-0000-4000-8000-000000000003';

do $empty$
declare
    payload jsonb := public.fitmatch_vnext_closet_sync();
begin
    if payload -> 'items' is distinct from '[]'::jsonb
       or payload #> '{deletion_receipt,tombstones}' is distinct from '[]'::jsonb then
        raise exception 'An empty account must have two empty arrays';
    end if;
end;
$empty$;

reset role;

do $anonymous$
begin
    if has_function_privilege('anon', 'public.fitmatch_vnext_closet_sync()', 'execute')
       or has_function_privilege('anon', 'fitmatch_vnext.closet_sync()', 'execute') then
        raise exception 'The synchronization RPC must reject anonymous callers';
    end if;
end;
$anonymous$;
