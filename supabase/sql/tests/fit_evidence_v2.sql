-- Run through a local Unix socket in a fresh fitmatch_qa_regression database.
-- Reuse the checked-in QA authority definitions and synthetic retailer/owner rows.
\ir qa_retailer_comparison_20261223.sql

begin;
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
grant usage on schema fitmatch_vnext, auth to authenticated;
create function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('fitmatch.fixture_jwt',true),'')::jsonb,'{}'::jsonb)
$$;
alter table fitmatch_vnext.closet_items add column wear_comfort text, add column wear_fit text;
update fitmatch_vnext.closet_items set source_code_snapshot='uniqlo',wear_comfort='good',wear_fit='regular';
update fitmatch_vnext.closet_item_measurements set value_source='RETAILER_SNAPSHOT';
update fitmatch_vnext.source_measurements set native_unit_code='cm',measurement_kind='GARMENT_ACTUAL';
update fitmatch_vnext.size_availability_observations set source_code='uniqlo',observed_at=now()-interval '5 minutes',
  valid_until=now()+interval '1 day' where product_size_id='00000000-0000-4000-8000-000000000101';
update fitmatch_vnext.product_size_measurements set raw_measurement_key=raw_code
  where raw_measurement_key is null;

insert into fitmatch_vnext.product_sizes (id,variant_id,source_size_key,size_label,availability_status,sort_order)
select ('00000000-0000-4000-8000-'||lpad((130+n)::text,12,'0'))::uuid,
  '00000000-0000-4000-8000-000000000019', 'extra-'||n, 'extra-'||n,
  case when n=1 then 'DISCONTINUED' else 'UNKNOWN' end, 7+n
from generate_series(1,6)n;

insert into fitmatch_vnext.product_size_measurements
  (product_size_id,parser_code,raw_measurement_key,raw_code,raw_label,raw_value,raw_unit_code,evidence_fingerprint,is_current)
values
  ('00000000-0000-4000-8000-000000000131','fixture-parser','bad-body-width','body-width','Body chart or wrong unit',12,'in','wrong-unit',true),
  ('00000000-0000-4000-8000-000000000132','fixture-parser','only-body-width','body-width','Garment chest',67,'cm','partial',true);

\ir ../../migrations/20270101010000_fit_evidence_v2.sql
\ir ../../migrations/20270101131000_fit_linked_closet_evidence.sql

do $regression$
declare
  owner constant uuid := '00000000-0000-4000-8000-000000000901';
  unrelated constant uuid := '00000000-0000-4000-8000-000000000902';
  product constant uuid := '00000000-0000-4000-8000-000000000001';
  variant constant uuid := '00000000-0000-4000-8000-000000000019';
  wrong_variant constant uuid := '00000000-0000-4000-8000-000000000020';
  request_id constant uuid := '00000000-0000-4000-8000-000000000650';
  changed_request constant uuid := '00000000-0000-4000-8000-000000000651';
  closet_id constant uuid := '00000000-0000-4000-8000-000000000201';
  size_id constant uuid := '00000000-0000-4000-8000-000000000101';
  before_comparisons integer := (select count(*) from fitmatch_vnext.comparisons);
  before_analyses integer := (select count(*) from public.fitmatch_ai_product_analyses);
  snapshot jsonb;
  refreshed jsonb;
  other_snapshot jsonb;
begin
  perform set_config('fitmatch.fixture_owner',owner::text,true);
  snapshot:=public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
  if snapshot->>'request_id' is distinct from request_id::text
      or snapshot->>'owner_id' is distinct from owner::text
      or snapshot->>'group_code' is distinct from 'B'
      or snapshot->>'input_version' !~ '^[0-9a-f]{64}$'
      or jsonb_array_length(snapshot->'sizes')<>13
      or jsonb_array_length(snapshot->'garments')<>1
      or snapshot#>>'{garments,0,id}' is distinct from closet_id::text
      or (snapshot#>>'{garments,0,normalized_measurements,0,value}')::numeric<=0
      or (snapshot#>>'{sizes,0,normalized_measurements,0,value}')::numeric<=0 then
    raise exception 'Owner, all 13 exact size identities or authorized garment evidence missing';
  end if;
  if snapshot#>>'{sizes,7,stock}' is distinct from 'stopped'
    or jsonb_array_length(snapshot#>'{sizes,7,normalized_measurements}')<>0
    or jsonb_array_length(snapshot#>'{sizes,7,original_measurements}')<>1
    or snapshot#>>'{sizes,7,original_measurements,0,uncomparable_reason}' is null then
    raise exception 'Wrong-unit retailer measurement was normalized or lost';
  end if;
  if jsonb_array_length(snapshot#>'{sizes,8,normalized_measurements}')<>1
    or snapshot#>>'{sizes,8,original_measurements,0,uncomparable_reason}' is not null
    or (snapshot#>>'{sizes,8,normalized_measurements,0,value}')::numeric is distinct from 67 then
    raise exception 'Partial comparable row was excluded or populated via a default';
  end if;
  if (select count(*) from fitmatch_vnext.comparisons)<>before_comparisons or
    (select count(*) from public.fitmatch_ai_product_analyses)<>before_analyses
    or to_regclass('fitmatch_vnext.personal_size_history') is not null then
    raise exception 'Evidence RPC generated legacy comparison or advice records';
  end if;

  refreshed:=public.fitmatch_fit_evidence_v2(changed_request,product,variant,'B');
  if refreshed->>'input_version' is distinct from snapshot->>'input_version'
    or refreshed->>'request_id' is not distinct from snapshot->>'request_id' then
    raise exception 'Input version changed on new request for identical facts';
  end if;
  update fitmatch_vnext.closet_items set wear_comfort='small' where id=closet_id;
  refreshed:=public.fitmatch_fit_evidence_v2(changed_request,product,variant,'B');
  if refreshed->>'input_version' is not distinct from snapshot->>'input_version'
    or refreshed#>>'{garments,0,comfort}' is distinct from 'small' then
    raise exception 'New feedback did not invalidate input version';
  end if;
  snapshot:=refreshed;
  insert into fitmatch_vnext.size_availability_observations
    (id,product_size_id,source_code,availability_status,evidence_fingerprint,observed_at,valid_until)
  values (999,size_id,'uniqlo','SOLD_OUT','new-stock',now(),now()+interval '1 day');
  refreshed:=public.fitmatch_fit_evidence_v2(changed_request,product,variant,'B');
  if refreshed->>'input_version' is not distinct from snapshot->>'input_version'
    or refreshed#>>'{sizes,0,stock}' is distinct from 'soldOut' then
    raise exception 'New stock fact did not invalidate input version';
  end if;
  update fitmatch_vnext.size_availability_observations set valid_until=now()-interval '1 second' where id=999;
  refreshed:=public.fitmatch_fit_evidence_v2(changed_request,product,variant,'B');
  if refreshed#>>'{sizes,0,stock}' is distinct from 'unknown' then
    raise exception 'Expired inventory was asserted as current';
  end if;
  begin
    perform public.fitmatch_fit_evidence_v2(request_id,product,wrong_variant,'B');
    raise exception 'Unrelated product variant accepted';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('fitmatch.fixture_owner',unrelated::text,true);
  other_snapshot:=public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
  if other_snapshot->>'owner_id' is distinct from unrelated::text or
    other_snapshot#>>'{garments,0,id}' is not distinct from closet_id::text or
    other_snapshot->>'input_version' is not distinct from snapshot->>'input_version' then
    raise exception 'Foreign owner was exposed or shared the input version';
  end if;
  perform set_config('fitmatch.fixture_owner','',true);
  begin
    perform public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
    raise exception 'Anonymous evidence accepted';
  exception when insufficient_privilege then null;
  end;
  perform set_config('fitmatch.fixture_owner',owner::text,true);
  perform set_config('fitmatch.fixture_jwt','{"is_anonymous":true}',true);
  begin
    perform public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
    raise exception 'Anonymous Auth session accepted';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon','public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text)','execute')
    or has_function_privilege('service_role','public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text)','execute')
    or not has_function_privilege('authenticated','public.fitmatch_fit_evidence_v2(uuid,uuid,uuid,text)','execute') then
    raise exception 'Incorrect RPC execute ACL';
  end if;

  raise notice 'PASS fit evidence v2: exact owner and target, partial and incompatible rows, all option IDs, no side effects, feedback and stock invalidation';
end
$regression$;
-- An app-created linked item has a canonical projection and an independent
-- raw snapshot. Today's product measurements intentionally differ.
savepoint linked;
do $linked$
declare
  item constant uuid := '00000000-0000-4000-8000-000000000201';
  owner constant uuid := '00000000-0000-4000-8000-000000000901';
  product constant uuid := '00000000-0000-4000-8000-000000000001';
  variant constant uuid := '00000000-0000-4000-8000-000000000019';
  receipt constant uuid := '00000000-0000-4000-8000-000000000662';
  request constant uuid := '00000000-0000-4000-8000-000000000663';
  linked jsonb;
  original jsonb;
  test_case text;
  expected int;
begin
  perform set_config('fitmatch.fixture_owner',owner::text,true);
  perform set_config('fitmatch.fixture_jwt','{"is_anonymous":false}',true);
  original:=public.fitmatch_fit_evidence_v2(request,product,variant,'B');
  update fitmatch_vnext.closet_items set source_code_snapshot=null,measurement_mode='CANONICAL'
    where id=item;
  update fitmatch_vnext.closet_item_measurements set source_measurement_code=null
    where closet_item_id=item;
  insert into fitmatch_vnext.product_ingestion_receipts
    (id,product_id,source_code,source_product_key,processing_status)
    select receipt,id,source_code,source_product_key,'PROCESSED' from fitmatch_vnext.products where id=product;
  insert into fitmatch_vnext.closet_item_source_measurement_snapshots
    (closet_item_id,source_observation_id,product_id,product_variant_id,product_size_id,source_measurement_count)
    select id,receipt,product_id,product_variant_id,product_size_id,4
    from fitmatch_vnext.closet_items where id=item;
  insert into fitmatch_vnext.closet_item_source_measurements
    (closet_item_id,raw_measurement_key,source_code,parser_code,raw_code,raw_label,raw_value,raw_unit_code,resolution_status)
    select item,raw_code,'uniqlo','fixture-parser',raw_code,raw_code,reference_value,'cm','UNMAPPED'
      from fixture_axes;
  linked:=public.fitmatch_fit_evidence_v2(request,product,variant,'B');
  if linked is distinct from original or jsonb_array_length(linked#>'{garments,0,normalized_measurements}') is distinct from 4 then
    raise exception 'Split snapshot did not restore exactly the legacy four verified observations';
  end if;
  foreach test_case in array array['wrong_variant','wrong_size','unprocessed','incomplete','unit','value','wrong_source',
      'ambiguous','unknown_method','other_owner','manual'] loop
    begin
      expected:=3;
      case test_case
      when 'wrong_variant' then
        update fitmatch_vnext.closet_item_source_measurement_snapshots set product_variant_id=variant where closet_item_id=item;
        expected:=0;
      when 'wrong_size' then
        update fitmatch_vnext.closet_item_source_measurement_snapshots set product_size_id=null where closet_item_id=item;
        expected:=0;
      when 'unprocessed' then
        update fitmatch_vnext.product_ingestion_receipts set processing_status='PENDING' where id=receipt;
        expected:=0;
      when 'incomplete' then
        update fitmatch_vnext.closet_item_source_measurement_snapshots set source_measurement_count=5 where closet_item_id=item;
        expected:=0;
      when 'unit' then
        update fitmatch_vnext.closet_item_source_measurements set raw_unit_code='in' where closet_item_id=item and raw_code='body-width';
      when 'value' then
        update fitmatch_vnext.closet_item_source_measurements set raw_value=raw_value+1 where closet_item_id=item and raw_code='body-width';
      when 'wrong_source' then
        update fitmatch_vnext.closet_item_measurements set source_measurement_code_snapshot='fixture.uniqlo.body-length'
          where closet_item_id=item and fitmatch_measurement_code='chest_width';
      when 'ambiguous' then
        insert into fitmatch_vnext.closet_item_source_measurements
          (closet_item_id,raw_measurement_key,source_code,parser_code,raw_code,raw_label,raw_value,raw_unit_code,resolution_status)
          values (item,'conflict','uniqlo','fixture-parser','body-width','body-width',1,'cm','UNMAPPED');
        update fitmatch_vnext.closet_item_source_measurement_snapshots set source_measurement_count=5 where closet_item_id=item;
      when 'unknown_method' then
        update fitmatch_vnext.closet_item_source_measurements set raw_code='unknown',raw_label='unknown' where closet_item_id=item and raw_code='body-width';
      when 'other_owner' then
        perform set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000902',true);
        expected:=4;
      when 'manual' then
        update fitmatch_vnext.closet_item_measurements set value_source='USER_ADJUSTED',value=51
          where closet_item_id=item and fitmatch_measurement_code='chest_width';
        expected:=4;
      end case;
      linked:=public.fitmatch_fit_evidence_v2(request,product,variant,'B');
      if jsonb_array_length(linked#>'{garments,0,normalized_measurements}') is distinct from expected
          or (test_case='other_owner' and (linked->'garments') @> jsonb_build_array(jsonb_build_object('id',item)))
          or (test_case='manual' and not ((linked#>'{garments,0,normalized_measurements}') @>
              '[{"code":"chest_width","value":51,"provenance":"manualCanonical"}]')) then
        raise exception 'Unexpected linked evidence for %',test_case;
      end if;
      raise sqlstate 'P7701'; -- rewind only this fixture change
    exception when sqlstate 'P7701' then null;
    end;
  end loop;
  raise notice 'PASS linked closet evidence: matching historical snapshot, 9 negative cases, ownership and adjustment';
end
$linked$;
rollback to linked;

do $attributes$
declare
  fixture_owner constant uuid := '00000000-0000-4000-8000-000000000901';
  fixture_product constant uuid := '00000000-0000-4000-8000-000000000001';
  fixture_variant constant uuid := '00000000-0000-4000-8000-000000000019';
  request_id constant uuid := '00000000-0000-4000-8000-000000000650';
  receipt constant text := repeat('a',64);
  musinsa_api jsonb := '{
    "contract_version":"fitmatch-retailer-api-v1",
    "source_code":"musinsa",
    "source_product_key":"123456",
    "details":{"data":{"goodsNo":123456,"goodsMaterial":{"materials":[
      {"name":"핏","items":[{"name":"레귤러","isSelected":true},{"name":"슬림","isSelected":false}]},
      {"name":"신축성","items":[{"name":"있음","isSelected":true}]},
      {"name":"두께","items":[{"name":"약간|두꺼움","isSelected":true}]},
      {"name":"어깨 구조","items":[{"name":"임의 문구","isSelected":true}]}
    ]}}}
  }';
  zara_api jsonb := '{
    "contract_version":"fitmatch-retailer-api-v2",
    "identity_scheme":"provider_parent_with_selected_variant",
    "source_code":"zara",
    "source_product_key":"456789",
    "selected_variant_key":"19",
    "details":{"product":{"id":456789,"detail":{"detailedComposition":{"exceptions":[],"parts":[
      {"description":"겉감","areas":[],"microcontents":[],"reinforcements":[],
       "components":[{"material":"면","percentage":"97%"},{"material":"폴리우레탄","percentage":"3%"}]},
      {"description":"안감","areas":[],"microcontents":[],"reinforcements":[],
       "components":[{"material":"폴리에스터","percentage":"40%"}]}
    ]}}}}
  }';
  attributes jsonb;
  unverified jsonb;
  wrong jsonb;
  original_input jsonb;
  updated_input jsonb;
begin
  attributes:=fitmatch_vnext.fit_evidence_retailer_attributes_v2('musinsa','123456','19',musinsa_api);
  if attributes is distinct from '{"fit":{"value":"regular","source":"retailer"},
      "stretch":{"value":"present","source":"retailer"},"thickness":{"value":"somewhatThick","source":"retailer"}}'::jsonb
    then raise exception 'Exact retailer attribute fields were not preserved'; end if;
  if fitmatch_vnext.fit_evidence_retailer_attributes_v2('musinsa','123456','19',
      jsonb_set(musinsa_api,'{details,data,goodsNo}','999999')) is distinct from '{}'::jsonb
    then raise exception 'Other original product ID accepted'; end if;
  wrong:=jsonb_set(musinsa_api,'{details,data,goodsMaterial,materials,0,items,1,isSelected}','true');
  if fitmatch_vnext.fit_evidence_retailer_attributes_v2('musinsa','123456','19',wrong) ? 'fit'
    then raise exception 'Multiple selected attribute choices treated as official'; end if;
  wrong:=jsonb_set(musinsa_api,'{details,data,goodsMaterial,materials,1,items,0,isSelected}','"true"');
  if fitmatch_vnext.fit_evidence_retailer_attributes_v2('musinsa','123456','19',wrong) ? 'stretch'
    then raise exception 'String was used as a typed retailer selection'; end if;
  wrong:=jsonb_set(musinsa_api,'{details,data,goodsMaterial,materials,0,items}','{}');
  if fitmatch_vnext.fit_evidence_retailer_attributes_v2('musinsa','123456','19',wrong) ? 'fit'
    then raise exception 'Non-array items treated as official selection'; end if;

  attributes:=fitmatch_vnext.fit_evidence_retailer_attributes_v2('zara','456789','19',zara_api);
  if jsonb_array_length(attributes->'materials') is distinct from 1
    or attributes#>>'{materials,0,part}' is distinct from 'shell'
    or (attributes#>>'{materials,0,fibers,0,percent}')::numeric is distinct from 97
    or (attributes#>>'{materials,0,fibers,1,percent}')::numeric is distinct from 3
    then raise exception 'Complete shell and incomplete lining were not separated'; end if;
  if fitmatch_vnext.fit_evidence_retailer_attributes_v2('zara','456789','09',zara_api) is distinct from '{}'::jsonb
    then raise exception 'Documented material from a different variant was used'; end if;
  wrong:=jsonb_set(zara_api,'{details,product,detail,detailedComposition,exceptions}','["local composition exception"]');
  if fitmatch_vnext.fit_evidence_retailer_attributes_v2('zara','456789','19',wrong) is distinct from '{}'::jsonb
    then raise exception 'Whole-part material asserted in presence of a composition exception'; end if;

  perform set_config('fitmatch.fixture_owner',fixture_owner::text,true);
  perform set_config('fitmatch.fixture_jwt','{"is_anonymous":false}',true);
  update fitmatch_vnext.products set source_code='musinsa',source_product_key='123456',
      source_extra='{"comparison_measurement_contract":{"effective_value":"SINGLE_COHERENT"}}'::jsonb ||
      jsonb_build_object('latest_ingestion_fingerprint',receipt,'structured_facts',jsonb_build_object('retailer_api',musinsa_api))
    where id=fixture_product;
  update fitmatch_vnext.closet_items set fit_preference_code='regular' where user_id=fixture_owner;
  unverified:=public.fitmatch_fit_evidence_v2(request_id,fixture_product,fixture_variant,'B');
  if unverified->'product_attributes' is distinct from '{}'::jsonb or
      unverified->'user_preference' is distinct from 'null'::jsonb
    then raise exception 'Unprocessed attributes or default legacy preference entered the snapshot'; end if;
  insert into fitmatch_vnext.product_ingestion_receipts
    (product_id,source_code,source_product_key,payload_fingerprint,retailer_facts,processing_status)
  values (fixture_product,'musinsa','123456',receipt,
    jsonb_build_object('structured_facts',jsonb_build_object('retailer_api',musinsa_api)),'PROCESSED');
  original_input:=public.fitmatch_fit_evidence_v2(request_id,fixture_product,fixture_variant,'B');
  if original_input#>>'{product_attributes,fit,value}' is distinct from 'regular'
    or original_input->>'input_version' is not distinct from unverified->>'input_version'
    or original_input#>>'{garments,0,fit}' is distinct from 'regular'
    or original_input->'user_preference' is distinct from 'null'::jsonb
    then raise exception 'Verified attributes and Closet observations were not versioned separately'; end if;

  musinsa_api:=jsonb_set(jsonb_set(musinsa_api,'{details,data,goodsMaterial,materials,0,items,0,isSelected}','false'),
    '{details,data,goodsMaterial,materials,0,items,1,isSelected}','true');
  update fitmatch_vnext.products set
    source_extra=jsonb_set(jsonb_set(source_extra,'{latest_ingestion_fingerprint}',to_jsonb(repeat('b',64))),
      '{structured_facts,retailer_api}',musinsa_api)
    where id=fixture_product;
  insert into fitmatch_vnext.product_ingestion_receipts
    (product_id,source_code,source_product_key,payload_fingerprint,retailer_facts,processing_status)
  values (fixture_product,'musinsa','123456',repeat('b',64),
    jsonb_build_object('structured_facts',jsonb_build_object('retailer_api',musinsa_api)),'PROCESSED');
  updated_input:=public.fitmatch_fit_evidence_v2(request_id,fixture_product,fixture_variant,'B');
  if updated_input#>>'{product_attributes,fit,value}' is distinct from 'slim'
      or updated_input->>'input_version' is not distinct from original_input->>'input_version'
      or updated_input#>>'{garments,0,fit}' is distinct from 'regular'
    then raise exception 'Material retailer attribute change did not invalidate input or altered owned fit'; end if;
  raise notice 'PASS retailer attributes: verified receipt, exact product and option, typed facts, preference isolation and cache invalidation';
end
$attributes$;

rollback;
