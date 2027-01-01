# FitMatch Swift Feature Map

## 2027-01-01 · 1.3 신규 의류 판단

- 일반·공유·딥링크는 CompareFlowSheet.loadFitDecision으로 합친다. FitMatchSizeAIConsent에서 계정별 동의 토큰을 확인한 뒤 FitMatchFitDecisionService가 전체 옵션과 요청 ID를 대조하고 저장을 확정한다. QA 진단 활성 여부에 의존하지 않는다.
- 최초와 다시 열기는 FitMatchFitDecisionResult, FitMatchFitDecisionPresentation, FitMatchFitDecisionView를 공유한다. previewSizeID는 실측 표시용이다. RecommendationHistoryView와 HomeView는 소유자의 당시 결과만 연다. 다시 분석하기는 FitMatchHistoryRecompareAction.StartRequest.reanalyzeURL과 정확한 상품·옵션 식별자를 사용한다.
- 판정의 선택형 guidance는 구형 기록과 호환하며 FitMatchFitDecisionPresentation과 FitMatchFitDecisionView가 표시한다. 분석 뒤 저장 응답이 불명확한 경우 CompareFlowSheet의 pendingFitSave와 FitMatchFitDecisionSaveAttempt에서 같은 ID의 저장만 다시 시도한다.
- ShoppingProductViewModel.reviewRegistrationProductID는 직접 고른 그룹의 실측 대상과 상품·변형·사이즈 연결을 대조한다. CompareFlowSheet의 하단 구매 동작과 등록 화면이 이 상품 ID를 함께 쓴다. FitMatchHeadlessUserJourneyTests와 Share400UITests에서 검증한다.
- 홈과 기록의 FitMatchSavedFitDecisionView에서 스크롤 끝의 다시 분석하기가 하단 탭 위로 올라와야 한다. 전용 QA에서 testSavedReanalysisButtonClearsTabBarWithoutSubmitting으로 먼저 확인한다. 실제 재분석은 별도 허용과 원장 확인이 필요하다.
- FitMatchLiveFitDecisionSessionTests는 전용 QA 계정에서 fitmatch_vnext_get_product_runtime의 상품·색상 ID와 저장 결과를 대조한다. FitMatchLiveFitDecisionUITests는 같은 분석 ID의 홈·기록·상세·재진입 경로를 검사한다. FitMatchFitDecisionTests.testRealServerReceiptCorpus는 보호된 실서버 기록 내보내기를 로컬에서 읽는다.
- 아래의 QA 전용 v1 및 임시 기록 정책은 과거 구현이다. PersonalSizeService는 과거 결과 조회·숨기기만 담당한다. FitMatchAIVerdictHistory는 기존 기기 기록의 식별자가 일치할 때만 결합한다.

2026-12-30 · 1.3(38) 이후 로컬 수정본

- QA 전용 사이즈 판단은 FitMatchShoppingDecision.candidates/request/evaluate/decoded가 맡는다. CompareFlowSheet.requestConsent로 이번 요청 동의를 확인한 뒤 개발 fitmatch-advice의 size_decision_v1에 요약만 전달한다. 미동의·실패 시 원래 계산과 질문을 유지한다. 기기 모델 관련 과거 기록은 이 결정으로 대체한다.
- FitMatchSizeGuide.isAI/hold로 결론과 구매 표시를 분리한다. FitMatchRecentSizeGuide.recordVerdict → FitMatchAIVerdictHistory는 현재 기기에서 최종 판단을 원본과 대조해 복원한다. 서버가 기록하지 않은 비교의 판단은 메모리에서만 유지한다. FitMatchPurchaseOutcome.clear는 계정 정리 때 저장된 판단도 지운다.

- FitMatchClosetGuide.isEnabled가 홈·옷장·진단 진입 및 ShoppingShadow 실서비스 분석을 막는다. StyleConsentSection에서 기존 동의 확인·철회를 지원한다.
- CompareFlowSheet.sheetDetent가 상품 분석 중에만 안내 높이를 적용한다. FitMatchSizeGuide.heading은 검증된 동일 사이즈의 구매 판단을 유지하며 purchaseCheck와 tradeoff는 해당 상품표의 주의점과 재고가 배제되지 않은 인접 사이즈의 차이를 보여 준다.
- RecommendationHistoryView.makeTimeline은 기존 직접 비교와 PersonalSizeHistoryView.loadPage의 서버 기록, FitMatchRecentSizeGuide의 계정별 임시 실측 기록을 묶는다. 계정 전환·로그아웃 시 메모리를 비운다. 저장된 기록 열람은 당시 스냅샷만 사용한다.

2026-12-30 · 1.3 비교 결과와 옷장 분석

- CompareFlowSheet.loadPersonalSize / applyDecision → FitMatchSizeGuide·FitMatchSizeGuideView·FitMatchSizeStrip. 표의 보유 의류 ID는 후보 목록의 서버 ID와 대조한 뒤 해당 계정의 로컬 항목에 연결한다. 실제 선택 후 기존 새 비교 허가 절차를 거친다. 같은 파일의 FitMatchSourceSizePreview는 비교할 옷이 없을 때 상품 실측만 표시한다.
- RecommendationResultView.prepareInlineSizes → 기존 비교 배치 캐시. FitMatchPurchaseActions → AddComparedProductToClosetSheet.purchaseRegistration → 서버 저장 및 모델 반영 → MainTabView.openPurchasedCloset. 등록 폼에 추천 사이즈가 자동으로 선택되지 않는다.
- FitMatchClosetGuide → StyleBriefingCard·StyleProfileView. FitMatchRecentSizeGuide → RecommendView·StyleProfileView. 아래 QA28의 BrandSizeSummary와 과거 추천 기록 공개 진입 설명을 대체한다. QA 테스트 전용 기록 주입은 인메모리 시뮬레이터에 한정한다.

2026-12-28 · 쇼핑 비서 QA 작업본

- FitMatchSizeAdvice.plan / tableFor → 검증된 실측의 의류별 지지, 질문 또는 한 사이즈. FitMatchPurchaseOutcome.preference → 실제 구매 후 명시적으로 남긴 평가만 반영.
- FitMatchShoppingDecision.evaluate / validated / publicFocus / answer → AI의 허용 후보·근거 번호 대조와 응답 1회. CompareFlowSheet.loadPersonalSize / applyDecision → PersonalSizeCard 또는 FitMatchShoppingCard. PersonalSizeStock → 요청별 재고와 대안. FitMatchAIDiagnostics.recordShopping → 설정의 QA 진단.
- FitMatchShoppingDecisionTests, PersonalSizeTests, PersonalSizeUITests.testDifferentFitsAskOnceThenAlwaysShowOneSize가 이 경로를 검사한다. 시뮬레이터에서만 기존 UI 테스트 전용 기록 주입으로 카드를 독립 실행한다.

2026-12-28 QA 에잇세컨즈 · PersonalSizeService.recommend → validatePreviews 및 PersonalSizeSnapshot.validatedHint → PersonalSizeCard. QA 응답 재생은 Retailer400AuditTests.testObservedPurchaseDecisions.

2026-12-27 · QA 통합 후보의 추가 진입점

- RecommendationHistoryView → PersonalSizeHistoryView.loadPage → PersonalSizeService.history → fitmatch_personal_size_history_v2. CompareFlowSheet → PersonalSizeService.recommend → fitmatch_personal_size_v2.
- QA28 · ContentView.MainTabView → FitMatchDiscoveryModel → FitMatchOfferWatch. 관심 변동, 품절 유지, 가격·할인 종료·재입고. 원본 가격과 재고는 판매처 입력만 쓴다.
- QA28 · FitMatchStyleProfileView.BrandSizeSummary → 실제 잘 맞는 옷만 브랜드·비교 그룹별로 센다. FitMatchAIDiagnosticsView → 구매 후 응답과 Luna 요청별 표준 추산. 과거 구매는 같은 상품·옵션·구매 사이즈 ID에서만 다시 보여준다.
- FitMatchPurchaseFeedback → FitMatchPurchaseOutcome. 구매한 사이즈와 추천 사이즈를 분리한다. 기기 내 계정별 표본을 제품 옵션마다 최신 한 건으로 집계하고 QA 진단에서 확인한다.
- RecommendView / HomeView → FitMatchDiscoveryModel.sharedInput → personalizedRanking. 공개 상품 스타일 후보는 FitMatchDiscoveryCatalogAI에서 검증한다. 선택 동의 기반 추가 분석과 FitMatchAIDiagnosticsView는 QA 전용이다.
- FitMatchDiscoveryCatalog.refreshOpened → 옵션별 SizeAvailability → 상품 상세. AtelierAppearance는 FitMatchApp과 MyPageView의 화면 모드 설정을 잇는다.

FLOW-RESULT · `FitMatch/Services/SizeComparisonDecision.swift` controls score scope and display across history, home, search and result. `MeasurementComparisonEngine.swift` owns per-row arithmetic. `RecommendationResultView.swift` presents the size, score, explanation and alternative sizes.

This document is repository navigation for coding agents. It is not a chronological project log and does not override AGENTS.md.

Start with the relevant Flow ID in `FitMatch Behavior Map.md`; use this file for deeper Swift ownership.

Branch promotion and release evidence: `Docs/FitMatchReleaseGate.md`. Stable branch rules: `AGENTS.md`. This map does not declare tests passed.

Use it selectively:

• Consult the relevant section before broad repository searches.
• Inspect actual call sites before changing behavior.
• Treat ownership descriptions as navigation hints, not permission to edit every listed file.
• When file ownership materially changes, update this map in the same task.
• Current product/UX policy and recent implementation state belong in Docs/CodexSessionHandoff.md; stable operating rules belong in AGENTS.md.

────────

## App Root / Authentication / Startup

### FitMatch/FitMatchApp.swift

App bootstrap and application-level setup.

### FitMatch/ContentView.swift

Primary authenticated application root.

Owns/co-ordinates major root concerns including:

• authentication presentation
• onboarding/root presentation
• authenticated cache ownership preparation
• Closet synchronization
• comparison/history synchronization
• startup migration/recovery
• deep-link/share handoff
• main tab/root presentation

Do not move domain comparison/classification policy into ContentView.

Related services:

• FitMatch/Services/FitMatchAuthSessionStore.swift
• FitMatch/Services/FitMatchAuthenticatedRootPresentationAction.swift
• FitMatch/Services/FitMatchStartupAction.swift
• FitMatch/Services/FitMatchClosetSyncCoordinator.swift
• FitMatch/Services/FitMatchComparisonSyncCoordinator.swift
• FitMatch/Services/SharedURLStore.swift

### FitMatch/Views/AppTab.swift

Main tab identity/model.

────────

## Home

### FitMatch/Views/HomeView.swift

Home-screen presentation and Home entry interactions.

Do not duplicate Closet, classification, or comparison policy in Home just to alter Home presentation.

Reuse the existing domain/presentation owner.

────────

## Product Link / Retailer Product Loading

### FitMatch/Views/CompareFlowSheet.swift

Current comparison product-link entry and flow presentation.

### FitMatch/ViewModels/ShoppingProductViewModel.swift

Major product-flow orchestrator.

Currently coordinates state related to:

• retailer product loading
• parsed retailer facts
• product loading errors/recovery
• server authority state
• classification recovery
• exact runtime size identities
• comparison request lifecycle
• Closet registration eligibility/context
• comparison preparation/result flow

This ViewModel is already broad.

Do not add new canonical business policy here when an existing Service/Action/Coordinator owns it.

In particular, it must not become a second database classification engine.

Related routing/input helpers:

• FitMatch/Services/FitMatchProductEntryRouting.swift
• FitMatch/Services/FitMatchProductLinkInput.swift
• FitMatch/Services/FitMatchProductURLOpeningAction.swift

────────

## Retailer Parsing

### Primary router

FitMatch/Services/ProductURLParserService.swift

Routes supported retailer URLs into retailer-specific parsing.

Retailer implementations include:

### QA400 · 판매 옵션

• FitMatchProductPage.js → FitMatchShareAttachmentExtractor → UniqloURLResolver.selectedURL. Safari 선택값과 직접 공유 주소의 동일 상품 검증은 SharedSelectionTests에서 확인한다.
• Safari 단독 웹페이지 입력은 FitMatchShareExtension/FitMatchProductPage.js → Shared/FitMatchShareAttachmentExtractor.swift → FitMatchProductURLRouting 순서로 검사한다. 주소 필터는 scripts/tests/share_product_page.test.mjs와 SharedSelectionTests, 실제 앱 이동은 Share400UITests에서 확인한다.
• FitMatchDiscoveryCatalog.refreshOpened / refreshZaraPage → ZARAParser의 동일 공식 색상 검증 → SKU·전체 사이즈 라벨 대조. 무신사의 옵션 번호·판매 변형·국내 배송 검증은 musinsaInventory에서 처리한다.
• CompareFlowSheet.trackPersonalStock → PersonalSizeStock → PersonalSizeCard.purchaseHeading. 추천 응답과 vNext 런타임의 상품·변형·사이즈 UUID, 요청·소유자, 관측 기한을 대조한다. 품절과 미확인 안내는 현재 화면에서만 제공한다. 비교 점수나 이력에는 반영하지 않는다.

### 안다르 (한국 공식몰)

• Shared/FitMatchProductURLRouting.swift → AndarStorefront.swift (단품·동일 의류 묶음의 상품·옵션·실측표 검증) → AndarParser.swift (원본, 기장·타입·색상별 사이즈, 선택한 구매 코드) → 기존 서버 관측·등록·승인 경로
• ParsedClosetClassification.isExplicitCompositeGarmentSet은 탑 명칭을 한 종류로 집계한다. FitMatchClosetClassificationEditPolicy.isExplicitSet은 원본 SET 구조를 계속 차단한다.
• AndarCategories.swift는 scripts/refresh_andar_categories.py로 공식몰 목록에서 재생성한다. 착용 대상의 근거만 제공하며 비교 그룹을 지정하지 않는다.
• FitMatchDiscoveryCatalog.andarOffer는 선택한 옵션의 가격·재고를 재조회한다. AndarParserTests, FitMatch13RetailerContractTests, FitMatch13RetailerJourneyTests, FitMatchReleaseCurrentUIAuditTests와 Docs/QA/FitMatch13/Andar.md를 참고한다.

• AndarParser.braBandCode → MeasurementCode, MeasurementComparisonEngine, ParsedSizeValidator. 도해·측정 방식별 밑단을 구분한다.

### 탑텐 (한국 굿웨어몰)

• Shared/FitMatchProductURLRouting.swift → TopTenStorefront.swift → TopTenParser.swift → FitMatchSupabaseProductResolver.swift. 스타일, 색상 상품 번호와 사이즈별 SKU를 구분한다. ShoppingProductViewModel의 등록 가능 여부와 원본 행은 TopTenParser.observedSize에서 응답 SKU와 전체 옵션명을 대조한다.
• FitMatchDiscoveryCatalog.topTenSelection, topTenOffer → 추천 목록과 상세 화면. 링크·등록·비교·이력은 기존 흐름을 따른다.
• TopTenParserTests, FitMatch13RetailerContractTests, FitMatch13RetailerJourneyTests와 FitMatchReleaseCurrentUIAuditTests. 검증 범위는 Docs/QA/FitMatch13/TopTen.md를 참고한다.

### 에잇세컨즈 (SSF SHOP)

• Shared/FitMatchProductURLRouting.swift → FitMatch/Services/EightSecondsStorefront.swift (상품·가격·옵션·실측표) → EightSecondsParser.swift (원본 관측) → FitMatchSupabaseProductResolver.swift
• FitMatchDiscoveryCatalog.swift → eightSecondsOffer, 추천 상세와 첫 화면 가격을 같은 정책으로 갱신
• EightSecondsParser.parsed / record → 미니의 전체 경로·코드와 공식 스커트 도해가 일치할 때 허리둘레·엉덩이둘레만 공통 원본 기준으로 전달. 기장 등은 미확인 상태로 보존한다. 비교 그룹은 서버가 판정한다.
• FitMatchTests/EightSecondsParserTests.swift, EightSecondsStorefrontTests.swift, EightSecondsIntegrationTests.swift, FitMatchReleaseCurrentUIAuditTests.testEightSecondsLiveDiscovery

### UNIQLO

• FitMatch/Services/UniqloParser.swift

### MUSINSA

• FitMatch/Services/MusinsaParser.swift
• FitMatch/Services/MusinsaActualSizeAPIParser.swift
• FitMatch/Services/MusinsaFallbackSizeParser.swift
• FitMatch/Services/MusinsaProductMetadataParser.swift
• FitMatch/Services/MusinsaURLResolver.swift

### ZARA

• FitMatch/Services/ZARAParser.swift
• FitMatch/Services/ZARAWebViewMetadataAudit.swift

Parser responsibility:

```text
Retailer response
→ retailer facts
```

Not:

```text
Retailer response
→ invented FitMatch canonical policy
```

────────

## Server Authority / Supabase Contract

### FitMatch/Services/FitMatchProductAuthorityPayloadBuilder.swift

Builds product authority payloads from retailer facts.

Do not add unsupported inferred facts merely to satisfy a server request.

### FitMatch/Services/FitMatchServerAuthorityCoordinator.swift

Coordinates server-authoritative product/classification/runtime flows.

Start here when investigating:

• server authority state
• classification runtime
• recovery contract
• promotion/runtime identity
• server-first product flow

### FitMatch/Services/FitMatchSupabaseProductResolver.swift

Linked creation transport uses `closetCreationPayload` with `use_server_measurements=true` and exact server size identity. Server snapshots canonical measurements; manual creation/update retain existing payload semantics. Detailed flow: Behavior Map FLOW-CLOSET-LINK.


Supabase transport/domain implementation for server product/runtime operations.

Start here for:

• RPC/API transport
• server response handling
• HTTP/domain errors
• remote runtime fetching
• persistence transport

Do not weaken client validation merely to accept a malformed server response.

### FitMatch/Services/FitMatchVNextDTOs.swift

vNext server request/response DTO contract.

### FitMatch/Services/FitMatchVNextContractValidator.swift

vNext contract validation.

Unknown/malformed server results must remain explicit contract failures.

────────

## Closet — Manual Registration

### FitMatch/Views/AddClosetItemView.swift

Manual Closet registration/edit presentation.

### FitMatch/ViewModels/AddClosetItemViewModel.swift

Owns manual Closet form state such as:

• source
• brand
• category/detail display state
• size
• measurements
• measurement source
• fit memo/preference/satisfaction
• edit-mode form state

Do not use this form model as canonical server classification authority.

Related actions:

• FitMatch/Services/FitMatchClosetFormAction.swift
• FitMatch/Services/FitMatchClosetManualRegistrationAction.swift
• FitMatch/Services/FitMatchClosetRegistrationPersistence.swift

────────

## Closet — Product Link Registration

### FitMatch/Views/LinkClosetRegistrationView.swift

Server-first product-link Closet registration UI.

The retailer API result may drive immediate display and user choices.

Persistence/server readiness remains governed by the required current server contract.

Related:

• FitMatch/ViewModels/ShoppingProductViewModel.swift
• FitMatch/Services/FitMatchLinkClosetRegistrationAction.swift
• FitMatch/Services/FitMatchClosetSyncCoordinator.swift
• FitMatch/Services/FitMatchLinkedSizeEditIntent.swift

Do not require an unnecessary DB round trip for a purely retailer-fact presentation decision.

Do not turn that exception into local canonical classification authority.

────────

## Closet — List / Detail / Editing

### FitMatch/Views/MyClosetView.swift

Primary Closet list screen.

### FitMatch/Views/ClosetItemDetailView.swift

Closet item detail/edit screen.

Related services:

• FitMatch/Services/FitMatchClosetPresentation.swift
• FitMatch/Services/FitMatchClosetItemEditAction.swift
• FitMatch/Services/FitMatchClosetDeletionAction.swift
• FitMatch/Services/FitMatchClosetSyncCoordinator.swift

The coordinator validates the owner-specific deletion receipt from FitMatchSupabaseProductResolver.swift. UserFit.isActiveClosetItem excludes confirmed deletions as well as history-only snapshots.

When fixing a list/detail display issue, first determine whether the wrong value originates from:

```text
server record
→ hydration
→ SwiftData model
→ presentation adapter
→ View
```

Do not mask incorrect persistence/hydration at the View level.

────────

## Compare Flow

QA 26 · Services/PersonalSize.swift의 hasReferenceEvidence는 한 벌의 v2 승인 판정 필드와 공통 핵심 치수, 위험 차이 및 한 벌별 일치를 확인한다. Views/CompareFlowSheet.swift는 서버 후보 ID를 로컬 ID에 대응시켜 사진과 착용감 편집에 사용한다. Views/ClosetItemDetailView.swift와 같은 FitMatchClosetWearFeedbackEditor를 공유한다.

QA 25 · 성공한 구매 추천은 PersonalSizeCard.purchaseCard와 Views/PersonalSizePreview.swift의 PersonalSizePreviewCard → PersonalSizeInspector에서 표시한다. 기존 승인된 결과 안에서만 부위·옷·사이즈를 살펴본다. PersonalSizeHistoryView는 기존 기록 제목과 근거를 유지한다. CompareFlowSheet.comparisonSummaryContent에서 FavoriteProductStore, openPersonalProduct, showProductCloset 및 명시적 직접 비교를 연결한다.

QA 24 · PersonalSizeSnapshot.validate는 balance와 balance_distance를 검증한다. PersonalSizePresentation.purchaseTitle은 구매 권고, title은 과거 기록에 쓴다. CompareFlowSheet.explainGarment → FitMatchWardrobeInsight.analyze → 검증된 관찰 번호 → PersonalSizeCard. 기기에서 분석할 수 없으면 기존 공개 상품 해설 경로를 사용한다. 화면 반영은 FitMatchAIDiagnostics.appliedLocal에서 세션과 요청을 확인한다.

QA 21 · VNextComparisonGroupDTO.mappingMethod → FitMatchAIDiagnostics.beginSize. PersonalSizeSnapshot.validate / validateMatch verify the frozen decision, per-garment evidence and optional wardrobe-distance-v1 fields. CompareFlowSheet.explainGarment → FitMatchAIDiagnostics.GarmentContext.highlight → PersonalSizeSnapshot.briefing in PersonalSizeCard. A successful provider or cache receipt gates the AI label. Legacy sensitivity is diagnostic only. SizeTrace links the request, actual applied text and no-AI baseline. Usage comes from fitmatch_qa_ai_usage_v2.

QA · CompareFlowSheet owns the current PersonalSizeSnapshot and return from a direct result. Services/PersonalSize.swift verifies the server response using MeasurementComparisonEngine. Views/PersonalSizeCard.swift renders the decision and separate history. Views/FitMatchWearFeedbackFields.swift is shared by registration, item editing and Views/FitMatchClosetWearFeedbackSheet.swift. See [policy and RPCs](Docs/Completion/PERSONAL_SIZE.md).

### FitMatch/Views/CompareFlowSheet.swift

Primary foreground comparison flow.

Owns UI-step orchestration around:

• product input/loading
• comparison candidate selection
• recovery flows
• comparison submission
• result presentation
• result-to-Closet flows

This file still contains legacy reference* names.

Do not interpret those names as current Reference Garment product policy.

Do not expand legacy reference-based behavior.

Related comparison services:

• FitMatch/Services/ComparisonProfileMatcher.swift
• FitMatch/Services/CanonicalComparisonProfileResolver.swift
• FitMatch/Services/VNextComparisonEngineAdapter.swift
• FitMatch/Services/MeasurementComparisonEngine.swift
• FitMatch/Services/FitMatchComparisonSubmissionAction.swift
• FitMatch/Services/FitMatchComparisonSyncCoordinator.swift

Trace comparison bugs through the whole pipeline before changing scoring:

```text
Retailer facts
→ server authority
→ comparison group/readiness
→ candidate/size identity
→ authorization
→ adapter
→ measurement engine
→ completion/persistence
→ result UI
```

Do not call the engine with fabricated, unauthorized, or identity-mismatched data.

────────

## Comparison / Measurement Models

Important domain models include:

• FitMatch/Models/CanonicalComparisonProfile.swift
• FitMatch/Models/GarmentComparisonAttributes.swift
• FitMatch/Models/GarmentMeasurementRecord.swift
• FitMatch/Models/GarmentMeasurements.swift
• FitMatch/Models/MeasurementCode.swift
• FitMatch/Models/FitMatchTaxonomy.swift
• FitMatch/Models/FitMatchClassificationAuthorityProvenance.swift
• FitMatch/Models/FitMatchRetailerAPIEvidence.swift

Do not modify shared domain semantics to fix a single screen unless the domain behavior itself is wrong.

────────

## Result / History

### FitMatch/Views/RecommendationResultView.swift

Comparison/recommendation result presentation. Supplemental read-only measurement computation uses FitMatch/Services/FitMatchResultSupplementalComparisonCache.swift with complete input invalidation; TemporarySizeAnalysis in RecommendationService stores its immutable calculation snapshot once.

Do not recompute canonical comparison policy in the result View.

### FitMatch/Views/RecommendationHistoryView.swift

2026-12-30 · 1.3 · 기록 탭에서 직접 비교 기록만 연다. 이전 PersonalSizeHistoryView 진입 경로는 제거했다. ContentView는 QA 디버그 시뮬레이터에서 메모리 전용 UI 테스트가 주입한 예시 데이터로만 해당 카드를 독립 실행한다. 실제 사용자 경로가 아니다.

History list and grid use the current SwiftData rows, including replacements with an unchanged count.

Related:

• FitMatch/Services/RecommendationHistoryStore.swift
• FitMatch/Services/FitMatchHistoryPresentation.swift
• FitMatch/Services/FitMatchHistoryVisibilityAction.swift
• FitMatch/Services/VNextHistoryCacheHydrator.swift

Historical data must not be treated as fresh server authorization when the current flow requires reacquiring authority.

────────

## Result → Closet Registration

### FitMatch/Views/AddComparedProductToClosetSheet.swift

Closet registration UI for a compared/result product.

Related:

• FitMatch/Services/FitMatchResultClosetRegistrationPreparationAction.swift
• FitMatch/Services/FitMatchComparedProductClosetRegistration.swift
• FitMatch/Services/FitMatchComparedProductClosetSubmissionAction.swift

Preserve exact selected:

• product
• color/variant
• size
• measurement identity

Do not fall back to the first available variant/size when identity is unresolved.

────────

## Recommend

### FitMatch/Views/RecommendView.swift


2026-12-26 · QA 추천 가격·재고 · FitMatchDiscoveryCatalog는 세 판매처 가격과 재고를 검증한다. ZARAProductDetailsLoader에서 받은 상품 상세 JSON의 선택 색상에서 원화 현재가·이전가 및 사이즈별 재고를 읽는다. FitMatchDiscoveryModel.applyOffer는 상품과 URL이 같은 최신 응답을 반영한다. RecommendView의 TasteDiscoveryPrice / TasteDiscoveryStock을 추천 카드와 상품 상세가 공유한다. [판매 조건](Docs/Completion/DISCOVERY.md)

QA 26 · FitMatch/Views/MyPageView.swift가 공통 내 정보 → 설정 → AI 진단 시트를 연다. RecommendView의 기존 진단 버튼은 제거했다. FitMatchDiscoveryModel.selectedShop을 두 화면에서 공유한다. 당시 목록에 있던 구매 취향 질문은 1.3에서 아래 경로로 대체했다.

1.3 · `ContentView.MainTabView`가 계정별로 `RecommendView.InterestPrompt`를 유지한다. `FitMatchBottomNavigationBar`의 추천 버튼만 질문을 요청한다. `RecommendView.suggestedTarget`이 `ShoppingInsight.question`과 `ShoppingTarget.hasMatch(in:)`을 확인하고 예·아니요 응답을 처리한다. `FitMatchStyleProfileView.ShoppingIntentCard`는 수동 선택과 적용 중인 관심사의 변경·초기화를 맡는다.

**QA23 · 동의 기반 취향 분석** FitMatchStyleProfileView.StyleConsentSection → FitMatchShoppingShadow.ShoppingShadow.update → QA 동의 RPC와 fitmatch-advice shopping_intent_v1 → FitMatchDiscoveryModel.interpretation → 홈·쇼핑·진단. FitMatchPersonalizedDiscovery.personalizedRanking은 사용자의 선택이 없을 때만 조건부로 가산한다. PersonalSizeCard.purchaseBriefing은 서버 승인 수치와 AI의 검증된 부위만 결합한다. QA22의 개인화 전송 상시 중단은 계정별 기본 꺼짐으로 대체했다. [검증](Docs/Completion/QA23.md)

**QA22 · 2026-12-24** QA의 MainTabView에서 생성한 FitMatchDiscoveryModel을 공유한다. FitMatchShoppingIntent.swift가 관심사 근거와 유효기간을, FitMatchStyleProfileView.swift가 홈·프로필·선택 시트를, FitMatchShoppingShadow.swift가 집계 검증과 꺼진 실험을 담당한다. PersonalSizeCard.swift의 PersonalSizePresentation은 QA의 저장 이력과 현재 판정에 공통이다. RecommendationHistory는 직접 비교를 별도 표시한다. [상세](Docs/Completion/QA22.md)

2026-12-23 QA · `FitMatch/Services/FitMatchDiscoveryModel.swift` projects account-scoped signals. `FitMatchTasteProfile.swift` owns affinity attributes and distributions. `FitMatchPersonalizedDiscovery.swift` owns candidate matching and ordering. `FitMatchDiscovery.swift` retains the legacy baseline. `FitMatchDiscoveryCatalogAI.swift` keeps optional public tags separate from stored behavior.

### FitMatch/Views/FitMatchAIDiagnosticsView.swift

FITMATCH_QA only. Reads the same discovery model, latest validated size snapshot, account-scoped counters and ephemeral `FitMatch/Services/FitMatchAIDiagnostics.swift` events. AuthSessionStore changes clear events. See [operator guide and contracts](Docs/Completion/AI_QA.md).

### Recommendation boundaries

Recommendation-tab presentation. FitMatchDiscoveryCatalog owns real retailer listing quotes, FitMatchDiscoveryModel owns updates and account-scoped local views, and FitMatchDiscovery owns shopping affinity. FitMatchDiscoveryCatalogAI sends public titles to fitmatch-advice for optional style tags. ContentView presents the existing comparison sheet with a retailer URL on explicit request.

Do not duplicate comparison/scoring/classification policy here. Consume existing domain/service results.

────────

## Search

### FitMatch/Views/GlobalSearchView.swift

Global search presentation. Home, History, Result and Search share FitMatch/Services/FavoriteProductStore.swift for URL presentation state.

Use existing Closet/history/product presentation accessors instead of creating search-only interpretations of stored data.

────────

## Settings / Account

Primary views:

• FitMatch/Views/MyPageView.swift
• FitMatch/Views/SettingsView.swift

Related account services:

• FitMatch/Services/FitMatchAuthSessionStore.swift
• FitMatch/Services/FitMatchAccountDeletionAction.swift

Authentication and user-owned data boundaries must remain explicit.

Never render another user’s persisted rows while ownership/cache preparation is unresolved.

────────

## Size Table Recovery

### FitMatch/Views/SizeTableRecoveryView.swift

User-facing size-table recovery UI.

### FitMatch/Services/SizeTableRecoveryFeature.swift

Recovery-domain support.

Comparison completion awaits `ShoppingProductViewModel.completeSizeRecovery` and the independent server receipt/runtime validation in `FitMatchServerAuthorityCoordinator`. DTO: `FitMatch/Services/FitMatchUserSizeRecovery.swift`. Local Closet-registration selection uses the separate `completeForClosetRegistration` action and does not prove server persistence of a recovery.

Recovery must preserve the distinction between:

• retailer facts
• recovered measurements
• server authority
• user-entered information

Do not silently present recovered/guessed measurements as retailer-authoritative facts.
