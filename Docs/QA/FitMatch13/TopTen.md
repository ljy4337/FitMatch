# 1.3 탑텐 검증

2026-12-29 · FitMatch-QA 개발 전용

## 지원 범위

- 한국 굿웨어몰 탑텐 성인 의류. `topten10.goodwearmall.com` 및 `www.goodwearmall.com`의 `/product/{상품 번호}/detail`과 `/m/product/{상품 번호}/detail` 링크를 받는다. 다른 브랜드·키즈, 충돌하는 상품 번호, 개별 옵션을 지정한 `itmNo` 링크는 제외한다.
- 공식 `/product/api/view.json`의 상품 번호, 스타일과 색상, 브랜드, 성인 분류, 사이즈 옵션을 확인한다. 색상이 다른 상품은 별개로 유지한다. 옷장에 등록할 때 선택한 사이즈의 공식 SKU를 사용한다. 품절과 미확인을 구분한다.
- 표와 옵션 양쪽에서 라벨이 정확히 일치하는 사이즈만 연결한다. 괄호 안의 숫자까지 대조한다. 한쪽에만 있는 라벨도 메타데이터에 구분해 둔다. 잘못된 상품·혼합 옵션·깨진 표는 거절한다.
- 원본 항목을 보관한다. 상의와 아우터 가슴둘레, 확인한 도해의 어깨너비·소매길이, 팬츠 도해의 허리둘레·엉덩이둘레·인심만 비교용으로 전달한다. 총기장과 인심을 구별한다. 그룹 선택과 상세 비교에는 서버 승인이 필요하다.

## 공식몰 대조 표본

표와 옵션은 수집 당시 제공된 사이즈 수다. 등록과 비교에는 각 표본에서 한 사이즈를 선택한다. 추천 표시는 앱의 추천 목록에 넣은 상품이다.

| 상품 번호 | 표 | 옵션 | 일치 | 실측값 | 시험 항목 |
|---|---:|---:|---:|---:|---|
| [MBG5PT1256BK](https://topten10.goodwearmall.com/product/MBG5PT1256BK/detail) | 7 | 7 | 7 | 42 | 조회 |
| [MBG5PT2209BK](https://topten10.goodwearmall.com/product/MBG5PT2209BK/detail) | 7 | 7 | 6 | 42 | 조회 |
| [MSG1JP1006BK](https://topten10.goodwearmall.com/product/MSG1JP1006BK/detail) | 6 | 6 | 6 | 42 | 조회, 등록·비교, 추천 |
| [MSG2WC1911BL](https://topten10.goodwearmall.com/product/MSG2WC1911BL/detail) | 6 | 6 | 6 | 42 | 조회 |
| [MSG2WC2502SNV](https://topten10.goodwearmall.com/product/MSG2WC2502SNV/detail) | 6 | 7 | 6 | 42 | 조회, 등록·비교, 추천 |
| [MSG4EC2410NV](https://topten10.goodwearmall.com/product/MSG4EC2410NV/detail) | 5 | 5 | 5 | 35 | 조회 |
| [MSG4EC2440BK](https://topten10.goodwearmall.com/product/MSG4EC2440BK/detail) | 5 | 5 | 5 | 35 | 조회, 추천 |
| [MSG4KG1402BK](https://topten10.goodwearmall.com/product/MSG4KG1402BK/detail) | 5 | 7 | 5 | 35 | 조회, 등록·비교 |
| [MSG4PP1411BK](https://topten10.goodwearmall.com/product/MSG4PP1411BK/detail) | 5 | 5 | 5 | 35 | 조회, 등록·비교 |
| [MSG4PP1411DBE](https://topten10.goodwearmall.com/product/MSG4PP1411DBE/detail) | 5 | 5 | 5 | 35 | 조회 |
| [MSG4PP2305KH](https://topten10.goodwearmall.com/product/MSG4PP2305KH/detail) | 7 | 7 | 6 | 42 | 조회 |
| [MSG4TS2400MGR](https://topten10.goodwearmall.com/product/MSG4TS2400MGR/detail) | 6 | 6 | 6 | 36 | 조회 |
| [MSG4WC1400CDN](https://topten10.goodwearmall.com/product/MSG4WC1400CDN/detail) | 6 | 6 | 6 | 42 | 조회 |
| [MSG4WC1400CRD](https://topten10.goodwearmall.com/product/MSG4WC1400CRD/detail) | 6 | 4 | 4 | 28 | 조회 |
| [MSG4WC3500BK](https://topten10.goodwearmall.com/product/MSG4WC3500BK/detail) | 6 | 6 | 6 | 42 | 조회 |
| [MSG5DP1541MBL](https://topten10.goodwearmall.com/product/MSG5DP1541MBL/detail) | 9 | 9 | 9 | 63 | 조회, 등록·비교, 추천 |
| [MSG5WC2901WT](https://topten10.goodwearmall.com/product/MSG5WC2901WT/detail) | 6 | 6 | 6 | 42 | 조회, 등록·비교 |
| [MSH2PP1220DCH](https://topten10.goodwearmall.com/product/MSH2PP1220DCH/detail) | 7 | 6 | 6 | 42 | 조회 |
| 합계 | 110 | 110 | 105 | 722 | |

## 개발 서버

- 승인된 FitMatch-QA에만 `20261229201400_candidate_measurement_work.sql`, `20261229203100_topten_retailer_reference.sql`, `20261229203200_andar_bra_bands.sql` 순으로 반영했다. 적용 전 트랜잭션을 원복한 뒤 실제 적용 및 재조회를 구분했다. 재실행하지 않는다.
- PASS · `supabase/sql/tests/fitmatch13_andar_topten_readonly.sql` 23건 중 불일치 0건. 탑텐 6항목 9개 범주별 매핑, 안다르 4개 구조와 도해·항목·범주가 다른 음성 사례 10건이다.
- 기존 1.2 앱의 혼용과 운영 반영은 별도 출시 검증 대상이다. [출시 검증 기준](../../FitMatchReleaseGate.md)을 따른다.

## 앱과 공식몰

- PASS · FitMatch-QA에서 안다르 43개와 탑텐 18개가 모두 실측과 이미지 주소를 반환했다. 탑텐의 색상 상품 번호, SKU 105개, 실측 항목명·수치·cm 722개를 공식 응답과 대조했다. 수집 당시 판매 중 54개와 품절 51개도 일치했다. 표에만 있는 5개 및 구매 옵션에만 있는 5개를 비교에서 제외했다.
- PASS · iPhone 17e에서 비교 화면의 두 바로가기, 안다르와 탑텐 각각의 추천 필터·가격·상세·옵션별 재고 표시를 확인했다. UI 자동화 3/3. 탑텐 추가 전후 바로가기 화면과 두 쇼핑몰 추천 및 상세 화면 캡처를 검토했다. 등록·비교는 앱 서비스와 개발 서버의 통합 검사다.
- FAIL · 첫 등록 시도에서 탑텐 6개 모두 공식 사이즈를 읽었지만 등록이 차단됐다. 서버는 `source_size_key`로 색상별 SKU를 반환했고 앱이 표시명 기반 키로 실측을 찾았다. 158개 검사 통과, 통합 검사 1개 실패. 시험 계정 정리 완료. 이후 두 값의 의미를 구분해 정확한 SKU와 전체 라벨이 같은 원본 행만 연결한다. 같은 M의 다른 허리 사이즈, 표시명만 있는 경우와 SKU 누락을 회귀 검사에 포함했다.

## 63벌 통합 실행

기존 47개에 안다르 10개와 탑텐 6개를 추가했다. A 21벌, B 10벌, C 19벌, F 13벌이다. 한 계정의 같은 옷장에서 먼저 전부 등록하고 각 상품에 대해 지정한 상대 옷을 선택한다. 다른 전용 계정에서 보이지 않는지도 검사한다. 실행 시 개발 전용 두 계정, 새 실행 ID·출력 경로와 FitMatch-QA를 사용한다. `FITMATCH_QA_RETAILER_JOURNEY=1`, `FITMATCH_QA_ANDAR_ONLY=0`으로 설정하고 `FITMATCH_QA_RETAILER_KEYS`를 지정하지 않는다.

- FAIL · 첫 63벌 실행에서 63벌 등록 및 재조회에 성공했다. 안다르 43벌의 실측 231개와 탑텐 6벌의 실측 42개가 각각 공식 표의 선택 행과 같았다. 비교 29개 완료, 착용 대상 불일치 2개 차단 이후 19351의 비교 시작 다음 단계와 이후 31개에서 NSError가 기록됐다. 이 실행은 통과로 집계하지 않는다. 오류의 도메인·번호가 당시 기록에 없어서 원인을 확정하지 않았다. 이후에는 원문 대신 도메인·번호도 기록한다.
- PASS · 자동 정리에서 63벌과 완료 이력 29개를 정리했다. 19351의 미완료 비교 1개는 일반 릴리스 시험과 메모 형식이 달라 최초 복구 시 실행 기록 검증 단계에서 차단됐다. 전용 두 계정과 해당 실행의 고유 ID, 소유자, 등록한 옷과 비교 요청·상품·변형·기준 옷 ID를 대조한 뒤 그 한 건에만 앱의 기존 보류 비교 검증·완료·재조회·숨김 절차를 적용했다. 두 계정에 활성 옷과 이력 0건을 재확인했다. 서버의 관측과 논리 삭제 기록은 유지했다. 임시 복구용 코드는 제외했다.
- PASS · FitMatch-QA, iPhone 17e 시뮬레이터, 개발 Supabase 전용 두 계정. 최종 빌드 후 6개 판매처 63벌을 한 옷장에 모두 등록·재조회했다. 안다르 43벌과 탑텐 6벌의 선택 사이즈 실측 231개와 42개가 각각 원본과 일치했다. 안다르 43건, 탑텐 6건, 기존 12건의 지정 옷 비교·추천·이력 재조회와 기존 유니클로 2건의 착용 대상 불일치 차단을 확인했다. 계정 격리와 정리 후 활성 옷·이력 0건. 해당 실행에서 160/160개 검사를 통과했다.
