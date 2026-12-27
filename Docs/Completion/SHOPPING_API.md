# FitMatch 쇼핑몰과 상품 목록 API

2026년 12월 27일 · `feature/8seconds` · 개발 QA

에잇세컨즈를 네 번째 판매처로 추가했다. 공개 상품 페이지와 상품 실측표를 사용하며 정식 제휴 피드나 전 상품 수집 기능은 없다. 아래 후보 조사와 당시 HTTP 결과는 추가 이전 기록이다.

## 1. 현재 앱이 받는 데이터

에잇세컨즈는 www.ssfshop.com 또는 m.ssfshop.com의 `/8-seconds/GM…/good` 상품 링크를 받는다. 다른 입점 브랜드는 제외한다. GM 번호와 색상 품번을 상품·옵션 계층으로 구분한다. IT 번호의 재고와 실측표 열은 원본 사이즈 표기가 정확히 같은 경우만 연결한다. 원문 전체를 저장하지 않는다. 판매처별 실측 승인 근거는 [개발 서버 등록 자료](../../supabase/sql/qa/20261227100000_eight_seconds_retailer_reference.sql)에 있다.

추천 탭의 쇼핑몰은 `FitMatchDiscovery.Shop`의 4개 값으로 정해진다. 최초 목록은 `FitMatchDiscoveryCatalog.initial`의 **29개 상품**이다. 각 쇼핑몰의 전 상품을 가져오는 기능이나 서버에서 쇼핑몰을 추가하는 목록 API는 이 경로에 없다. 사용자가 직접 넣는 상품 링크의 범위는 이 목록과 별개다.

| 쇼핑몰 | 추천 목록 | 가격·재고 조회 | 실측 조회 |
| --- | ---: | --- | --- |
| 유니클로 | 14개 | `www.uniqlo.com/kr/api/commerce/v5/ko/products/{id}-000/price-groups/00`과 그 아래 `/stock`을 조회한다. 색상과 기장 옵션을 대조한다. | 같은 products 아래 `/size-charts`에 `productIdsWithColorCode` 전달. 신체 권장치와 의류 실측을 분리한다. |
| 무신사 | 6개 | `goods-detail.musinsa.com/api2/goods/{goodsNo}`에서 가격과 판매 상태를 받는다. 상세에서 `/options`의 값 ID를 `POST /options/v2/prioritized-inventories`에 보내 옵션별 재고를 확인한다. | 상품 하위 `/actual-size`. 옵션 값과 실제 판매 단위의 ID를 구분한다. |
| ZARA | 5개 | 한국 상품 URL에서 선택 옵션 `v1`을 유지하고 `ajax=true`로 조회한다. 선택 색상의 현재가·이전가와 사이즈별 판매 상태를 대조한다. | `www.zara.com/itxrest/4/catalog/store/11717/product/{id}/size-measure-guide`. 내부 상품 ID와 카탈로그 항목 ID를 서로 대체하지 않는다. |
| 에잇세컨즈 | 4개 | SSF샵의 한국 상품 상세에서 JSON-LD, 표시 가격, 구매 폼, IT 옵션 번호와 재고를 대조한다. | /public/goods/detail/realSize의 상품별 cm 실측표만 사용한다. 신체 조견표와 회원 조건부 가격은 각각 실측과 일반 판매가에서 제외한다. |

앱이 이용하는 판매처 웹 요청 경로다. 외부 개발자에게 제공되는 정식 대량 공급 계약은 확인되지 않았다. [기존 QA 가격 정책](DISCOVERY.md)에 따라 정가·할인가와 조건부 혜택을 분리한다. 직전 QA 수집에서 25개 중 24개 판매 중, 1개 판매 중지, 할인·조건부 가격 6개였다. 현재 판매 보장이나 전 사이즈 재고 확인을 뜻하지 않는다.

근거 파일은 [판매처](../../FitMatch/Services/FitMatchDiscovery.swift), [목록과 가격](../../FitMatch/Services/FitMatchDiscoveryCatalog.swift), [유니클로](../../FitMatch/Services/UNIQLOParser.swift), [무신사](../../FitMatch/Services/MusinsaActualSizeAPIParser.swift), [ZARA](../../FitMatch/Services/ZARAParser.swift)다.

## 2. 쇼핑몰 목록과 상품 목록을 받는 방법

| 구분 | 문서에서 확인한 기능 | FitMatch에서 확인할 조건 |
| --- | --- | --- |
| 국내 쇼핑몰 목록 | [링크프라이스 광고주 조회](https://github.com/linkprice/AffiliateSetup/blob/master/docs/%EA%B4%91%EA%B3%A0%EC%A3%BC_%EC%A1%B0%ED%9A%8C_%EC%98%A4%ED%94%88_API_1.0.md)의 `/ci/service/all_merchant/{매체ID}/all/cps`는 전체, `/apr/cps`는 제휴 승인된 광고주를 조회한다. 업종·광고주 ID·주소·딥링크 가능 여부를 구분할 수 있다. | 제휴망 참여사 범위만 포함한다. 문서 예시는 HTTP다. 실제 매체 ID를 보내기 전에 현행 HTTPS 지원·발급 조건과 앱 노출 권한 확인이 필요하다. |
| 국내 상품 후보 | [링크프라이스 핫딜·딥링크](https://www.linkprice.com/affiliate/views/affiliate_marketing/plus_service_api.html)에서 제휴사의 인기·최저가 상품과 구매 링크를 다룬다. | 전체 상품이나 정가·선택 옵션 재고·의류 실측의 공급 여부는 미확인이다. 제휴 수익을 사이즈 적합성에 반영하지 않는다. |
| 자사몰 상품 목록 | [카페24 Front](https://apidocs.cafe24.com/docs/guide/front-api-authentication)에서 개별 몰과 앱을 식별한다. `GET /api/v2/products`로 [상품 목록](https://apidocs.cafe24.com/docs/2026-09-01/front/get-products), 상품 하위 [variants](https://apidocs.cafe24.com/docs/2026-09-01/front/get-products-by-product-no-variants)와 [discountprice](https://apidocs.cafe24.com/docs/2026-09-01/front/get-products-by-product-no-discountprice)로 품목 및 할인 판매가를 조회한다. | 몰별 연결과 공개 범위를 확인한다. 실측·색상별 재고는 별도 검증 대상이다. |
| 자사몰 상품 목록 | [Shopify Storefront products](https://shopify.dev/docs/api/storefront/latest/queries/products)와 [ProductVariant](https://shopify.dev/docs/api/storefront/latest/objects/ProductVariant)에서 선택 옵션, 가격, 비교 가격, 판매 가능 여부, 제공 시 판매 가능 수량을 확인할 수 있다. | 스토어별 권한과 통화를 확인한다. 비교 가격을 무조건 정가로 표시하지 않는다. 실측의 별도 제공 여부를 확인한다. |
| 해외 쇼핑몰 목록 | [Awin 프로그램 목록](https://help.awin.com/apidocs/get-program-information)의 `GET /publishers/{publisherId}/programmes`에서 국가와 제휴 상태를 구분할 수 있다. [상품 피드](https://help.awin.com/developers/docs/product-feed-publisher-guide-intro)는 별도다. | 한국 배송·원화·참여 브랜드·피드 접근 여부는 미확인이다. |
| 네이버 | 개발자센터의 기존 쇼핑 검색은 [2026년 7월 31일 종료 공지](https://developers.naver.com/notice/article/32973)가 있다. [쇼핑 인사이트](https://api.ncloud-docs.com/docs/naver-api-hub-shopping-insight-keywords)는 키워드 동향을 제공한다. | 기존 쇼핑 검색 URL을 공급원으로 채택하지 않는다. 인사이트로 상품 가격이나 재고를 채울 수 없다. |

## 3. 추가 후보

아래는 판매처가 공개한 **상품 예시**를 확인한 결과다. 네 곳 모두 FitMatch의 제휴 승인이나 대량 목록·옵션 재고 API 연결은 검증하지 않았다.

| 우선순위 | 실제 확인 자료 | 다음 판정 기준 |
| --- | --- | --- |
| 1. 에잇세컨즈 · SSF샵 | [워시드 코튼 와이드핏 팬츠](https://www.ssfshop.com/8-seconds/GM0025082219627/good)의 5개 사이즈에 허리·엉덩이 둘레, 앞밑위, 아웃심, 허벅지·밑단 너비가 있다. | 같은 페이지의 신체 조견표를 제외하고 상품 실측만 승인한다. |
| 2. 탑텐 · 굿웨어몰 | [웜업 2WAY 팬츠](https://www.goodwearmall.com/product/MBF4PP2051BR/detail?adfrom=organic_seo&trackDtl=search_gwear_%EB%B0%94%EC%A7%80&trackNo=search)와 [필드 슬랙스](https://topten10.goodwearmall.com/m/product/MBE5PP1090DCH/detail?trackDtl=search_club_MBE&trackNo=search)에 허리·엉덩이 둘레, 인심, 총기장이 6개 사이즈로 구분된다. | 가격·재고를 받을 정식 경로와 허리 측정 위치, 밴딩 상태를 확인한다. 인심으로 총기장을 대체하지 않는다. |
| 3. 스파오 | [롱 와이드 진](https://www.spao.com/i/item?itemNo=2605001079&lowerVendNo=LV26000002)에서 출시가 49,900원, 판매가 39,900원과 사이즈 선택 영역을 확인했다. | 사이즈별 공식 수치와 옵션 재고를 확인할 때까지 쇼핑 후보로만 검토한다. |
| 4. 29CM | [크림진](https://www.29cm.co.kr/products/578897)에는 너비 표, [부츠컷 데님](https://www.29cm.co.kr/products/2798209)에는 단면 설명이 있다. | 정식 접근 경로가 필요하다. 브랜드별 표 형식과 측정 기준이 다르다. |

### 공개 페이지 6개를 직접 요청한 결과

2026-12-27 17시 22분 KST에 로그인 없이 상품 페이지를 일반 GET으로 확인했다. 위의 실측 항목은 검색에 공개된 판매처 상품 설명에서 확인했다. 페이지 초기 HTML만 읽어 동일한 실측표를 자동 추출하지는 못했다. 별도 제휴 API 인증이나 접근 제한 우회는 하지 않았다.

| 판매처 | HTTP | 초기 HTML의 상품 데이터(JSON-LD) | 해석 |
| --- | --- | --- | --- |
| SSF샵 | 200 | 해당 상품명, 35,900원, InStock | 상품 단위 제안 1건. 색상·사이즈별 재고와 이전가 미검증 |
| 굿웨어몰 2개 | 각각 200 | 상품명·가격·SKU가 빈 문자열인데 OutOfStock이 있었다. | 상품을 식별할 수 없으므로 품절 판정 보류 |
| 스파오 | 200 | 품번 SPTJGA9G51, 39,900원, InStock | 상품 단위 제안 1건. 옵션별 잔량 미검증 |
| 29CM 2개 | 각각 403 | 응답 본문 분석 중단 | 서비스에서 직접 가져올 수 있는지 미확인 |

가격은 관측 시점의 예시다. 상품 단위 판매 상태만으로 사용자에게 추천한 사이즈가 구매 가능하다고 표시하지 않는다.

## 4. 다음 작업 제안

1. 링크프라이스에서 패션 업종과 앱 제휴가 가능한 판매처를 확인한다. 제휴 목록에 후보가 없으면 해당 몰에 직접 상품 피드와 노출 권한을 확인한다.
2. 에잇세컨즈부터 같은 품번·색상·기장의 정가, 할인가, 옵션 재고와 실측표를 대조한다. 판매 단위가 다른 가격과 재고를 합치지 않는다. 실측이 없거나 둘레와 단면의 기준이 불명확하면 해당 수치를 계산에서 제외한다.
3. 앱에 내려줄 판매처 목록과 판매처별 상품 목록을 구분한다. 상품별로 가격·재고 확인 시각, 사이즈 추천 가능 여부와 제외 사유를 저장한다. 쇼핑몰 연동 확대는 별도 구현·QA 검증 후 결정한다.

## 에잇세컨즈 검증 결과

2026년 12월 27일, 개발 서버에서 확인한 사례다. 앱에서 만든 요청을 전용 QA 계정으로 상품 관측 함수에 전달했다. 다시 조회한 원본 건수와 서버가 승인한 항목별 값·단위·사이즈를 대조했다.

| 에잇세컨즈 상품 | 진입 경로 | 사이즈 수 | 원본 실측 | 비교 승인 |
| --- | --- | ---: | ---: | ---: |
| [워시드 코튼 와이드핏 팬츠](https://www.ssfshop.com/8-seconds/GM0025082219627/good) | 추천 | 5 | 30 | 25 |
| [에센셜 세미와이드 핏 데님 팬츠](https://www.ssfshop.com/8-seconds/GM0025121591698/good) | 추천 | 7 | 42 | 35 |
| [스트라이프 라운드넥 카디건](https://www.ssfshop.com/8-seconds/GM0026073163535/good) | 추천 | 3 | 27 | 12 |
| [집업 스트라이프 카디건](https://www.ssfshop.com/8-seconds/GM0026090910772/good) | 추천 | 3 | 24 | 12 |
| [저지 코듀로이 와이드 팬츠](https://www.ssfshop.com/8-seconds/GM0026092937973/good) | 링크 | 4 | 24 | 20 |
| [코튼 투턱 와이드 팬츠](https://www.ssfshop.com/8-seconds/GM0026020349104/good) | 링크 | 4 | 20 | 20 |
| [써머 NC 세미와이드 팬츠](https://www.ssfshop.com/8-seconds/GM0026062632572/good) | 링크 | 5 | 40 | 25 |
| **합계** | | **31** | **207** | **149** |

### 개인화 추천 사례

기존 개인화 함수 v2를 그대로 사용했다. 표본은 개발 QA 계정에 등록한 테스트용 의류다.

- 워시드 팬츠 084를 잘 맞는 옷으로 등록하자 저지 코듀로이 팬츠 XL을 추천했다. 허리둘레는 3cm 작고, 엉덩이둘레는 4cm 크고, 아웃심은 2cm 더 길었다. 실측 근접도는 88점이다. 옷장 항목을 삭제한 뒤에도 저장했던 결과를 같은 요청으로 다시 조회했다.
- 워시드 076과 데님은 사이즈 7개를 직접 비교할 수 있다. 자동 판정은 엉덩이와 허리둘레 등에서 차이가 커 추천을 보류했다. 두 카디건은 직접 비교할 수 있는 사이즈가 3개다. 공식 표의 옷길이를 앞·뒷기장 중 하나로 확정할 수 없어 자동 판정에 필요한 기장이 없었다. 두 보류 결과는 개인화 추천 기록에 저장하지 않는다.
- 워시드 080은 실측표에만 있었다. 판매 옵션과 일치하는 076·084의 재고와 078·082의 품절만 확인했다. 정가 59,900원과 조건부 35,900원은 확인 당시 가격이다.
