-- Development QA only, following 20261229184000_andar_sleeve_basis.sql.
-- The retailer's Size/cm chest circumference uses the same garment basis.
-- https://andar.co.kr/product/detail.html?product_no=19779
-- https://cdn.andar-publish.com/assets/images/%EC%BF%A8%EC%96%B4%EC%9B%A8%EC%9D%B4%ED%81%AC%20%EB%B8%8C%EB%9D%BC%20%EC%BA%90%EB%AF%B8%EC%86%94_1792637584606.jpg
-- https://andar.co.kr/product/detail.html?product_no=14128
-- https://andar.co.kr/iv/product/size/24FW/top/05E_bra_top.jpg
-- Do not reinterpret hem circumference, including labels that exclude hooks.
DO $andar$
begin
    if exists (
        select 1 from fitmatch_vnext.source_measurement_aliases
        where source_code = 'andar' and fitmatch_category_code = 'underwear'
    ) or not exists (
        select 1 from fitmatch_vnext.comparison_metrics
        where comparison_policy_code = 'generic_underwear' and metric_mode = 'CANONICAL'
          and fitmatch_measurement_code = 'chest_circumference' and is_active
    ) then
        raise exception 'Verify Andar underwear aliases and active garment metrics';
    end if;

    insert into fitmatch_vnext.source_measurement_aliases (
        source_code, parser_code, raw_code, raw_label, normalized_label, fitmatch_category_code,
        source_measurement_code, priority, is_verified, is_active
    )
    select source_code, parser_code, raw_code, raw_label, normalized_label, 'underwear',
           source_measurement_code, priority, is_verified, is_active
    from fitmatch_vnext.source_measurement_aliases
    where source_code = 'andar' and parser_code = 'andar' and fitmatch_category_code = 'tops'
      and raw_code = '가슴둘레' and raw_label = '가슴둘레' and is_verified and is_active
      and source_measurement_code = 'andar.chest_circumference.garment_chest_circumference';

    if not found then
        raise exception 'Missing verified Andar chest circumference';
    end if;
end
$andar$;
