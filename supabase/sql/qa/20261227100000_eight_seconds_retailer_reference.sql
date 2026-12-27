-- Development QA proposal reviewed against hnkplvyegonlhumlejst metadata.
-- Insert retailer reference data only. Existing group resolution, authority,
-- ACLs, RLS and product or user rows keep their current definitions.
-- Apply once with approval after checking the target environment.

DO $eight_seconds$
declare
    retailer constant text := 'eight_seconds';
    retailer_url constant text := 'https://www.ssfshop.com/8-seconds';
    policy constant text := 'retailer-comparison-groups-v3-seven-20260911';
    category record;
    measurement record;
    native_code text;
begin
    if not exists (
        select 1 from fitmatch_catalog.comparison_group_policies
        where policy_version = policy
    ) then
        raise exception 'Required comparison group policy missing';
    end if;

    -- Existing definitions need review before adding measurement authority.
    if exists (select 1 from fitmatch_vnext.sources where source_code = retailer)
       or exists (
           select 1 from fitmatch_catalog.source_category_comparison_groups
           where source_code = retailer
       ) or exists (
           select 1 from fitmatch_catalog.product_comparison_group_overrides
           where source_code = retailer
       ) then
        raise exception 'Existing eight_seconds reference data requires review';
    end if;

    insert into fitmatch_vnext.sources (source_code, display_name, base_url, is_active)
    values (retailer, '에잇세컨즈', retailer_url, true);

    -- Exact Korean language BreadcrumbList entries from the retailer product
    -- pages. Exclude Home. No inferred groups for other category paths.
    for category in select * from (values
        ('SFMA44A04A04A01A01', 'C', 'MEN',
            array['아울렛','남성','팬츠','캐주얼','롱팬츠'],
            array['GM0025082219627']),
        ('SFMA44A04A04A01A03', 'C', 'MEN',
            array['아울렛','남성','팬츠','캐주얼','데님'],
            array['GM0025121591698']),
        ('SFMA44A04A04A05', 'C', 'MEN',
            array['아울렛','남성','팬츠','치노'],
            array['GM0026020349104']),
        ('SFMA42A04A05', 'C', 'MEN',
            array['남성','팬츠','치노'],
            array['GM0026092937973']),
        ('SFMA41A04A08', 'C', 'WOMEN',
            array['여성','팬츠','와이드'],
            array['GM0026062632572']),
        ('SFMA41A03A02', 'B', 'WOMEN',
            array['여성','니트','카디건'],
            array['GM0026073163535','GM0026090910772'])
    ) observed(category_id, group_code, audience_code, category_path, product_ids)
    loop
        insert into fitmatch_catalog.source_category_comparison_groups (
            policy_version, source_code, source_category_key, group_code, disposition,
            category_path, source_ids, source_names, audience_codes, product_count,
            sample_products, mapping_basis, notes, source_record
        )
        values (
            policy, retailer, retailer || ':' || category.category_id,
            category.group_code, 'COMPARABLE', category.category_path,
            jsonb_build_object('dspCtgryNo', category.category_id),
            jsonb_build_object('breadcrumb', category.category_path),
            array[category.audience_code], cardinality(category.product_ids),
            (select jsonb_agg(jsonb_build_object(
                'product_id', product_id,
                'product_url', retailer_url || '/' || product_id || '/good',
                'genderCategory', category.audience_code
            ) order by product_id) from unnest(category.product_ids) product_id),
            'Official SSF Shop BreadcrumbList in Korean product detail. Cardigans follow the existing group B policy.',
            array[]::text[],
            jsonb_build_object('source', 'ssfshop_product_breadcrumb', 'reviewed_on', '2026-12-27')
        );
    end loop;

    -- Korean labels are exact raw codes emitted only for official single
    -- garment realSize charts in cm. Rulers linked in the charts show the
    -- seam/edge positions. The two raw circumferences remain circumferences.
    -- Unmapped examples include pants 허벅지너비 (measurement point below the
    -- crotch) and knit 옷길이 (front/back start unspecified).
    for measurement in select * from (values
        ('bottoms','허리둘레','waist_circumference','garment_waist_circumference','CIRCUMFERENCE'),
        ('bottoms','엉덩이둘레','hip_circumference','garment_hip_circumference','CIRCUMFERENCE'),
        ('bottoms','앞 밑위길이','front_rise','front_crotch_to_waist','LENGTH'),
        ('bottoms','옷길이(아웃심)','outseam','waist_to_outer_hem','LENGTH'),
        ('bottoms','밑단너비','hem_width','hem_edge_to_edge','FLAT_WIDTH'),
        ('outerwear','가슴둘레','chest_circumference','garment_chest_circumference','CIRCUMFERENCE'),
        ('outerwear','어깨너비','shoulder_width','shoulder_seam_to_seam','FLAT_WIDTH'),
        ('outerwear','소매길이','sleeve_length','sleeve_shoulder_seam_to_cuff','LENGTH'),
        ('outerwear','밑단둘레','hem_circumference','garment_hem_circumference','CIRCUMFERENCE')
    ) reviewed(category_code, raw_code, canonical_code, basis, representation)
    loop
        if not exists (
            select 1 from fitmatch_vnext.fitmatch_measurements fm
            where fm.measurement_code = measurement.canonical_code
              and fm.canonical_unit_code = 'cm'
              and fm.canonical_basis_code = measurement.basis
              and fm.representation_code = measurement.representation
              and fm.is_active
        ) then
            raise exception 'Missing or incompatible canonical measurement %', measurement.canonical_code;
        end if;

        native_code := retailer || '.' || measurement.canonical_code || '.' || measurement.basis;
        insert into fitmatch_vnext.source_measurements (
            source_measurement_code, source_code, display_name, measurement_kind,
            native_unit_code, measurement_basis_code, representation_code,
            is_comparable, is_active, description
        )
        values (
            native_code, retailer, measurement.raw_code, 'GARMENT_ACTUAL',
            'cm', measurement.basis, measurement.representation,
            true, true, 'Official Korean SSF Shop product realSize garment chart and ruler'
        );

        insert into fitmatch_vnext.source_measurement_mappings (
            source_measurement_code, fitmatch_measurement_code, scale_factor, offset_value,
            is_verified, is_active
        )
        values (native_code, measurement.canonical_code, 1, 0, true, true);

        insert into fitmatch_vnext.source_measurement_aliases (
            source_code, parser_code, raw_code, raw_label, normalized_label,
            fitmatch_category_code, source_measurement_code, priority, is_verified, is_active
        )
        values (
            retailer, retailer, measurement.raw_code, measurement.raw_code,
            fitmatch_vnext.normalize_measurement_label(measurement.raw_code),
            measurement.category_code, native_code, 10, true, true
        );
    end loop;
end
$eight_seconds$;
