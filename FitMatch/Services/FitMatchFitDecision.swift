import Foundation
import Supabase

nonisolated struct FitMatchFitDecisionReanalysis: Sendable {
    let productID, variantID: UUID
    let requestedGroup: String?
}

nonisolated struct FitMatchFitDecisionTarget: Equatable, Sendable {
    let productID: UUID
    let groupCode: String?
    let requestedGroup: String?
    let variant: VNextRuntimeVariantDTO
    let singleVariant: Bool
}

/// Carries the existing receipt through a save retry, with no path to the analysis API.
@MainActor
struct FitMatchFitDecisionSaveAttempt {
    let result: FitMatchFitDecisionResult
    let consentID: UUID?

    func commit(
        isCurrent: () -> Bool,
        save: (FitMatchFitDecisionResult, UUID) async throws -> Void
    ) async throws -> Bool {
        guard !Task.isCancelled, isCurrent() else { return false }
        try await save(result, result.ownerId)
        return !Task.isCancelled && isCurrent()
    }
}

nonisolated struct FitMatchFitDecisionResult: Codable, Equatable, Identifiable, Sendable {
    static let schema = "fit_decision_v2"

    enum State: String, Codable, Sendable {
        case ready, unavailable, consentRequired, noComparableData
    }

    enum Origin: String, Codable, Sendable {
        case ai, measurementsOnly
    }

    enum Stock: String, Codable, Sendable {
        case available, soldOut, stopped, unknown

        var permitsChoice: Bool { self == .available || self == .unknown }
    }

    struct Size: Codable, Identifiable, Equatable, Sendable {
        struct OriginalMeasurement: Codable, Equatable, Sendable {
            let key, label, unit: String?
            let value: Double?
        }

        let id: UUID
        let label: String
        let stock: Stock
        let measurements: [Measurement]
        var originalMeasurements: [OriginalMeasurement]? = nil
    }

    struct Measurement: Codable, Equatable, Identifiable, Sendable {
        let code, basis, unit: String
        let label, component, representation, cohortKey: String?
        let target: Double
        let center, delta: Double?
        let count, good: Int
        let lo, hi: Double?
        var id: String { [code, basis, unit, component, representation, cohortKey].map { $0 ?? "" }.joined(separator: ":") }
    }

    struct Garment: Codable, Identifiable, Equatable, Sendable {
        struct Measurement: Codable, Identifiable, Equatable, Sendable {
            let code, basis, unit: String
            let label, component, representation: String?
            let value: Double

            var id: String { [code, basis, unit, component, representation].map { $0 ?? "" }.joined(separator: ":") }
        }

        let id: UUID
        let name, size, comfort, fit: String?
        let measurements: [Measurement]?
    }

    struct Fact: Codable, Identifiable, Equatable, Sendable {
        let ref: String
        let sizeId, comparisonSizeId: UUID?
        let code, basis, unit: String
        let label, component, representation, cohortKey: String?
        let delta, center, target: Double
        let count, good: Int
        let garmentIds: [UUID]?
        var id: String { ref }
    }

    struct Decision: Codable, Equatable, Sendable {
        enum Verdict: String, Codable, Sendable {
            case recommend, conditional, tryOn, hold, insufficientEvidence

            var requiresSize: Bool {
                switch self {
                case .recommend, .conditional, .tryOn: true
                case .hold, .insufficientEvidence: false
                }
            }
        }

        struct SizeEvidence: Codable, Equatable, Sendable {
            let sizeID: UUID
            let refs: [String]
        }

        let schemaVersion: String
        let verdict: Verdict
        let primarySizeID, alternativeSizeID: UUID?
        let reasonRefs, riskRefs: [String]
        let conditionCode: String?
        let alternativeBenefitRefs, alternativeCostRefs, uncertaintyCodes: [String]
        let holdEvidenceBySize: [SizeEvidence]
        let missingEvidenceCodes: [String]
        var guidance: String? = nil

        var allRefs: [String] {
            reasonRefs + riskRefs + alternativeBenefitRefs + alternativeCostRefs + holdEvidenceBySize.flatMap(\.refs)
        }
    }

    let schemaVersion: String
    let requestId, ownerId, productId, variantId: UUID
    let requestedGroup: String?
    let productName: String
    let sourceURL, color: String?
    let groupCode: String?
    let createdAt: String
    let origin: Origin
    let state: State
    let failureCode: String?
    let inputVersion: String
    let cacheHit: Bool
    let sizes: [Size]
    let garments: [Garment]
    let facts: [Fact]
    let decision: Decision?
    let directRecordIds: [UUID]?
    var policyVersion: String? = nil
    var promptVersion: String? = nil
    var model: String? = nil
    var traceId: String? = nil
    var sourceVariantKey: String? = nil
    var id: UUID { requestId }

    /// The product-level URL can point to a different colour. Only retain an
    /// official option key, never a display name, product ID or preview size.
    @MainActor static func replayURL(_ url: URL, variantKey: String?) -> URL? {
        guard let shop = FitMatchDiscovery.Shop.retailer(for: url),
              let product = shop.retainedProductURL(url) else { return nil }
        let selector: String? = switch shop {
        case .uniqlo: "colorDisplayCode"
        case .zara: "v1"
        default: nil
        }
        guard let variantKey, !variantKey.isEmpty, let selector else { return product }
        guard variantKey.range(of: shop == .uniqlo ? #"^[0-9]{2}$"# : #"^[0-9]{1,12}$"#,
                               options: .regularExpression) != nil,
              var components = URLComponents(url: product, resolvingAgainstBaseURL: false) else { return nil }
        var retained = (components.queryItems ?? []).filter { $0.name != selector }
        retained.append(URLQueryItem(name: selector, value: variantKey))
        components.queryItems = retained
        return components.url
    }

    @MainActor var reanalysisRoute: FitMatchHistoryRecompareAction.StartRequest? {
        guard let sourceURL, let original = URL(string: sourceURL),
              let url = Self.replayURL(original, variantKey: sourceVariantKey),
              FitMatchProductURLRouting.provider(for: url) != nil else { return nil }
        return .reanalyzeURL(url.absoluteString,
            FitMatchFitDecisionReanalysis(productID: productId, variantID: variantId, requestedGroup: requestedGroup))
    }

    var date: Date? {
        (try? Date(createdAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ??
            (try? Date(createdAt, strategy: .iso8601))
    }

    var canRecord: Bool { origin == .ai || hasComparableMeasurements }

    var hasComparableMeasurements: Bool {
        sizes.contains { $0.measurements.contains { $0.delta != nil } }
    }

    func measurementsWithoutDecision(failure: String) -> Self {
        Self(schemaVersion: schemaVersion, requestId: requestId, ownerId: ownerId,
             productId: productId, variantId: variantId, requestedGroup: requestedGroup,
             productName: productName, sourceURL: sourceURL, color: color, groupCode: groupCode, createdAt: createdAt,
             origin: .measurementsOnly, state: .unavailable, failureCode: failure, inputVersion: inputVersion,
             cacheHit: false, sizes: sizes, garments: garments, facts: facts, decision: nil, directRecordIds: nil,
             policyVersion: policyVersion, promptVersion: promptVersion, model: model, traceId: traceId,
             sourceVariantKey: sourceVariantKey)
    }

    func validate(
        owner: UUID, request: UUID? = nil, product: UUID? = nil, variant: UUID? = nil,
        group: String? = nil, requested: String? = nil, expectedSizes: [UUID: String]? = nil
    ) throws {
        func near(_ left: Double, _ right: Double) -> Bool { abs(left - right) < 0.00001 }
        guard ownerId == owner, request == nil || requestId == request,
              product == nil || productId == product, variant == nil || variantId == variant,
              group == nil || groupCode == group,
              request == nil || requestedGroup == requested,
              schemaVersion == Self.schema, !productName.isEmpty,
              !inputVersion.isEmpty, date != nil,
              Set(sizes.map(\.id)).count == sizes.count, sizes.allSatisfy({ !$0.label.isEmpty }),
              Set(facts.map(\.ref)).count == facts.count,
              Set(garments.map(\.id)).count == garments.count,
              Set(directRecordIds ?? []).count == (directRecordIds ?? []).count else {
            throw FitMatchFitDecisionService.Failure.invalid
        }
        let sizeByID = Dictionary(uniqueKeysWithValues: sizes.map { ($0.id, $0) })
        if let expectedSizes {
            guard sizes.count == expectedSizes.count,
                  sizes.allSatisfy({ expectedSizes[$0.id] == $0.label }) else {
                throw FitMatchFitDecisionService.Failure.invalid
            }
        }
        for size in sizes {
            guard Set(size.measurements.map(\.id)).count == size.measurements.count else {
                throw FitMatchFitDecisionService.Failure.invalid
            }
            for metric in size.measurements {
                guard !metric.code.isEmpty, !metric.unit.isEmpty, metric.target.isFinite, metric.target > 0,
                      metric.count >= 0, (0...metric.count).contains(metric.good) else {
                    throw FitMatchFitDecisionService.Failure.invalid
                }
                switch (metric.center, metric.delta) {
                case (nil, nil):
                    guard metric.count == 0, metric.lo == nil, metric.hi == nil else {
                        throw FitMatchFitDecisionService.Failure.invalid
                    }
                case let (center?, delta?):
                    guard metric.count > 0, center.isFinite, center > 0,
                          delta.isFinite, near(delta, metric.target - center),
                          let lo = metric.lo, let hi = metric.hi, lo.isFinite, hi.isFinite,
                          lo > 0, lo <= center, center <= hi else {
                        throw FitMatchFitDecisionService.Failure.invalid
                    }
                default:
                    throw FitMatchFitDecisionService.Failure.invalid
                }
            }
        }
        for garment in garments {
            let rows = garment.measurements ?? []
            guard Set(rows.map(\.id)).count == rows.count,
                  rows.allSatisfy({ $0.value.isFinite && $0.value > 0 && !$0.code.isEmpty && !$0.unit.isEmpty }) else {
                throw FitMatchFitDecisionService.Failure.invalid
            }
        }
        for fact in facts {
            guard !fact.ref.isEmpty, let sizeID = fact.sizeId, let row = sizeByID[sizeID],
                  fact.unit == "cm", fact.target.isFinite, fact.target > 0,
                  fact.center.isFinite, fact.center > 0, fact.delta.isFinite,
                  near(fact.delta, fact.target - fact.center),
                  fact.count >= 0, (0...fact.count).contains(fact.good),
                  row.measurements.contains(where: {
                      $0.code == fact.code && $0.basis == fact.basis && $0.unit == fact.unit &&
                          $0.component == fact.component && $0.representation == fact.representation && near($0.target, fact.target)
                  }) else { throw FitMatchFitDecisionService.Failure.invalid }
            if let comparison = fact.comparisonSizeId {
                guard comparison != sizeID, let base = sizeByID[comparison], base.measurements.contains(where: {
                    $0.code == fact.code && $0.basis == fact.basis && $0.unit == fact.unit &&
                          $0.component == fact.component && $0.representation == fact.representation && near($0.target, fact.center)
                }) else { throw FitMatchFitDecisionService.Failure.invalid }
            } else {
                guard fact.count > 0 else { throw FitMatchFitDecisionService.Failure.invalid }
            }
        }
        if origin == .measurementsOnly {
            guard decision == nil, state != .ready else { throw FitMatchFitDecisionService.Failure.invalid }
            return
        }
        guard state == .ready, failureCode == nil, let decision, decision.schemaVersion == Self.schema,
              Set(decision.allRefs).isSubset(of: Set(facts.map(\.ref))) else {
            throw FitMatchFitDecisionService.Failure.invalid
        }
        if let guidance = decision.guidance {
            guard !guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  guidance.unicodeScalars.count <= 280,
                  !guidance.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw FitMatchFitDecisionService.Failure.invalid
            }
        }
        try validateChosenFacts(decision, sizes: sizeByID)
    }

    private func validateChosenFacts(_ decision: Decision, sizes: [UUID: Size]) throws {
        let factsByID = Dictionary(uniqueKeysWithValues: facts.map { ($0.ref, $0) })
        func refs(_ ids: [String], belongTo size: UUID, comparedWith base: UUID? = nil) -> Bool {
            ids.allSatisfy { id in
                guard let fact = factsByID[id] else { return false }
                return fact.sizeId == size && fact.comparisonSizeId == base
            }
        }
        let primary = decision.primarySizeID
        if let primary {
            let reasons = decision.reasonRefs + decision.riskRefs
            guard decision.verdict.requiresSize, sizes[primary]?.stock.permitsChoice == true,
                  !decision.reasonRefs.isEmpty, Set(reasons).count == reasons.count,
                  refs(reasons, belongTo: primary) else { throw FitMatchFitDecisionService.Failure.invalid }
        } else if decision.verdict.requiresSize || !decision.reasonRefs.isEmpty || !decision.riskRefs.isEmpty {
            throw FitMatchFitDecisionService.Failure.invalid
        }
        if let alternative = decision.alternativeSizeID {
            let benefitsAndCosts = decision.alternativeBenefitRefs + decision.alternativeCostRefs
            guard let primary, primary != alternative, sizes[alternative]?.stock.permitsChoice == true,
                  !decision.alternativeBenefitRefs.isEmpty,
                  Set(benefitsAndCosts).count == benefitsAndCosts.count,
                  refs(benefitsAndCosts, belongTo: alternative, comparedWith: primary) else {
                throw FitMatchFitDecisionService.Failure.invalid
            }
        } else if !decision.alternativeBenefitRefs.isEmpty || !decision.alternativeCostRefs.isEmpty {
            throw FitMatchFitDecisionService.Failure.invalid
        }
        if decision.verdict == .conditional {
            guard let condition = decision.conditionCode,
                  ["moreRoom", "closerFit", "layering", "shorterLength", "longerLength", "checkFit",
                   "thinInner", "similarFit"].contains(condition)
            else { throw FitMatchFitDecisionService.Failure.invalid }
        } else if decision.conditionCode != nil {
            throw FitMatchFitDecisionService.Failure.invalid
        }
        if decision.verdict == .tryOn, decision.riskRefs.isEmpty && decision.uncertaintyCodes.isEmpty {
            throw FitMatchFitDecisionService.Failure.invalid
        }
        if decision.verdict == .hold {
            let options = Set(sizes.values.filter { $0.stock.permitsChoice }.map(\.id))
            let records = decision.holdEvidenceBySize
            guard !options.isEmpty, records.count == options.count, Set(records.map(\.sizeID)) == options,
                  records.allSatisfy({ !$0.refs.isEmpty && refs($0.refs, belongTo: $0.sizeID) }) else {
                throw FitMatchFitDecisionService.Failure.invalid
            }
        } else if !decision.holdEvidenceBySize.isEmpty {
            throw FitMatchFitDecisionService.Failure.invalid
        }
        let uncertainty = Set(decision.uncertaintyCodes)
        let missing = Set(decision.missingEvidenceCodes)
        guard uncertainty.count == decision.uncertaintyCodes.count,
              uncertainty.isSubset(of: ["unknownShoulderStructure", "unknownStock", "singleObservation", "unknownStretch",
                                        "unknownFit", "partialMeasurements", "mixedFeedback", "unrated", "unknownStructure", "limitedEvidence"]),
              missing.count == decision.missingEvidenceCodes.count,
              missing.isSubset(of: ["measurements", "feedback", "structure", "fit", "stretch", "bodyChart", "comparableGarment", "coverage"]),
              (decision.verdict == .insufficientEvidence) == !missing.isEmpty else {
            throw FitMatchFitDecisionService.Failure.invalid
        }
    }
}

@MainActor
enum FitMatchFitDecisionService {
    enum Failure: Error { case invalid, signedOut, notSaved }

    nonisolated struct Request: Encodable, Sendable {
        let action = "size_decision_v2"
        let requestId, productId, variantId: UUID
        let requestedGroup: String?
        let consent: Bool
        let consentId: UUID?
        let reanalyze: Bool
        let checkOnly: Bool
        let sizeIds: [UUID]
        let build: String?
    }

    private nonisolated struct RecordRequest: Encodable, Sendable {
        let p_request_id: UUID
    }

    private nonisolated struct SaveRequest: Encodable, Sendable {
        let p_request_id: UUID
        let p_input_version: String
    }

    static func decode(_ data: Data) throws -> FitMatchFitDecisionResult {
        try JSONDecoder().decode(FitMatchFitDecisionResult.self, from: data)
    }

    static func analyze(
        target: FitMatchFitDecisionTarget, request: UUID, owner: UUID, consentId: UUID?,
        reanalyze: Bool = false, checkOnly: Bool = false
    ) async throws -> FitMatchFitDecisionResult {
        let runtime = target.variant
        guard Set(runtime.sizes.map(\.id)).count == runtime.sizes.count else { throw Failure.invalid }
        let params = Request(requestId: request, productId: target.productID, variantId: runtime.id,
                             requestedGroup: target.requestedGroup, consent: consentId != nil, consentId: consentId, reanalyze: reanalyze,
                             checkOnly: checkOnly, sizeIds: runtime.sizes.map(\.id),
                             build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        let client = try await authenticated(owner)
        let wire: (Data, Int) = try await client.functions.invoke("fitmatch-advice",
            options: FunctionInvokeOptions(body: params)) { data, response in (data, response.statusCode) }
        try checkRequest(client, owner: owner)
        guard wire.1 == 200 else { throw Failure.invalid }
        let result = try decode(wire.0)
        let expected = Dictionary(uniqueKeysWithValues: runtime.sizes.map { ($0.id, $0.sizeLabel) })
        try result.validate(owner: owner, request: request, product: target.productID,
                            variant: runtime.id, group: target.groupCode, requested: target.requestedGroup, expectedSizes: expected)
        guard consentId != nil || result.origin == .measurementsOnly else { throw Failure.invalid }
        return result
    }

    static func save(_ result: FitMatchFitDecisionResult, owner: UUID) async throws {
        try result.validate(owner: owner)
        guard result.canRecord, result.state != .noComparableData else { throw Failure.invalid }
        let client = try await authenticated(owner)
        if result.origin == .ai, FitMatchSizeAIConsent.choice(for: owner) != true { throw Failure.invalid }
        let response: Bool = try await client.rpc("fitmatch_fit_save_v2",
            params: SaveRequest(p_request_id: result.id, p_input_version: result.inputVersion)).execute().value
        try checkRequest(client, owner: owner)
        guard response else { throw Failure.notSaved }
    }

    static func history(owner: UUID, offset: Int) async throws -> [FitMatchFitDecisionResult] {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-fitmatchUITesting") {
            guard offset == 0, let mode = FitMatchFitDecisionFixture.mode,
                  let record = FitMatchFitDecisionFixture.make(owner: owner, mode: mode) else { return [] }
            return [record]
        }
        #endif
        let client = try await authenticated(owner)
        let data = try await client.rpc("fitmatch_fit_history_v2", params: ["p_offset": offset]).execute().data
        try checkRequest(client, owner: owner)
        let page = try JSONDecoder().decode([FitMatchFitDecisionResult].self, from: data)
        for entry in page {
            try entry.validate(owner: owner)
            guard entry.canRecord else { throw Failure.invalid }
        }
        return page
    }

    static func hideHistory(owner: UUID, requestID: UUID) async throws {
        let client = try await authenticated(owner)
        let deleted: UUID? = try await client.rpc("fitmatch_fit_hide_v2",
            params: RecordRequest(p_request_id: requestID)).execute().value
        try checkRequest(client, owner: owner)
        guard deleted == requestID else { throw Failure.invalid }
    }

    static func grant(owner: UUID) async throws -> UUID {
        let client = try await authenticated(owner)
        let grant: UUID = try await client.rpc("fitmatch_fit_grant_v2").execute().value
        try checkRequest(client, owner: owner)
        return grant
    }

    static func revoke(owner: UUID) async throws {
        let client = try await authenticated(owner)
        let revoked: Bool = try await client.rpc("fitmatch_fit_revoke_v2").execute().value
        try checkRequest(client, owner: owner)
        guard revoked else { throw Failure.notSaved }
    }

    private static func authenticated(_ owner: UUID) async throws -> SupabaseClient {
        guard let client = FitMatchSupabaseClientProvider.shared else { throw Failure.signedOut }
        let session = try await client.auth.session
        guard session.user.id == owner, !session.user.isAnonymous else { throw Failure.signedOut }
        try checkRequest(client, owner: owner)
        return client
    }

    private static func checkRequest(_ client: SupabaseClient, owner: UUID) throws {
        try Task.checkCancellation()
        guard client.auth.currentUser?.id == owner else { throw Failure.signedOut }
    }
}
