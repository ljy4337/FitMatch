-- Local smoke checks on the isolated PostgreSQL rehearsal of production schema.
-- Load the captured schema, bounded reference dependencies and adoption bundle first.
\set ON_ERROR_STOP on
select current_database() = 'fitmatch_qa28_production_rehearsal'
    and inet_server_addr() is null
    and current_setting('listen_addresses') = '' as disposable \gset
\if :disposable
\else
    \echo 'Use the named socket-only rehearsal database.'
    \quit 1
\endif

begin;
insert into auth.users(id) values
    ('b2800000-0000-4000-8000-000000000001'),
    ('b2800000-0000-4000-8000-000000000002');
insert into fitmatch_vnext.closet_items
    (id, user_id, client_item_id, item_name, audience_code, garment_type_code, classification_source, measurement_mode)
values
    ('b2800000-0000-4000-8000-000000000101','b2800000-0000-4000-8000-000000000001',
     'b2800000-0000-4000-8000-000000000201','Synthetic jacket A','MEN','comparison_group_outerwear','USER_EXPLICIT','CANONICAL'),
    ('b2800000-0000-4000-8000-000000000102','b2800000-0000-4000-8000-000000000002',
     'b2800000-0000-4000-8000-000000000202','Synthetic jacket B','MEN','comparison_group_outerwear','USER_EXPLICIT','CANONICAL');
insert into fitmatch_vnext.personal_size_history(owner_id, request_id, created_at, snapshot)
values
    ('b2800000-0000-4000-8000-000000000001','b2800000-0000-4000-8000-000000000301',now()-interval '1 day',
     '{"fixture_id":"older-receipt"}'),
    ('b2800000-0000-4000-8000-000000000001','b2800000-0000-4000-8000-000000000302',now(),
     '{"fixture_id":"v2-receipt","single_reference":"single-measurements-v1"}');

set local role authenticated;
set local request.jwt.claim.sub = 'b2800000-0000-4000-8000-000000000001';
do $owner_a$
declare
    jacket constant uuid := 'b2800000-0000-4000-8000-000000000101';
    feedback jsonb;
    synced jsonb;
begin
    synced := public.fitmatch_vnext_closet_sync();
    if synced -> 'items' is distinct from public.fitmatch_vnext_list_closet_items()
        or jsonb_array_length(synced -> 'items') is distinct from 1
        or synced #>> '{items,0,item_name}' is distinct from 'Synthetic jacket A'
        or synced #> '{items,0,wear_comfort}' is distinct from 'null'::jsonb
        or synced #> '{items,0,wear_fit}' is distinct from 'null'::jsonb
    then
        raise exception 'Unexpected legacy closet read or wear default';
    end if;

    feedback := public.fitmatch_vnext_update_closet_wear_feedback(jacket, '{"wear_comfort":"good","wear_fit":"over"}');
    if not (feedback @> '{"wear_comfort":"good","wear_fit":"over"}') then
        raise exception 'Invalid owner feedback receipt';
    end if;
    begin
        perform public.fitmatch_vnext_update_closet_wear_feedback(jacket, '{"wear_comfort":"bad-token","wear_fit":null}');
        raise exception 'Invalid feedback should fail';
    exception when invalid_parameter_value then null;
    end;
    synced := public.fitmatch_vnext_closet_sync();
    if synced #>> '{items,0,wear_comfort}' is distinct from 'good'
        or synced #>> '{items,0,wear_fit}' is distinct from 'over'
    then
        raise exception 'Expected authorized feedback and rejection to persist atomically';
    end if;
    if public.fitmatch_personal_size_history_v1() is distinct from '[{"fixture_id":"older-receipt"}]'::jsonb
        or jsonb_array_length(public.fitmatch_personal_size_history_v2()) is distinct from 2
        or public.fitmatch_personal_size_history_v2(1) is distinct from '[{"fixture_id":"older-receipt"}]'::jsonb
    then
        raise exception 'Incorrect v1/v2 history visibility or paging';
    end if;

    perform public.fitmatch_vnext_delete_closet_item(jacket);
    synced := public.fitmatch_vnext_closet_sync();
    if synced -> 'items' is distinct from '[]'::jsonb
        or synced #>> '{deletion_receipt,tombstones,0,closet_item_id}' is distinct from jacket::text
    then
        raise exception 'Missing exact owner deletion receipt';
    end if;
end
$owner_a$;

set local request.jwt.claim.sub = 'b2800000-0000-4000-8000-000000000002';
do $owner_b$
declare
    owner_a_jacket constant uuid := 'b2800000-0000-4000-8000-000000000101';
    synced jsonb := public.fitmatch_vnext_closet_sync();
begin
    if synced #>> '{items,0,item_name}' is distinct from 'Synthetic jacket B'
        or synced #> '{deletion_receipt,tombstones}' is distinct from '[]'::jsonb
        or public.fitmatch_personal_size_history_v1() is distinct from '[]'::jsonb
        or public.fitmatch_personal_size_history_v2() is distinct from '[]'::jsonb
    then
        raise exception 'Account-scoped reads included another account';
    end if;
    begin
        perform public.fitmatch_vnext_update_closet_wear_feedback(owner_a_jacket, '{"wear_fit":"over"}');
        raise exception 'Cross-account feedback succeeded';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.fitmatch_vnext_update_closet_item(owner_a_jacket, '{"item_name":"Unauthorized change"}');
        raise exception 'Cross-account update succeeded';
    exception when insufficient_privilege then null;
    end;
end
$owner_b$;
rollback;
