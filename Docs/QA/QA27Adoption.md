# QA27 운영 반영 전 확인 사항

2026-12-27 19:35 KST에 개발과 운영 서버의 시스템 카탈로그를 읽기 전용으로 대조했다. 고객 데이터는 조회하지 않았다.
앱 기준은 `2401954`이며 에잇세컨즈 변경은 별도 브랜치에 있다.

[필수 계약 조회](../../supabase/sql/verification/qa27_adoption_readonly.sql) 결과 개발 4개가 존재하고 운영에서는 4개가 누락됐다.
[연관 함수 확인](../../supabase/sql/verification/qa27_owner_parity_readonly.sql)은 함수 본문과 익명·로그인 역할의 실행 가능 여부 및 실행 주체 모드를 비교한다. 본문 차이가 기능 오류를 뜻하지는 않는다.

| 연관 함수 | 본문 | 실행 권한 및 모드 |
| --- | --- | --- |
| `fitmatch_vnext.find_reference_candidates_filtered(uuid,uuid,text,uuid)` | 동일 | 동일 |
| `fitmatch_vnext.list_closet_items_detail_snapshot_base(uuid)` | 동일 | 동일 |
| `fitmatch_vnext.product_comparison_group(uuid)` | 다름 | 동일 |
| `fitmatch_vnext.update_closet_item_snapshot_base(uuid,jsonb)` | 다름 | 동일 |
| `fitmatch_vnext.update_closet_item_with_group_for_swift(uuid,jsonb)` | 다름 | 동일 |
| `fitmatch_vnext.upsert_closet_item_with_group_for_swift(jsonb)` | 동일 | 동일 |
| `fitmatch_vnext.validate_size_decision_v3(jsonb,jsonb)` | 운영 누락 | 비교 불가 |
| `public.fitmatch_vnext_get_closet_item(uuid)` | 동일 | 동일 |
| `public.fitmatch_vnext_list_closet_items()` | 동일 | 동일 |
| `public.fitmatch_vnext_update_closet_item(uuid,jsonb)` | 다름 | 동일 |
| `public.fitmatch_vnext_upsert_closet_item(jsonb)` | 다름 | 동일 |

## 운영 준비 판정

| 계약 | 선행 조건 및 구현 | 운영 검증 |
| --- | --- | --- |
| `public.fitmatch_vnext_closet_sync()` | `20261222220000`이 기존 `public.fitmatch_vnext_list_closet_items()`에 계정별 삭제 영수증을 추가한다. `closet_items`의 ID·소유자·삭제 시각과 기존 목록 RPC의 배열 응답이 필요하다. `PGRST202`에서 기존 목록으로 조회하므로 미설치 시 활성 목록은 계속 볼 수 있지만 다른 기기의 삭제 확인은 제한된다. | A에서 삭제한 정확한 ID만 A 응답에 나타나고 B 응답에 없어야 한다. 이전 목록과 정확 조회 계약도 확인한다. [마이그레이션](../../supabase/migrations/20261222220000_closet_deletion_sync.sql) · [앱](../../FitMatch/Services/FitMatchSupabaseProductResolver.swift) |
| `public.fitmatch_vnext_update_closet_wear_feedback(uuid,jsonb)` | `20261223100000`이 nullable `wear_comfort`, `wear_fit`과 검증 제약을 추가한다. 기존 상세 스냅샷 목록과 그룹 소유자 함수에 의존하고 기존 등록·수정 함수도 교체한다. 현재 파일의 공개 수정 함수는 일반 사용자 권한으로 분류 열을 직접 수정한다. QA에서 HTTP 403을 일으킨 정의다. | 일반 A 계정에서 패치, 필드 비우기, 영수증 후 조회, 동일 사이즈와 다른 사이즈 수정, 무효 착용감의 전체 트랜잭션 취소를 확인한다. B와 권한 없는 세션은 A 옷을 수정할 수 없어야 한다. [마이그레이션](../../supabase/migrations/20261223100000_closet_wear_feedback.sql) · [종전 공개 직접 수정](../../supabase/migrations/20261223100000_closet_wear_feedback.sql) · [QA 수정](../../supabase/sql/qa/20261227081000_qa_linked_edit_owner.sql) |
| `public.fitmatch_personal_size_v2(uuid,uuid,uuid,text)` | 착용감 열 → `20261223101000`의 v1 저장 관리자와 그룹 후보 사전 승인 → `20261223220200`, `20261223224500`, `20261223225500`, `20261226152300`의 순서별 정책 → `20261226193500`의 v2다. v2 설치 전 v1 계산·추천·기록 3개 본문 일치 조건이 있다. 두 빌드 모두 v2를 직접 호출한다. | 실제 승인된 사이즈·그룹에서 읽기와 시나리오를 검증한다. 정상 응답은 요청/principal·상품·옵션·그룹과 승인 실측 축이 모두 같아야 한다. v2 저장 조건은 기존 v1 기록과의 병행 검증이 필요하다. [v1](../../supabase/migrations/20261223101000_personal_size_v1.sql) · [v2](../../supabase/migrations/20261226193500_personal_size_single_reference.sql) · [앱](../../FitMatch/Services/PersonalSize.swift) |
| `public.fitmatch_personal_size_history_v2(integer)` | v1의 `fitmatch_vnext.personal_size_history`에 의존한다. 계정+요청 ID가 유일하고 RLS가 활성이다. v2는 새 한 벌 실측 결과를 읽고 기존 v1 목록은 구버전 호환을 위해 새 결과 유형을 숨긴다. 두 빌드 모두 기록 v2를 직접 호출한다. | A의 정상 추천 후 v2 첫·다음 페이지를 새 세션에서 조회한다. 같은 요청의 동일 결과를 재조회하고, 다른 상품/옵션/그룹으로 ID를 재사용하면 거절해야 한다. B에서 같은 기록을 확인할 수 없어야 한다. 기존 v1 소비자도 기존 결과를 읽어야 한다. [기록 v2](../../supabase/migrations/20261226193500_personal_size_single_reference.sql) · [앱](../../FitMatch/Services/PersonalSize.swift) |

## 공개 계약 조회 외에 확인할 변경

1. `20261223100000` 설치만으로 개발 수정 내역이 재현되지 않는다. QA는 `20261227052700_qa_linked_edit_canonical.sql`로 CANONICAL 행에는 canonical 코드만 저장하고 원본 라벨과 스냅샷을 보존했다. 이어서 `20261227081000_qa_linked_edit_owner.sql`로 기존 내부 소유자 검증과 활성 행 잠금을 복원했다. 두 SQL은 자동 마이그레이션 밖에 있다. 운영의 해당 함수·권한·기존 정의를 먼저 대조한 후, 필요한 경우 운영 기준으로 검토된 수정안을 동일 적용 단위에 넣어 400/403 재발을 막는다. 기존 함수가 없거나 본문이 다르면 승인된 소유자 경계를 기준으로 설계부터 재검토한다. [표준 실측 QA 수정](../../supabase/sql/qa/20261227052700_qa_linked_edit_canonical.sql) · [QA 기술 인계](../../Docs/CodexSessionHandoff.md)
2. 개인화 v1은 비교 권한의 사전 승인과 원본 측정 정책을 소비한다. 후보 승인 `find_reference_candidates_filtered(uuid,uuid,text,uuid)`, 확정 그룹, 옵션 및 품목의 pair, 표준 비교 측정과 근거 필드가 QA와 동일 계약인지 점검한다. `20261223220000`의 두 검증된 유니클로 경로 별칭을 적용 대상과 대조한다. `20261223060907` QA 전용 비교 복구는 QA 구성과 과거 정의에 고정되어 있으므로 운영용 SQL로 쓸 수 없다. 독립된 직접 비교 서버 경로는 `20261012230000_size_decision_v3.sql` 설치 이력과 전버전 payload 호환까지 별도로 대조한다. [그룹 별칭](../../supabase/migrations/20261223220000_auto_retailer_groups.sql) · [QA 복구 기준](../../supabase/sql/qa/20261223060907_qa_retailer_comparison_authority.sql) · [직접 비교 v3](../../supabase/migrations/20261012230000_size_decision_v3.sql)
3. Edge 기본 관측 요청은 운영용 `product-observation` 배포 버전, JWT 정책, 일반 payload의 인증 후 수집 영수증 계약을 읽기 전용으로 대조한다. 외부 AI 실호출·QA 진단·쇼핑 의도 SQL은 이 4개 RPC의 선행 조건이 아니다. [기본 관측 동작](../../supabase/functions/product-observation/index.ts) · [빌드 차이](../../Docs/FitMatchBuildEnvironments.md)

## 다음 검증 순서

1. 운영 프로젝트가 맞는지 식별한다. 고객 행을 읽기 전에 기존 [4개 공개 RPC 조회](../../supabase/sql/verification/qa27_adoption_readonly.sql)를 실행하고 `supabase_migrations.schema_migrations`에서 위 버전 적용 이력을 대조한다. 선행 그룹·수정 함수의 서명, 실행 보안 모드, search_path, 권한과 정의도 대조한다. 본문 대조는 위의 연관 함수 확인 쿼리를 사용한다.
2. 최종 적용 순서를 운영 메타데이터와 같은 격리 PostgreSQL에서 먼저 실행한다. `closet_deletion_sync_local.sql`, `closet_wear_feedback.sql`, `qa_linked_edit_canonical.sql`, `personal_size_v1.sql`, `personal_size_single_reference.sql`, 직접 비교 완결 회귀를 확인한다. 운영 변경은 별도 승인 뒤 기존 적용 버전과 전제 조건이 일치할 때 실행한다. 4개 존재 상태만으로 동작을 판정할 수 없다. [SQL 테스트](../../supabase/sql/tests)
3. 서버 적용 뒤 동일 메타데이터를 다시 조회한다. 그다음 승인된 계정으로 A·B 격리, 링크·직접 등록, 수정, 이전 앱 목록과 기록, 다른 옷/사이즈, 승인 실측과 완결 저장을 검증한 뒤 운영 앱 배포를 판단한다.
4. Git 승격의 독립 전제는 최종 커밋의 QA 통합과 Release Gate다. 운영 공개 RPC 부재는 이미 배포된 앱으로 QA27 기능을 열 수 없는 근거이고, 로컬 Git 병합이 운영 서비스를 변경한다는 근거는 아니다. 원격 `main`이 별도 배포와 연동 중인지 확인되는 경우에만 그 부수 효과를 함께 판단한다. [승격 기준](../../Docs/FitMatchReleaseGate.md)
