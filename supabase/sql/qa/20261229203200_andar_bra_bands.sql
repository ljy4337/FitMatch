-- Development only. Source-native band comparison for the same verified
-- retailer, diagram and band construction within underwear. No conversion
-- to chest, body underbust, generic hems or flat widths.
-- https://andar.co.kr/product/detail.html?product_no=16698
-- https://andar.co.kr/product/detail.html?product_no=16055
-- https://andar.co.kr/product/detail.html?product_no=18394
-- https://andar.co.kr/product/detail.html?product_no=14744
do $bands$
declare
    band record;
    native text;
    band_weight numeric;
begin
    select weight into strict band_weight
    from fitmatch_vnext.comparison_metrics
    where comparison_policy_code = 'generic_underwear'
      and metric_mode = 'CANONICAL' and fitmatch_measurement_code = 'under_bust_circumference'
      and is_active;

    for band in select * from (values
        ('andar_bra_band_hook_excluded', '밑단둘레 (후크제외)', '올데이핏 후크 제외'),
        ('andar_bra_band_closed', '밑단둘레', '올데이핏 노후크형'),
        ('andar_bra_band_coverfit', '밑단둘레', '커버핏 원몰드 후크형'),
        ('andar_bra_band_offshoulder', '밑단둘레', '오프숄더 후크형')
    ) b(code, label, diagram)
    loop
        native := 'andar.' || band.code || '.' || band.code;
        -- The band is a garment circumference around the chest region.
        -- Each construction has a distinct code AND basis. Only a verified
        -- native pair can activate it when no canonical chest metric exists.
        insert into fitmatch_vnext.fitmatch_measurements (
            measurement_code, display_name, body_region_code, canonical_unit_code,
            canonical_basis_code, representation_code, is_active, description
        ) values (band.code, band.label, 'CHEST', 'cm', band.code,
                  'CIRCUMFERENCE', true, '안다르 브라 밑단둘레 · ' || band.diagram);
        insert into fitmatch_vnext.source_measurements (
            source_measurement_code, source_code, display_name, measurement_kind,
            native_unit_code, measurement_basis_code, representation_code, is_comparable,
            is_active, description
        ) values (native, 'andar', band.label, 'GARMENT_ACTUAL', 'cm', band.code,
                  'CIRCUMFERENCE', true, true, band.diagram);
        insert into fitmatch_vnext.source_measurement_mappings (
            source_measurement_code, fitmatch_measurement_code, scale_factor, offset_value, is_verified, is_active
        ) values (native, band.code, 1, 0, true, true);
        insert into fitmatch_vnext.source_measurement_aliases (
            source_code, parser_code, raw_code, raw_label, normalized_label,
            fitmatch_category_code, source_measurement_code, priority, is_verified, is_active
        ) values ('andar', band.code, band.label, band.label, fitmatch_vnext.normalize_measurement_label(band.label),
                  'underwear', native, 10, true, true);
        insert into fitmatch_vnext.comparison_metrics (
            comparison_policy_code, metric_mode, source_measurement_code, weight,
            requirement_mode, priority, is_active
        ) values ('generic_underwear', 'SOURCE_NATIVE_OVERRIDE', native, band_weight, 'OPTIONAL', 10, true);
        if fitmatch_vnext.resolve_measurement('andar',band.code,band.label,band.label,null,'underwear',63)
           ->>'fitmatch_measurement_code' is distinct from band.code then
            raise exception 'Band alias did not resolve to its own exact construction';
        end if;
    end loop;
    if fitmatch_vnext.resolve_measurement('andar','andar','밑단둘레','밑단둘레',null,'underwear',63)
       ->>'resolution_status' is distinct from 'UNMAPPED' then
        raise exception 'Unverified band must remain unmapped';
    end if;
end
$bands$;
