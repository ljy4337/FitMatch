-- Development QA only, after 20261229182000_andar_retailer_reference.sql.
-- Official diagrams label both neck-to-cuff and seam-to-cuff as 소매기장.
-- https://andar.co.kr/iv/product/size/top/zip-raglan.jpg
-- https://andar.co.kr/web/andar/img/detail/product/ampjk09/251010/images/size_info2.jpg
-- Only the specifically reviewed seam-to-cuff parser can authorize the latter.
DO $andar$
declare
    affected integer;
begin
    update fitmatch_vnext.source_measurement_aliases
       set parser_code = 'andar_shoulder_seam'
     where source_code = 'andar' and parser_code = 'andar'
       and fitmatch_category_code in ('tops','outerwear')
       and raw_code = '소매기장'
       and source_measurement_code = 'andar.sleeve_length.sleeve_shoulder_seam_to_cuff';
    get diagnostics affected = row_count;
    if affected <> 2 then
        raise exception 'Review Andar sleeve aliases before applying';
    end if;
end
$andar$;
