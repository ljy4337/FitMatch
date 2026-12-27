-- Can be run on its own after a deployment. No customer rows are inspected.
DO $postflight$
DECLARE
    expected record;
    actual pg_catalog.pg_proc;
BEGIN
    FOR expected IN SELECT * FROM (VALUES
        ('public.fitmatch_vnext_closet_sync()', ARRAY[]::text[], false, true),
        ('public.fitmatch_vnext_update_closet_wear_feedback(uuid,jsonb)', ARRAY['p_closet_item_id','p_payload'], true, true),
        ('public.fitmatch_personal_size_v2(uuid,uuid,uuid,text)', ARRAY['p_request_id','p_product_id','p_variant_id','p_requested_group'], false, false),
        ('public.fitmatch_personal_size_history_v2(integer)', ARRAY['p_offset'], false, false),
        ('public.fitmatch_personal_size_v1(uuid,uuid,uuid,text)', ARRAY['p_request_id','p_product_id','p_variant_id','p_requested_group'], false, false),
        ('public.fitmatch_personal_size_history_v1(integer)', ARRAY['p_offset'], false, false),
        ('public.fitmatch_vnext_save_user_size_recovery(jsonb)', ARRAY['p_request'], false, false),
        ('public.fitmatch_vnext_get_user_size_recovery(uuid)', ARRAY['p_request_id'], false, false),
        ('public.fitmatch_vnext_update_closet_item(uuid,jsonb)', ARRAY['p_closet_item_id','p_request'], false, true),
        ('public.fitmatch_vnext_upsert_closet_item(jsonb)', ARRAY['p_request'], false, true)
    ) AS v(signature, arg_names, definer, service_role)
    LOOP
        SELECT * INTO actual FROM pg_catalog.pg_proc WHERE oid = to_regprocedure(expected.signature);
        IF NOT FOUND OR actual.prorettype IS DISTINCT FROM 'jsonb'::regtype
            OR coalesce(actual.proargnames, ARRAY[]::text[]) IS DISTINCT FROM expected.arg_names
            OR actual.prosecdef IS DISTINCT FROM expected.definer
            OR actual.proconfig IS DISTINCT FROM ARRAY['search_path=""']
            OR pg_get_userbyid(actual.proowner) IS DISTINCT FROM 'postgres'
            OR has_function_privilege('anon', actual.oid, 'EXECUTE')
            OR NOT has_function_privilege('authenticated', actual.oid, 'EXECUTE')
            OR has_function_privilege('service_role', actual.oid, 'EXECUTE') IS DISTINCT FROM expected.service_role
        THEN
            RAISE EXCEPTION 'Invalid production RPC or grants for %', expected.signature;
        END IF;
    END LOOP;

    IF NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid = 'fitmatch_vnext.personal_size_history'::regclass)
        OR has_table_privilege('anon', 'fitmatch_vnext.personal_size_history', 'SELECT,INSERT,UPDATE,DELETE')
        OR has_table_privilege('authenticated', 'fitmatch_vnext.personal_size_history', 'SELECT,INSERT,UPDATE,DELETE')
        OR NOT (SELECT bool_and(relrowsecurity) FROM pg_catalog.pg_class
            WHERE oid IN ('fitmatch_vnext.user_size_recoveries'::regclass, 'fitmatch_vnext.active_user_size_recoveries'::regclass))
        OR has_table_privilege('anon', 'fitmatch_vnext.user_size_recoveries', 'SELECT,INSERT,UPDATE,DELETE')
        OR has_table_privilege('anon', 'fitmatch_vnext.active_user_size_recoveries', 'SELECT,INSERT,UPDATE,DELETE')
        OR has_table_privilege('authenticated', 'fitmatch_vnext.user_size_recoveries', 'INSERT,UPDATE,DELETE')
        OR has_table_privilege('authenticated', 'fitmatch_vnext.active_user_size_recoveries', 'INSERT,UPDATE,DELETE')
        OR NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid = 'fitmatch_vnext.closet_items'::regclass)
        OR has_table_privilege('authenticated', 'fitmatch_vnext.closet_items', 'UPDATE')
        OR has_column_privilege('authenticated', 'fitmatch_vnext.closet_items', 'classification_source', 'UPDATE')
        OR position('fitmatch_vnext.validate_size_decision_v3(row_value.target_snapshot, p_result)' IN
            pg_get_functiondef('fitmatch_vnext.complete_comparison(uuid,jsonb)'::regprocedure)) = 0
    THEN
        RAISE EXCEPTION 'Invalid owner isolation or comparison completion behavior';
    END IF;

    IF (SELECT count(*) FROM fitmatch_vnext.sources WHERE source_code = 'eight_seconds'
            AND is_active AND base_url = 'https://www.ssfshop.com/8-seconds') <> 1
        OR (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups WHERE source_code = 'eight_seconds'
            AND policy_version = 'retailer-comparison-groups-v3-seven-20260911'
            AND group_code IN ('B','C') AND disposition = 'COMPARABLE') <> 6
        OR (SELECT count(*) FROM fitmatch_vnext.source_measurements WHERE source_code = 'eight_seconds'
            AND native_unit_code = 'cm' AND measurement_kind = 'GARMENT_ACTUAL' AND is_active AND is_comparable) <> 9
        OR (SELECT count(*) FROM fitmatch_vnext.source_measurement_mappings WHERE source_measurement_code LIKE 'eight_seconds.%'
            AND is_active AND is_verified AND scale_factor = 1 AND offset_value = 0) <> 9
        OR (SELECT count(*) FROM fitmatch_vnext.source_measurement_aliases WHERE source_code = 'eight_seconds'
            AND parser_code = 'eight_seconds' AND is_active AND is_verified) <> 9
    THEN
        RAISE EXCEPTION 'Invalid EightSeconds reference catalog';
    END IF;
END
$postflight$;
