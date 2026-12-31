#if FITMATCH_QA
import XCTest
import SwiftUI
import SwiftData
@testable import FitMatch

@MainActor
final class FitMatchShoppingDecisionTests: XCTestCase {
    typealias Advice = FitMatchSizeAdvice
    typealias Decision = FitMatchShoppingDecision
    private let owner = UUID()
    private let labels = ["S", "M", "L", "XL"]
    private let names = ["옥스퍼드 셔츠", "코튼 셔츠", "스트라이프 셔츠", "데님 셔츠", "린넨 셔츠"]

    func testSizeAIConsentIsExplicitAccountScopedAndRevocable() throws {
        let name = "FitMatchSizeAIConsentTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let another = UUID()
        XCTAssertNil(FitMatchSizeAIConsent.choice(for: owner, defaults: defaults))
        FitMatchSizeAIConsent.save(true, for: owner, defaults: defaults)
        XCTAssertEqual(FitMatchSizeAIConsent.choice(for: owner, defaults: defaults), true)
        XCTAssertNil(FitMatchSizeAIConsent.choice(for: another, defaults: defaults))
        FitMatchSizeAIConsent.save(false, for: owner, defaults: defaults)
        XCTAssertEqual(FitMatchSizeAIConsent.choice(for: owner, defaults: defaults), false)
        FitMatchSizeAIConsent.clear(for: owner, defaults: defaults)
        XCTAssertNil(FitMatchSizeAIConsent.choice(for: owner, defaults: defaults))
    }

    private func wardrobe(_ widths: [Double], status: String = "dispersed", fits: [String] = [],
                          comfort: String? = nil, lengths: [Double] = [],
                          partial: Bool = false, badRow: Bool = false,
                          group: String = "A", product: String = "비공개 입력 금지", pantLengthOnly: Bool = false,
                          sizes: [[Double]] = [[48,66],[52,68],[56,70],[60,72]],
                          sizeLabels: [String]? = nil, shoulders: [Double] = []) throws -> PersonalSizeSnapshot {
        let ids = sizes.map { _ in UUID().uuidString }
        let items = widths.map { _ in UUID().uuidString }
        var garments: [[String: Any]] = []
        for i in widths.indices {
            var facts: [[String: Any]] = []
            for n in sizes.indices {
                facts.append(["code":"chest_width", "basis": badRow && n == 1 ? "different" : "chest_pit_to_pit",
                              "mode":"CANONICAL","unit":"cm","weight":1.0, "owned":widths[i],
                              "target":sizes[n][0], "size_id":ids[n]])
                if shoulders.indices.contains(i) {
                    facts.append(["code":"shoulder_width", "basis":"shoulder_seam_to_seam",
                                  "mode":"CANONICAL","unit":"cm","weight":1.0, "owned":shoulders[i],
                                  "target":sizes[n][2], "size_id":ids[n]])
                }
                if !partial {
                    let length: Double = lengths.indices.contains(i) ? lengths[i] : 66.0 + (widths[i] - 48.0) / 2.0
                    facts.append(["code":"back_length","basis":"back_neck_to_hem","mode":"CANONICAL","unit":"cm",
                                  "weight":1.0, "owned":length, "target":sizes[n][1],"size_id":ids[n]])
                }
            }
            var garment: [String: Any] = ["id":items[i],"name":names[i],"size":["XS","S","M","XL","2XL"][i],"measurements":facts]
            if pantLengthOnly {
                garment["name"] = "데님 팬츠"
                garment["measurements"] = sizes.indices.map { index -> [String: Any] in
                    ["code":"outseam","unit":"cm","basis":"outseam_full","size_id":ids[index],
                     "mode":"CANONICAL","weight":1,"owned":102,"target":100 + index]
                }
            }
            garment["comfort"] = comfort
            if fits.indices.contains(i) { garment["fit"] = fits[i] }
            garments.append(garment)
        }
        let excluded = status == "direction_only" || status == "missing_core"
        let body: [String: Any] = [
            "owner_id":owner.uuidString,"product_id":UUID().uuidString,"variant_id":UUID().uuidString,
            "request_id":UUID().uuidString,"product_name":product, "group_code":group,
            "created_at":"2026-12-28","policy":"personal-size-v1","status":status,"results":[],
            "garments":garments,"used_ids":excluded ? [] : items,
            "excluded": excluded ? items.map { ["id":$0, "reason":comfort ?? "missing_core"] } : [],
            "sizes":ids.indices.map { ["id":ids[$0],"label":(sizeLabels ?? labels)[$0]] }
        ]
        let s = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: JSONSerialization.data(withJSONObject: body))
        try s.validate(owner: owner)
        return s
    }

    private func decision(_ s: PersonalSizeSnapshot) throws -> Decision {
        Decision(plan: try XCTUnwrap(Advice.plan(s, owner: owner)))
    }

    #if DEBUG
    private final class PausedParser: ProductURLParsing {
        let pause = AsyncStream<Void>.makeStream()
        func canParse(_ url: URL) -> Bool { true }
        func parse(from url: URL) async throws -> ParsedProductInfo {
            for await _ in pause.stream { break }
            throw URLError(.notConnectedToInternet)
        }
    }

    // Mirror ContentView ownership. The app session and tab controller outlive
    // the sheet. Neither should be created or torn down by a dismissal.
    private static let sheetSession = FitMatchAuthSessionStore(client: nil)
    private static let sheetTabs = TabBarVisibilityController()

    private struct SheetHost<Content: View>: View {
        @State var showing = true
        let content: Content
        var body: some View {
            Color.gray.sheet(isPresented: $showing) { content }
        }
    }

    func testSharedProductLoadsInCompactSheetThenExpands() async throws {
        let source = HeadlessJourneyFixture(provider: .musinsa)
        let parser = PausedParser()
        let model = ShoppingProductViewModel(initialURL: source.url.absoluteString,
            parserService: ProductURLParserService(musinsaParser: parser),
            metricsRecorder: HeadlessNoopMetricsRecorder(),
            serverAuthorityCoordinator: FitMatchServerAuthorityCoordinator(remote: JourneyRecordingRemote()))
        let schema = Schema(FitMatchSchemaV1.models)
        let db = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let probe = FitMatchReleaseSelectionProbe()
        let content = SheetHost(content:
            NavigationStack {
                CompareFlowSheet(testingViewModel: model, initialURL: source.url.absoluteString)
            }
            .presentationDragIndicator(.visible)
            .modelContainer(db)
            .environmentObject(Self.sheetSession)
            .environmentObject(Self.sheetTabs)
            .environment(\.fitMatchReleaseSelectionProbe, probe)
        )
        let host = UIHostingController(rootView: content)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let oldWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            parser.pause.continuation.finish()
            window.isHidden = true
            window.rootViewController = nil
            probe.flow = nil
            probe.result = nil
            oldWindow?.makeKeyAndVisible()
        }
        func wait(for state: String) async throws {
            let end = ContinuousClock.now + .seconds(8)
            while probe.flow?.releaseSelectionStep != state, ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(probe.flow?.releaseSelectionStep, state)
            try await Task.sleep(for: .milliseconds(800))
        }
        try await wait(for: "loading")
        let sheet = try XCTUnwrap(host.presentedViewController?.view)
        let height = sheet.bounds.height
        XCTAssertGreaterThan(height, 190)
        XCTAssertLessThan(height, window.bounds.height * 0.6)
        let capture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let shot = XCTAttachment(image: capture)
        shot.name = "compact-loading"
        shot.lifetime = .keepAlways
        add(shot)
        parser.pause.continuation.finish()
        try await wait(for: "error")
        XCTAssertGreaterThan(sheet.bounds.height, window.bounds.height * 0.75)
        let expanded = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
        expanded.name = "expanded-recovery"
        expanded.lifetime = .keepAlways
        add(expanded)
        // Exercise dismissal while the presenter still has a scene, before
        // dismantling the separate test window.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            host.dismiss(animated: false) { done.resume() }
        }
        XCTAssertNil(host.presentedViewController)
    }
    #endif

    func testGuideUsesExactSizeAndBothOwnedMeasurements() throws {
        let snapshot = try wardrobe([54, 56], comfort: "good", lengths: [73, 73],
            sizes: [[52,70], [55,72], [58,74], [61,76]])
        let d = try decision(snapshot)
        let guide = try XCTUnwrap(FitMatchSizeGuide(snapshot, decision: d))
        XCTAssertEqual(guide.choice.id, snapshot.sizes[1].id)
        XCTAssertEqual(guide.measurements.count, 2)
        XCTAssertEqual(guide.measurements[snapshot.garments[0].id]?["chest_width"], 54)
        XCTAssertEqual(guide.measurements[snapshot.garments[1].id]?["chest_width"], 56)
        XCTAssertTrue(guide.insight(for: guide.choice, kind: "셔츠").contains("1cm 짧아요"))
        XCTAssertTrue(guide.tradeoff(for: guide.choice, excluding: [])?.contains("3cm 넓어요") == true)
        XCTAssertNil(guide.tradeoff(for: guide.choice, excluding: Set(snapshot.sizes.map(\.id))))
        XCTAssertFalse(guide.heading(for: guide.choice, stock: .soldOut).contains("추천"))
        let large = try XCTUnwrap(guide.table.first { $0.size.label == "L" })
        XCTAssertTrue(guide.insight(for: large, kind: "셔츠").contains("2~4cm 넓어요"))
        XCTAssertEqual(d.pick?.id, snapshot.sizes[1].id)
        XCTAssertNil(FitMatchSizeGuide(try wardrobe([54, 56]), decision: d))
    }

    func testGuideLeadsWithShoulderTradeoffForUnratedOuterwear() throws {
        let snapshot = try wardrobe([74, 65, 70, 78], lengths: [77, 67, 76, 78], group: "B",
            sizes: [[71, 75, 51], [75, 76, 53], [79, 77, 55]],
            sizeLabels: ["XXL", "3XL", "4XL"], shoulders: [58, 54, 56, 60])
        let rows = Advice.tableFor(snapshot, items: snapshot.used)
        let pick = try XCTUnwrap(rows.first { $0.size.label == "3XL" })
        let alternative = try XCTUnwrap(rows.first { $0.size.label == "4XL" })
        let decision = Decision(plan: .init(snapshot: snapshot, fallback: .suggest(pick)))
        let guide = try XCTUnwrap(FitMatchSizeGuide(snapshot, decision: decision))
        XCTAssertEqual(guide.heading(for: guide.choice, stock: .unknown), "실측 기준, 3XL부터 입어 보세요")
        let caution = try XCTUnwrap(guide.purchaseCheck(for: guide.choice, kind: "아우터", stock: .unknown))
        XCTAssertTrue(caution.contains("어깨너비가 53cm"))
        XCTAssertTrue(caution.contains("내 아우터 4벌 중 가장 좁은 옷보다도 1cm 좁아요"))
        XCTAssertFalse(guide.purchaseCheck(for: guide.choice, kind: "아우터", stock: .soldOut)?
            .contains("입어 보세요") ?? true)
        XCTAssertTrue(guide.insight(for: guide.choice, kind: "아우터")
            .contains("가슴단면·뒷기장은 내 아우터 4벌의 실측 범위에 들어요"))

        let tradeoff = try XCTUnwrap(guide.tradeoff(for: guide.choice, excluding: []))
        XCTAssertTrue(tradeoff.contains("어깨에 여유가 필요하면 4XL 사이즈를 입어 보세요"))
        XCTAssertTrue(tradeoff.contains("어깨너비가 2cm 넓어요"))
        XCTAssertTrue(tradeoff.contains("가슴단면 +4cm"))
        XCTAssertTrue(tradeoff.contains("뒷기장 +1cm"))
        XCTAssertNil(guide.tradeoff(for: guide.choice, excluding: [alternative.id]))
        XCTAssertEqual(guide.heading(for: guide.choice, stock: .soldOut), "3XL 사이즈는 품절이에요")
        XCTAssertEqual(guide.heading(for: alternative, stock: .inStock), "4XL 사이즈를 보고 있어요")
        XCTAssertEqual(guide.choice.id, pick.id)
        XCTAssertFalse(guide.recommends)
    }

    func testTemporaryMeasurementsAreScopedToAccountAndRemovedOnLogout() throws {
        let store = FitMatchRecentSizeGuide()
        let first = try wardrobe([54,56])
        let second = try wardrobe([58,62])
        let other = UUID()
        store.recordSessionResult(first, owner: other)
        XCTAssertTrue(store.sessionResults(owner: owner).isEmpty)
        store.recordSessionResult(first, owner: owner)
        store.recordSessionResult(first, owner: owner)
        store.recordSessionResult(second, owner: owner)
        XCTAssertTrue(store.sessionResults(owner: other).isEmpty)
        store.removeSessionResult(owner: other, requestID: first.id)
        XCTAssertEqual(store.sessionResults(owner: owner).map(\.id), [second.id, first.id])
        store.removeSessionResult(owner: owner, requestID: first.id)
        XCTAssertEqual(store.sessionResults(owner: owner).map(\.id), [second.id])
        store.clear()
        XCTAssertTrue(store.sessionResults(owner: owner).isEmpty)
    }

    func testGuideDoesNotRecommendFromUnratedOrConflictingEvidence() throws {
        let s = try wardrobe([52,52])
        let guide = try XCTUnwrap(FitMatchSizeGuide(s, decision: decision(s)))
        XCTAssertFalse(guide.recommends)
        XCTAssertNil(guide.summary)
        XCTAssertFalse(guide.heading(for: guide.choice, stock: .unknown).contains("추천"))
        let broken = try wardrobe([52], partial: true, badRow: true)
        XCTAssertNil(try FitMatchSizeGuide(broken, decision: decision(broken)))
        let waiting = try wardrobe([48,60], status: "mixed_fit", fits: ["regular","over"], comfort: "good")
        XCTAssertNil(try FitMatchSizeGuide(waiting, decision: decision(waiting)))
    }

    func testLabelsNeverVoteAndOneOutlierCannotOverruleFourItems() throws {
        let same = try decision(wardrobe([52,52,52,52]))
        XCTAssertEqual(same.pick?.size.label, "M")
        let varied = try decision(wardrobe([48,56,56,56,56]))
        XCTAssertEqual(varied.pick?.size.label, "L")
        XCTAssertTrue(varied.pick?.reason.contains("5벌 중 4벌") == true)
        XCTAssertEqual(varied.pick?.items.count, 4)
        XCTAssertNil(varied.plan.snapshot.selection)
    }

    func testUnratedSingleAndPartialAndUnusableAxes() throws {
        let one = try decision(wardrobe([56], status: "unrated_single"))
        XCTAssertEqual(one.pick?.size.label, "L")
        XCTAssertNil(one.pick?.items.first?.comfort)
        let partial = try decision(wardrobe([52], status: "missing_core", partial: true))
        XCTAssertEqual(partial.pick?.size.label, "M")
        XCTAssertTrue(partial.pick?.caveat?.contains("기장") == true)
        let invalid = try decision(wardrobe([52], status: "missing_core", partial: true, badRow: true))
        guard case .recover = invalid.action else { return XCTFail("Different bases must never be averaged") }
        let absent = try decision(wardrobe([], status: "no_garments"))
        guard case .recover(let title, _) = absent.action else { return XCTFail("Do not make up a closet") }
        XCTAssertTrue(title.contains("상의"))
    }

    func testMissingPantsAndPantsWithoutWaistHaveDifferentActions() throws {
        let none = try decision(wardrobe([], status: "no_garments", group: "C"))
        guard case .recover(let title, _) = none.action else { return XCTFail() }
        XCTAssertEqual(title, "옷장에 바지가 없어요")
        let incomplete = try wardrobe([52], status: "missing_core", group: "C", pantLengthOnly: true)
        let action = try decision(incomplete).action
        guard case .recover(let reason, let detail) = action else { return XCTFail() }
        XCTAssertTrue(reason.contains("허리"))
        XCTAssertTrue(detail.contains("바지 바깥길이"))
        XCTAssertTrue(detail.contains("데님 팬츠"))
        XCTAssertFalse(detail.contains("옷장에 바지가 없어요"))
    }

    func testOneQuestionOnlyWhenAnswersChangeSize() throws {
        let fits = ["regular","regular","over","over"]
        let s = try wardrobe([48,48,60,60], status: "mixed_fit", fits: fits, comfort: "good")
        let initial = try decision(s)
        guard case .ask(let question) = initial.action else { return XCTFail("Need one fit preference") }
        XCTAssertEqual(Set(question.answers.map(\.title)), ["정핏","오버핏"])
        XCTAssertEqual(Set(question.answers.map(\.id)).count, 2)
        XCTAssertTrue(initial.plan.options.isEmpty)
        for item in question.answers {
            var state = initial
            state.answer(item.id, for: try wardrobe([48]))
            XCTAssertNil(state.pick)
            state.answer(UUID(), for: s)
            XCTAssertNil(state.pick)
            state.answer(item.id, for: s)
            XCTAssertEqual(state.pick?.size.label, item.title == "정핏" ? "S" : "XL")
            XCTAssertTrue(state.answered)
            for other in question.answers { state.answer(other.id, for: s) }
            XCTAssertEqual(state.pick?.id, item.id)
            XCTAssertFalse(state.trace.contains("옥스퍼드"))
        }
        let same = try decision(wardrobe([52,52,52,52], status: "mixed_fit", fits: fits, comfort: "good"))
        XCTAssertEqual(same.pick?.size.label, "M")
        XCTAssertNil(Advice.plan(s, owner: UUID()))
    }

    func testScatteredWardrobeUsesActualGarmentsOnce() throws {
        let s = try wardrobe([48,52,56,60])
        var state = try decision(s)
        guard case .ask(let q) = state.action else { return XCTFail("Distinct garments require a question") }
        XCTAssertEqual(q.answers.count, 4)
        XCTAssertEqual(Set(q.answers.compactMap(\.itemID)), Set(s.usedIds))
        let denim = try XCTUnwrap(q.answers.first { $0.title.contains("데님") })
        state.answer(denim.id, for: s)
        XCTAssertEqual(state.pick?.size.label, "XL")
        XCTAssertNil(s.selection)
    }

    func testOnlyDirectionalRatingsUseActualMeasurementsInsteadOfAnOffset() throws {
        for (rating, width, expected) in [("small",52.0,"L"),("large",60.0,"L")] {
            let s = try wardrobe([width], status: "direction_only", comfort: rating)
            let state = try decision(s)
            XCTAssertEqual(state.pick?.size.label, expected)
        }
        let s = try wardrobe([52], status: "direction_only", comfort: "small", lengths: [70])
        let state = try decision(s)
        guard case .ask(let q) = state.action else { return XCTFail("Width and length imply different options") }
        XCTAssertEqual(Set(q.answers.map { $0.pick.size.label }), ["L","XL"])
        let none = try decision(wardrobe([60], status: "direction_only", comfort: "small"))
        XCTAssertNil(none.pick)
    }

    func testRealTradeoffMayChangeWithModelAndInvalidReplyCannotReplaceResult() async throws {
        let s = try wardrobe([52], status: "unrated_single", lengths: [70], sizes: [[52,68],[54,70]])
        let state = try decision(s)
        XCTAssertEqual(state.plan.options.count, 2)
        let first = try XCTUnwrap(Decision.validated(state.plan, option: 1, observation: 1))
        let second = try XCTUnwrap(Decision.validated(state.plan, option: 2, observation: 2))
        XCTAssertNotEqual(first.pick?.id, second.pick?.id)
        XCTAssertEqual(second.origin, .openAI)
        XCTAssertNil(Decision.validated(state.plan, option: 0, observation: 1))
        XCTAssertNil(Decision.validated(state.plan, option: 1, observation: 999))
        let context = try XCTUnwrap(FitMatchAIDiagnostics.GarmentContext(kind: "shirt", focus: ["back_length"]))
        let wrong = try XCTUnwrap(FitMatchAIDiagnostics.GarmentContext(kind: "jeans", focus: ["back_length"]))
        XCTAssertEqual(Decision.publicFocus(context, plan: state.plan, event: UUID())?.pick?.size.label, "M")
        XCTAssertNil(Decision.publicFocus(wrong, plan: state.plan, event: UUID()))
        XCTAssertNil(Decision.request(state.plan, consent: false))
        let request = try XCTUnwrap(Decision.request(state.plan, consent: true))
        let text = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        for secret in [s.productName, names[0], owner.uuidString, s.requestId.uuidString, s.usedIds[0].uuidString, "XS"] {
            XCTAssertFalse(text.contains(secret))
        }
        let timed = await Decision.bounded(state.plan, deadline: .milliseconds(5)) {
            try? await Task.sleep(for: .seconds(1))
            return first
        }
        XCTAssertEqual(timed.origin, .rules)
        guard case .ask = timed.action else { return XCTFail("Timeout must preserve the bounded question") }
    }

    func testExplainedTieAndIdenticalSizeRowsAreDifferent() throws {
        let same = try wardrobe([50], status: "unrated_single", sizes: [[48,66],[52,68]])
        let ask = try decision(same)
        guard case .ask(let q) = ask.action else { return XCTFail() }
        XCTAssertEqual(q.answers.count, 2)
        XCTAssertTrue(ask.plan.options.isEmpty)
        let identical = try wardrobe([50], status: "unrated_single", sizes: [[48,66],[48,66]])
        guard case .recover = try decision(identical).action else { return XCTFail("Cannot distinguish identical rows") }
    }

    func testSessionDiagnosticDoesNotLeakToAnotherRequestOrAccount() throws {
        let s = try wardrobe([48,52,56,60])
        let log = FitMatchAIDiagnostics()
        log.activate(owner)
        log.recordSize(s, for: owner)
        log.recordShopping(try decision(s).trace, for: s)
        XCTAssertTrue(log.shoppingTrace?.contains("한 번 질문") == true)
        let other = try wardrobe([48])
        log.recordSize(other, for: owner)
        log.recordShopping("stale", for: s)
        XCTAssertNil(log.shoppingTrace)
        log.recordShopping("ok", for: other)
        log.activate(UUID())
        XCTAssertNil(log.shoppingTrace)
    }

    func testRealPublicResponseAgainstVerifiedOptions() async throws {
        guard let path = ProcessInfo.processInfo.environment["FITMATCH_PUBLIC_REPLAY"] else {
            throw XCTSkip("Set FITMATCH_PUBLIC_REPLAY to the public QA response")
        }
        let name = "릴렉스드 데님 트러커 재킷 [워시드 블랙]"
        let rows = FitMatchAIDiagnostics.publicRows(name: name, category: "아우터 > 트러커 재킷")
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let parsed = FitMatchAIDiagnostics.decode(data, status: 200, feature: .garment, rows: rows, started: .now)
        XCTAssertTrue(parsed.event.verifiedAI)
        let context = try XCTUnwrap(parsed.context)
        let snapshot = try wardrobe([52], status: "unrated_single", lengths: [70], group: "B",
                                    product: name, sizes: [[52,68],[54,70]])
        let state = try decision(snapshot)
        guard case .ask = state.action else { return XCTFail("Expected an unresolved width/length tradeoff") }
        let applied = try XCTUnwrap(Decision.publicFocus(context, plan: state.plan, event: parsed.event.id))
        XCTAssertEqual(applied.origin, .product)
        // The real public response prioritizes shoulders, then chest. Only
        // chest and length exist in this synthetic closet, so use chest.
        XCTAssertEqual(applied.pick?.selectedAxis?.code, "chest_width")
        XCTAssertEqual(applied.pick?.size.label, "S")
        XCTAssertTrue(applied.trace.contains("한 번 질문"))
        XCTAssertTrue(applied.trace.contains("현재 화면 S"))
        try await render(applied, name: "public-response")
    }

    func testQAReplayShoppingInvariants() throws {
        struct Row: Decodable {
            let decision: Data
            let preview: VNextEligibleCandidateSizesDTO?
            let runtime: VNextProductRuntimeDTO
            let owner: UUID
            let checkedAt: TimeInterval
        }
        let paths = ["FITMATCH_QA_DECISION_REPLAY", "FITMATCH_QA_OTHER_REPLAY"]
            .compactMap { ProcessInfo.processInfo.environment[$0] }
        guard !paths.isEmpty else { throw XCTSkip("Requires anonymized QA data") }
        var totals = [String: Int]()
        for file in paths {
            let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(fileURLWithPath: file)))
            XCTAssertFalse(rows.isEmpty)
            for (i, row) in rows.enumerated() {
                let s = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: row.decision)
                try s.validate(owner: row.owner)
                let source = try XCTUnwrap(row.runtime.product?.sourceCode)
                if let preview = row.preview {
                    try PersonalSizeService.validatePreviews(s, source: source) { _ in preview }
                    totals["preview",default:0] += 1
                }
                let plan = try XCTUnwrap(Advice.plan(s, owner: row.owner), "row \(i)")
                let choices = Set(s.sizes.map(\.id))
                XCTAssertTrue(plan.options.allSatisfy { choices.contains($0.id) })
                if let selected = s.selection {
                    XCTAssertEqual(Decision(plan: plan).pick?.id, selected.id, "receipt \(i)")
                }
                let route: String
                switch plan.fallback {
                case .ask(let question):
                    route = "ask"
                    XCTAssertGreaterThan(question.answers.count, 1)
                    XCTAssertEqual(Set(question.answers.map(\.id)).count, question.answers.count)
                    for option in question.answers {
                        XCTAssertTrue(choices.contains(option.id))
                        var state = Decision(plan: plan)
                        state.answer(option.id, for: s)
                        XCTAssertEqual(state.pick?.id, option.id)
                    }
                case .recover:
                    route = s.status == .noGarments ? "empty" : "noCommon"
                case .suggest(let pick):
                    XCTAssertTrue(choices.contains(pick.id))
                    XCTAssertFalse(pick.items.isEmpty)
                    XCTAssertNotEqual(s.status, .noGarments)
                    XCTAssertNotNil(PersonalSizeStock.option(for: s, runtime: row.runtime, advice: pick.id))
                    route = s.status.offersSize ? "receipt" : pick.warning == nil && pick.caveat == nil ? "closet" : "caution"
                    let time = Date(timeIntervalSince1970: row.checkedAt)
                    if let quote = PersonalSizeStock.confirmed(for: s, runtime: row.runtime, advice: pick.id) {
                        XCTAssertEqual(quote.status(for: s, at: time, advice: UUID()), .unknown)
                        XCTAssertEqual(quote.status(for: s, at: quote.expires, advice: pick.id), .unknown)
                        if quote.status(for: s, at: time, advice: pick.id) == .soldOut,
                           let alt = PersonalSizeStock.alternative(pick, in: s, runtime: row.runtime, at: time) {
                            XCTAssertTrue(alt.contains("cm"))
                            totals["alternative",default:0] += 1
                        }
                    }
                }
                totals[source + "." + route, default: 0] += 1
            }
        }
        let report = XCTAttachment(string: totals.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "\n"))
        report.name = "qa-replay-counts"
        report.lifetime = .keepAlways
        add(report)
    }

    func testQuestionAndResultRender() async throws {
        let s = try wardrobe([48,52,56,60])
        var state = try decision(s)
        guard case .ask(let q) = state.action else { return XCTFail() }
        try await render(state, name: "choose-garment")
        state.answer(q.answers[1].id, for: s)
        try await render(state, name: "after-answer")
        let mix = try decision(wardrobe([52,60], status: "mixed_fit", fits: ["regular","over"], comfort: "good"))
        try await render(mix, name: "choose-fit")
        let partial = try decision(wardrobe([52], status: "missing_core", partial: true))
        try await render(partial, name: "partial", dark: true)
        let majority = try decision(wardrobe([48,56,56,56,56]))
        try await render(majority, name: "majority")
    }

    private func render(_ decision: Decision, name: String, dark: Bool = false) async throws {
        let view = FitMatchShoppingCard(decision: decision, stock: .unknown, alternative: nil,
            image: { _ in nil }, add: {}, answer: { _ in })
            .padding(16).frame(width: 375).background(Color(.systemGroupedBackground))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.dynamicTypeSize, dark ? .accessibility1 : .large)
        let host = UIHostingController(rootView: view)
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: 375, height: 2200))
        XCTAssertEqual(size.width, 375, accuracy: 1)
        XCTAssertGreaterThan(size.height, 120)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(130))
        let image = UIGraphicsImageRenderer(size: size).image { host.view.layer.render(in: $0.cgContext) }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
