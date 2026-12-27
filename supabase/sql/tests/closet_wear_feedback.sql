-- Run in a disposable PostgreSQL database named fitmatch_wear_feedback_test.
-- Uses synthetic existing authority owners to exercise the actual migration
-- and its public entry points under authenticated and anonymous roles.
\set ON_ERROR_STOP on
select current_database() = 'fitmatch_wear_feedback_test'
    and inet_server_addr() is null
    and to_regnamespace('fitmatch_vnext') is null
    and to_regnamespace('auth') is null as disposable_fixture \gset
\if :disposable_fixture
\else
    \echo 'Use an empty fitmatch_wear_feedback_test database via a local Unix socket.'
    \quit 1
\endif

create role anon;
create role authenticated;
create role service_role;
create schema auth;
create schema fitmatch_vnext;
grant usage on schema auth, fitmatch_vnext to authenticated, service_role;

create function auth.uid() returns uuid
language sql stable
as $$
    select nullif(current_setting('fitmatch.fixture_owner', true), '')::uuid
$$;

create table fitmatch_vnext.closet_items (
    id uuid primary key default gen_random_uuid(),
    client_item_id uuid not null,
    user_id uuid not null,
    item_name text not null,
    product_id uuid,
    deleted_at timestamptz,
    updated_at timestamptz not null default now(),
    closet_detail_code_snapshot text,
    classification_source text,
    classification_resolver_version text,
    fit_preference_code text,
    measurements jsonb,
    raw_snapshot jsonb,
    request_fingerprint text,
    unique (user_id, client_item_id)
);
alter table fitmatch_vnext.closet_items enable row level security;
-- Original fixture grants. The QA owner regression below revokes these.
create policy own_active_closet_item on fitmatch_vnext.closet_items
    for all to authenticated
    using (user_id = auth.uid() and deleted_at is null)
    with check (user_id = auth.uid() and deleted_at is null);
grant select on fitmatch_vnext.closet_items to authenticated;
grant update (classification_source, classification_resolver_version, closet_detail_code_snapshot)
    on fitmatch_vnext.closet_items to authenticated;

create function fitmatch_vnext.upsert_closet_item_with_group_for_swift(p_request jsonb)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
    previous fitmatch_vnext.closet_items%rowtype;
    item_id uuid;
    request_fingerprint text := md5((p_request - 'is_reference')::text);
begin
    if auth.uid() is null then
        raise exception 'Authentication required';
    end if;
    select ci.* into previous from fitmatch_vnext.closet_items ci
    where ci.user_id = auth.uid() and ci.client_item_id = (p_request ->> 'client_item_id')::uuid;
    if found then
        if previous.request_fingerprint is distinct from request_fingerprint then
            raise exception 'Idempotency conflict for client_item_id';
        end if;
        return jsonb_build_object('item_id', previous.id, 'created', false, 'idempotent', true);
    end if;
    if p_request -> 'measurements' is null then
        raise exception 'approved measurement payload required';
    end if;
    insert into fitmatch_vnext.closet_items (
        client_item_id, user_id, item_name, product_id, fit_preference_code,
        measurements, raw_snapshot, request_fingerprint
    ) values (
        (p_request ->> 'client_item_id')::uuid, auth.uid(), p_request ->> 'item_name',
        (p_request ->> 'product_id')::uuid, p_request ->> 'fit_preference_code',
        p_request -> 'measurements', p_request -> 'raw_snapshot', request_fingerprint
    ) returning id into item_id;
    return jsonb_build_object('item_id', item_id, 'created', true, 'idempotent', false);
end;
$$;

create function fitmatch_vnext.list_closet_items_detail_snapshot_base(p_closet_item_id uuid)
returns jsonb
language sql security definer
set search_path = ''
as $$
    select coalesce(jsonb_agg(jsonb_build_object(
        'id', ci.id, 'client_item_id', ci.client_item_id, 'measurements', ci.measurements,
        'fit_preference_code', ci.fit_preference_code, 'raw_snapshot', ci.raw_snapshot
    )), '[]'::jsonb)
    from fitmatch_vnext.closet_items ci
    where ci.user_id = auth.uid() and ci.deleted_at is null
      and (p_closet_item_id is null or p_closet_item_id = ci.id)
$$;

create function fitmatch_vnext.list_closet_items(p_closet_item_id uuid) returns jsonb
language sql security definer set search_path = ''
as $$ select fitmatch_vnext.list_closet_items_detail_snapshot_base(p_closet_item_id) $$;

create function public.fitmatch_vnext_list_closet_items() returns jsonb
language sql set search_path = ''
as $$ select fitmatch_vnext.list_closet_items(null::uuid) $$;

create function public.fitmatch_vnext_get_closet_item(p_closet_item_id uuid) returns jsonb
language sql set search_path = ''
as $$ select fitmatch_vnext.list_closet_items(p_closet_item_id) $$;

create function fitmatch_vnext.update_closet_item(p_closet_item_id uuid, p_request jsonb)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
begin
    if p_request ?| array['wear_comfort', 'wear_fit'] then
        raise exception 'Feedback must be stripped before full measurement update';
    end if;
    update fitmatch_vnext.closet_items ci
       set item_name = coalesce(p_request ->> 'item_name', ci.item_name),
           measurements = case when p_request ? 'measurements'
                   and not coalesce((p_request ->> 'use_server_measurements')::boolean, false)
               then p_request -> 'measurements' else ci.measurements end
     where ci.id = p_closet_item_id and ci.user_id = auth.uid() and ci.deleted_at is null;
    if not found then
        raise exception 'Closet item not found or not owned' using errcode = '42501';
    end if;
    return jsonb_build_object('closet_item_id', p_closet_item_id);
end;
$$;

create function fitmatch_vnext.set_closet_detail_snapshot_for_swift(uuid, jsonb)
returns void
language plpgsql set search_path = ''
as $$ begin return; end $$;

create function fitmatch_vnext.comparison_group_tuple(uuid, text) returns jsonb
language sql set search_path = ''
as $$ select '{"audience_code":"MEN","category_code":"outerwear","garment_type_code":"puffer"}'::jsonb $$;

create function fitmatch_vnext.apply_closet_comparison_group(uuid, text, boolean)
returns jsonb
language sql set search_path = ''
as $$ select '{"group_code":"B"}'::jsonb $$;

create function public.fitmatch_vnext_delete_closet_item(p_closet_item_id uuid)
returns jsonb
language sql security definer
set search_path = ''
as $$
    update fitmatch_vnext.closet_items ci set deleted_at = now()
    where ci.id = p_closet_item_id and ci.user_id = auth.uid() and ci.deleted_at is null
    returning jsonb_build_object('closet_item_id', ci.id, 'deleted_at', ci.deleted_at)
$$;

-- Preexisting row with only legacy preference must remain unrated.
insert into fitmatch_vnext.closet_items (
    id, client_item_id, user_id, item_name, fit_preference_code, measurements, updated_at
) values (
    '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000001', 'Legacy garment', 'oversize', '{"chest_width":55}',
    '2026-01-01T00:00:00Z'
);

\ir ../../migrations/20261222220000_closet_deletion_sync.sql
\ir ../../migrations/20261223100000_closet_wear_feedback.sql

\if :{?qa_linked_edit_owner}
-- Mirror QA: table writes are forbidden to the caller. Both functions
-- already exist on the server. Reuse the same lifecycle/read-back checks.
revoke update (classification_source, classification_resolver_version, closet_detail_code_snapshot)
    on fitmatch_vnext.closet_items from authenticated;
create function fitmatch_vnext.update_closet_item_with_group_for_swift(
    p_closet_item_id uuid, p_request jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
begin raise exception 'QA owner must be replaced'; end $$;
revoke all on function fitmatch_vnext.update_closet_item_with_group_for_swift(uuid,jsonb) from public;
grant execute on function fitmatch_vnext.update_closet_item_with_group_for_swift(uuid,jsonb) to authenticated;
\ir ../qa/20261227081000_qa_linked_edit_owner.sql
do $$
begin
  if has_any_column_privilege('authenticated','fitmatch_vnext.closet_items','UPDATE')
     or has_function_privilege('anon','fitmatch_vnext.update_closet_item_with_group_for_swift(uuid,jsonb)','EXECUTE')
     or (select prosecdef from pg_proc where oid='public.fitmatch_vnext_update_closet_item(uuid,jsonb)'::regprocedure) then
      raise exception 'QA owner privileges changed';
  end if;
end $$;
\endif

set role anon;
do $anonymous$
begin
    if has_function_privilege(current_user,
        'public.fitmatch_vnext_update_closet_wear_feedback(uuid,jsonb)', 'EXECUTE') then
        raise exception 'Anonymous feedback execution is granted';
    end if;
end;
$anonymous$;
reset role;

set role authenticated;
do $missing_auth$
begin
    begin
        perform public.fitmatch_vnext_update_closet_wear_feedback(gen_random_uuid(), '{"wear_fit":"regular"}');
        raise exception 'Missing auth unexpectedly succeeded';
    exception when insufficient_privilege then
        if sqlerrm <> 'FM_CLOSET_WEAR_AUTH_REQUIRED' then raise; end if;
    end;
end;
$missing_auth$;

set fitmatch.fixture_owner = '30000000-0000-4000-8000-000000000001';

do $lifecycle$
declare
    request_body jsonb := '{
        "client_item_id":"20000000-0000-4000-8000-000000000002",
        "item_name":"Fixture linked jacket",
        "product_id":"40000000-0000-4000-8000-000000000002",
        "measurements":{"chest_width":56,"back_length":70},
        "raw_snapshot":{"body-width":56,"body-length":70},
        "wear_comfort":"good",
        "wear_fit":"over"
    }';
    legacy_id uuid := '10000000-0000-4000-8000-000000000001';
    item_id uuid;
    manual_id uuid;
    item jsonb;
    initial_updated_at timestamptz;
begin
    item := public.fitmatch_vnext_get_closet_item(legacy_id) -> 0;
    if not (item @> '{"wear_comfort":null,"wear_fit":null,"fit_preference_code":"oversize"}') then
        raise exception 'Migrated legacy wear values differ: %', item;
    end if;
    -- No-op wear patch does not advance the stored modification timestamp.
    initial_updated_at := (select updated_at from fitmatch_vnext.closet_items where id = legacy_id);
    perform public.fitmatch_vnext_update_closet_wear_feedback(legacy_id, '{"wear_fit":null}');
    if (select updated_at from fitmatch_vnext.closet_items where id = legacy_id)
        is distinct from initial_updated_at then
        raise exception 'No-op wear patch advanced modification time';
    end if;

    manual_id := (public.fitmatch_vnext_upsert_closet_item('{
        "client_item_id":"20000000-0000-4000-8000-000000000004",
        "item_name":"Older client manual garment", "measurements":{"chest_width":54}
    }') ->> 'item_id')::uuid;
    item := public.fitmatch_vnext_get_closet_item(manual_id) -> 0;
    if not (item @> '{"wear_comfort":null,"wear_fit":null}') then
        raise exception 'Older client create did not preserve unset wear fields';
    end if;
    perform public.fitmatch_vnext_update_closet_item(manual_id,
        '{"measurements":{"chest_width":54.5},"wear_comfort":"small","wear_fit":"slim"}');
    item := public.fitmatch_vnext_get_closet_item(manual_id) -> 0;
    if not (item @> '{"measurements":{"chest_width":54.5},"wear_comfort":"small","wear_fit":"slim"}') then
        raise exception 'Manual measurements and independent wear feedback did not round trip';
    end if;
    begin
        perform public.fitmatch_vnext_update_closet_item(manual_id,
            '{"measurements":{"chest_width":55},"wear_comfort":false}');
        raise exception 'Invalid full update unexpectedly succeeded';
    exception when invalid_parameter_value then
        if sqlerrm <> 'FM_CLOSET_WEAR_INVALID_VALUE' then raise; end if;
    end;
    if (public.fitmatch_vnext_get_closet_item(manual_id) -> 0) is distinct from item then
        raise exception 'Invalid full update partially persisted';
    end if;

    item_id := (public.fitmatch_vnext_upsert_closet_item(request_body) ->> 'item_id')::uuid;
    item := public.fitmatch_vnext_get_closet_item(item_id) -> 0;
    if not (item @> '{"wear_comfort":"good","wear_fit":"over"}') then
        raise exception 'Well-fitting oversized linked garment lost wear independence';
    end if;
    if not (public.fitmatch_vnext_closet_sync() -> 'items' @> jsonb_build_array(item)) then
        raise exception 'Account sync did not project wear values';
    end if;

    perform public.fitmatch_vnext_update_closet_item(item_id, jsonb_build_object(
        'product_id', request_body ->> 'product_id',
        'measurements', '[]'::jsonb,
        'use_server_measurements', true,
        'wear_fit', 'semi_over'
    ));
    item := public.fitmatch_vnext_update_closet_wear_feedback(item_id, '{"wear_comfort":null}');
    if not (item @> '{"wear_comfort":null,"wear_fit":"semi_over"}') then
        raise exception 'Explicit clear failed or changed omitted field';
    end if;

    item := public.fitmatch_vnext_upsert_closet_item(request_body);
    if not (item @> jsonb_build_object('item_id', item_id, 'idempotent', true)) then
        raise exception 'Create retry returned an unexpected receipt';
    end if;
    item := public.fitmatch_vnext_get_closet_item(item_id) -> 0;
    if not (item @> '{"wear_comfort":null,"wear_fit":"semi_over"}')
       or item -> 'measurements' is distinct from request_body -> 'measurements'
       or item -> 'raw_snapshot' is distinct from request_body -> 'raw_snapshot' then
        raise exception 'Create retry reverted edited feedback or mutated measurement evidence';
    end if;

    perform public.fitmatch_vnext_update_closet_item(item_id, '{"item_name":"Legacy client edit"}');
    item := public.fitmatch_vnext_get_closet_item(item_id) -> 0;
    if not (item @> '{"wear_comfort":null,"wear_fit":"semi_over"}') then
        raise exception 'Legacy update with omitted feedback changed feedback';
    end if;

    begin
        perform public.fitmatch_vnext_update_closet_wear_feedback(item_id, '{"measurements":null}');
        raise exception 'Wear-only API unexpectedly accepted unapproved fields';
    exception when invalid_parameter_value then
        if sqlerrm <> 'FM_CLOSET_WEAR_INVALID_PATCH' then raise; end if;
    end;
    begin
        perform public.fitmatch_vnext_update_closet_wear_feedback(item_id, '{"wear_fit":true}');
        raise exception 'Unknown wear value was accepted';
    exception when invalid_parameter_value then
        if sqlerrm <> 'FM_CLOSET_WEAR_INVALID_VALUE' then raise; end if;
    end;
    begin
        perform public.fitmatch_vnext_upsert_closet_item(request_body || '{
            "client_item_id":"20000000-0000-4000-8000-000000000003","wear_comfort":"WRONG"
        }');
        raise exception 'Unknown wear value was accepted on create';
    exception when invalid_parameter_value then
        if sqlerrm <> 'FM_CLOSET_WEAR_INVALID_VALUE' then raise; end if;
    end;
    if public.fitmatch_vnext_list_closet_items() @> '[
        {"client_item_id":"20000000-0000-4000-8000-000000000003"}
    ]' then
        raise exception 'Failed create left a partially persisted row';
    end if;
    begin
        perform public.fitmatch_vnext_upsert_closet_item(request_body || '{"wear_fit":"regular"}');
        raise exception 'Same registration identity accepted changed wear feedback';
    exception when raise_exception then
        if sqlerrm <> 'Idempotency conflict for client_item_id' then raise; end if;
    end;

    perform set_config('fitmatch.fixture_owner', '30000000-0000-4000-8000-000000000002', false);
    if public.fitmatch_vnext_get_closet_item(item_id) <> '[]'::jsonb
       or public.fitmatch_vnext_list_closet_items() <> '[]'::jsonb then
        raise exception 'Closet feedback leaked across accounts';
    end if;
    begin
        perform public.fitmatch_vnext_update_closet_wear_feedback(item_id, '{"wear_fit":"regular"}');
        raise exception 'Other owner updated wear feedback';
    exception when insufficient_privilege then
        if sqlerrm <> 'FM_CLOSET_WEAR_ITEM_UNAVAILABLE' then raise; end if;
    end;

    perform set_config('fitmatch.fixture_owner', '30000000-0000-4000-8000-000000000001', false);
    perform public.fitmatch_vnext_delete_closet_item(item_id);
    if public.fitmatch_vnext_get_closet_item(item_id) <> '[]'::jsonb
       or not (public.fitmatch_vnext_closet_sync() #> '{deletion_receipt,tombstones}'
               @> jsonb_build_array(jsonb_build_object('closet_item_id', item_id))) then
        raise exception 'Deletion did not remove feedback from active lookup and create tombstone';
    end if;
    begin
        perform public.fitmatch_vnext_update_closet_wear_feedback(item_id, '{"wear_fit":"regular"}');
        raise exception 'Deleted item accepted wear feedback';
    exception when insufficient_privilege then
        if sqlerrm <> 'FM_CLOSET_WEAR_ITEM_UNAVAILABLE' then raise; end if;
    end;
end;
$lifecycle$;

\if :{?qa_linked_edit_owner}
do $owner_guard$
declare
    legacy_id uuid := '10000000-0000-4000-8000-000000000001';
    owner_id text := current_setting('fitmatch.fixture_owner');
    attempt text;
begin
    foreach attempt in array array['missing', 'other', 'deleted'] loop
        if attempt = 'deleted' then
            perform set_config('fitmatch.fixture_owner', owner_id, false);
            perform public.fitmatch_vnext_delete_closet_item(legacy_id);
        else
            perform set_config('fitmatch.fixture_owner', case when attempt = 'missing'
                then '' else '30000000-0000-4000-8000-000000000002' end, false);
        end if;
        begin
            perform public.fitmatch_vnext_update_closet_item(legacy_id, '{"item_name":"Forbidden"}');
            raise exception 'Full edit accepted %', attempt;
        exception when insufficient_privilege then
            if sqlerrm <> (case when attempt = 'missing' then 'Authentication required'
                else 'Closet item not found or not owned' end) then raise; end if;
        end;
    end loop;
end
$owner_guard$;
\echo 'PASS QA full edit rejects missing identity, wrong owner and deleted row'
\endif
reset role;

\echo 'PASS closet wear feedback projection, writes, retry, rollback, ownership, and deletion'
