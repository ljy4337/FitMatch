-- FitMatch 1.3 development QA only. Run once against the reviewed baseline.
-- The category resolver uses each decision in the UNMAPPED test and the
-- selected value. Evaluate the two STABLE mappings once per current raw row.
-- Keep native-first resolution, ownership, candidate order and scoring intact.
-- PostgreSQL stores the pre-recovery function name truncated to 63 bytes.
do $patch$
declare
    target constant regprocedure :=
        'fitmatch_vnext.canonical_measurements_for_size_with_context_before_user_recove(uuid,jsonb)'::regprocedure;
    before_row pg_catalog.pg_proc%rowtype;
    after_row pg_catalog.pg_proc%rowtype;
    old_clause constant text := '), decisions as (';
    new_clause constant text := '), decisions as materialized (';
begin
    select * into strict before_row from pg_catalog.pg_proc where oid = target;
    if md5(before_row.prosrc) <> '6e40888315c223ff0f645d40456674b1'
       or before_row.provolatile <> 's' or before_row.prosecdef
       -- A 1.2 rehearsal can still call the older, unwrapped function.
       or not exists (
           select from pg_catalog.pg_proc
           where oid = 'fitmatch_vnext.canonical_measurements_for_size_with_context(uuid,jsonb)'::regprocedure
             and md5(prosrc) = '4193bd80f3cdb32c62d719c62cc94733'
       )
       or not exists (
           select from pg_catalog.pg_proc
           where oid = 'fitmatch_vnext.resolve_measurement(text,text,text,text,text,text,numeric)'::regprocedure
             and provolatile = 's'
       ) then
        raise exception 'Review changed measurement resolver before applying';
    end if;

    execute replace(pg_catalog.pg_get_functiondef(target), old_clause, new_clause);
    select * into strict after_row from pg_catalog.pg_proc where oid = target;
    if md5(after_row.prosrc) <> '80ec7badfc8a0b3d6ea559d08abb75b4'
       or (to_jsonb(after_row) - 'prosrc') is distinct from (to_jsonb(before_row) - 'prosrc') then
        raise exception 'Unexpected resolver definition, identity or permission change';
    end if;
end
$patch$;
