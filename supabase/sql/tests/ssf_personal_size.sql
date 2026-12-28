-- Requires a disposable local eight_seconds_mixed_mini fixture with the QA v2
-- dependencies and the QA SSF migration already loaded. Run with psql -X.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
  IF current_database() <> 'fitmatch_qa_regression' OR inet_server_addr() IS NOT NULL THEN
    RAISE EXCEPTION 'Run only against the disposable Unix-socket QA regression database';
  END IF;
END;
$guard$;
begin;
select set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000901', true);
insert into fitmatch_vnext.comparison_metrics(comparison_policy_code,metric_mode,fitmatch_measurement_code,weight,requirement_mode,priority,is_active)
values ('unclassified_outerwear','CANONICAL','total_length',0.8,'OPTIONAL',1,true);
insert into fitmatch_vnext.closet_items(id,user_id,product_id,product_variant_id,product_size_id,comparison_group_code)
values ('00000000-0000-4000-8000-000000000290',auth.uid(),'00000000-0000-4000-8000-800000000002','00000000-0000-4000-8000-800000000022','00000000-0000-4000-8000-800000000222','B');
insert into fitmatch_vnext.closet_item_source_measurement_snapshots(closet_item_id,product_id,product_variant_id,product_size_id,source_observation_id,source_measurement_count)
select id,product_id,product_variant_id,product_size_id,gen_random_uuid(),1 from fitmatch_vnext.closet_items where id='00000000-0000-4000-8000-000000000290';
insert into fitmatch_vnext.closet_item_source_measurements(closet_item_id,source_code,parser_code,raw_code,raw_label,raw_value,raw_unit_code,evidence_payload)
values ('00000000-0000-4000-8000-000000000290','eight_seconds','eight_seconds','옷길이','옷길이',68,'cm',
  jsonb_build_object('input_source','imported_size_chart','evidence_level','official_text','mapping_version','eight_seconds_real_size_v1','method_source','eight_seconds','method_profile','eight_seconds:realSize:pc_03_size_knit_kr_230523.png','source_schema_version','fitmatch-observed-table-v1:'||repeat('a',64)));
update fitmatch_vnext.product_size_measurements set is_current=false where product_size_id='00000000-0000-4000-8000-800000000222' and raw_label='옷길이';
insert into fitmatch_vnext.product_size_measurements(product_size_id,parser_code,raw_code,raw_label,raw_value,raw_unit_code,evidence_payload,is_current)
select '00000000-0000-4000-8000-800000000222','eight_seconds','옷길이','옷길이',69,'cm',jsonb_build_object('retailer_evidence',evidence_payload),true
from fitmatch_vnext.closet_item_source_measurements where closet_item_id='00000000-0000-4000-8000-000000000290';
do $test$
declare
  x jsonb:='{"group_code":"B","product_id":"00000000-0000-4000-8000-800000000002","variant_id":"00000000-0000-4000-8000-800000000022",
    "garments":[{"authority":"verified","id":"00000000-0000-4000-8000-000000000290","product_id":"00000000-0000-4000-8000-800000000002","variant_id":"00000000-0000-4000-8000-800000000022","size_id":"00000000-0000-4000-8000-800000000222",
      "measurements":[{"size_id":"00000000-0000-4000-8000-800000000222","policy_code":"unclassified_outerwear","policy_version":"fixture-v1","policy_checksum":"fixture-policy","mode":"CANONICAL","code":"chest_circumference","unit":"cm"}]}],
    "sizes":[{"id":"00000000-0000-4000-8000-800000000222","label":"M"}]}';
  y jsonb;
begin
  y:=fitmatch_vnext.ssf_approved_lengths_v1(x);
  if y#>>'{0,measurements,1,code}' is distinct from 'source_total_length' then raise exception 'Expected authorized length'; end if;
  perform set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000902',true);
  if fitmatch_vnext.ssf_approved_lengths_v1(x)<>x->'garments' then raise exception 'Other owner'; end if;
  perform set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000901',true);
  update fitmatch_vnext.product_size_measurements set evidence_payload=jsonb_set(evidence_payload,'{retailer_evidence,method_profile}','"eight_seconds:realSize:pc_05_size_outer_kr_240521.png"') where raw_label='옷길이';
  if fitmatch_vnext.ssf_approved_lengths_v1(x)<>x->'garments' then raise exception 'Ruler mismatch'; end if;
  raise notice 'PASS ruler, identity, and owner';
end;
$test$;

DO $width$
DECLARE
  medium constant uuid := '00000000-0000-4000-8000-000000000301';
  large constant uuid := '00000000-0000-4000-8000-000000000302';
  item constant uuid := '00000000-0000-4000-8000-000000000303';
  snapshot jsonb;
  hint jsonb;
BEGIN
  snapshot := jsonb_build_object(
    'group_code', 'A', 'source', 'eight_seconds', 'status', 'missing_core',
    'sizes', jsonb_build_array(
      jsonb_build_object('id', medium, 'label', 'M'),
      jsonb_build_object('id', large, 'label', 'L')
    ),
    'garments', jsonb_build_array(jsonb_build_object(
      'id', item, 'comfort', 'good', 'fit', 'regular', 'measurements',
      (SELECT jsonb_agg(jsonb_build_object(
        'size_id', option.id, 'code', 'chest_circumference',
        'basis', 'garment_chest_circumference', 'mode', 'CANONICAL',
        'unit', 'cm', 'weight', 1.4, 'owned', 99, 'target', option.chest
      ) ORDER BY option.id) FROM (VALUES (medium,100), (large,104)) AS option(id,chest))
    ))
  );

  hint := fitmatch_vnext.ssf_width_hint_v1(snapshot);
  IF hint->>'size_id' IS DISTINCT FROM medium::text
    OR hint->>'code' IS DISTINCT FROM 'chest_circumference'
    OR hint->'item_ids' IS DISTINCT FROM jsonb_build_array(item)
    OR hint->'missing' IS DISTINCT FROM '["length"]'::jsonb
    OR hint->'delta' IS DISTINCT FROM '1'::jsonb
    OR hint ? 'selected_size_id'
  THEN
    RAISE EXCEPTION 'Expected a chest-only M candidate with a missing-length warning';
  END IF;

  snapshot := jsonb_set(snapshot, '{garments,0,measurements,0,owned}', '102');
  snapshot := jsonb_set(snapshot, '{garments,0,measurements,1,owned}', '102');
  IF fitmatch_vnext.ssf_width_hint_v1(snapshot) IS NOT NULL THEN
    RAISE EXCEPTION 'Equal chest differences must not produce a candidate';
  END IF;

  RAISE NOTICE 'PASS chest-only evidence and tie withholding';
END;
$width$;
rollback;
