-- Local Unix socket only. Run after the 89e16df QA comparison regression on
-- PostgreSQL 17, with disposable roles anon, authenticated and service_role.
\set ON_ERROR_STOP on
select current_database()='fitmatch_qa_regression' and inet_server_addr() is null
  and current_setting('server_version_num')::int >= 170000 as disposable \gset
\if :disposable
\else
  \quit 1
\endif
set client_min_messages=warning;
begin;
create table auth.users(id uuid primary key);
insert into auth.users select distinct user_id from fitmatch_vnext.closet_items;
alter table fitmatch_vnext.closet_items add column wear_comfort text,add column wear_fit text;
delete from fitmatch_vnext.active_user_size_recoveries;
grant usage on schema fitmatch_vnext to authenticated;
\ir ../../migrations/20261223101000_personal_size_v1.sql
\ir ../../migrations/20261223220200_personal_size_sensitivity.sql
\ir ../../migrations/20261223224500_single_size_purchase.sql
\ir ../../migrations/20261223225500_personal_size_known_fit.sql
\ir ../../migrations/20261226152300_wardrobe_balance.sql
select set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000901',false);
update fitmatch_vnext.closet_items set wear_comfort='good',wear_fit='over' where id='00000000-0000-4000-8000-000000000201';
set local role authenticated;
do $test$
declare
  p uuid:='00000000-0000-4000-8000-000000000001';
  v uuid:='00000000-0000-4000-8000-000000000019';
  req uuid:='00000000-0000-4000-8000-000000000301';
  r jsonb;
begin
  r:=public.fitmatch_personal_size_v1(req,p,v,'B');
  assert r->>'status'='recommended' and jsonb_array_length(r->'used_ids')=1 and jsonb_array_length(r->'results')=7;
  assert r#>>'{garments,0,fit}'='over' and r#>>'{results,0,score}'='98';
  assert jsonb_array_length(r#>'{results,0,metrics}')=4 and r->>'color'='19';
  assert public.fitmatch_personal_size_v1(req,p,v,'B')=r;
  assert public.fitmatch_personal_size_history_v1()->0=r;
  assert not has_table_privilege('authenticated','fitmatch_vnext.personal_size_history','SELECT');
  assert not has_function_privilege('anon','public.fitmatch_personal_size_v1(uuid,uuid,uuid,text)','execute');
  assert not has_function_privilege('authenticated','fitmatch_vnext.personal_size_decide_v1(text,text,jsonb,jsonb)','execute');
  begin
    perform public.fitmatch_personal_size_v1(req,p,gen_random_uuid(),'B');
    raise exception 'wrong id accepted';
  exception when others then if sqlerrm<>'Request identity mismatch' then raise; end if; end;
  begin
    perform public.fitmatch_personal_size_v1(gen_random_uuid(),p,gen_random_uuid(),'B');
    raise exception 'wrong variant accepted';
  exception when others then if sqlerrm<>'Invalid target' then raise; end if; end;
end
$test$;
reset role;
-- The exact link must complete personal sizing with no requested group.
-- Keep the original explicit-group regression and frozen history unchanged.
savepoint auto_link;
\ir ../../migrations/20261223220000_auto_retailer_groups.sql
insert into fitmatch_catalog.source_category_comparison_groups
  (policy_version,source_code,source_category_key,group_code,disposition,category_path)
values ('retailer-comparison-groups-v3-seven-20260911','uniqlo','fixture:auto-down','B','COMPARABLE',
  array['MEN','아우터','다운 & 패딩','심리스']);
set local role authenticated;
do $test$
declare
  p uuid:='00000000-0000-4000-8000-000000000001';
  v uuid:='00000000-0000-4000-8000-000000000019';
  req uuid:=gen_random_uuid();
  r jsonb;
begin
  r:=public.fitmatch_personal_size_v1(req,p,v);
  assert r->>'requested_group' is null and r->>'group_code'='B' and r->>'status'='recommended',r->>'status';
  assert r->>'color'='19' and jsonb_array_length(r->'results')=7 and r#>>'{results,0,score}'='98';
  assert r->'sensitivity' is null and public.fitmatch_personal_size_v1(req,p,v)=r;
  assert public.fitmatch_personal_size_history_v1()@>jsonb_build_array(r);
end
$test$;
rollback to auto_link;
-- Same retailer and label cannot authorize a changed basis. A different
-- retailer can still use the already verified canonical garment width.
do $test$
declare
  owned uuid:='00000000-0000-4000-8000-000000000201';
  target uuid:='00000000-0000-4000-8000-000000000102';
  canon jsonb;
  wrong jsonb;
  proof jsonb;
begin
  canon:=fitmatch_vnext.canonical_measurements_for_session_group(target,
    fitmatch_vnext.comparison_target_context('00000000-0000-4000-8000-000000000001',
      '00000000-0000-4000-8000-000000000019','B')->'effective_classification');
  select jsonb_set(canon,'{measurements}',jsonb_agg(case when m->>'fitmatch_measurement_code'='back_length'
    then m||jsonb_build_object('basis_code','front_shoulder_to_hem') else m end)) into wrong
  from jsonb_array_elements(canon->'measurements') m;
  proof:=fitmatch_vnext.comparison_evidence_20260908(owned,'unclassified_outerwear',wrong);
  assert jsonb_array_length(proof)=3 and not exists(select from jsonb_array_elements(proof) m
      where m->>'measurement_code'='back_length');
  update fitmatch_vnext.closet_items set product_id='00000000-0000-4000-8000-000000000002',
    product_variant_id='00000000-0000-4000-8000-000000000020',
    product_size_id='00000000-0000-4000-8000-000000000120' where id=owned;
  update fitmatch_vnext.products set source_code='musinsa' where id='00000000-0000-4000-8000-000000000002';
  update fitmatch_vnext.closet_item_measurements set source_measurement_code='fixture.other.body-width'
    where closet_item_id=owned and fitmatch_measurement_code='chest_width';
  proof:=fitmatch_vnext.comparison_evidence_20260908(owned,'unclassified_outerwear',canon);
  assert exists(select from jsonb_array_elements(proof) m where m->>'measurement_code'='chest_width'
    and m->>'basis_code'='chest_pit_to_pit');
end
$test$;
create temp table frozen as select snapshot from fitmatch_vnext.personal_size_history;
update fitmatch_vnext.closet_items set wear_comfort='small',deleted_at=now() where id='00000000-0000-4000-8000-000000000201';
do $test$
begin
  assert public.fitmatch_personal_size_history_v1()->0=(select snapshot from frozen);
  assert public.fitmatch_personal_size_v1(gen_random_uuid(),'00000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000019','B')->>'status'='no_garments';
  perform set_config('fitmatch.fixture_owner','00000000-0000-4000-8000-000000000902',true);
  assert public.fitmatch_personal_size_history_v1()='[]'::jsonb;
  perform set_config('fitmatch.fixture_owner','',true);
  begin
    perform public.fitmatch_personal_size_history_v1();
    raise exception 'signed out access';
  exception when insufficient_privilege then null; end;
end
$test$;

-- Reproduction with anonymized QA measurements. IDs and fit signals are synthetic.
create temp table chart(n int, label text, chest numeric,back numeric,shoulder numeric,sleeve numeric);
insert into chart values
 (1,'S',60,64.5,55,85),(2,'M',63,66.5,56.5,87.5),(3,'L',66,68.5,58,90),
 (4,'XL',70,71.5,60,92.5),(5,'XXL',74,72.5,62,93.5),(6,'3XL',78,73.5,64,94.5),(7,'4XL',82,74.5,66,95.5);
create temp table garments(n int,comfort text,fit text,chest numeric,back numeric,shoulder numeric,sleeve numeric);
insert into garments values (1,null,null,65,67,54,null),(2,null,null,74,77,58,92),
  (3,null,null,78,78,60,93),(4,null,null,70,76,56,91);
create function pg_temp.run_size() returns jsonb language sql as $$
 with sizes as (select *,md5('size'||n)::uuid id from chart)
 select fitmatch_vnext.personal_size_decide_v1('B','comparison_group_outerwear',
   (select jsonb_agg(jsonb_build_object('id',id,'label',label)) from sizes),
   coalesce((select jsonb_agg(jsonb_build_object('id',md5('item'||a.n)::uuid,
     'comfort',a.comfort,'fit',a.fit,'measurements',(
       select jsonb_agg(jsonb_build_object('size_id',s.id,'code',m.code,'basis',m.basis,
         'unit','cm','mode','CANONICAL','owned',m.owned,'target',m.target,'weight',m.weight))
       from sizes s cross join lateral (values
        ('chest_width','chest_pit_to_pit',a.chest,s.chest,1.5),
        ('back_length','back_neck_to_hem',a.back,s.back,0.8),
        ('shoulder_width','shoulder_seam_to_seam',a.shoulder,s.shoulder,1.1),
        ('sleeve_center_back_length','sleeve_center_back_to_cuff',a.sleeve,s.sleeve,1)
       ) m(code,basis,owned,target,weight) where m.owned is not null and m.target is not null
     ))) from garments a),'[]'))
$$;
do $test$
declare r jsonb;
begin
  assert fitmatch_vnext.personal_size_core_v1('C',array['hip_width','waist_width','outseam']);
  assert not fitmatch_vnext.personal_size_core_v1('D',array['waist_width','total_length']);
  assert not fitmatch_vnext.personal_size_core_v1('E',array['chest_width','total_length']);
  assert not fitmatch_vnext.personal_size_core_v1('G',array['chest_width','total_length']);
  r:=pg_temp.run_size();
  assert r->>'status'='reference' and jsonb_array_length(r->'axes')=3 and jsonb_array_length(r->'used_ids')=4;
  assert r->>'decision_method'='wardrobe-distance-v1' and r->'sensitivity' is null;
  assert r->>'selected_size_id'=md5('size4')::uuid::text and r#>>'{results,0,label}'='XL';
  assert round((r#>>'{results,0,wardrobe_distance}')::numeric,2)=4.08;
  assert r#>>'{results,1,label}'='XXL' and round((r#>>'{results,1,wardrobe_distance}')::numeric,2)=4.61;
  assert r#>>'{results,0,score}'='85' and r#>>'{results,1,score}'='83';
  assert jsonb_array_length(r->'matches')=4, r->'matches';
  assert not exists(select from (values (1,2),(2,5),(3,6),(4,4)) t(item,sz)
    where not exists(select from jsonb_array_elements(r->'matches') m
      where m->>'id'=md5('item'||item)::uuid::text and m->>'size_id'=md5('size'||sz)::uuid::text));
  -- E486176 05 public size chart and the four de-identified QA outerwear examples.
  update chart set chest=(array[57,60,63,67,71,75,79])[n],
    back=(array[67,69,71,74,75,76,77])[n], shoulder=(array[44,45.5,47,49,51,53,55])[n],
    sleeve=(array[84,86.5,89,91.5,92.5,93.5,94.5])[n];
  r:=pg_temp.run_size();
  raise notice 'parka %',r->>'status';
  assert r->>'status'='reference' and r#>>'{results,0,label}'='3XL',r->>'status';
  assert r->>'selected_size_id'=md5('size6')::uuid::text and r#>>'{balance,nearby_count}'='2';
  assert r#>>'{balance,method}'='wardrobe-balance-v1' and r->>'decision_method' is null;
  assert r#>>'{results,0,score}'=r#>>'{results,1,score}' and r#>>'{results,1,label}'='XXL';
  assert round((r#>>'{results,0,balance_distance}')::numeric,2)=4.10;
  assert round((r#>>'{results,1,balance_distance}')::numeric,2)=4.64;
  assert not exists(select from jsonb_array_elements(r->'results') a where a->>'wardrobe_distance' is not null);
  assert exists(select from jsonb_array_elements(r#>'{results,0,metrics}') a where a->>'code'='shoulder_width'
    and a->>'warning'='true' and (a->>'delta')::numeric=-4);
  -- Neither item order nor the storefront order may decide the winner.
  update chart set chest=75,back=76,shoulder=53 where n=5;
  assert pg_temp.run_size()->>'selected_size_id' is null;
  update chart set chest=(array[60,63,66,70,74,78,82])[n],
    back=(array[64.5,66.5,68.5,71.5,72.5,73.5,74.5])[n], shoulder=(array[55,56.5,58,60,62,64,66])[n],
    sleeve=(array[85,87.5,90,92.5,93.5,94.5,95.5])[n];
  -- A real tie, no width support, or a length beyond the wardrobe must not win.
  update chart set chest=70,back=71.5,shoulder=60 where n=5;
  assert pg_temp.run_size()->>'selected_size_id' is null;
  update chart set chest=74,back=72.5,shoulder=62 where n=5;
  update garments set chest=case when n in (1,4) then 55 else 89 end;
  assert pg_temp.run_size()->>'selected_size_id' is null;
  update garments set chest=(array[65,74,78,70])[n],back=back+20;
  assert pg_temp.run_size()->>'selected_size_id' is null;
  update garments set back=back-20;
  update garments set comfort='good' where n=1;
  r:=pg_temp.run_size();
  assert r->>'status'='recommended' and r#>>'{results,0,label}'='M' and jsonb_array_length(r->'used_ids')=1;
  update garments set comfort=case when n=1 then 'small' else 'large' end;
  assert pg_temp.run_size()->>'status'='direction_only';
  update garments set fit='regular',comfort=null,chest=69+n*0.5,back=71,shoulder=60;
  r:=pg_temp.run_size();
  assert r->>'status'='reference' and r#>>'{results,0,label}'='XL' and jsonb_array_length(r#>'{results,0,metrics}')=3;
  update garments set fit='over' where n=1;
  assert pg_temp.run_size()->>'status'='mixed_fit';
  update garments set comfort='good';
  update garments set chest=74,back=72.5,shoulder=62 where n=1;
  r:=pg_temp.run_size();
  assert r->>'status'='recommended' and jsonb_array_length(r->'used_ids')=3;
  assert r->>'selected_size_id'=md5('size4')::uuid::text and r#>>'{excluded,0,reason}'='other_fit';
  assert jsonb_array_length(r->'matches')=3; -- no comparable sleeve
  update garments set sleeve=93.5 where n=1;
  r:=pg_temp.run_size();
  assert exists(select from jsonb_array_elements(r->'matches') m
    where m->>'id'=md5('item1')::uuid::text and m->>'size_id'=md5('size5')::uuid::text);
  update garments set fit=null where n=1;
  r:=pg_temp.run_size();
  assert r->>'status'='recommended' and jsonb_array_length(r->'used_ids')=3;
  assert r#>>'{excluded,0,reason}'='fit_unset';
  assert not exists(select from jsonb_array_elements(r->'matches') m where m->>'id'=md5('item1')::uuid::text),
    'unrecorded fit cited as a second fit';
  update garments set fit='over' where n in (1,2);
  assert pg_temp.run_size()->>'status'='mixed_fit';
  update garments set sleeve=null where n=1;
  update garments set fit='over',chest=69+n*0.5,back=71,shoulder=60;
  r:=pg_temp.run_size();
  assert r->>'status'='recommended' and jsonb_array_length(r->'used_ids')=4;
  assert (r#>>'{results,0,metrics,0,center}')::numeric=70.25;
  update garments set chest=90 where n=4;
  r:=pg_temp.run_size();
  assert jsonb_array_length(r->'used_ids')=3 and r#>>'{excluded,0,reason}'='outlier';
  update chart set shoulder=null where n=4;
  assert not exists(select from jsonb_array_elements(pg_temp.run_size()->'results') r0
    where jsonb_array_length(r0->'metrics')<>2);
  update chart set back=null where n=4;
  assert pg_temp.run_size()->>'status'='missing_core';
  update chart set back=71, shoulder=60, chest=70;
  assert pg_temp.run_size()->>'status'='tie';
  delete from garments where n<>1;
  update garments set comfort=null;
  assert pg_temp.run_size()->>'status'='unrated_single';
  update garments set comfort='good',chest=70,back=71,shoulder=60;
  update chart set shoulder=63,chest=70+n;
  assert exists(select from jsonb_array_elements(pg_temp.run_size()#>'{results,0,metrics}') a
    where a->>'code'='shoulder_width' and a->>'warning'='true');
  update chart set shoulder=80;
  assert pg_temp.run_size()->>'status'='large_difference';
  delete from garments;
  assert pg_temp.run_size()->>'status'='no_garments';
end
$test$;
\ir qa_ai_personas.sql
rollback;
\echo PASS personal size, exact target, A-F, profile, dispersion, outliers, missing core, equal axes, tie, warnings, history, access
