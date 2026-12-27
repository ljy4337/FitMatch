-- Local, disposable database only. Reproduce both branches of the mode check.
\set ON_ERROR_STOP on
begin;
create schema fitmatch_vnext;
create table fitmatch_vnext.closet_items(id uuid primary key,measurement_mode text);
create table fitmatch_vnext.closet_item_measurements(
  closet_item_id uuid, source_measurement_code text, fitmatch_measurement_code text,
  value_source text, raw_label_snapshot text);
create function fitmatch_vnext.validate_closet_measurement_mode() returns trigger
language plpgsql as $$
declare m text;
begin
  select measurement_mode into strict m from fitmatch_vnext.closet_items where id=new.closet_item_id;
  if (m='CANONICAL' and (new.fitmatch_measurement_code is null or new.source_measurement_code is not null))
    or (m='SOURCE_NATIVE' and (new.fitmatch_measurement_code is not null or new.source_measurement_code is null))
    then raise exception 'mode mismatch';
  end if;
  return new;
end $$;
create trigger mode_check before insert on fitmatch_vnext.closet_item_measurements
for each row execute function fitmatch_vnext.validate_closet_measurement_mode();
create function fitmatch_vnext.update_closet_item_snapshot_base(p_closet_item_id uuid,p_request jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare current_item fitmatch_vnext.closet_items%rowtype; measurement_value jsonb := p_request;
begin
    select * into strict current_item from fitmatch_vnext.closet_items where id=p_closet_item_id;
    insert into fitmatch_vnext.closet_item_measurements(
                closet_item_id,source_measurement_code,fitmatch_measurement_code,value_source,raw_label_snapshot)
            values (
                current_item.id,
                measurement_value ->> 'source_measurement_code',
                measurement_value ->> 'fitmatch_measurement_code',
                'RETAILER_SNAPSHOT',
                measurement_value ->> 'source_measurement_code'
            );
    return '{}'::jsonb;
end $$;
insert into fitmatch_vnext.closet_items values
('00000000-0000-0000-0000-000000000001','CANONICAL'),
('00000000-0000-0000-0000-000000000002','SOURCE_NATIVE');
do $$
begin
  perform fitmatch_vnext.update_closet_item_snapshot_base('00000000-0000-0000-0000-000000000001',
    '{"source_measurement_code":"width","fitmatch_measurement_code":"chest_width"}');
  raise exception 'preimage should fail';
exception when raise_exception then
  if sqlerrm <> 'mode mismatch' then raise; end if;
end $$;
\ir ../qa/20261227052700_qa_linked_edit_canonical.sql
do $$
declare canon uuid := '00000000-0000-0000-0000-000000000001';
        native uuid := '00000000-0000-0000-0000-000000000002';
begin
  perform fitmatch_vnext.update_closet_item_snapshot_base(canon,
    '{"source_measurement_code":"width","fitmatch_measurement_code":"chest_width"}');
  perform fitmatch_vnext.update_closet_item_snapshot_base(native, '{"source_measurement_code":"width"}');
  if not exists (select from fitmatch_vnext.closet_item_measurements where closet_item_id=canon
       and source_measurement_code is null and fitmatch_measurement_code='chest_width' and raw_label_snapshot='width')
    or not exists (select from fitmatch_vnext.closet_item_measurements where closet_item_id=native
       and source_measurement_code='width' and fitmatch_measurement_code is null) then
    raise exception 'lost canonical or raw identity';
  end if;
  begin
    perform fitmatch_vnext.update_closet_item_snapshot_base(canon,'{"source_measurement_code":"width"}');
    raise exception 'missing canonical measurement accepted';
  exception when raise_exception then
    if sqlerrm <> 'mode mismatch' then raise; end if;
  end;
  raise notice 'PASS canonical edit, raw label retention, native mode and missing canonical rejection';
end $$;
rollback;
