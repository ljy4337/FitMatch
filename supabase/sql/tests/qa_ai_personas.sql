-- Included by personal_size_v1.sql, inside its rollback-only isolated fixture.
-- All profiles see ONE identical synthetic top, using three explicit additional
-- wearable examples (fit dimensions cannot come from taste or browsing).
create temp table ai_personas(persona text,fit text,chest numeric,back numeric,shoulder numeric,expected text);
insert into ai_personas values
  ('A','over',62,72,56,'XL'),
  ('B','regular',52,66,46,'M'),
  ('C','semi_over',57,69,51,'L'),
  ('D',null,null,null,null,null),('E',null,null,null,null,null);

create temp table ai_size_results as
with sizes as (
  select md5(label)::uuid id,*
  from (values ('M',52,66,46),('L',57,69,51),('XL',62,72,56)) t(label,chest,back,shoulder)
)
select p.persona,p.expected,fitmatch_vnext.personal_size_decide_v1('A','comparison_group_top',
  (select jsonb_agg(jsonb_build_object('id',id,'label',label)) from sizes),
  case when p.fit is null then '[]'::jsonb else
    jsonb_build_array(jsonb_build_object('id',md5('owned-'||p.persona)::uuid,
      'comfort','good','fit',p.fit,'measurements',(
       select jsonb_agg(jsonb_build_object('size_id',s.id,'code',m.code,'basis',m.basis,
         'unit','cm','mode','CANONICAL','owned',m.owned,'target',m.target,'weight',m.weight))
       from sizes s cross join lateral (values
        ('chest_width','chest_pit_to_pit',p.chest,s.chest,1.5),
        ('back_length','back_neck_to_hem',p.back,s.back,0.8),
        ('shoulder_width','shoulder_seam_to_seam',p.shoulder,s.shoulder,1.1)
       ) m(code,basis,owned,target,weight)
    ))) end) decision from ai_personas p;
select persona, decision->>'status' decision,decision#>>'{results,0,label}' chosen,
       decision#>>'{results,0,score}' similarity from ai_size_results order by persona;
do $$
begin
 assert (select count(*) from ai_size_results)=5;
 assert not exists(select from ai_size_results where
   case when expected is null then decision->>'status' is distinct from 'no_garments'
        else decision->>'status' is distinct from 'recommended'
             or decision#>>'{results,0,label}' is distinct from expected
             or decision#>>'{results,0,score}' is distinct from '100'
   end);
end $$;
