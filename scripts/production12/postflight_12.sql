-- Read-only assertions for the additions made after the reviewed QA28 bundle.
DO $verify_fitmatch12$
DECLARE
    expected record;
    function_record pg_catalog.pg_proc;
BEGIN
    FOR expected IN SELECT * FROM (VALUES
        ('public.fitmatch_personal_size_v3(uuid,uuid,uuid,text)', 'jsonb', false),
        ('public.fitmatch_personal_size_v4(uuid,uuid,uuid,text)', 'jsonb', true),
        ('public.fitmatch_personal_size_hide_history_v1(uuid)', 'uuid', false),
        ('public.fitmatch_personal_size_history_v1(integer)', 'jsonb', false),
        ('public.fitmatch_personal_size_history_v2(integer)', 'jsonb', false)
    ) AS v(signature, result_type, definer)
    LOOP
        SELECT * INTO function_record FROM pg_catalog.pg_proc WHERE oid=to_regprocedure(expected.signature);
        IF NOT FOUND OR function_record.prorettype IS DISTINCT FROM to_regtype(expected.result_type)
            OR function_record.prosecdef IS DISTINCT FROM expected.definer
            OR function_record.proconfig IS DISTINCT FROM ARRAY['search_path=""']
            OR pg_get_userbyid(function_record.proowner) IS DISTINCT FROM 'postgres'
            OR has_function_privilege('anon',function_record.oid,'EXECUTE')
            OR NOT has_function_privilege('authenticated',function_record.oid,'EXECUTE')
            OR has_function_privilege('service_role',function_record.oid,'EXECUTE')
        THEN RAISE EXCEPTION 'Invalid 1.2 production public RPC %', expected.signature;
        END IF;
    END LOOP;

    IF (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups
          WHERE source_code='eight_seconds' AND policy_version='retailer-comparison-groups-v3-seven-20260911') <> 24
        OR (SELECT count(*) FROM fitmatch_catalog.source_category_comparison_groups
          WHERE mapping_basis='QA400_EXACT_CATEGORY_20261228') <> 50
        OR (SELECT count(*) FROM fitmatch_vnext.source_measurement_aliases
          WHERE source_code='eight_seconds' AND is_active AND is_verified) <> 17
        OR (SELECT count(*) FROM fitmatch_catalog.product_comparison_group_overrides
          WHERE source_code='eight_seconds'
            AND policy_version='retailer-comparison-groups-v3-seven-20260911'
            AND evidence->>'source'='ssf_category_and_construction_20261228') <> 4
    THEN RAISE EXCEPTION 'Invalid 1.2 reference counts';
    END IF;

    IF has_function_privilege('authenticated','fitmatch_vnext.ssf_width_hint_v1(jsonb)','EXECUTE')
        OR has_function_privilege('authenticated','fitmatch_vnext.ssf_approved_lengths_v1(jsonb)','EXECUTE')
        OR has_function_privilege('authenticated','fitmatch_vnext.ssf_denim_reference_v1(numeric,numeric,numeric,jsonb)','EXECUTE')
        OR has_table_privilege('anon', 'fitmatch_vnext.personal_size_history', 'SELECT,INSERT,UPDATE,DELETE')
        OR has_table_privilege('authenticated', 'fitmatch_vnext.personal_size_history', 'SELECT,INSERT,UPDATE,DELETE')
        OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='fitmatch_vnext.personal_size_history'::regclass)
    THEN RAISE EXCEPTION 'Unexpected personal size private function or history access';
    END IF;
END
$verify_fitmatch12$;
