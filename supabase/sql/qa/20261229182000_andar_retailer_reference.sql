-- FitMatch 1.3 development QA. Add only Andar's source and reviewed Size/cm
-- chart aliases. Existing groups, products, function definitions and ACLs are
-- untouched. Apply only to the separately verified QA project.
--
-- Official product pages and measurement diagrams inspected on 2026-12-29:
-- https://www.andar.co.kr/product/detail.html?product_no=9500
-- https://www.andar.co.kr/web/andar/img/detail/product/amfpt04_05/261211/images/size_info.jpg
-- https://andar.co.kr/product/detail.html?product_no=15415
-- https://andar.co.kr/web/andar/img/detail/product/mofjt24,25/261214/images/size_info.jpg
-- https://andar.co.kr/product/detail.html?product_no=19343
-- https://andar.co.kr/web/andar/img/detail/product/aofhz19_apfhz11_apfjt04_32/261014_2/images/size_info2.jpg
-- https://andar.co.kr/product/detail.html?product_no=15373
-- https://andar.co.kr/web/andar/img/detail/product/multi_link/261005/images/size_info5.jpg
--
-- The pants diagram measures 앞밑위 from the bottom of the waistband. This
-- differs from the canonical front-rise basis. Keep it, other rise labels,
-- total length, thigh and hem details not verified for comparison as raw facts.
-- Do not infer comparison groups from titles, URLs or measurement availability.

DO $andar$
declare
    retailer constant text := 'andar';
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
        raise exception 'Review existing Andar reference data before applying';
    end if;

    insert into fitmatch_vnext.sources (source_code, display_name, base_url, is_active)
    values (retailer, '안다르', 'https://andar.co.kr', true);

    for measurement in select * from (values
        ('허리둘레', 'waist_circumference', 'garment_waist_circumference', 'CIRCUMFERENCE', array['bottoms']),
        ('엉덩이둘레', 'hip_circumference', 'garment_hip_circumference', 'CIRCUMFERENCE', array['bottoms']),
        ('가슴둘레', 'chest_circumference', 'garment_chest_circumference', 'CIRCUMFERENCE', array['tops','outerwear']),
        ('어깨너비', 'shoulder_width', 'shoulder_seam_to_seam', 'FLAT_WIDTH', array['tops','outerwear']),
        ('소매기장', 'sleeve_length', 'sleeve_shoulder_seam_to_cuff', 'LENGTH', array['tops','outerwear']),
        ('밑단둘레', 'hem_circumference', 'garment_hem_circumference', 'CIRCUMFERENCE', array['tops','outerwear'])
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
            true, true, 'Official Andar single garment Size/cm chart and measurement diagram'
        );

        insert into fitmatch_vnext.source_measurement_mappings (
            source_measurement_code, fitmatch_measurement_code, scale_factor, offset_value,
            is_verified, is_active
        ) values (native_code, measurement.canonical_code, 1, 0, true, true);

        insert into fitmatch_vnext.source_measurement_aliases (
            source_code, parser_code, raw_code, raw_label, normalized_label,
            fitmatch_category_code, source_measurement_code, priority, is_verified, is_active
        )
        select retailer, retailer, measurement.raw_code, measurement.raw_code,
            fitmatch_vnext.normalize_measurement_label(measurement.raw_code),
            category_code, native_code, 10, true, true
        from unnest(measurement.categories) as category(category_code);
    end loop;
end
$andar$;
