#if FITMATCH_QA && targetEnvironment(simulator)
import Foundation
import SwiftData
import Testing
@testable import FitMatch

/// Opt-in. Uses only the development project and the release runner's two
/// dedicated accounts, ownership ledger, exact read-back and cleanup.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["FITMATCH_QA_RETAILER_JOURNEY"] == "1"))
struct FitMatch13RetailerJourneyTests {
    private struct Sample {
        let key: String
        let url: String
        let size: String
        let reference: String
        let explicitGroup: FitMatchComparisonGroup?
        let audienceBlocked: Bool
        init(_ key: String, _ url: String, _ size: String, against reference: String,
             choose group: FitMatchComparisonGroup? = nil, audienceBlocked: Bool = false) {
            self.key = key
            self.url = url
            self.size = size
            self.reference = reference
            explicitGroup = group
            self.audienceBlocked = audienceBlocked
        }
    }

    // Explicit choices in both directions. Never select a candidate by order.
    private let samples = [
        // Verify canonical comparison across retailers in both directions.
        Sample("6193571", "https://www.musinsa.com/products/6193571", "M", against: "551151802"),
        Sample("551151802", "https://www.zara.com/kr/ko/코튼-린넨-컬러-블록-티셔츠-p06264301.html", "M (KR 95-100)", against: "6193571"),
        Sample("1481640", "https://www.musinsa.com/products/1481640", "M", against: "1144989"),
        Sample("1144989", "https://www.musinsa.com/products/1144989", "M", against: "1481640"),
        Sample("E485454", "https://www.uniqlo.com/kr/ko/products/E485454-000/00?colorDisplayCode=65", "M", against: "E489060"),
        Sample("E489060", "https://www.uniqlo.com/kr/ko/products/E489060-000/00", "M", against: "E485454"),
        Sample("E487214", "https://www.uniqlo.com/kr/ko/products/E487214-000/00", "82", against: "E488739", choose: .pants),
        Sample("E488739", "https://www.uniqlo.com/kr/ko/products/E488739-000/00", "M", against: "E487214", choose: .pants),
        Sample("E491320-001", "https://www.uniqlo.com/kr/ko/products/E491320-001/00", "140(10-11세)", against: "E491320-002", audienceBlocked: true),
        Sample("E491320-002", "https://www.uniqlo.com/kr/ko/products/E491320-002/00", "140(10-11세)", against: "E491320-001", audienceBlocked: true),
        Sample("553949188", "https://www.zara.com/kr/ko/릴렉스핏-배색-티셔츠-p00722370.html", "M (KR 95-100)", against: "605245034"),
        Sample("605245034", "https://www.zara.com/kr/ko/인터록-릴렉스핏-티셔츠--04-p05584471.html", "M (KR 95-100)", against: "553949188"),
        Sample("GM0026073163535", "https://www.ssfshop.com/8-seconds/GM0026073163535/good", "M", against: "GM0026090910772"),
        Sample("GM0026090910772", "https://www.ssfshop.com/8-seconds/GM0026090910772/good", "M", against: "GM0026073163535")
    ]

    private struct Saved {
        let model: ShoppingProductViewModel
        let item: UserFit
        let identity: FitMatchClosetRegistrationServerIdentity
        let closetID: UUID
    }

    @Test func liveRetailerJourneys() async throws {
        let config = try ReleaseAuthConfiguration.load(full: false, env: ProcessInfo.processInfo.environment)
        guard Bundle.main.bundleIdentifier == "com.ljy4337.fitmatch.qa",
              Bundle.main.object(forInfoDictionaryKey: "FitMatchSupabaseURL") as? String == ReleaseAuthConfiguration.base else {
            throw ReleaseAuthFailure.blocked("development_app_required")
        }
        let run = try ReleaseAuthenticatedRun(config: config)
        let owner = try await run.live("A")
        let observer = try await run.live("B")
        for client in [owner, observer] {
            guard try await client.listClosetItems().items.isEmpty,
                  try await client.fetchVNextComparisonHistory().isEmpty else {
                throw ReleaseAuthFailure.blocked("empty_dedicated_accounts_required")
            }
        }
        let coordinator = FitMatchServerAuthorityCoordinator(remote: owner)
        let schema = Schema(FitMatchSchemaV1.models)
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let sync = FitMatchClosetSyncCoordinator(remote: owner)
        var saved: [String: Saved] = [:]
        var report: [String: [String]] = [:]
        func log(_ key: String, _ message: String) throws {
            report[key, default: []].append(message)
            try JSONEncoder().encode(report).write(to: config.output, options: .atomic)
        }
        func failed(_ key: String, _ error: Error) {
            let code = (error as? ReleaseAuthFailure)?.code ?? String(describing: type(of: error))
            try? log(key, code)
            Issue.record("\(key) \(code)")
        }

        for sample in samples {
            do {
                try log(sample.key, "loading")
                let model = ShoppingProductViewModel(initialURL: sample.url,
                    metricsRecorder: HeadlessNoopMetricsRecorder(), serverAuthorityCoordinator: coordinator)
                let outcome = await FitMatchLinkClosetRegistrationAction.load(urlString: sample.url,
                    makeViewModel: { _ in model }, existingBrand: { _ in nil })
                guard case .loaded(let prep) = outcome, let product = prep.parsedProduct else {
                    throw ReleaseAuthFailure.failed("link_load")
                }
                let server = prep.serverRegistrationContext
                try log(sample.key, "\(server.classificationState) \(product.sizes.count) sizes")
                let matches = product.sizes.filter { $0.name == sample.size }
                guard prep.canBeginRegistration, matches.count == 1, let size = matches.first,
                      server.isRegisterable(displaySizeID: size.id), let identity = server.identity(for: size.id),
                      let observation = server.sourceObservationID else {
                    throw ReleaseAuthFailure.failed("missing_registration_authority")
                }
                let choice = model.requiresComparisonGroupSelection ? sample.explicitGroup : nil
                if choice != nil { try log(sample.key, "explicit group") }
                guard let group = server.comparisonGroupCode ?? choice?.rawValue else {
                    throw ReleaseAuthFailure.failed("group_required")
                }
                let gender = product.productTargetGender
                let submission = try FitMatchComparedProductClosetRegistration.prepareServerFirstSubmission(
                    .init(product: product, selectedSize: size, serverIdentity: identity,
                        hasMeasurementEligibilityProof: server.isRegisterable(displaySizeID: size.id),
                        activeClosetItems: saved.values.map(\.item), brandName: model.brand,
                        gender: gender, genderCode: gender.taxonomyCode, productName: product.name,
                        category: model.category.serviceGroup, categoryCode: server.categoryCode ?? "",
                        detailCategory: prep.detailCategory, detailCategoryCode: server.detailCode ?? "",
                        comparisonGroupCode: choice?.rawValue, sourceObservationID: observation, isRepresentative: false,
                        didExplicitlyChangeClassification: false))
                try log(sample.key, "register \(group) \(sample.size)")
                let request = submission.remoteRequest
                let row = try await run.create(request)
                guard row.externalProductID == sample.key, row.productSizeID == identity.productSizeID,
                      row.comparisonGroupCode == group,
                      row.comparisonGroupSource == (choice == nil ? "RETAILER_CATEGORY" : "USER_SELECTED"),
                      let receipt = row.sourceMeasurementSnapshot,
                      receipt.productID == identity.productID, receipt.productVariantID == identity.productVariantID,
                      receipt.productSizeID == identity.productSizeID, receipt.sourceObservationID == observation,
                      let raw = row.sourceMeasurements, raw.count == receipt.sourceMeasurementCount,
                      raw.contains(where: { ($0.rawValue ?? 0) > 0 }) else {
                    throw ReleaseAuthFailure.failed("closet_receipt")
                }
                let item = try sync.projectAuthoritativeRegistration(row, expected: request,
                    acceptedClosetItemID: row.closetItemID, modelContext: context)
                guard item.id == row.clientItemID, item.comparisonGroupCode == group else {
                    throw ReleaseAuthFailure.failed("local_projection")
                }
                saved[sample.key] = Saved(model: model, item: item, identity: identity, closetID: row.closetItemID)
                try log(sample.key, "saved \(raw.count) measurements")
            } catch { failed(sample.key, error) }
        }
        let localIDs = Set(saved.values.map(\.item.id))
        for sample in samples {
            do {
                guard let target = saved[sample.key], let reference = saved[sample.reference],
                      target.identity.productID != reference.identity.productID else {
                    throw ReleaseAuthFailure.failed("distinct_target_and_reference_required")
                }
                try log(sample.key, "candidates")
                if target.model.requiresComparisonGroupSelection, let choice = sample.explicitGroup {
                    target.model.selectComparisonGroupForCurrentComparison(choice)
                }
                guard let plan = await target.model.loadServerReferenceSelectionPlan(localClientItemIDs: localIDs),
                      plan.target.productID == target.identity.productID,
                      plan.targetVariantID == target.identity.productVariantID else {
                    throw ReleaseAuthFailure.failed("candidate_target")
                }
                let matches = plan.candidates.filter { $0.isSelectable && $0.clientItemID == reference.item.id
                    && $0.closetItemID == reference.closetID }
                if sample.audienceBlocked {
                    guard matches.isEmpty, plan.blockedCandidates.contains(where: {
                        $0.clientItemID == reference.item.id && $0.closetItemID == reference.closetID
                            && !$0.isSelectable && $0.reasonCode == "INCOMPATIBLE_AUDIENCE"
                    }) else { throw ReleaseAuthFailure.failed("audience_policy") }
                    try log(sample.key, "blocked INCOMPATIBLE_AUDIENCE")
                    continue
                }
                guard matches.count == 1 else {
                    throw ReleaseAuthFailure.failed("explicit_candidate_unavailable")
                }
                try log(sample.key, "authorize \(sample.reference)")
                guard let permit = await target.model.authorizeReferenceForComparison(reference.item,
                    allowsManualSelection: true) else { throw ReleaseAuthFailure.failed("begin") }
                let index = run.ledger.comparisons.count
                run.ledger.comparisons.append(.init(clientID: permit.clientHistoryID,
                    referenceClientID: reference.item.id, targetID: target.identity.productID,
                    variantID: target.identity.productVariantID, serverID: permit.runID))
                try run.saveLedger()
                let analysis = try RecommendationService().analyzeVNextComparison(permit: permit)
                guard analysis.analyses.count > 1, analysis.authorizedCandidateProductSizeIDs.contains(target.identity.productSizeID),
                      analysis.recommended.rank == 1 else { throw ReleaseAuthFailure.failed("size_ranking") }
                let receipt = try await coordinator.completeAuthorizedComparison(permit: permit, analysis: analysis)
                guard receipt.completed, receipt.comparisonID == permit.runID,
                      receipt.recommendedProductSizeID == analysis.recommended.productSizeID else {
                    throw ReleaseAuthFailure.failed("completion")
                }
                run.ledger.comparisons[index].completed = true
                try run.saveLedger()
                let fresh = try await run.live("A")
                let histories = try await fresh.fetchVNextComparisonHistory().filter { $0.clientComparisonID == permit.clientHistoryID }
                guard histories.count == 1, let history = histories.first, history.id == permit.runID,
                      history.targetProductID == target.identity.productID,
                      history.targetVariantID == target.identity.productVariantID,
                      history.referenceClientItemID == reference.item.id,
                      history.recommendedProductSizeID == receipt.recommendedProductSizeID,
                      history.recommendedSizeLabel == analysis.recommended.sizeLabel,
                      history.resultEvidence == analysis.completionPayload else {
                    throw ReleaseAuthFailure.failed("history")
                }
                try log(sample.key, "compared \(analysis.analyses.count) recommended \(analysis.recommended.sizeLabel)")
            } catch { failed(sample.key, error) }
        }
        do {
            let fresh = try await run.live("A")
            let owned = try await fresh.listClosetItems().items
            guard owned.count == samples.count, Set(owned.map(\.clientItemID)) == localIDs,
                  try await fresh.fetchVNextComparisonHistory().count == samples.filter({ !$0.audienceBlocked }).count,
                  try await observer.listClosetItems().items.isEmpty,
                  try await observer.fetchVNextComparisonHistory().isEmpty else {
                throw ReleaseAuthFailure.failed("account_readback")
            }
            try log("accounts", "owner and observer verified")
        } catch { failed("accounts", error) }
        try await run.cleanup()
        try log("cleanup", run.ledger.cleanup)
    }
}
#endif
