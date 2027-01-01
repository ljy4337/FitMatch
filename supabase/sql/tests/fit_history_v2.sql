-- The fixture opens a transaction; the suite rolls it back.
\ir fixtures/fit_decision_v2_setup.sql

create function pg_temp.fit_test_uuid(p_value integer)
returns uuid language sql immutable as $$
  select ('00000000-0000-4000-8000-'||lpad(p_value::text,12,'0'))::uuid
$$;
create function pg_temp.fit_test_snapshot(p_facts jsonb,p_verdict text,p_optional_alt text default null)
returns jsonb language sql immutable as $$
  select jsonb_build_object('schemaVersion','fit_decision_v2',
    'ownerId',p_facts->'owner_id','requestId',p_facts->'request_id','productId',p_facts->'product_id',
    'variantId',p_facts->'variant_id','requestedGroup',p_facts->'requested_group',
    'inputVersion',p_facts->'input_version','sizes',p_facts->'sizes',
    'origin',case when p_verdict is null then 'measurementsOnly' else 'ai' end,
    'state',case when p_verdict is null then 'unavailable' else 'ready' end,
    'decision',case when p_verdict is null then null else
      jsonb_build_object('schemaVersion','fit_decision_v2','verdict',p_verdict,
        'primarySizeID',case when p_verdict in ('recommend','conditional','tryOn') then p_facts#>>'{sizes,0,id}' end,
        'alternativeSizeID',p_optional_alt) end)
$$;
create function pg_temp.fit_test_assert(p_ok boolean,p_message text)
returns void language plpgsql as $$
begin
  if p_ok is distinct from true then raise exception '%',p_message; end if;
end $$;

-- Functional execution as Auth and Edge is checked in the same fixture. Only
-- trusted synthetic setup statements use the fixture superuser.
do $regression$
declare
  owner constant uuid := pg_temp.fit_test_uuid(901);
  other_owner constant uuid := pg_temp.fit_test_uuid(902);
  product constant uuid := pg_temp.fit_test_uuid(1);
  variant constant uuid := pg_temp.fit_test_uuid(19);
  other_variant constant uuid := pg_temp.fit_test_uuid(9);
  affected_closet constant uuid := pg_temp.fit_test_uuid(201);
  request_id uuid;
  observed_input jsonb;
  snapshot jsonb;
  saved jsonb;
  unrelated_json jsonb;
  record_json jsonb;
  grant_id uuid;
  foreign_grant uuid;
  old_grant uuid;
  trace_id uuid;
  ids integer := 0;
  pre_time timestamptz;
  rank text;
  record_id constant uuid := pg_temp.fit_test_uuid(730);
  earlier_record constant uuid := pg_temp.fit_test_uuid(731);
  wrong_color_record constant uuid := pg_temp.fit_test_uuid(732);
  foreign_record constant uuid := pg_temp.fit_test_uuid(733);
begin
  perform pg_temp.fit_test_assert(not has_function_privilege('anon','public.fitmatch_fit_history_v2(integer)','execute'),
    'anon has history execute');
  perform pg_temp.fit_test_assert(not has_function_privilege('authenticated','public.fitmatch_fit_stage_v2(uuid,uuid,jsonb)','execute'),
    'ordinary caller can stage an arbitrary decision');
  perform pg_temp.fit_test_assert(not has_function_privilege('authenticated','public.fitmatch_fit_claim_v2(uuid,uuid,uuid,text,uuid,integer,boolean,boolean)','execute'),
    'ordinary caller can claim model requests for arbitrary accounts');
  perform pg_temp.fit_test_assert(has_function_privilege('service_role','public.fitmatch_fit_stage_v2(uuid,uuid,jsonb)','execute'),
    'Edge cannot stage validated results');
  perform pg_temp.fit_test_assert(not has_table_privilege('authenticated','fitmatch_vnext.fit_results_v2','update,insert,delete'),
    'ordinary caller can modify saved history');
  perform pg_temp.fit_test_assert(not has_table_privilege('service_role','fitmatch_vnext.fit_results_v2','update,insert,delete'),
    'Edge can bypass staging and immutable transition contract');

  perform set_config('fitmatch.fixture_owner',owner::text,true);
  perform set_config('fitmatch.fixture_jwt','{"is_anonymous":true}',true);
  begin
    perform public.fitmatch_fit_grant_v2();
    raise exception 'anonymous Auth session accepted for consent';
  exception when insufficient_privilege then null;
  end;
  perform set_config('fitmatch.fixture_jwt','{"is_anonymous":false}',true);
  set local role authenticated;
  grant_id:=public.fitmatch_fit_grant_v2();
  perform pg_temp.fit_test_assert(grant_id=public.fitmatch_fit_grant_v2(),'repeat grant changed version');
  reset role;

  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(710),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(760),100)->>'kind'='disabled','disabled cold start permitted an AI claim');
  update fitmatch_vnext.fit_budget_v2 set enabled=true,user_daily=16,monthly_calls=40,monthly_tokens=10000;
  perform set_config('fitmatch.fixture_owner',other_owner::text,true);
  foreign_grant:=public.fitmatch_fit_grant_v2();
  perform set_config('fitmatch.fixture_owner',owner::text,true);
  pre_time:=clock_timestamp();

  foreach rank in array array['recommend','conditional','tryOn','hold','insufficientEvidence'] loop
    ids:=ids+1;
    request_id:=pg_temp.fit_test_uuid(700+ids);
    observed_input:=public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
    snapshot:=pg_temp.fit_test_snapshot(observed_input,rank);
    set local role service_role;
    perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,snapshot) is not distinct from snapshot,
      'first Edge staging rejected '||rank);
    perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,snapshot) is not distinct from snapshot,
      'duplicate Edge staging altered '||rank);
    perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,jsonb_set(snapshot,'{decision,verdict}',
      to_jsonb(case when rank='hold' then 'tryOn' else 'hold' end))) is null,
      'a second verdict replaced a staged result');
    reset role;
    set local role authenticated;
    perform pg_temp.fit_test_assert(not exists(select 1 from jsonb_array_elements(public.fitmatch_fit_history_v2()) e
      where (e->>'requestId')::uuid=request_id),'unaccepted stage visible in history');
    perform pg_temp.fit_test_assert(not public.fitmatch_fit_save_v2(request_id,repeat('f',64)),'accepted incorrect input version');
    perform pg_temp.fit_test_assert(public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'save failed for '||rank);
    perform pg_temp.fit_test_assert(public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'duplicate save failed for '||rank);
    select e into strict saved from jsonb_array_elements(public.fitmatch_fit_history_v2()) e
      where (e->>'requestId')::uuid=request_id;
    perform pg_temp.fit_test_assert(saved->'decision'=snapshot->'decision' and saved->>'origin'='ai',
      'history changed exact final purchase decision '||rank);
    reset role;
  end loop;
  perform pg_temp.fit_test_assert(jsonb_array_length(public.fitmatch_fit_history_v2())=5,'repeat saves created duplicates');

  -- A different color of the very same catalog product stays a distinct request.
  request_id:=pg_temp.fit_test_uuid(706);
  observed_input:=public.fitmatch_fit_evidence_v2(request_id,product,other_variant,'B');
  snapshot:=pg_temp.fit_test_snapshot(observed_input,'conditional');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,snapshot)=snapshot,'other color stage failed');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'other color save failed');
  perform pg_temp.fit_test_assert((select count(distinct e->>'variantId') from jsonb_array_elements(public.fitmatch_fit_history_v2()) e)=2,
    'history merged separate variants of the same product');

  insert into fitmatch_vnext.comparisons (id,user_id,client_comparison_id,target_product_id,target_variant_id,result_status,created_at)
  values
    (pg_temp.fit_test_uuid(740),owner,record_id,product,variant,'COMPLETED',clock_timestamp()),
    (pg_temp.fit_test_uuid(741),owner,earlier_record,product,variant,'COMPLETED',pre_time-interval '1 second'),
    (pg_temp.fit_test_uuid(742),owner,wrong_color_record,product,other_variant,'COMPLETED',clock_timestamp()),
    (pg_temp.fit_test_uuid(743),other_owner,foreign_record,product,variant,'COMPLETED',clock_timestamp());
  request_id:=pg_temp.fit_test_uuid(701);
  perform pg_temp.fit_test_assert(public.fitmatch_fit_link_direct_v2(request_id,record_id),'exact client comparison ID did not link');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_link_direct_v2(request_id,record_id),'idempotent link failed');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_link_direct_v2(pg_temp.fit_test_uuid(702),record_id),'same direct comparison relinked');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_link_direct_v2(request_id,pg_temp.fit_test_uuid(740)),
    'server row ID substituted for exact client comparison ID');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_link_direct_v2(request_id,earlier_record),'old independent record linked');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_link_direct_v2(request_id,wrong_color_record),'record of another color linked');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_link_direct_v2(request_id,foreign_record),'record of another owner linked');
  select e into strict record_json from jsonb_array_elements(public.fitmatch_fit_history_v2()) e
    where (e->>'requestId')::uuid=request_id;
  perform pg_temp.fit_test_assert(record_json->'directRecordIds'=jsonb_build_array(record_id),'history lost exact comparison linkage');
  begin
    update fitmatch_vnext.fit_results_v2 set snapshot=jsonb_set(fit_results_v2.snapshot,'{decision,verdict}','"hold"')
    where owner_id=owner and fit_results_v2.request_id=pg_temp.fit_test_uuid(701);
    raise exception 'snapshot update permitted';
  exception when raise_exception then
    if sqlerrm<>'immutable analysis' then raise; end if;
  end;
  perform set_config('fitmatch.fixture_owner',other_owner::text,true);
  unrelated_json:=public.fitmatch_fit_history_v2();
  perform pg_temp.fit_test_assert(unrelated_json='[]'::jsonb,'other account saw saved judgments');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_hide_v2(request_id) is null,'other account hid result');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_link_direct_v2(request_id,record_id),'other account saw direct link');
  perform set_config('fitmatch.fixture_owner',owner::text,true);
  perform pg_temp.fit_test_assert(public.fitmatch_fit_hide_v2(request_id)=request_id,'hide did not confirm exact record');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_hide_v2(request_id)=request_id,'repeated hide changed behavior');
  perform pg_temp.fit_test_assert(jsonb_array_length(public.fitmatch_fit_history_v2())=5,'hidden row still appears or neighbor removed');
  perform pg_temp.fit_test_assert((select count(*) from fitmatch_vnext.comparisons where client_comparison_id=record_id)=1,
    'hiding analysis erased detail record');

  -- Pending requests join the first call; completed work caches only validated model output.
  request_id:=pg_temp.fit_test_uuid(710);
  trace_id:=pg_temp.fit_test_uuid(760);
  set local role service_role;
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,request_id,foreign_grant,repeat('a',64),trace_id,100)->>'kind'='consentRequired',
    'foreign grant approved');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,request_id,grant_id,repeat('a',64),trace_id,100)->>'kind'='granted',
    'initial claim denied');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,request_id,grant_id,repeat('b',64),trace_id,100)->>'kind'='stale',
    'stale request ID reused with another snapshot');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,request_id,grant_id,repeat('a',64),trace_id,100)->>'kind'='pending',
    'same request was double billed');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(711),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(761),100,true)->>'kind'='pending','fresh duplicate bypassed existing in-flight work');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_finish_v2(other_owner,trace_id,'ready','{"fixture":"response"}',27),
    'foreign owner finished another owner call');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_finish_v2(owner,trace_id,'ready','{"fixture":"response"}',27),
    'provider finish failed');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_finish_v2(owner,trace_id,'ready','{"fixture":"forged"}',35),
    'duplicate model finish changed cache');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(711),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(761),100)->'value'='{"fixture":"response"}'::jsonb,'cache reuse lost the validated result');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(712),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(762),100,true)->>'kind'='granted','explicit reanalysis could not bypass the old cache');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_finish_v2(owner,pg_temp.fit_test_uuid(762),'providerError',null,null),
    'provider failure could not close claim');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(712),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(762),100)->>'kind'='duplicate','failed request ID was silently model-retried');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(718),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(769),100,false,true)->>'kind'='duplicate',
    'a follower triggered a second model invocation after the leader failed');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(713),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(763),100,true)->>'kind'='granted','fresh ID did not permit explicit retry');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(other_owner,pg_temp.fit_test_uuid(711),foreign_grant,repeat('a',64),
    pg_temp.fit_test_uuid(764),100)->>'kind'='granted','result or in-flight claim crossed account boundary');
  reset role;
  perform pg_temp.fit_test_assert((select token_debit from fitmatch_vnext.fit_calls_v2 where fit_calls_v2.trace_id=pg_temp.fit_test_uuid(760))=27,
    'verified token usage did not replace initial debit');

  update fitmatch_vnext.fit_budget_v2 set user_daily=3;
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(714),grant_id,repeat('b',64),
    pg_temp.fit_test_uuid(765),100)->>'kind'='quota','per-owner quota allowed extra paid model call');
  update fitmatch_vnext.fit_budget_v2 set user_daily=16,monthly_tokens=1;
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(715),grant_id,repeat('b',64),
    pg_temp.fit_test_uuid(766),100)->>'kind'='quota','monthly token quota allowed extra paid model call');
  update fitmatch_vnext.fit_budget_v2 set monthly_tokens=10000,monthly_calls=4;
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(716),grant_id,repeat('b',64),
    pg_temp.fit_test_uuid(767),100)->>'kind'='quota','monthly call quota allowed extra paid model call');

  request_id:=pg_temp.fit_test_uuid(707);
  observed_input:=public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
  snapshot:=pg_temp.fit_test_snapshot(observed_input,'tryOn');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,snapshot)=snapshot,'revocation fixture failed to stage');
  old_grant:=grant_id;
  perform pg_temp.fit_test_assert(public.fitmatch_fit_revoke_v2(),'consent not revoked');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'late result saved after revoke');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_finish_v2(owner,pg_temp.fit_test_uuid(763),'ready','{"late":true}',25),
    'cannot finish prior paid reservation after revoke');
  perform pg_temp.fit_test_assert((select model_result from fitmatch_vnext.fit_calls_v2 where fit_calls_v2.trace_id=pg_temp.fit_test_uuid(763)) is null,
    'revoked in-flight response entered cache');
  grant_id:=public.fitmatch_fit_grant_v2();
  perform pg_temp.fit_test_assert(grant_id is distinct from old_grant,'regrant revived revoked consent version');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'old stage revived after regrant');

  request_id:=pg_temp.fit_test_uuid(708);
  observed_input:=public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
  snapshot:=pg_temp.fit_test_snapshot(observed_input,'tryOn');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,snapshot)=snapshot,'stale-input fixture failed to stage');
  update fitmatch_vnext.closet_items set wear_fit='over' where id=affected_closet;
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'changed Closet accepted stale judgment');

  request_id:=pg_temp.fit_test_uuid(709);
  observed_input:=public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
  snapshot:=pg_temp.fit_test_snapshot(observed_input,'tryOn');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,snapshot)=snapshot,'emergency fixture failed to stage');
  update fitmatch_vnext.fit_budget_v2 set enabled=false;
  perform pg_temp.fit_test_assert(public.fitmatch_fit_claim_v2(owner,pg_temp.fit_test_uuid(717),grant_id,repeat('a',64),
    pg_temp.fit_test_uuid(768),100)->>'kind'='disabled','emergency flag allowed new or cached model judgment');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,grant_id,snapshot) is null,'disabled service restaged model judgment');
  perform pg_temp.fit_test_assert(not public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'disabled service accepted late judgment');
  perform pg_temp.fit_test_assert(jsonb_array_length(public.fitmatch_fit_history_v2())=5,'rollback removed saved AI decisions');

  request_id:=pg_temp.fit_test_uuid(719);
  observed_input:=public.fitmatch_fit_evidence_v2(request_id,product,variant,'B');
  snapshot:=pg_temp.fit_test_snapshot(observed_input,null);
  perform pg_temp.fit_test_assert(public.fitmatch_fit_stage_v2(owner,null,snapshot)=snapshot,'emergency disabled the measurement snapshot path');
  perform pg_temp.fit_test_assert(public.fitmatch_fit_save_v2(request_id,snapshot->>'inputVersion'),'measurements-only save failed while AI disabled');
  select e into strict saved from jsonb_array_elements(public.fitmatch_fit_history_v2()) e
    where (e->>'requestId')::uuid=request_id;
  perform pg_temp.fit_test_assert(saved->'decision'='null'::jsonb and saved->>'origin'='measurementsOnly',
    'measurement-only history manufactured final purchase decision');
  raise notice 'PASS fit history v2: all decisions and replay, exact links and hiding, owner and role separation, coalescing and cache, retry and quotas, consent lifecycle and emergency rollback';
end
$regression$;

rollback;
select to_regclass('fitmatch_vnext.fit_results_v2') is null as fit_history_fixture_rolled_back;
