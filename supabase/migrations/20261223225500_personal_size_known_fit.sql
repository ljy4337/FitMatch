-- An unrecorded cut is not a second known way the user wears their clothes.
-- Preserve unrated, single-cut evidence and all existing saved snapshots.
do $migration$
declare
  fn regprocedure := 'fitmatch_vnext.personal_size_decide_v1(text,text,jsonb,jsonb)'::regprocedure;
  definition text;
begin
  if (select md5(prosrc) from pg_proc where oid=fn) is distinct from '5fcb32b1246335086dc2e4aa2d79af4d'
    then raise exception 'Review existing size policy'; end if;
  definition := pg_get_functiondef(fn);
  definition := replace(definition, 'join same_cut c on c.id=p.id',
    'join same_cut c on c.id=p.id and (c.fit is not null or c.id in (select id from members))');
  definition := replace(definition, 'when i.id in (select id from same_cut) then ''other_fit''',
    'when i.id in (select id from same_cut) then case when i.fit is null then ''fit_unset'' else ''other_fit'' end');
  if position('fit_unset' in definition)=0 or position('c.fit is not null' in definition)=0
    then raise exception 'Unexpected size definition'; end if;
  execute definition;
end $migration$;
