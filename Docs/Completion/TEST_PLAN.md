# 검증 시나리오

[제품 설계서](README.md) · [실행 결과](TASKS.md) · [공식 출시 기준](../FitMatchReleaseGate.md)

이 문서는 합격 기준을 정의한다. 실제 결과는 작업 목록에 기록한다. 시험용 사진·메모·상품은 공개 상품과 가상 데이터만 사용한다.

## 실행 전 준비

추가 검증 · 2026-12-23. 동일한 두 항목에 가중치 2와 1을 적용할 때 가슴단면 +0.5cm, 어깨 +1.5cm는 2항목 96점이다. 항목 순서를 바꿔도 결과가 같고, 승인 중복·부호 오류·비정상 가중치·저장값 불일치에서는 숫자를 보류한다. 화면에서 긴 사이즈 표기, 빠진 길이 설명, 비교 버튼을 기본 글자와 XXXL에서 확인한다.

- `FitMatch-QA`와 `Debug-QA`의 개발 대상을 확인한다. 정상 로그인 전용 계정 두 개, 같은 그룹으로 서버가 확인한 옷 두 벌, 공식 실측이 있는 두 사이즈 이상의 상품을 준비한다. 비밀값과 실제 계정 ID는 결과 문서에 쓰지 않는다.
- Swift 테스트는 입력과 판단, 로컬 DB는 SQL 계약, 시뮬레이터의 가상 세션은 화면 연결까지 보여준다. 정상 인증 개발 DB·현재 쇼핑몰·실제 기기는 따로 판정한다.
- 각 시나리오에서 상품·옵션·사이즈·옷·비교 실행 ID의 일치 여부를 표로 남긴다. 로그 원문이나 인증 정보는 외부 공유하지 않는다.

## 하나로 이어지는 A–E

| 단계 | 조작 | 합격 조건 | 중단 조건 |
|---|---|---|---|
| A · 옷장 | 링크로 소유한 옷을 등록하고 수기로 두 번째 옷을 추가한다. 메모와 사이즈를 수정한다. 별도 시험용 옷만 삭제한다. | 매 단계 새 조회에서 선택한 옵션, 원본 행, 사이즈와 변경 내용이 일치한다. 재실행 뒤 삭제한 옷만 빠진다. | 다른 사이즈가 저장되거나 저장 실패 후 성공 표시 |
| B · 비교 | 링크를 공유하거나 추천에서 비교를 연다. 표시된 후보 중 두 번째 옷을 직접 누른다. | 입력한 정확한 상품·옵션과 선택한 옷이 승인, 시작, 완료 및 재조회에서 일치한다. 재실행 후 기록에서 같은 결과가 열린다. | 첫 옷 자동 선택, 승인되지 않은 치수 사용, 다른 계정에서 같은 결과 조회 |
| C · 사이즈 | 승인된 다른 사이즈를 누르고 표의 차이와 등록 대상을 확인한다. | 같은 실행의 그 사이즈 분석으로 바뀐다. 최초 완료 근거와 추천 사이즈는 유지된다. | 문자 M만으로 다른 상품의 사이즈를 연결 |
| D · 다른 옷 | 다른 옷으로 비교를 열어 첫 번째 옷을 명시적으로 고른다. 한 번은 완료 전 연결을 끊고 다시 시도한다. | 실패 중 직전 성공이 남는다. 성공 후 완료 ID가 바뀌고 같은 상품의 표시 행은 한 개다. 최초 실행 근거는 불변이다. | 이전 결과가 빈 화면으로 바뀌거나 새 완료 뒤 낡은 행이 남음 |
| E · 구매 후 | 결과에서 실제로 구매한 다른 사이즈를 등록하고 한 번 더 요청한다. | 선택한 상품·옵션·사이즈 기준으로 한 건만 남는다. 새 조회와 재실행 후 다음 비교에서 해당 옷을 직접 선택할 수 있다. | 추천 사이즈로 바뀜, 중복 등록, 서버에 없는 성공 |

각 쇼핑몰 대표 링크와 같은 쇼핑몰·다른 쇼핑몰 간 비교를 포함한다. 범위는 [실측 정책](../FitMatchMeasurementPolicy.md)의 의미 일치 기준을 따른다. 개발 QA에서 AI 비교로 분기한 경우 그 결과를 규칙 기반 경로의 통과로 계산하지 않는다.

## 이번 변경의 회귀 검사

| 번호 | 시작 상태와 행동 | 검증할 것 |
|---|---|---|
| H1 | 같은 대상의 완료 스냅샷 두 개를 순서대로 복원한다. | 1건 → 1건. 최신 기록과 홈의 ID가 둘 다 두 번째 완료 ID다. 실제 목록이 열린 상태에서의 교체도 별도 확인한다. |
| H2 | 기록 상세에서 관심 등록 → 뒤로 → 관심상품 → 그리드 → 상세에서 해제 → 뒤로 → 전체 기록 | 하트와 필터가 즉시 바뀐다. 관심에서만 빠지고 전체 기록은 남는다. 다른 계정으로 전환하면 관심 상태가 넘어가지 않는다. |
| H3 | 동일 상품의 실측이 한 항목뿐인 경우와 핵심 치수를 모두 가진 경우를 차례로 확인한다. | 홈·검색·기록·상세 사이에 부분 비교와 치수 점수의 의미가 어긋나지 않는다. 기기에서 본 화면과 단위 테스트를 구분한다. |
| H4 | 기본 글자와 큰 글자로 각각 기록의 목록과 격자를 연다. 부분 비교인 기록 한 건의 네 화면을 캡처한다. | 사이즈와 ‘부분 비교’가 두 보기 모두에서 끝까지 보이고 목록의 ‘확인된 치수만 비교’와 확인 범위가 온전히 읽힌다. 접근성 이름이 일치해도 화면에 줄임표가 보이면 실패다. |
| S1 | 동일 계정 두 기기, B는 오프라인으로 메모를 수정하고 A는 삭제한다. B를 복귀시킨다. | 소유자와 삭제 ID가 정확할 때만 비활성화한다. 재전송 0건, 옷장·검색·비교 후보에서 제거, 기존 비교 근거 보존. 재실행 뒤에도 부활하지 않는다. |
| S2 | 삭제 응답의 소유자·ID·시각을 바꾸거나 활성 목록과 충돌시킨다. | 해당 응답을 거절한다. 계정 간 동일한 로컬 ID가 있어도 상대의 옷을 건드리지 않는다. 함수 미설치와 단순 목록 누락을 분리한다. |
| R1 | 기록이 없는 계정과 반팔을 보유하고 비교한 계정에서 각각 추천 탭을 연다. | 처음에는 일반 상품, 이후에는 반팔 관련 근거를 표시한다. 확인한 상품 제외, 원문 링크와 공개 검색어 검증, 사이즈 단정 0건. |
| R2 | 로그인 후 AI로 세 개를 고르고 전체로 돌아간다. 요청 중 계정을 바꾸거나 중복·범위 밖 번호를 반환시킨다. | 유효한 번호 세 개만 허용한다. 오류 시 기본 순서를 유지하고 이전 계정의 선택을 보이지 않는다. 모델을 쓸 수 없는 기기에서도 상품을 볼 수 있다. |
| R3 | 무신사 원문, 네이버쇼핑 검색, 내 옷과 비교하기를 따로 누른다. | 각각 해당 상품, 고정된 검색어, 비교 입력으로 연결된다. 광고·제휴나 실시간 가격·재고를 사칭하지 않는다. |
| X1 | 공유 취소, 로그인 복귀, 연속 두 링크, 표에서 실측 누락, 개인 입력 보완 뒤 재시도를 확인한다. | 최종 목적·상품이 일치한다. 이전 요청의 응답이 최신 입력을 덮지 않고 사용자 확인 없이 개인 실측을 확정하지 않는다. |

## 재실행 방법

작업본 루트에서 실행한다. 아래는 독립 회귀 검사다. 출시에 필요한 모든 검사를 대체하지 않는다.

```bash
bash scripts/test-candidate-envelope.sh
python3 -B -m unittest discover -s scripts/tests -p 'test*release*.py'
python3 -B scripts/test_release_qa_db.py
python3 -B scripts/release_qa_db.py preflight
```

[SQL 시험 파일](../../supabase/sql/tests/closet_deletion_sync_local.sql)은 **비어 있는 일회용 로컬 PostgreSQL** 전용이다. 연결된 개발·운영 프로젝트에서는 실행하지 않는다. 계정 A·B, 빈 계정, 비로그인 호출, 익명 권한을 확인한다.

```bash
~/.codex/bin/shared-ios-simulator --id
~/.codex/bin/shared-ios-simulator -- bash -c '
  run_dir=$(mktemp -d /private/tmp/FitMatchCheck.XXXXXX)
  xcodebuild test -project FitMatch.xcodeproj -scheme FitMatch-QA \
    -configuration Debug-QA -destination "platform=iOS Simulator,id=$CODEX_SIMULATOR_ID" \
    -parallel-testing-enabled NO -derivedDataPath "$run_dir/DerivedData" \
    -resultBundlePath "$run_dir/Focused.xcresult" \
    -only-testing:FitMatchTests/FitMatchComparisonSyncCoordinatorTests \
    -only-testing:FitMatchTests/FitMatchClosetSyncCoordinatorTests \
    -only-testing:FitMatchTests/FitMatchDiscoveryTests \
    -only-testing:FitMatchTests/SizeComparisonDecisionTests \
    -only-testing:FitMatchUITests/FitMatchReleaseCurrentUIAuditTests \
    -only-testing:FitMatchUITests/FitMatchOnboardingUITests/test06UnownedSeedDataDoesNotLeakIntoTheTestAccount
'
```

정상 인증 검증은 별도 계정을 사용한다. `-fitmatchUITesting`은 이 조건을 충족하지 않는다. 최종 출시 검사는 깨끗한 QA 소스에서 공식 절차에 따라 수행하며, 공유 기기 래퍼 안에서 `FITMATCH_QA_SIMULATOR_ID`에 `CODEX_SIMULATOR_ID`를 전달한다.
