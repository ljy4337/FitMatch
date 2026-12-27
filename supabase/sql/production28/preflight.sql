-- Reviewed against FitMatch_PROD on 2026-12-28. Definition fingerprints
-- refer to the hosted PostgreSQL 17 pg_get_functiondef output without CRs.
DO $baseline$
DECLARE
    expected record;
    actual pg_catalog.pg_proc;
BEGIN
    FOR expected IN SELECT * FROM (VALUES
        ('fitmatch_vnext.complete_comparison(uuid,jsonb)', '73b596a1bda260e16834b03e9f7368f7', true, true, true),
        ('fitmatch_vnext.product_comparison_group(uuid)', 'd174d12c88bad71fb89c11e1abdf4ce2', true, true, true),
        ('fitmatch_vnext.update_closet_item_snapshot_base(uuid,jsonb)', '7664a87fd77d97d3baebdfcc885cf87f', true, true, true),
        ('fitmatch_vnext.update_closet_item_with_group_for_swift(uuid,jsonb)', '2517b9b993f83b6dbabc5f43282f4575', true, true, true),
        ('public.fitmatch_vnext_update_closet_item(uuid,jsonb)', 'b1344661cc74d86d0cbc2a62935518d7', false, true, true),
        ('public.fitmatch_vnext_upsert_closet_item(jsonb)', 'c13785367664b5607e6edfe59c6ed2ce', false, true, true),
        ('fitmatch_vnext.list_closet_items(uuid)', 'fadc87a57435e70e7cc86613a3925f13', true, false, false),
        ('fitmatch_vnext.find_reference_candidates_filtered(uuid,uuid,text,uuid)', '338e0bde3a88bc18b37dc80acb611c03', true, false, false)
    ) AS v(signature, definition_fingerprint, definer, authenticated, service_role)
    LOOP
        SELECT * INTO actual FROM pg_catalog.pg_proc
        WHERE oid = to_regprocedure(expected.signature);
        IF NOT FOUND OR md5(replace(pg_get_functiondef(actual.oid), chr(13), ''))
                IS DISTINCT FROM expected.definition_fingerprint
            OR actual.prosecdef IS DISTINCT FROM expected.definer
            OR actual.proconfig IS DISTINCT FROM ARRAY['search_path=""']
            OR pg_get_userbyid(actual.proowner) IS DISTINCT FROM 'postgres'
            OR has_function_privilege('anon', actual.oid, 'EXECUTE')
            OR has_function_privilege('authenticated', actual.oid, 'EXECUTE')
                IS DISTINCT FROM expected.authenticated
            OR has_function_privilege('service_role', actual.oid, 'EXECUTE')
                IS DISTINCT FROM expected.service_role
        THEN
            RAISE EXCEPTION 'Review changed production baseline for %', expected.signature;
        END IF;
    END LOOP;

    IF to_regprocedure('public.fitmatch_vnext_closet_sync()') IS NOT NULL
        OR to_regprocedure('public.fitmatch_vnext_update_closet_wear_feedback(uuid,jsonb)') IS NOT NULL
        OR to_regprocedure('public.fitmatch_personal_size_v2(uuid,uuid,uuid,text)') IS NOT NULL
        OR to_regprocedure('public.fitmatch_personal_size_history_v2(integer)') IS NOT NULL
        OR to_regprocedure('public.fitmatch_vnext_save_user_size_recovery(jsonb)') IS NOT NULL
        OR to_regprocedure('public.fitmatch_vnext_get_user_size_recovery(uuid)') IS NOT NULL
        OR to_regprocedure('fitmatch_vnext.validate_size_decision_v3(jsonb,jsonb)') IS NOT NULL
        OR to_regclass('fitmatch_vnext.personal_size_history') IS NOT NULL
        OR to_regclass('fitmatch_vnext.user_size_recoveries') IS NOT NULL
        OR to_regclass('fitmatch_vnext.active_user_size_recoveries') IS NOT NULL
        OR EXISTS (
            SELECT 1 FROM pg_catalog.pg_attribute
            WHERE attrelid = 'fitmatch_vnext.closet_items'::regclass
                AND attname IN ('wear_comfort','wear_fit') AND NOT attisdropped
        )
        OR NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid = 'fitmatch_vnext.closet_items'::regclass)
        OR has_table_privilege('authenticated', 'fitmatch_vnext.closet_items', 'UPDATE')
    THEN
        RAISE EXCEPTION 'Review existing sizing, wear or owner authorization state before adoption';
    END IF;
END
$baseline$;
