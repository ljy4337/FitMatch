# 운영 / QA 빌드

## 2026-12-30 01:27 KST · 1.3 버전 유지 및 QA TestFlight 빌드 번호

2026-12-30 사용자 지시. 별도 버전 변경 지시가 있을 때까지 FitMatch 1.3 개발과 QA TestFlight 전송에서 앱·공유 확장의 표시 버전(`MARKETING_VERSION`)을 모두 `1.3`으로 유지한다. 신규 빌드는 Apple 접수 이력을 확인하고 두 타깃에 동일한 새 빌드 번호(`CURRENT_PROJECT_VERSION`)만 적용한다. 전송 전에 IPA의 앱과 공유 확장 버전을 확인한다.

## 2026-12-29 · TestFlight는 QA 전용

- 사용자 결정에 따라 개발 테스트는 `FitMatch-QA` → `Release-QA` → `FitMatch QA Internal`로만 보낸다. 운영용 FitMatch는 App Store에서 받는다. 아래의 과거 내부 빌드 절차는 이 결정으로 대체한다.
- 운영 심사용 업로드가 App Store Connect의 빌드 이력에 남을 수 있다. 운영 앱을 TestFlight 그룹이나 개인 테스터에게 배정하지 않는다. `Fitmatch Internal`은 자동 배포 그룹이므로 비워 둔다. 2026-12-29에 일반판 활성 빌드 6개를 만료하고 이 그룹에서만 테스터를 제외했다.
- 운영 배포 및 심사 제출에는 별도 승인이 필요하다. [1.2 호환성 검증](FitMatchReleaseGate.md#13-운영-반영-전-12-호환성)은 계속 적용한다.

## 2026-12-29 · 1.2 공통 소스와 배포 순서

동일한 검증 커밋에서 앱과 공유 확장을 빌드한다. 에잇세컨즈 사이즈는 v4, 다른 판매처는 v2, 사이즈 추천 기록은 v2와 본인 숨김 v1을 공통 사용한다. 홈 최근 비교에는 직접 비교만 표시한다. 상품명·분류 기반 garment_context와 기기 추천, 옷장 분석 및 구매 피드백은 양쪽에 포함한다. QA 진단과 동의 실험, 번들·URL·계정 데이터는 분리한다.

매 업데이트마다 ① 배포 중인 빌드·후보 SHA 고정 ② 기존 설치 데이터 변환과 신규 설치·계정 전환·QA 전체 검증 ③ 검증한 SHA로 GitHub QA/main 및 내부 테스트 빌드 일치 확인 ④ 구버전 계약 보존과 롤백 리허설, 운영 서버 먼저 반영 ⑤ 기존 공개판과 후보의 운영 스모크·실패율·지연 확인 ⑥ 같은 소스의 운영 바이너리 심사 제출 순으로 진행한다. 단계별 증거와 미검증 사항은 인수인계에 기록한다. 핵심 호환성을 확인할 수 없으면 후속 배포를 보류한다.

## 2026-12-27 · 이전 통합 후보의 운영 선행 조건

두 빌드에서 개인화 추천 및 기록 RPC v2와 같은 기본 정렬을 사용한다. 설정의 진단과 선택 동의 기반 서버 분석은 QA에서만 제공한다. 운영 앱 승격 전에 `supabase/sql/verification/qa27_adoption_readonly.sql`의 4개 계약을 확인한다. 12월 27일 확인 결과 QA는 4개 존재, 운영은 4개 모두 부재다. 함수명·인자·기본 실행 권한 확인은 동작 검증과 구분한다.

운영 반영 시에는 별도 승인 후 운영 스키마와 적용 이력을 기준으로 12월의 옷장 동기화, 착용 정보, 사이즈 v1 및 정책, v2 의존성을 순차 검토한다. 기존 앱 v1과 병행하고, 계정 격리·이전 기록·직접 비교를 다시 검증한다. 개발용 `supabase/sql/qa`의 판매처 복구 SQL은 자동 적용 대상에서 뺐다. 이 파일을 운영에 실행하지 않는다.

브랜치 이름은 DB 연결을 자동 변경하지 않는다. 아래 공유 Scheme을 명시적으로 선택한다.

| 용도 | Scheme | Run / Archive configuration | 앱 ID | Supabase |
|---|---|---|---|---|
| 운영 | FitMatch-Production | Debug / Release | com.ljy4337.fitmatch | aqhrupgjpmrtnystottx |
| QA | FitMatch-QA | Debug-QA / Release-QA | com.ljy4337.fitmatch.qa | hnkplvyegonlhumlejst |

기존 FitMatch Scheme도 Debug/Release이므로 이제 운영을 가리킨다. 개발용으로 사용하지 않는다. 기존 Live/Audit 전용 Scheme은 QA configuration으로 변경하여 개발 DB 연결을 유지한다. 실행 시 별도 환경변수 override도 확인한다. QA에서는 FitMatch-QA만 선택한다. QA와 운영 설정을 공통 소스로 유지하고 브랜치마다 주소를 덮어쓰지 않는다.

## 격리

- 앱 bundle ID와 extension ID가 달라 별도 설치 / 앱 샌드박스를 사용한다.
- QA App Group: group.com.ljy4337.fitmatch.qa. 운영 group.com.ljy4337.fitmatch 유지.
- QA URL scheme: fitmatch-qa. 운영 fitmatch 유지. 서로의 공유 링크를 소비하지 않는다.
- Supabase SDK의 기본 인증 저장 key는 프로젝트 ref별 namespace를 사용한다.
- 기존 개발 앱은 운영과 동일한 bundle ID였다. 첫 운영 테스트는 기존 앱의 필요한 데이터를 확인/보존한 후 깨끗한 설치로 수행한다. 이전 개발 캐시를 운영 테스트에 재사용하지 않는다. 이 작업은 기존 로컬 데이터를 삭제하지 않는다.

## 실기기 설치 전 외부 설정

Apple Developer / Xcode Signing에서 QA 앱 com.ljy4337.fitmatch.qa에 Sign in with Apple을 설정하고, QA extension com.ljy4337.fitmatch.qa.shareextension을 등록한다. 두 QA target에 App Group group.com.ljy4337.fitmatch.qa를 연결한다. 실제 provisioning 성공은 별도 검증한다.

개발 Supabase Apple provider Client IDs에 기존 값을 보존하면서 com.ljy4337.fitmatch.qa를 추가한다. 운영 Client IDs는 com.ljy4337.fitmatch. 비밀번호나 OAuth secret을 Client IDs에 넣지 않는다.

이 문서 작성 시 QA Apple portal/Supabase 설정은 미적용. 운영 Apple 설정 저장은 사용자 보고이며 로그인 성공 검증은 미실행.

## 키 / 실행

프로젝트 빌드 설정의 FITMATCH_SUPABASE_URL / FITMATCH_SUPABASE_PUBLISHABLE_KEY가 Info.plist로 확장된다. 포함된 키는 공개용 publishable key이며 service role은 사용하지 않는다. 기존 FITMATCH_SUPABASE_* 프로세스 환경변수 override가 있으면 번들 설정보다 우선하므로 Xcode Scheme/CI에서 오래된 override를 넣지 않는다.

Xcode에서 Scheme을 선택한 뒤 아이폰 대상으로 Run한다. Archive도 반드시 같은 목적의 Scheme을 선택한다. 원격 QA에 공유 설정을 반영하려면 검토한 변경을 커밋한 뒤 브랜치에 반영해야 한다. 로컬 변경만으로 원격 QA가 갱신되지는 않는다.

### 1.2 운영 DB 검증 자료

1. `python3 -B scripts/production12/build_bundle.py "$PWD" "$OUTPUT"`으로 새 비공개 출력 디렉터리에 SQL과 원본별 체크섬을 생성한다. 생성기는 서버에 연결하지 않는다.
2. `scripts/production12/rehearse.sh "$PWD" "$CAPTURE" "$OUTPUT" "$PUBLIC_SEED_SQL"`로 기존 운영 스키마와 공개 기준 데이터만 사용해 격리된 PostgreSQL 17에서 실행한다. 이전 계약의 비교 결과·삭제·계정 격리, 새 계약·권한·중복 적용 차단과 사후 조건을 검증한다. 캡처와 생성물은 저장소 밖에 보관한다.
3. 대상 프로젝트와 기존 함수 지문, 복구 가능 여부를 운영에서 재확인한다. 승인한 동일 SQL만 적용하고 사후 검사 및 계정별 실사용 확인을 남긴다. 로컬 리허설은 운영 적용 증빙으로 쓸 수 없다.
