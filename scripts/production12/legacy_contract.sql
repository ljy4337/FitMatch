BEGIN READ ONLY;
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '01200000-0000-4000-8000-000000000001';
DO $active$
DECLARE
  old_history jsonb:=public.fitmatch_vnext_comparison_history();
  synced jsonb:=public.fitmatch_vnext_comparison_history_sync();
BEGIN
  IF jsonb_array_length(old_history)<>1
     OR old_history#>>'{0,client_comparison_id}' IS DISTINCT FROM '01200000-0000-4000-8000-000000000421'
     OR old_history#>>'{0,recommended_size_label}' IS DISTINCT FROM 'M'
     OR (old_history#>'{0,recommended_user_recovery_size_id}') IS NOT NULL
        AND (old_history#>'{0,recommended_user_recovery_size_id}') IS DISTINCT FROM 'null'::jsonb
     OR synced->'histories' IS DISTINCT FROM old_history
     OR jsonb_array_length(synced->'tombstones')<>1
     OR synced#>>'{tombstones,0,client_comparison_id}' IS DISTINCT FROM '01200000-0000-4000-8000-000000000422'
  THEN RAISE EXCEPTION 'Legacy completed comparison or deletion receipt mismatch';
  END IF;
END
$active$;
SELECT jsonb_agg(jsonb_strip_nulls(j)) AS owned
FROM jsonb_array_elements(public.fitmatch_vnext_list_closet_items()) t(j);
SELECT coalesce(jsonb_agg(row_value - 'recommended_user_recovery_size_id' ORDER BY seq), '[]') AS old_history
FROM jsonb_array_elements(public.fitmatch_vnext_comparison_history()) WITH ORDINALITY t(row_value,seq);
WITH response AS (SELECT public.fitmatch_vnext_comparison_history_sync() AS body)
SELECT jsonb_set(body, '{histories}', coalesce((
   SELECT jsonb_agg(row_value - 'recommended_user_recovery_size_id' ORDER BY seq)
   FROM jsonb_array_elements(body->'histories') WITH ORDINALITY t(row_value,seq)
), '[]'))
FROM response;

SET LOCAL request.jwt.claim.sub = '01200000-0000-4000-8000-000000000002';
DO $other_owner$
BEGIN
  IF public.fitmatch_vnext_comparison_history() IS DISTINCT FROM '[]'::jsonb
     OR public.fitmatch_vnext_comparison_history_sync() IS DISTINCT FROM '{"histories":[],"tombstones":[]}'::jsonb
  THEN RAISE EXCEPTION 'Legacy history leaked between synthetic accounts';
  END IF;
END
$other_owner$;
SELECT jsonb_agg(jsonb_strip_nulls(j)) AS owned
FROM jsonb_array_elements(public.fitmatch_vnext_list_closet_items()) t(j);
SELECT coalesce(jsonb_agg(row_value - 'recommended_user_recovery_size_id' ORDER BY seq), '[]') AS old_history
FROM jsonb_array_elements(public.fitmatch_vnext_comparison_history()) WITH ORDINALITY t(row_value,seq);
WITH response AS (SELECT public.fitmatch_vnext_comparison_history_sync() AS body)
SELECT jsonb_set(body, '{histories}', coalesce((
   SELECT jsonb_agg(row_value - 'recommended_user_recovery_size_id' ORDER BY seq)
   FROM jsonb_array_elements(body->'histories') WITH ORDINALITY t(row_value,seq)
), '[]'))
FROM response;
ROLLBACK;
