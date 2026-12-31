import SwiftUI
import SwiftData
import UIKit

struct CompareFlowSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    #if DEBUG
    @Environment(\.fitMatchReleaseSelectionProbe) private var releaseSelectionProbe
    #endif
    @Query(sort: \UserFit.createdAt, order: .reverse) private var cachedUserFits: [UserFit]
    @Query(sort: \Brand.name) private var brands: [Brand]
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var histories: [RecommendationHistory]

    let initialURL: String?
    let initialHistoricalProduct: Product?
    @StateObject private var viewModel: ShoppingProductViewModel
    @State private var step: CompareFlowStep = .start
    @State private var loadingContentHeight: CGFloat = 222
    // Match the existing input scroll content insets (24 above, 30 below).
    private static let loadingInsets: CGFloat = 24 + 30

    private var sheetDetent: PresentationDetent {
        guard step == .loading else { return .large }
        return .height(loadingContentHeight + Self.loadingInsets)
    }

    @State private var productURL = ""
    @State private var isShowingTagScanner = false
    @State private var scannedProductURL: URL?
    @State private var errorMessage: String?
    @State private var selectedReferenceItemID: UUID?
    @State private var selectedComparisonGroup: FitMatchComparisonGroup?
    @State private var statusMessage: String?
    @State private var registrationRoute: CompareProductRegistrationRoute?
    @State private var insufficientEvidence: InsufficientComparisonEvidence?
    @State private var isShowingMeasurementGuide = false
    @State private var isShowingReferenceComparison = false
    @State private var isShowingManualProductEntry = false
    @State private var isPreparingManualComparison = false
    @State private var isShowingSizeTableRecovery = false
    @Environment(\.openURL) private var openURL
    @State private var personalResult: PersonalSizeSnapshot?
    @State private var personalStock: PersonalSizeStock?
    @State private var shoppingDecision: FitMatchShoppingDecision?
    @State private var personalRequestID = UUID()
    @State private var personalFailed = false
    @State private var showsPersonalFeedback = false
    @State private var garmentHighlight: String?
    @State private var showSizeConsent = false
    @State private var consentReply: AsyncStream<Bool>.Continuation?
    @Environment(\.openPurchasedCloset) private var openPurchasedCloset
    @State private var fitGuide: FitMatchSizeGuide?
    @State private var previewSizeID: UUID?
    @State private var showManualCloset = false
    @State private var showProductCloset = false
    @State private var usesLegacySizeFailureScreen = false
    @State private var showsAllReferenceCandidates = false
    @State private var isSheetHeaderVisible = true
    @State private var preparedComparison: PreparedComparison?
    @State private var serverReferenceSelectionPlan: FitMatchServerReferenceSelectionPlan?
    @State private var loadTask: Task<Void, Never>?
    @State private var activeLoadRequestID: UUID?
    @State private var productEntryTraceID: UUID?
    @State private var productEntryStartedAt: Date?
    @State private var comparisonTask: Task<Void, Never>?
    @State private var activeComparisonRequestID: UUID?
    @State private var activeComparisonUserID: UUID?
    @State private var processingReferenceRequestID: UUID?
    @State private var hasStartedInitialURL = false
    @State private var isProcessingReferenceSelection = false
    @State private var comparisonSubmission = FitMatchComparisonSubmissionAction()
    @FocusState private var isURLFocused: Bool

    private var userFits: [UserFit] {
        cachedUserFits.filter(\.isActiveClosetItem)
    }

    init(
        initialURL: String? = nil,
        initialHistoricalProduct: Product? = nil
    ) {
        self.initialURL = initialURL
        self.initialHistoricalProduct = initialHistoricalProduct
        _viewModel = StateObject(wrappedValue: ShoppingProductViewModel(initialURL: initialURL))
        _productURL = State(initialValue: initialURL ?? "")
        // A shared link starts compact, even before the first onAppear.
        let load = initialHistoricalProduct != nil || initialURL?.trimmedForCompareFlow.isEmpty == false
        _step = State(initialValue: load ? .loading : .start)
    }

    #if DEBUG
    /// Injects only the existing transport owner for mounted, offline tests.
    init(testingViewModel: ShoppingProductViewModel, initialURL: String) {
        self.initialURL = initialURL
        self.initialHistoricalProduct = nil
        _viewModel = StateObject(wrappedValue: testingViewModel)
        _productURL = State(initialValue: initialURL)
        _step = State(initialValue: initialURL.trimmedForCompareFlow.isEmpty ? .start : .loading)
    }

    var releaseSelectionStep: String { step.logName }
    var releaseSelectedClosetID: UUID? { selectedReferenceItemID }
    var releaseCandidateIDs: [UUID] { comparisonSummaryRows.map(\.id) }
    func releaseChooseCloset(_ id: UUID) -> Bool {
        guard let row = comparisonSummaryRows.first(where: { $0.id == id }) else { return false }
        openComparisonDetail(row)
        return true
    }
    #endif

    @ViewBuilder
    var body: some View {
        ZStack {
            if case .result(let history) = step {
                RecommendationResultView(
                    result: history,
                    onShowComparisonList: showCurrentComparisonCandidates,
                    onShowOtherClosetComparison: showCurrentComparisonCandidates,
                    onReselectClassification: nil,
                    onClearClassification: nil,
                    initialComparisonSizeID: previewSizeID ?? (shoppingDecision?.hold == true ? nil : liveSizeID)
                )
            } else {
                comparisonInputContent
            }
        }
        .presentationDetents([sheetDetent])
        .onAppear {
            #if DEBUG
            releaseSelectionProbe?.flow = self
            #endif
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .resultToOtherClothesSheet, event: "sheet_appeared", finished: true
            )
        }
        // This persistent root remains alive through the normal input → Result
        // switch. It therefore owns actual sheet dismissal, not disappearance
        // of the input subtree which is an expected successful transition.
        .onDisappear {
            finishConsent()
            invalidateForegroundComparison()
            invalidateForegroundLoad()
        }
        .onChange(of: authSession.authenticatedUserID) { _, _ in
            finishConsent()
            invalidateForegroundComparison()
            invalidateForegroundLoad()
            productEntryTraceID = nil
            productEntryStartedAt = nil
            selectedComparisonGroup = nil
            resetPersonalSize()
            serverReferenceSelectionPlan = nil
            preparedComparison = nil
            selectedReferenceItemID = nil
        }
    }

    private var comparisonInputContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                switch step {
                case .start:
                    startContent
                case .loading:
                    loadingContent
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height in
                            if height > 0 { loadingContentHeight = height }
                        }
                case .categoryConfirmation:
                    categoryConfirmationContent
                case .comparisonGroupSelection:
                    comparisonGroupSelectionContent
                case .missingReference:
                    missingReferenceContent
                case .comparisonSummary:
                    comparisonSummaryContent
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color(.systemBackground))
                case .closetSelection:
                    closetSelectionContent
                case .insufficientEvidence:
                    insufficientEvidenceContent
                case .result:
                    EmptyView()
                case .error:
                    errorContent
                }
            }
            .padding(.horizontal, step == .comparisonSummary ? 0 : 20)
            .padding(.top, step == .comparisonSummary ? 0 : 24)
            .padding(.bottom, 30)
        }
        .background(Color(.systemGroupedBackground))
        .hidesTopChromeOnScroll($isSheetHeaderVisible)
        .scrollDismissesKeyboard(.interactively)
        .onTapGesture {
            isURLFocused = false
        }
        .onAppear {
            guard !hasStartedInitialURL else { return }
            if let initialHistoricalProduct {
                hasStartedInitialURL = true
                startCompareTask(fromHistoricalProduct: initialHistoricalProduct)
                return
            }
            guard let initialURL,
                  !initialURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            hasStartedInitialURL = true
            startCompareTask(with: initialURL)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if step == .comparisonSummary || step == .missingReference,
               let plan = serverReferenceSelectionPlan, let product = currentProduct,
               product.id == plan.target.productID {
                FitMatchPurchaseActions(
                    shop: FitMatchProductURLOpeningAction.destination(for: product) == nil ? nil : { openPersonalProduct(product) },
                    purchase: { showProductCloset = true }
                )
                .disabled(isProcessingReferenceSelection)
            }
        }
        .onChange(of: userFits.count) { _, _ in
            guard step == .missingReference || step == .closetSelection else { return }
            rebuildPreparedComparison()
        }
        .sheet(isPresented: $isShowingTagScanner, onDismiss: {
            guard let url = scannedProductURL else { return }
            scannedProductURL = nil
            productURL = url.absoluteString
            startCompareTask(with: url.absoluteString)
        }) {
            TagScannerSheet { scannedProductURL = $0 }
        }
        .sheet(isPresented: $showManualCloset) {
            NavigationStack {
                AddClosetItemView(prefillCategory: viewModel.category, onSaved: { _ in
                    showManualCloset = false
                    if let product = currentProduct {
                        resetPersonalSize()
                        setStep(.loading)
                        proceedWithServerConfirmedCategory(product: product)
                    }
                })
            }
        }
        .sheet(isPresented: $showProductCloset) {
            if let product = makeProduct(insertBrandIfNeeded: false) {
                AddComparedProductToClosetSheet(
                    product: product, productDetailCategory: viewModel.detailCategory,
                    recommendedSize: step == .comparisonSummary ? purchaseBadge(for: product) : nil,
                    isParsedProductReadOnly: true,
                    serverRegistrationContext: viewModel.closetRegistrationServerContext,
                    startsAtRegistrationConfirmation: true, requiresExplicitSizeSelection: true,
                    isPurchaseRegistration: true, onShowCloset: openPurchasedCloset
                )
                .presentationDetents([.fraction(0.66), .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: $registrationRoute) { route in
            AddComparedProductToClosetSheet(
                product: route.product,
                productDetailCategory: route.productDetailCategory,
                recommendedSize: route.recommendedSize,
                preselectedCategory: route.preselectedCategory,
                preselectedClassification: route.preselectedClassification,
                isParsedProductReadOnly: true,
                startsAtRegistrationConfirmation: true,
                onSaved: { savedItem in
                    handleRegisteredClosetItem(savedItem, context: route.context)
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isShowingMeasurementGuide) {
            MeasurementMethodGuideSheet(
                missingKinds: insufficientEvidence?.missingKinds ?? [],
                category: viewModel.category
            )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .overlay(alignment: .top) {
            if let statusMessage {
                FitMatchSuccessToast(message: statusMessage)
                    .padding(.top, 18)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .sheet(isPresented: $isShowingManualProductEntry) {
            NavigationStack {
                ManualComparisonProductEntrySheet(viewModel: viewModel) {
                    isShowingManualProductEntry = false
                    isPreparingManualComparison = true
                    setStep(.loading)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        continueComparisonAfterProductInput()
                        isPreparingManualComparison = false
                    }
                }
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isShowingSizeTableRecovery) {
            NavigationStack {
                SizeTableRecoveryView(
                    viewModel: viewModel,
                    onCancel: {
                        usesLegacySizeFailureScreen = true
                    },
                    onComplete: {
                        isShowingSizeTableRecovery = false
                        isPreparingManualComparison = true
                        setStep(.loading)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            continueComparisonAfterProductInput()
                            isPreparingManualComparison = false
                        }
                    }
                )
                .onChange(of: viewModel.isSavingSizeRecovery) { _, saving in
                    guard saving else { return }
                    invalidateForegroundComparison()
                    selectedReferenceItemID = nil
                    serverReferenceSelectionPlan = nil
                    preparedComparison = nil
                }
            }
            .presentationDragIndicator(.visible)
        }
    }
}

#if DEBUG
/// Optional observer of mounted views; never owns or replaces selection state.
@MainActor
final class FitMatchReleaseSelectionProbe {
    #if targetEnvironment(simulator) && arch(x86_64)
    // SwiftUI can release this debug observer after the test host has closed.
    nonisolated deinit {}
    #endif
    var flow: CompareFlowSheet?
    var result: RecommendationResultView?
    var resultAppearances: [UUID] = []
    var resultDisappearances: [UUID] = []
}

extension EnvironmentValues {
    @Entry var fitMatchReleaseSelectionProbe: FitMatchReleaseSelectionProbe? = nil
}
#endif

private struct PreparedComparison {
    let product: Product
    let automaticMatchResult: AutomaticComparisonMatchResult
    let referenceSelectionPlan: ReferenceSelectionPlan
    let sourceCategoryHistoryMatches: [SourceCategoryHistoryMatch]
    let allSimilarClosetCandidates: [UserFit]
}

private extension CompareFlowSheet {
    func beginProductEntryTrace() -> UUID {
        let traceID = UUID()
        productEntryTraceID = traceID
        productEntryStartedAt = Date()
        return traceID
    }

    func startForegroundLoadTask(
        replacingCurrent: Bool = false,
        traceID: UUID? = nil,
        _ operation: @escaping @MainActor (UUID) async -> Void
    ) {
        guard replacingCurrent || loadTask == nil else { return }
        if replacingCurrent {
            invalidateForegroundLoad()
        }

        let requestID = traceID ?? UUID()
        activeLoadRequestID = requestID
        loadTask = Task { @MainActor in
            let trace = FitMatchRequestTrace.Context(
                id: requestID,
                origin: .productLoad
            )
            await FitMatchRequestTrace.$context.withValue(trace) {
                await operation(requestID)
                finishForegroundLoadTask(requestID)
            }
        }
    }

    func invalidateForegroundLoad() {
        activeLoadRequestID = nil
        loadTask?.cancel()
        loadTask = nil
        viewModel.cancelProductLoading()
    }

    func isCurrentForegroundLoad(_ requestID: UUID) -> Bool {
        !Task.isCancelled && activeLoadRequestID == requestID
    }

    func finishForegroundLoadTask(_ requestID: UUID) {
        guard activeLoadRequestID == requestID else { return }
        loadTask = nil
        activeLoadRequestID = nil
    }

    var startContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            sheetHeader(title: "어떤 옷을 보고 계세요?", subtitle: "사이즈표와 내 옷장의 실측을 비교해요.")

            directURLInputCard
            shoppingShortcutCard
        }
    }

    var loadingContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            sheetHeader(
                title: isPreparingManualComparison ? "비교를 준비하고 있어요" : "상품을 분석하고 있어요",
                subtitle: "잠시만 기다려 주세요."
            )

            FitMatchCard {
                VStack(alignment: .leading, spacing: 16) {
                    FitMatchLoadingRow(
                        title: "상품 정보 불러오는 중",
                        state: loadingState(for: .loadingProductInfo)
                    )
                    FitMatchLoadingRow(
                        title: isPreparingManualComparison ? "입력한 사이즈 확인 완료" : "사이즈표 확인 중",
                        state: loadingState(for: .loadingSizeChart)
                    )
                    FitMatchLoadingRow(
                        title: "내 옷과 비교 준비 중",
                        state: loadingState(for: .preparingComparison)
                    )
                }
            }
        }
    }

    func loadingState(for phase: ProductAnalysisPhase) -> FitMatchLoadingState {
        if isPreparingManualComparison {
            return phase == .preparingComparison ? .loading : .done
        }
        if viewModel.analysisPhase == phase {
            return .loading
        }
        return viewModel.analysisPhase.rawValue > phase.rawValue ? .done : .waiting
    }

    var comparisonGroupSelectionContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            sheetHeader(
                title: "비교할 그룹을 선택해 주세요",
                subtitle: "이 상품과 비교할 내 옷의 그룹을 선택해 주세요."
            )
            if let product = currentProduct { productCompactCard(product) }
            FitMatchCard {
                CompareSelectionMenu(
                    title: selectedComparisonGroup?.displayName ?? "비교할 그룹을 선택해 주세요"
                ) {
                    ForEach(FitMatchComparisonGroup.allCases) { group in
                        Button(group.displayName) {
                            selectedComparisonGroup = group
                        }
                    }
                }
            }
            PrimaryButton(title: "비교할 내 옷 보기", systemImage: "tshirt") {
                guard let selectedComparisonGroup else { return }
                invalidateForegroundComparison()
                serverReferenceSelectionPlan = nil
                preparedComparison = nil
                selectedReferenceItemID = nil
                viewModel.selectComparisonGroupForCurrentComparison(selectedComparisonGroup)
                continueComparisonAfterProductInput()
            }
            .disabled(selectedComparisonGroup == nil)
        }
    }

    @ViewBuilder
    private func sizeGuideHeader(close: @escaping () -> Void) -> some View {
        CollapsibleTopChrome(isVisible: isSheetHeaderVisible) {
            HStack {
                Button(action: resetCompareFlowToStart) { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("상품 입력으로 돌아가기")
                Spacer()
                Text("내 사이즈 찾기").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { close() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel("닫기")
            }
            .buttonStyle(.plain)
        }
        if let product = currentProduct {
            let color = step == .comparisonSummary ? personalResult?.color : nil
            FitMatchGuideProductHeader(product: product, color: color ?? product.checkedColorName,
                group: serverReferenceSelectionPlan?.targetComparisonGroupCode.flatMap {
                    FitMatchComparisonGroup(rawValue: $0)?.displayName
                })
        }
    }

    var missingReferenceContent: some View {
        let notice = missingReferencePresentation
        return VStack(alignment: .leading, spacing: 16) {
            sizeGuideHeader(close: dismissComparisonAfterMissingReference)
            VStack(alignment: .leading, spacing: 7) {
                Text(notice.title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if !notice.message.isEmpty {
                    Text(notice.message)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button { showManualCloset = true } label: {
                Label("내 옷장에 추가", systemImage: "plus")
                    .font(.subheadline.bold()).frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityHint("평소 입는 옷의 실측을 직접 입력해요")
            if let plan = serverReferenceSelectionPlan, let product = currentProduct,
               product.id == plan.target.productID {
                FitMatchSourceSizePreview(product: product)
                    .id(product.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground).padding(.horizontal, -20).padding(.vertical, -24))
    }

    var categoryConfirmationContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            if viewModel.reviewRecoveryContract != nil
                || viewModel.productAnalysisRecoveryAction == .confirmCategoryBeforeMeasurements {
                sheetHeader(
                    title: "비교 그룹을 확인할 수 없어요",
                    subtitle: "FitMatch는 상의·아우터·바지 등 상위 비교 그룹만 사용합니다. 세부 상품 종류를 선택해 비교를 진행하지 않아요."
                )
                if let product = currentProduct {
                    productCompactCard(product)
                }
                FitMatchCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Label(
                            "이 상품은 현재 비교 그룹만으로 안전하게 확인할 수 없어 비교를 진행할 수 없습니다.",
                            systemImage: "exclamationmark.shield"
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                        PrimaryButton(title: "확인") {
                            dismissComparisonAfterMissingReference()
                        }
                    }
                }
            } else {
                sheetHeader(
                    title: "실측 정보 확인",
                    subtitle: "비교할 수 있도록 실측 정보를 확인해 주세요."
                )

                if let product = currentProduct {
                    productCompactCard(product)
                }

                FitMatchCard {
                    Label(
                        statusMessage ?? "필요한 실측 정보를 입력하면 비교를 계속할 수 있어요.",
                        systemImage: "ruler"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    var closetSelectionContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            sheetHeader(
                title: "비교할 옷 선택",
                subtitle: "서버가 직접 선택 후보로 승인한 옷만 표시합니다."
            )

            if allSimilarClosetCandidates.isEmpty {
                FitMatchCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("현재 이 상품과 비교 가능한 내 옷이 없어요.")
                            .font(.headline.weight(.bold))
                        Text("같은 비교 그룹의 서버 승인 후보를 찾지 못했어요.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        PrimaryButton(title: "확인") {
                            dismissComparisonAfterMissingReference()
                        }
                    }
                }
            } else {
                referenceSelectionSituationCard

                if !recommendedReferenceCandidates.isEmpty {
                    recommendedCandidateSection
                }

                if showsAllReferenceCandidates || recommendedReferenceCandidates.isEmpty {
                    closetCandidateSection(title: "추가 비교 가능 옷", items: additionalDirectSelectionCandidates)
                    closetCandidateSection(
                        title: hasSleeveLengthExpansionCandidate ? "부분 비교 가능한 옷" : "같은 비교 그룹의 옷",
                        items: extendedSelectionCandidates
                    )
                }

                if !manualSelectionCandidates.isEmpty, !recommendedReferenceCandidates.isEmpty {
                    SecondaryButton(
                        title: showsAllReferenceCandidates ? "비교 범위 접기" : "비교 범위 넓히기",
                        systemImage: showsAllReferenceCandidates ? "chevron.up" : "list.bullet"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showsAllReferenceCandidates.toggle()
                        }
                    }
                }
            }
        }
    }

    var comparisonSummaryContent: some View {
        let rows = comparisonSummaryRows
        let candidates = guideItems(rows)
        return VStack(alignment: .leading, spacing: 16) {
            sizeGuideHeader(close: { dismiss() })
            if let personalResult, personalResult.ownerId == authSession.authenticatedUserID {
                let onNextAction: (PersonalSizePresentation.NextAction) -> Void = { action in
                    switch action {
                    case .addGarment: showManualCloset = true
                    case .checkMeasurements: break // Handled by PersonalSizeCard.
                    }
                }
                let generation = personalSessionGeneration
                let feedbackItem = unratedItem(for: personalResult)
                let image: (UUID) -> String? = { id in
                    guard let localID = serverReferenceSelectionPlan?.candidates.first(where: {
                        $0.closetItemID == id && $0.isSelectable
                    })?.clientItemID else { return nil }
                    return rows.first { $0.id == localID }?.item.imageURLStringForDisplay
                }
                let ordinary = PersonalSizeCard(snapshot: personalResult, purchaseStock: personalStock,
                    highlight: garmentHighlight,
                    priorFit: try? FitMatchPurchaseOutcome().priorFit(for: personalResult, owner: personalResult.ownerId),
                    onNextAction: onNextAction, imageURL: image,
                    onRate: feedbackItem == nil ? nil : { showsPersonalFeedback = true })
                Group {
                    if let decision = shoppingDecision, decision.belongs(to: personalResult) {
                        let stock = personalStock?.status(for: personalResult, at: .now, advice: decision.pick?.id) ?? .unknown
                        let alternate = !decision.hold && stock == .soldOut ? decision.pick.flatMap {
                            PersonalSizeStock.alternative($0, in: personalResult,
                                runtime: serverReferenceSelectionPlan?.target.runtime.vnext, at: .now)
                        } : nil
                        if let fitGuide, fitGuide.snapshot.requestId == personalResult.requestId,
                           fitGuide.choice.id == liveSizeID {
                            FitMatchSizeGuideView(
                                guide: fitGuide, kind: guideKind(fitGuide, items: candidates),
                                shop: currentProduct?.sourceDisplayName ?? "상품", items: candidates,
                                stock: { stockStatus($0, result: personalResult) }, alternate: alternate,
                                priorFit: try? FitMatchPurchaseOutcome().priorFit(for: personalResult, owner: personalResult.ownerId),
                                previewID: $previewSizeID,
                                processingID: isProcessingReferenceSelection ? selectedReferenceItemID : nil,
                                select: { id in
                                    guard let item = candidates[id], let row = rows.first(where: { $0.id == item.id })
                                    else { return }
                                    openComparisonDetail(row)
                                },
                                rate: feedbackItem == nil ? nil : { showsPersonalFeedback = true },
                                originalSize: { id in currentProduct.flatMap { displaySize(id, in: $0, result: personalResult) } }
                            )
                        } else if personalResult.selection != nil && !decision.plan.usedFeedback {
                            ordinary
                            if let alternate { Text(alternate).font(.subheadline) }
                        } else {
                            FitMatchShoppingCard(decision: decision, stock: stock, alternative: alternate,
                                image: image, add: { showManualCloset = true }) { answer in
                                guard isCurrentPersonalRequest(personalResult.requestId, owner: personalResult.ownerId,
                                                               generation: generation), step == .comparisonSummary,
                                      serverReferenceSelectionPlan?.targetVariantID == personalResult.variantId,
                                      var current = shoppingDecision, !current.answered else { return }
                                current.answer(answer, for: personalResult)
                                guard current.answered, let chosen = current.pick else { return }
                                applyDecision(current, for: personalResult)
                                personalStock = PersonalSizeStock.confirmed(for: personalResult,
                                    runtime: serverReferenceSelectionPlan?.target.runtime.vnext, advice: chosen.id)
                                #if FITMATCH_QA
                                FitMatchAIDiagnostics.shared.recordShopping(current.trace, for: personalResult)
                                #endif
                            }
                        }
                    } else {
                        ordinary
                    }
                }
                    .sheet(isPresented: $showsPersonalFeedback) {
                        if let item = feedbackItem, let serverID = personalResult.usedIds.first {
                            NavigationStack {
                                FitMatchClosetWearFeedbackEditor(item: item, expectedClosetID: serverID, showCancel: true) {
                                    showsPersonalFeedback = false
                                    guard isCurrentPersonalRequest(personalResult.requestId, owner: personalResult.ownerId,
                                                                   generation: generation),
                                          step == .comparisonSummary, let product = currentProduct else { return }
                                    resetPersonalSize()
                                    setStep(.loading)
                                    proceedWithServerConfirmedCategory(product: product)
                                }
                            }
                        }
                    }
                    .task(id: liveSizeID) {
                        await trackPersonalStock(personalResult, generation: generation)
                    }
                    .task(id: personalResult.requestId) {
                        guard let owner = authSession.authenticatedUserID, personalResult.ownerId == owner,
                              personalRequestID == personalResult.requestId else { return }
                        if shoppingDecision?.hold != true, liveSizeID == personalResult.selectedSizeId {
                            try? FitMatchPurchaseOutcome().record(personalResult, owner: owner)
                        }
                        if let decision = shoppingDecision, decision.belongs(to: personalResult) {
                            recordShopping(decision, for: personalResult)
                        }
                    }
            } else if personalFailed {
                FitMatchCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("개인화 추천을 불러오지 못했어요.").font(.headline)
                        Button("추천 다시 시도") { personalFailed = false }
                    }
                }
            } else {
                ProgressView("내 옷의 실측을 비교하고 있어요")
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .task(id: personalRequestID) { await loadPersonalSize() }
                    .alert("OpenAI로 사이즈를 추천받을까요?", isPresented: $showSizeConsent) {
                        Button("동의하고 AI 추천 켜기") { finishConsent(true) }
                        Button("실측만 보기", role: .cancel) { finishConsent(false) }
                    } message: {
                        #if FITMATCH_QA
                        Text(FitMatchSizeAIConsent.disclosure + " 선택은 이 기기에 저장되며 My의 개인정보처리방침 화면에서 바꿀 수 있어요.")
                        #endif
                    }
            }
            let visibleIDs = Set((fitGuide?.choice.items ?? []).compactMap { candidates[$0.id]?.id })
            let remaining = rows.filter { !visibleIDs.contains($0.id) }
            if !remaining.isEmpty, personalResult != nil || personalFailed {
                if visibleIDs.isEmpty {
                    candidateRows(remaining)
                } else {
                    DisclosureGroup("다른 옷 \(remaining.count)벌") {
                        candidateRows(remaining)
                    }
                    .font(.subheadline.bold()).tint(.primary)
                    .accessibilityIdentifier("fitGuide.others")
                }
            } else if rows.isEmpty && showEmptyManualAction && personalFailed {
                PrimaryButton(title: "내 옷 실측 직접 입력") { showManualCloset = true }
            }
        }
        .onAppear {
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .resultToCandidates, event: "candidates_appeared", finished: true
            )
        }
    }

    private func candidateRows(_ rows: [ClosetComparisonSummaryRow]) -> some View {
        ForEach(rows) { row in
            Button { openComparisonDetail(row) } label: {
                ClosetComparisonSummaryCard(
                    item: row.item, summary: row.summary,
                    isProcessing: isProcessingReferenceSelection && selectedReferenceItemID == row.id
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fitGuide.candidate.\(row.id)")
            .disabled(isProcessingReferenceSelection)
        }
    }

    private func guideItems(_ rows: [ClosetComparisonSummaryRow]) -> [UUID: UserFit] {
        let locals = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.item) })
        var result: [UUID: UserFit] = [:]
        for candidate in serverReferenceSelectionPlan?.candidates ?? [] where candidate.isSelectable {
            result[candidate.closetItemID] = locals[candidate.clientItemID]
        }
        return result
    }

    private func guideKind(_ guide: FitMatchSizeGuide, items: [UUID: UserFit]) -> String {
        let detail = viewModel.detailCategory
        if detail != .other, guide.choice.items.allSatisfy({ items[$0.id]?.detailCategory == detail }) {
            switch detail {
            case .longSleeve, .shortSleeve, .threeQuarterSleeve: return "티셔츠"
            default: return detail.rawValue
            }
        }
        return FitMatchComparisonGroup(rawValue: guide.snapshot.groupCode)?.displayName ?? "옷"
    }

    private func stockStatus(_ id: UUID, result: PersonalSizeSnapshot) -> FitMatchDiscovery.Stock {
        let stock = id == liveSizeID ? personalStock :
            PersonalSizeStock.confirmed(for: result, runtime: serverReferenceSelectionPlan?.target.runtime.vnext, advice: id)
        return stock?.status(for: result, at: .now, advice: id) ?? .unknown
    }

    private func displaySize(_ id: UUID, in product: Product, result: PersonalSizeSnapshot) -> ProductSize? {
        let identities = viewModel.closetRegistrationIdentitiesByDisplaySizeID
        let expected = FitMatchClosetRegistrationServerIdentity(productID: result.productId,
            productVariantID: result.variantId, productSizeID: id)
        let matches = product.sizes.filter { identities[$0.id] == expected }
        return matches.count == 1 ? matches.first : nil
    }

    private func purchaseBadge(for product: Product) -> ProductSize? {
        guard let guide = fitGuide, guide.recommends,
              guide.snapshot.ownerId == authSession.authenticatedUserID,
              guide.snapshot.requestId == personalRequestID,
              ![FitMatchDiscovery.Stock.soldOut, .stopped].contains(stockStatus(guide.choice.id, result: guide.snapshot))
        else { return nil }
        return displaySize(guide.choice.id, in: product, result: guide.snapshot)
    }

    private func rememberGuide(_ snapshot: PersonalSizeSnapshot) {
        guard snapshot.ownerId == authSession.authenticatedUserID, snapshot.requestId == personalRequestID,
              let plan = serverReferenceSelectionPlan, plan.targetVariantID == snapshot.variantId else { return }
        if !snapshot.status.offersSize, fitGuide?.snapshot.requestId == snapshot.requestId,
           fitGuide?.choice.id == liveSizeID {
            FitMatchRecentSizeGuide.shared.recordSessionResult(snapshot, owner: snapshot.ownerId)
        }
        if let fitGuide, fitGuide.isAI, fitGuide.snapshot.requestId == snapshot.requestId {
            FitMatchRecentSizeGuide.shared.recordVerdict(fitGuide, owner: snapshot.ownerId)
        }
        guard let url = URL(string: viewModel.productCanonicalURLString ?? viewModel.productURL) else { return }
        let guide = shoppingDecision?.answered == true ? nil : fitGuide
        let kind = guide.map { guideKind($0, items: guideItems(comparisonSummaryRows)) } ?? "옷"
        FitMatchRecentSizeGuide.shared.update(for: url, owner: snapshot.ownerId, closet: userFits,
            guide: guide, kind: kind, singleVariant: plan.target.runtime.vnext?.variants.count == 1,
            variantKey: plan.target.runtime.vnext?.variants.first { $0.id == snapshot.variantId }?.sourceVariantKey,
            stock: liveSizeID.map { stockStatus($0, result: snapshot) } ?? .unknown)
    }

    private var showEmptyManualAction: Bool {
        personalResult == nil
    }

    var hasPersonalOptions: Bool {
        guard let personalResult else { return false }
        return personalResult.ownerId == authSession.authenticatedUserID
            && PersonalSizePresentation(snapshot: personalResult).selection != nil
    }

    private var liveSizeID: UUID? {
        if let personalResult, let shoppingDecision, shoppingDecision.belongs(to: personalResult) {
            return shoppingDecision.pick?.id
        }
        return personalResult?.selectedSizeId
    }

    private var personalSessionGeneration: UUID? {
        #if FITMATCH_QA
        FitMatchAIDiagnostics.shared.generation
        #else
        nil
        #endif
    }

    private func isCurrentPersonalRequest(_ request: UUID, owner: UUID, generation: UUID?) -> Bool {
        !Task.isCancelled && personalRequestID == request &&
            authSession.authenticatedUserID == owner && personalSessionGeneration == generation
    }

    private func trackPersonalStock(_ snapshot: PersonalSizeSnapshot, generation: UUID?) async {
        let size = liveSizeID
        func isCurrent() -> Bool {
            size == liveSizeID && isCurrentPersonalRequest(snapshot.requestId, owner: snapshot.ownerId, generation: generation)
                && personalResult?.requestId == snapshot.requestId && step == .comparisonSummary
                && serverReferenceSelectionPlan?.targetVariantID == snapshot.variantId
        }
        guard isCurrent(), let currentSize = size else { return }
        if (personalStock?.status(for: snapshot, at: .now, advice: currentSize) ?? .unknown) == .unknown {
            let quote = await PersonalSizeStock.musinsa(for: snapshot, runtime: serverReferenceSelectionPlan?.target.runtime.vnext, advice: currentSize) {
                await FitMatchDiscoveryCatalog.musinsaInventory(for: $0)
            }
            guard isCurrent() else { return }
            personalStock = quote
            rememberGuide(snapshot)
        }
        // Expire the live notice even when the user keeps this sheet open.
        guard let expires = personalStock?.expires else { return }
        try? await Task.sleep(for: .seconds(max(0, expires.timeIntervalSinceNow)))
        if isCurrent(), personalStock?.expires == expires { personalStock = nil }
    }

    private func finishConsent(_ approved: Bool? = nil) {
        if let approved { consentReply?.yield(approved) }
        consentReply?.finish()
        consentReply = nil
        showSizeConsent = false
    }

    private func requestConsent() async -> Bool? {
        finishConsent()
        let (replies, reply) = AsyncStream<Bool>.makeStream()
        consentReply = reply
        showSizeConsent = true
        for await approved in replies { return approved }
        return nil
    }

    private func applyDecision(_ decision: FitMatchShoppingDecision, for snapshot: PersonalSizeSnapshot) {
        shoppingDecision = decision
        #if FITMATCH_QA
        if let event = decision.sizeEvent {
            FitMatchAIDiagnostics.shared.recordSizeEvent(event, for: snapshot)
        }
        #endif
        fitGuide = FitMatchSizeGuide(snapshot, decision: decision)
        if !decision.plan.usedFeedback, let choice = decision.pick, snapshot.selectedSizeId == choice.id,
           let code = choice.focus, decision.origin != .rules {
            garmentHighlight = snapshot.briefing(focus: [code])
        }
    }

    private func recordShopping(_ decision: FitMatchShoppingDecision, for snapshot: PersonalSizeSnapshot) {
        #if FITMATCH_QA
        let diagnostics = FitMatchAIDiagnostics.shared
        diagnostics.recordShopping(decision.trace, for: snapshot)
        if let event = decision.event, let axis = decision.pick?.selectedAxis,
           snapshot.selection == nil || decision.plan.usedFeedback || garmentHighlight != nil {
            diagnostics.applied(event, message: "상품 분석 반영 · " + axis.title)
        }
        #endif
    }

    func loadPersonalSize() async {
        guard let plan = serverReferenceSelectionPlan, let user = authSession.authenticatedUserID else {
            personalFailed = true
            return
        }
        let request = personalRequestID
        let generation = personalSessionGeneration
        #if FITMATCH_QA
        FitMatchAIDiagnostics.shared.beginSize(group: plan.target.runtime.vnext?.comparisonGroup,
            requested: viewModel.requestedComparisonGroupCode, path: currentProduct?.sourceCategoryPath, for: user)
        #endif
        do {
            let result = try await PersonalSizeService.recommend(
                plan: plan, requestedGroup: viewModel.requestedComparisonGroupCode, request: request, owner: user
            )
            guard isCurrentPersonalRequest(request, owner: user, generation: generation),
                  result.requestId == request, result.ownerId == user, step == .comparisonSummary else { return }
            #if FITMATCH_QA
            let diagnostics = FitMatchAIDiagnostics.shared
            diagnostics.recordSize(result, for: user)
            #endif
            if result.status.offersSize {
                NotificationCenter.default.post(name: .fitMatchPersonalSizeHistoryDidChange, object: user)
            }
            if let proposal = FitMatchSizeAdvice.plan(result, owner: user) {
                var decision = FitMatchShoppingDecision(plan: proposal)
                #if FITMATCH_QA
                let candidates = FitMatchShoppingDecision.candidates(proposal) { id in
                    let quote = PersonalSizeStock.confirmed(for: result, runtime: plan.target.runtime.vnext, advice: id)
                    return quote?.status(for: result, at: .now, advice: id) ?? .unknown
                }
                if let candidates, FitMatchAIDiagnostics.available {
                    let storedChoice = FitMatchSizeAIConsent.choice(for: user)
                    let consent: Bool?
                    if let storedChoice {
                        consent = storedChoice
                    } else {
                        consent = await requestConsent()
                    }
                    guard isCurrentPersonalRequest(request, owner: user, generation: generation),
                          serverReferenceSelectionPlan?.targetVariantID == result.variantId,
                          step == .comparisonSummary, !Task.isCancelled else { return }
                    if let consent, storedChoice == nil {
                        FitMatchSizeAIConsent.save(consent, for: user)
                    }
                    if consent == true {
                        decision = await FitMatchShoppingDecision.evaluate(candidates, consent: true)
                    }
                    guard isCurrentPersonalRequest(request, owner: user, generation: generation),
                          serverReferenceSelectionPlan?.targetVariantID == result.variantId,
                          step == .comparisonSummary, !Task.isCancelled else { return }
                }
                #endif
                applyDecision(decision, for: result)
            }
            personalStock = PersonalSizeStock.confirmed(for: result, runtime: plan.target.runtime.vnext,
                                                       advice: shoppingDecision?.pick?.id)
            personalResult = result
            rememberGuide(result)
            if PersonalSizePresentation(snapshot: result).selection != nil {
                FitMatchDiscoveryRecentStore.shared.recordCompletion(viewModel, owner: user)
            }
        } catch {
            guard isCurrentPersonalRequest(request, owner: user, generation: generation),
                  step == .comparisonSummary else { return }
            personalFailed = true
            #if FITMATCH_QA
            FitMatchAIDiagnostics.shared.recordSize(nil, for: user)
            #endif
        }
    }

    private func unratedItem(for snapshot: PersonalSizeSnapshot) -> UserFit? {
        guard snapshot.status == .unratedSingle || snapshot.singleReference != nil,
              snapshot.ownerId == authSession.authenticatedUserID, snapshot.requestId == personalRequestID,
              snapshot.usedIds.count == 1, let id = snapshot.usedIds.first,
              let candidates = serverReferenceSelectionPlan?.candidates.filter({ $0.closetItemID == id && $0.isSelectable }),
              candidates.count == 1, let candidate = candidates.first else { return nil }
        return userFits.first { $0.id == candidate.clientItemID }
    }

    func resetPersonalSize() {
        personalRequestID = UUID()
        showsPersonalFeedback = false
        finishConsent()
        garmentHighlight = nil
        shoppingDecision = nil
        personalResult = nil
        personalStock = nil
        personalFailed = false
        fitGuide = nil
        previewSizeID = nil
        showManualCloset = false
        showProductCloset = false
    }

    func openPersonalProduct(_ product: Product) {
        guard let destination = FitMatchProductURLOpeningAction.destination(for: product) else { return }
        if let value = personalResult, let owner = authSession.authenticatedUserID,
           value.requestId == personalRequestID, shoppingDecision?.hold != true, liveSizeID == value.selectedSizeId {
            try? FitMatchPurchaseOutcome().record(value, owner: owner, tapped: true)
        }
        switch destination {
        case .musinsaApp(let appURL, let fallback):
            openURL(appURL) { if !$0 { openURL(fallback) } }
        case .web(let url): openURL(url)
        }
    }

    var referenceSelectionSituationCard: some View {
        FitMatchCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hand.tap.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 7) {
                    Text("비교할 내 옷을 선택해 주세요")
                        .font(.headline.weight(.bold))
                    Text("서버가 이번 상품과 비교 가능하다고 승인한 내 옷입니다.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    var recommendedCandidateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            CompareSheetSectionTitle(
                title: "비교할 내 옷",
                subtitle: "서버가 반환한 비교 후보 순서입니다."
            )
            ForEach(recommendedReferenceCandidates) { candidate in
                Button {
                    guard !isProcessingReferenceSelection else { return }
                    selectedReferenceItemID = candidate.id
                    startForegroundComparisonTask(locksReferenceSelection: true) { requestID, userID in
                        await calculateAndSaveTemporaryRecommendation(
                            selectedReferenceItem: candidate.userFit,
                            requestID: requestID,
                            userID: userID
                        )
                    }
                } label: {
                    ClosetReferenceChoiceCard(
                        item: candidate.userFit,
                        compatibilityNote: candidate.selectionReason,
                        recommendationBadge: recommendedCandidateBadge(candidate)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isProcessingReferenceSelection)
            }
        }
    }

    @ViewBuilder
    func closetCandidateSection(title: String, items: [UserFit]) -> some View {
        if !items.isEmpty {
            LazyVStack(alignment: .leading, spacing: 12) {
                CompareSheetSectionTitle(title: title)
                ForEach(items) { item in
                    Button {
                    guard !isProcessingReferenceSelection else { return }
                    selectedReferenceItemID = item.id
                    startForegroundComparisonTask(locksReferenceSelection: true) { requestID, userID in
                        await calculateAndSaveTemporaryRecommendation(
                            selectedReferenceItem: item,
                            requestID: requestID,
                            userID: userID
                        )
                    }
                    } label: {
                        ClosetReferenceChoiceCard(
                            item: item,
                            compatibilityNote: currentProduct.flatMap {
                                RecommendationService().manualCandidateNote(
                                    product: $0,
                                    productDetailCategory: viewModel.detailCategory,
                                    item: item
                                )
                            },
                            recommendationBadge: nil
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isProcessingReferenceSelection)
                }
            }
        }
    }

    @ViewBuilder
    var errorContent: some View {
        if SizeTableRecoveryFeature.isEnabled,
           isAutomaticMusinsaSizeFailure,
           !usesLegacySizeFailureScreen {
            sizeTableRecoveryEntryContent
        } else {
            legacyErrorContent
        }
    }

    var sizeTableRecoveryEntryContent: some View {
        VStack(spacing: 20) {
            Image(systemName: "tablecells.badge.ellipsis")
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                Text("사이즈표를 자동으로 확인하지 못했어요")
                    .font(.title2.weight(.black))
                Text("판매 페이지에 사이즈표가 있지만 제공 형식이나 이미지 구성 때문에 자동으로 읽지 못했어요. 사이즈표를 추가하면 바로 비교할 수 있어요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            failedProductCard

            PrimaryButton(
                title: recoveryPrimaryButtonTitle,
                systemImage: recoveryPrimaryButtonSystemImage
            ) {
                isShowingSizeTableRecovery = true
            }

            Button("기존 화면으로 돌아가기") {
                usesLegacySizeFailureScreen = true
            }
            .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }

    var failedProductCard: some View {
        FitMatchCard {
            HStack(alignment: .top, spacing: 14) {
                ProductThumbnailView(
                    imageURLString: viewModel.productImageURLString,
                    category: viewModel.category,
                    width: 82,
                    height: 98,
                    cornerRadius: 16
                )
                VStack(alignment: .leading, spacing: 7) {
                    Text(viewModel.brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "브랜드 미상" : viewModel.brand)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(viewModel.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "상품명 미상" : viewModel.productName)
                        .font(.headline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(currentSourceCategoryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    var recoveryPrimaryButtonTitle: String {
        switch viewModel.sizeTableRecoveryContext?.failure {
        case .imageCandidatesAvailable: "사이즈표 이미지 선택"
        case .incompleteOCR: "인식 결과 확인"
        case .noImageCandidates, .none: "사진에서 불러오기"
        }
    }

    var recoveryPrimaryButtonSystemImage: String {
        switch viewModel.sizeTableRecoveryContext?.failure {
        case .imageCandidatesAvailable: "photo.on.rectangle.angled"
        case .incompleteOCR: "tablecells"
        case .noImageCandidates, .none: "photo.badge.plus"
        }
    }

    var legacyErrorContent: some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                if isUnsupportedTopBottomSet {
                    Text(MusinsaParser.unsupportedTopBottomSetNotice)
                        .font(.title2.weight(.black))
                        .multilineTextAlignment(.center)
                } else {
                    Text(errorScreenTitle)
                        .font(.title2.weight(.black))
                    Text(isAutomaticMusinsaSizeFailure
                         ? "판매 페이지에 사이즈표가 있지만 제공 형식이나 이미지 구성 때문에 자동으로 읽지 못했어요. 사이즈표를 확인한 뒤 직접 입력해 주세요."
                         : (errorMessage ?? "URL을 다시 확인해 주세요."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }

            if isAutomaticMusinsaSizeFailure {
                FitMatchCard {
                    HStack(alignment: .top, spacing: 14) {
                        ProductThumbnailView(
                            imageURLString: viewModel.productImageURLString,
                            category: viewModel.category,
                            width: 82,
                            height: 98,
                            cornerRadius: 16
                        )

                        VStack(alignment: .leading, spacing: 7) {
                            Text(viewModel.brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "브랜드 미상" : viewModel.brand)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(viewModel.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "상품명 미상" : viewModel.productName)
                                .font(.headline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(currentSourceCategoryText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            PrimaryButton(
                title: isAutomaticMusinsaSizeFailure
                    ? "상품 사이즈 직접 입력"
                    : (canRetryCurrentProductURL ? "다시 시도" : "다시 입력하기"),
                systemImage: isAutomaticMusinsaSizeFailure ? "square.and.pencil" : "arrow.clockwise"
            ) {
                if isAutomaticMusinsaSizeFailure {
                    isShowingManualProductEntry = true
                } else if canRetryCurrentProductURL {
                    startCompareTask(with: productURL)
                } else {
                    resetCompareFlowToStart()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }

    var canRetryCurrentProductURL: Bool {
        FitMatchProductLinkInput.validate(productURL).canStartLoad
    }

    var errorScreenTitle: String {
        if let title = viewModel.serverAuthorityState.productLoadFailureTitle {
            return title
        }
        if isAutomaticMusinsaSizeFailure {
            return "상품 정보를 불러왔어요."
        }
        if viewModel.hasServerConfirmedAuthority {
            return "비교를 시작하지 못했어요."
        }
        return "상품 정보를 불러오지 못했어요."
    }

    var isAutomaticMusinsaSizeFailure: Bool {
        productURL.lowercased().contains("musinsa")
            && errorMessage == MusinsaParser.automaticSizeFailureNotice
    }

    var isUnsupportedTopBottomSet: Bool {
        errorMessage == MusinsaParser.unsupportedTopBottomSetNotice
    }

    @ViewBuilder
    var insufficientEvidenceContent: some View {
        if let evidence = insufficientEvidence {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 12) {
                    Text("추천 결과 아님")
                        .font(.caption.weight(.black))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                        .foregroundStyle(.orange)

                    Image(systemName: "ruler")
                        .font(.system(size: 40, weight: .semibold))
                        .frame(width: 82, height: 82)
                        .background(Color(.secondarySystemGroupedBackground), in: Circle())

                    Text("추천하기에 실측 정보가 부족해요")
                        .font(.title2.weight(.black))
                        .multilineTextAlignment(.center)

                    Text(insufficientEvidenceRequirementText(evidence.comparisonResult))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)

                FitMatchCard {
                    VStack(alignment: .leading, spacing: 14) {
                        CompareSheetSectionTitle(
                            title: "확인된 비교 근거",
                            subtitle: "현재 정보만으로는 사이즈를 추천하지 않아요."
                        )

                        Text("선택한 내 옷 · \(evidence.referenceItem.displayName) / \(evidence.referenceItem.sizeName)")
                            .font(.subheadline.weight(.semibold))

                        if evidence.comparedKinds.isEmpty {
                            Text("같은 측정 기준으로 비교할 수 있는 실측 항목이 없어요.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(evidence.comparedKinds.map(\.title).joined(separator: " · "))
                                .font(.subheadline.weight(.bold))
                        }

                        ForEach(evidence.comparisonResult.exclusions, id: \.kind) { exclusion in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(exclusion.kind.title) · 비교 제외")
                                    .font(.subheadline.weight(.semibold))
                                Text(exclusion.reason.userMessage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let detail = exclusion.definitionDetail {
                                    Text(detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if isShowingReferenceComparison {
                    referenceOnlyComparisonCard(evidence)
                }

                VStack(spacing: 11) {
                    PrimaryButton(title: "측정 방법 보기", systemImage: "ruler") {
                        isShowingMeasurementGuide = true
                    }

                    SecondaryButton(
                        title: isShowingReferenceComparison ? "참고용 비교 접기" : "참고용 비교 보기",
                        systemImage: "eye"
                    ) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            isShowingReferenceComparison.toggle()
                        }
                    }

                    SecondaryButton(title: "다른 옷으로 비교", systemImage: "tshirt") {
                        selectedReferenceItemID = nil
                        setStep(.closetSelection)
                    }
                }

            }
        }
    }

    func referenceOnlyComparisonCard(_ evidence: InsufficientComparisonEvidence) -> some View {
        FitMatchCard {
            VStack(alignment: .leading, spacing: 14) {
                CompareSheetSectionTitle(
                    title: "참고용 비교",
                    subtitle: "현재 정보에서 가장 많은 실측을 비교할 수 있었던 사이즈는 \(evidence.productSize.name.displaySizeName)이에요. 추천 사이즈는 아니며 참고용으로만 확인해 주세요."
                )

                if evidence.comparisonResult.comparedItems.isEmpty {
                    Text("수치로 참고할 수 있는 항목이 없습니다.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(evidence.comparisonResult.comparedItems, id: \.kind) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.kind.title)
                                    .font(.subheadline.weight(.semibold))
                                Text("상품 \(item.productValue.cmText) · 내 옷 \(item.referenceValue.cmText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.signedDifference.signedCmText)
                                .font(.subheadline.weight(.black))
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    func insufficientEvidenceRequirementText(_ result: MeasurementComparisonResult) -> String {
        var text = "비교 가능한 실측은 \(result.comparedItems.count)개이며, 사이즈를 추천하려면 최소 \(result.minimumComparableCount)개가 필요해요."
        if result.minimumRequiredKindCount > 1 {
            let requiredNames = result.requiredKinds.map(\.title).joined(separator: "·")
            text += " 이 중 \(requiredNames)에서 \(result.minimumRequiredKindCount)개 이상 비교할 수 있어야 해요."
        }
        if !result.requiredAllKinds.isEmpty {
            let requiredNames = result.requiredAllKinds.map(\.title).joined(separator: "·")
            text += " \(requiredNames)은 꼭 필요한 비교 항목이에요."
        }
        return text
    }
}

private extension CompareFlowSheet {
    var directURLInputCard: some View {
        FitMatchCard {
            VStack(alignment: .leading, spacing: 16) {
                CompareSheetSectionTitle(
                    title: "상품 링크",
                    subtitle: "자라, 무신사, 유니클로, 에잇세컨즈, 안다르, 탑텐 상품 링크를 지원해요."
                )

                HStack(spacing: 10) {
                    TextField("상품 URL을 붙여넣어 주세요", text: $productURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.URL)
                        .submitLabel(.search)
                        .focused($isURLFocused)
                        .onSubmit {
                            isURLFocused = false
                            startCompareTask(with: productURL)
                        }

                    Button {
                        productURL = UIPasteboard.general.string ?? ""
                    } label: {
                        Text("붙여넣기")
                            .fitMatchActionText()
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Color.black, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .fitMatchInlineAction()
                }
                .padding(.horizontal, 14)
                .frame(height: 50)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color(.separator).opacity(0.12), lineWidth: 0.5)
                }

                SecondaryButton(title: "태그 스캔", systemImage: "qrcode.viewfinder") {
                    isURLFocused = false
                    scannedProductURL = nil
                    isShowingTagScanner = true
                }
                .accessibilityIdentifier("compare.scanTag")
                .disabled(viewModel.isLoadingProductInfo)

                PrimaryButton(title: "내 사이즈 찾기", systemImage: "ruler") {
                    isURLFocused = false
                    startCompareTask(with: productURL)
                }
                .disabled(productURL.trimmedForCompareFlow.isEmpty || viewModel.isLoadingProductInfo)
            }
        }
    }

    var shoppingShortcutCard: some View {
        FitMatchCard {
            VStack(alignment: .leading, spacing: 16) {
                CompareSheetSectionTitle(title: "쇼핑몰 바로가기")

                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ShoppingShortcutButton(title: "무신사", status: "상품추가", isEnabled: true) {
                            openMusinsa()
                        }
                        .accessibilityIdentifier("compare.shop.musinsa")

                        ShoppingShortcutButton(title: "유니클로", status: "상품추가", isEnabled: true) {
                            openUniqlo()
                        }
                        .accessibilityIdentifier("compare.shop.uniqlo")

                        ShoppingShortcutButton(
                            title: "ZARA",
                            status: "상품추가",
                            isEnabled: ZARAIntegrationAvailability.isEnabled
                        ) {
                            openZara()
                        }
                        .accessibilityIdentifier("compare.shop.zara")

                        ShoppingShortcutButton(title: "에잇세컨즈", status: "상품추가", isEnabled: true) {
                            if let url = URL(string: "https://www.ssfshop.com/8seconds/main?brandShopNo=BDMA07A01&brndShopId=8SBSS") {
                                openURL(url)
                            }
                        }
                        .accessibilityIdentifier("compare.shop.eightseconds")

                        ShoppingShortcutButton(title: "안다르", status: "상품추가", isEnabled: true) {
                            if let url = URL(string: "https://andar.co.kr/") {
                                openURL(url)
                            }
                        }
                        .accessibilityIdentifier("compare.shop.andar")

                        ShoppingShortcutButton(title: "탑텐", status: "상품추가", isEnabled: true) {
                            if let url = URL(string: "https://topten10.goodwearmall.com/") {
                                openURL(url)
                            }
                        }
                        .accessibilityIdentifier("compare.shop.topten")
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .accessibilityIdentifier("compare.shop.shortcuts")
            }
        }
    }

    func productCompactCard(_ product: Product) -> some View {
        FitMatchCard {
            productCompactRow(product: product)
        }
    }

    func productCompactRow(product: Product) -> some View {
        HStack(alignment: .top, spacing: 13) {
            ProductThumbnailView(
                imageURLString: product.imageURLStringForDisplay,
                category: product.category,
                width: 72,
                height: 88,
                cornerRadius: 16
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(product.brand?.name ?? "브랜드 미상")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(product.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(2)
                Text("출처: \(product.sourceDisplayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(productCompactCategoryText(for: product))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func sheetHeader(title: String, subtitle: String) -> some View {
        CollapsibleTopChrome(isVisible: isSheetHeaderVisible) {
            VStack(alignment: .leading, spacing: 9) {
                Text(title)
                    .font(.title2.weight(.black))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
    }
}

private extension CompareFlowSheet {
    var currentProduct: Product? {
        preparedComparison?.product ?? makeProduct(insertBrandIfNeeded: false)
    }

    var automaticMatchResult: AutomaticComparisonMatchResult? {
        preparedComparison?.automaticMatchResult
    }

    var referenceSelectionPlan: ReferenceSelectionPlan? {
        preparedComparison?.referenceSelectionPlan
    }

    func productCompactCategoryText(for product: Product) -> String {
        if let sourceCategoryText = strictSourceCategoryText(for: product) {
            return "쇼핑몰 카테고리: \(sourceCategoryText)"
        }

        return "쇼핑몰 카테고리: 카테고리 정보 없음"
    }

    func strictSourceCategoryText(for product: Product) -> String? {
        if let sourceCategoryPath = product.sourceCategoryPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sourceCategoryPath.isEmpty {
            return sourceCategoryPath
        }

        return nil
    }

    var sourceCategoryHistoryMatches: [SourceCategoryHistoryMatch] {
        preparedComparison?.sourceCategoryHistoryMatches ?? []
    }

    var currentSourceCategoryText: String {
        guard let product = currentProduct else { return "카테고리 정보 없음" }
        return strictSourceCategoryText(for: product) ?? "카테고리 정보 없음"
    }

    var allSimilarClosetCandidates: [UserFit] {
        preparedComparison?.allSimilarClosetCandidates ?? []
    }

    var recommendedReferenceCandidates: [FitMatchCandidate] {
        referenceSelectionPlan?.recommendedCandidates ?? []
    }

    var incomingComparisonProfile: ComparisonProfile? {
        guard let currentProduct else { return nil }
        return ComparisonProfileMatcher().profile(
            for: currentProduct,
            detailCategory: viewModel.detailCategory
        )
    }

    var matchingStructureCandidates: [UserFit] {
        guard let incomingComparisonProfile else { return [] }
        let matcher = ComparisonProfileMatcher()
        return allSimilarClosetCandidates.filter { item in
            let profile = matcher.profile(for: item)
            return profile.garmentFamily == incomingComparisonProfile.garmentFamily
                && (incomingComparisonProfile.lengthType == .unknown
                    || profile.lengthType == .unknown
                    || profile.lengthType == incomingComparisonProfile.lengthType)
        }
    }

    var hasMatchingStructureCandidate: Bool {
        !matchingStructureCandidates.isEmpty
    }

    var hasSleeveLengthExpansionCandidate: Bool {
        guard let currentProduct else { return false }
        return allSimilarClosetCandidates.contains { item in
            RecommendationService().manualCandidateNote(
                product: currentProduct,
                productDetailCategory: viewModel.detailCategory,
                item: item
            )?.contains("소매 길이가 달라") == true
        }
    }

    var comparisonGarmentDisplayName: String {
        guard let currentProduct, let profile = incomingComparisonProfile else {
            return viewModel.detailCategory.rawValue
        }
        let sourceText = [
            currentProduct.name,
            currentProduct.sourceCategoryPath,
            currentProduct.baseCategoryFullPath
        ]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()
        if ["카라티", "카라 티", "폴로셔츠", "폴로 셔츠", "polo shirt"]
            .contains(where: sourceText.contains) {
            return "카라티"
        }
        let length = profile.lengthType.displayName(for: profile.garmentFamily)
        if [.pants, .denim, .leggings].contains(profile.garmentFamily) {
            return length.isEmpty ? profile.garmentFamily.displayName : length
        }
        return length.isEmpty ? profile.garmentFamily.displayName : "\(length) \(profile.garmentFamily.displayName)"
    }

    var compatibleGarmentSummary: String {
        let matcher = ComparisonProfileMatcher()
        var names: [String] = []
        for item in allSimilarClosetCandidates {
            let profile = matcher.profile(for: item)
            let length = profile.lengthType.displayName(for: profile.garmentFamily)
            let name: String
            if [.pants, .denim, .leggings].contains(profile.garmentFamily) {
                name = length.isEmpty ? profile.garmentFamily.displayName : length
            } else {
                name = length.isEmpty ? profile.garmentFamily.displayName : "\(length) \(profile.garmentFamily.displayName)"
            }
            if !names.contains(name) {
                names.append(name)
            }
        }
        return names.prefix(2).joined(separator: "·")
    }

    var referenceSelectionSituationTitle: String {
        if hasMatchingStructureCandidate {
            return "비교할 내 옷을 선택해 주세요"
        }
        if hasSleeveLengthExpansionCandidate {
            return "같은 비교 그룹의 옷과 부분 비교할 수 있어요"
        }
        return "같은 비교 그룹의 옷을 보여드려요"
    }

    var referenceSelectionSituationDescription: String {
        if hasMatchingStructureCandidate {
            return "선택한 옷은 이번 비교 결과에만 사용해요."
        }
        if hasSleeveLengthExpansionCandidate {
            return "가슴·어깨·총장처럼 함께 비교할 수 있는 실측만 사용하고, 소매길이는 결과와 점수에서 제외해요. 비교할 옷을 직접 선택해 주세요."
        }
        return "같은 \(viewModel.category.serviceGroup.rawValue)에서 비교 가능한 실측 정보가 있는 \(compatibleGarmentSummary) \(allSimilarClosetCandidates.count)벌을 찾았어요. 비교할 옷을 직접 선택해 주세요."
    }

    var manualSelectionCandidates: [UserFit] {
        additionalDirectSelectionCandidates + extendedSelectionCandidates
    }

    var additionalDirectSelectionCandidates: [UserFit] {
        let recommendedIDs = Set(recommendedReferenceCandidates.map(\.id))
        return allSimilarClosetCandidates.filter { item in
            !recommendedIDs.contains(item.id)
        }
    }

    var extendedSelectionCandidates: [UserFit] {
        []
    }

    func referenceCompatibility(for item: UserFit) -> GarmentComparisonCompatibility? {
        guard let product = currentProduct else { return nil }
        return RecommendationService().comparisonCompatibility(
            product: product,
            productDetailCategory: viewModel.detailCategory,
            item: item
        )
    }

    func recommendedCandidateBadge(_ candidate: FitMatchCandidate) -> String? {
        guard let index = recommendedReferenceCandidates.firstIndex(where: { $0.id == candidate.id }) else {
            return nil
        }
        return index == 0 ? "가장 적합" : "추천 \(index + 1)"
    }

    var selectedReferenceItem: UserFit? {
        guard let selectedReferenceItemID else { return nil }
        return userFits.first { $0.id == selectedReferenceItemID }
    }

    var comparisonSummaryRows: [ClosetComparisonSummaryRow] {
        guard let targetGroup = viewModel.closetComparisonBatch?.comparisonGroup else {
            return []
        }
        return closetComparisonGroupSections
            .first { $0.group == targetGroup }?
            .rows ?? []
    }

    var closetComparisonGroupSections: [ClosetComparisonGroupSection] {
        let itemByID = Dictionary(uniqueKeysWithValues: userFits.map { ($0.id, $0) })
        return viewModel.closetComparisonBatches.compactMap { batch -> ClosetComparisonGroupSection? in
            guard let group = batch.comparisonGroup else { return nil }
            let rows: [ClosetComparisonSummaryRow] = batch.items.compactMap { summary -> ClosetComparisonSummaryRow? in
                guard let item = itemByID[summary.closetItemID] else { return nil }
                return ClosetComparisonSummaryRow(item: item, summary: summary)
            }
            guard !rows.isEmpty else { return nil }
            return ClosetComparisonGroupSection(group: group, rows: rows)
        }
    }

    func comparisonSummarySectionTitle(itemCount: Int) -> String {
        let groupName = viewModel.closetComparisonBatch?
            .comparisonGroup?.displayName ?? "같은 그룹"
        return "\(groupName) · \(itemCount)벌"
    }

    func openComparisonDetail(_ row: ClosetComparisonSummaryRow) {
        // Preview coverage is not comparison authority. Every displayed row
        // comes from the server plan and is reauthorized after explicit selection.
        guard !isProcessingReferenceSelection,
              serverReferenceSelectionPlan?.candidates.contains(where: {
                  $0.clientItemID == row.id && $0.isSelectable
              }) == true else { return }
        selectedReferenceItemID = row.id
        startForegroundComparisonTask(
            locksReferenceSelection: true,
            performanceRoute: .comparisonCardToResult
        ) { requestID, userID in
            await calculateAndSaveTemporaryRecommendation(
                selectedReferenceItem: row.item,
                requestID: requestID,
                userID: userID
            )
        }
    }

    var selectedReferenceComparisonNote: String {
        guard let product = currentProduct, let selectedReferenceItem else {
            return "호환 가능한 실측 항목만 비교합니다."
        }
        return RecommendationService().manualCandidateNote(
            product: product,
            productDetailCategory: viewModel.detailCategory,
            item: selectedReferenceItem
        ) ?? "호환 가능한 실측 항목만 비교합니다."
    }

    var missingReferencePresentation: MissingReferencePresentation {
        guard let plan = serverReferenceSelectionPlan,
              let targetComparisonGroupCode = plan.targetComparisonGroupCode else {
            return MissingReferencePresentation(
                title: "현재 이 상품과 비교 가능한 내 옷이 없어요.",
                message: "서버에서 비교 가능한 내 옷을 확인하지 못했어요."
            )
        }

        let returnedCandidates = plan.candidates + plan.blockedCandidates
        let sameGroupCandidates = returnedCandidates.filter {
            $0.comparisonGroupCode == targetComparisonGroupCode
        }

        if let group = FitMatchComparisonGroup(rawValue: targetComparisonGroupCode) {
            let name = group.displayName
            let confirmedEmpty = plan.serverClosetItemCount == 0 && userFits.isEmpty
            let onlyOtherGroups = plan.serverClosetItemCount != nil &&
                returnedCandidates.count == plan.serverClosetItemCount && !returnedCandidates.isEmpty &&
                Set(returnedCandidates.map(\.closetItemID)).count == returnedCandidates.count &&
                returnedCandidates.allSatisfy { $0.comparisonGroupCode != nil } && sameGroupCandidates.isEmpty
            if confirmedEmpty || onlyOtherGroups {
                return MissingReferencePresentation(
                    title: FitMatchSizeAdvice.emptyTitle(targetComparisonGroupCode),
                    message: "평소 잘 맞는 \(name) 한 벌을 등록하면 바로 비교할 수 있어요.")
            }
            if sameGroupCandidates.contains(where: {
                $0.decision == .measurementsRequired || $0.reasonCode == FitMatchComparisonBlockReason.noCommonMeasurements.rawValue
            }) {
                let needed = ["C","D"].contains(targetComparisonGroupCode) ? "허리와 엉덩이, 기장" : "품과 기장"
                return MissingReferencePresentation(title: "내 옷과 같은 기준의 실측이 필요해요",
                    message: "옷장에 \(name) \(sameGroupCandidates.count)벌이 있어요. 상품과 함께 비교할 수 있는 \(needed) 치수를 확인해 주세요.")
            }
        }

        if plan.serverClosetItemCount == 0, userFits.isEmpty {
            return MissingReferencePresentation(
                title: "내 옷장에 옷이 없어요.",
                message: ""
            )
        }

        if plan.serverClosetItemCount != nil,
           returnedCandidates.count == plan.serverClosetItemCount,
           !returnedCandidates.isEmpty,
           returnedCandidates.allSatisfy({ $0.comparisonGroupCode != nil }),
           sameGroupCandidates.isEmpty {
            return MissingReferencePresentation(
                title: "내 옷장에 같은 비교 그룹의 옷이 없어요.",
                message: "같은 비교 그룹의 내 옷만 비교할 수 있어요."
            )
        }

        if sameGroupCandidates.contains(where: {
            $0.decision == .measurementsRequired
                || $0.reasonCode == FitMatchComparisonBlockReason
                    .noCommonMeasurements.rawValue
        }) {
            return MissingReferencePresentation(
                title: "비교에 필요한 실측 정보가 부족해요.",
                message: "같은 그룹의 옷은 있지만, 두 옷을 비교하는 데 필요한 치수 정보가 충분하지 않아요."
            )
        }

        return MissingReferencePresentation(
            title: "현재 이 상품과 비교 가능한 내 옷이 없어요.",
            message: "서버 비교 정책상 비교 가능한 후보를 찾지 못했어요."
        )
    }

}

private struct MissingReferencePresentation {
    let title: String
    let message: String
}

private extension CompareFlowSheet {
    func dismissComparisonAfterMissingReference() {
        invalidateForegroundComparison()
        invalidateForegroundLoad()
        dismiss()
    }

    func startForegroundComparisonTask(
        locksReferenceSelection: Bool = false,
        traceID: UUID? = nil,
        performanceRoute: FitMatchPerformanceRoute? = nil,
        _ operation: @escaping @MainActor (UUID, UUID?) async -> Void
    ) {
        invalidateForegroundComparison()
        if let performanceRoute {
            FitMatchPerformanceDiagnosticsStore.shared.begin(performanceRoute)
        }
        let requestID = traceID ?? UUID()
        let userID = authSession.authenticatedUserID
        activeComparisonRequestID = requestID
        activeComparisonUserID = userID
        if locksReferenceSelection {
            isProcessingReferenceSelection = true
            processingReferenceRequestID = requestID
        }
        viewModel.beginComparisonRequest(requestID)
        comparisonTask = Task { @MainActor in
            let trace = FitMatchRequestTrace.Context(
                id: requestID,
                origin: .comparison
            )
            await FitMatchRequestTrace.$context.withValue(trace) {
                await operation(requestID, userID)
                finishForegroundComparisonTask(requestID: requestID, userID: userID)
            }
        }
    }

    func invalidateForegroundComparison() {
        let requestID = activeComparisonRequestID
        if requestID != nil {
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "cancelled", finished: true
            )
        }
        activeComparisonRequestID = nil
        activeComparisonUserID = nil
        comparisonTask?.cancel()
        comparisonTask = nil
        clearReferenceSelectionProcessing(for: requestID)
        comparisonSubmission.invalidate()
        viewModel.invalidateComparisonRequest(requestID)
    }

    func isCurrentForegroundComparison(
        requestID: UUID,
        userID: UUID?
    ) -> Bool {
        !Task.isCancelled
            && activeComparisonRequestID == requestID
            && activeComparisonUserID == userID
            && authSession.authenticatedUserID == userID
            && viewModel.isCurrentComparisonRequest(requestID)
    }

    func finishForegroundComparisonTask(requestID: UUID, userID: UUID?) {
        guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
            return
        }
        comparisonTask = nil
        activeComparisonRequestID = nil
        activeComparisonUserID = nil
        clearReferenceSelectionProcessing(for: requestID)
        viewModel.invalidateComparisonRequest(requestID)
    }

    func clearReferenceSelectionProcessing(for requestID: UUID?) {
        guard processingReferenceRequestID == requestID else { return }
        isProcessingReferenceSelection = false
        processingReferenceRequestID = nil
    }

    func startCompareTask(with urlString: String) {
        invalidateForegroundComparison()
        let traceID = beginProductEntryTrace()
        startForegroundLoadTask(replacingCurrent: true, traceID: traceID) { requestID in
            await startCompare(with: urlString)
            guard isCurrentForegroundLoad(requestID) else { return }
        }
    }

    func startCompareTask(fromHistoricalProduct product: Product) {
        invalidateForegroundComparison()
        let traceID = beginProductEntryTrace()
        startForegroundLoadTask(replacingCurrent: true, traceID: traceID) { requestID in
            await startCompare(fromHistoricalProduct: product)
            guard isCurrentForegroundLoad(requestID) else { return }
        }
    }

    func startCompare(with urlString: String) async {
        guard !viewModel.isLoadingProductInfo else { return }

        switch FitMatchProductLinkInput.entryOutcome(for: urlString) {
        case .blocked(let message):
            productURL = urlString.trimmedForCompareFlow
            errorMessage = message
            setStep(.error)
            return
        case .begin(let url):
            productURL = url.absoluteString
        }

        prepareForProductLoad()
        viewModel.productURL = productURL
        let owner = authSession.authenticatedUserID
        let didLoad = await viewModel.loadProductInfoFromURL { product in
            guard let owner, authSession.authenticatedUserID == owner else { return }
            FitMatchDiscoveryRecentStore.shared.record(product, owner: owner)
        }
        guard !Task.isCancelled else { return }
        handleProductLoadCompletion(didLoad)
    }

    func startCompare(fromHistoricalProduct product: Product) async {
        guard !viewModel.isLoadingProductInfo else { return }
        prepareForProductLoad()
        let didLoad = await viewModel.loadProductInfoFromHistoricalProduct(product)
        guard !Task.isCancelled else { return }
        handleProductLoadCompletion(didLoad)
    }

    func prepareForProductLoad() {
        resetPersonalSize()
        selectedComparisonGroup = nil
        errorMessage = nil
        statusMessage = nil
        usesLegacySizeFailureScreen = false
        insufficientEvidence = nil
        isShowingReferenceComparison = false
        serverReferenceSelectionPlan = nil
        preparedComparison = nil
        setStep(.loading)
    }

    func resetCompareFlowToStart() {
        resetPersonalSize()
        invalidateForegroundComparison()
        invalidateForegroundLoad()
        selectedComparisonGroup = nil
        selectedReferenceItemID = nil
        serverReferenceSelectionPlan = nil
        preparedComparison = nil
        productURL = ""
        errorMessage = nil
        statusMessage = nil
        setStep(.start)
    }

    func handleProductLoadCompletion(_ didLoad: Bool) {
        // This is a retailer-fact early gate, deliberately before
        // REVIEW_REQUIRED recovery or any reference discovery. One positive
        // measurement only permits the existing server readiness flow; it
        // never makes a product comparison-ready on its own.
        if viewModel.hasLoadedProductInfo,
           viewModel.productMeasurementPresence == .none {
            errorMessage = "이 상품은 실측 정보가 없어 비교할 수 없습니다."
            setStep(.error)
            return
        }

        guard didLoad else {
            if CompareFlowRouting.shouldPresentComparisonGroupSelection(
                requiresSelection: viewModel.requiresComparisonGroupSelection,
                requestedGroupCode: viewModel.requestedComparisonGroupCode
            ) {
                setStep(.comparisonGroupSelection)
                return
            }
            if viewModel.hasServerReviewRequiredAuthority {
                if viewModel.reviewRecoveryContract != nil {
                    errorMessage = nil
                    setStep(.categoryConfirmation)
                } else {
                    errorMessage = viewModel.errorMessage
                        ?? FitMatchFailureCopy.productServiceInspection
                    setStep(.error)
                }
                return
            }
            if viewModel.productAnalysisRecoveryAction == .confirmCategoryBeforeMeasurements {
                // Keep the parser's `.other` value as an internal fail-closed
                // sentinel only. The customer sees explicit category choices,
                // never a saved or comparable "기타/기타" product.
                viewModel.category = .other
                viewModel.detailCategory = .other
                errorMessage = nil
                setStep(.categoryConfirmation)
                return
            }
            errorMessage = viewModel.errorMessage ?? "상품 정보를 불러오지 못했어요. URL을 다시 확인해 주세요."
            #if DEBUG
            print("[화면: 상품 비교][동작: 상품 분석][상태: 실패] 오류=\(errorMessage ?? "알 수 없음")")
            #endif
            setStep(.error)
            return
        }

        continueComparisonAfterProductInput()
    }

    func continueComparisonAfterProductInput() {
        if CompareFlowRouting.shouldPresentComparisonGroupSelection(
            requiresSelection: viewModel.requiresComparisonGroupSelection,
            requestedGroupCode: viewModel.requestedComparisonGroupCode
        ) {
            setStep(.comparisonGroupSelection)
            return
        }
        guard viewModel.hasServerConfirmedAuthority
                || viewModel.requestedComparisonGroupCode != nil else {
            errorMessage = viewModel.errorMessage
                ?? "서버에서 상품 분류를 확정하지 못해 비교할 수 없습니다."
            setStep(.error)
            return
        }
        if viewModel.requestedComparisonGroupCode == nil,
           viewModel.serverComparisonReadiness?.isReady != true {
            presentServerReadinessRecovery(
                viewModel.serverComparisonReadiness
                    ?? .unavailable("server_authority_unavailable")
            )
            return
        }
        guard let product = makeProduct(insertBrandIfNeeded: false),
              !product.sizes.isEmpty else {
            errorMessage = "사이즈명과 실측값을 확인해 주세요."
            setStep(.error)
            return
        }
        if viewModel.requestedComparisonGroupCode == nil,
           product.classificationAuthorityProvenance?.isComparisonAuthority != true {
            errorMessage = "서버에서 확인된 상품만 비교할 수 있습니다."
            setStep(.error)
            return
        }
        serverReferenceSelectionPlan = nil
        preparedComparison = nil
        errorMessage = nil
        #if DEBUG
        print("[CompareFlowSheet] productName: \(product.name)")
        print("[CompareFlowSheet] category: \(viewModel.category.rawValue)")
        print("[CompareFlowSheet] detailCategory: \(viewModel.detailCategory.rawValue)")
        print("[화면: 상품 비교][동작: 상품 분석][상태: 성공] 상품=\(product.name), 출처=\(product.sourceDisplayName), 사이즈수=\(product.sizes.count), 분류=\(viewModel.category.rawValue)/\(viewModel.detailCategory.rawValue)")
        #endif

        proceedWithServerConfirmedCategory(product: product)
    }

    func showCurrentComparisonCandidates() {
        // Reuse this session's display plan, never a comparison permit. A new
        // selection still runs current server authorization, begin and complete.
        selectedReferenceItemID = nil
        setStep(.comparisonSummary)
    }

    func proceedWithServerConfirmedCategory(product: Product) {
        startForegroundComparisonTask(traceID: productEntryTraceID) { requestID, userID in
            await loadServerConfirmedReferenceSelection(
                product: product,
                requestID: requestID,
                userID: userID
            )
        }
    }

    func loadServerConfirmedReferenceSelection(
        product: Product,
        requestID: UUID,
        userID: UUID?
    ) async {
        guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
            return
        }
        if viewModel.requestedComparisonGroupCode == nil,
           viewModel.serverComparisonReadiness?.isReady != true {
            presentServerReadinessRecovery(
                viewModel.serverComparisonReadiness
                    ?? .unavailable("server_authority_unavailable")
            )
            return
        }
        guard let plan = await viewModel.loadServerReferenceSelectionPlan(
            localClientItemIDs: Set(userFits.map(\.id)),
            comparisonRequestID: requestID
        ) else {
            guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
                return
            }
            serverReferenceSelectionPlan = nil
            preparedComparison = nil
            errorMessage = viewModel.errorMessage
                ?? "서버의 비교 후보 정보를 확인하지 못했습니다."
            setStep(.error)
            return
        }

        guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else { return }
        if CompareFlowRouting.shouldTerminateComparisonForEmptyCloset(
            activeClosetItemCount: userFits.count,
            serverClosetItemCount: plan.serverClosetItemCount
        ) {
            selectedReferenceItemID = nil
            serverReferenceSelectionPlan = plan
            preparedComparison = nil
            setStep(.missingReference)
            return
        }

        let effectiveProduct: Product
        if viewModel.requestedComparisonGroupCode != nil {
            guard let sessionProduct = makeProduct(insertBrandIfNeeded: false),
                  sessionProduct.id == plan.target.productID,
                  sessionProduct.classificationAuthorityProvenance
                    == .serverSessionComparison else {
                serverReferenceSelectionPlan = nil
                preparedComparison = nil
                errorMessage = "서버가 확인한 비교 그룹을 상품에 적용하지 못했습니다."
                setStep(.error)
                return
            }
            effectiveProduct = sessionProduct
        } else {
            effectiveProduct = product
        }

        guard let rawTargetComparisonGroup = plan.targetComparisonGroupCode,
              let targetComparisonGroup = FitMatchComparisonGroup(
                rawValue: rawTargetComparisonGroup
              ) else {
            serverReferenceSelectionPlan = nil
            preparedComparison = nil
            errorMessage = "서버가 확인한 비교 그룹을 사용할 수 없습니다."
            setStep(.error)
            return
        }

        guard let manualReferences = localReferenceProjection(
            for: plan.manualCandidates,
            matching: targetComparisonGroup
        ) else {
            guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
                return
            }
            serverReferenceSelectionPlan = nil
            preparedComparison = nil
            errorMessage = "서버의 비교 후보와 기기 옷장 정보가 동기화되지 않았습니다. 동기화한 뒤 다시 시도해 주세요."
            setStep(.error)
            return
        }

        serverReferenceSelectionPlan = plan
        viewModel.prepareClosetComparisonBatch(
            product: effectiveProduct,
            userFits: userFits,
            referenceSelectionPlan: plan,
            comparisonRequestID: requestID
        )
        rebuildPreparedComparison(
            using: effectiveProduct,
            manualReferences: manualReferences
        )

        if let traceID = productEntryTraceID,
           let startedAt = productEntryStartedAt {
            FitMatchDebugLogger.duration(
                traceID: traceID,
                stage: "공유 링크 진입→후보 표시",
                startedAt: startedAt,
                state: viewModel.closetComparisonBatches.isEmpty ? "후보 없음" : "후보 표시"
            )
        }

        guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
            return
        }

        guard !viewModel.closetComparisonBatches.isEmpty else {
            selectedReferenceItemID = nil
            logMissingReferenceDiagnostics(product: effectiveProduct)
            setStep(.missingReference)
            return
        }

        selectedReferenceItemID = nil
        showsAllReferenceCandidates = false
        setStep(.comparisonSummary)
    }

    func presentServerReadinessRecovery(
        _ readiness: FitMatchServerComparisonReadiness
    ) {
        errorMessage = nil
        switch readiness {
        case .ready:
            return
        case .sizesRequired, .measurementsRequired:
            statusMessage = readiness.userMessage
            setStep(.categoryConfirmation)
            if SizeTableRecoveryFeature.isEnabled {
                isShowingSizeTableRecovery = true
            } else {
                isShowingManualProductEntry = true
            }
        case .unavailable:
            errorMessage = readiness.userMessage
            setStep(.error)
        }
    }

    func rebuildPreparedComparison(
        using suppliedProduct: Product? = nil,
        manualReferences suppliedManualReferences: [UserFit]? = nil
    ) {
        guard let product = suppliedProduct ?? makeProduct(insertBrandIfNeeded: false) else {
            preparedComparison = nil
            return
        }
        guard product.classificationAuthorityProvenance?.isComparisonAuthority == true else {
            preparedComparison = nil
            return
        }
        guard let serverPlan = serverReferenceSelectionPlan,
              let manualReferences = suppliedManualReferences
                ?? localReferenceProjection(for: serverPlan.manualCandidates) else {
            preparedComparison = nil
            return
        }
        let manualCandidateByID = Dictionary(
            uniqueKeysWithValues: serverPlan.manualCandidates.map {
                ($0.clientItemID, $0)
            }
        )
        let manualCandidates = manualReferences.compactMap { item -> FitMatchCandidate? in
            guard let candidate = manualCandidateByID[item.id] else { return nil }
            return FitMatchCandidate(
                userFit: item,
                matchRate: 0,
                compatibleMeasurementCount: candidate.commonMeasurementCount ?? 0,
                selectionReason: candidate.selectionUserMessage
            )
        }
        guard manualCandidates.count == serverPlan.manualCandidates.count else {
            preparedComparison = nil
            return
        }
        let pendingProfile = ComparisonProfileMatcher().profile(
            for: product,
            detailCategory: viewModel.detailCategory
        )
        preparedComparison = PreparedComparison(
            product: product,
            automaticMatchResult: AutomaticComparisonMatchResult(
                state: manualReferences.isEmpty ? .noCompatibleGarment : .compatible,
                incomingProfile: pendingProfile,
                compatibleCandidates: manualReferences
            ),
            referenceSelectionPlan: ReferenceSelectionPlan(
                recommendedCandidates: manualCandidates,
                automaticallySelectedCandidate: nil
            ),
            sourceCategoryHistoryMatches: SourceCategoryHistoryMatcher.matches(
                for: product,
                detectedDetailCategory: viewModel.detailCategory,
                userFits: userFits
            ),
            allSimilarClosetCandidates: manualReferences
        )
    }

    func localReferenceProjection(
        for candidates: [FitMatchServerReferenceSelectionCandidate],
        matching comparisonGroup: FitMatchComparisonGroup? = nil
    ) -> [UserFit]? {
        let userFitByID = Dictionary(uniqueKeysWithValues: userFits.map { ($0.id, $0) })
        let projected = candidates.compactMap { userFitByID[$0.clientItemID] }
        guard projected.count == candidates.count,
              comparisonGroup.map({ expectedGroup in
                  projected.allSatisfy { $0.comparisonGroup == expectedGroup }
              }) ?? true else {
            return nil
        }
        return projected
    }

    func calculateAndSaveTemporaryRecommendation(
        selectedReferenceItem: UserFit,
        requestID: UUID,
        userID: UUID?
    ) async {
        guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
            return
        }
        let outcome = await comparisonSubmission.submit {
            guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
                return nil
            }
            let brand = existingBrand(named: viewModel.brand) ?? viewModel.makeBrand()
            return await viewModel.calculateTemporaryRecommendation(
                selectedReferenceItem: selectedReferenceItem,
                brand: brand,
                comparisonRequestID: requestID
            )
        }
        guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
            return
        }
        guard case .finished(let history) = outcome else { return }
        guard let history else {
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "comparison_failed", finished: true
            )
            errorMessage = viewModel.errorMessage
                ?? "서버 비교 정책 또는 실측 조건을 충족하지 못했습니다."
            setStep(.error)
            clearReferenceSelectionProcessing(for: requestID)
            return
        }

        do {
            if let brand = history.product.brand,
               existingBrand(named: brand.name) == nil {
                modelContext.insert(brand)
            }
            guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
                return
            }
            try saveUniqueHistory(history)
            guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
                return
            }
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "history_saved"
            )
            #if DEBUG
            print("[화면: 상품 비교][동작: 수동 비교 기록 저장][상태: 성공] 상품=\(history.product.name), 추천사이즈=\(history.recommendedSize.name), 선택옷=\(history.userFit.displayName)")
            #endif
            setStep(.result(history))
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "result_step_selected"
            )
        } catch {
            guard isCurrentForegroundComparison(requestID: requestID, userID: userID) else {
                return
            }
            modelContext.rollback()
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "history_save_failed", finished: true
            )
            #if DEBUG
            print("[화면: 상품 비교][동작: 수동 비교 기록 저장][상태: 실패] 오류=\(error.localizedDescription), 상품=\(history.product.name)")
            #endif
            errorMessage = "추천 결과를 저장하지 못했습니다. 다시 시도해 주세요."
            clearReferenceSelectionProcessing(for: requestID)
            setStep(.error)
        }
    }

    func makeProduct(insertBrandIfNeeded: Bool) -> Product? {
        let brand = existingBrand(named: viewModel.brand) ?? viewModel.makeBrand()
        if insertBrandIfNeeded, let brand, existingBrand(named: brand.name) == nil {
            modelContext.insert(brand)
        }
        return viewModel.makeProductForClosetRegistration(
            brand: brand,
            classificationWasUserConfirmed: false
        )
    }

    func presentProductRegistration(
        product: Product? = nil,
        context: CompareProductRegistrationContext,
        productDetailCategory: ClosetDetailCategory? = nil,
        recommendedSize: ProductSize? = nil,
        preselectedCategory: ClothingCategory? = nil
    ) {
        guard let product = product ?? currentProduct else {
            errorMessage = "상품 정보를 찾을 수 없습니다. 다시 불러와 주세요."
            return
        }

        registrationRoute = CompareProductRegistrationRoute(
            product: product,
            context: context,
            productDetailCategory: productDetailCategory ?? viewModel.detailCategory,
            recommendedSize: recommendedSize,
            preselectedCategory: preselectedCategory,
            preselectedClassification: ParsedClosetClassification.resolve(
                product: product,
                detailCategory: productDetailCategory ?? viewModel.detailCategory
            )
        )
    }

    func handleRegisteredClosetItem(_: UserFit, context: CompareProductRegistrationContext) {
        registrationRoute = nil
        statusMessage = "보유한 옷으로 등록했어요."

        switch context {
        case .missingReference:
            withAnimation { statusMessage = "보유한 옷으로 등록했어요." }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                dismiss()
            }
        case .result:
            break
        }
    }

    func hasComparableMeasurements(_ item: UserFit) -> Bool {
        if viewModel.measurementAvailability != .actualMeasurements {
            return item.category.serviceGroup == viewModel.category.serviceGroup
        }
        return viewModel.category
            .measurementKinds(detailCategory: viewModel.detailCategory, gender: item.gender)
            .contains { item.measurements.value(for: $0) > 0 }
    }

    func logMissingReferenceDiagnostics(product: Product) {
        #if DEBUG
        print("[CompareFlowSheet] server candidate diagnostics; local sleeve/detail matching is not authority")
        guard let plan = serverReferenceSelectionPlan else {
            print("[CompareFlowSheet] server candidate plan unavailable")
            return
        }
        for candidate in plan.allBlockedCandidates {
            print("[CompareFlowSheet] blocked closet=\(candidate.closetItemID) reason_code=\(candidate.reasonCode ?? "unknown") reason=\(candidate.reason ?? "unknown") common=\(candidate.commonMeasurementCount.map(String.init) ?? "unknown")")
        }
        #endif
    }

    func existingBrand(named name: String) -> Brand? {
        let normalizedName = name.normalizedBrandName
        guard !normalizedName.isEmpty else { return nil }
        return brands.first { $0.normalizedName == normalizedName }
    }

    func saveUniqueHistory(_ history: RecommendationHistory) throws {
        if history.comparisonMethod.hasPrefix("서버 승인") {
            try RecommendationHistoryStore.saveCompletedVNext(
                history,
                existing: histories,
                modelContext: modelContext
            )
        } else {
            try RecommendationHistoryStore.saveUnique(
                history,
                existing: histories,
                modelContext: modelContext
            )
        }
    }

    func setStep(_ newStep: CompareFlowStep) {
        if newStep == .loading { isSheetHeaderVisible = true }
        #if FITMATCH_QA
        if let user = authSession.authenticatedUserID {
            switch newStep {
            case .comparisonGroupSelection:
                FitMatchAIDiagnostics.shared.beginSize(group: nil, requested: nil, path: nil, for: user)
            case .missingReference:
                FitMatchAIDiagnostics.shared.beginSize(group: serverReferenceSelectionPlan?.target.runtime.vnext?.comparisonGroup,
                    requested: viewModel.requestedComparisonGroupCode, path: "비교 가능한 옷 없음", for: user)
            default: break
            }
        }
        #endif
        #if DEBUG
        print("[화면: 상품 비교][동작: 단계 전환][상태: 완료] 이전=\(step.koreanLogName), 다음=\(newStep.koreanLogName)")
        #endif
        withAnimation(.snappy(duration: 0.22)) {
            step = newStep
        }
    }

    func openMusinsa() {
        guard let url = URL(string: "https://musinsa.onelink.me/PvkC/7egjf3sd") else { return }
        UIApplication.shared.open(url)
    }

    func openCurrentMusinsaProduct() {
        let webValue = viewModel.productCanonicalURLString ?? productURL
        guard let webURL = URL(string: webValue), webURL.scheme != nil else {
            openMusinsa()
            return
        }

        let productID = viewModel.productCode
            ?? MusinsaURLResolver().extractProductID(from: webURL)
        guard let productID,
              let appURL = URL(string: "musinsa://goods/\(productID)"),
              UIApplication.shared.canOpenURL(appURL) else {
            UIApplication.shared.open(webURL)
            return
        }

        UIApplication.shared.open(appURL, options: [:]) { opened in
            if !opened {
                UIApplication.shared.open(webURL)
            }
        }
    }

    func openUniqlo() {
        guard let url = URL(string: "https://www.uniqlo.com/kr/ko/") else { return }
        UIApplication.shared.open(url)
    }

    func openZara() {
        guard let url = URL(string: "https://www.zara.com/kr/ko/") else { return }
        UIApplication.shared.open(url)
    }
}

enum CompareFlowRouting {
    static func shouldTerminateComparisonForEmptyCloset(
        activeClosetItemCount: Int,
        serverClosetItemCount: Int? = nil
    ) -> Bool {
        activeClosetItemCount == 0 && serverClosetItemCount == 0
    }

    static func shouldPresentComparisonGroupSelection(
        requiresSelection: Bool,
        requestedGroupCode: String?
    ) -> Bool {
        requiresSelection && requestedGroupCode == nil
    }
}

private enum CompareFlowStep: Equatable {
    case start
    case loading
    case categoryConfirmation
    case comparisonGroupSelection
    case missingReference
    case comparisonSummary
    case closetSelection
    case insufficientEvidence
    case result(RecommendationHistory)
    case error

    static func == (lhs: CompareFlowStep, rhs: CompareFlowStep) -> Bool {
        lhs.logName == rhs.logName
    }

    var logName: String {
        switch self {
        case .start: return "start"
        case .loading: return "loading"
        case .categoryConfirmation: return "categoryConfirmation"
        case .comparisonGroupSelection: return "comparisonGroupSelection"
        case .missingReference: return "missingReference"
        case .comparisonSummary: return "comparisonSummary"
        case .closetSelection: return "closetSelection"
        case .insufficientEvidence: return "insufficientEvidence"
        case .result: return "result"
        case .error: return "error"
        }
    }

    var koreanLogName: String {
        switch self {
        case .start: return "비교 시작"
        case .loading: return "상품 분석"
        case .categoryConfirmation: return "분류 확인"
        case .comparisonGroupSelection: return "비교 그룹 선택"
        case .missingReference: return "비교할 옷 선택 안내"
        case .comparisonSummary: return "내 옷 비교 목록"
        case .closetSelection: return "비교할 옷 직접 선택"
        case .insufficientEvidence: return "실측 정보 부족"
        case .result: return "비교 결과"
        case .error: return "오류"
        }
    }
}

private enum CompareProductRegistrationContext {
    case missingReference
    case result
}

private struct CompareProductRegistrationRoute: Identifiable {
    let id = UUID()
    let product: Product
    let context: CompareProductRegistrationContext
    let productDetailCategory: ClosetDetailCategory
    let recommendedSize: ProductSize?
    let preselectedCategory: ClothingCategory?
    let preselectedClassification: ParsedClosetClassification?
}

private struct ShoppingShortcutButton: View {
    @ScaledMetric(relativeTo: .headline) private var minimumWidth: CGFloat = 86

    let title: String
    let status: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Text(title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(status)
                    .fitMatchActionText()
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isEnabled ? Color.white : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isEnabled ? Color.black : Color(.secondarySystemGroupedBackground), in: Capsule())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .frame(minWidth: minimumWidth)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(isEnabled ? Color.black.opacity(0.12) : Color(.separator).opacity(0.14), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.62)
    }
}

private struct CompareSheetSectionTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)

            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CompareSelectionMenu<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down")
                    .fitMatchInlineAction()
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct ClosetComparisonSummaryRow: Identifiable {
    var id: UUID { summary.closetItemID }

    let item: UserFit
    let summary: FitMatchClosetComparisonSummary
}

private struct ClosetComparisonGroupSection: Identifiable {
    var id: String { group.rawValue }

    let group: FitMatchComparisonGroup
    let rows: [ClosetComparisonSummaryRow]
}

private struct ClosetComparisonSummaryCard: View {
    let item: UserFit
    let summary: FitMatchClosetComparisonSummary
    let isProcessing: Bool

    var body: some View {
        FitMatchCard {
            HStack(alignment: .center, spacing: 12) {
                ProductThumbnailView(
                    imageURLString: item.imageURLStringForDisplay,
                    category: item.category,
                    width: 62,
                    height: 76,
                    cornerRadius: 14
                )

                VStack(alignment: .leading, spacing: 5) {
                    if let rankTitle {
                        Text(rankTitle)
                            .font(.caption2.weight(.black))
                            .foregroundStyle(rankForegroundStyle)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(rankBackgroundStyle, in: Capsule())
                    }

                    Text(item.displayName)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Text("\(item.sourceName) · \(item.sizeName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(comparisonEvidenceText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isProcessing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    VStack(alignment: .trailing, spacing: 5) {
                        Text(similarityText)
                            .font(summary.similarityPercent == nil
                                  ? .caption.weight(.bold)
                                  : .title3.weight(.black))
                            .foregroundStyle(similarityForegroundStyle)
                            .multilineTextAlignment(.trailing)

                        if let sizeLabel = summary.recommendedSizeLabel {
                            Text("\(summary.similarityPercent == nil ? "참고" : "가까운 사이즈") \(sizeLabel.displaySizeName)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }

                        Image(systemName: "chevron.right")
                            .fitMatchInlineAction()
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("선택하면 서버에서 비교 가능 여부를 확인하고 상세 비교를 진행합니다.")
    }

    private var rankTitle: String? {
        guard summary.evidenceState == .comparable, summary.similarityPercent != nil,
              let rank = summary.rank else { return nil }
        return rank == 1 ? "예상 1위" : "예상 \(rank)위"
    }

    private var rankForegroundStyle: Color {
        summary.rank == 1 ? Color(.systemBackground) : .primary
    }

    private var rankBackgroundStyle: Color {
        summary.rank == 1 ? .primary : Color(.secondarySystemGroupedBackground)
    }

    private var similarityText: String {
        summary.similarityPercent.map { "\($0)점" }
            ?? (summary.commonMeasurementCount > 0 ? "부분 비교" : "선택 후 확인")
    }

    private var similarityForegroundStyle: Color {
        summary.similarityPercent == nil ? .secondary : .primary
    }

    private var comparisonEvidenceText: String {
        if summary.evidenceState != .comparable {
            return summary.reason ?? "비교 가능한 실측이 부족해요."
        }
        return summary.similarityPercent == nil
            ? "실측 \(summary.commonMeasurementCount)개 확인 · 전체 판단 보류"
            : "실측 \(summary.commonMeasurementCount)개로 치수 비교"
    }

    private var accessibilitySummary: String {
        let size = summary.recommendedSizeLabel.map { ", 예상 사이즈 \($0.displaySizeName)" }
            ?? ""
        return "\(item.displayName), 보유 사이즈 \(item.sizeName), 치수 비교 \(similarityText)\(size), \(comparisonEvidenceText)"
    }
}

private struct ClosetReferenceChoiceCard: View {
    let item: UserFit
    let compatibilityNote: String?
    let recommendationBadge: String?

    var body: some View {
        FitMatchCard {
            HStack(alignment: .top, spacing: 12) {
                ProductThumbnailView(
                    imageURLString: item.imageURLStringForDisplay,
                    category: item.category,
                    width: 58,
                    height: 70,
                    cornerRadius: 14
                )

                VStack(alignment: .leading, spacing: 6) {
                    if let recommendationBadge {
                        Text(recommendationBadge)
                            .font(.caption2.weight(.black))
                            .foregroundStyle(Color(.systemBackground))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary, in: Capsule())
                    }

                    Text(item.displayName)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Text("\(item.sourceName) · \(item.sizeName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("\(item.category.rawValue) / \(item.detailCategory.rawValue)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if let compatibilityNote {
                        Label(compatibilityNote, systemImage: "info.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .fitMatchInlineAction()
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct MeasurementMethodGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    let missingKinds: [MeasurementKind]
    let category: ClothingCategory

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("추가로 확인하면 좋아요")
                            .font(.title2.weight(.black))
                        Text("내 옷을 평평하게 놓고 FitMatch 기준으로 측정하면 비교 가능한 항목을 늘릴 수 있습니다.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    ForEach(uniqueMissingKinds) { kind in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "ruler")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 34, height: 34)
                                .background(.primary.opacity(0.08), in: Circle())

                            VStack(alignment: .leading, spacing: 4) {
                                Text(kind.title)
                                    .font(.subheadline.weight(.bold))
                                Text(guideText(for: kind))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("측정 방법")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("완료") { dismiss() }
                        .font(.subheadline.weight(.bold))
                }
            }
        }
    }

    private var uniqueMissingKinds: [MeasurementKind] {
        var seen = Set<MeasurementKind>()
        return missingKinds.filter { seen.insert($0).inserted }
    }

    private func guideText(for kind: MeasurementKind) -> String {
        FitMatchMeasurementStandard.definition(for: kind, category: category).instruction
    }
}

private struct ManualComparisonProductEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: ShoppingProductViewModel
    let onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                FitMatchCard {
                    HStack(alignment: .top, spacing: 14) {
                        ProductThumbnailView(
                            imageURLString: viewModel.productImageURLString,
                            category: viewModel.category,
                            width: 82,
                            height: 98,
                            cornerRadius: 16
                        )
                        VStack(alignment: .leading, spacing: 7) {
                            Text(viewModel.brand.isEmpty ? "브랜드 정보 없음" : viewModel.brand)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(viewModel.productName.isEmpty ? "상품명 정보 없음" : viewModel.productName)
                                .font(.headline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(viewModel.category.serviceGroup.rawValue) / \(viewModel.detailCategory.rawValue)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                FitMatchCard {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeader(
                            title: "비교 분류 확인",
                            subtitle: "표시되는 실측 항목이 상품과 맞는지 확인해 주세요."
                        )

                        Menu {
                            ForEach(categoryOptions) { category in
                                Button(category.rawValue) {
                                    viewModel.category = category.serviceGroup
                                    viewModel.detailCategory = detailOptions(for: category).first ?? .other
                                }
                            }
                        } label: {
                            manualSelectionRow(title: "카테고리", value: viewModel.category.serviceGroup.rawValue)
                        }

                        Menu {
                            ForEach(detailOptions(for: viewModel.category)) { detail in
                                Button(detail.rawValue) {
                                    viewModel.detailCategory = detail
                                }
                            }
                        } label: {
                            manualSelectionRow(title: "세부 카테고리", value: viewModel.detailCategory.rawValue)
                        }
                    }
                }

                FitMatchCard {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader(
                            title: "상품 사이즈 직접 입력",
                            subtitle: "판매 페이지의 사이즈표와 동일한 항목만 cm 단위로 입력해 주세요."
                        )

                        ForEach($viewModel.sizeOptions) { $option in
                            ManualComparisonSizeEditor(
                                option: $option,
                                category: viewModel.category,
                                detailCategory: viewModel.detailCategory,
                                canRemove: viewModel.sizeOptions.count > 1
                            ) {
                                viewModel.removeSizeOption(option)
                            }
                        }

                        SecondaryButton(title: "사이즈 추가", systemImage: "plus") {
                            viewModel.addSizeOption()
                        }

                        Text("둘레와 단면은 변환하지 말고, 화면에 표시된 항목과 같은 의미의 값만 입력해 주세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                PrimaryButton(title: "입력한 사이즈로 비교", systemImage: "sparkles") {
                    onContinue()
                }
                .disabled(!hasValidSize)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("상품 사이즈 입력")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("취소") { dismiss() }
            }
        }
    }

    private var hasValidSize: Bool {
        viewModel.sizeOptions.contains {
            $0.makeSizeOption(
                category: viewModel.category,
                detailCategory: viewModel.detailCategory
            ) != nil
        }
    }

    private var categoryOptions: [ClothingCategory] {
        let gender = UserGender.productTarget(from: viewModel.productMetadata.genderCodes)
        let resolvedGender = gender == .unknown ? UserGender.unisex : gender
        return ClothingCategory.closetCategories(for: resolvedGender)
            .map(\.serviceGroup)
            .filter { $0 != .other }
            .reduce(into: []) { result, category in
                if !result.contains(category) { result.append(category) }
            }
    }

    private func detailOptions(for category: ClothingCategory) -> [ClosetDetailCategory] {
        let gender = UserGender.productTarget(from: viewModel.productMetadata.genderCodes)
        let resolvedGender = gender == .unknown ? UserGender.unisex : gender
        return ClosetDetailCategory.options(for: category.serviceGroup, gender: resolvedGender)
            .filter { $0 != .other }
    }

    private func manualSelectionRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .fitMatchActionText()
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer()
            Text(value)
                .fitMatchActionText()
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.up.chevron.down")
                .fitMatchInlineAction()
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct ManualComparisonSizeEditor: View {
    @Binding var option: ClothingSizeForm
    let category: ClothingCategory
    let detailCategory: ClosetDetailCategory
    var allowsMeasurementShapeSelection: Bool = true
    let canRemove: Bool
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("사이즈명 (예: M)", text: $option.sizeName)
                    .font(.headline)
                    .textInputAutocapitalization(.characters)
                if canRemove {
                    Button(role: .destructive, action: onRemove) {
                        Image(systemName: "minus.circle.fill")
                    }
                    .buttonStyle(.plain)
                }
            }

            ForEach(measurementKinds) { kind in
                if kind == .chest, allowsMeasurementShapeSelection {
                    measurementShapePicker(
                        widthTitle: "가슴단면",
                        circumferenceTitle: "가슴둘레",
                        selection: $option.chestUsesCircumference
                    )
                } else if kind == .waist, allowsMeasurementShapeSelection {
                    measurementShapePicker(
                        widthTitle: "허리단면",
                        circumferenceTitle: "허리둘레",
                        selection: $option.waistUsesCircumference
                    )
                }
                MeasurementField(
                    title: measurementTitle(for: kind),
                    placeholder: kind.placeholder,
                    value: binding(for: kind)
                )
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var measurementKinds: [MeasurementKind] {
        category.measurementKinds(detailCategory: detailCategory, gender: .unisex)
    }

    private func binding(for kind: MeasurementKind) -> Binding<String> {
        switch kind {
        case .shoulder: return $option.shoulder
        case .chest: return $option.chest
        case .totalLength: return $option.totalLength
        case .sleeveLength: return $option.sleeveLength
        case .upperAbdomen, .upperWaist, .upperArmWidth: return .constant("")
        case .waist: return $option.waist
        case .hip: return $option.hip
        case .thigh: return $option.thigh
        case .rise: return $option.rise
        case .hem: return $option.hem
        case .footLength: return $option.footLength
        case .underBust: return $option.underBust
        }
    }

    private func measurementTitle(for kind: MeasurementKind) -> String {
        if kind == .chest {
            return option.chestUsesCircumference ? "가슴둘레" : "가슴단면"
        }
        if kind == .waist {
            return option.waistUsesCircumference ? "허리둘레" : "허리단면"
        }
        return kind.title
    }

    private func measurementShapePicker(
        widthTitle: String,
        circumferenceTitle: String,
        selection: Binding<Bool>
    ) -> some View {
        Picker("측정 형태", selection: selection) {
            Text(widthTitle).tag(false)
            Text(circumferenceTitle).tag(true)
        }
        .pickerStyle(.segmented)
    }
}

private extension String {
    var trimmedForCompareFlow: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var displaySizeName: String {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        let finalComponent = value
            .split(separator: "/")
            .last
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? value
        return SizeTokenNormalizer.displayName(for: finalComponent)
    }
}

private extension Double {
    var signedCmText: String {
        let sign = self > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.1f", self))cm"
    }
}
