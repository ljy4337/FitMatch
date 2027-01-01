# FitMatch Behavior Map — Codex Edition

## FLOW-FIT-DECISION · 2027-01-01 · 1.3 작업본

신규 의류 판정은 링크 입력·공유·딥링크 → CompareFlowSheet → ShoppingProductViewModel.fitDecisionTarget → FitMatchFitDecisionService → fitmatch-advice/size_decision_v2 순서다. 판정 이전에 fitmatch_personal_size_v2/v4를 호출하지 않는다. 서버는 fitmatch_fit_evidence_v2, fit-evidence.mjs, fit-verdict.mjs, fit-analysis.mjs와 fit-store.mjs를 읽는다. 승인된 결과의 저장과 조회는 fitmatch_fit_save_v2와 fitmatch_fit_history_v2다. 화면은 FitMatchFitDecisionView와 FitMatchSavedFitDecisionView, 이력은 RecommendationHistoryView와 HomeView가 담당한다. FLOW-COMPARE-BEGIN은 한 벌 직접 비교를 별도로 실행할 때만 적용한다. 구버전 흐름은 아래의 과거 기준을 참조한다.

그룹 직접 선택 → 전체 사이즈 비교 → 구매 완료에서는 직접 비교 계획이 없어도 원래 서버 상품과 동일한지 확인한다. 판매 옵션 연결과 분류 승인은 별개다. 서버가 분류 검토를 요구한 경우 그룹을 한 번 선택해도 상품의 분류를 확정하지 않는다.

개발 QA v2는 fitmatch_fit_evidence_v2에서 소유자가 직접 지정한 선호(fitmatch_fit_preference_v2)와 옷의 착용 피드백을 분리한다. fitmatch_fit_allowed_v2 → reserve_v2 → settle_v2는 서비스 역할로만 호출한다. 사용자별 허용 모델·만료·토큰 예약과 기존 예산을 함께 검사하고, 검증된 판단만 캐시한다. staging은 공개 기록이 아니다. 세부 배포와 회귀 근거는 [개발 서버 검증](Docs/QA/FitMatch_AI_RealValidation/05_Server_Integration.md)을 본다.

앱에서 연결 등록한 옷은 표준 실측과 판매처 원본이 따로 저장될 수 있다. 자동 비교의 옷장 측 검증은 fitmatch_vnext.fit_evidence_v2와 20270101131000_fit_linked_closet_evidence.sql에서 한다. 소유한 동일 상품·변형·사이즈의 등록 영수증, 보존된 원본, 등록 분류를 resolve_measurement로 대조한다. 검증된 단일 항목의 값·단위·측정 기준까지 일치해야 하며 오늘의 상품 실측을 대신 사용하지 않는다. 직접 비교 승인 및 저장된 판단 복원 경로와 분리한다.

의류별 착용 역할과 차이 범위, 모델이 선택한 구조화 설명의 한국어 표시는 fit-wear.mjs다. 서비스 계약은 fit_decision_v2를 유지한다. fitmatch_fit_intent_v2는 의류 유형별 직접 선호와 목적, fitmatch_fit_area_v2는 소유 옷의 해당 수정 시점 부위 평가를 기록한다. fitmatch_fit_evidence_v2는 검증된 공식 속성과 일치하는 관측만 포함한다. [출시 전 검증](Docs/QA/FitMatch_AI_ReleaseHardening/00_Development_Progress.md)을 본다.

- Historical navigation baseline: `ae69b30ed37386f6361882d36bafbd972235ebd4` / retired `connectDB`. New work starts from latest `main`; verify current owners rather than treating this historical baseline as current HEAD.
- Updated: 2026-09-15. Adapted from the user-supplied map based on `a68c8496628eb0bc1223b34708fb88e8fe945de1`.
- Supabase project: `hnkplvyegonlhumlejst`. This identifier is context, never write authorization.
- Local owners checked against this baseline. Server cleanup status comes from the dated handoff/postflight; this documentation update did not re-query or change Production.

## 0. Read protocol / authority

Branch promotion and release verification criteria: `Docs/FitMatchReleaseGate.md`. Use that document for evidence levels; this map only locates owners and existing test entrypoints.

1. Read `AGENTS.md` and the current-state portion of `Docs/CodexSessionHandoff.md`. Use the flow index below to select the task's flow.
2. Read that flow's READ FIRST owners, then follow actual calls into downstream owners/RPCs. For deeper Swift ownership use `FitMatch Swift Feature Map.md` selectively.
3. Verify current Git state and actual implementation before edits. If a path or contract has drifted, search that subsystem narrowly and repair this map. Expand the search only when dependencies require it.

This is a navigation map, not a substitute for source, deployed function definitions, authorization, or test evidence. RPC existence in source/migrations does not prove deployment. Historical handoff entries may be superseded by newer entries. Update affected flows when ownership/contracts change; keep incident chronology and test counts in the handoff.

| ID | Invariant |
|---|---|
| P-AUTH-01 | Retailer API/parser supplies facts. Preserve raw evidence; do not infer FitMatch policy from names. |
| P-AUTH-02 | DB/server owns comparison groups, readiness, authorization and approved candidate context. |
| P-AUTH-03 | Swift routes, transports, validates and displays; required missing authority must fail closed or enter explicit recovery. |
| P-AUTH-04 | UNMAPPED routes to explicit A–G selection; user choice never silently rewrites global mappings. |
| P-ID-01 | Preserve exact product/variant/size and selected Closet identity. No first-item or visible-label substitution. |
| P-COMP-01 | Comparison Group + active group policy is authority; detailed garment classification is not the primary gate. |
| P-REF-01 | User chooses a server-approved Closet candidate. No automatic/permanent Reference Garment policy. Legacy names alone do not imply dead code. |
| P-MEAS-01 | At least one common authorized canonical measurement is necessary; ownership, group, structure, semantics, unit eligibility and fingerprints must also pass. |
| P-STOCK-01 | SOLD_OUT/UNKNOWN/expiry are availability facts; they must not change eligibility, scores, ranking, closest size or reliability. |
| P-SAVE-01 | Authoritative persistence precedes success UI/cache mutation. Retries preserve identity and idempotency. |

## 1. Flow index / app surface

| Task | Flow |
|---|---|
| Startup/login | FLOW-APP-BOOT |
| Share extension | FLOW-SHARE |
| Link/retailer loading | FLOW-PRODUCT-LOAD + provider section |
| A–G classification | FLOW-GROUP-AUTHORITY |
| Closet add by link / manual | FLOW-CLOSET-LINK / FLOW-CLOSET-MANUAL |
| Closet list/edit/delete | FLOW-CLOSET-MANAGE |
| Comparison orchestration | FLOW-COMPARE |
| Candidate list / begin failure | FLOW-CANDIDATES / FLOW-COMPARE-BEGIN |
| Result / history | FLOW-RESULT / FLOW-HISTORY |
| Search / favorite | FLOW-SEARCH-FAVORITE |
| Shopping discovery | FLOW-DISCOVERY |
| Logout / account deletion | FLOW-MY-ACCOUNT |
| Measurements / cache / errors | FLOW-TAXONOMY-MEASURE / FLOW-SYNC / FLOW-ERROR-RECOVERY |

Tabs in `FitMatch/Views/AppTab.swift`: Home (`.home`), Compare (`.compare`), History (`.history`), Recommend (`.recommend`), My (`.my`). Primary views respectively: `FitMatch/Views/HomeView.swift`, `FitMatch/Views/CompareFlowSheet.swift`, `FitMatch/Views/RecommendationHistoryView.swift`, `FitMatch/Views/RecommendView.swift`, `FitMatch/Views/MyPageView.swift`. Closet is reached through app navigation, not a separate enum tab.

## 2. Flow catalog

### DEBUG server latency diagnostics

`FitMatchSupabaseDomainClient.timedDatabaseCall` records only a fixed Edge/RPC operation name, completion state, request origin/short trace ID, and elapsed milliseconds. `FitMatchRequestTrace` connects the foreground product-load, comparison, Closet-registration, and background-sync operations; payloads, product data, user IDs, and measurements are excluded. Segment timings include share-link entry→candidate display, candidate preparation, selected Closet item→begin, result save, linked registration, and background sync. Use these logs to identify a slow server boundary before changing UI or database behavior.

### FLOW-APP-BOOT — 앱 시작·인증·루트

Build environment navigation: `Docs/FitMatchBuildEnvironments.md`. Production uses Debug/Release; QA uses Debug-QA/Release-QA with separate bundle/App Group/custom URL identities.

READ FIRST: `FitMatch/FitMatchApp.swift`, `FitMatch/ContentView.swift`, `FitMatch/Services/FitMatchAuthSessionStore.swift`, `FitMatch/Services/FitMatchAuthenticatedRootPresentationAction.swift`. Onboarding: `FitMatch/Views/FitMatchOnboardingView.swift` is a four-page read-only guide (value/history → share usage → iOS share setup → link/manual alternatives). Only Next advances; the final Next calls the existing completion callback. No registration sheet, parser or mutation runs inside onboarding. Completion storage and pending-share routing remain in ContentView.

ModelContainer/environment → session observation/recovery → authenticated or unauthenticated root → tabs. Supabase Auth is the session authority; a UI mock login is not a real authenticated server session.

### FLOW-SHARE — 공유 링크 → 앱

READ FIRST: `FitMatchShareExtension/ShareViewController.swift`, `FitMatch/Services/SharedURLStore.swift`, `FitMatch/ContentView.swift`.

Safari의 한국 유니클로 상품은 `FitMatchShareExtension/FitMatchProductPage.js`가 페이지 주소에서 품번과 색상·기장·사이즈 코드만 전달한다. `Shared/FitMatchShareAttachmentExtractor.swift`가 공식 주소와 상품 경로를 대조한다. 다른 상품과 합성하거나 원문 페이지를 저장하지 않는다.
Safari가 일반 URL 첨부 없이 웹페이지 처리 결과만 전달할 때는 지원 상품 페이지의 경로와 선택 정보만 pageURL로 받는다. Swift가 판매처와 경로, 옵션을 검증한다. 일반 URL과 텍스트에서 찾은 지원 링크가 있으면 그 링크를 우선하고 다른 페이지의 옵션을 붙이지 않는다.

Read URL/plain text → App Group pending URL + destination (legacy default Compare) → active app reads SharedURLStore → Compare or linked Closet registration routing. The Share UI sets the destination against the exact URL/generation before opening its route. Closet entry passes that URL to the existing LinkClosetRegistrationView and begins its normal product load once; it does not create a separate parser or persistence path. Verify consumption/routing separately from physical Share Sheet handoff.

Close cancels only this extension's saved URL/generation through `Shared/FitMatchSharedURLHandoff.swift`; cancelled extraction callbacks cannot save or open it again.

### FLOW-TAG-SCAN — 태그 스캔 → 기존 상품 불러오기

READ FIRST: `FitMatch/Views/TagScannerSheet.swift`, `FitMatch/Services/TagProductResolver.swift`, `FitMatch/Views/CompareFlowSheet.swift`, `FitMatch/Views/MyClosetView.swift`, `FitMatch/ContentView.swift`.

Compare start URL card / AddClosetMethodSheet → shared camera sheet (QR/EAN-13) → UNIQLO KR commerce `/l3s/{EAN13}` or MUSINSA short-link intermediate redirect → validated product URL. ZARA accepts an HTTPS Korean product-page QR and preserves the original URL including exact `v1`; the existing ZARA parser resolves page identity. Unverified store QR/short-link formats remain unsupported. Scanner dismissal then invokes existing `startCompareTask(with:)` or `LinkClosetRegistrationView(initialURL:)` auto-load. No new parser, server authority, comparison, or persistence path. Scanned options do not select a size; user selection remains required. Non-product RFID QR and unknown hosts are rejected; cancellation discards pending lookup.

### FLOW-PRODUCT-LOAD — 상품 링크 불러오기

안다르 · 앱과 공유 확장은 `Shared/FitMatchProductURLRouting.swift`에서 한국 공식 상품 번호와 선택한 `item_code`를 보존한다. `AndarStorefront`가 같은 상품의 구매 옵션과 cm 실측표를 대조하고 `AndarParser`가 원본 행을 전달한다. 선택 링크는 해당 색상·기장에 한정한다. 일반 링크는 기장, 후크 타입, 별도 실측표가 있는 화이트를 구분하며 가격이나 재고를 추정하지 않는다. 동일 의류 묶음은 구성별 옵션이 일치할 때만 묶음 번호로 처리한다. 혼합 세트와 묶음 내 단일 옵션 지정을 거부한다.

착용 대상은 공식 상품의 국가별사이즈표·분류와 `AndarCategories`의 공식 카테고리 목록을 대조한다. 충돌 시 미확인으로 둔다. 미확정 비교 그룹은 사용자가 고르고 기존 서버가 승인한다. 개발용 사전은 `supabase/sql/qa/20261229182000_andar_retailer_reference.sql`, 소매 구분은 `20261229184000_andar_sleeve_basis.sql`, 이너웨어의 명시적 가슴둘레는 `20261229194000_andar_innerwear_chest.sql`을 따른다. `FitMatchDiscoveryCatalog.andarOffer`는 명시한 구매 옵션만 조회한다.

공식 분류가 사라진 안다르 상품은 `AndarStorefront`에서 분류 기록과 현재 구성·스타일 코드가 일치할 때만 착용 대상을 확인한다. 8794는 공식 구성품 9060의 단위·표 전체를 대조한다. 브라 밑단은 `AndarParser.braBandCode`가 도해·행·타입을 확인한 네 구조만 개발용 `20261229203200_andar_bra_bands.sql`의 같은 구조와 비교한다. 가슴둘레로 변환하지 않는다.

탑텐 · 앱·공유 확장 `FitMatchProductURLRouting.topTenProductID` → `TopTenStorefront`의 굿웨어몰 한국 성인 상품·색상·공식 옵션과 cm 표 검증 → `TopTenParser` 원본 실측과 출처 → `FitMatchSupabaseProductResolver`의 색상별 상품 번호·옵션 SKU 관측. 추천은 `FitMatchDiscoveryCatalog.topTenOffer`가 재조회한다. 개발용 사전은 `20261229203100_topten_retailer_reference.sql`이다. [탑텐 검증](Docs/QA/FitMatch13/TopTen.md)을 참고한다.

유니클로 · `UniqloURLResolver.selection`에서 공식 품번과 옵션을 대조한다. 색상이 없는 다색 상품은 단일 기본 기장과 전체 색상별 의류 실측이 확인될 때만 `UniqloSizeAPIParser.parseSharedChart`로 공통 표를 사용한다. 품번의 -000은 색상 선택 근거가 아니다. 에잇세컨즈 실측표는 해당 단일 표의 cm 헤더 아래 직접 표와 figure.table 안 표만 허용한다.

에잇세컨즈 · 앱과 공유 확장은 `Shared/FitMatchProductURLRouting.swift`에서 SSF샵의 한국 에잇세컨즈 상품 상세 링크만 받는다. `EightSecondsStorefront` → `EightSecondsParser` → 기존 상품 관측·서버 판정으로 이어진다. GM 상품 번호, 색상별 SKU, 옵션 IT 번호와 실측표 열을 분리한다. 바지·카디건 분류와 실측 승인 기준은 `supabase/sql/qa/20261227100000_eight_seconds_retailer_reference.sql` 참고. 다른 SSF 브랜드와 태그 스캔은 추가하지 않았다.

에잇세컨즈 QA 추가 기준은 `supabase/sql/qa/20261228044500_qa400_retailer_classification.sql` 다음에 `20261228080000_eight_seconds_mixed_mini.sql`을 적용한다. SSF 여성 미니에는 치마바지와 스커트가 섞여 있어 공식 설명과 실측표를 검토한 개별 상품만 기존 서버 예외 테이블에서 구분한다. 새 미니 상품의 그룹은 미확정으로 둔다. 긴소매 원피스는 전체 공식 코드와 경로가 일치해야 한다. 그룹 확인과 비교 준비, 자동 추천은 별개로 판정한다.

READ FIRST: `FitMatch/Services/ProductURLParserService.swift`, `FitMatch/ViewModels/ShoppingProductViewModel.swift`, `FitMatch/Services/FitMatchServerAuthorityCoordinator.swift`, `FitMatch/Services/FitMatchSupabaseProductResolver.swift`.

Provider resolver → details/measurements → ParsedProductInfo → fitMatchProductObservationRequest() → resolveFreshRetailerProductAuthority() → product-observation Edge → public.fitmatch_vnext_ingest_product_observation → internal ingestion/v2 → public.fitmatch_vnext_get_product_runtime → get_product_runtime_for_swift → DTO/contract validation → validated UI state. After exact identity resolution, UNIQLO starts distinct preferred/generic charts and product/stock reads together (identical chart URLs are requested once); its established chart-selection and UNKNOWN-stock rules apply only after receipts arrive. MUSINSA starts metadata and raw actual-size receipts together after the exact product ID resolves, then parses actual size only with the existing metadata category context; a transport cancellation is not HTML recovery. `MusinsaActualSizeAPIParser.makeParsedSize` retains finite zero measurements as raw rows, while scalar projection and comparable/usable gates still require positive values. Raw display/observation retention is separate from comparison readiness. ZARA starts details as soon as the product page verifies the exact catalog entry; the concurrent selected `v1` guide is consumed only when that identity matches. Parent cancellation while the page is pending immediately cancels that speculative guide, so neither details nor an exact-guide recovery begins. When a verified redirect selects a different catalog entry, cancel/discard the obsolete guide and start the exact guide without waiting for it. DEBUG spans retain the request trace/origin across provider HTTP, parser, observation payload, Edge/RPC boundaries without recording raw URL, product, user, or measurement payloads; use wall-clock spans, not summed parallel request durations.

Downstream: `supabase/functions/product-observation/index.ts`, `FitMatch/Services/FitMatchVNextDTOs.swift`, `FitMatch/Services/FitMatchVNextContractValidator.swift`. Replay payload owner: `FitMatch/Services/FitMatchProductAuthorityPayloadBuilder.swift`; preserve retailer variant identity across persistence/replay. Storage: products, product_variants, product_sizes, product_size_measurements, product_ingestion_receipts, size_availability_observations in fitmatch_vnext.

Runtime optimization: `get_product_runtime_for_swift` calls private `get_product_runtime_base(..., false)` to skip the initial canonical/readiness fields it replaces. Final context canonical and effective readiness remain unchanged; legacy/base `get_product_runtime` requests full derived fields. No authority roundtrip removed.

Size recovery for comparison: `SizeTableRecoveryFeature` → `ShoppingProductViewModel.completeSizeRecovery` → `FitMatchServerAuthorityCoordinator.recoverUserSize` → owner-scoped save/get recovery RPCs → fresh runtime validation → explicit Closet selection → existing begin/complete. `FitMatchUserSizeRecovery.swift` owns the receipt contract. Keep the frozen retailer observation unchanged; user transcriptions are separate immutable owner/request records, with explicit `USER_RECOVERY` size identity when no official size exists. SQL owner: `supabase/sql/bugfix1012_user_size_recovery_Apply.sql`; explicitly approved development deployment to `hnkplvyegonlhumlejst` on 2026-10-12, remote migration `20261012045134`. Production is not applied. Catalog/ACL/API-denial evidence is in `Docs/ChangeHistory/bugfix1012-development-db-applied.json`, current status in `Docs/ChangeHistory/bugfix1012.md`; normal authenticated app E2E is still NOT RUN.

### FLOW-GROUP-AUTHORITY — Comparison Group 판정

Applied to user-confirmed development project (2026-09-16, subsequent explicit approval): exact UNIQLO two-key renamed-path compatibility and ZARA skirts waist/hips aliases. Owner SQL: `supabase/sql/uniqlo_path_zara_skirt_20260916_Apply.sql`; current verification/authorization in handoff and `Docs/QA/ApprovedSafeRepair-20260916.md`.

READ FIRST: `FitMatch/Services/FitMatchVNextDTOs.swift`, `FitMatch/ViewModels/ShoppingProductViewModel.swift`, `FitMatch/Services/FitMatchServerAuthorityCoordinator.swift`.

fitmatch_vnext.product_comparison_group → product override / exact retailer category mapping → mapped A–G or unresolved state. ZARA official details product.id must match source_product_key; exact section/familyId/subfamilyId key lookup now precedes presentation-path compatibility. Unknown keys retain explicit user group selection. Applied development repair: supabase/sql/zara_exact_category_identity_Apply.sql; local regression: supabase/sql/tests/zara_exact_category_identity_LocalRegression.sql. comparison_target_context validates requested session group. Compare selection uses session context; explicit Closet choice is persisted with its provenance. Automatically displayed group is not an explicit user mutation. Tables: fitmatch_catalog.product_comparison_group_overrides, source_category_comparison_groups, comparison_groups, comparison_group_policies.

### FLOW-CLOSET-LINK — 링크 상품 → 내 옷장 추가

READ FIRST: `FitMatch/Views/LinkClosetRegistrationView.swift`, `FitMatch/Views/AddComparedProductToClosetSheet.swift`, `FitMatch/Services/FitMatchClosetFormAction.swift`.

Registration payload preparation: `FitMatchComparedProductClosetRegistration.measurementValues` keeps all raw records separately; duplicate local codes and unknown codes are omitted only from the scalar convenience dictionary, with no first/last selection or stale scalar fallback. Comparison freshness: `UserFit.fitMatchServerReferenceSnapshot` preserves exact `fitmatch_vnext_snapshot` codes even when absent from the local scoring vocabulary; this equality check does not authorize additional scoring metrics.

FLOW-PRODUCT-LOAD → exact selected product/variant/size → linked creation payload (`use_server_measurements=true`, `measurements=[]`) → public.fitmatch_vnext_upsert_closet_item → server canonical snapshot → authoritative success/read-back → cache sync. A Share-origin Closet entry prepopulates the exact shared URL and starts the same loading action once; it still requires an explicit size and the normal server-approved save. LinkClosetRegistrationView publishes the retailer draft via FitMatchLinkClosetRegistrationAction.onRetailerReady before server ingestion finishes. `다음` may open the draft with a non-nil preparing context; the sheet permits size selection while server authority continues. Saving and group changes remain blocked while preparing. The final preparation updates the existing sheet context; no local/manual save fallback is permitted. During loading, its load button observes the existing ProductAnalysisPhase through FitMatchLinkClosetRegistrationAction: retailer product/size collection shows `쇼핑몰 정보 불러오는 중`, authority preparation shows `상품 정보 확인 중`. URL editing is disabled until loading ends. CompareFlowSheet uses the same phase copy; no estimated duration is displayed. `MeasurementResolver.sourceDisplayRows` owns registration display of every finite positive exact retailer row (including unknown/unmapped items); MUSINSA zero raw rows display as `-`; other zero/negative/nonfinite raw facts remain in storage but are omitted from measurement display; canonical rows must not replace or coalesce raw rows. `20260921110000_closet_raw_measurement_snapshots.sql` prepares immutable linked Closet raw snapshots in `closet_item_source_measurements`; apply state must be verified separately. If the automatic group is unchanged, omit comparison_group_code; if unresolved, require explicit A–G choice. Linked Closet size menus display every received Product size, preserving exact IDs even when registration evidence is missing. AddComparedProductToClosetSheet.selectableSizes no longer filters by isRegisterable; selected-size guidance and save-time eligibility/identity checks remain separate. Inspect ShoppingProductViewModel and SupabaseProductResolver for payload/identity contracts. Storage: closet_items + closet_item_measurements + (prepared) closet_item_source_measurements.

Payload owners: `closetCreationPayload` uses `apply_linked_closet_snapshot_for_swift`; linked `closetUpdatePayload` with `use_server_measurements=true` routes through the update owner instead of the creation-only helper (empty client canonical array). A linked size change additionally carries the exact `source_observation_id`; the server must prove that receipt's product/variant/size before it atomically replaces parent identity, canonical rows, and raw source snapshot rows. A metadata-only linked edit never replaces raw evidence. Read-back verifies the requested receipt and every raw row before UI success. Manual create/update retains the explicit measurement contract. An explicit `closet_detail_code_snapshot` is separate from the coalesced legacy detail code: it round-trips an exact supported user choice, while snapshot-absent rows retain tuple-based legacy recovery. Server still checks auth, exact hierarchy, group, semantic conflicts and canonical completeness. Preserve request fingerprint/idempotency. Development deployment verified 2026-09-24 for `20260924100000_linked_closet_size_snapshot_updates.sql` and `20260924101000_closet_detail_snapshot_round_trip.sql`; actual remote versions are recorded in the Handoff and migration manifest. Authenticated device mutation/read-back remains unverified.

Linked creation read-back now uses `public.fitmatch_vnext_get_closet_item(p_closet_item_id)` after upsert: same raw/detail/canonical receipt projection as list, filtered by authenticated owner and exact accepted ID before projection. Full Closet sync still uses list. Applied development DB 2026-09-24; see current Handoff.

### FLOW-CLOSET-MANUAL — 직접 입력 → 내 옷장 추가

READ FIRST: `FitMatch/Views/AddClosetItemView.swift`, `FitMatch/ViewModels/AddClosetItemViewModel.swift`, `FitMatch/Services/FitMatchClosetSyncCoordinator.swift` (`registerManualServerFirst`), `FitMatch/Services/FitMatchClosetFormAction.swift` (editing).

New manual registration from Closet/Compare/Onboarding: validated detached draft → existing manual payload → public.fitmatch_vnext_upsert_closet_item → ready list receipt with exact identities → authoritative local projection → onSaved/dismiss. No local-only success. Ambiguous failures retain the same draft/request for read-back retry; definite rejection leaves input editable. Background sync and registration share the coordinator mutation lock. Numeric input uses the same whitespace normalization for validation and stored values. The new-manual UI presents gender plus the seven linked-registration group labels; it hides source, brand, product-name, and detail inputs while retaining the compatible internal taxonomy tuple. Legacy synchronous FitMatchClosetManualRegistrationAction is not the new registration persistence authority. Do not fabricate linked retailer identities.

### FLOW-CLOSET-MANAGE — 옷장 조회·수정·삭제

QA · 2026-12-27 · `public.fitmatch_vnext_update_closet_item` (invoker) delegates to `fitmatch_vnext.update_closet_item_with_group_for_swift` (active owner row lock). Server-linked edits use `fitmatch_vnext.update_closet_item`. Canonical rows in `update_closet_item_snapshot_base` retain the original code in the raw label, with only the canonical code in the scoring key. Optional feedback follows in the same transaction. See `supabase/sql/qa/*qa_linked_edit*.sql`. The public payload and client owner are unchanged.

QA · FitMatchWearFeedbackFields → UserFit.wearFeedback → FitMatchClosetSyncCoordinator. Full registration and edit include optional observations. FitMatchClosetWearFeedbackSheet → saveClosetWearFeedback → fitmatch_vnext_update_closet_wear_feedback → owner-scoped read-back. The prior schema is frozen in FitMatchSchemaBeforeWearFeedback. Deletion receipts use fitmatch_vnext_closet_sync.

READ FIRST: `FitMatch/Views/MyClosetView.swift`, `FitMatch/Views/ClosetItemDetailView.swift`, `FitMatch/Services/FitMatchClosetItemEditAction.swift`, `FitMatch/Services/FitMatchClosetDeletionAction.swift`.

public.fitmatch_vnext_list_closet_items → cache projection → exact item edit via fitmatch_vnext_update_closet_item / delete via fitmatch_vnext_delete_closet_item → authoritative success → cache update. `FitMatchClosetSyncCoordinator` shares an in-flight pass for the same user plus semantic local fingerprint, skips linked server-authoritative rows with no client-owned change, and only re-lists after a real delete/mutation. A deterministic linked payload contract rejection preserves local input and pauses repeat uploads until content changes or an explicit retry clears the guard. Linked M→L does not succeed from a latest/label-selected receipt: it requires the exact source observation, performs the parent/canonical/raw swap atomically, and verifies the source snapshot on list read-back. Explicit supported manual detail values are checked against `closet_detail_code_snapshot`; a coalesced server `closet_detail_code` alone is not proof of the user selection. Classification override set/clear transport remains in SupabaseProductResolver; verify actual call sites before treating it as current exposed UX or a removal candidate.

Closet list deletion uses native trailing swipeActions like History. Both full swipe and the Delete button open confirmation; deletion starts only after confirmation. While deletion is pending, all list-row delete entry points are disabled and the active row displays progress. Linked/manual edit delete buttons also show progress. The previous custom gesture and immediate full-swipe deletion policy were superseded by the user's 2026-09-30 decision. Linked Closet editing shows stored sizes at once in their original English/source notation, but locks size selection and save until a fresh server receipt validates the exact tuple. When the sync coordinator knows the server Closet UUID, preparation fetches that one row rather than the full list; the historical Product authority load still runs before changes can be saved.

Deletion owner detail: `FitMatchClosetDeletionAction` → `FitMatchClosetSyncCoordinator.deleteServerFirst` → `FitMatchClosetDeletionTransaction`. Serializes with uploads: deletion waits for an active sync (100ms asynchronous checks, bounded at 300 waits), then acquires the same coordinator lock before any deletion work. Account-generation changes/cancellation stop waiting; a stalled sync returns explicit retry guidance. Validates account/exact receipt, journals ambiguous intent, then commits local deletion. Pending retry reconciles already-absent server rows and removes remaining local data before uploads. Missing deletion service never means success. Duplicate Closet client/server identities fail closed through `FitMatchVNextContractValidator.uniqueIdentityIndex`. Tests: `FitMatchClosetDeletionTransactionTests` and the no-Simulator contract script.

QA 1.3 · 39번 실기 피드백. 서버와 로컬 삭제가 끝나면 해당 옷에 남아 있던 저장 실패와 재시도 차단 상태를 제거한다. 실패 대상이 다른 옷이면 배너를 유지한다. 목록 조회와 저장 확인 중 발생한 일반 오류를 삭제 성공으로 일괄 제거하지 않는다.

### FLOW-COMPARE — 상품 비교 전체

1.3 · CompareFlowSheet.applyDecision → FitMatchSizeGuide → FitMatchSizeGuideView. 검증된 상품·보유 의류의 공통 실측은 첫 결과에 표시한다. FitMatchSizeStrip은 미리보기만 바꾼다. 사용자가 직접 표의 옷 또는 그 밖의 후보 한 벌을 선택해야 openComparisonDetail → FLOW-COMPARE-BEGIN이 실행된다. 종전의 별도 직접 비교 펼치기 버튼은 제거했다. 비교 가능한 옷이 없을 때는 서버의 기존 분기에서 FitMatchSourceSizePreview로 상품 원본 실측만 보여 준다. 사이즈를 눌러도 추천·기록·구매 선택을 만들지 않는다.

2026-12-30 · QA 1.3(38) 이후. CompareFlowSheet.loadPersonalSize → PersonalSizeService.recommend → FitMatchSizeAdvice.plan → FitMatchShoppingDecision.candidates → 이번 비교 동의 → fitmatch-advice / size_decision_v1 → decoded → FitMatchSizeGuide. QA 개발 Edge v11은 OpenAI만 허용하며 현재 대상 안에서 사이즈 또는 구매 보류를 판단한다. 미동의·응답 실패 시 실측 계산을 사용한다. FitMatchRecentSizeGuide.recordVerdict와 FitMatchAIVerdictHistory가 현재 기기의 판단을 복원한다. 기존 서버 원본과 상세 비교 권한은 바꾸지 않는다. 이 경로의 Apple Intelligence 사용과 표시 후 재분석은 종료했다.

이전 2026-12-28 · QA 쇼핑 비서. CompareFlowSheet.loadPersonalSize → PersonalSizeService.recommend(v2, 에잇세컨즈 v4) → 검증된 개인화 스냅샷과 후보 실측 → FitMatchSizeAdvice.plan → FitMatchShoppingDecision.evaluate. 장단점이 다른 근소한 후보는 먼저 AI로 판단한다. 한 후보로 좁혀졌으면 바로 표시하고 설명만 보강한다. 실제 핏이나 옷에 따라 결과가 갈릴 때 FitMatchShoppingCard에서 한 번만 묻는다. 답변은 같은 계정·요청·상품·색상에서만 적용한다. 기존 직접 비교는 별도 버튼과 최신 서버 승인을 유지한다.

설정 → AI 진단 → 자동 추천에서 기기 모델, 공개 상품 분석, 실측 대체, 질문 전후와 구매 후 평가 반영을 구분한다. 보류 응답에서 추가한 제안과 사용자의 한 번 답변은 해당 화면에만 적용한다. 서버 기록은 기존 계약을 유지한다. 아래의 이전 QA 기록에서 보류 화면 정책만 이 항목으로 대체한다.

2026-12-28 QA 에잇세컨즈 · CompareFlowSheet → PersonalSizeService → fitmatch_personal_size_v3 → v2 보류 시에만 ssf_approved_lengths_v1, ssf_width_hint_v1 → PersonalSizeCard. 직접 비교·다른 판매처와 이전 빌드는 유지.

QA29 · fitmatch_personal_size_v4 → 기존 v3 보류 시 SSF 데님과 검증된 무신사 바지 한 벌의 단면·둘레 환산 참고치 → PersonalSizeCard. 기존 판정이나 직접 비교 기록을 갱신하지 않는다.

QA 26 · CompareFlowSheet → fitmatch_personal_size_v2 → 기존 후보 승인 및 단일 미평가 재검토 → PersonalSizeCard. 기존 앱의 조회는 v1, 새 앱은 fitmatch_personal_size_history_v2에서 두 종류를 함께 읽는다. 착용감 반영은 정확한 후보 ID 확인 후 FitMatchClosetWearFeedbackEditor → saveClosetWearFeedback → 서버 재조회 → 새 비교 요청. 직접 비교는 별도 선택.

QA 25 · 구매 추천이 있으면 추천 근거와 선택적 실측 예시를 분리한다. 옷 변경과 다른 사이즈 비교는 저장된 추천 스냅샷 안에서만 동작한다. 쇼핑몰 이동, 명시적 보유 사이즈 등록, 관심 토글 및 직접 비교는 각각 기존 동작을 호출한다.

QA 24 · FLOW-CANDIDATES → fitmatch_personal_size_v1 → personal_size_decide_v1. 기존 dispersed 중 wardrobe-balance-v1 통과 시 한 사이즈를 제시한다. 검증된 결과를 먼저 표시한 뒤 기기에서 근거를 분석한다. 보류 시에도 기준 옷을 요구하지 않는다. 한 벌씩 직접 비교는 사용자가 펼친 뒤 명시적으로 선택한다.

QA 21 · The verified retailer group and UNIQLO aliases still flow through product_comparison_group → effective_target_classification → FLOW-CANDIDATES. Unresolved groups retain manual confirmation. personal_size_decide_v1 validates the same measurement axes, emits a single selected_size_id or an explicit hold, and freezes descriptive matches. The v21 whole-wardrobe policy supersedes omit-one display. Only the user can start a direct comparison. Successful QA decisions may request garment_context from fitmatch-advice using public product facts only.

QA · After FLOW-CANDIDATES, CompareFlowSheet loads PersonalSizeService → fitmatch_personal_size_v1 → PersonalSizeCard. The single-item path below is optional. No automatic item selection or begin. Insufficient evidence and failures preserve manual choice. See [personal size QA](Docs/Completion/PERSONAL_SIZE.md).

READ FIRST: `FitMatch/Views/CompareFlowSheet.swift`, `FitMatch/ViewModels/ShoppingProductViewModel.swift`, `FitMatch/Services/FitMatchServerAuthorityCoordinator.swift`, `FitMatch/Services/RecommendationService.swift`.

URL → FLOW-PRODUCT-LOAD → mapped group or explicit session group → FLOW-CANDIDATES → user picks a same-group Closet item → eligible sizes / authorization / begin → engine → complete → result/history. After target authority and the server Closet/candidate plan are confirmed, show the terminal empty-Closet notice only when both local active rows and the verified server Closet receipt are empty. A missing/unready receipt or a missing local candidate projection uses the existing retry/error path, never a false empty-Closet dismissal. Candidate lookup retains its normal authority checks; no eligible/begin work runs for an empty Closet. A nonempty Closet with no server-approved candidate ends with an explanatory message and one dismiss action; it does not enter registration or other-product comparison. Comparison summary accessibility labels include the owned size to distinguish multiple Closet entries for the same product. Summary cards score the optional exact `comparison_preview` evidence returned by the candidate RPC. `RecommendationService` and `VNextComparisonEngineAdapter` share `VNextAuthorizedScoreCache`: identical complete metric inputs/minimum reuse arithmetic after fresh begin validation; changed inputs recalculate. No preview proof means no numeric list score, while a server-approved row remains selectable. Live UI numeric parity remains unverified. Card navigation hints/chevrons must not deny server-approved candidates solely because local preview evidence is insufficient. Never display a successfully saved result before completion persistence is confirmed. The client shows only the A–G group picker for an UNMAPPED target; it does not show a detailed-category recovery picker or infer a group from a detailed type. A runtime that cannot supply a safe group-only context ends explicitly rather than entering a detailed-classification workaround.

### FLOW-CANDIDATES — 비교할 내 옷 후보

2026-09-23 authorized development DB deployment: `same_comparison_group_only_preserve_eligibility` applied to hnkplvyegonlhumlejst. Native/session candidate and authorization group gates verified by definition inspection; existing deployed eligible-size validation preserved. Authenticated comparison E2E not run in this deployment.


`resolveWithRuntime` carries the fresh server runtime alongside resolution within one authority call. Reuse is allowed only before any promotion; mutations require a new runtime read. No cross-request cache or candidate/begin validation bypass.

READ FIRST: `FitMatch/Services/FitMatchServerAuthorityCoordinator.swift`, `FitMatch/Services/FitMatchSupabaseProductResolver.swift`.

referenceSelectionPlan() starts only independent reads (target authority and current Closet receipt) together; after target/session identity is verified it calls public.fitmatch_vnext_find_reference_candidates → fitmatch_vnext.find_reference_candidates → server-filtered list. Swift displays approved candidates; user chooses one. Empty candidates are an explicit state, not permission for local fallback. Eligible sizes, authorization, and begin remain ordered server-authority gates.

Candidate transport validates exact requested product/variant and unique Closet IDs across selectable/blocked arrays through `FitMatchVNextContractValidator.validateCandidateEnvelope` before projection (both RPC overloads). Regression: `FitMatchCandidateEnvelopeTests`; local no-Simulator runner: `scripts/test-candidate-envelope.sh`. Both deployed 2-arg functions now preserve same-group priority without legacy reference sorting/decision authority. Allowed candidates use explicit manual selection. SQL: `supabase/sql/retire_reference_candidate_authority_Apply.sql`; local regression: `supabase/sql/tests/retired_reference_candidates_LocalRegression.sql`. Historical reference facts remain read-only data, not a selection decision.

Mapped 2-argument candidates call `eligible_candidate_sizes` for each exact target variant and return only authorized same-group Closet item IDs; zero eligible sizes exclude that Closet candidate. The requested-group overload retains its session-context validation and accepts only the server-validated session group. Candidate eligibility still requires >=1 common canonical policy metric; begin reauthorization remains mandatory. A↔B domain repair (`unclassified_outerwear` is UPPER_BODY) remains a measurement-domain rule, not permission for a cross-group comparison.

The 2026-09-23 policy supersedes the 2026-09-16 explicit-cross-group allowance. `CompareFlowSheet` has no other-group candidate picker or candidate-empty registration/restart action. `FitMatchServerAuthorityCoordinator` verifies every selectable VNext candidate against the current authoritative Closet receipt group before it can reach authorization. Server follow-up owner: `supabase/migrations/20260923110000_same_comparison_group_only.sql`; verification/rollback: `supabase/sql/20260923_same_comparison_group_only_Verify.sql`, `supabase/sql/20260923_same_comparison_group_only_Rollback.sql`; isolated regression: `supabase/sql/tests/same_comparison_group_only_Regression.sql`.

2026-09-24 performance: the first candidate plan may consume the just-completed fresh observation's validated runtime once (source/product contract rechecked). The ViewModel consumes this handoff even on failure; subsequent plans fetch runtime again. Candidate RPC still evaluates current server policy; there is no cross-request permit cache.

### FLOW-COMPARE-BEGIN — 선택 후보 → 비교 허가·Begin

READ FIRST: `FitMatch/Services/FitMatchServerAuthorityCoordinator.swift`, `FitMatch/Services/FitMatchSupabaseProductResolver.swift`.

public.fitmatch_vnext_eligible_candidate_sizes → server eligible_candidate_sizes / authorize_comparison_with_context → public.fitmatch_vnext_begin_comparison → fitmatch_vnext.begin_comparison. Trace nested authorization in deployed SQL; do not assume it is a separate public Swift RPC. Validate owner, product/variant/size, common metrics, semantics, unit/structure/group and candidate/effective fingerprints. Stale or forged context fails closed. Legacy-named begin_comparison_legacy_20260914 remains required by the mapped/no-requested-group path at the reviewed baseline.

2026-09-24 selected-candidate path: `authorizeReferenceCandidate` calls `public.fitmatch_vnext_find_selected_reference_candidate` with exact target variant and selected server Closet ID. Private `find_reference_candidates_filtered` shares both existing candidate policy bodies with the full-list wrappers; the selected path filters owned active Closet rows before eligibility work. Existing full-list API, local snapshot check, begin fingerprint revalidation and complete remain. With a verified plan, the selected-row path fetches only that exact server Closet ID using `getClosetItem`; legacy callers without the ID retain the list path. The selected candidate response now carries its already-computed eligibility proof. Manual selection reuses this fresh proof for begin instead of a second eligible RPC; missing proof/automatic legacy paths retain the existing eligible query. Identity, manual-explicit, requested group and fingerprint checks remain. The earlier list preview is never a begin permit. Additive projection SQL: `supabase/sql/comparison_preview_evidence_20260928.sql`. Migration: `20260924130000_selected_comparison_candidate.sql`; deployment evidence belongs in Handoff/QA, not inferred from file existence.

### FLOW-RESULT — 결과 표시·옷장 추가

1.3 · RecommendationResultView는 동일 비교에서 허가된 사이즈들만 바로 전환한다. 배치가 없는 과거 기록은 명시적인 재조회 경로를 유지한다. 상품 실측과 내 옷의 차이는 상품에서 내 옷을 뺀 값이다. 구매 완료 → AddComparedProductToClosetSheet의 구매한 사이즈 직접 선택 → 기존 서버 등록과 수신 결과 반영 → 내 옷장 보기. 추천·미리보기 값은 저장 대상이 아니다.

After validated actual-measurement scoring, user-initiated fitmatch-advice selects two approved differences for emphasis only. See Docs/Completion/AI.md.

`SizeComparisonDecision` replays confirmed, scored rows through `MeasurementComparisonEngine.itemScore`. It distinguishes whole-garment scores, scoped item-count scores, single differences and unavailable evidence. Additional rows remain visible without rank weight. See `Docs/FitMatchMeasurementPolicy.md` (2026-12-23).

READ FIRST: `FitMatch/Services/RecommendationService.swift`, `FitMatch/Views/RecommendationResultView.swift`, `FitMatch/Views/AddComparedProductToClosetSheet.swift`.

Server begin snapshot / approved metrics → local calculation of size scores, differences, confidence/coverage → public.fitmatch_vnext_complete_comparison → confirmed result presentation. Result-to-Closet uses FLOW-CLOSET-LINK and exact snapshot/selected identities.

History presentation is one current result per authenticated user and exact target Product. Comparison executions and completed evidence remain immutable; after a later completion succeeds, the server upserts that Product's current-result head and History exposes only the new row. Pending or failed attempts never replace the prior visible result. Swift local persistence and hydration remove the superseded per-comparison projection for the same server target Product before presenting the new result.

Current `CompareFlowSheet` results pass `showCurrentComparisonCandidates` to both comparison-list and other-clothes callbacks. This reuses the current session's display plan and clears the selected item; choosing another item performs fresh authorization/begin/complete. History result callers without that callback still enter `CompareFlowSheet(initialHistoricalProduct:)`. Alternative-size selection uses the existing authorized in-memory batch. After app restart, a server-backed History result can read its exact owner-scoped completed row on demand, validate the immutable begin/completion evidence and target/reference identities, then restore only the approved size analyses to the session cache. It never makes a new begin/complete RPC or changes saved scores; missing, stale, or mismatched evidence cannot enable an alternate size.

Performance navigation: both result titles and the alternative-size sheet are owned by `FitMatch/Views/RecommendationResultView.swift` (alternativeSizeComparisonSheet). For rendering cost follow reportMeasurementPresentations → supplementalMeasurementItems → `FitMatch/Services/FitMatchResultSupplementalComparisonCache.swift` → MeasurementComparisonEngine.compare. This view-lifetime memo keys full measurement/provenance inputs and exact identities; it never authorizes or saves comparisons; for sheet entry follow presentAlternativeSizeComparison → prepareAlternativeSizeAnalyses. Performance repair and measurement boundaries: `Docs/ResultScreenPerformanceAudit.md`.

Release navigation timing and bounded scroll-interval summaries use `DetailPerformanceDiagnostics.swift` / `ScrollPerformanceDiagnostics.swift`; the existing support diagnostic report appends these on explicit share only. Navigation markers cover History/result, candidate/result, other-clothes, and alternative-size paths. The comparison-card path also marks product preparation, selected-reference authorization, begin (including eligible-size validation), local analysis, server completion response, history projection/save, and result presentation. Each mark includes elapsed time since tap and since the prior mark; a cancelled/failed attempt closes its trace. History/result additionally records display-link cadence before and briefly after result `onAppear`; Result scroll records cadence buckets at the requested maximum refresh rate, and slow result snapshot/measurement/supplemental calculations are bounded to five events each. These are client-side callback/stage boundaries, not individual RPC timings, actual presented frames, or pixel-render proof. iOS 18+ scroll sampling covers History list, Result, and alternative-size sheet while scrolling; it does not identify CPU/GPU stacks. History grid/candidate scroll remain uninstrumented to preserve protected scroll modifier call sites.

Sleeve exclusion diagnostics: `FitMatchVNextDTOs.VNextAuthorizedCandidateDTO` retains optional canonical measurements; `VNextComparisonEngineAdapter.sleevePresentationExclusions` uses frozen candidate/reference definitions only for display. `RecommendationResultView.alternativeMeasurementSummaries` shows the exclusion reason. `MeasurementComparisonEngine.authorizedMeasurementIdentity` keeps shoulder-seam, centre-back and raglan sleeve codes distinct. No inferred conversion or score change is permitted for mismatched bases.

### FLOW-HISTORY — 비교 기록

2026-12-30 · 1.3(38) 이후 수정본. 기록 탭은 직접 비교와 내 사이즈 찾기 결과를 한 목록·격자에서 보여 준다. 상단 별도 버튼은 없다. 계정별 서버 이력은 fitmatch_personal_size_history_v2로 읽고 기존 fitmatch_personal_size_hide_history_v1로만 숨긴다. 서버가 추천으로 저장하지 않는 실측 가이드는 현재 로그인 동안만 최근 40건까지 임시 표시한다. 상세 비교 권한과 자동 옷 선택 규칙은 바꾸지 않는다.

이전 1.3(38) 동작 · 기록 탭의 목록·격자에는 직접 비교 기록만 표시한다. RecommendationHistoryView의 ‘사이즈 추천 기록’ 버튼과 해당 화면으로의 진입을 제거했다. ‘내 사이즈 찾기’의 결과 생성, 기존 계정별 저장 데이터, fitmatch_personal_size_history_v2 및 fitmatch_personal_size_hide_history_v1 계약은 유지한다. QA 진단의 마지막 저장 결과 조회는 별도다.

1.2 및 이전 QA 경로 · RecommendationHistoryView → PersonalSizeHistoryView → fitmatch_personal_size_history_v2 → saved PersonalSizeCard. This owner-scoped snapshot list is independent of direct history below. The visibility migration applied in development exposes fitmatch_personal_size_hide_history_v1. The server identifies the owner, returns the exact hidden request ID and excludes that row from both history versions. After validating the receipt, Swift removes the row and refreshes the same owner’s Home preview. The stored snapshot remains available for request replay.

The History list and grid derive rows and categories directly from the current SwiftData query, including equal-count replacements. Detail lookup uses the selected comparison ID.

Completed replay: `VNextHistoryCacheHydrator` → `VNextCompletedReplayPolicy`. The hydrator accepts the server's exact CATEGORY_GROUP/CATEGORY_GROUP_CONFIRMED pair and SESSION_USER_SELECTED/SESSION_GROUP_CONFIRMED via the documented effective_source field (matching frozen group and authority fingerprint, preserving serverSessionComparison provenance), retains canonical code/value records as server snapshots, and validates all replacement rows before removing an older local result. Restored History products are comparison projections, not retailer observations: `FitMatchProductAuthorityPayloadBuilder` rejects rebuilding retailer facts from the history source marker; a fresh product link is required where original facts are absent. New completions use `fitmatch-ios-vnext-snapshot-v2` (count-based reliability only; not RETAILER_EXACT activation). v1 accepts only the documented historical coverage/count formula or current count formula; stored reliability is preserved. Snapshot identity, score, coverage, ranking and metric evidence are still checked. Unknown/mixed versions fail closed.

READ FIRST: `FitMatch/Views/RecommendationHistoryView.swift`, `FitMatch/Services/FitMatchComparisonSyncCoordinator.swift`, `FitMatch/Services/VNextHistoryCacheHydrator.swift`.

The legacy list RPC returns active rows only; it is not authority to delete an absent local row. Where deployed, public `fitmatch_vnext_comparison_history_sync` returns active rows plus owner-scoped exact tombstones. The sync coordinator persists a tombstone only after local cache save, filters an already-in-flight stale completed row before hydration, and never removes shared Product/Closet rows. Old servers returning only the legacy list remain read-compatible but cannot propagate a hide to another device. `ContentFilterBar` uses fixed-width, left-truncated controls and keeps the layout toggle outside the filter scroller, so selection labels cannot move it. History-to-Closet preparation uses one in-flight request token for the single registration sheet. Different-history taps cannot start overlapping preparations; disappear/account changes cancel and invalidate pending work, and stale completions cannot present or release a newer request. Owner: FitMatchResultClosetRegistrationPreparationAction.swift / RecommendationHistoryView.swift. Visibility action uses public.fitmatch_vnext_hide_comparison_history. Transport: FitMatchSupabaseProductResolver. Local removal alone is not server deletion proof. The additive `20260924102000_comparison_history_tombstone_sync.sql` was deployed to the development project on 2026-09-24 (remote version 20260924015014); two-device E2E remains unverified.

### FLOW-SEARCH-FAVORITE — 검색·즐겨찾기

READ FIRST: `FitMatch/Views/GlobalSearchView.swift`, `FitMatch/Services/FavoriteProductStore.swift`.

Search app content → display matching items → URL favorite state. Inspect concrete result sources in the view before assuming remote catalog search.

Home, History, Global Search and Result observe `FavoriteProductStore.shared`. URL membership is presentation-only and uses the same normalized key for filtering and toggling. Account cleanup notifies the same defaults domain.

`FitMatchHistoryPresentation.swift` owns Closet/History matching: trimmed, case-insensitive product/brand substrings only. Empty-query preview and result limits retain their existing behavior; favorite/category/retailer/size labels do not provide searchable fields.

### FLOW-DISCOVERY — 상품 추천

1.3 · StyleBriefingCard / StyleProfileView → FitMatchClosetGuide. 같은 그룹·품목의 잘 맞았던 옷과 공통 측정 기준으로 다음에 볼 수치를 제시한다. 추천 목록·상세와 최근 상품의 요약은 FitMatchRecentSizeGuide의 현재 계정·옷장·상품 링크와 일치할 때만 쓴다. 새 상품 사이즈 찾기와 최근 상품은 MainTabView의 기존 비교 진입을 사용한다.

1.3 · 하단 추천 탭 직접 선택 → `RecommendView`가 최근 활동의 `ShoppingInsight.question`과 현재 추천 후보를 확인한다. 적용 중인 관심사가 없고 같은 유형의 상품이 남아 있을 때만 팝업으로 묻는다. 예 → 기존 `FitMatchDiscoveryModel.choose`의 `.confirm`으로 7일간 추천에 반영한다. 아니요 → 추천 순서와 저장값을 유지하고 같은 계정의 현재 앱 세션에서 그 품목을 다시 묻지 않는다. 홈에서 이동하거나 필터를 바꿀 때는 묻지 않는다. 수동 선택·변경·초기화는 유지한다.

QA28 · 추천 → 관심 등록 → FitMatchDiscoveryModel.bindSavedOffers / applyOffer → FitMatchOfferWatch. 추천 목록과 달리 관심 필터에서 품절·보유·열람 상품도 유지한다. 같은 계정·카탈로그 URL의 새 관측만 가격 기록과 앱 내 알림에 사용한다. 해제 또는 계정 삭제로 정리한다.

QA28 당시 경로 · CompareFlowSheet의 현재 제안 → FitMatchPurchaseOutcome.record → 쇼핑몰 버튼 선택 → 기록에서 자발적 착용감 저장 → 다음 동일 상품과 옵션의 PersonalSizeCard.priorFit 및 설정의 QA 진단. 클릭은 구매로 집계하지 않는다. 과거 결과와 서버의 선정 사이즈는 수정하지 않는다.

에잇세컨즈 · `FitMatchDiscoveryCatalog.initial`의 팬츠와 카디건 16개는 `eightSecondsOffer`가 가격과 판매 옵션을 갱신한다. 최근 본 옷에는 추적용 쿼리를 제거한 공식 상품 주소만 남긴다.

2026-12-27 · QA 통합 후보. 홈 추천 상품과 추천 탭은 같은 DiscoveryModel을 사용한다. 상품 상세 진입 시에만 열람 신호를 남긴다. 정가·할인과 재고는 판매처 조회 결과다. 관심·쇼핑몰 필터와 가격 정렬을 적용할 수 있다. QA 진단은 설정에서만 접근한다.

1.3에서는 기록 탭에서 과거 추천 상세나 구매 후 착용감 화면에 진입하지 않는다. 이전에 남긴 착용감과 옷장 항목의 착용감 편집은 유지한다. FLOW-HISTORY 참조.

2026-12-28 · QA400 보완 작업본 · `CompareFlowSheet.loadPersonalSize` → `PersonalSizeStock` → `PersonalSizeCard`. 현재 결과에서만 상품·색상·사이즈·계정·요청과 관측 유효기간을 대조한다. 무신사 재고가 없으면 검증된 단일 옵션 표에서만 별도로 조회한다. 품절이면 가장 가까운 실측과 품절 사실을 함께 표시한다. 미확인이면 쇼핑몰 확인을 안내한다. 저장된 판정·기록과 직접 비교, AI 설명은 그대로 둔다.

2026-12-28 · QA400 보완 작업본 · 자라 일반 링크는 실제로 연 상품 페이지에서 스타일·상품 ID·선택 색상 ID를 확인해 가격과 SKU별 재고를 조회한다. 무신사는 판매가·쿠폰 적용가와 실제 배송 옵션을 분리한다. 가격 또는 상품 전체 재고로 사이즈 재고를 채우지 않는다.

2026-12-26 · QA 26 이후 · 추천 목록 또는 상품 상세 → FitMatchDiscoveryModel.refreshOffers / refreshOpened → FitMatchDiscoveryCatalog → 쇼핑몰 공개 응답 → applyOffer → 조회 시점 기준 유효성 검사 → TasteDiscoveryPrice / TasteDiscoveryStock. 품절·판매 중지는 추천에서 제외한다. 상세 판매 정책은 [DISCOVERY](Docs/Completion/DISCOVERY.md)를 따른다.


**QA23 · 동의 기반 취향 분석** FitMatchStyleProfileView.StyleConsentSection → FitMatchShoppingShadow.ShoppingShadow.update → QA 동의 RPC와 fitmatch-advice shopping_intent_v1 → FitMatchDiscoveryModel.interpretation → 홈·쇼핑·진단. FitMatchPersonalizedDiscovery.personalizedRanking은 사용자의 선택이 없을 때만 조건부로 가산한다. PersonalSizeCard.purchaseBriefing은 서버 승인 수치와 AI의 검증된 부위만 결합한다. QA22의 개인화 전송 상시 중단은 계정별 기본 꺼짐으로 대체했다. [검증](Docs/Completion/QA23.md)

**1.3(38) 이후** 옷장 분석 제공 보류. 홈, 내 옷장, QA 진단의 분석 진입과 취향 분석 요청을 중단한다. 기존 동의 상태 확인과 철회는 QA 진단의 쇼핑 추천에서 유지한다. 일반 상품 추천과 관심사 선택은 유지한다.

**QA22 · 2026-12-24** QA에서 MainTabView → 공통 FitMatchDiscoveryModel.sharedInput → 홈 요약, 내 옷장 분석, 추천 관심사, 진단 순으로 연결된다. 최초 홈은 상품을 요청하지 않는다. 관심사 저장과 만료는 FitMatchDiscoveryRecentStore가 처리한다. 추천 → AI 진단에서 서버 v7의 제한 유형과 원래 순서·선택·상품 분류·관심사 해석을 비교한다. [검증 및 제한](Docs/Completion/QA22.md)

QA · 2026-12-23 · Read `FitMatchDiscoveryModel.swift`, `FitMatchTasteProfile.swift`, `FitMatchPersonalizedDiscovery.swift` and [AI QA](Docs/Completion/AI_QA.md). The current owner’s active Closet, explicit wear feedback, history, matching favorites and recent opens feed a local ranking. The 50/32/18 policy remains available for comparison. Only public product names cross the catalog style boundary. Automatic sizing and frozen history remain separate server contracts.

QA 26 · 이전 추천 탭의 진단 동선은 종료했다. 공통 우측 내 정보 → 설정(MyPageView) → AI 진단. FitMatchDiscoveryModel의 쇼핑몰 필터와 계정별 진단 상태를 유지한다. 내 옷 정보에서 착용감을 바로 편집할 수 있다.

QA diagnostics · MyPageView (25번까지 RecommendView) → FitMatchAIDiagnosticsView → FitMatchAIDiagnostics. Auth state clears this session journal. CompareFlowSheet records validated automatic results. RecommendationResultView marks applied AI highlights. QA-only usage is aggregated by fitmatch_qa_record_ai_usage (service role) and read by fitmatch_qa_ai_usage_v2 (owner, legacy fitmatch_qa_ai_usage excludes garment_context). No change to Production.

READ FIRST: `FitMatch/Views/RecommendView.swift`, `FitMatch/Services/FitMatchDiscovery.swift`, `FitMatch/ContentView.swift`.

Account-scoped deliberate product opens + active Closet + visible comparison history → rank confirmed retailer listings in recent-interest and broader taste sections. FitMatchDiscoveryCatalog refreshes exact retailer offers; optional fitmatch-advice catalog_style tags only public titles. An explicit size comparison opens FLOW-PRODUCT-LOAD and preserves normal Closet selection and server authorization. See [product sources and limits](Docs/Completion/DISCOVERY.md).

### FLOW-MY-ACCOUNT — My·계정 관리

READ FIRST: `FitMatch/Views/MyPageView.swift`, `FitMatch/Services/FitMatchAccountDeletionAction.swift`, `FitMatch/Services/FitMatchAuthSessionStore.swift`.

Help/support/privacy → logout or explicit account deletion → server deletion action → authenticated cache cleanup. Downstream Edge owner: `supabase/functions/delete-account/index.ts`. Account deletion requires explicit authorized test scope; never infer permission from general QA.

### FLOW-TAXONOMY-MEASURE — 실측 표준화

READ FIRST: `FitMatch/Services/CanonicalComparisonProfileResolver.swift`, `FitMatch/Services/ComparisonProfileMatcher.swift`, `FitMatch/Services/CanonicalTaxonomyBundleStore.swift`.

Raw retailer code/label/value/unit evidence → server source_measurements / source_measurement_mappings / source_measurement_aliases → canonical fitmatch_measurements → comparison_metrics / comparison_policies. Semantic conflicts are excluded or blocked; raw and canonical values remain separate. Group authority and measurement readiness are separate concerns.

Measurement semantic-context separation (prepared 2026-09-21): `supabase/migrations/20260921090000_measurement_semantic_context_separation.sql` resolves each raw row in its product-native context first. A category/group context is retained only as a verified fallback for an otherwise `UNMAPPED` native row, preserving detailed-category-missing recovery without overwriting resolved meaning. `product_measurement_readiness` reports canonical and policy-selected counts separately; comparison metrics remain the only score-input selector. Local regression: `supabase/sql/tests/measurement_semantic_context_separation_LocalRegression.sql`; read-only post-apply query: `supabase/sql/measurement_semantic_context_separation_Verify.sql`. Prepared only, not applied to `hnkplvyegonlhumlejst`.

UNIQLO front-length/AIRism repair (2026-09-17): `supabase/sql/uniqlo_front_length_airism_{Apply,Verify}.sql`, regression `supabase/sql/tests/uniqlo_front_length_airism_LocalRegression.sql`. See `Docs/QA/UniqloFrontLengthAirism-20260917.md` for applied/pending state. Preserve front/back and shoulder-seam/center-back sleeve distinctions. Canonical interpretation coverage is separate from active comparison metrics; never discard valid raw facts because a group mapping is absent. Owner policy now treats verified MEN AIRism upper-garment categories as A; do not extend that rule to AIRism briefs/trunks.

Verified ZARA dictionary additions (2026-09-16): current parser `zara_kr_size_measure_guide_v1`, sleeve zone in tops/outerwear → `sleeve_length`, hem zone in dresses → `hem_width`, chest zone in outerwear → existing `chest_width`. Apply/Verify: `supabase/sql/measurement_dictionary_verified_zara_{Apply,Verify}.sql`. No canonical/policy expansion. UNIQLO `front-rise` remains unverified by exact KR method/context; do not infer bottoms from its name or master proposal.

### FLOW-SYNC — 서버 ↔ SwiftData

Background Closet synchronization (including a return from background in the same prepared session) reads `fitmatch_vnext_closet_sync` when installed. Only a missing RPC (PGRST202) selects the old active list. Validate owner, IDs, times and disjoint sets before use. Confirmed deletions mark a retained inactive UserFit, preserving legacy history and pending input. An absent row alone is never deletion evidence. The SQL in this branch is pending rollout.

READ FIRST: `FitMatch/Services/FitMatchClosetSyncCoordinator.swift`, `FitMatch/Services/FitMatchComparisonSyncCoordinator.swift`, `FitMatch/Services/VNextHistoryCacheHydrator.swift`, `FitMatch/Services/FitMatchSupabaseProductResolver.swift`.

Authoritative persistence/read-back → exact Closet/history cache projection. Relaunch/account transitions must preserve ownership and hydrate from server. Cache is not authority; ambiguous transport must not display success.

Closet `mapClosetItem` retains both immutable source records (unknown/non-comparable) and separate `fitmatch_vnext_snapshot` canonical records. `MeasurementResolver.sourceDisplayRows` displays the original records without duplicating canonical projections; canonical-only legacy rows remain visible. Local candidate previews consume verified canonical records, while final comparison still consumes only server begin evidence. An unavailable preview is shown as `선택 후 확인`, never as the server's minimum-measurement rejection.

### FLOW-ERROR-RECOVERY — 오류·회복

READ FIRST: `FitMatch/ViewModels/ShoppingProductViewModel.swift`, `FitMatch/Services/FitMatchVNextContractValidator.swift`, `FitMatch/Services/FitMatchDebugLogger.swift`.

Distinguish retailer URL/details/measurements failure from observation/auth/domain/runtime failure. CompareFlowSheet missing-candidate diagnostics report the server plan rather than legacy local detailed-category matching. ScrollPerformanceDiagnostics retains counters/summary; per-frame output is opt-in with FITMATCH_VERBOSE_SCROLL_DIAGNOSTICS=1. UNMAPPED → explicit group picker; missing sizes/measurements → supported recovery; NOT_APPLICABLE cannot be bypassed by picker. Preserve technical diagnostics internally and show actionable user copy. Do not mislabel contract/DB rejection as generic network failure.

Release diagnostics: `FitMatchMetricsRecorder` is the existing local aggregate/event owner, independent of DEBUG logging. `FitMatchSupportView` in `ReleaseInformationView.swift` exports app/build/OS metadata, counters and the latest 20 typed events on explicit user sharing; no automatic remote collection. ZARA domains resolve separately; no raw URL/product/measurement/user data enters events. Native recorder regression: `scripts/test-metrics-diagnostics.sh` (minimal unrelated domain stand-ins, no UI/server).

## 3. Provider contracts

### PROVIDER-MUSINSA

READ FIRST: `FitMatch/Services/MusinsaURLResolver.swift`, `FitMatch/Services/MusinsaParser.swift`, `FitMatch/Services/MusinsaProductMetadataParser.swift`; measurement recovery: `FitMatch/Services/MusinsaFallbackSizeParser.swift`.

- Inputs: musinsa.com/products/{id}, musinsa.onelink.me/PvkC/{token}. Resolve redirect/body evidence to exact product ID; canonicalize direct URL.
- Details: goods-detail.musinsa.com/api2/goods/{id}; measurements: same path /actual-size. Preserve official category paths/codes, goods identity, metadata and raw units/labels.
- Once the exact product ID is resolved, start those two official HTTP receipts together. Retain the raw actual-size response until metadata supplies the existing upper/lower semantic context; metadata/actual failure capture and HTML/image recovery remain unchanged, but `CancellationError`/`URLError.cancelled` must terminate rather than start HTML recovery.
- Recovery uses actual retailer table/image evidence (including CREMA chart selection/cropped OCR). Preserve unknown raw columns and arm-circumference evidence; do not convert product-name guesses into group authority.
- `goodsContents` structure evidence must be extracted from visible HTML text. CSS, tags, and attributes are not garment-component declarations; a markup-only legacy composite match is emitted as explicit `UNKNOWN` so a fresh observation clears the stale `SET` fact without inventing `SINGLE`.
- Check size labels and numeric cells against the actual source image, not merely successful parsing. Preserve externalVariantID through saved/replayed facts.
- Closet snapshot rejection after successful loading: inspect `fitmatch_vnext.apply_linked_closet_snapshot_for_swift` and compare every transported metric against `canonical_measurements_for_size_with_context` for the exact selected size. MUSINSA `actual_size` / bottoms / 총장 maps to `musinsa.outseam.waist_to_outer_hem` → `outseam`; tops/outerwear 총장 remains back length. Repair and read-only regression: `supabase/sql/musinsa_bottom_total_length_Apply.sql`, `supabase/sql/musinsa_bottom_total_length_Verify.sql`. Deployment/test status lives in the handoff.

### PROVIDER-UNIQLO

READ FIRST: `FitMatch/Services/UniqloParser.swift` (also defines UniqloSizeAPIParser); transport: `FitMatch/Services/FitMatchSupabaseProductResolver.swift`.

- Preserve E###### core, input suffix, price-group path, colorDisplayCode, sizeDisplayCode and pldDisplayCode evidence.
- Details use the URL-resolved price group through `UniqloURLResolver.productDetailsURL`, matching stock context, at commerce/v5/ko/products/{product}/price-groups/{group}/details; derive exact size-chart/stock requests from the parser, not an invented endpoint.
- Compare official color-specific/generic charts when the specific chart is missing/incomplete; keep clothing measurements distinct from body-size recommendations.
- For different official chart URLs, start preferred and generic receipts together, and start exact product/stock availability reads alongside them. Request a shared chart URL once. Apply the existing larger-chart/tie selection and stock annotations only after all required receipts settle. Product/stock transport is typed-data-only and must not manufacture an unused generic JSON projection; size-chart/evidence captures retain their immutable projection.
- Stock failure leaves UNKNOWN; never infer measurements or comparison eligibility from availability.
- UNIQLO KR 1.3 uses E###### for the legacy -000 key and the full E######-NNN key for nonzero suffixes. E491320-000/-001/-002 yielded 15/55/69 respectively. The chart request key is the full product ID plus an optional two-digit colour segment. Preserve official breadcrumb, audience, collection and length facts.
- With several colours and no colour selection, request the generic and all colour charts together. Require the same product, complete size labels/codes, identical garment rows, and the sole PLD 000. Keep the product/price-group/PLD scope without colour, price or inventory claims. Missing or conflicting evidence stops the import.
- 1.3 SQL for `classification_decision` and `product_comparison_group` is in `supabase/sql/qa/20261229050000_uniqlo_product_suffix.sql`. Applied to FitMatch development as `20261229070145_qa13_uniqlo_product_suffix`. Production excluded. For the opt-in development journey see `FitMatchTests/FitMatch13RetailerJourneyTests.swift` and `Docs/QA/FitMatch13/README.md`.

### PROVIDER-ZARA

READ FIRST: `FitMatch/Services/ZARAParser.swift`, `FitMatch/Services/FitMatchSupabaseProductResolver.swift`. Auxiliary audit owner: `FitMatch/Services/ZARAWebViewMetadataAudit.swift`.

Server canonical mapping is separate from local parser mapping. For zone-name-chest in TOPS, inspect source_measurement_aliases → zara.chest_width.chest_pit_to_pit → chest_width. Repair/postflight: `supabase/sql/zara_top_chest_alias_Apply.sql`, `supabase/sql/zara_top_chest_alias_Verify.sql`. A missing canonical alias can produce zero common measurements despite matching group A; sleeve/detail labels are not evidence of server rejection.

- URL style number is not automatically the server product identity.
- Detail product.id → internalProductID/source_product_key; selected colors[].productId → catentryID. These may differ.
- Parser success reports valid garment facts even with one metric or raw-only meanings. It does not impose a local two-metric/waist-plus-hip comparison gate. Canonical eligibility and missing-measurement recovery remain server-authoritative; body-only, invalid unit and empty garment guides still fail closed.
- Unresolved local category/detail must not discard a valid garment guide. Verified chest/sleeve semantic zones remain mapped for `.other`; other unverified zones remain raw-only. Both Closet and Compare consume this shared parser/observation path, with server A–G selection and eligibility unchanged.
- Measurement request must use the exact selected catentryID; distinguish garment measureGuideInfo from body sizeGuideInfo. Inspect parser-built official endpoints/parameters.
- Start selected-variant details immediately after page identity verification; a concurrently running `v1` guide never delays details and remains unusable until its `catentryID` is verified.

### Retired provider

COSParser.swift was removed in cleanup. COS is not an active supported parser owner or evidence of launch readiness. Do not restore it or its retired tests incidentally.

## 4. Group / readiness presentation matrix

These are conceptual UI states; actual DB/DTO enum spellings and state combinations must be checked in `FitMatch/Services/FitMatchVNextDTOs.swift` and the contract validator.

| Group / measurement state | Presentation | Comparison |
|---|---|---|
| Mapped / ready | Group shown, then candidate choice | Only after server candidate/begin authorization |
| Mapped / missing sizes | Keep group, offer size recovery | Block until valid |
| Mapped / missing measurements | Keep group, offer measurement recovery | Block until valid |
| Unmapped / eligible structure | Explicit A–G picker | Server validates selected session context and measurements |
| Excluded / not applicable | Explain inability to compare | Picker cannot bypass exclusion |
| Session user selected | Candidates for validated context | Target group/identity/fingerprints revalidated; no global write |

## 5. DB navigation and deployment checks

Use flow-specific RPCs above. Public fitmatch_vnext_* wrappers and internal fitmatch_vnext functions are distinct layers; inspect exact signatures/overloads, grants and callers before changes.

| Concern | DB owners |
|---|---|
| Group | fitmatch_catalog.comparison_groups, comparison_group_policies, source_category_comparison_groups, product_comparison_group_overrides; fitmatch_vnext.product_comparison_group / comparison_target_context |
| Runtime/readiness | get_product_runtime_for_swift, effective_target_classification, effective_product_readiness, product_readiness_with_context, product_measurement_readiness, product_comparison_unit_decision |
| Product evidence | fitmatch_vnext.products, product_variants, product_sizes, product_size_measurements, product_ingestion_receipts, size_availability_observations, source_identifiers |
| User persistence | fitmatch_vnext.closet_items, closet_item_measurements, comparisons |
| Measurement policy | fitmatch_vnext.source_measurements, source_measurement_mappings, source_measurement_aliases, fitmatch_measurements, comparison_metrics, comparison_policies |
| Classification compatibility | Existing catalog/history/axis/feedback tables are not removal candidates merely because detailed classification is no longer the primary gate. Follow callers and provenance dependencies. |

Reviewed cleanup: eligible product_readiness_with_context delegates to product_measurement_readiness while retaining unit/recovery guards and ACL. SET/multiple-component exclusion remains. Do not replace the entire effective readiness chain with an unconditional READY or metric-count check.

Retired signatures (not live routing): effective_target_classification_detail_legacy(uuid), legacy_comparison_group(text), authorize_comparison(uuid,uuid,uuid,boolean). The distinct authorize_comparison_with_context path remains current.

Read-only postflight source: `supabase/sql/cleanup_retired_paths_Verify.sql`. Applied repair sources: `supabase/sql/group_only_ingestion_axes_Apply.sql`, `supabase/sql/cleanup_retired_paths_Apply.sql`. File presence is not deployment evidence. The pending `supabase/migrations/20260915093000_align_confirmed_group_readiness_contract.sql` is now a read-only compatibility gate, not an outstanding readiness rewrite. Deployment dates/evidence belong in `Docs/CodexSessionHandoff.md`; do not automatically apply SQL while navigating this map.

## 6. Failure map / diagnostic labels

The IDs below are documentation labels, not claims about literal runtime error codes.

| ID | Stage / inspect | Expected handling |
|---|---|---|
| LOAD-F01 | URL resolver | Link correction |
| LOAD-F02 | Retailer details | Product-load failure |
| LOAD-F03 | Retailer measurements | Partial facts / measurement recovery |
| LOAD-F04 | Observation payload identity | Stop invalid transport |
| LOAD-F05 | Edge submit / auth / HTTP | Distinguish login, network and response failure |
| LOAD-F06 | DB ingestion / trigger/domain | Preserve domain diagnostics internally |
| LOAD-F07 | Runtime fetch / DTO | Explicit server-response failure |
| LOAD-F08 | Authority validation | Fail closed on invalid state combination |
| GROUP-F01 | Unmapped | A–G picker, not generic server error |
| GROUP-F02 | Excluded/not applicable | Comparison blocked |
| CLOSET-F01 | Exact identity mismatch | Save blocked |
| CLOSET-F02 | Automatic group sent as explicit | Correct payload provenance |
| COMP-F01 | No approved Closet candidates | Empty candidate state |
| COMP-F02 | No common authorized metric | Comparison blocked |
| COMP-F03 | Stale/forged context | Revalidate / retry |
| COMP-F04 | Completion snapshot/size mismatch | No confirmed result success |
| AUTH-F01 | Missing/expired/unauthorized session | Authentication recovery |

## 7. Focused verification entry points

Release preparation (QA only): `python3 scripts/release_qa.py smoke`; evidence boundaries and remaining authenticated/continuous-flow gaps: `Docs/QA/ReleasePreparation20261002/README.md`. This runner executes real Swift owners with scripted remote boundaries plus three live retailer parsers; it is not release approval. `full` is separately opt-in and currently reports incomplete required evidence.
Mounted QA selection probe: `FitMatchReleaseMountedSelectionTests` injects the existing ViewModel transport into actual `CompareFlowSheet`, then calls the existing Result button owners. Nil-default DEBUG observers read mounted state; runtime flow, UI and server contracts are unchanged. Evidence: `Docs/QA/ReleasePreparation20261002/Resume30Report.md`.


| Area | Test source | Evidence boundary |
|---|---|---|
| URL/category / UNIQLO live regression | `FitMatchTests/LiveMusinsaValidationTests.swift` | Opt-in external retailer audit; not authenticated ingestion |
| Full supplied retailer parser corpus | `FitMatchTests/FitMatchReleaseLiveProductAuditTests.swift` | External URL corpus/configuration required; do not replace with fixtures |
| MUSINSA repair / labels and raw measurements | `FitMatchTests/FitMatchReleaseParserRepairTests.swift` | Inspect each test's live/fixture mode |
| Payload/DTO / exact identity / unmapped routing | `FitMatchTests/FitMatchSupabaseProductResolverTests.swift` | Includes suppliedUnmappedProductsRouteToExplicitGroupSelectionWithoutServerError; fixture routing is not live persistence |
| Server-authority orchestration | `FitMatchTests/FitMatchServerAuthorityIntegrationTests.swift` | Inspect injected remote boundary before claiming real-server coverage |
| Contract closure | `FitMatchTests/FitMatchContractClosureRegressionTests.swift` | Focused contract regression |
| ZARA | `FitMatchTests/ZARAParserPhase1_5Tests.swift` | Provider identity/facts; inspect mode |
| Closet / history synchronization | `FitMatchTests/FitMatchClosetSyncCoordinatorTests.swift`, `FitMatchTests/FitMatchComparisonSyncCoordinatorTests.swift` | Cache/transport contracts |
| Current UI | `FitMatchUITests/FitMatchReleaseCurrentUIAuditTests.swift` | Simulator UI; mock authentication is not actual login |

Discover available scheme/destination before execution. Record PASS/FAIL/NOT RUN/BLOCKED per layer. Parser success does not prove every numeric cell, server save or comparison completion. Real Apple login, authenticated save/read-back/relaunch, cross-account checks and physical Share Sheet/gestures require separate evidence. Device/iOS claims from a user are context, not executed compatibility tests.

## 8. Current-state pointers and fast recipes

The supplied pre-cleanup risk list is superseded for slacks mapping, mandatory legacy axes and the readiness wrapper by the 2026-09-15 applied-repair/cleanup entries in `Docs/CodexSessionHandoff.md`. Do not reapply old proposals from the original map. Remaining provider suffix uncertainty and physical/authenticated verification boundaries are recorded above; consult the latest handoff for changes.

- **Link fails:** exact provider/key → resolver/details → observation identity → Edge response → ingestion rejection → actual runtime DTO/validator → only then group/UI routing.
- **Unmapped:** inspect product_comparison_group → explicit Closet/session picker → DB revalidation; never require obsolete detailed recovery or write global mapping.
- **After candidate choice:** candidates → eligible → nested authorization → begin → complete; compare owner/product/variant/size/group/fingerprints at every boundary.
- **Old data suspected:** trace actual readers and deployed wrapper dependencies, then use read-only postflight; a legacy name or historical row alone does not authorize deletion.
