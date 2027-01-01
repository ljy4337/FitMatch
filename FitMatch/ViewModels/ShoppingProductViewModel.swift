import Foundation
import Combine
import Supabase

enum FitMatchIOSServerAuthorityState: Equatable {
    case idle
    case resolving
    case confirmed(FitMatchServerProductAuthority)
    case reviewRequired(FitMatchServerProductAuthority)
    case notComparable(FitMatchServerProductAuthority)
    case unavailable(String)

    var productLoadFailureTitle: String? {
        switch self {
        case .reviewRequired:
            return "이 상품은 분류 확인이 필요해요."
        case .notComparable:
            return "이 상품은 비교할 수 없는 상품이에요."
        case .idle, .resolving, .confirmed, .unavailable:
            return nil
        }
    }
}

enum FitMatchReviewRecoveryState: Equatable {
    case idle
    case loading
    case choosingGarment(VNextClassificationRecoveryContractDTO)
    case choosingAxis(
        VNextClassificationRecoveryContractDTO,
        VNextClassificationRecoveryGarmentGroup
    )
    case unrecoverable(VNextClassificationRecoveryContractDTO)
    case saving
    case resuming
    case failed(String)
}

private struct FitMatchClosetComparisonBatchCacheKey: Equatable {
    let targetProductID: UUID
    let comparisonGroup: FitMatchComparisonGroup
    let productSizeIDs: [UUID]
    let closetItemIDs: [UUID]
    let closetItemUpdatedAt: [Date]
    let serverCandidates: [FitMatchServerReferenceSelectionCandidate]
}

@MainActor
final class ShoppingProductViewModel: ObservableObject {
    #if targetEnvironment(simulator) && arch(x86_64)
    // Teardown has no main-actor work. Avoid the crashing Intel simulator
    // back-deployment thunk when the comparison sheet releases its model.
    nonisolated deinit {}
    #endif

    @Published var productURL = ""
    @Published var sourceType: ProductSourceType = .manual
    @Published var sourceName = "직접 입력"
    @Published var brand = ""
    @Published var productName = ""
    @Published var category: ClothingCategory = .top
    @Published var detailCategory: ClosetDetailCategory = .other
    @Published var sizeOptions: [ClothingSizeForm] = [
        ClothingSizeForm()
    ]
    @Published var recommendation: RecommendationHistory?
    @Published var errorMessage: String?
    @Published var parserNotice: String?
    @Published var isLoadingProductInfo = false
    @Published var productImageURLString: String?
    @Published var productPrice: Int?
    @Published var productCanonicalURLString: String?
    @Published var productCode: String?
    @Published var productMetadata = ProductMetadata()
    @Published var hasLoadedProductInfo = false
    @Published var measurementAvailability: ProductMeasurementAvailability = .actualMeasurements
    @Published var sizeTableRecoveryContext: SizeTableRecoveryContext?
    @Published var isAnalyzingRecoveryImage = false
    @Published var recoveryErrorMessage: String?
    @Published var recoverySelectedSizeID: UUID?
    @Published private(set) var isSavingSizeRecovery = false
    @Published var isNetworkFailure = false
    @Published var analysisPhase: ProductAnalysisPhase = .loadingProductInfo
    @Published private(set) var productAnalysisRecoveryAction: ProductAnalysisRecoveryAction?
    @Published private(set) var databaseShadowState: FitMatchDatabaseShadowState = .idle
    @Published private(set) var serverAuthorityState: FitMatchIOSServerAuthorityState = .idle {
        didSet { consumedCandidateHandoffObservationID = nil }
    }
    private var consumedCandidateHandoffObservationID: UUID?
    private var serverClosetIDsByClientID: [UUID: UUID] = [:]
    @Published private(set) var reviewRecoveryState: FitMatchReviewRecoveryState = .idle
    @Published private(set) var classificationSafetyAudit: ParsedClosetClassificationSafetyAudit = .safe
    /// Retailer-fact presence only. This never implies that the server has
    /// approved comparison readiness.
    @Published private(set) var productMeasurementPresence:
        FitMatchProductMeasurementPresence = .unknown
    /// Transient map from the exact runtime-backed display size to the three
    /// UUIDs needed by the server-first Closet mutation. It is never inferred
    /// from a visible label after runtime resolution.
    @Published private(set) var closetRegistrationIdentitiesByDisplaySizeID:
        [UUID: FitMatchClosetRegistrationServerIdentity] = [:]
    /// Exact runtime-backed display sizes for which retailer garment facts
    /// prove at least one measurement. This is presentation eligibility for
    /// Closet registration, not comparison eligibility.
    @Published private(set) var closetRegisterableDisplaySizeIDs: Set<UUID> = []
    @Published private(set) var closetComparisonBatch:
        FitMatchClosetComparisonBatchSummary?
    @Published private(set) var closetComparisonBatches:
        [FitMatchClosetComparisonBatchSummary] = []

    private let recommendationService: RecommendationService
    private let parserService: ProductURLParserService
    private let metricsRecorder: FitMatchMetricsRecording
    private let serverAuthorityCoordinator: FitMatchServerAuthorityCoordinator?
    private var activeLoadID: UUID?
    /// A foreground comparison is a separate lifecycle from product loading.
    /// It is owned by CompareFlowSheet and invalidated when that sheet, its
    /// request generation, or its authenticated user changes.
    private var activeComparisonRequestID: UUID?
    /// A one-comparison choice for an unmapped retailer category. This is not
    /// product, observation, or category-mapping authority.
    private(set) var requestedComparisonGroupCode: String?
    private var validatedSessionComparisonGroup: VNextComparisonGroupDTO?
    private var parsedProductForServerAuthority: ParsedProductInfo?
    /// Frozen once per product-load context. All transport retries and
    /// comparison authorization in that context reuse the same observed_at
    /// and exact retailer response bytes.
    private var frozenProductObservation: FitMatchProductObservationRequest?
    private var pendingSizeRecovery: FitMatchUserSizeRecoveryRequest?
    private var sizeRecoveryGeneration = UUID()
    var sizeRecoveryContextID: UUID { sizeRecoveryGeneration }
    private var parsedProductMeasurementPresence: FitMatchProductMeasurementPresence = .unknown
    /// These keys are the parser observation's source-size identities. They
    /// are intentionally matched only to runtime source_size_key values, not
    /// to rendered ProductSize labels.
    private var parsedGarmentMeasurementSourceSizeKeys = Set<String>()
    private var closetComparisonBatchCacheKey:
        FitMatchClosetComparisonBatchCacheKey?

    init(
        initialURL: String? = nil,
        recommendationService: RecommendationService? = nil,
        parserService: ProductURLParserService? = nil,
        metricsRecorder: FitMatchMetricsRecording? = nil,
        databaseProductResolver: (any FitMatchProductResolving)? = nil,
        serverAuthorityCoordinator: FitMatchServerAuthorityCoordinator? = nil
    ) {
        productURL = initialURL ?? ""
        self.recommendationService = recommendationService ?? RecommendationService()
        self.parserService = parserService ?? ProductURLParserService()
        self.metricsRecorder = metricsRecorder ?? FitMatchMetricsRecorder.shared
        if let serverAuthorityCoordinator {
            self.serverAuthorityCoordinator = serverAuthorityCoordinator
        } else if let remote = databaseProductResolver as? any FitMatchServerAuthorityRemoteServicing {
            self.serverAuthorityCoordinator = FitMatchServerAuthorityCoordinator(remote: remote)
        } else if databaseProductResolver == nil {
            self.serverAuthorityCoordinator = FitMatchServerAuthorityCoordinator()
        } else {
            // A legacy resolve-only test double cannot satisfy promotion and
            // runtime persistence. Treat it as unavailable instead of falling
            // back to a local canonical result.
            self.serverAuthorityCoordinator = nil
        }
    }

    // This view model owns only Sendable task state at teardown. Keeping the
    func beginComparisonRequest(_ requestID: UUID) {
        activeComparisonRequestID = requestID
    }

    func invalidateComparisonRequest(_ requestID: UUID? = nil) {
        guard requestID == nil || activeComparisonRequestID == requestID else {
            return
        }
        activeComparisonRequestID = nil
    }

    func isCurrentComparisonRequest(_ requestID: UUID) -> Bool {
        !Task.isCancelled && activeComparisonRequestID == requestID
    }

    private func isCurrentComparison(_ requestID: UUID?) -> Bool {
        !Task.isCancelled
            && pendingSizeRecovery == nil
            && (requestID == nil || activeComparisonRequestID == requestID)
    }

    private func isCurrentLoad(_ loadID: UUID?) -> Bool {
        !Task.isCancelled && (loadID == nil || activeLoadID == loadID)
    }

    /// Recovery errors are typed at the server/DTO boundary.  Keep malformed
    /// or unsupported contracts distinct from an actual transport failure so
    /// a server contract mismatch is never presented as a connectivity issue.
    private func reviewRecoveryRequestErrorMessage(for error: Error) -> String {
        if isRecoveryContractError(error) {
            return FitMatchFailureCopy.productServiceInspection
        }
        if isNetworkTransportError(error) {
            return FitMatchFailureCopy.transientNetwork
        }
        return FitMatchFailureCopy.productServiceInspection
    }

    private func reviewRecoverySaveErrorMessage(for error: Error) -> String {
        if isRecoveryContractError(error) {
            return FitMatchFailureCopy.productServiceInspection
        }
        if isNetworkTransportError(error) {
            return "상품 분류 선택을 저장하지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요."
        }
        if let authorityError = error as? FitMatchServerAuthorityError,
           case .classificationRecoveryRejected = authorityError {
            return authorityError.errorDescription
                ?? "상품 분류 선택을 저장하지 못했어요. 최신 상품 상태를 다시 확인해 주세요."
        }
        return FitMatchFailureCopy.productServiceInspection
    }

    private func isRecoveryContractError(_ error: Error) -> Bool {
        if error is DecodingError || error is FitMatchVNextContractError {
            return true
        }

        if let authorityError = error as? FitMatchServerAuthorityError {
            switch authorityError {
            case .classificationRecoveryUnavailable,
                 .invalidClassificationRecoveryContract,
                 .runtimeResponseMalformed,
                 .unknownClassificationStatus,
                 .inconsistentRuntimeState:
                return true
            case .unsupportedCatalogState,
                 .missingObservationForPromotion,
                 .observationIdentityMismatch,
                 .promotionRejected,
                 .promotionResponseMalformed,
                 .promotedProductMismatch,
                 .classificationRecoveryRejected,
                 .closetRuntimeUnavailable,
                 .referenceItemNotFound,
                 .localReferenceProjectionMissing,
                 .targetClassificationRequired,
                 .comparisonNotReady,
                 .unknownCandidateState,
                 .inconsistentCandidateState,
                 .comparisonBeginUnavailable,
                 .comparisonNotAuthorized,
                 .comparisonAuthorizationRejected,
                 .comparisonBeginRejected,
                 .comparisonAlreadyCompleted,
                 .comparisonBeginMalformed,
                 .comparisonContractViolation,
                 .comparisonCompletionUnavailable,
                 .comparisonCompletionRejected:
                return false
            }
        }

        if let resolverError = error as? FitMatchSupabaseProductResolverError {
            switch resolverError {
            case .invalidVNextResponse:
                return true
            case .notConfigured,
                 .authenticationRequired,
                 .vnextIdentityRequired,
                 .vnextCompletionRequired,
                 .observationRejected:
                return false
            }
        }

        return false
    }

    private func isNetworkTransportError(_ error: Error) -> Bool {
        if let retailerError = error as? FitMatchRetailerAPIResponseError {
            return retailerError.isTransient
        }
        if error is URLError {
            return true
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return true
        }
        return (nsError.userInfo[NSUnderlyingErrorKey] as? NSError)?.domain
            == NSURLErrorDomain
    }

    private func productLoadErrorMessage(for error: Error) -> String {
        if isNetworkTransportError(error) {
            return FitMatchFailureCopy.transientNetwork
        }
        if let parserError = error as? ProductURLParserError {
            return parserError.errorDescription
                ?? FitMatchFailureCopy.productServiceInspection
        }
        return FitMatchFailureCopy.productServiceInspection
    }

    private func comparisonFailureMessage(for error: Error) -> String {
        if isNetworkTransportError(error) {
            return FitMatchFailureCopy.transientNetwork
        }
        let nsError = error as NSError
        if nsError.code == 401 {
            return FitMatchFailureCopy.loginRequired
        }
        if nsError.code == 403 {
            return FitMatchFailureCopy.authorizationInspection
        }
        if let localizedError = error as? FitMatchServerAuthorityError {
            return localizedError.errorDescription
                ?? FitMatchFailureCopy.comparisonServiceInspection
        }
        if let localizedError = error as? FitMatchVNextContractError {
            return localizedError.errorDescription
                ?? FitMatchFailureCopy.comparisonServiceInspection
        }
        if let localizedError = error as? FitMatchSupabaseProductResolverError {
            return localizedError.errorDescription
                ?? FitMatchFailureCopy.comparisonServiceInspection
        }
        return FitMatchFailureCopy.comparisonServiceInspection
    }

    func addSizeOption() {
        sizeOptions.append(ClothingSizeForm())
    }

    func removeSizeOption(_ option: ClothingSizeForm) {
        guard sizeOptions.count > 1 else {
            return
        }

        sizeOptions.removeAll { $0.id == option.id }
    }

    func loadProductInfoFromURL(
        onRetailerProductLoaded: ((ShoppingProductViewModel) -> Void)? = nil
    ) async -> Bool {
        if FitMatchRequestTrace.context == nil {
            let trace = FitMatchRequestTrace.Context(
                id: UUID(),
                origin: .productLoad
            )
            return await FitMatchRequestTrace.$context.withValue(trace) {
                await loadProductInfoFromURL(
                    onRetailerProductLoaded: onRetailerProductLoaded
                )
            }
        }
        let loadID = FitMatchRequestTrace.context?.id ?? UUID()
        let startedAt = Date()
        var completionState = "취소"
#if DEBUG
        FitMatchDebugLogger.flow(
            traceID: loadID,
            stage: "상품 링크 입력",
            state: "시작",
            fields: ["입력URL": productURL]
        )
#endif
        let metricProvider = FitMatchMetricProvider.resolve(urlString: productURL)
        metricsRecorder.record(.parserAttempt(provider: metricProvider))
        activeLoadID = loadID
        serverClosetIDsByClientID.removeAll()
        databaseShadowState = .idle
        serverAuthorityState = .idle
        reviewRecoveryState = .idle
        requestedComparisonGroupCode = nil
        validatedSessionComparisonGroup = nil
        parsedProductForServerAuthority = nil
        frozenProductObservation = nil
        closetRegistrationIdentitiesByDisplaySizeID.removeAll()
        resetClosetComparisonBatch()
        resetMeasurementPresenceState()
        classificationSafetyAudit = .safe
        errorMessage = nil
        parserNotice = nil
        productAnalysisRecoveryAction = nil
        hasLoadedProductInfo = false
        productCode = nil
        productMetadata = ProductMetadata()
        sizeTableRecoveryContext = nil
        isNetworkFailure = false
        analysisPhase = .loadingProductInfo
        isLoadingProductInfo = true
        defer {
            if activeLoadID == loadID {
                activeLoadID = nil
                isLoadingProductInfo = false
            }
#if DEBUG
            FitMatchDebugLogger.duration(
                traceID: loadID,
                stage: "상품 링크 불러오기",
                startedAt: startedAt,
                state: completionState
            )
#endif
        }

#if DEBUG
        let parserStartedAt = Date()
#endif
        do {
            let parsedProduct = try await parserService.parse(
                urlString: productURL,
                onProgress: { [weak self] phase in
                    guard self?.activeLoadID == loadID else { return }
                    self?.analysisPhase = phase
                }
            )
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
#if DEBUG
            FitMatchDebugLogger.duration(
                traceID: loadID,
                stage: "쇼핑몰 수집·파싱",
                startedAt: parserStartedAt,
                state: "완료"
            )
            FitMatchDebugLogger.flow(
                traceID: loadID,
                stage: "쇼핑몰 API 데이터 수신",
                state: "완료",
                fields: parsedProduct.fitMatchDebugFields
            )
#endif
            analysisPhase = .preparingComparison
            apply(parsedProduct)
            // Publish the immutable retailer/API snapshot before server
            // ingestion and authority resolution. Link-based Closet entry can
            // render the product and its sizes immediately while the exact
            // server UUID tuple is prepared in the background.
            onRetailerProductLoaded?(self)
            let hasConfirmedComparisonAuthority = await resolveServerAuthority(
                for: parsedProduct,
                loadID: loadID
            )
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
            metricsRecorder.record(
                .parserSuccess(
                    provider: metricProvider,
                    category: FitMatchMetricMajorCategory(category: category),
                    detail: detailCategory == .other ? .catchAll : .specific,
                    measurement: FitMatchMetricMeasurementAvailability(measurementAvailability)
                )
            )
            // This legacy Bool remains a comparison-authority gate for its
            // existing callers. It is deliberately *not* the product-load
            // signal: parser facts live in hasLoadedProductInfo, while runtime
            // comparison readiness lives in serverComparisonReadiness. Link
            // Closet registration consumes those explicit states directly.
            completionState = "완료"
            return hasConfirmedComparisonAuthority
        } catch let partialError as ProductURLParserPartialError {
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
#if DEBUG
            FitMatchDebugLogger.duration(
                traceID: loadID,
                stage: "쇼핑몰 수집·파싱",
                startedAt: parserStartedAt,
                state: "일부완료"
            )
            FitMatchDebugLogger.flow(
                traceID: loadID,
                stage: "쇼핑몰 API 데이터 수신",
                state: "일부완료",
                fields: partialError.productInfo.fitMatchDebugFields.merging(
                    ["누락사유": partialError.localizedDescription],
                    uniquingKeysWith: { _, new in new }
                )
            )
#endif
            apply(partialError.productInfo)
            onRetailerProductLoaded?(self)
            _ = await resolveServerAuthority(
                for: partialError.productInfo,
                loadID: loadID
            )
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
            metricsRecorder.record(.parserFailure(provider: metricProvider, reason: .partial))
            if partialError.productInfo.sourceName == "무신사",
               partialError.productInfo.sizes.isEmpty {
                errorMessage = partialError.productInfo.parserNotice
                    ?? MusinsaParser.automaticSizeFailureNotice
            } else {
                errorMessage = partialError.productInfo.parserNotice ?? partialError.errorDescription
            }
            completionState = "부분완료"
            return false
        } catch {
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
#if DEBUG
            FitMatchDebugLogger.duration(
                traceID: loadID,
                stage: "쇼핑몰 수집·파싱",
                startedAt: parserStartedAt,
                state: "실패"
            )
            FitMatchDebugLogger.failure(
                traceID: loadID,
                stage: "상품 링크/API 해석",
                error: error,
                nextAction: "입력 URL, 쇼핑몰 응답 상태, 상품 ID 추출 로그를 확인하세요.",
                fields: ["입력URL": productURL]
            )
#endif
            let nsError = error as NSError
            isNetworkFailure = nsError.domain == NSURLErrorDomain
                || (nsError.userInfo[NSUnderlyingErrorKey] as? NSError)?.domain == NSURLErrorDomain
            metricsRecorder.record(
                .parserFailure(
                    provider: metricProvider,
                    reason: parserFailureReason(error: error, isNetworkFailure: isNetworkFailure)
                )
            )
            errorMessage = productLoadErrorMessage(for: error)
            completionState = "실패"
            return false
        }
    }

    /// Starts a new comparison from an immutable History projection only when
    /// that projection retained enough official retailer identity for the
    /// existing server resolver.  It intentionally does not reconstruct a
    /// storefront URL or reuse historical authority: current authority is
    /// resolved through the same coordinator used by normal URL entry.
    func loadProductInfoFromHistoricalProduct(
        _ historicalProduct: Product,
        preferredProductSizeID: UUID? = nil
    ) async -> Bool {
        guard let parsedProduct = historicalProduct.fitMatchStoredRetailerFactsForRecompare(),
              parsedProduct.fitMatchDatabaseResolutionRequest() != nil else {
            errorMessage = "이 비교 기록의 상품 정보를 다시 불러올 수 없어요. 상품 링크를 다시 열어 주세요."
            return false
        }

        let loadID = UUID()
        activeLoadID = loadID
        databaseShadowState = .idle
        serverAuthorityState = .idle
        reviewRecoveryState = .idle
        requestedComparisonGroupCode = nil
        validatedSessionComparisonGroup = nil
        parsedProductForServerAuthority = nil
        frozenProductObservation = nil
        closetRegistrationIdentitiesByDisplaySizeID.removeAll()
        resetClosetComparisonBatch()
        resetMeasurementPresenceState()
        classificationSafetyAudit = .safe
        errorMessage = nil
        parserNotice = nil
        productAnalysisRecoveryAction = nil
        hasLoadedProductInfo = false
        productCode = nil
        productMetadata = ProductMetadata()
        sizeTableRecoveryContext = nil
        isNetworkFailure = false
        analysisPhase = .preparingComparison
        isLoadingProductInfo = true
        defer {
            if activeLoadID == loadID {
                activeLoadID = nil
                isLoadingProductInfo = false
            }
        }

        apply(parsedProduct)
        // A retained canonical URL is presentation data, not a prerequisite
        // for the server resolver.  Do not surface the private invalid
        // placeholder used solely by the existing stored-facts request.
        productURL = historicalProduct.sourceURLString ?? ""
        productCanonicalURLString = historicalProduct.sourceURLString
        guard !Task.isCancelled, activeLoadID == loadID else { return false }
        return await resolveServerAuthority(
            for: parsedProduct,
            preferredProductSizeID: preferredProductSizeID,
            loadID: loadID
        )
    }

    func cancelProductLoading() {
        activeLoadID = nil
        activeComparisonRequestID = nil
        requestedComparisonGroupCode = nil
        validatedSessionComparisonGroup = nil
        databaseShadowState = .idle
        serverAuthorityState = .idle
        reviewRecoveryState = .idle
        parsedProductForServerAuthority = nil
        frozenProductObservation = nil
        closetRegistrationIdentitiesByDisplaySizeID.removeAll()
        resetClosetComparisonBatch()
        resetMeasurementPresenceState()
        classificationSafetyAudit = .safe
        isLoadingProductInfo = false
    }

    /// Resumes the same ZARA import after an explicit user classification.
    /// The selected category remains authoritative for this recovery attempt;
    /// the retailer's ambiguous source path must not silently overwrite it.
    func resumeZARAParsingAfterCategoryConfirmation() async -> Bool {
        let selectedCategory = category
        let selectedDetailCategory = detailCategory
        guard productAnalysisRecoveryAction == .confirmCategoryBeforeMeasurements,
              selectedCategory != .other,
              selectedDetailCategory != .other else {
            errorMessage = "상품 종류를 먼저 선택해 주세요."
            return false
        }

        let loadID = UUID()
        activeLoadID = loadID
        frozenProductObservation = nil
        errorMessage = nil
        analysisPhase = .loadingSizeChart
        isLoadingProductInfo = true
        defer {
            if activeLoadID == loadID {
                activeLoadID = nil
                isLoadingProductInfo = false
            }
        }

        do {
            let parsedProduct = try await parserService.resumeZARAParsing(
                urlString: productURL,
                confirmedCategory: selectedCategory,
                confirmedDetailCategory: selectedDetailCategory,
                onProgress: { [weak self] phase in
                    guard self?.activeLoadID == loadID else { return }
                    self?.analysisPhase = phase
                }
            )
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
            analysisPhase = .preparingComparison
            apply(parsedProduct)
            category = selectedCategory
            detailCategory = selectedDetailCategory
            productAnalysisRecoveryAction = nil
            return await resolveServerAuthority(
                for: parsedProduct,
                loadID: loadID
            )
        } catch let partialError as ProductURLParserPartialError {
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
            apply(partialError.productInfo)
            category = selectedCategory
            detailCategory = selectedDetailCategory
            productAnalysisRecoveryAction = partialError.productInfo.recoveryAction
                ?? .enterMeasurementsManually
            _ = await resolveServerAuthority(
                for: partialError.productInfo,
                loadID: loadID
            )
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
            errorMessage = partialError.productInfo.parserNotice ?? partialError.errorDescription
            return false
        } catch {
            guard !Task.isCancelled, activeLoadID == loadID else { return false }
            productAnalysisRecoveryAction = .enterMeasurementsManually
            errorMessage = productLoadErrorMessage(for: error)
            return false
        }
    }

    private func resolveServerAuthority(
        for product: ParsedProductInfo,
        preferredProductSizeID: UUID? = nil,
        loadID: UUID? = nil
    ) async -> Bool {
        guard isCurrentLoad(loadID) else { return false }
        parsedProductForServerAuthority = product
        guard let request = product.fitMatchDatabaseResolutionRequest() else {
            databaseShadowState = .skipped
            serverAuthorityState = .unavailable("retailer_identity_missing")
            errorMessage = "서버에서 확인할 상품 식별 정보가 없습니다."
            return false
        }
        guard let serverAuthorityCoordinator else {
            databaseShadowState = .unavailable
            serverAuthorityState = .unavailable("server_authority_unavailable")
            errorMessage = "서버 상품 분류를 확인할 수 없습니다."
            return false
        }

        databaseShadowState = .checking
        serverAuthorityState = .resolving
        do {
            guard let observation = frozenObservation(for: product) else {
                throw FitMatchServerAuthorityError.missingObservationForPromotion
            }
#if DEBUG
            FitMatchDebugLogger.flow(
                traceID: loadID,
                stage: "DB 상품 데이터 전송",
                state: "요청",
                fields: observation.fitMatchDebugFields
            )
#endif
            let authority = try await serverAuthorityCoordinator.resolveFreshRetailerProductAuthority(
                request: request,
                observation: observation,
                diagnosticTraceID: loadID
            )
            guard isCurrentLoad(loadID) else { return false }
            switch authority.status {
            case .confirmed:
                applyServerClassification(authority.classification)
                applyServerRuntime(
                    authority.runtime,
                    allowsCanonicalMeasurementPresence: true,
                    preferredProductSizeID: preferredProductSizeID
                )
                serverAuthorityState = .confirmed(authority)
                // Kept only as a compatibility/debug signal. It is no longer a
                // shadow decision: the server tuple below is the actual input.
                databaseShadowState = .checking
                errorMessage = nil
                return true
            case .reviewRequired:
                // REVIEW_REQUIRED still has a concrete server product/runtime.
                // Preserve its exact size identities for a possible
                // USER_EXPLICIT Closet registration; do not send parser labels
                // back to the database later.
                applyServerRuntime(
                    authority.runtime,
                    allowsCanonicalMeasurementPresence: false,
                    preferredProductSizeID: preferredProductSizeID
                )
                serverAuthorityState = .reviewRequired(authority)
                databaseShadowState = .unavailable
                if requiresComparisonGroupSelection {
                    reviewRecoveryState = .idle
                    errorMessage = nil
                    return false
                }
                reviewRecoveryState = .loading
                do {
                    let contract = try await serverAuthorityCoordinator
                        .classificationRecoveryOptions(productID: authority.productID)
                    guard isCurrentLoad(loadID) else { return false }
                    presentReviewRecovery(contract)
        } catch is CancellationError {
            return false
        } catch {
            guard isCurrentLoad(loadID) else { return false }
#if DEBUG
            FitMatchDebugLogger.failure(
                traceID: loadID,
                stage: "DB 상품 저장/그룹 판정",
                error: error,
                nextAction: "DB 전송값, observation 응답, runtime 상태와 분류 계약을 순서대로 확인하세요.",
                fields: [
                    "쇼핑몰": product.sourceName,
                    "상품ID": product.productID ?? "없음"
                ]
            )
#endif
                    let message = reviewRecoveryRequestErrorMessage(for: error)
                    reviewRecoveryState = .failed(message)
                    errorMessage = message
                }
                return false
            case .notComparable:
                applyServerRuntime(
                    authority.runtime,
                    allowsCanonicalMeasurementPresence: false,
                    preferredProductSizeID: preferredProductSizeID
                )
                serverAuthorityState = .notComparable(authority)
                databaseShadowState = .unavailable
                errorMessage = "세트 또는 비교 대상이 아닌 상품이라 비교를 진행할 수 없습니다."
                return false
            }
        } catch {
            guard isCurrentLoad(loadID) else { return false }
            databaseShadowState = .unavailable
            serverAuthorityState = .unavailable(error.localizedDescription)
            errorMessage = serverAuthorityLoadErrorMessage(for: error)
            #if DEBUG
            FitMatchDebugLogger.event(
                screen: "상품 분석",
                action: "서버 v4 분류",
                state: "안전 차단",
                details: "오류=\(error.localizedDescription), 로컬 확정 fallback=사용 안 함"
            )
            #endif
            return false
        }
    }

    private func serverAuthorityLoadErrorMessage(for error: Error) -> String {
        if error is URLError {
            return FitMatchFailureCopy.transientNetwork
        }
        let nsError = error as NSError
        if nsError.code == 401 {
            return FitMatchFailureCopy.loginRequired
        }
        if nsError.code == 403 {
            return FitMatchFailureCopy.authorizationInspection
        }
        if let authorityError = error as? FitMatchServerAuthorityError {
            return authorityError.errorDescription
                ?? FitMatchFailureCopy.productServiceInspection
        }
        if let contractError = error as? FitMatchVNextContractError {
            return contractError.errorDescription
                ?? FitMatchFailureCopy.serviceInspection
        }
        if let resolverError = error as? FitMatchSupabaseProductResolverError {
            return resolverError.errorDescription
                ?? FitMatchFailureCopy.productServiceInspection
        }
        return FitMatchFailureCopy.productServiceInspection
    }

    private func frozenObservation(
        for product: ParsedProductInfo
    ) -> FitMatchProductObservationRequest? {
        if let frozenProductObservation {
            return frozenProductObservation
        }
#if DEBUG
        let payloadStartedAt = Date()
#endif
        let observation = product.fitMatchProductObservationRequest()
#if DEBUG
        FitMatchDebugLogger.duration(
            stage: "상품 관측 payload 생성",
            startedAt: payloadStartedAt,
            state: observation == nil ? "미생성" : "완료"
        )
#endif
        frozenProductObservation = observation
        return observation
    }

    private func applyServerClassification(_ classification: FitMatchDatabaseClassification) {
        if let categoryCode = classification.categoryCode {
            category = ClothingCategory.fromTaxonomyCode(categoryCode)
        }
        if let detailCode = Self.closetDetailCode(for: classification) {
            detailCategory = ClosetDetailCategory.fromTaxonomyCode(detailCode)
        }
    }

    /// DB vNext exposes the garment identity and its length axis separately.
    /// Closet registration needs one active app detail code, so consume the
    /// first code from that same server tuple that is valid for its category.
    /// No parser/local classification is used as server authority.
    private static func closetDetailCode(
        for classification: FitMatchDatabaseClassification
    ) -> String? {
        guard let categoryCode = classification.categoryCode else { return nil }
        return [classification.detailCode, classification.lengthCode]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first {
                !$0.isEmpty
                    && FitMatchTaxonomyProvider.shared.isValidDetail(
                        $0,
                        for: categoryCode
                    )
            }
    }

    /// A retailer observation and the runtime read are separate server calls.
    /// If the first read still reports REVIEW_REQUIRED immediately after a
    /// successful observation, read current authority once more before a link
    /// registration is prepared. This is runtime-only: it never rebuilds or
    /// resubmits the frozen retailer payload.
    @discardableResult
    func refreshLinkRegistrationAuthorityIfNeeded() async -> Bool {
        guard case .reviewRequired(let previousAuthority) = serverAuthorityState,
              frozenProductObservation?.payload.retailerAPIEvidence?.jsonValue != nil,
              let parsedProduct = parsedProductForServerAuthority,
              let request = parsedProduct.fitMatchDatabaseResolutionRequest(),
              let serverAuthorityCoordinator else {
            return hasServerConfirmedAuthority
        }

        do {
            let authority = try await serverAuthorityCoordinator.refreshProductAuthority(
                request: request,
                expectedProductID: previousAuthority.productID,
                sourceObservationID: previousAuthority.sourceObservationID
            )
            try Task.checkCancellation()
            switch authority.status {
            case .confirmed:
                applyServerClassification(authority.classification)
                applyServerRuntime(
                    authority.runtime,
                    allowsCanonicalMeasurementPresence: true
                )
                serverAuthorityState = .confirmed(authority)
                reviewRecoveryState = .idle
                databaseShadowState = .checking
                errorMessage = nil
                return true
            case .reviewRequired:
                applyServerRuntime(
                    authority.runtime,
                    allowsCanonicalMeasurementPresence: false
                )
                serverAuthorityState = .reviewRequired(authority)
                return false
            case .notComparable:
                applyServerRuntime(
                    authority.runtime,
                    allowsCanonicalMeasurementPresence: false
                )
                serverAuthorityState = .notComparable(authority)
                return false
            }
        } catch is CancellationError {
            return false
        } catch {
            // Keep the already validated first runtime result. A refresh
            // failure must not turn a loaded product into a different state.
            return false
        }
    }

    private func applyServerRuntime(
        _ runtime: FitMatchProductRuntimeResponse,
        allowsCanonicalMeasurementPresence: Bool,
        preferredProductSizeID: UUID? = nil,
        preservesRetailerDisplayIdentity: Bool = true
    ) {
        let retailerDisplayIDsBySizeKey = Dictionary(
            grouping: sizeOptions,
            by: { ParsedProductSizeNormalizer.normalizedSizeKey(for: $0.sizeName) }
        ).compactMapValues { matches in
            matches.count == 1 ? matches[0].id : nil
        }
        closetRegistrationIdentitiesByDisplaySizeID.removeAll()
        closetRegisterableDisplaySizeIDs.removeAll()
        var hasConfirmedCanonicalMeasurement = false

        if let exact = runtime.vnext, exact.found {
            guard let variant = selectedRuntimeVariant(
                in: exact,
                observationVariantID: observationVariantID,
                preferredProductSizeID: preferredProductSizeID
            ) else {
                // vNext is the production identity contract. If its exact
                // relationship is unavailable or ambiguous, never fall
                // through to a legacy projection and invent a variant.
                return
            }
            sizeOptions = variant.sizes.enumerated().map { index, size in
                let canonicalRecords = size.canonicalMeasurements.measurements.compactMap {
                    measurement -> ParsedMeasurement? in
                    guard measurement.value.isFinite, measurement.value > 0 else { return nil }
                    let projection = FitMatchCanonicalMeasurementCode.projection(
                        for: measurement.measurementCode,
                        basisCode: measurement.basisCode
                    )
                    // Preserve unfamiliar future server facts as records too,
                    // but never assign them a local comparison/display axis.
                    let code = projection?.localCode
                        ?? Self.runtimeMeasurementCode(
                            for: measurement.measurementCode,
                            basisCode: measurement.basisCode
                        )
                        ?? .unknown
                    let displayKind = projection?.displayKind
                        ?? Self.displayKind(for: code)
                        ?? .unknown
                    let hasKnownLocalProjection = code != .unknown
                        && code != .legacyUnknown
                    let isUserRecovery = measurement.resolutionPath == "USER_OCR"
                        || measurement.resolutionPath == "USER_MANUAL"
                    return ParsedMeasurement(
                        value: measurement.value,
                        unit: .centimeter,
                        unitRawValue: measurement.unitCode,
                        measurementCode: code,
                        displayKind: displayKind,
                        methodSource: isUserRecovery ? "user_size_recovery" : "fitmatch_vnext_runtime",
                        methodProfile: exact.product?.resolverVersion,
                        inputSource: isUserRecovery ? .transcribedSizeChart : .importedSizeChart,
                        standardVersion: nil,
                        mappingVersion: exact.product?.resolverVersion
                            ?? "fitmatch-vnext-runtime-v1",
                        rawCode: measurement.sourceMeasurementCode,
                        rawLabel: (isUserRecovery ? measurement.rawLabel : nil) ?? measurement.sourceMeasurementCode
                            ?? measurement.measurementCode,
                        rawInfo: measurement.basisCode,
                        rawValueText: (isUserRecovery ? measurement.rawValueText : nil) ?? String(measurement.value),
                        evidenceLevel: isUserRecovery ? .fitmatchDefined : .officialText,
                        semanticStatus: hasKnownLocalProjection ? .mapped : .unknownDefinition,
                        canonicalMeasurementCode: measurement.measurementCode
                    )
                }
                let retailerRecords = retailerMeasurementRecords(
                    sourceSizeKey: size.sourceSizeKey,
                    sizeLabel: size.sizeLabel
                )
                let parsedRecords = size.recoveryRequestID != nil
                    ? canonicalRecords + retailerRecords
                    : Self.registrationPresentationMeasurementRecords(
                    runtimeRecords: canonicalRecords,
                    retailerRecords: retailerRecords
                )
                // Runtime canonical facts remain useful for CONFIRMED products
                // even when an unfamiliar server measurement code has no
                // current display adapter.  This is only a presence fact;
                // comparison still consumes the server policy/records.
                let hasCanonicalMeasurement = size.canonicalMeasurements
                    .semanticConflictCount == 0
                    && size.canonicalMeasurements.measurements.contains {
                        $0.value.isFinite && $0.value > 0
                    }
                hasConfirmedCanonicalMeasurement = hasConfirmedCanonicalMeasurement
                    || hasCanonicalMeasurement
                var form = Self.makeSizeForm(
                    from: ParsedProductSize(
                        id: size.id,
                        name: size.sizeLabel,
                        measurements: GarmentMeasurements(
                            shoulder: 0,
                            chest: 0,
                            totalLength: 0,
                            sleeveLength: 0
                        ),
                        measurementRecords: parsedRecords,
                        availabilityStatus: size.availability.status,
                        availabilityObservedAt: Self.decodeRuntimeDate(
                            size.availability.observedAt
                        ),
                        availabilityValidUntil: Self.decodeRuntimeDate(
                            size.availability.validUntil
                        ),
                        availabilityEvidence: size.availability.evidenceFingerprint.map {
                            ["evidence_fingerprint": $0]
                        } ?? [:]
                    ),
                    displayOrder: index,
                    allowsStandardSizeFallback: false
                )
                let sourceSizeKey = normalizedSourceSizeKey(size.sourceSizeKey)
                    ?? normalizedSourceSizeKey(size.sizeLabel)
                form.id = preservesRetailerDisplayIdentity
                    ? (sourceSizeKey.flatMap { retailerDisplayIDsBySizeKey[$0] } ?? size.id) : size.id
                // A user's recovered size is not an official retailer size
                // eligible for the linked Closet registration contract.
                if size.identityKind != "USER_RECOVERY" {
                    closetRegistrationIdentitiesByDisplaySizeID[form.id] =
                        FitMatchClosetRegistrationServerIdentity(
                            productID: runtime.product.productID,
                            productVariantID: variant.id,
                            productSizeID: size.id
                        )
                }
                if size.recoveryRequestID == nil,
                   hasRegistrationMeasurement(sourceSizeKey: size.sourceSizeKey, sizeLabel: size.sizeLabel,
                                              canonical: allowsCanonicalMeasurementPresence && hasCanonicalMeasurement) {
                    closetRegisterableDisplaySizeIDs.insert(form.id)
                }
                return form
            }
            reconcileProductMeasurementPresence(
                hasConfirmedCanonicalMeasurement: allowsCanonicalMeasurementPresence
                    && hasConfirmedCanonicalMeasurement
            )
            return
        }

        // The vNext object is the normal production contract. Keep the legacy
        // runtime adapter only for pre-vNext fixtures/rows that already expose
        // an explicit variant/size relationship; it never matches labels.
        guard let variant = selectedLegacyRuntimeVariant(
            in: runtime,
            observationVariantID: observationVariantID,
            preferredProductSizeID: preferredProductSizeID
        ) else {
            return
        }
        sizeOptions = variant.sizes.enumerated().map { index, size in
            let canonicalRecords = size.measurements.compactMap {
                measurement -> ParsedMeasurement? in
                guard let rawCode = measurement.measurementCode else { return nil }
                let value = measurement.normalizedValue ?? measurement.rawValue
                guard value.isFinite, value > 0 else { return nil }
                let projection = FitMatchCanonicalMeasurementCode.projection(
                    for: rawCode,
                    basisCode: measurement.comparisonBasis
                )
                guard let code = projection?.localCode
                    ?? Self.runtimeMeasurementCode(for: rawCode),
                      let displayKind = projection?.displayKind
                    ?? Self.displayKind(for: code) else {
                    return nil
                }
                let hasKnownLocalProjection = code != .unknown
                    && code != .legacyUnknown
                return ParsedMeasurement(
                    value: value,
                    unit: .centimeter,
                    unitRawValue: measurement.normalizedUnit ?? measurement.rawUnit,
                    measurementCode: code,
                    displayKind: displayKind,
                    methodSource: "fitmatch_runtime",
                    methodProfile: measurement.policyVersion,
                    inputSource: .importedSizeChart,
                    standardVersion: nil,
                    mappingVersion: measurement.policyVersion
                        ?? "fitmatch-runtime-v1",
                    rawCode: rawCode,
                    rawLabel: measurement.rawLabel,
                    rawInfo: measurement.comparisonBasis,
                    rawValueText: String(measurement.rawValue),
                    evidenceLevel: .officialText,
                    semanticStatus: hasKnownLocalProjection ? .mapped : .unknownDefinition,
                    canonicalMeasurementCode: projection?.canonicalCode
                )
            }
            let parsedRecords = Self.registrationPresentationMeasurementRecords(
                runtimeRecords: canonicalRecords,
                retailerRecords: retailerMeasurementRecords(
                    sourceSizeKey: size.externalSizeID,
                    sizeLabel: size.sizeLabel
                )
            )
            let hasCanonicalMeasurement = size.measurements.contains { measurement in
                let value = measurement.normalizedValue ?? measurement.rawValue
                return value.isFinite && value > 0
            }
            hasConfirmedCanonicalMeasurement = hasConfirmedCanonicalMeasurement
                || hasCanonicalMeasurement
            var form = Self.makeSizeForm(
                from: ParsedProductSize(
                    id: size.productSizeID,
                    name: size.sizeLabel,
                    measurements: GarmentMeasurements(
                        shoulder: 0,
                        chest: 0,
                        totalLength: 0,
                        sleeveLength: 0
                    ),
                    measurementRecords: parsedRecords,
                    availabilityStatus: size.stockStatus
                ),
                displayOrder: index,
                allowsStandardSizeFallback: false
            )
            let sourceSizeKey = normalizedSourceSizeKey(size.externalSizeID)
                ?? normalizedSourceSizeKey(size.sizeLabel)
            form.id = sourceSizeKey.flatMap { retailerDisplayIDsBySizeKey[$0] }
                ?? size.productSizeID
            closetRegistrationIdentitiesByDisplaySizeID[form.id] =
                FitMatchClosetRegistrationServerIdentity(
                    productID: runtime.product.productID,
                    productVariantID: variant.variantID,
                    productSizeID: size.productSizeID
                )
            if hasRegistrationMeasurement(sourceSizeKey: size.externalSizeID, sizeLabel: size.sizeLabel,
                                          canonical: allowsCanonicalMeasurementPresence && hasCanonicalMeasurement) {
                closetRegisterableDisplaySizeIDs.insert(form.id)
            }
            return form
        }
        reconcileProductMeasurementPresence(
            hasConfirmedCanonicalMeasurement: allowsCanonicalMeasurementPresence
                && hasConfirmedCanonicalMeasurement
        )
    }

    private func hasRegistrationMeasurement(sourceSizeKey: String?, sizeLabel: String, canonical: Bool) -> Bool {
        if let product = parsedProductForServerAuthority, product.sourceName == TopTenParser.name {
            guard let size = TopTenParser.observedSize(in: product, sku: sourceSizeKey, label: sizeLabel),
                  product.measurementAvailability == .actualMeasurements else { return false }
            return FitMatchGarmentMeasurementPresence.hasAnyMeasurement(in: size)
        }
        guard let normalized = normalizedSourceSizeKey(sourceSizeKey) else { return canonical }
        return parsedGarmentMeasurementSourceSizeKeys.contains(normalized) || canonical
    }

    /// Use the same source key that was sent in the observation. TopTen
    /// uses an option SKU. Other retailers use a normalized size identity.
    private func retailerMeasurementRecords(
        sourceSizeKey: String?,
        sizeLabel: String
    ) -> [ParsedMeasurement] {
        guard let parsedProductForServerAuthority else { return [] }
        if parsedProductForServerAuthority.sourceName == TopTenParser.name {
            return TopTenParser.observedSize(in: parsedProductForServerAuthority, sku: sourceSizeKey,
                                             label: sizeLabel)?.measurementRecords ?? []
        }
        let runtimeKey = normalizedSourceSizeKey(sourceSizeKey)
            ?? normalizedSourceSizeKey(sizeLabel)
        guard let runtimeKey else { return [] }
        let matches = parsedProductForServerAuthority.sizes.filter {
            normalizedSourceSizeKey($0.name) == runtimeKey
        }
        guard matches.count == 1 else { return [] }
        return matches[0].measurementRecords
    }

    /// Presentation keeps the exact retailer snapshot whenever it exists.
    /// Runtime rows are canonical projections, not a substitute for original
    /// provider facts, and therefore cannot coalesce distinct raw rows.
    static func mergedPresentationMeasurementRecords(
        runtimeRecords: [ParsedMeasurement],
        retailerRecords: [ParsedMeasurement]
    ) -> [ParsedMeasurement] {
        retailerRecords.isEmpty ? runtimeRecords : retailerRecords
    }

    /// Closet registration displays and submits the exact retailer/API row
    /// that the user reviewed. Runtime canonical records are only a fallback
    /// for older server rows whose matching retailer row was unavailable;
    /// they never replace a captured API value or label.
    static func registrationPresentationMeasurementRecords(
        runtimeRecords: [ParsedMeasurement],
        retailerRecords: [ParsedMeasurement]
    ) -> [ParsedMeasurement] {
        retailerRecords.isEmpty ? runtimeRecords : retailerRecords
    }

    private func normalizedSourceSizeKey(_ sourceSizeKey: String?) -> String? {
        guard let sourceSizeKey else { return nil }
        let normalized = ParsedProductSizeNormalizer.normalizedSizeKey(for: sourceSizeKey)
        return normalized.isEmpty ? nil : normalized
    }

    private func reconcileProductMeasurementPresence(
        hasConfirmedCanonicalMeasurement: Bool
    ) {
        guard hasConfirmedCanonicalMeasurement else {
            productMeasurementPresence = parsedProductMeasurementPresence
            return
        }
        // A CONFIRMED runtime's canonical record can prove actual garment
        // presence when parser evidence was incomplete. It never changes
        // comparison readiness and it is intentionally unavailable to a
        // REVIEW_REQUIRED registration decision.
        productMeasurementPresence = .available
    }

    private func resetMeasurementPresenceState() {
        sizeRecoveryGeneration = UUID()
        pendingSizeRecovery = nil
        recoverySelectedSizeID = nil
        productMeasurementPresence = .unknown
        parsedProductMeasurementPresence = .unknown
        parsedGarmentMeasurementSourceSizeKeys.removeAll()
        closetRegisterableDisplaySizeIDs.removeAll()
    }

    private func resetClosetComparisonBatch() {
        closetComparisonBatch = nil
        closetComparisonBatches = []
        closetComparisonBatchCacheKey = nil
    }

    private func captureParsedMeasurementPresence(from parsedProduct: ParsedProductInfo) {
        let presence = FitMatchGarmentMeasurementPresence.presence(for: parsedProduct)
        parsedProductMeasurementPresence = presence
        productMeasurementPresence = presence
        parsedGarmentMeasurementSourceSizeKeys.removeAll()

        // SKU-backed observations are verified on the original parser row.
        guard parsedProduct.sourceName != TopTenParser.name,
              parsedProduct.measurementAvailability == .actualMeasurements else {
            return
        }
        for size in parsedProduct.sizes where FitMatchGarmentMeasurementPresence
            .hasAnyMeasurement(in: size) {
            guard let key = normalizedSourceSizeKey(size.name) else { continue }
            parsedGarmentMeasurementSourceSizeKeys.insert(key)
        }
    }

    private var observationVariantID: String? {
        guard let value = frozenProductObservation?
            .payload.variants.first?.externalVariantID else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // `__default__` is an observation placeholder used when UNIQLO or
        // MUSINSA supplies no explicit variant identity. It is not a retailer
        // option key and must not conflict with the server's single concrete
        // variant. ZARA continues to carry its real catentryID here.
        return trimmed.isEmpty || trimmed == "__default__" ? nil : trimmed
    }

    private func selectedRuntimeVariant(
        in runtime: VNextProductRuntimeDTO,
        observationVariantID: String?,
        preferredProductSizeID: UUID?
    ) -> VNextRuntimeVariantDTO? {
        // A completed Result's product_size_id is a stronger exact identity
        // than an observation variant hint. It is the only safe way to replay
        // a historical Result whose variant key was not retained.
        if let preferredProductSizeID {
            let matches = runtime.variants.filter { variant in
                variant.sizes.contains { $0.id == preferredProductSizeID }
            }
            guard matches.count <= 1 else { return nil }
            if let exact = matches.first {
                if let observationVariantID,
                   exact.sourceVariantKey != observationVariantID {
                    // An exact-ID/variant-key disagreement is a contract
                    // conflict, never a reason to revive a label fallback.
                    return nil
                }
                return exact
            }
        }
        if let observationVariantID {
            return runtime.variants.first {
                $0.sourceVariantKey == observationVariantID
            }
        }
        if runtime.variants.count == 1 {
            return runtime.variants[0]
        }
        return nil
    }

    private func selectedLegacyRuntimeVariant(
        in runtime: FitMatchProductRuntimeResponse,
        observationVariantID: String?,
        preferredProductSizeID: UUID?
    ) -> FitMatchRuntimeVariant? {
        if let preferredProductSizeID {
            let matches = runtime.variants.filter { variant in
                variant.sizes.contains { $0.productSizeID == preferredProductSizeID }
            }
            guard matches.count <= 1 else { return nil }
            if let exact = matches.first {
                if let observationVariantID,
                   exact.externalVariantID != observationVariantID {
                    return nil
                }
                return exact
            }
        }
        if let observationVariantID {
            return runtime.variants.first {
                $0.externalVariantID == observationVariantID
            }
        }
        if runtime.variants.count == 1 {
            return runtime.variants[0]
        }
        return nil
    }

    private static func displayKind(for code: MeasurementCode) -> MeasurementDisplayKind? {
        code.presentationDisplayKind
    }

    /// Converts the server's provider-independent measurement vocabulary into
    /// the app's method-specific storage vocabulary. The server remains the
    /// semantic authority; this is only a lossless transport adapter used by
    /// Closet registration and comparison product construction.
    static func runtimeMeasurementCode(
        for code: String,
        basisCode: String? = nil
    ) -> MeasurementCode? {
        if let projection = FitMatchCanonicalMeasurementCode.projection(
            for: code,
            basisCode: basisCode
        ) {
            return projection.localCode
        }
        if let exact = MeasurementCode(rawValue: code) {
            return exact
        }
        switch code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "body_length": return .bodyLengthBackNeckToHem
        case "inseam": return .pantsInseamCrotchToHem
        case "foot_length": return .footLengthHeelToToe
        default: return nil
        }
    }

    private static func decodeRuntimeDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    var hasServerConfirmedAuthority: Bool {
        if case .confirmed = serverAuthorityState { return true }
        return false
    }

    var closetRegistrationServerContext: FitMatchClosetRegistrationServerContext {
        switch serverAuthorityState {
        case .confirmed(let authority):
            return FitMatchClosetRegistrationServerContext(
                classificationState: .confirmed,
                categoryCode: authority.classification.categoryCode,
                detailCode: Self.closetDetailCode(for: authority.classification),
                comparisonGroupCode: authority.runtime.vnext?.comparisonGroup?.groupCode,
                sourceObservationID: authority.sourceObservationID,
                identitiesByDisplaySizeID: closetRegistrationIdentitiesByDisplaySizeID,
                registerableDisplaySizeIDs: closetRegisterableDisplaySizeIDs
            )
        case .reviewRequired(let authority):
            return FitMatchClosetRegistrationServerContext(
                classificationState: .reviewRequired,
                comparisonGroupCode: authority.runtime.vnext?.comparisonGroup?.groupCode,
                sourceObservationID: authority.sourceObservationID,
                identitiesByDisplaySizeID: closetRegistrationIdentitiesByDisplaySizeID,
                registerableDisplaySizeIDs: closetRegisterableDisplaySizeIDs
            )
        case .notComparable:
            return FitMatchClosetRegistrationServerContext(
                classificationState: .notApplicable
            )
        case .idle, .resolving:
            return FitMatchClosetRegistrationServerContext(
                classificationState: .preparing
            )
        case .unavailable:
            return FitMatchClosetRegistrationServerContext(
                classificationState: .unavailable
            )
        }
    }

    var serverComparisonReadiness: FitMatchServerComparisonReadiness? {
        pendingSizeRecovery == nil ? confirmedServerAuthority?.comparisonReadiness : .measurementsRequired
    }

    var hasServerComparisonReadyAuthority: Bool {
        pendingSizeRecovery == nil && confirmedServerAuthority?.comparisonReadiness.isReady == true
    }

    var hasActiveUserExplicitClassification: Bool {
        guard case .confirmed(let authority) = serverAuthorityState else {
            return false
        }
        return authority.classification.authorityStatus == "user_explicit"
            && authority.runtime.vnext?.effectiveClassification?
                .isPersonalComparisonAuthority == true
    }

    var reviewRecoveryContract: VNextClassificationRecoveryContractDTO? {
        switch reviewRecoveryState {
        case .choosingGarment(let contract),
             .choosingAxis(let contract, _),
             .unrecoverable(let contract):
            return contract
        case .idle, .loading, .saving, .resuming, .failed:
            return nil
        }
    }

    var isReviewRecoverySaving: Bool {
        switch reviewRecoveryState {
        case .saving, .resuming: true
        default: false
        }
    }

    var hasServerReviewRequiredAuthority: Bool {
        if case .reviewRequired = serverAuthorityState { return true }
        return false
    }

    var requiresComparisonGroupSelection: Bool {
        guard case .reviewRequired(let authority) = serverAuthorityState,
              authority.runtime.vnext?.comparisonGroup?.groupCode == nil,
              authority.classification.authorityStatus != "not_applicable" else {
            return false
        }
        return true
    }

    func selectComparisonGroupForCurrentComparison(_ group: FitMatchComparisonGroup) {
        guard requestedComparisonGroupCode != group.rawValue else { return }
        activeComparisonRequestID = nil
        requestedComparisonGroupCode = group.rawValue
        validatedSessionComparisonGroup = nil
        resetClosetComparisonBatch()
    }

    var hasServerValidatedSessionComparisonContext: Bool {
        guard let requestedComparisonGroupCode,
              let context = validatedSessionComparisonGroup else { return false }
        return context.groupCode == requestedComparisonGroupCode
            && context.source == "SESSION_USER_SELECTED"
            && context.authorityFingerprint?.isEmpty == false
    }

    @discardableResult
    func beginReviewRecoveryReselection() async -> Bool {
        guard !Task.isCancelled else { return false }
        guard case .confirmed(let authority) = serverAuthorityState,
              authority.classification.authorityStatus == "user_explicit",
              authority.runtime.vnext?.effectiveClassification?
                .isPersonalComparisonAuthority == true,
              let coordinator = serverAuthorityCoordinator else {
            errorMessage = "현재 개인 분류를 다시 확인할 수 없습니다."
            return false
        }

        reviewRecoveryState = .loading
        errorMessage = nil
        do {
            let contract = try await coordinator.classificationRecoveryOptions(
                productID: authority.productID
            )
            guard !Task.isCancelled else { return false }
            guard contract.isSafelyRecoverable else {
                reviewRecoveryState = .unrecoverable(contract)
                errorMessage = "이 상품은 현재 안전한 선택지로 다시 분류할 수 없습니다."
                return false
            }
            presentReviewRecovery(contract)
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard !Task.isCancelled else { return false }
            let message = reviewRecoveryRequestErrorMessage(for: error)
            if let parsedProduct = parsedProductForServerAuthority {
                _ = await resolveServerAuthority(for: parsedProduct)
                guard !Task.isCancelled else { return false }
            }
            reviewRecoveryState = .failed(message)
            errorMessage = message
            return false
        }
    }

    @discardableResult
    func selectReviewRecoveryGarment(
        _ requestedGroup: VNextClassificationRecoveryGarmentGroup
    ) -> VNextClassificationRecoveryCandidateDTO? {
        guard case .choosingGarment(let contract) = reviewRecoveryState,
              let group = contract.garmentGroups.first(where: {
                  $0.garmentTypeCode == requestedGroup.garmentTypeCode
              }),
              group == requestedGroup else {
            errorMessage = "서버 상품 분류 선택지를 다시 불러와 주세요."
            return nil
        }

        if group.candidates.count == 1 {
            return group.candidates[0]
        }

        reviewRecoveryState = .choosingAxis(contract, group)
        errorMessage = nil
        return nil
    }

    func returnToReviewRecoveryGarmentSelection() {
        guard case .choosingAxis(let contract, _) = reviewRecoveryState else {
            return
        }
        reviewRecoveryState = .choosingGarment(contract)
        errorMessage = nil
    }

    @discardableResult
    func confirmReviewRecovery(
        _ candidate: VNextClassificationRecoveryCandidateDTO
    ) async -> Bool {
        guard !Task.isCancelled else { return false }
        let contract: VNextClassificationRecoveryContractDTO
        let permittedCandidates: [VNextClassificationRecoveryCandidateDTO]
        switch reviewRecoveryState {
        case .choosingGarment(let currentContract):
            guard let group = currentContract.garmentGroups.first(where: {
                $0.garmentTypeCode == candidate.garmentTypeCode
            }), group.candidates.count == 1 else {
                errorMessage = "상품 종류를 먼저 선택해 주세요."
                return false
            }
            contract = currentContract
            permittedCandidates = group.candidates
        case .choosingAxis(let currentContract, let group):
            contract = currentContract
            permittedCandidates = group.candidates
        case .idle, .loading, .unrecoverable, .saving, .resuming, .failed:
            errorMessage = "서버 상품 분류 선택지를 다시 불러와 주세요."
            return false
        }

        guard permittedCandidates.contains(candidate),
              let coordinator = serverAuthorityCoordinator,
              let parsedProduct = parsedProductForServerAuthority,
              let request = parsedProduct.fitMatchDatabaseResolutionRequest() else {
            errorMessage = "서버 상품 분류 선택지를 다시 불러와 주세요."
            return false
        }
        let expectedRevision: Int = {
            switch serverAuthorityState {
            case .confirmed(let authority), .reviewRequired(let authority):
                return authority.runtime.vnext?.effectiveClassification?
                    .overrideRevision ?? 0
            case .idle, .resolving, .notComparable, .unavailable:
                return 0
            }
        }()

        reviewRecoveryState = .saving
        errorMessage = nil
        do {
            _ = try await coordinator.setUserProductClassification(
                contract: contract,
                candidate: candidate,
                expectedRevision: expectedRevision
            )
            guard !Task.isCancelled else { return false }
            reviewRecoveryState = .resuming
            let authority = try await coordinator.refreshProductAuthority(
                request: request,
                expectedProductID: contract.productID
            )
            guard !Task.isCancelled else { return false }
            guard authority.status == .confirmed,
                  authority.classification.authorityStatus == "user_explicit" else {
                throw FitMatchServerAuthorityError.classificationRecoveryRejected(
                    "runtime_did_not_return_user_explicit_authority"
                )
            }
            applyServerClassification(authority.classification)
            applyServerRuntime(
                authority.runtime,
                allowsCanonicalMeasurementPresence: true
            )
            serverAuthorityState = .confirmed(authority)
            databaseShadowState = .checking
            reviewRecoveryState = .idle
            errorMessage = nil
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard !Task.isCancelled else { return false }
            let message = reviewRecoverySaveErrorMessage(for: error)
            if let parsedProduct = parsedProductForServerAuthority {
                _ = await resolveServerAuthority(for: parsedProduct)
                guard !Task.isCancelled else { return false }
                if hasActiveUserExplicitClassification {
                    _ = await beginReviewRecoveryReselection()
                    guard !Task.isCancelled else { return false }
                } else if reviewRecoveryContract == nil {
                    reviewRecoveryState = .failed(message)
                }
            } else {
                reviewRecoveryState = .failed(message)
            }
            errorMessage = message
            return false
        }
    }

    private func presentReviewRecovery(
        _ contract: VNextClassificationRecoveryContractDTO
    ) {
        guard contract.isSafelyRecoverable else {
            reviewRecoveryState = .unrecoverable(contract)
            errorMessage = "이 상품은 아직 정확하게 분류하기 어려워요. 현재는 비교할 수 없습니다."
            return
        }

        if contract.garmentGroups.count == 1,
           let group = contract.garmentGroups.first,
           group.candidates.count > 1 {
            reviewRecoveryState = .choosingAxis(contract, group)
        } else {
            reviewRecoveryState = .choosingGarment(contract)
        }
        errorMessage = nil
    }

    @discardableResult
    func clearReviewRecovery() async -> Bool {
        guard !Task.isCancelled else { return false }
        guard case .confirmed(let authority) = serverAuthorityState,
              authority.classification.authorityStatus == "user_explicit",
              let revision = authority.runtime.vnext?.effectiveClassification?
                .overrideRevision,
              let coordinator = serverAuthorityCoordinator,
              let parsedProduct = parsedProductForServerAuthority else {
            return false
        }
        reviewRecoveryState = .saving
        errorMessage = nil
        do {
            _ = try await coordinator.clearUserProductClassification(
                productID: authority.productID,
                expectedRevision: revision
            )
            guard !Task.isCancelled else { return false }
            reviewRecoveryState = .idle
            _ = await resolveServerAuthority(for: parsedProduct)
            guard !Task.isCancelled else { return false }
            switch serverAuthorityState {
            case .reviewRequired, .confirmed, .notComparable:
                return true
            case .idle, .resolving, .unavailable:
                return false
            }
        } catch {
            guard !Task.isCancelled else { return false }
            reviewRecoveryState = .idle
            errorMessage = isNetworkTransportError(error)
                ? FitMatchFailureCopy.transientNetwork
                : FitMatchFailureCopy.productServiceInspection
            return false
        }
    }

    private var confirmedServerAuthority: FitMatchServerProductAuthority? {
        guard case .confirmed(let authority) = serverAuthorityState else { return nil }
        return authority
    }

    private var reviewRequiredServerAuthority: FitMatchServerProductAuthority? {
        guard case .reviewRequired(let authority) = serverAuthorityState else { return nil }
        return authority
    }

    /// The automatic fit analysis needs the exact observed variant even when
    /// the direct-comparison endpoints cannot authorize a single Closet item.
    var fitDecisionTarget: FitMatchFitDecisionTarget? {
        guard let authority = confirmedServerAuthority
                ?? (requestedComparisonGroupCode == nil ? nil : reviewRequiredServerAuthority),
              let runtime = authority.runtime.vnext, let product = runtime.product,
              product.id == authority.productID,
              !["shoes", "accessories"].contains(product.categoryCode ?? ""),
              let variant = selectedRuntimeVariant(in: runtime, observationVariantID: observationVariantID,
                                                   preferredProductSizeID: nil),
              !variant.sizes.isEmpty else { return nil }
        let group = requestedComparisonGroupCode ?? runtime.comparisonGroup?.groupCode
        return .init(productID: product.id, groupCode: group, requestedGroup: requestedComparisonGroupCode,
                     variant: variant, singleVariant: runtime.variants.count == 1)
    }

    /// Fetches the complete DB-issued reference plan. Local Closet rows are
    /// only a projection for the UI, so a missing projection is fail-closed
    /// rather than an opportunity to choose a different representative item.
    func loadServerReferenceSelectionPlan(
        localClientItemIDs: Set<UUID>,
        comparisonRequestID: UUID? = nil
    ) async -> FitMatchServerReferenceSelectionPlan? {
        guard isCurrentComparison(comparisonRequestID) else { return nil }
        guard let authority = confirmedServerAuthority
            ?? (requestedComparisonGroupCode == nil ? nil : reviewRequiredServerAuthority) else {
            errorMessage = "서버에서 상품 분류를 확정하지 못해 비교할 수 없습니다."
            return nil
        }
        guard requestedComparisonGroupCode != nil
                || authority.comparisonReadiness.isReady else {
            errorMessage = authority.comparisonReadiness.userMessage
            return nil
        }
        guard let coordinator = serverAuthorityCoordinator,
              let product = parsedProductForServerAuthority,
              let request = product.fitMatchDatabaseResolutionRequest() else {
            errorMessage = FitMatchComparisonBlockReason.serverUnavailable.userMessage
            return nil
        }
        // A one-use handoff, not a cross-request authority cache. A retry
        // fetches current runtime again even when the first plan failed.
        let preparedTarget: FitMatchServerProductAuthority?
        if let observationID = authority.sourceObservationID,
           observationID != consumedCandidateHandoffObservationID {
            preparedTarget = authority
            consumedCandidateHandoffObservationID = observationID
        } else {
            preparedTarget = nil
        }
        do {
            let plan = try await coordinator.referenceSelectionPlan(
                targetRequest: request,
                targetObservation: frozenObservation(for: product),
                localClientItemIDs: localClientItemIDs,
                requestedComparisonGroupCode: requestedComparisonGroupCode,
                preparedTarget: preparedTarget
            )
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            serverClosetIDsByClientID = Dictionary(
                uniqueKeysWithValues: plan.candidates.map { ($0.clientItemID, $0.closetItemID) }
            )
            if let requestedComparisonGroupCode {
                guard plan.targetComparisonGroupCode == requestedComparisonGroupCode,
                      plan.targetComparisonGroup?.source == "SESSION_USER_SELECTED" else {
                    errorMessage = FitMatchComparisonBlockReason.serverUnavailable.userMessage
                    return nil
                }
                validatedSessionComparisonGroup = plan.targetComparisonGroup
            } else {
                validatedSessionComparisonGroup = nil
            }
            return plan
        } catch is CancellationError {
            return nil
        } catch let error as FitMatchServerAuthorityError {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            errorMessage = error.errorDescription
                ?? FitMatchComparisonBlockReason.serverUnavailable.userMessage
            return nil
        } catch {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            errorMessage = FitMatchComparisonBlockReason.serverUnavailable.userMessage
            return nil
        }
    }

    /// Calculates grouped list previews from the exact evidence returned by
    /// the server candidate query. It performs no extra RPC
    /// and does not persist comparison history.
    @discardableResult
    func prepareClosetComparisonBatch(
        product: Product,
        userFits: [UserFit],
        referenceSelectionPlan: FitMatchServerReferenceSelectionPlan,
        comparisonRequestID: UUID? = nil
    ) -> FitMatchClosetComparisonBatchSummary? {
        guard isCurrentComparison(comparisonRequestID),
              product.id == referenceSelectionPlan.target.productID,
              let rawGroup = referenceSelectionPlan.targetComparisonGroupCode,
              let comparisonGroup = FitMatchComparisonGroup(rawValue: rawGroup) else {
            resetClosetComparisonBatch()
            return nil
        }

        let selectableIDs = Set(
            referenceSelectionPlan.candidates
                .filter(\.isSelectable)
                .map(\.clientItemID)
        )
        let candidates = userFits
            .filter {
                selectableIDs.contains($0.id)
                    && $0.isActiveClosetItem
                    && $0.comparisonGroup == comparisonGroup
            }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let key = FitMatchClosetComparisonBatchCacheKey(
            targetProductID: product.id,
            comparisonGroup: comparisonGroup,
            productSizeIDs: product.sizes.map(\.id).sorted {
                $0.uuidString < $1.uuidString
            },
            closetItemIDs: candidates.map(\.id),
            closetItemUpdatedAt: candidates.map(\.updatedAt),
            serverCandidates: referenceSelectionPlan.candidates
        )
        if key == closetComparisonBatchCacheKey {
            return closetComparisonBatch
        }

        let visibleIDs = Set(candidates.map(\.id))
        let batch = recommendationService.makeServerClosetComparisonBatchSummary(
            targetProductID: product.id,
            comparisonGroup: comparisonGroup,
            candidates: referenceSelectionPlan.candidates.filter { visibleIDs.contains($0.clientItemID) }
        )
        let batches = candidates.isEmpty ? [] : [batch]
        guard isCurrentComparison(comparisonRequestID) else { return nil }
        closetComparisonBatchCacheKey = key
        if closetComparisonBatches != batches {
            closetComparisonBatches = batches
        }
        if closetComparisonBatch != batch {
            closetComparisonBatch = batch
        }
        return batch
    }

    func authorizeReferenceForComparison(
        _ item: UserFit,
        allowsManualSelection: Bool,
        comparisonRequestID: UUID? = nil
    ) async -> FitMatchServerComparisonPermit? {
        guard isCurrentComparison(comparisonRequestID) else { return nil }
        guard serverComparisonReadiness?.isReady == true
            || requestedComparisonGroupCode != nil else {
            errorMessage = serverComparisonReadiness?.userMessage
                ?? FitMatchComparisonBlockReason.serverUnavailable.userMessage
            return nil
        }
        guard let coordinator = serverAuthorityCoordinator,
              let product = parsedProductForServerAuthority,
              let request = product.fitMatchDatabaseResolutionRequest() else {
            errorMessage = FitMatchComparisonBlockReason.serverUnavailable.userMessage
            return nil
        }
        guard let targetComparisonGroupCode = validatedSessionComparisonGroup?.groupCode
                ?? confirmedServerAuthority?.runtime.vnext?.comparisonGroup?.groupCode,
              let targetComparisonGroup = FitMatchComparisonGroup(
                rawValue: targetComparisonGroupCode
              ),
              item.comparisonGroup == targetComparisonGroup else {
            errorMessage = FitMatchComparisonBlockReason
                .comparisonGroupRequired.userMessage
            return nil
        }
        guard let localReferenceSnapshot = item.fitMatchServerReferenceSnapshot() else {
            errorMessage = "선택한 내 옷의 분류 또는 실측 정보를 확인할 수 없습니다. 내 옷장에서 정보를 다시 확인해 주세요."
            #if DEBUG
            let categoryCode = item.resolvedCategoryCode ?? "nil"
            let detailCode = item.resolvedDetailCategoryCode ?? "nil"
            let garmentCode = item.garmentTypeRawValue
                ?? item.sourceProduct?.garmentTypeRawValue
                ?? "nil"
            let lengthCode = item.sleeveTypeRawValue
                ?? item.sourceProduct?.sleeveTypeRawValue
                ?? "nil"
            let measurementCount = item.measurementRecords.filter {
                $0.value.isFinite && $0.value > 0
            }.count
            print("[화면: 상품 비교][동작: 내 옷 서버 승인][상태: 실패] 원인=local_reference_snapshot_unavailable, 선택옷=\(item.displayName), 분류=\(categoryCode)/\(detailCode), garment=\(garmentCode), length=\(lengthCode), 실측수=\(measurementCount)")
            #endif
            return nil
        }
        do {
            let usesExplicitUserAuthority = item.classificationAuthorityProvenance
                == .userExplicit
            let authorization = try await coordinator.authorizeReferenceCandidate(
                referenceClientItemID: item.id,
                referenceClosetItemID: serverClosetIDsByClientID[item.id],
                localReferenceSnapshot: localReferenceSnapshot,
                targetRequest: request,
                targetObservation: frozenObservation(for: product),
                referenceRequest: usesExplicitUserAuthority
                    ? nil
                    : item.sourceProduct?.fitMatchClosetReferenceRequest(),
                referenceObservation: usesExplicitUserAuthority
                    ? nil
                    : item.sourceProduct?.fitMatchProductObservationRequest(),
                requestedComparisonGroupCode: requestedComparisonGroupCode
            )
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            let allowed = authorization.decision == .automatic
                || (allowsManualSelection && authorization.decision == .manualSelection)
            guard allowed else {
                errorMessage = authorization.blockReason.userMessage
                return nil
            }
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "reference_authorized"
            )
            let permit = try await coordinator.beginAuthorizedComparison(authorization)
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "begin_completed"
            )
            return permit
        } catch is CancellationError {
            return nil
        } catch let error as FitMatchServerAuthorityError {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            errorMessage = error.errorDescription
                ?? FitMatchComparisonBlockReason.serverUnavailable.userMessage
            #if DEBUG
            print("[화면: 상품 비교][동작: 내 옷 서버 승인][상태: 실패] 오류=\(error.localizedDescription)")
            #endif
            return nil
        } catch {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            errorMessage = comparisonFailureMessage(for: error)
            #if DEBUG
            print("[화면: 상품 비교][동작: 내 옷 서버 승인][상태: 실패] 오류=\(error.localizedDescription)")
            #endif
            return nil
        }
    }

    /// Keeps the immutable retailer observation and stores a separate user
    /// supplement. An ambiguous retry keeps the same request and payload.
    func completeSizeRecovery(
        selectedSize: ClothingSizeForm,
        inputSource: String,
        userID: UUID,
        currentUserID: @MainActor () -> UUID?
    ) async -> Bool {
        guard !isSavingSizeRecovery, currentUserID() == userID,
              let authority = confirmedServerAuthority,
              let exact = authority.runtime.vnext,
              let variant = selectedRuntimeVariant(
                in: exact, observationVariantID: observationVariantID,
                preferredProductSizeID: closetRegistrationIdentitiesByDisplaySizeID[selectedSize.id]?.productSizeID
              ),
              let observationID = authority.sourceObservationID,
              let targetRequest = parsedProductForServerAuthority?.fitMatchDatabaseResolutionRequest(),
              let coordinator = serverAuthorityCoordinator else {
            recoveryErrorMessage = FitMatchUserSizeRecoveryError.unavailable.errorDescription
            return false
        }
        let loadID = activeLoadID
        let generation = sizeRecoveryGeneration
        let sourceRows = inputSource == "USER_OCR" ? selectedSize.parsedMeasurementRecords : []
        let kinds = category.measurementKinds(detailCategory: detailCategory, gender: .unisex)
        guard kinds.allSatisfy({ kind in
            let text = selectedSize.value(for: kind).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || Double(text).map { $0.isFinite && $0 > 0 } == true
        }), sourceRows.allSatisfy({ $0.value.isFinite }) else {
            recoveryErrorMessage = FitMatchUserSizeRecoveryError.invalidMeasurements.errorDescription
            return false
        }
        // Editors own these explicit measurement fields. OCR records remain
        // separate evidence; their original values must not replace edits.
        var edited = selectedSize
        edited.parsedMeasurementRecords = []
        guard let size = edited.makeSizeOption(category: category, detailCategory: detailCategory) else {
            recoveryErrorMessage = FitMatchUserSizeRecoveryError.invalidMeasurements.errorDescription
            return false
        }
        do {
            let measurements = try size.measurementRecords.map { record in
                guard let code = FitMatchCanonicalMeasurementCode.canonicalCode(for: record.measurementCode) else {
                    throw FitMatchUserSizeRecoveryError.invalidMeasurements
                }
                return FitMatchUserSizeRecoveryRequest.Measurement(
                    fitmatchMeasurementCode: code, value: record.value,
                    unitCode: record.unitRawValue, basisCode: nil,
                    rawLabel: record.rawLabel, rawValueText: record.rawValueText ?? String(record.value)
                )
            }.sorted { $0.fitmatchMeasurementCode < $1.fitmatchMeasurementCode }
            let candidate = FitMatchUserSizeRecoveryRequest(
                requestID: pendingSizeRecovery?.requestID ?? UUID(), ownerID: userID,
                productID: authority.productID, variantID: variant.id,
                officialSizeID: closetRegistrationIdentitiesByDisplaySizeID[selectedSize.id]?.productSizeID,
                sourceObservationID: observationID, inputSource: inputSource,
                sizeLabel: selectedSize.sizeName.trimmingCharacters(in: .whitespacesAndNewlines),
                measurements: measurements,
                originalRows: sourceRows.isEmpty ? size.measurementRecords.map {
                    .init(rawCode: $0.measurementCode.rawValue, rawLabel: $0.rawLabel,
                          rawValueText: $0.rawValueText, value: $0.value,
                          unitCode: $0.unitRawValue)
                } : sourceRows.map {
                    .init(rawCode: $0.rawCode, rawLabel: $0.rawLabel,
                          rawValueText: $0.rawValueText, value: $0.value,
                          unitCode: $0.unitRawValue ?? $0.unit.rawValue)
                }
            )
            if let pendingSizeRecovery, pendingSizeRecovery != candidate {
                throw FitMatchUserSizeRecoveryError.pendingInputChanged
            }
            pendingSizeRecovery = candidate
            isSavingSizeRecovery = true
            defer { isSavingSizeRecovery = false }
            recoveryErrorMessage = nil
            recoverySelectedSizeID = nil
            invalidateComparisonRequest()
            serverClosetIDsByClientID.removeAll()
            resetClosetComparisonBatch()
            recommendation = nil
            let result = try await coordinator.recoverUserSize(request: candidate, targetRequest: targetRequest)
            guard !Task.isCancelled, activeLoadID == loadID,
                  sizeRecoveryGeneration == generation, currentUserID() == userID else { return false }
            applyServerClassification(result.authority.classification)
            applyServerRuntime(result.authority.runtime, allowsCanonicalMeasurementPresence: true,
                               preferredProductSizeID: result.receipt.sizeID,
                               preservesRetailerDisplayIdentity: false)
            serverAuthorityState = .confirmed(result.authority)
            recoverySelectedSizeID = result.receipt.sizeID
            pendingSizeRecovery = nil
            recoveryErrorMessage = nil
            return true
        } catch {
            guard !Task.isCancelled, activeLoadID == loadID,
                  sizeRecoveryGeneration == generation, currentUserID() == userID else { return false }
            // A definite input rejection is editable. Transport/unknown errors
            // retain the request UUID because the response may have been lost.
            if let rejection = error as? PostgrestError, rejection.code == "22023" {
                pendingSizeRecovery = nil
                recoveryErrorMessage = FitMatchUserSizeRecoveryError.invalidMeasurements.errorDescription
            } else {
                recoveryErrorMessage = (error as? FitMatchUserSizeRecoveryError)?.errorDescription
                    ?? FitMatchUserSizeRecoveryError.unavailable.errorDescription
            }
            return false
        }
    }

    func analyzeRecoveryImage(url: URL) async -> Bool {
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                recoveryErrorMessage = "이미지를 불러오지 못했어요."
                return false
            }
            return await analyzeRecoveryImage(data: data)
        } catch {
            recoveryErrorMessage = "이미지를 불러오지 못했어요."
            return false
        }
    }

    func analyzeRecoveryImage(data: Data) async -> Bool {
        let loadID = activeLoadID
        let recoveryGeneration = sizeRecoveryGeneration
        recoveryErrorMessage = nil
        isAnalyzingRecoveryImage = true
        defer { isAnalyzingRecoveryImage = false }
        let input = RecoveryImageAnalysisInput(
            data: data,
            category: category,
            categoryDepth2Name: productMetadata.categoryDepth2Name
        )
        let parsed = await Task.detached(priority: .userInitiated) {
            RecoveryImageAnalysisResult(
                sizes: MusinsaFallbackSizeParser().parseRecoveryImage(
                    data: input.data,
                    category: input.category,
                    categoryDepth2Name: input.categoryDepth2Name
                )
            )
        }.value.sizes
        guard !Task.isCancelled, activeLoadID == loadID,
              sizeRecoveryGeneration == recoveryGeneration else { return false }
        guard !parsed.isEmpty else {
            recoveryErrorMessage = "표를 확정하지 못했어요. 값을 직접 입력해 주세요."
            return false
        }
        sizeOptions = parsed.enumerated().map {
            Self.makeSizeForm(from: $0.element, displayOrder: $0.offset, allowsStandardSizeFallback: false)
        }
        sizeTableRecoveryContext = SizeTableRecoveryContext(
            failure: .incompleteOCR,
            imageURLStrings: sizeTableRecoveryContext?.imageURLStrings ?? []
        )
        return true
    }

    @discardableResult
    func calculateRecommendation(
        userFits: [UserFit],
        brand: Brand? = nil,
        allowsGlobalFallback: Bool = false,
        comparisonRequestID: UUID? = nil
    ) async -> RecommendationHistory? {
        guard isCurrentComparison(comparisonRequestID) else { return nil }
        errorMessage = nil
        let metricMode = FitMatchMetricComparisonMode.automatic
        metricsRecorder.record(.comparisonAttempt(mode: metricMode))

        guard !userFits.isEmpty else {
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .missingReference))
            errorMessage = "먼저 내 옷장에 비교할 옷을 추가해 주세요."
            recommendation = nil
            return nil
        }

        guard hasServerComparisonReadyAuthority
                || hasServerValidatedSessionComparisonContext else {
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .invalidProduct))
            errorMessage = serverComparisonReadiness?.userMessage
                ?? FitMatchComparisonBlockReason.serverUnavailable.userMessage
            recommendation = nil
            return nil
        }

        guard let product = makeProduct(brand: brand) else {
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .invalidProduct))
            errorMessage = "상품명과 최소 1개 사이즈의 실측값을 입력해 주세요."
            recommendation = nil
            return nil
        }
        let comparisonDetailCategory = detailCategory

        guard product.classificationAuthorityProvenance?.isComparisonAuthority == true else {
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .invalidProduct))
            errorMessage = "서버에서 확정된 상품만 비교할 수 있습니다."
            recommendation = nil
            return nil
        }

        guard let plan = await loadServerReferenceSelectionPlan(
            localClientItemIDs: Set(userFits.map(\.id)),
            comparisonRequestID: comparisonRequestID
        ) else {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .insufficientEvidence))
            recommendation = nil
            return nil
        }
        let automaticIDs = plan.automaticCandidates.map(\.clientItemID)
        let fitByID = Dictionary(uniqueKeysWithValues: userFits.map { ($0.id, $0) })
        let automaticCandidates = automaticIDs.compactMap { fitByID[$0] }
        guard automaticCandidates.count == automaticIDs.count else {
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .insufficientEvidence))
            errorMessage = "서버의 비교 후보와 기기 옷장 정보가 동기화되지 않았습니다. 동기화한 뒤 다시 시도해 주세요."
            recommendation = nil
            return nil
        }
        guard !automaticCandidates.isEmpty else {
            // No automatic reference is not an error. The caller may present
            // only `plan.manualCandidates`, then performs a new server
            // authorization after the user's explicit choice.
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .missingReference))
            recommendation = nil
            return nil
        }

        for reference in automaticCandidates {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            guard let permit = await authorizeReferenceForComparison(
                reference,
                allowsManualSelection: false,
                comparisonRequestID: comparisonRequestID
            ) else { continue }
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            guard let history = await completeVNextRecommendation(
                product: product,
                reference: reference,
                permit: permit,
                productDetailCategory: comparisonDetailCategory,
                comparisonRequestID: comparisonRequestID
            ) else { continue }

            guard isCurrentComparison(comparisonRequestID) else { return nil }
            recommendation = history
            recordComparisonResult(history, mode: metricMode)
            return history
        }

        metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .insufficientEvidence))
        guard isCurrentComparison(comparisonRequestID) else { return nil }
        errorMessage = errorMessage
            ?? "서버 비교 정책 또는 실측 조건을 충족하는 내 옷이 없습니다."
        recommendation = nil
        return nil
    }

    func calculateTemporaryRecommendation(
        selectedReferenceItem: UserFit,
        brand: Brand? = nil,
        comparisonRequestID: UUID? = nil
    ) async -> RecommendationHistory? {
        guard isCurrentComparison(comparisonRequestID) else { return nil }
        errorMessage = nil
        let metricMode = FitMatchMetricComparisonMode.selectedReference
        metricsRecorder.record(.comparisonAttempt(mode: metricMode))

        guard hasServerComparisonReadyAuthority
                || hasServerValidatedSessionComparisonContext else {
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .invalidProduct))
            errorMessage = serverComparisonReadiness?.userMessage
                ?? FitMatchComparisonBlockReason.serverUnavailable.userMessage
            recommendation = nil
            return nil
        }

        guard let product = makeProduct(brand: brand) else {
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .invalidProduct))
            errorMessage = "상품명과 최소 1개 사이즈의 실측값을 입력해 주세요."
            recommendation = nil
            return nil
        }
        FitMatchPerformanceDiagnosticsStore.shared.mark(
            .comparisonCardToResult, event: "product_prepared"
        )
        let comparisonDetailCategory = detailCategory


        guard product.classificationAuthorityProvenance?.isComparisonAuthority == true,
              let permit = await authorizeReferenceForComparison(
                selectedReferenceItem,
                allowsManualSelection: true,
                comparisonRequestID: comparisonRequestID
              ) else {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .insufficientEvidence))
            recommendation = nil
            return nil
        }

        guard let history = await completeVNextRecommendation(
            product: product,
            reference: selectedReferenceItem,
            permit: permit,
            productDetailCategory: comparisonDetailCategory,
            comparisonRequestID: comparisonRequestID
        ) else {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            metricsRecorder.record(.comparisonBlocked(mode: metricMode, reason: .insufficientEvidence))
            errorMessage = errorMessage
                ?? FitMatchFailureCopy.comparisonServiceInspection
            recommendation = nil
            return nil
        }

        guard isCurrentComparison(comparisonRequestID) else { return nil }
        recommendation = history
        recordComparisonResult(history, mode: metricMode)
        return history
    }

    private func completeVNextRecommendation(
        product: Product,
        reference: UserFit,
        permit: FitMatchServerComparisonPermit,
        productDetailCategory: ClosetDetailCategory,
        comparisonRequestID: UUID?
    ) async -> RecommendationHistory? {
        guard isCurrentComparison(comparisonRequestID),
              let serverAuthorityCoordinator else { return nil }
        do {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            guard let authorizedProduct = recommendationService.makeServerAuthorizedComparisonTarget(
                from: product,
                permit: permit
            ) else {
                errorMessage = "서버가 승인한 비교 상품 정보를 확인하지 못했습니다."
                return nil
            }
            let analysis = try recommendationService.analyzeVNextComparison(
                permit: permit
            )
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "analysis_completed"
            )
            let completion = try await serverAuthorityCoordinator.completeAuthorizedComparison(
                permit: permit,
                analysis: analysis
            )
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "server_completion_received"
            )
            guard let history = recommendationService.makeCompletedVNextHistory(
                product: authorizedProduct,
                selectedReferenceItem: reference,
                productDetailCategory: productDetailCategory,
                permit: permit,
                analysis: analysis,
                completion: completion
            ) else {
                return nil
            }
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            FitMatchPerformanceDiagnosticsStore.shared.mark(
                .comparisonCardToResult, event: "history_projected"
            )
            VNextComparisonSessionStore.shared.store(
                analysis,
                historyID: history.id
            )
            return history
        } catch is CancellationError {
            return nil
        } catch {
            guard isCurrentComparison(comparisonRequestID) else { return nil }
            errorMessage = comparisonFailureMessage(for: error)
            return nil
        }
    }

    func needsDetailCategoryBasis(userFits: [UserFit]) -> Bool {
        // Reference eligibility is server authority.  In particular, a local
        // representative toggle must not divert a confirmed product away from
        // automatic reference discovery.
        false
    }

    func temporaryComparisonCandidates(userFits: [UserFit], brand: Brand? = nil) -> [UserFit] {
        guard makeProduct(brand: brand) != nil else {
            return []
        }

        return userFits.filter(\.isActiveClosetItem).sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func needsFallbackDecision(userFits: [UserFit], brand: Brand? = nil) -> Bool {
        return makeProduct(brand: brand) != nil
            && userFits.filter(\.isActiveClosetItem).isEmpty
    }

    func makeBrand() -> Brand? {
        let trimmedBrand = brand.trimmed
        guard !trimmedBrand.isEmpty else {
            return nil
        }

        return Brand(name: trimmedBrand)
    }

    private func parserFailureReason(error: Error, isNetworkFailure: Bool) -> FitMatchMetricParserFailure {
        if isNetworkFailure {
            return .network
        }
        guard let parserError = error as? ProductURLParserError else {
            return .other
        }
        switch parserError {
        case .invalidURL: return .invalidURL
        case .unsupportedURL: return .unsupportedURL
        case .automaticParsingUnavailable: return .other
        }
    }

    private func recordComparisonResult(
        _ history: RecommendationHistory,
        mode: FitMatchMetricComparisonMode
    ) {
        let outcome: FitMatchMetricComparisonOutcome
        switch history.comparisonStatus {
        case .confirmed: outcome = .confirmed
        case .insufficientEvidence: outcome = .insufficientEvidence
        case .legacy: outcome = .legacy
        }
        metricsRecorder.record(
            .comparisonResult(
                mode: mode,
                outcome: outcome,
                reliability: FitMatchMetricComparisonReliability(history: history)
            )
        )
    }

    func makeProductForClosetRegistration(
        brand: Brand?,
        classificationWasUserConfirmed: Bool = false
    ) -> Product? {
        makeProduct(
            brand: brand,
            classificationWasUserConfirmed: classificationWasUserConfirmed,
            isClosetRegistration: true
        )
    }

    // The all-size flow does not request a direct-comparison plan. Its server
    // product is known even when the classification still requires a choice.
    // Keep classification and submission eligibility independent of this ID.
    private var reviewRegistrationProductID: UUID? {
        guard reviewRequiredServerAuthority != nil,
              let target = fitDecisionTarget, target.requestedGroup != nil else { return nil }
        let linked = closetRegistrationIdentitiesByDisplaySizeID.values
        let sizeIDs = Set(target.variant.sizes.map(\.id))
        guard !linked.isEmpty, linked.allSatisfy({
            $0.productID == target.productID && $0.productVariantID == target.variant.id
                && sizeIDs.contains($0.productSizeID)
        }) else { return nil }
        return target.productID
    }

    private func makeProduct(
        brand: Brand?,
        classificationWasUserConfirmed: Bool = false,
        isClosetRegistration: Bool = false
    ) -> Product? {
        let serverClassification = confirmedServerAuthority?.classification
        let sessionGroup = validatedSessionComparisonGroup
        let serverProductID = confirmedServerAuthority?.productID
            ?? (sessionGroup == nil ? nil : reviewRequiredServerAuthority?.productID)
            ?? (isClosetRegistration ? reviewRegistrationProductID : nil)
        let localHint = ParsedClosetClassification.resolve(
            category: category,
            detailCategory: detailCategory,
            sourceDepths: [
                productMetadata.sourceCategoryDepth1,
                productMetadata.sourceCategoryDepth2,
                productMetadata.sourceCategoryDepth3,
                productMetadata.sourceCategoryDepth4
            ],
            sourcePath: productMetadata.sourceCategoryPath,
            productName: canonicalClassificationProductNameHint
        )
        let resolvedCategory = serverClassification?.categoryCode.map(
            ClothingCategory.fromTaxonomyCode
        ) ?? localHint?.category ?? category
        let serverClosetDetailCode = serverClassification.flatMap(Self.closetDetailCode)
        let resolvedDetailCategory = serverClosetDetailCode.map(
            ClosetDetailCategory.fromTaxonomyCode
        ) ?? localHint?.detailCategory ?? detailCategory
        let productSizes = sizeOptions.compactMap { option in
            if isClosetRegistration {
                return option.makeSizeOptionForClosetRegistration(
                    category: resolvedCategory,
                    detailCategory: resolvedDetailCategory
                )
            }
            if hasServerComparisonReadyAuthority || sessionGroup != nil {
                return option.makeSizeOptionForServerConfirmedComparison(
                    category: resolvedCategory,
                    detailCategory: resolvedDetailCategory
                )
            }
            return option.makeSizeOption(
                category: resolvedCategory,
                detailCategory: resolvedDetailCategory
            )
        }
        guard !productName.trimmed.isEmpty, !productSizes.isEmpty else {
            return nil
        }

        let product = Product(
            id: serverProductID ?? UUID(),
            name: productName.trimmed,
            brand: brand,
            category: resolvedCategory,
            productCode: productCode,
            sourceURLString: productCanonicalURLString ?? (productURL.trimmed.isEmpty ? nil : productURL.trimmed),
            imageURLString: productImageURLString,
            metadata: productMetadata,
            sourceType: sourceType,
            sourceName: resolvedSourceName,
            sizes: productSizes
        )

        if let serverClassification {
            product.category = resolvedCategory
            product.categoryCode = serverClassification.categoryCode
            product.normalizedProductTypeCode = serverClosetDetailCode
            product.garmentTypeRawValue = serverClassification.garmentTypeCode
            product.sleeveTypeRawValue = serverClassification.lengthCode
            let runtimeAudience = confirmedServerAuthority?.runtime.vnext?
                .effectiveClassification?.audienceCode
                ?? confirmedServerAuthority?.runtime.product.audience
            if let runtimeAudience,
               !runtimeAudience.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // CONFIRMED Closet initialization must consume the server
                // tuple's audience as well as category/detail/axes. Parser
                // audience remains a retailer fact for non-confirmed states.
                product.genderCodes = runtimeAudience
            }
            if let exact = confirmedServerAuthority?.runtime.vnext?.product {
                let effectiveTuple = VNextRuntimeClassificationTuple(
                    product: exact,
                    effective: confirmedServerAuthority?.runtime.vnext?
                        .effectiveClassification
                )
                let garmentTypeCode = effectiveTuple.garmentTypeCode
                let categoryCode = effectiveTuple.categoryCode
                let policyCode = effectiveTuple.comparisonPolicyCode
                let sleeveLengthCode = effectiveTuple.sleeveLengthCode
                let lowerLengthCode = effectiveTuple.lowerLengthCode
                let bodyLengthCode = effectiveTuple.bodyLengthCode
                product.category = ClothingCategory.fromTaxonomyCode(categoryCode ?? "other")
                product.categoryCode = categoryCode
                product.normalizedProductTypeCode = serverClosetDetailCode
                product.garmentTypeRawValue = garmentTypeCode
                // These fields belong to the single server-issued effective
                // tuple. Do not retain parser or global fields when a current
                // personal authority replaces them (or intentionally omits an
                // axis).
                product.genderCodes = effectiveTuple.audienceCode
                product.sleeveTypeRawValue = sleeveLengthCode
                product.constructionTypeRawValue = effectiveTuple.productStructureCode
                product.canonicalProfileSnapshotJSON = CanonicalProfileSnapshotCoder.encode(
                    CanonicalComparisonProfile(
                        decision: .confirmed,
                        semanticCategoryCode: categoryCode,
                        semanticGarmentType: garmentTypeCode,
                        comparisonFamily: policyCode,
                        appComparisonFamily: policyCode,
                        lengthAxes: CanonicalLengthAxes(
                            sleeve: sleeveLengthCode ?? "not_applicable",
                            pants: lowerLengthCode ?? "not_applicable",
                            leggings: "not_applicable",
                            skirt: "not_applicable",
                            body: bodyLengthCode ?? "not_applicable"
                        ),
                        constructionType: effectiveTuple.productStructureCode,
                        eligibility: confirmedServerAuthority?.comparisonReady == true,
                        requiredMeasurements: [],
                        optionalMeasurements: [],
                        excludedMeasurements: [],
                        policyVersion: effectiveTuple.contractVersion ?? "fitmatch-vnext",
                        resolutionMethod: "fitmatch_vnext_runtime",
                        sourceIdentity: exact.inputFingerprint
                    )
                )
            }
            product.canonicalPolicyVersion = serverClassification.taxonomyPolicyVersion
                ?? serverClassification.decisionVersion
            product.markClassificationAuthority(
                serverClassification.authorityStatus == "user_explicit"
                    ? .userExplicit : .serverConfirmed,
                sourceIdentity: serverClassification.classificationID?.uuidString
                    ?? serverClassification.method
            )
            return product
        }

        if let sessionGroup,
           sessionGroup.groupCode == requestedComparisonGroupCode,
           sessionGroup.source == "SESSION_USER_SELECTED",
           let categoryCode = sessionGroup.categoryCode,
           let garmentTypeCode = sessionGroup.garmentTypeCode,
           let policyCode = sessionGroup.comparisonPolicyCode,
           let authorityFingerprint = sessionGroup.authorityFingerprint {
            product.category = ClothingCategory.fromTaxonomyCode(categoryCode)
            product.categoryCode = categoryCode
            product.garmentTypeRawValue = garmentTypeCode
            product.genderCodes = reviewRequiredServerAuthority?.runtime.vnext?
                .product?.audienceCode ?? product.genderCodes
            product.canonicalPolicyVersion = sessionGroup.policyVersion
            product.canonicalProfileSnapshotJSON = CanonicalProfileSnapshotCoder.encode(
                CanonicalComparisonProfile(
                    decision: .confirmed,
                    semanticCategoryCode: categoryCode,
                    semanticGarmentType: garmentTypeCode,
                    comparisonFamily: policyCode,
                    appComparisonFamily: policyCode,
                    lengthAxes: CanonicalLengthAxes(
                        sleeve: "not_applicable",
                        pants: "not_applicable",
                        leggings: "not_applicable",
                        skirt: "not_applicable",
                        body: "not_applicable"
                    ),
                    constructionType: reviewRequiredServerAuthority?.runtime.vnext?
                        .product?.productStructureCode ?? "UNKNOWN",
                    eligibility: true,
                    requiredMeasurements: [],
                    optionalMeasurements: [],
                    excludedMeasurements: [],
                    policyVersion: sessionGroup.policyVersion ?? "fitmatch-vnext-session-group",
                    resolutionMethod: "fitmatch_vnext_session_group",
                    sourceIdentity: authorityFingerprint
                )
            )
            product.markClassificationAuthority(
                .serverSessionComparison,
                sourceIdentity: authorityFingerprint
            )
            return product
        }

        // Local parsing may still populate a UI/offline hint, but it can never
        // manufacture persisted server authority for a sourced product.
        if let localHint {
            product.categoryCode = localHint.categoryCode
            product.normalizedProductTypeCode = localHint.normalizedProductTypeCode
            product.garmentType = localHint.garmentFamily
            product.sleeveType = localHint.lengthType
            product.constructionType = localHint.constructionType
        }
        let isExplicitManualEntry = sourceType == .manual
            && parsedProductForServerAuthority == nil
            && classificationWasUserConfirmed
        if isExplicitManualEntry {
            product.markClassificationAuthority(.userExplicit)
        } else {
            switch serverAuthorityState {
            case .reviewRequired:
                product.markClassificationAuthority(.serverReviewRequired)
            case .notComparable:
                product.markClassificationAuthority(.serverNotComparable)
            case .unavailable:
                product.markClassificationAuthority(.serverUnavailable)
            default:
                product.markClassificationAuthority(.localHint)
            }
        }
        return product
    }

    func apply(_ parsedProduct: ParsedProductInfo) {
        closetRegistrationIdentitiesByDisplaySizeID.removeAll()
        closetRegisterableDisplaySizeIDs.removeAll()
        captureParsedMeasurementPresence(from: parsedProduct)
        productURL = parsedProduct.sourceURL.absoluteString
        sourceType = parsedProduct.sourceType
        sourceName = parsedProduct.sourceName
        brand = parsedProduct.brandName
        productName = parsedProduct.productName
        productImageURLString = parsedProduct.imageURLString
        productPrice = parsedProduct.price
        productCanonicalURLString = parsedProduct.canonicalURLString
        productCode = parsedProduct.productID
        productMetadata = metadataWithSourceCategory(from: parsedProduct)
        classificationSafetyAudit = ParsedClosetClassification.auditExplicitContradictions(
            category: parsedProduct.category,
            detailCategory: parsedProduct.detailCategory,
            sourceDepths: [
                productMetadata.sourceCategoryDepth1,
                productMetadata.sourceCategoryDepth2,
                productMetadata.sourceCategoryDepth3,
                productMetadata.sourceCategoryDepth4
            ],
            sourcePath: productMetadata.sourceCategoryPath,
            productName: parsedProduct.productName
        )
        let canonical = ParsedClosetClassification.resolve(
            category: parsedProduct.category,
            detailCategory: parsedProduct.detailCategory,
            sourceDepths: [
                productMetadata.sourceCategoryDepth1,
                productMetadata.sourceCategoryDepth2,
                productMetadata.sourceCategoryDepth3,
                productMetadata.sourceCategoryDepth4
            ],
            sourcePath: productMetadata.sourceCategoryPath,
            productName: parsedProduct.usesStructuredCategoryAsCanonicalSource
                ? ""
                : parsedProduct.productName
        )
        category = canonical?.category ?? parsedProduct.category
        detailCategory = canonical?.detailCategory ?? parsedProduct.detailCategory
        measurementAvailability = parsedProduct.measurementAvailability
        sizeTableRecoveryContext = parsedProduct.sizeTableRecoveryContext
        parserNotice = parsedProduct.parserNotice
        productAnalysisRecoveryAction = parsedProduct.recoveryAction
        hasLoadedProductInfo = true
        #if DEBUG
        let classificationDescription = category == .other || detailCategory == .other
            ? "분류 미확정"
            : "\(category.rawValue)/\(detailCategory.rawValue)"
        FitMatchDebugLogger.event(
            screen: "상품 비교",
            action: "파싱 데이터 적용",
            state: "완료",
            details: "상품=\(productName), 브랜드=\(brand), 출처=\(sourceName), 성별=\(UserGender.productTarget(from: productMetadata.genderCodes).rawValue), 원본분류=\(productMetadata.sourceCategoryPath ?? "없음"), FitMatch분류=\(classificationDescription), 사이즈수=\(parsedProduct.sizes.count)"
        )
        #endif
        guard !parsedProduct.sizes.isEmpty else {
            sizeOptions = [ClothingSizeForm()]
            return
        }

        sizeOptions = parsedProduct.sizes.enumerated().map { index, size in
            Self.makeSizeForm(
                from: size,
                displayOrder: index,
                allowsStandardSizeFallback: parsedProduct.measurementAvailability != .actualMeasurements
            )
        }
    }

    private var canonicalClassificationProductNameHint: String {
        sourceName.localizedCaseInsensitiveContains("zara") ? "" : productName
    }

    static func makeSizeForm(
        from size: ParsedProductSize,
        displayOrder: Int,
        allowsStandardSizeFallback: Bool
    ) -> ClothingSizeForm {
        let chestCircumference = size.measurementRecords.first {
            $0.measurementCode == .chestCircumferenceGarment
                && $0.semanticStatus == .mapped
                && $0.value.isFinite
                && $0.value > 0
        }
        return ClothingSizeForm(
            sizeName: SizeTokenNormalizer.displayName(for: size.name),
            shoulder: MeasurementResolver.value(for: .shoulder, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            chest: MeasurementResolver.value(for: .chest, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            totalLength: MeasurementResolver.value(for: .totalLength, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            sleeveLength: MeasurementResolver.value(for: .sleeveLength, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            waist: MeasurementResolver.value(for: .waist, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            hip: MeasurementResolver.value(for: .hip, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            thigh: MeasurementResolver.value(for: .thigh, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            rise: MeasurementResolver.value(for: .rise, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            hem: MeasurementResolver.value(for: .hem, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            footLength: MeasurementResolver.value(for: .footLength, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            underBust: MeasurementResolver.value(for: .underBust, measurements: size.measurements, records: size.measurementRecords)?.extractedFormText ?? "",
            chestUsesCircumference: size.measurements.chest <= 0 && chestCircumference != nil,
            displayOrder: displayOrder,
            parsedMeasurementRecords: size.measurementRecords,
            standardBodyChestCircumferenceCm: size.standardBodyChestCircumferenceCm,
            allowsStandardSizeFallback: allowsStandardSizeFallback
        )
    }

    private func metadataWithSourceCategory(from parsedProduct: ParsedProductInfo) -> ProductMetadata {
        var metadata = parsedProduct.productMetadata
        metadata.sourceCategoryPath = parsedProduct.sourceCategoryPath ?? metadata.sourceCategoryPath ?? metadata.baseCategoryFullPath
        metadata.sourceCategoryDepth1 = parsedProduct.sourceCategoryDepth1 ?? metadata.sourceCategoryDepth1 ?? metadata.categoryDepth1Name
        metadata.sourceCategoryDepth2 = parsedProduct.sourceCategoryDepth2 ?? metadata.sourceCategoryDepth2 ?? metadata.categoryDepth2Name
        metadata.sourceCategoryDepth3 = parsedProduct.sourceCategoryDepth3 ?? metadata.sourceCategoryDepth3 ?? metadata.categoryDepth3Name
        metadata.sourceCategoryDepth4 = parsedProduct.sourceCategoryDepth4 ?? metadata.sourceCategoryDepth4 ?? metadata.categoryDepth4Name
        if metadata.baseCategoryFullPath == nil {
            metadata.baseCategoryFullPath = metadata.sourceCategoryPath
        }
        return metadata
    }

    var resolvedSourceName: String {
        switch sourceType {
        case .officialStore:
            return sourceName.trimmed.isEmpty ? "\(brand.trimmed) 공식몰" : sourceName.trimmed
        case .marketplace:
            return sourceName.trimmed
        case .manual:
            return sourceName.trimmed.isEmpty ? "직접 입력" : sourceName.trimmed
        }
    }

}

private final class RecoveryImageAnalysisInput: @unchecked Sendable {
    nonisolated let data: Data
    nonisolated let category: ClothingCategory
    nonisolated let categoryDepth2Name: String?

    nonisolated init(data: Data, category: ClothingCategory, categoryDepth2Name: String?) {
        self.data = data
        self.category = category
        self.categoryDepth2Name = categoryDepth2Name
    }
}

private final class RecoveryImageAnalysisResult: @unchecked Sendable {
    nonisolated let sizes: [ParsedProductSize]

    nonisolated init(sizes: [ParsedProductSize]) {
        self.sizes = sizes
    }
}

struct ClothingSizeForm: Identifiable, Equatable {
    var id = UUID()
    var sizeName = ""
    var shoulder = ""
    var chest = ""
    var totalLength = ""
    var sleeveLength = ""
    var waist = ""
    var hip = ""
    var thigh = ""
    var rise = ""
    var hem = ""
    var footLength = ""
    var underBust = ""
    var chestUsesCircumference = false
    var waistUsesCircumference = false
    var displayOrder = 0
    var parsedMeasurementRecords: [ParsedMeasurement] = []
    var standardBodyChestCircumferenceCm: Double? = nil
    var allowsStandardSizeFallback = false

    func makeSizeOption(category: ClothingCategory, detailCategory: ClosetDetailCategory = .other, gender: UserGender = .unisex) -> ProductSize? {
        makeProductSize(
            category: category,
            detailCategory: detailCategory,
            gender: gender,
            requiresComparisonMeasurementMinimum: true,
            allowsServerCanonicalSingleMeasurement: false
        )
    }

    /// The server-approved comparison path may legitimately contain one
    /// canonical metric.  This only admits a runtime-backed presentation size;
    /// authorization, begin snapshot validation, and engine evidence remain
    /// server controlled farther down the comparison flow.
    func makeSizeOptionForServerConfirmedComparison(
        category: ClothingCategory,
        detailCategory: ClosetDetailCategory = .other,
        gender: UserGender = .unisex
    ) -> ProductSize? {
        makeProductSize(
            category: category,
            detailCategory: detailCategory,
            gender: gender,
            requiresComparisonMeasurementMinimum: true,
            allowsServerCanonicalSingleMeasurement: true
        )
    }

    /// A linked Closet registration must retain every runtime-backed source
    /// size so that presentation can filter by exact measurement eligibility.
    /// It deliberately does not relax the comparison builder's two-measurement
    /// rule above.
    func makeSizeOptionForClosetRegistration(
        category: ClothingCategory,
        detailCategory: ClosetDetailCategory = .other,
        gender: UserGender = .unisex
    ) -> ProductSize? {
        makeProductSize(
            category: category,
            detailCategory: detailCategory,
            gender: gender,
            requiresComparisonMeasurementMinimum: false,
            allowsServerCanonicalSingleMeasurement: false
        )
    }

    private func makeProductSize(
        category: ClothingCategory,
        detailCategory: ClosetDetailCategory,
        gender: UserGender,
        requiresComparisonMeasurementMinimum: Bool,
        allowsServerCanonicalSingleMeasurement: Bool
    ) -> ProductSize? {
        guard !sizeName.trimmed.isEmpty else {
            return nil
        }

        let measurementKinds = category.measurementKinds(detailCategory: detailCategory, gender: gender)
        guard !measurementKinds.isEmpty else {
            return nil
        }

        let validMeasurementCount = measurementKinds.filter {
            numericValue(for: $0) > 0
        }.count
        let hasServerCanonicalMeasurement = parsedMeasurementRecords.contains {
            guard let canonicalCode = $0.canonicalMeasurementCode else { return false }
            return FitMatchCanonicalMeasurementCode.activeCodes.contains(canonicalCode)
                && $0.value.isFinite
                && $0.value > 0
        }
        let isStandardSizeOption = allowsStandardSizeFallback
        guard !requiresComparisonMeasurementMinimum
            || validMeasurementCount >= min(2, measurementKinds.count)
            || (allowsServerCanonicalSingleMeasurement && hasServerCanonicalMeasurement)
            || isStandardSizeOption else {
            return nil
        }

        let productSize = ProductSize(
            id: id,
            name: sizeName.trimmed,
            measurements: GarmentMeasurements(
                shoulder: numericValue(for: .shoulder),
                chest: chestUsesCircumference ? 0 : numericValue(for: .chest),
                totalLength: numericValue(for: .totalLength),
                sleeveLength: numericValue(for: .sleeveLength),
                waist: waistUsesCircumference ? 0 : numericValue(for: .waist),
                hip: numericValue(for: .hip),
                thigh: numericValue(for: .thigh),
                rise: numericValue(for: .rise),
                hem: numericValue(for: .hem),
                footLength: numericValue(for: .footLength),
                underBust: numericValue(for: .underBust)
            ),
            displayOrder: displayOrder
        )
        let sourceRecords = parsedMeasurementRecords.isEmpty
            ? manualMeasurementRecords(
                category: category,
                detailCategory: detailCategory,
                productSize: productSize
            )
            : parsedMeasurementRecords.map { $0.makeRecord(productSize: productSize) }
        let records = sourceRecords
        productSize.measurementRecords = records
        if !records.isEmpty {
            productSize.measurementSchemaVersion = 1
            productSize.measurementMigrationVersion = MeasurementLegacyBackfillService.migrationVersion
            productSize.measurementMigrationStatus = .completed
        }
        return productSize
    }

    private func manualMeasurementRecords(
        category: ClothingCategory,
        detailCategory: ClosetDetailCategory,
        productSize: ProductSize
    ) -> [GarmentMeasurementRecord] {
        category.measurementKinds(detailCategory: detailCategory, gender: .unisex).compactMap { kind in
            let value = numericValue(for: kind)
            guard value > 0, let code = manualMeasurementCode(for: kind, category: category) else {
                return nil
            }
            let label: String
            switch kind {
            case .chest: label = chestUsesCircumference ? "가슴둘레" : "가슴단면"
            case .waist: label = waistUsesCircumference ? "허리둘레" : "허리단면"
            default: label = kind.title
            }
            return ParsedMeasurement(
                value: value,
                measurementCode: code,
                displayKind: kind.displayKind,
                methodSource: "manual_product_size_entry",
                methodProfile: "transcribed_size_chart",
                inputSource: .transcribedSizeChart,
                mappingVersion: "manual_product_size_entry_v1",
                rawLabel: label,
                rawValueText: value.truncatingRemainder(dividingBy: 1) == 0
                    ? String(Int(value))
                    : String(value),
                evidenceLevel: .officialText,
                semanticStatus: .mapped
            ).makeRecord(productSize: productSize)
        }
    }

    private func manualMeasurementCode(
        for kind: MeasurementKind,
        category: ClothingCategory
    ) -> MeasurementCode? {
        switch kind {
        case .shoulder: return .shoulderWidthSeamToSeam
        case .chest: return chestUsesCircumference ? .chestCircumferenceGarment : .chestWidthPitToPit
        case .totalLength:
            return category.serviceGroup == .bottom ? .pantsOutseamWaistToHem : .bodyLengthBackNeckToHem
        case .sleeveLength: return .sleeveShoulderSeamToCuff
        case .upperAbdomen: return .upperAbdomenWidthEdgeToEdge
        case .upperWaist: return .upperWaistWidthEdgeToEdge
        case .waist: return waistUsesCircumference ? .waistCircumferenceGarment : .waistWidthEdgeToEdge
        case .hip: return .hipWidthAtWidest
        case .thigh: return .thighWidthCrotchToOuter
        case .rise: return .riseCrotchToWaistFront
        case .hem: return .hemWidthEdgeToEdge
        case .footLength: return .footLengthHeelToToe
        case .underBust: return .underBustWidthEdgeToEdge
        case .upperArmWidth: return nil
        }
    }

    func value(for kind: MeasurementKind) -> String {
        switch kind {
        case .shoulder: return shoulder
        case .chest: return chest
        case .totalLength: return totalLength
        case .sleeveLength: return sleeveLength
        case .upperAbdomen, .upperWaist, .upperArmWidth: return ""
        case .waist: return waist
        case .hip: return hip
        case .thigh: return thigh
        case .rise: return rise
        case .hem: return hem
        case .footLength: return footLength
        case .underBust: return underBust
        }
    }

    private func numericValue(for kind: MeasurementKind) -> Double {
        Double(value(for: kind).trimmed) ?? 0
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension Double {
    var formText: String {
        truncatingRemainder(dividingBy: 1) == 0 ? String(Int(self)) : String(self)
    }

    var extractedFormText: String {
        self > 0 ? formText : ""
    }
}
