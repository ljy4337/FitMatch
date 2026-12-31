-- Development only. TOPTEN10 Korean adult sizes intersected by exact option label.
-- https://topten10.goodwearmall.com/product/MSG1JP1006BK/detail
-- https://topten10.goodwearmall.com/product/MSG2WC2502SNV/detail
-- https://topten10.goodwearmall.com/product/MSG5DP1541MBL/detail
-- https://img.goodwearmall.com/goods/realsize/pants.jpg
-- https://img.goodwearmall.com/goods/realsize/long-shirt.jpg
-- Match verified rulers in TopTenParser. Preserve ambiguous hems, widths,
-- lengths without measurement endpoints, and other raw fields without scoring.
DO $topten$
declare
    retailer constant text := 'topten';
    measurement record;
    native_code text;
begin
    if exists (select 1 from fitmatch_vnext.sources where source_code = retailer)
       or exists (
           select 1 from fitmatch_catalog.source_category_comparison_groups
           where source_code = retailer
       ) or exists (
           select 1 from fitmatch_catalog.product_comparison_group_overrides
           where source_code = retailer
       ) then
        raise exception 'Review existing TopTen reference data before applying';
    end if;

    insert into fitmatch_vnext.sources (source_code, display_name, base_url, is_active)
    values (retailer, '탑텐', 'https://topten10.goodwearmall.com', true);

    for measurement in select * from (values
        ('허리둘레', 'waist_circumference', 'garment_waist_circumference', 'CIRCUMFERENCE', array['bottoms']),
        ('엉덩이둘레', 'hip_circumference', 'garment_hip_circumference', 'CIRCUMFERENCE', array['bottoms']),
        ('가슴둘레', 'chest_circumference', 'garment_chest_circumference', 'CIRCUMFERENCE', array['tops','outerwear']),
        ('어깨너비', 'shoulder_width', 'shoulder_seam_to_seam', 'FLAT_WIDTH', array['tops','outerwear']),
        ('소매길이', 'sleeve_length', 'sleeve_shoulder_seam_to_cuff', 'LENGTH', array['tops','outerwear']),
        ('총기장(인심)', 'inseam', 'crotch_to_inner_hem', 'LENGTH', array['bottoms'])
    ) observed(raw_code, canonical_code, basis, representation, categories)
    loop
        if not exists (
            select 1 from fitmatch_vnext.fitmatch_measurements m
            where m.measurement_code = measurement.canonical_code
              and m.canonical_unit_code = 'cm'
              and m.canonical_basis_code = measurement.basis
              and m.representation_code = measurement.representation
              and m.is_active
        ) then
            raise exception 'Missing or incompatible canonical measurement %', measurement.canonical_code;
        end if;

        native_code := retailer || '.' || measurement.canonical_code || '.' || measurement.basis;
        insert into fitmatch_vnext.source_measurements (
            source_measurement_code, source_code, display_name, measurement_kind,
            native_unit_code, measurement_basis_code, representation_code,
            is_comparable, is_active, description
        ) values (
            native_code, retailer, measurement.raw_code, 'GARMENT_ACTUAL',
            'cm', measurement.basis, measurement.representation,
            true, true, 'TopTen Korea official colour-specific garment chart and measurement diagram'
        );

        insert into fitmatch_vnext.source_measurement_mappings (
            source_measurement_code, fitmatch_measurement_code, scale_factor, offset_value,
            is_verified, is_active
        ) values (native_code, measurement.canonical_code, 1, 0, true, true);

        insert into fitmatch_vnext.source_measurement_aliases (
            source_code, parser_code, raw_code, raw_label, normalized_label,
            fitmatch_category_code, source_measurement_code, priority, is_verified, is_active
        )
        select retailer, case when measurement.canonical_code in ('inseam','shoulder_width','sleeve_length')
                              then 'topten_verified_diagram' else retailer end,
            measurement.raw_code, measurement.raw_code,
            fitmatch_vnext.normalize_measurement_label(measurement.raw_code),
            category_code, native_code, 10, true, true
        from unnest(measurement.categories) as category(category_code);
    end loop;
end
$topten$;
