-- QA only. Execute in the same transaction after setting the reviewed target
-- ref. Example psql invocation (using the confirmed QA connection only):
--   psql -X -v ON_ERROR_STOP=1 --single-transaction \
--     -c "SET LOCAL fitmatch.qa_target_ref = 'hnkplvyegonlhumlejst'" -f this-file.sql
-- Reference data only; compiled and tested in an isolated local fixture.
-- No production router, measurement policy, user rows or ACL modification.

DO $qa_only$
BEGIN
  IF current_setting('fitmatch.qa_target_ref', true) IS DISTINCT FROM 'hnkplvyegonlhumlejst'
     OR NOT EXISTS (
       SELECT 1 FROM fitmatch_vnext.products
       WHERE id = 'b368519e-4296-409c-bc73-cfd21325547c'::uuid
         AND source_code = 'eight_seconds' AND source_product_key = 'GM0026101251636'
     ) OR NOT EXISTS (
       SELECT 1 FROM fitmatch_vnext.products
       WHERE id = '0ed4da08-eae9-476b-b6df-782d9bdadf6f'::uuid
         AND source_code = 'musinsa' AND source_product_key = '6411854'
     ) THEN
    RAISE EXCEPTION 'QA-only verified retailer replay dataset required';
  END IF;
END
$qa_only$;

DO $qa400_function$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'fitmatch_vnext.product_comparison_group(uuid)'::regprocedure)
     NOT IN ('d55a5d5e0a8d07426a8fcabafaf2971e', '66ccc6238f82a74f008e43e696398c92') THEN
    RAISE EXCEPTION 'Comparison group implementation changed; inspect QA deployment';
  END IF;
END
$qa400_function$;

DO $qa400_categories$
DECLARE
  candidate record;
  current_value fitmatch_catalog.source_category_comparison_groups%rowtype;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM fitmatch_catalog.comparison_group_policies
                 WHERE policy_version = 'retailer-comparison-groups-v3-seven-20260911') THEN
    RAISE EXCEPTION 'Existing group policy required';
  END IF;
  FOR candidate IN
  select * from (values
    ('eight_seconds', 'eight_seconds:SFMA41A01A03', 'A', ARRAY['여성', '티셔츠', '긴소매 티셔츠']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A01|SFMA41A01A03", "dspCtgryNo": "SFMA41A01A03"}'::jsonb, ARRAY['WOMEN']::text[], 7, '[{"product_id": "GM0026081274130", "product_url": "https://www.ssfshop.com/8-seconds/GM0026081274130/good", "audience": "WOMEN"}, {"product_id": "GM0026081879281", "product_url": "https://www.ssfshop.com/8-seconds/GM0026081879281/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A03A01', 'A', ARRAY['여성', '니트', '풀오버']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A03|SFMA41A03A01", "dspCtgryNo": "SFMA41A03A01"}'::jsonb, ARRAY['WOMEN']::text[], 6, '[{"product_id": "GM0026081071242", "product_url": "https://www.ssfshop.com/8-seconds/GM0026081071242/good", "audience": "WOMEN"}, {"product_id": "GM0026090705596", "product_url": "https://www.ssfshop.com/8-seconds/GM0026090705596/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A04A09', 'C', ARRAY['여성', '팬츠', '스트레이트']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A04|SFMA41A04A09", "dspCtgryNo": "SFMA41A04A09"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "GM0026091115021", "product_url": "https://www.ssfshop.com/8-seconds/GM0026091115021/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A05A01', 'D', ARRAY['여성', '스커트', '롱/미디']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A05|SFMA41A05A01", "dspCtgryNo": "SFMA41A05A01"}'::jsonb, ARRAY['WOMEN']::text[], 14, '[{"product_id": "GM0026073163511", "product_url": "https://www.ssfshop.com/8-seconds/GM0026073163511/good", "audience": "WOMEN"}, {"product_id": "GM0026081879279", "product_url": "https://www.ssfshop.com/8-seconds/GM0026081879279/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A06A01', 'E', ARRAY['여성', '원피스', '반소매/민소매 원피스']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A06|SFMA41A06A01", "dspCtgryNo": "SFMA41A06A01"}'::jsonb, ARRAY['WOMEN']::text[], 9, '[{"product_id": "GM0026070943459", "product_url": "https://www.ssfshop.com/8-seconds/GM0026070943459/good", "audience": "WOMEN"}, {"product_id": "GM0026073163545", "product_url": "https://www.ssfshop.com/8-seconds/GM0026073163545/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A07A02A01', 'B', ARRAY['여성', '아우터', '코트', '코트']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A07|SFMA41A07A02|SFMA41A07A02A01", "dspCtgryNo": "SFMA41A07A02A01"}'::jsonb, ARRAY['WOMEN']::text[], 2, '[{"product_id": "GM0026101251638", "product_url": "https://www.ssfshop.com/8-seconds/GM0026101251638/good", "audience": "WOMEN"}, {"product_id": "GM0026101658927", "product_url": "https://www.ssfshop.com/8-seconds/GM0026101658927/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A07A05', 'B', ARRAY['여성', '아우터', '다운/패딩']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A07|SFMA41A07A05", "dspCtgryNo": "SFMA41A07A05"}'::jsonb, ARRAY['WOMEN']::text[], 5, '[{"product_id": "GM0026083195642", "product_url": "https://www.ssfshop.com/8-seconds/GM0026083195642/good", "audience": "WOMEN"}, {"product_id": "GM0026091518536", "product_url": "https://www.ssfshop.com/8-seconds/GM0026091518536/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A07A07', 'B', ARRAY['여성', '아우터', '퍼']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A07|SFMA41A07A07", "dspCtgryNo": "SFMA41A07A07"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "GM0026101658931", "product_url": "https://www.ssfshop.com/8-seconds/GM0026101658931/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA41A21A01', 'B', ARRAY['여성', '재킷/베스트', '재킷']::text[], '{"breadcrumb_ids": "SFMA41|SFMA41A21|SFMA41A21A01", "dspCtgryNo": "SFMA41A21A01"}'::jsonb, ARRAY['WOMEN']::text[], 3, '[{"product_id": "GM0026082689212", "product_url": "https://www.ssfshop.com/8-seconds/GM0026082689212/good", "audience": "WOMEN"}, {"product_id": "GM0026092333142", "product_url": "https://www.ssfshop.com/8-seconds/GM0026092333142/good", "audience": "WOMEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A03A01', 'A', ARRAY['남성', '니트', '풀오버']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A03|SFMA42A03A01", "dspCtgryNo": "SFMA42A03A01"}'::jsonb, ARRAY['MEN']::text[], 2, '[{"product_id": "GM0026091825100", "product_url": "https://www.ssfshop.com/8-seconds/GM0026091825100/good", "audience": "MEN"}, {"product_id": "GM0026101658964", "product_url": "https://www.ssfshop.com/8-seconds/GM0026101658964/good", "audience": "MEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A03A02', 'B', ARRAY['남성', '니트', '카디건']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A03|SFMA42A03A02", "dspCtgryNo": "SFMA42A03A02"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "GM0026100243292", "product_url": "https://www.ssfshop.com/8-seconds/GM0026100243292/good", "audience": "MEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A04A06', 'C', ARRAY['남성', '팬츠', '조거/스웨트 팬츠']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A04|SFMA42A04A06", "dspCtgryNo": "SFMA42A04A06"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "GM0026083195668", "product_url": "https://www.ssfshop.com/8-seconds/GM0026083195668/good", "audience": "MEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A04A08', 'C', ARRAY['남성', '팬츠', '슬랙스']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A04|SFMA42A04A08", "dspCtgryNo": "SFMA42A04A08"}'::jsonb, ARRAY['MEN']::text[], 5, '[{"product_id": "GM0026091115056", "product_url": "https://www.ssfshop.com/8-seconds/GM0026091115056/good", "audience": "MEN"}, {"product_id": "GM0026091115058", "product_url": "https://www.ssfshop.com/8-seconds/GM0026091115058/good", "audience": "MEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A05A02A01', 'B', ARRAY['남성', '아우터', '코트', '코트']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A05|SFMA42A05A02|SFMA42A05A02A01", "dspCtgryNo": "SFMA42A05A02A01"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "GM0026100747264", "product_url": "https://www.ssfshop.com/8-seconds/GM0026100747264/good", "audience": "MEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A05A03A01', 'B', ARRAY['남성', '아우터', '점퍼', '점퍼']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A05|SFMA42A05A03|SFMA42A05A03A01", "dspCtgryNo": "SFMA42A05A03A01"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "GM0026092230527", "product_url": "https://www.ssfshop.com/8-seconds/GM0026092230527/good", "audience": "MEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A05A05', 'B', ARRAY['남성', '아우터', '다운/패딩']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A05|SFMA42A05A05", "dspCtgryNo": "SFMA42A05A05"}'::jsonb, ARRAY['MEN']::text[], 5, '[{"product_id": "GM0026093039776", "product_url": "https://www.ssfshop.com/8-seconds/GM0026093039776/good", "audience": "MEN"}, {"product_id": "GM0026100243269", "product_url": "https://www.ssfshop.com/8-seconds/GM0026100243269/good", "audience": "MEN"}]'::jsonb),
    ('eight_seconds', 'eight_seconds:SFMA42A05A06', 'B', ARRAY['남성', '아우터', '레더재킷']::text[], '{"breadcrumb_ids": "SFMA42|SFMA42A05|SFMA42A05A06", "dspCtgryNo": "SFMA42A05A06"}'::jsonb, ARRAY['MEN']::text[], 2, '[{"product_id": "GM0026092230528", "product_url": "https://www.ssfshop.com/8-seconds/GM0026092230528/good", "audience": "MEN"}, {"product_id": "GM0026110580341", "product_url": "https://www.ssfshop.com/8-seconds/GM0026110580341/good", "audience": "MEN"}]'::jsonb),
    ('musinsa', 'musinsa:100001', 'E', ARRAY['원피스/스커트', '미니원피스']::text[], '{"baseCategory": "029013003", "depth1": "100", "depth2": "100001"}'::jsonb, ARRAY['WOMEN']::text[], 8, '[{"product_id": "5199474", "product_url": "https://www.musinsa.com/products/5199474", "audience": "WOMEN"}, {"product_id": "5795897", "product_url": "https://www.musinsa.com/products/5795897", "audience": "WOMEN"}]'::jsonb),
    ('musinsa', 'musinsa:100002', 'E', ARRAY['원피스/스커트', '미디원피스']::text[], '{"baseCategory": "029013002", "depth1": "100", "depth2": "100002"}'::jsonb, ARRAY['WOMEN']::text[], 2, '[{"product_id": "5991125", "product_url": "https://www.musinsa.com/products/5991125", "audience": "WOMEN"}, {"product_id": "6430808", "product_url": "https://www.musinsa.com/products/6430808", "audience": "WOMEN"}]'::jsonb),
    ('musinsa', 'musinsa:100003', 'E', ARRAY['원피스/스커트', '맥시원피스']::text[], '{"baseCategory": "029013001", "depth1": "100", "depth2": "100003"}'::jsonb, ARRAY['WOMEN']::text[], 7, '[{"product_id": "4154987", "product_url": "https://www.musinsa.com/products/4154987", "audience": "WOMEN"}, {"product_id": "5134734", "product_url": "https://www.musinsa.com/products/5134734", "audience": "WOMEN"}]'::jsonb),
    ('musinsa', 'musinsa:100005', 'D', ARRAY['원피스/스커트', '미디스커트']::text[], '{"baseCategory": "029014002", "depth1": "100", "depth2": "100005"}'::jsonb, ARRAY['WOMEN']::text[], 3, '[{"product_id": "5698175", "product_url": "https://www.musinsa.com/products/5698175", "audience": "WOMEN"}, {"product_id": "6472215", "product_url": "https://www.musinsa.com/products/6472215", "audience": "WOMEN"}]'::jsonb),
    ('musinsa', 'musinsa:100006', 'D', ARRAY['원피스/스커트', '롱스커트']::text[], '{"baseCategory": "029014001", "depth1": "100", "depth2": "100006"}'::jsonb, ARRAY['WOMEN']::text[], 7, '[{"product_id": "3135305", "product_url": "https://www.musinsa.com/products/3135305", "audience": "WOMEN"}, {"product_id": "4664068", "product_url": "https://www.musinsa.com/products/4664068", "audience": "WOMEN"}]'::jsonb),
    ('uniqlo', 'uniqlo:57892:107542:107545:107556', 'B', ARRAY['Special Collaborations', 'Uniqlo U', 'Outerwear']::text[], '{"category": "107545", "class": "107542", "gender": "57892", "subcategory": "107556"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "E487882", "product_url": "https://www.uniqlo.com/kr/ko/products/E487882-000/00", "audience": "WOMEN"}]'::jsonb),
    ('uniqlo', 'uniqlo:57892:107542:107549:107594', 'B', ARRAY['Special Collaborations', 'UNIQLO and JW ANDERSON', 'Outerwear']::text[], '{"category": "107549", "class": "107542", "gender": "57892", "subcategory": "107594"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "E488562", "product_url": "https://www.uniqlo.com/kr/ko/products/E488562-000/00", "audience": "WOMEN"}]'::jsonb),
    ('uniqlo', 'uniqlo:57892:57959:57995:58146', 'A', ARRAY['티셔츠 & 스웨트셔츠 & 후리스', '티셔츠 (긴팔 & 반팔)', '유니섹스']::text[], '{"category": "57995", "class": "57959", "gender": "57892", "subcategory": "58146"}'::jsonb, ARRAY['UNISEX']::text[], 1, '[{"product_id": "E479791", "product_url": "https://www.uniqlo.com/kr/ko/products/E479791-000/00", "audience": "UNISEX"}]'::jsonb),
    ('uniqlo', 'uniqlo:57892:57959:98231:98288', 'A', ARRAY['티셔츠 & 스웨트셔츠 & 후리스', '후리스', '티셔츠']::text[], '{"category": "98231", "class": "57959", "gender": "57892", "subcategory": "98288"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "E495636", "product_url": "https://www.uniqlo.com/kr/ko/products/E495636-000/00", "audience": "WOMEN"}]'::jsonb),
    ('uniqlo', 'uniqlo:57893:107543:107551:107613', 'C', ARRAY['Special Collaborations', 'UNIQLO : C', 'Bottoms']::text[], '{"category": "107551", "class": "107543", "gender": "57893", "subcategory": "107613"}'::jsonb, ARRAY['UNISEX']::text[], 1, '[{"product_id": "E489557", "product_url": "https://www.uniqlo.com/kr/ko/products/E489557-000/00", "audience": "UNISEX"}]'::jsonb),
    ('uniqlo', 'uniqlo:57893:107543:107552:107620', 'B', ARRAY['Special Collaborations', 'UNIQLO and JW ANDERSON', 'Outerwear']::text[], '{"category": "107552", "class": "107543", "gender": "57893", "subcategory": "107620"}'::jsonb, ARRAY['UNISEX']::text[], 1, '[{"product_id": "E486821", "product_url": "https://www.uniqlo.com/kr/ko/products/E486821-000/00", "audience": "UNISEX"}]'::jsonb),
    ('uniqlo', 'uniqlo:57893:57966:58035:112644', 'B', ARRAY['아우터', '파카 & 블루종', '윈드블럭']::text[], '{"category": "58035", "class": "57966", "gender": "57893", "subcategory": "112644"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "E490443", "product_url": "https://www.uniqlo.com/kr/ko/products/E490443-000/00", "audience": "MEN"}]'::jsonb),
    ('uniqlo', 'uniqlo:57893:57966:58035:153394', 'B', ARRAY['아우터', '파카 & 블루종', '유니섹스']::text[], '{"category": "58035", "class": "57966", "gender": "57893", "subcategory": "153394"}'::jsonb, ARRAY['UNISEX']::text[], 1, '[{"product_id": "E487424", "product_url": "https://www.uniqlo.com/kr/ko/products/E487424-000/00", "audience": "UNISEX"}]'::jsonb),
    ('uniqlo', 'uniqlo:57893:57966:58038:100397', 'B', ARRAY['아우터', '경량 패딩 (PUFFTECH)', '파카']::text[], '{"category": "58038", "class": "57966", "gender": "57893", "subcategory": "100397"}'::jsonb, ARRAY['UNISEX']::text[], 1, '[{"product_id": "E489110", "product_url": "https://www.uniqlo.com/kr/ko/products/E489110-000/00", "audience": "UNISEX"}]'::jsonb),
    ('uniqlo', 'uniqlo:57893:57968:58048:58451', 'C', ARRAY['팬츠', '진(청바지)', '셀비지']::text[], '{"category": "58048", "class": "57968", "gender": "57893", "subcategory": "58451"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "E492538", "product_url": "https://www.uniqlo.com/kr/ko/products/E492538-000/00", "audience": "MEN"}]'::jsonb),
    ('uniqlo', 'uniqlo:57893:57968:58048:62686', 'C', ARRAY['팬츠', '진(청바지)', 'UNIQLO and JW ANDERSON']::text[], '{"category": "58048", "class": "57968", "gender": "57893", "subcategory": "62686"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "E487742", "product_url": "https://www.uniqlo.com/kr/ko/products/E487742-000/00", "audience": "MEN"}]'::jsonb),
    ('zara', 'zara:1:111:11446', 'E', ARRAY['ZARA', '여성', '오버올', 'C. MONO']::text[], '{"familyId": "111", "section": "1", "subfamilyId": "11446"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "557796494", "product_url": "https://www.zara.com/kr/ko/%E1%84%83%E1%85%B3%E1%84%85%E1%85%A6%E1%84%8B%E1%85%B5%E1%84%91%E1%85%B3-%E1%84%92%E1%85%A9%E1%86%AF%E1%84%90%E1%85%A5%E1%84%82%E1%85%A6%E1%86%A8-%E1%84%87%E1%85%A5%E1%86%AF%E1%84%85%E1%85%AE%E1%86%AB-%E1%84%8C%E1%85%A5%E1%86%B7%E1%84%91%E1%85%B3%E1%84%89%E1%85%AE%E1%84%90%E1%85%B3-p01165729.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:111:334', 'E', ARRAY['ZARA', '여성', '오버올', 'W.PANTS']::text[], '{"familyId": "111", "section": "1", "subfamilyId": "334"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "549534391", "product_url": "https://www.zara.com/kr/ko/zw-%E1%84%8F%E1%85%A5%E1%86%AF%E1%84%85%E1%85%A6%E1%86%A8%E1%84%89%E1%85%A7%E1%86%AB-%E1%84%92%E1%85%A9%E1%86%AF%E1%84%90%E1%85%A5%E1%84%82%E1%85%A6%E1%86%A8-%E1%84%8C%E1%85%A5%E1%86%B7%E1%84%91%E1%85%B3%E1%84%89%E1%85%AE%E1%84%90%E1%85%B3-p02247459.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:115:11453', 'C', ARRAY['ZARA', '여성', '쇼츠', 'C.PTON-LEGGING']::text[], '{"familyId": "115", "section": "1", "subfamilyId": "11453"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "545471721", "product_url": "https://www.zara.com/kr/ko/%E1%84%8B%E1%85%AA%E1%84%91%E1%85%B3%E1%86%AF-%E1%84%8F%E1%85%A9%E1%84%90%E1%85%B3%E1%86%AB-%E1%84%89%E1%85%AD%E1%84%8E%E1%85%B3-p03253111.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:2796:11447', 'A', ARRAY['ZARA', '여성', '스웨트 셔츠', 'C.SUDADERA FANT']::text[], '{"familyId": "2796", "section": "1", "subfamilyId": "11447"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "559742554", "product_url": "https://www.zara.com/kr/ko/%E1%84%8B%E1%85%B5%E1%86%B8%E1%84%8E%E1%85%A6-%E1%84%85%E1%85%B5%E1%84%87%E1%85%A9%E1%86%AB-%E1%84%90%E1%85%B5%E1%84%89%E1%85%A7%E1%84%8E%E1%85%B3-p04805121.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:74:11452', 'E', ARRAY['ZARA', '여성', '드레스', 'C.VESTIDO BASIC']::text[], '{"familyId": "74", "section": "1", "subfamilyId": "11452"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "551376239", "product_url": "https://www.zara.com/kr/ko/%E1%84%8B%E1%85%A5%E1%86%AB%E1%84%87%E1%85%A2%E1%86%AF%E1%84%85%E1%85%A5%E1%86%AB%E1%84%89%E1%85%B3-%E1%84%85%E1%85%A6%E1%84%8B%E1%85%B5%E1%84%89%E1%85%B3-%E1%84%8B%E1%85%AF%E1%86%AB%E1%84%91%E1%85%B5%E1%84%89%E1%85%B3-p05039463.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:74:12094', 'E', ARRAY['ZARA', '여성', '드레스', 'L. VESTIDO']::text[], '{"familyId": "74", "section": "1", "subfamilyId": "12094"}'::jsonb, ARRAY['WOMEN']::text[], 2, '[{"product_id": "545439077", "product_url": "https://www.zara.com/kr/ko/%E1%84%85%E1%85%A6%E1%84%8B%E1%85%B5%E1%84%89%E1%85%B3-%E1%84%89%E1%85%A2%E1%84%90%E1%85%B5%E1%86%AB-%E1%84%86%E1%85%B5%E1%84%83%E1%85%B5-%E1%84%8B%E1%85%AF%E1%86%AB%E1%84%91%E1%85%B5%E1%84%89%E1%85%B3-p05344701.html", "audience": "WOMEN"}, {"product_id": "545441918", "product_url": "https://www.zara.com/kr/ko/%E1%84%85%E1%85%B5%E1%86%BC%E1%84%8F%E1%85%B3%E1%86%AF-%E1%84%8B%E1%85%B5%E1%84%91%E1%85%A6%E1%86%A8%E1%84%90%E1%85%B3-%E1%84%89%E1%85%B3%E1%84%90%E1%85%B3%E1%84%85%E1%85%A2%E1%86%B8-%E1%84%8B%E1%85%AF%E1%86%AB%E1%84%91%E1%85%B5%E1%84%89%E1%85%B3-p04786703.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:74:12267', 'E', ARRAY['ZARA', '여성', '드레스', 'ST. VESTIDO']::text[], '{"familyId": "74", "section": "1", "subfamilyId": "12267"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "569513104", "product_url": "https://www.zara.com/kr/ko/flwrs-drss-p07832216.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:74:6866', 'E', ARRAY['ZARA', '여성', '드레스', 'T.VESTID.PAQUET']::text[], '{"familyId": "74", "section": "1", "subfamilyId": "6866"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "545450206", "product_url": "https://www.zara.com/kr/ko/trf-%E1%84%83%E1%85%A6%E1%84%82%E1%85%B5%E1%86%B7-%E1%84%91%E1%85%A9%E1%84%8F%E1%85%A6%E1%86%BA-%E1%84%86%E1%85%B5%E1%84%82%E1%85%B5-%E1%84%8B%E1%85%AF%E1%86%AB%E1%84%91%E1%85%B5%E1%84%89%E1%85%B3-p05252083.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:75:11281', 'D', ARRAY['ZARA', '여성', '치마', 'KNIT SKIRT']::text[], '{"familyId": "75", "section": "1", "subfamilyId": "11281"}'::jsonb, ARRAY['WOMEN']::text[], 3, '[{"product_id": "545407572", "product_url": "https://www.zara.com/kr/ko/%E1%84%85%E1%85%B5%E1%86%B8-%E1%84%82%E1%85%B5%E1%84%90%E1%85%B3-%E1%84%86%E1%85%B5%E1%84%83%E1%85%B5-%E1%84%89%E1%85%B3%E1%84%8F%E1%85%A5%E1%84%90%E1%85%B3-p03921036.html", "audience": "WOMEN"}, {"product_id": "548709418", "product_url": "https://www.zara.com/kr/ko/%E1%84%82%E1%85%B5%E1%84%90%E1%85%B3-%E1%84%86%E1%85%B5%E1%84%83%E1%85%B5-%E1%84%89%E1%85%B3%E1%84%8F%E1%85%A5%E1%84%90%E1%85%B3-p02142120.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:75:11445', 'D', ARRAY['ZARA', '여성', '치마', 'C. FALDA']::text[], '{"familyId": "75", "section": "1", "subfamilyId": "11445"}'::jsonb, ARRAY['WOMEN']::text[], 3, '[{"product_id": "548759034", "product_url": "https://www.zara.com/kr/ko/%E1%84%8B%E1%85%B5%E1%86%AB%E1%84%90%E1%85%A5%E1%84%85%E1%85%A9%E1%86%A8-%E1%84%86%E1%85%B5%E1%86%A8%E1%84%89%E1%85%B3-%E1%84%89%E1%85%B3%E1%84%8F%E1%85%A5%E1%84%90%E1%85%B3-p02335627.html", "audience": "WOMEN"}, {"product_id": "555130323", "product_url": "https://www.zara.com/kr/ko/%E1%84%8B%E1%85%A2%E1%84%82%E1%85%B5%E1%84%86%E1%85%A5%E1%86%AF-%E1%84%91%E1%85%B3%E1%84%85%E1%85%B5%E1%86%AB%E1%84%90%E1%85%B3-%E1%84%90%E1%85%B2%E1%86%AF-%E1%84%89%E1%85%B3%E1%84%8F%E1%85%A5%E1%84%90%E1%85%B3-p05039408.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:75:13812', 'D', ARRAY['ZARA', '여성', '치마', 'L. FALDA']::text[], '{"familyId": "75", "section": "1", "subfamilyId": "13812"}'::jsonb, ARRAY['WOMEN']::text[], 3, '[{"product_id": "545441924", "product_url": "https://www.zara.com/kr/ko/%E1%84%8F%E1%85%A9%E1%86%AB%E1%84%90%E1%85%B3%E1%84%85%E1%85%A1%E1%84%89%E1%85%B3%E1%84%90%E1%85%B3-%E1%84%83%E1%85%B3%E1%84%85%E1%85%A6%E1%84%8B%E1%85%B5%E1%84%91%E1%85%B3-%E1%84%86%E1%85%B5%E1%84%83%E1%85%B5-%E1%84%89%E1%85%B3%E1%84%8F%E1%85%A5%E1%84%90%E1%85%B3-p04786702.html", "audience": "WOMEN"}, {"product_id": "545458974", "product_url": "https://www.zara.com/kr/ko/%E1%84%91%E1%85%B3%E1%86%AF%E1%84%85%E1%85%A1%E1%84%8B%E1%85%AF-%E1%84%85%E1%85%A6%E1%84%8B%E1%85%B5%E1%84%89%E1%85%B3-%E1%84%91%E1%85%A2%E1%84%90%E1%85%A5%E1%86%AB-%E1%84%89%E1%85%B3%E1%84%8F%E1%85%A5%E1%84%90%E1%85%B3-p01067711.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:76:11442', 'A', ARRAY['ZARA', '여성', '셔츠', 'C.CTAS FANTASI']::text[], '{"familyId": "76", "section": "1", "subfamilyId": "11442"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "547831836", "product_url": "https://www.zara.com/kr/ko/100-%E1%84%86%E1%85%A7%E1%86%AB-%E1%84%87%E1%85%A5%E1%84%90%E1%85%B3%E1%86%AB-%E1%84%89%E1%85%A7%E1%84%8E%E1%85%B3-p00264700.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:92:11453', 'C', ARRAY['ZARA', '여성', '버뮤다반바지', 'C.PTON-LEGGING']::text[], '{"familyId": "92", "section": "1", "subfamilyId": "11453"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "549571010", "product_url": "https://www.zara.com/kr/ko/%E1%84%8F%E1%85%A9%E1%84%90%E1%85%B3%E1%86%AB-%E1%84%83%E1%85%B3%E1%84%85%E1%85%A9%E1%84%89%E1%85%B3%E1%84%90%E1%85%B3%E1%84%85%E1%85%B5%E1%86%BC-%E1%84%87%E1%85%A5%E1%84%86%E1%85%B2%E1%84%83%E1%85%A1-%E1%84%91%E1%85%A2%E1%86%AB%E1%84%8E%E1%85%B3-p00858733.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:1:92:393', 'C', ARRAY['ZARA', '여성', '버뮤다반바지', 'T.BERMUDAS']::text[], '{"familyId": "92", "section": "1", "subfamilyId": "393"}'::jsonb, ARRAY['WOMEN']::text[], 1, '[{"product_id": "545409065", "product_url": "https://www.zara.com/kr/ko/%E1%84%87%E1%85%A5%E1%84%90%E1%85%B3%E1%86%AB-%E1%84%86%E1%85%B5%E1%84%82%E1%85%B5-%E1%84%89%E1%85%AD%E1%84%8E%E1%85%B3-p04391502.html", "audience": "WOMEN"}]'::jsonb),
    ('zara', 'zara:2:2796:13522', 'A', ARRAY['ZARA', '남성', '스웨트 셔츠', 'ATH B. Sudadera']::text[], '{"familyId": "2796", "section": "2", "subfamilyId": "13522"}'::jsonb, ARRAY['MEN']::text[], 1, '[{"product_id": "545448926", "product_url": "https://www.zara.com/kr/ko/%E1%84%90%E1%85%A6%E1%84%8F%E1%85%B3%E1%84%82%E1%85%B5%E1%84%8F%E1%85%A5%E1%86%AF-%E1%84%92%E1%85%AE%E1%84%83%E1%85%B3-%E1%84%89%E1%85%B3%E1%84%8B%E1%85%B0%E1%84%90%E1%85%B3%E1%84%89%E1%85%A7%E1%84%8E%E1%85%B3-p04387316.html", "audience": "MEN"}]'::jsonb),
    ('zara', 'zara:2:92:12458', 'C', ARRAY['ZARA', '남성', '버뮤다반바지', 'B.Bermuda Resto']::text[], '{"familyId": "92", "section": "2", "subfamilyId": "12458"}'::jsonb, ARRAY['MEN']::text[], 2, '[{"product_id": "545477777", "product_url": "https://www.zara.com/kr/ko/%E1%84%8F%E1%85%A9%E1%86%AB%E1%84%90%E1%85%B3%E1%84%85%E1%85%A1%E1%84%89%E1%85%B3%E1%84%90%E1%85%B3-%E1%84%86%E1%85%B5%E1%87%80%E1%84%83%E1%85%A1%E1%86%AB-%E1%84%89%E1%85%AD%E1%84%8E%E1%85%B3-p07200320.html", "audience": "MEN"}, {"product_id": "593634064", "product_url": "https://www.zara.com/kr/ko/%E1%84%8F%E1%85%A5%E1%86%B7%E1%84%91%E1%85%A9%E1%84%90%E1%85%B3-%E1%84%89%E1%85%B3%E1%84%90%E1%85%B3%E1%84%85%E1%85%A5%E1%86%A8%E1%84%8E%E1%85%A5-%E1%84%87%E1%85%A5%E1%84%86%E1%85%B2%E1%84%83%E1%85%A1-%E1%84%91%E1%85%A2%E1%86%AB%E1%84%8E%E1%85%B3-p07484401.html", "audience": "MEN"}]'::jsonb)
  ) audited(source_code, source_category_key, group_code, category_path, source_ids,
            audience_codes, product_count, sample_products)
LOOP
    INSERT INTO fitmatch_catalog.source_category_comparison_groups (
      policy_version, source_code, source_category_key, group_code, disposition,
      category_path, source_ids, source_names, audience_codes, product_count,
      sample_products, mapping_basis, notes, source_record
    ) VALUES (
      'retailer-comparison-groups-v3-seven-20260911', candidate.source_code, candidate.source_category_key,
      candidate.group_code, 'COMPARABLE', candidate.category_path, candidate.source_ids,
      jsonb_build_object('breadcrumb', candidate.category_path),
      candidate.audience_codes, candidate.product_count, candidate.sample_products,
      'QA400_EXACT_CATEGORY_20261228', ARRAY[]::text[],
      jsonb_build_object('source', 'qa400_retailer_api_and_official_breadcrumb', 'reviewed_on', '2026-12-28')
    ) ON CONFLICT (policy_version, source_code, source_category_key, group_code) DO NOTHING;

    SELECT * INTO STRICT current_value
      FROM fitmatch_catalog.source_category_comparison_groups
     WHERE policy_version = 'retailer-comparison-groups-v3-seven-20260911'
       AND source_code = candidate.source_code AND source_category_key = candidate.source_category_key;

    IF current_value.mapping_basis IS DISTINCT FROM 'QA400_EXACT_CATEGORY_20261228'
       OR current_value.group_code IS DISTINCT FROM candidate.group_code
       OR current_value.disposition IS DISTINCT FROM 'COMPARABLE'
       OR current_value.category_path IS DISTINCT FROM candidate.category_path
       OR current_value.source_ids IS DISTINCT FROM candidate.source_ids THEN
      RAISE EXCEPTION 'Existing retailer policy collision: %', candidate.source_category_key;
    END IF;
  END LOOP;
END
$qa400_categories$;

-- These canonical source codes already exist in QA. The new parser supplies
-- the verified ruler parser code; unverified ruler records use a different code.
-- Skirt and dress length retain their official raw labels and values.
DO $qa400_measurement_aliases$
DECLARE
  reviewed record;
  native_code text;
BEGIN
  FOR reviewed IN SELECT * FROM (VALUES
    ('tops', '가슴둘레', 'chest_circumference', 'garment_chest_circumference'),
    ('tops', '어깨너비', 'shoulder_width', 'shoulder_seam_to_seam'),
    ('tops', '소매길이', 'sleeve_length', 'sleeve_shoulder_seam_to_cuff'),
    ('skirts', '허리둘레', 'waist_circumference', 'garment_waist_circumference'),
    ('skirts', '엉덩이둘레', 'hip_circumference', 'garment_hip_circumference'),
    ('skirts', '밑단너비', 'hem_width', 'hem_edge_to_edge'),
    ('dresses', '가슴둘레', 'chest_circumference', 'garment_chest_circumference'),
    ('dresses', '허리둘레', 'waist_circumference', 'garment_waist_circumference')
  ) allowed(category_code, raw_code, canonical_code, basis)
  LOOP
    native_code := 'eight_seconds.' || reviewed.canonical_code || '.' || reviewed.basis;
    IF NOT EXISTS (
      SELECT 1 FROM fitmatch_vnext.source_measurements s
      JOIN fitmatch_vnext.source_measurement_mappings m USING (source_measurement_code)
      JOIN fitmatch_vnext.fitmatch_measurements fm ON fm.measurement_code = m.fitmatch_measurement_code
      WHERE s.source_measurement_code = native_code
        AND s.source_code = 'eight_seconds' AND s.is_active AND s.is_comparable
        AND s.measurement_basis_code = reviewed.basis AND s.native_unit_code = 'cm'
        AND m.fitmatch_measurement_code = reviewed.canonical_code
        AND m.is_active AND m.is_verified AND m.scale_factor = 1 AND m.offset_value = 0
        AND fm.canonical_basis_code = reviewed.basis AND fm.canonical_unit_code = 'cm' AND fm.is_active
        AND fm.representation_code = s.representation_code
    ) THEN
      RAISE EXCEPTION 'Existing exact measurement dictionary entry required: %', native_code;
    END IF;
    IF EXISTS (
      SELECT 1 FROM fitmatch_vnext.source_measurement_aliases a
      WHERE a.source_code = 'eight_seconds' AND a.parser_code = 'eight_seconds'
        AND a.fitmatch_category_code = reviewed.category_code
        AND a.raw_code = reviewed.raw_code
        AND (
          a.source_measurement_code IS DISTINCT FROM native_code OR NOT a.is_active OR NOT a.is_verified
          OR a.raw_label IS DISTINCT FROM reviewed.raw_code OR a.priority IS DISTINCT FROM 10
          OR a.garment_type_code IS NOT NULL
        )
    ) THEN
      RAISE EXCEPTION 'Existing measurement alias conflict: % / %', reviewed.category_code, reviewed.raw_code;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM fitmatch_vnext.source_measurement_aliases a
      WHERE a.source_code = 'eight_seconds' AND a.parser_code = 'eight_seconds'
        AND a.fitmatch_category_code = reviewed.category_code AND a.raw_code = reviewed.raw_code
    ) THEN
      INSERT INTO fitmatch_vnext.source_measurement_aliases (
        source_code, parser_code, raw_code, raw_label, normalized_label,
        fitmatch_category_code, source_measurement_code, priority, is_verified, is_active
      ) VALUES (
        'eight_seconds', 'eight_seconds', reviewed.raw_code, reviewed.raw_code,
        fitmatch_vnext.normalize_measurement_label(reviewed.raw_code),
        reviewed.category_code, native_code, 10, true, true
      );
    END IF;
  END LOOP;
END
$qa400_measurement_aliases$;

CREATE OR REPLACE FUNCTION fitmatch_vnext.product_comparison_group(p_product_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  product_row fitmatch_vnext.products%rowtype;
  mapping_row record;
  legacy_zara_key text;
  verified_alias boolean := false;
begin
  select * into product_row
  from fitmatch_vnext.products p where p.id = p_product_id;
  if not found then return null; end if;

  select o.group_code, o.disposition, o.source_category_key,
         'PRODUCT_OVERRIDE'::text as mapping_source
    into mapping_row
  from fitmatch_catalog.product_comparison_group_overrides o
  where o.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
    and o.source_code = product_row.source_code
    and o.external_product_id = product_row.source_product_key
  limit 1;

  if not found then
    if product_row.source_code='zara'
       and nullif(product_row.source_extra->>'family_id','') is not null
       and nullif(product_row.source_extra->>'subfamily_id','') is not null then
      legacy_zara_key := 'zara-legacy:'
        || (product_row.source_extra->>'family_id') || ':'
        || (product_row.source_extra->>'subfamily_id');
    end if;

    select m.group_code, m.disposition, m.source_category_key,
           'RETAILER_CATEGORY'::text as mapping_source
      into mapping_row
    from fitmatch_catalog.source_category_comparison_groups m
    where m.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
      and m.source_code = product_row.source_code
      and m.mapping_basis is distinct from 'QA400_EXACT_CATEGORY_20261228'
      and (
        -- Exact official category IDs precede presentation-path compatibility.
        (product_row.source_code = 'zara'
         and product_row.source_extra #>> '{structured_facts,retailer_api,details,product,id}' = product_row.source_product_key
         and m.source_category_key = concat('zara:',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,section}', ':',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,familyId}', ':',
           product_row.source_extra #>> '{structured_facts,retailer_api,details,product,subfamilyId}'))
        or array_to_string(m.category_path, ' > ') =
          product_row.source_extra ->> 'source_category_path'
        or array_to_string(
          m.category_path[2:cardinality(m.category_path)], ' > '
        ) = product_row.source_extra ->> 'source_category_path'
        -- Exact compatibility for two verified UNIQLO breadcrumb renames.
        -- Keep original paths and product overrides; never infer from a leaf/name.
        or (
          product_row.source_code = 'uniqlo'
          and m.source_category_key in (
            'uniqlo:57892:95354:95362:95381',
            'uniqlo:57892:95354:95362:95388'
          )
          and m.category_path[1:3] =
            ARRAY['WOMEN','셔츠 & 블라우스','셔츠 & 블라우스']::text[]
          and product_row.source_extra ->> 'source_category_path' in (
            array_to_string(ARRAY['셔츠 & 블라우스 & 폴로셔츠']
              || m.category_path[3:cardinality(m.category_path)], ' > '),
            array_to_string(ARRAY['WOMEN','셔츠 & 블라우스 & 폴로셔츠']
              || m.category_path[3:cardinality(m.category_path)], ' > ')
          )
        )
        or m.source_category_key = legacy_zara_key
      )
    order by case
      when product_row.source_code = 'zara'
        and product_row.source_extra #>> '{structured_facts,retailer_api,details,product,id}' = product_row.source_product_key
        and m.source_category_key = concat('zara:',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,section}', ':',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,familyId}', ':',
          product_row.source_extra #>> '{structured_facts,retailer_api,details,product,subfamilyId}') then 0
      when m.source_category_key=legacy_zara_key then 1 else 2 end
    limit 1;
  end if;

  -- UNIQLO's live breadcrumb uses '다운' for two paths recorded as
  -- '다운 & 패딩' in the comparison catalog. Match the complete path,
  -- optionally with the catalog's audience head, and require consensus.
  if not found and product_row.source_code = 'uniqlo' then
    select min(m.group_code) as group_code,
           min(m.disposition) as disposition,
           case when count(*) = 1 then min(m.source_category_key) end as source_category_key,
           'RETAILER_CATEGORY'::text as mapping_source
      into mapping_row
    from (values
      (array['아우터','다운','심리스'], array['아우터','다운 & 패딩','심리스']),
      (array['아우터','다운','재킷'], array['아우터','다운 & 패딩','재킷'])
    ) as alias(live_path, catalog_path)
    join fitmatch_catalog.source_category_comparison_groups m
      on m.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
     and m.source_code = 'uniqlo'
     and m.mapping_basis is distinct from 'QA400_EXACT_CATEGORY_20261228'
     and m.category_path[1] in ('MEN','WOMEN')
     and m.category_path[2:cardinality(m.category_path)] = alias.catalog_path
    where product_row.source_extra ->> 'source_category_path' in (
      array_to_string(alias.live_path, ' > '),
      array_to_string(array[m.category_path[1]] || alias.live_path, ' > ')
    )
    having bool_and(m.disposition is not distinct from 'COMPARABLE'
                    and m.group_code is not distinct from 'B');
    verified_alias := found;
  end if;

  -- These audited paths require the exact complete official IDs and product
  -- identity. Existing product overrides and prior mappings keep precedence.
  if not found then
    select m.group_code, m.disposition, m.source_category_key,
           'RETAILER_CATEGORY'::text as mapping_source
      into mapping_row
      from fitmatch_catalog.source_category_comparison_groups m
     where m.policy_version = 'retailer-comparison-groups-v3-seven-20260911'
       and m.source_code = product_row.source_code
       and m.mapping_basis = 'QA400_EXACT_CATEGORY_20261228'
       and array_to_string(m.category_path, ' > ') =
           product_row.source_extra->>'source_category_path'
       and case product_row.source_code
         when 'eight_seconds' then
           product_row.source_extra#>>'{structured_facts,ssf_category_codes}' =
           m.source_ids->>'breadcrumb_ids'
         when 'musinsa' then
           product_row.source_extra#>>'{structured_facts,retailer_api,details,data,goodsNo}' =
           product_row.source_product_key
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,data,category,categoryDepth1Code}' =
           m.source_ids->>'depth1'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,data,category,categoryDepth2Code}' =
           m.source_ids->>'depth2'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,data,baseCategory}' =
           m.source_ids->>'baseCategory'
         when 'uniqlo' then
           product_row.source_extra#>>'{structured_facts,retailer_api,details,result,productId}' =
           product_row.source_product_key || '-000'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,result,breadcrumbs,gender,id}' =
           m.source_ids->>'gender'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,result,breadcrumbs,class,id}' =
           m.source_ids->>'class'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,result,breadcrumbs,category,id}' =
           m.source_ids->>'category'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,result,breadcrumbs,subcategory,id}' =
           m.source_ids->>'subcategory'
         when 'zara' then
           product_row.source_extra#>>'{structured_facts,retailer_api,details,product,id}' =
           product_row.source_product_key
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,product,section}' =
           m.source_ids->>'section'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,product,familyId}' =
           m.source_ids->>'familyId'
           and product_row.source_extra#>>'{structured_facts,retailer_api,details,product,subfamilyId}' =
           m.source_ids->>'subfamilyId'
         else false
       end
     order by m.source_category_key
     limit 1;
  end if;

  if not found then
    return jsonb_build_object(
      'status', 'REVIEW', 'group_code', null, 'display_name', null,
      'policy_version', 'retailer-comparison-groups-v3-seven-20260911',
      'mapping_source', 'UNMAPPED'
    );
  end if;

  return jsonb_build_object(
    'status', mapping_row.disposition,
    'group_code', case when mapping_row.group_code in ('A','B','C','D','E','F','G')
      then mapping_row.group_code else null end,
    'display_name', (select g.display_name from fitmatch_catalog.comparison_groups g
      where g.group_code = mapping_row.group_code),
    'policy_version', 'retailer-comparison-groups-v3-seven-20260911',
    'mapping_source', mapping_row.mapping_source,
    'source_category_key', mapping_row.source_category_key
  ) || case when verified_alias
    then jsonb_build_object('mapping_method', 'VERIFIED_CATEGORY_ALIAS')
    else '{}'::jsonb end;
end
$function$;
