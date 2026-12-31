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

        init(topTen key: String, _ size: String, against reference: String, choose group: FitMatchComparisonGroup) {
            self.init(key, "https://topten10.goodwearmall.com/product/\(key)/detail", size,
                      against: reference, choose: group)
        }

        init(andar key: String, _ size: String, against reference: String, choose group: FitMatchComparisonGroup) {
            self.init(key, "https://andar.co.kr/product/detail.html?product_no=\(key)", size,
                      against: reference, choose: group)
        }
    }

    // Explicit choices in both directions. Never select a candidate by order.
    private let existingSamples = [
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

    // Use exact links for offers. A regular product link keeps its length in the size label.
    private let andarSamples = [
        Sample("9500", "https://m.andar.co.kr/product/detail.html?product_no=9500", "M (숏)", against: "8492", choose: .pants),
        Sample("8492", "https://andar.co.kr/product/detail.html?product_no=8492&item_code=P0000MOQ00FS", "M", against: "9500", choose: .pants),
        Sample("19343", "https://andar.co.kr/product/detail.html?product_no=19343&item_code=P000BCPZ000A", "S", against: "8616", choose: .outerwear),
        Sample("8616", "https://andar.co.kr/product/detail.html?product_no=8616", "M", against: "19343", choose: .outerwear),
        Sample(andar: "7745", "M (숏)", against: "15415", choose: .pants),
        Sample(andar: "15415", "M (숏)", against: "7745", choose: .pants),
        Sample(andar: "10006", "M (스탠다드)", against: "12804", choose: .pants),
        Sample(andar: "12804", "M (스탠다드)", against: "10006", choose: .pants),
        Sample(andar: "10950", "M (9부)", against: "8802", choose: .pants),
        Sample(andar: "8802", "M (8.2부)", against: "10950", choose: .pants),
        Sample(andar: "12485", "M (숏)", against: "9611", choose: .pants),
        Sample(andar: "9611", "M (롱)", against: "12485", choose: .pants),
        Sample(andar: "12646", "M (숏)", against: "9500", choose: .pants),
        Sample(andar: "19870", "M (스탠다드)", against: "7745", choose: .pants),
        Sample(andar: "10880", "M", against: "8615", choose: .outerwear),
        Sample(andar: "8615", "M", against: "10880", choose: .outerwear),
        Sample(andar: "19768", "M", against: "19351", choose: .outerwear),
        Sample(andar: "19351", "M", against: "19768", choose: .outerwear),
        Sample(andar: "15373", "M", against: "12486", choose: .tops),
        Sample(andar: "12486", "M", against: "15373", choose: .tops),
        Sample(andar: "12503", "M", against: "18763", choose: .tops),
        Sample(andar: "18763", "M", against: "12503", choose: .tops),
        Sample(andar: "18762", "M", against: "19323", choose: .tops),
        Sample(andar: "19323", "M", against: "18762", choose: .tops),
        Sample(andar: "10312", "M", against: "12503", choose: .tops),
        Sample(andar: "19762", "M", against: "14128", choose: .innerwear),
        Sample(andar: "14128", "M", against: "19762", choose: .innerwear),
        Sample(andar: "19779", "M", against: "15005", choose: .innerwear),
        Sample(andar: "15005", "M", against: "19779", choose: .innerwear),
        Sample(andar: "5752", "M (8.2부 - 화이트)", against: "6970", choose: .pants),
        Sample(andar: "6970", "M (9부)", against: "5752", choose: .pants),
        Sample(andar: "15429", "M", against: "12486", choose: .tops),
        Sample(andar: "18965", "M", against: "15373", choose: .tops)
    ]

    private let bandSamples = [
        Sample(andar: "16698", "M (후크형)", against: "18859", choose: .innerwear),
        Sample(andar: "18859", "M (후크형)", against: "16698", choose: .innerwear),
        Sample(andar: "16055", "M", against: "16065", choose: .innerwear),
        Sample(andar: "16065", "M", against: "16055", choose: .innerwear),
        Sample(andar: "18394", "M", against: "14744", choose: .innerwear),
        Sample(andar: "14744", "M", against: "18394", choose: .innerwear),
        Sample(andar: "18866", "M (노후크형)", against: "18973", choose: .innerwear),
        Sample(andar: "18973", "M (노후크형)", against: "18866", choose: .innerwear)
    ]

    private let topTenSamples = [
        Sample(topTen: "MSG1JP1006BK", "XL(105)", against: "MSG4KG1402BK", choose: .outerwear),
        Sample(topTen: "MSG4KG1402BK", "L(100)", against: "MSG1JP1006BK", choose: .outerwear),
        Sample(topTen: "MSG2WC2502SNV", "M(90)", against: "MSG5WC2901WT", choose: .tops),
        Sample(topTen: "MSG5WC2901WT", "M(90)", against: "MSG2WC2502SNV", choose: .tops),
        Sample(topTen: "MSG4PP1411BK", "L(540)", against: "MSG5DP1541MBL", choose: .pants),
        Sample(topTen: "MSG5DP1541MBL", "M(31)", against: "MSG4PP1411BK", choose: .pants)
    ]

    private struct Saved {
        let model: ShoppingProductViewModel
        let item: UserFit
        let identity: FitMatchClosetRegistrationServerIdentity
        let closetID: UUID
    }

    @Test func liveRetailerJourneys() async throws {
        let linkedAndar = andarSamples + bandSamples + [
            Sample(andar: "9973", "M", against: "19870", choose: .pants),
            Sample(andar: "8794", "M", against: "19762", choose: .innerwear)
        ]
        let allSamples = ProcessInfo.processInfo.environment["FITMATCH_QA_ANDAR_ONLY"] == "1"
            ? linkedAndar : existingSamples + linkedAndar + topTenSamples
        let selected = Set((ProcessInfo.processInfo.environment["FITMATCH_QA_RETAILER_KEYS"] ?? "").split(separator: ",").map(String.init))
        let samples = allSamples.filter { selected.isEmpty || selected.contains($0.key) }
        guard !samples.isEmpty, selected.isEmpty || (samples.count == selected.count && samples.allSatisfy({ selected.contains($0.reference) })) else {
            throw ReleaseAuthFailure.blocked("invalid_retailer_sample_pairs")
        }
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
            let code = (error as? ReleaseAuthFailure)?.code
                ?? "\(String(describing: type(of: error)))_\((error as NSError).domain)_\((error as NSError).code)"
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
                if product.sourceName == AndarParser.name || product.sourceName == TopTenParser.name {
                    let source = product.sourceName == AndarParser.name ? AndarParser.source : TopTenParser.source
                    guard raw.count == size.measurementRecords.count,
                          size.measurementRecords.allSatisfy({ expected in
                              raw.filter { $0.sourceCode == source && $0.rawLabel == expected.rawLabel
                                  && $0.rawValue == expected.value && $0.rawUnitCode == "cm" }.count == 1
                          }) else { throw ReleaseAuthFailure.failed("retailer_source_values") }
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
                guard !FitMatchClosetClassificationEditPolicy.isExplicitSet(reference.item) else {
                    throw ReleaseAuthFailure.failed("reference_treated_as_mixed_set")
                }
                guard reference.item.fitMatchServerReferenceSnapshot() != nil else {
                    throw ReleaseAuthFailure.failed("reference_snapshot_missing")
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
                if sample.size.contains("후크") {
                    let suffix = sample.size.contains("노후크") ? " (노후크형)" : " (후크형)"
                    guard analysis.analyses.allSatisfy({ $0.sizeLabel.hasSuffix(suffix) }) else {
                        throw ReleaseAuthFailure.failed("mixed_band_basis")
                    }
                }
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
