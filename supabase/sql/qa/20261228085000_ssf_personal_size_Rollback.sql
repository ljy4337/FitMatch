-- QA-only inverse. Requires a transaction. Retain recorded decisions and v2.
DO $undo$
BEGIN
  IF current_setting('fitmatch.qa_target_ref',true) IS DISTINCT FROM 'hnkplvyegonlhumlejst'
    OR NOT EXISTS (SELECT FROM fitmatch_vnext.products WHERE source_code='eight_seconds'
      AND id='b368519e-4296-409c-bc73-cfd21325547c' AND source_product_key='GM0026101251636')
    OR EXISTS (SELECT FROM (VALUES
      ('public.fitmatch_personal_size_v3(uuid,uuid,uuid,text)','c2d70b3e3ab1d4e9f5f54729f287687c'),
      ('fitmatch_vnext.personal_size_v3(uuid,uuid,uuid,text)','d49aa65e622d1f159bf28bb378387758'),
      ('fitmatch_vnext.ssf_approved_lengths_v1(jsonb)','2b3c1ecc010afbcb20a1da6e3165feb3'),
      ('fitmatch_vnext.ssf_width_hint_v1(jsonb)','2b643675f1ead067dbe32980a486e6b2')
    ) expected(fn,hash) LEFT JOIN pg_proc p ON p.oid=to_regprocedure(expected.fn)
    WHERE md5(p.prosrc) IS DISTINCT FROM expected.hash)
  THEN RAISE EXCEPTION 'Expected the reviewed QA personal-size deployment'; END IF;
  DROP FUNCTION public.fitmatch_personal_size_v3(uuid,uuid,uuid,text);
  DROP FUNCTION fitmatch_vnext.personal_size_v3(uuid,uuid,uuid,text);
  DROP FUNCTION fitmatch_vnext.ssf_approved_lengths_v1(jsonb);
  DROP FUNCTION fitmatch_vnext.ssf_width_hint_v1(jsonb);
END
$undo$;
