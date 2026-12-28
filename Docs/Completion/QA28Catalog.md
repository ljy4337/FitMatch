# QA 28 추천 상품 수집

2026-12-28 01:46 KST에 한국 판매처 공개 상품으로 확인했다. 추천 카탈로그는 29개에서 49개로 늘었다. 유니클로 8개, 에잇세컨즈 12개를 추가했다. 무신사와 자라의 기존 후보는 유지한다.

## 검증 방법

- 유니클로는 공식 한국 매장 목록에서 상품 번호와 색상을 찾는다. 같은 도메인의 제품 API가 반환한 품번·가격 그룹·색상·기장과, 재고 API의 사이즈별 L2 ID를 대조한다. 구매 가능한 사이즈들의 KRW 실구매가가 일치하는 후보를 추가한다.
- 에잇세컨즈는 이미 QA에서 승인된 카디건·치노·와이드팬츠의 판매처 카테고리 코드를 사용한다. 목록의 상품 번호, 상세의 브랜드·구매 폼·색상 SKU·정형화된 가격·옵션 번호를 대조한다. 같은 GM 상품 실측표가 단일 의류용 cm 표인지 확인한다. 팬츠는 허리둘레·엉덩이둘레·아웃심 라벨이 모두 있는 경우를 골랐다.
- 아래 금액은 확인 당시 응답이다. 에잇세컨즈 응답의 가격에는 회원 조건이 있을 수 있다. 앱은 초기 후보에 가격과 재고를 보관하지 않으며 기존 판매처 파서의 정가·할인가·조건부 가격 판정과 최신 재고 조회를 적용한다.
- 여러 실측표가 있는 스카프 세트 카디건 `GM0026092230516`과 승인된 엉덩이둘레 라벨이 없는 와이드 슬랙스 `GM0026101658947`는 제외했다. 단일 표인 카디건에서도 판매처의 옷길이를 임의로 등길이로 변환하지 않는다.
- 유니클로 치노 목록은 첫 실행에서는 정상, 뒤 요청에서는 상품 링크가 비어 있었다. 첫 실행에서 확보한 2개 상품의 동일 색상·기장 구매 가능 여부를 공식 API에서 각각 다시 확인했다.

| 판매처 | 상품 | 확인한 KRW 가격 | 구매 가능 옵션 |
| --- | --- | ---: | ---: |
| 유니클로 | [메리노크루넥스웨터](<https://store-kr.uniqlo.com/kr/ko/products/E450535-000/00?colorDisplayCode=65>) | 49,900 | 7 |
| 유니클로 | [메리노V넥스웨터](<https://store-kr.uniqlo.com/kr/ko/products/E450536-000/00?colorDisplayCode=69>) | 39,900 | 7 |
| 유니클로 | [메리노터틀넥스웨터](<https://store-kr.uniqlo.com/kr/ko/products/E486066-000/00?colorDisplayCode=09>) | 49,900 | 7 |
| 유니클로 | [스웨트오버사이즈풀파카](<https://store-kr.uniqlo.com/kr/ko/products/E471808-000/00?colorDisplayCode=09>) | 49,900 | 5 |
| 유니클로 | [스웨트오버사이즈풀집파카](<https://store-kr.uniqlo.com/kr/ko/products/E485735-000/00?colorDisplayCode=34>) | 59,900 | 8 |
| 유니클로 | [스웨트풀집파카](<https://store-kr.uniqlo.com/kr/ko/products/E486119-000/00?colorDisplayCode=19>) | 49,900 | 8 |
| 유니클로 | [슬림치노팬츠](<https://store-kr.uniqlo.com/kr/ko/products/E487209-000/00?colorDisplayCode=32>) | 49,900 | 4 |
| 유니클로 | [배럴치노팬츠](<https://store-kr.uniqlo.com/kr/ko/products/E487214-000/00?colorDisplayCode=35>) | 49,900 | 7 |
| 에잇세컨즈 | [램스울100 하이넥 카디건 - 베이지](<https://www.ssfshop.com/8-seconds/GM0026091416688/good>) | 49,900 | 2 |
| 에잇세컨즈 | [[올데이캐시미어]캐시미어100 라운드넥 카디건-그레이](<https://www.ssfshop.com/8-seconds/GM0026081376736/good>) | 109,900 | 2 |
| 에잇세컨즈 | [[나야와시 PICK] 울혼방 자카드 카디건 - 라이트 그레이](<https://www.ssfshop.com/8-seconds/GM0026103074684/good>) | 49,900 | 3 |
| 에잇세컨즈 | [[올데이캐시미어]캐시미어100 라운드넥 카디건-모스 올리브](<https://www.ssfshop.com/8-seconds/GM0026081376739/good>) | 109,900 | 1 |
| 에잇세컨즈 | [코듀로이 커브드 팬츠 - 블랙](<https://www.ssfshop.com/8-seconds/GM0026100645207/good>) | 29,900 | 2 |
| 에잇세컨즈 | [저지 코듀로이 와이드 팬츠 - 브라운](<https://www.ssfshop.com/8-seconds/GM0026092937974/good>) | 39,900 | 1 |
| 에잇세컨즈 | [기모 코튼 벌룬핏 팬츠 - 브라운](<https://www.ssfshop.com/8-seconds/GM0026102669340/good>) | 49,900 | 2 |
| 에잇세컨즈 | [[인플루언서 PICK] 코튼 피치 원턱 와이드 테이퍼드 핏 팬츠 - 블랙](<https://www.ssfshop.com/8-seconds/GM0026083195669/good>) | 19,900 | 5 |
| 에잇세컨즈 | [피그먼트 피치기모 커브드 팬츠 - 브라운](<https://www.ssfshop.com/8-seconds/GM0026101353043/good>) | 39,900 | 5 |
| 에잇세컨즈 | [세골 코듀로이 인타록 안감 반밴딩 팬츠 - 애쉬](<https://www.ssfshop.com/8-seconds/GM0026100747251/good>) | 39,900 | 5 |
| 에잇세컨즈 | [기모 트윌 와이드 슬랙스 - 블랙](<https://www.ssfshop.com/8-seconds/GM0026100645175/good>) | 29,900 | 2 |
| 에잇세컨즈 | [코듀로이 스트레이트 팬츠 - 아이보리](<https://www.ssfshop.com/8-seconds/GM0026091825042/good>) | 39,900 | 1 |

## 반복 수집

```bash
python3 -B scripts/refresh_discovery_catalog.py --per-category 3 > /tmp/fitmatch-catalog-review.json
python3 -B scripts/refresh_discovery_catalog.py --shop eightSeconds --swift > /tmp/fitmatch-catalog-additions.swift
python3 -B -m unittest discover -s scripts -p test_refresh_discovery_catalog.py -v
```

원화·판매 옵션·상품 ID 검증을 통과한 항목만 JSON 또는 Swift 후보로 출력한다. 쇼핑몰당 동시에 한 응답만 받고, 요청 간격과 카테고리당 시도 횟수를 제한한다. 이미 수록된 상품 ID는 기본 실행에서 제외한다. `--include-existing`은 기존 상품까지 후보에 포함한다. HTTP 401·403·429 수신 시 해당 판매처의 수집을 멈춘다. 운영자는 출력된 후보와 보류 이유를 검토한 후 `FitMatchDiscoveryCatalog.swift`에 적용할 수 있다. QA28은 검증된 초기 후보 스냅샷을 포함한다. 예약 수집이나 서버에서 앱으로 새 스냅샷을 전송하는 기능은 연결되어 있지 않다.

## 추가 판매처 확인

| 판매처 | 확인 결과 | 추가 검증 |
| --- | --- | --- |
| 스파오 | 두 공식 상품에서 품번과 원화 가격을 확인했다. 오버핏 데님 셔츠 정형 데이터는 재고 있음, 같은 공식 화면은 판매종료였다. 맨투맨은 판매진행과 29,900원, S·M·L 옵션 라벨을 확인했다. [데님 셔츠](https://www.spao.com/i/item?itemNo=2605001830&lowerVendNo=LV26000002) · [맨투맨](https://www.spao.com/i/item?itemNo=2609018495&lowerVendNo=LV26000002) | 구매 폼의 색상·사이즈별 실재고와 공식 실측표 대응 |
| 탑텐·굿웨어몰 | 세 링크 중 두 개는 HTTP 200이었으나 상품 ID와 가격이 비어 있었다. 다운 패딩은 SKU와 99,900원, 상품 단위 재고를 반환했지만 원본 상세의 실측 영역과 옵션별 재고는 확인 불가였다. [다운 패딩](https://www.goodwearmall.com/product/MSG4JP2482IV/detail?adfrom=organic_seo&trackDtl=related_products&trackNo=related) | 구매 옵션 ID·재고·cm 실측을 함께 접근할 수 있는 공급 경로 |
| 29CM | 공식 공개 상품 페이지 검색 결과는 확인했다. 두 상품 상세 직접 요청은 모두 HTTP 403이었다. [투턱 팬츠](https://product.29cm.co.kr/catalog/1407649) · [와이드 데님](https://product.29cm.co.kr/catalog/1519764?legacy=true) | 제휴 카탈로그 또는 상품·재고 접근 경로 |
| 무신사 | 공식 상품 목록이 검색에서 확인됐다. 이번 새 후보를 조회한 직접 상품 API는 HTTP 403이었다. 새로운 상품의 가격과 재고를 추정하지 않고 기존 후보를 유지한다. [코튼 팬츠](https://www.musinsa.com/category/003007/goods?brand=musinsastandard&d_cat_cd=003007&gf=A&page_kind=items) | 신규 공개 상품의 정확한 옵션별 가격과 재고 검증 |

## 검증 상태

- **PASS** · 공개 소스 실상품 20개와 구매 옵션 대조, 상품 이미지 20개 JPEG 응답, 에잇세컨즈 단일 cm 실측표 12개 확인. 수록 후 재실행에서 추가 후보 3개를 Swift 형식으로 출력했다.
- **PASS** · 수집기 단위 검사 4건. 다른 호스트·기장·중복 색상, 원화 불일치, 옵션 재고 및 실측 라벨 오류를 확인했다.
- **PASS** · 바뀐 Swift 파일 문법 검사, 보호 스크롤 변경 없음.
- **PASS** · f5816f5 QA 게이트 87개, 추가 쇼핑 검사 143건. 에잇세컨즈 19개 상품의 82개 사이즈와 실측 583개를 개발 서버에 저장하고 대조했다.
- **BLOCKED** · 실제 기기에서 새 앱 실행. 판매처 응답과 서버의 개인화 추천 성공 여부는 향후 날짜에도 같다고 간주하지 않는다.
