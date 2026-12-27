-- Development QA only. Keep the retailer code in raw_label_snapshot and the
-- immutable observation. A CANONICAL row accepts only fitmatch_measurement_code.
-- No table, policy, grant, existing row or public RPC signature changes.
do $migration$
declare
  target regprocedure := 'fitmatch_vnext.update_closet_item_snapshot_base(uuid,jsonb)'::regprocedure;
  original text := pg_get_functiondef(target);
  nl text := case when position(E'\r\n' in original)>0 then E'\r\n' else E'\n' end;
  before_value text := $before$                current_item.id,
                measurement_value ->> 'source_measurement_code',
                measurement_value ->> 'fitmatch_measurement_code',$before$;
  after_value text := $after$                current_item.id,
                case when current_item.measurement_mode = 'CANONICAL' then null
                     else measurement_value ->> 'source_measurement_code' end,
                measurement_value ->> 'fitmatch_measurement_code',$after$;
begin
  before_value := replace(before_value, E'\n', nl);
  after_value := replace(after_value, E'\n', nl);
  if cardinality(string_to_array(original, before_value)) <> 2
     or position('raw_label_snapshot' in original) = 0
     or position($label$'RETAILER_SNAPSHOT',$label$ || nl ||
                 $value$                measurement_value ->> 'source_measurement_code'$value$ in original) = 0 then
    raise exception 'Unexpected linked edit definition; review the current server version';
  end if;
  execute replace(original, before_value, after_value);
  if pg_get_functiondef(target) <> replace(original, before_value, after_value) then
    raise exception 'Linked edit postflight differs from reviewed replacement';
  end if;
end
$migration$;
