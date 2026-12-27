import XCTest
import SwiftUI
@testable import FitMatch

@MainActor
final class PersonalSizeTests: XCTestCase {
    // Synthetic example, garment measurements in cm. Mirrors the JSON RPC
    // projection. Real QA tests are separate from in-memory render tests.
    private let user = UUID()
    private func snapshot(_ status: String = "recommended", score: Int = 97, basis: String = "back_neck_to_hem",
                          forceSelection: Bool = false, repeatOf: PersonalSizeSnapshot? = nil) throws -> PersonalSizeSnapshot {
        let sizeID = repeatOf?.selectedSizeId ?? UUID(), item = UUID()
        let eligible = forceSelection || status == "recommended" || status == "reference"
        let json = """
        {"owner_id":"\(user)","request_id":"\(UUID())","product_id":"\(repeatOf?.productId ?? UUID())",
         "variant_id":"\(repeatOf?.variantId ?? UUID())","product_name":"테스트 재킷","color":"19",
         "group_code":"B","policy":"personal-size-v1","created_at":"2026-12-23",
         "sizes":[{"id":"\(sizeID)","label":"XL"}],
         "status":"\(status)","used_ids":["\(item)"],"excluded":[],
         "garments":[{"id":"\(item)","name":"테스트 아우터","size":"L",
         "comfort":"good","fit":"over","measurements":[
          {"code":"chest_width","unit":"cm","basis":"chest_pit_to_pit","mode":"CANONICAL",
           "weight":1.5,"target":70,"owned":70,"size_id":"\(sizeID)"},
          {"code":"back_length","unit":"cm","basis":"\(basis)","mode":"CANONICAL",
           "weight":0.8,"target":71.5,"owned":73.5,"size_id":"\(sizeID)"}]}],
         "selected_size_id":\(eligible ? "\"\(sizeID)\"" : "null"),
         "results":\(eligible ? result(sizeID, score) : "[]")}
        """
        var data = Data(json.utf8)
        if status == "reference" || status == "dispersed" {
            var body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var first = try XCTUnwrap((body["garments"] as? [[String: Any]])?.first)
            first["comfort"] = NSNull()
            first["fit"] = NSNull()
            var second = first
            let secondID = UUID()
            second["id"] = secondID.uuidString
            second["name"] = "테스트 재킷 2"
            if status == "dispersed" {
                var rows = try XCTUnwrap(second["measurements"] as? [[String: Any]])
                rows[0]["owned"] = 82
                second["measurements"] = rows
            }
            body["used_ids"] = [item.uuidString, secondID.uuidString]
            body["garments"] = [first, second]
            data = try JSONSerialization.data(withJSONObject: body)
        }
        return try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: data)
    }

    private func result(_ id: UUID, _ score: Int) -> String {
        """
        [{"size_id":"\(id)","label":"XL","score":\(score),"ranking":1,"distance":0.6956521739130435,
          "metrics":[{"code":"chest_width","basis":"chest_pit_to_pit","lo":70,"hi":70,"weight":1.5,
            "target":70,"center":70,"points":100,"delta":0,"warning":false,"step":4},
           {"code":"back_length","basis":"back_neck_to_hem","lo":73.5,"hi":73.5,"weight":0.8,
            "target":71.5,"center":73.5,"points":90,"delta":-2,"warning":false,"step":2}]}]
        """
    }

    func testPurchaseFeedbackIsExplicitScopedAndDoesNotChangeTheDecision() throws {
        let suite = "purchase-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FitMatchPurchaseOutcome(defaults: defaults)
        let result = try snapshot()
        let choice = try XCTUnwrap(result.selection?.id)
        let other = UUID()
        XCTAssertEqual(try store.sample(owner: user).observations.count, 0)
        XCTAssertThrowsError(try store.save(result, owner: other, bought: choice, comfort: .good))
        XCTAssertThrowsError(try store.save(result, owner: user, bought: UUID(), comfort: .good))
        try store.save(result, owner: user, bought: choice, comfort: .small)
        try store.save(result, owner: user, bought: choice, comfort: .good)
        XCTAssertEqual(try store.sample(owner: user).count(.good), 1)
        XCTAssertEqual(try store.sample(owner: user).count(.small), 0)
        XCTAssertEqual(try store.sample(owner: other).observations.count, 0)
        XCTAssertThrowsError(try store.remove(result, owner: other))
        XCTAssertThrowsError(try store.entry(for: result, owner: other))
        let fresh = FitMatchPurchaseOutcome(defaults: defaults)
        XCTAssertEqual(try fresh.entry(for: result, owner: user)?.comfort, .good)
        XCTAssertEqual(result.selectedSizeId, choice)
        try fresh.remove(result, owner: user)
        XCTAssertNil(try store.entry(for: result, owner: user))
        try store.save(result, owner: user, bought: choice, comfort: .large)
        store.clear(owner: user)
        XCTAssertEqual(try store.sample(owner: user).observations.count, 0)
    }

    func testOnlyReportedPurchasesConnectToTheSameExposureAndVariant() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FitMatchPurchaseOutcome(defaults: defaults)
        let other = UUID()
        let first = try snapshot()
        let next = try snapshot(repeatOf: first)
        let selected = try XCTUnwrap(first.selection?.id)
        XCTAssertThrowsError(try store.record(first, owner: other))
        try store.record(first, owner: user)
        try store.record(first, owner: user)
        XCTAssertEqual(try store.funnel(owner: user).shown, 1)
        try store.record(first, owner: user, tapped: true)
        try store.record(first, owner: user, tapped: true)
        XCTAssertEqual(try store.funnel(owner: user).tapped, 1)
        XCTAssertEqual(try store.funnel(owner: user).reported, 0)
        try store.save(first, owner: user, bought: selected, comfort: .good)
        XCTAssertEqual(try store.funnel(owner: user).good, 1)
        XCTAssertEqual(try store.funnel(owner: other).shown, 0)
        XCTAssertNil(try store.priorFit(for: first, owner: user))
        XCTAssertNil(try store.priorFit(for: snapshot(), owner: user))
        XCTAssertThrowsError(try store.priorFit(for: next, owner: other))
        XCTAssertTrue(try XCTUnwrap(store.priorFit(for: next, owner: user)).contains("XL"))
        try store.save(first, owner: user, bought: selected, comfort: .small)
        XCTAssertEqual(try store.funnel(owner: user).good, 0)
        XCTAssertTrue(try XCTUnwrap(store.priorFit(for: next, owner: user)).contains("다시 확인"))
        try store.remove(first, owner: user)
        XCTAssertEqual(try store.funnel(owner: user).reported, 0)
        XCTAssertNil(try store.priorFit(for: next, owner: user))
        store.clear(owner: user)
        XCTAssertEqual(try store.funnel(owner: user).shown, 0)
    }

    func testOwnerEvidenceAndRecalculation() async throws {
        let value = try snapshot()
        try value.validate(owner: user)
        XCTAssertEqual(value.selection?.label, "XL")
        XCTAssertThrowsError(try value.validate(owner: UUID()))
        XCTAssertThrowsError(try snapshot(score: 99).validate(owner: user))
        XCTAssertThrowsError(try snapshot(basis: "front").validate(owner: user))
        XCTAssertThrowsError(try snapshot("invented"))
    }

    func testPurchaseTitleReflectsValidatedStatusAndFrozenEvidence() throws {
        let value = try snapshot()
        try value.validate(owner: user)
        let recommended = PersonalSizePresentation(snapshot: value)
        XCTAssertEqual(recommended.title, "XL 사이즈를 추천해요")
        XCTAssertEqual(recommended.explanation, "잘 맞는 아우터 1벌 기준")
        XCTAssertEqual(recommended.sizeBadge, "추천")
        XCTAssertNil(recommended.note)
        XCTAssertNil(recommended.nextAction)

        let reference = try snapshot("reference")
        try reference.validate(owner: user)
        let copy = PersonalSizePresentation(snapshot: reference)
        XCTAssertEqual(copy.title, "참고 사이즈 XL")
        XCTAssertEqual(copy.purchaseTitle, "XL 사이즈를 추천해요")
        XCTAssertEqual(copy.explanation, "아우터 2벌의 실측에 가장 가까워요.")
        XCTAssertEqual(copy.sizeBadge, "참고")
        XCTAssertEqual(copy.note, "착용감 평가가 없어 실제 핏은 다를 수 있어요.")
        XCTAssertEqual(copy.comparisonBasis, "내 옷 2벌의 중앙값")

        let blocked = try snapshot("mixed_fit", forceSelection: true)
        XCTAssertThrowsError(try blocked.validate(owner: user))
        XCTAssertNil(blocked.selection)
        XCTAssertNil(PersonalSizePresentation(snapshot: blocked).sizeBadge)
        XCTAssertNil(PersonalSizePresentation(snapshot: blocked).nextAction)
    }

    func testEachBlockedStatusShowsItsNextActionWithoutSize() throws {
        for status in ["tie", "dispersed", "mixed_fit", "unrated_single", "direction_only", "large_difference"] {
            let presentation = PersonalSizePresentation(snapshot: try snapshot(status))
            XCTAssertNil(presentation.nextAction)
            XCTAssertFalse(presentation.title.contains("기준 옷"))
            XCTAssertNil(presentation.selection)
            XCTAssertFalse(presentation.explanation.isEmpty)
        }
        let absent = PersonalSizePresentation(snapshot: try snapshot("no_garments"))
        XCTAssertEqual(absent.title, "비교할 내 옷이 없어요")
        XCTAssertEqual(absent.nextAction, .addGarment)
        let missing = PersonalSizePresentation(snapshot: try snapshot("missing_core"))
        XCTAssertEqual(missing.title, "비교할 실측이 부족해요")
        XCTAssertEqual(missing.nextAction, .checkMeasurements)
        XCTAssertTrue(missing.explanation.contains("쇼핑몰 사이즈표"))
        XCTAssertTrue(missing.explanation.contains("내 옷의 측정 방법"))
        XCTAssertFalse(missing.explanation.contains("내 옷 정보를 보완"))
        XCTAssertEqual(missing.requirement, "같은 기준의 가슴 실측과 기장이 필요해요.")
    }

    func testDirectionalMeasurementsAndExplicitBasis() throws {
        let row = try XCTUnwrap(snapshot("reference").selection)
        XCTAssertEqual(row.metrics[0].differenceSentence, "가슴단면이 같아요.")
        XCTAssertEqual(row.metrics[1].differenceSentence, "뒷기장이 2cm 더 짧아요.")
        XCTAssertEqual(row.metrics[1].measurementBasis, "뒷목부터 밑단까지")
    }

    #if FITMATCH_QA
    func testAutomaticDownJacketRouteAndApprovedExplanations() async throws {
        let group = try JSONDecoder().decode(VNextComparisonGroupDTO.self, from: Data(
            #"{"group_code":"B","mapping_source":"RETAILER_CATEGORY","mapping_method":"VERIFIED_CATEGORY_ALIAS"}"#.utf8))
        let log = FitMatchAIDiagnostics()
        log.activate(user)
        let path = "아우터 > 다운 > 심리스"
        log.beginSize(group: group, requested: nil, path: path, for: user)
        XCTAssertTrue(log.groupTrace?.contains("자동 · 공식 분류명 변경 확인 · 아우터") == true)
        let rows = FitMatchAIDiagnostics.publicRows(name: "심리스다운재킷", category: path)
        XCTAssertEqual(rows.map(\.label), ["심리스다운재킷",path])
        XCTAssertTrue(rows.allSatisfy { $0.value == 0 })
        func decode(_ text: String) -> FitMatchAIDiagnostics.Result {
            FitMatchAIDiagnostics.decode(Data(text.utf8), status: 200, feature: .garment, rows: rows, started: .now)
        }
        let result = decode(#"{"action":"garment_context","subtype":"down_jacket","focus":["sleeve_length","chest_width"]}"#)
        let snap = try snapshot()
        XCTAssertEqual(result.context?.highlight(snap), "오버핏으로 잘 맞았던 테스트 아우터 L처럼 가슴단면이 70cm예요.")
        XCTAssertNil(decode(#"{"action":"garment_context","subtype":"skirt","focus":["chest_width"]}"#).context?.highlight(snap))
        for json in [
            #"{"action":"garment_context","subtype":"invalid","focus":[]}"#,
            #"{"action":"garment_context","subtype":"down_jacket","focus":["new_width"]}"#,
            #"{"action":"garment_context","subtype":"down_jacket","focus":["chest_width","chest_width"]}"#,
            #"{"action":"garment_context","subtype":"unknown","focus":["chest_width"]}"#] {
            XCTAssertNotNil(decode(json).event.failure)
        }
        log.recordSize(snap, for: user)
        log.activate(UUID())
        XCTAssertNil(log.groupTrace)
        XCTAssertNil(log.size)
        XCTAssertNil(log.sizeEvent)
    }

    private func outerwearFixture(parka: Bool) -> [String: Any] {
        let ids = (0..<7).map { _ in UUID() }
        let garments = [UUID(),UUID(),UUID(),UUID()]
        let axes = ["chest_width","back_length","shoulder_width"]
        let basis = ["chest_pit_to_pit","back_neck_to_hem","shoulder_seam_to_seam"]
        let weights = [1.5,0.8,1.1]
        let center = [72.0,76.5,57]
        let owned = [[65.0,67,54],[74,77,58],[78,78,60],[70,76,56]]
        let targets: [[Double]] = parka
            ? [[57,67,44],[60,69,45.5],[63,71,47],[67,74,49],[71,75,51],[75,76,53],[79,77,55]]
            : [[60.0,64.5,55],[63,66.5,56.5],[66,68.5,58],[70,71.5,60],
                       [74,72.5,62],[78,73.5,64],[82,74.5,66]]
        let labels = ["S","M","L","XL","XXL","3XL","4XL"]
        var items = [[String:Any]](), results = [[String:Any]]()
        for (i,key) in garments.enumerated() {
            var facts = [[String:Any]]()
            for n in ids.indices {
                for j in axes.indices {
                    facts.append(["code":axes[j],"basis":basis[j],"weight":weights[j],"unit":"cm",
                                  "owned":owned[i][j],"target":targets[n][j],"mode":"CANONICAL","size_id":ids[n].uuidString])
                }
            }
            items.append(["id":key.uuidString,"measurements":facts,
                          "name":["봄버 재킷","커버롤","데님 커버롤","커버롤"][i],
                          "size":["L","3XL","4XL","XXL"][i]])
        }
        for n in ids.indices {
            var metrics = [[String:Any]]()
            for j in axes.indices {
                let delta = targets[n][j] - center[j]
                metrics.append(["code":axes[j],"basis":basis[j],"weight":weights[j],"delta":delta,
                                "target":targets[n][j],"center":center[j],"step":j == 0 ? 4 : 2,
                                "warning":abs(delta) > (j == 0 ? 4.0 : 2.0),"points":Int((100 - abs(delta)*5).rounded()),
                                "lo":owned.map { $0[j] }.min()!, "hi":owned.map { $0[j] }.max()!])
            }
            var sum = 0.0, gap = 0.0, all = 0.0
            for j in axes.indices {
                let delta = abs(targets[n][j] - center[j])
                sum += weights[j] * (100 - delta * 5).rounded()
                gap += weights[j] * delta
                for g in owned { all += weights[j] * abs(targets[n][j] - g[j]) }
            }
            results.append(["size_id":ids[n].uuidString,"label":labels[n],"ranking":[7,5,3,1,2,4,6][n],
                            "metrics":metrics,"score":Int((sum/3.4).rounded()),
                            "distance":gap/3.4,"wardrobe_distance":all/13.6])
        }
        var matches = [[String:Any]]()
        let nearest: [Int] = parka ? [2,5,6,4] : [1,4,5,3]
        for i in nearest.indices {
            let n = nearest[i]
            var gap = 0.0
            for j in axes.indices { gap += weights[j] * abs(owned[i][j] - targets[n][j]) }
            matches.append(["id":garments[i].uuidString,"size_id":ids[n].uuidString,"distance":gap/3.4])
        }
        var body: [String:Any] = [
            "owner_id":user.uuidString,"product_id":UUID().uuidString,"variant_id":UUID().uuidString,
            "request_id":UUID().uuidString,"product_name":"심리스다운재킷","color":"19","group_code":"B",
            "created_at":"2026-12-23","policy":"personal-size-v1","status":"reference","results":results,
            "garments":items,"used_ids":garments.map(\.uuidString),"excluded":[],
            "sizes":ids.indices.map { ["id":ids[$0].uuidString,"label":labels[$0]] },
            "decision_method":"wardrobe-distance-v1","selected_size_id":ids[3].uuidString,"matches":matches]
        if parka {
            body["decision_method"] = nil
            body["balance"] = ["method":"wardrobe-balance-v1","nearby_count":2]
            body["selected_size_id"] = ids[5].uuidString
            body["product_name"] = "심리스다운파카"
            body["color"] = "05"
            for i in results.indices {
                results[i]["balance_distance"] = results[i].removeValue(forKey: "wardrobe_distance")
                results[i]["ranking"] = [7,6,5,4,2,1,3][i]
            }
            body["results"] = results
        }
        return body
    }

    // Three rows from QA product 4780660. The owned garment is synthetic.
    func testOneUnratedPantsRequiresAValidatedSingleReceipt() async throws {
        let garment = UUID().uuidString
        let keys = ["waist_width", "hip_width", "source_total_length"]
        let bases = ["waist_edge_to_edge", "hip_at_widest", "source_defined_total_length"]
        let weights = [1.4, 1.2, 1.0], owned = [39.3, 52.7, 105.0]
        let chart = [[40.0, 52.5, 107.0], [38.8, 51.3, 106.0], [41.3, 53.8, 107.0]]
        let labels = ["30", "29", "31"]
        let ids = labels.map { _ in UUID().uuidString }
        var evidence: [[String: Any]] = []
        var rows: [[String: Any]] = []
        for i in chart.indices {
            var metrics: [[String: Any]] = []
            var sum = 0.0, distance = 0.0
            for j in keys.indices {
                let target = chart[i][j]
                // PostgreSQL subtracts numeric values before encoding. This edge ties
                // the scores at 96 but selects 30 on distance, not 29 by binary noise.
                let delta = ((target - owned[j]) * 10).rounded() / 10
                let points = MeasurementComparisonEngine.itemScore(absoluteDifference: abs(delta))
                sum += Double(points) * weights[j]
                distance += abs(delta) * weights[j]
                evidence.append(["size_id": ids[i], "code": keys[j], "basis": bases[j], "unit": "cm",
                                 "weight": weights[j], "target": target, "owned": owned[j],
                                 "mode": j == 2 ? "SOURCE_NATIVE_OVERRIDE" : "CANONICAL"])
                metrics.append(["code": keys[j], "basis": bases[j], "lo": owned[j], "hi": owned[j],
                                "weight": weights[j], "target": target, "center": owned[j], "delta": delta,
                                "points": points, "warning": false, "step": 2])
            }
            rows.append(["size_id": ids[i], "label": labels[i], "score": Int((sum / 3.6 + 1e-9).rounded()),
                         "ranking": i + 1, "distance": distance / 3.6, "metrics": metrics])
        }
        let sizes = [1,0,2].map { ["id": ids[$0], "label": labels[$0]] }
        let item: [String: Any] = ["id": garment, "name": "스트레이트 데님", "size": "30", "measurements": evidence]
        var json: [String: Any] = [
            "owner_id": user.uuidString, "request_id": UUID().uuidString, "product_id": UUID().uuidString,
            "variant_id": UUID().uuidString, "product_name": "와이드 데님 팬츠", "group_code": "C",
            "policy": "personal-size-v1", "created_at": "2026-12-26", "status": "reference", "used_ids": [garment],
            "excluded": [], "garments": [item], "results": rows, "sizes": sizes, "selected_size_id": ids[0],
            "matches": [["id": garment, "size_id": ids[0], "distance": 3.22 / 3.6]],
            "single_reference": "single-measurements-v1"
        ]
        func validated() throws -> PersonalSizeSnapshot {
            let data = try JSONSerialization.data(withJSONObject: json)
            let snapshot = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: data)
            try snapshot.validate(owner: user)
            return snapshot
        }
        let value = try validated()
        let display = PersonalSizePresentation(snapshot: value)
        XCTAssertEqual(display.purchaseTitle, "30 사이즈를 추천해요")
        XCTAssertEqual(display.title, "참고 사이즈 30")
        XCTAssertEqual(display.selection?.score, 96)
        XCTAssertEqual(value.results[1].score, 96)
        XCTAssertTrue(display.explanation.contains("스트레이트 데님 30"))
        XCTAssertTrue(display.note?.contains("착용감") == true)
        XCTAssertNil(value.used.first?.comfort)
        for mode in [ColorScheme.light, .dark] {
            let view = PersonalSizeCard(snapshot: value, onRate: {})
                .padding(16).frame(width: 375).background(Color(.systemGroupedBackground))
                .environment(\.dynamicTypeSize, mode == .light ? .large : .xxLarge)
                .environment(\.colorScheme, mode)
            let image = try await renderPurchaseView(view)
            let shot = XCTAttachment(image: image)
            shot.name = mode == .light ? "qa26-denim" : "qa26-denim-dark"
            shot.lifetime = .keepAlways
            add(shot)
        }
        let original = json
        for field in ["single_reference", "matches"] {
            json.removeValue(forKey: field)
            XCTAssertThrowsError(try validated())
            json = original
        }
        json["single_reference"] = "unknown"
        XCTAssertThrowsError(try validated())
        json = original
        json["status"] = "recommended"
        XCTAssertThrowsError(try validated())
        json = original
        json["group_code"] = "A"
        XCTAssertThrowsError(try validated())
        json = original
        json["selected_size_id"] = ids[1]
        XCTAssertThrowsError(try validated())
        json = original
        json["single_reference"] = nil
        json["status"] = "unrated_single"
        json["matches"] = []
        json["results"] = []
        json["selected_size_id"] = nil
        let previous = try validated()
        XCTAssertNil(PersonalSizePresentation(snapshot: previous).selection)
        XCTAssertTrue(PersonalSizePresentation(snapshot: previous).explanation.contains("스트레이트 데님 30"))
    }

    func testParkaTieIsResolvedUsingAllFourGarments() async throws {
        var body = outerwearFixture(parka: true)
        func validate() throws -> PersonalSizeSnapshot {
            let snap = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: JSONSerialization.data(withJSONObject: body))
            try snap.validate(owner: user)
            return snap
        }
        let snap = try validate()
        let pick = try XCTUnwrap(snap.selection)
        XCTAssertEqual(pick.label, "3XL")
        XCTAssertEqual(pick.score, 86)
        XCTAssertEqual(snap.results.first { $0.label == "XXL" }?.score, 86)
        XCTAssertEqual(try XCTUnwrap(pick.balanceDistance), 4.095588, accuracy: 0.00001)
        XCTAssertEqual(snap.used.count, 4)
        XCTAssertEqual(snap.balance?.nearbyCount, 2)
        XCTAssertEqual(PersonalSizePresentation(snapshot: snap).purchaseTitle, "3XL 사이즈를 추천해요")
        XCTAssertTrue(PersonalSizePresentation(snapshot: snap).explanation.contains("4벌"))
        XCTAssertTrue(PersonalSizePresentation(snapshot: snap).explanation.contains("2cm 더 좁아져요"))
        XCTAssertTrue(snap.shoulderCaution?.contains("1~7cm") == true)
        XCTAssertEqual(snap.closestWidthExample, "커버롤 3XL보다 가슴단면은 1cm 넓고 어깨는 5cm 좁아요.")
        XCTAssertTrue(pick.metrics.contains { $0.code == "shoulder_width" && $0.warning && $0.delta == -4 })
        XCTAssertNil(PersonalSizePresentation(snapshot: snap).nextAction)
        let evidence = try XCTUnwrap(FitMatchWardrobeInsight.evidence(for: snap))
        XCTAssertTrue(evidence.prompt.contains("Garments compared: 4"))
        XCTAssertFalse(evidence.prompt.contains(snap.productName))
        XCTAssertFalse(evidence.prompt.contains("커버롤"))
        XCTAssertFalse(evidence.prompt.contains(user.uuidString))
        XCTAssertNil(evidence.briefing(for: 0))
        XCTAssertNil(evidence.briefing(for: 9))
        let example = try XCTUnwrap(evidence.briefing(for: 1))
        XCTAssertTrue(example.contains("어깨"))
        body["balance"] = ["method":"wardrobe-balance-v1","nearby_count":4]
        XCTAssertThrowsError(try validate())
        body = outerwearFixture(parka: true)
        var results = try XCTUnwrap(body["results"] as? [[String:Any]])
        results[5]["balance_distance"] = 0
        body["results"] = results
        XCTAssertThrowsError(try validate())
        body["balance"] = nil
        XCTAssertThrowsError(try validate())
    }

    func testParkaDiagnosticIsBoundToOwnerAndRequest() async throws {
        let data = try JSONSerialization.data(withJSONObject: outerwearFixture(parka: true))
        let snap = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: data)
        try snap.validate(owner: user)
        let example = try XCTUnwrap(FitMatchWardrobeInsight.evidence(for: snap)?.briefing(for: 1))
        let log = FitMatchAIDiagnostics()
        log.activate(user)
        log.recordSize(snap, for: user)
        log.appliedLocal(example, to: UUID(), owner: user)
        XCTAssertNil(log.localSizeExplanation)
        log.appliedLocal(example, to: snap.id, owner: user)
        XCTAssertEqual(log.localSizeExplanation, example)
        log.activate(UUID())
        XCTAssertNil(log.localSizeExplanation)
    }

    func testPurchasePreviewSeparatesIllustrationFromRecommendation() async throws {
        let data = try JSONSerialization.data(withJSONObject: outerwearFixture(parka: true))
        let snap = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: data)
        try snap.validate(owner: user)
        let preview = PersonalSizePreview(snapshot: snap, pick: try XCTUnwrap(snap.selection))
        let item = try XCTUnwrap(preview.illustration)
        XCTAssertEqual(item.caption, "커버롤 3XL")
        XCTAssertEqual(preview.examples.count, 4)
        XCTAssertEqual(preview.rows.map(\.label), ["S","M","L","XL","XXL","3XL","4XL"])
        let values = preview.values(for: preview.pick, garment: item)
        XCTAssertEqual(values.first { $0.id == "chest_width" }?.delta, 1)
        XCTAssertEqual(values.first { $0.id == "shoulder_width" }?.delta, -5)
        XCTAssertEqual(values.first { $0.id == "back_length" }?.delta, -1)
        let smaller = try XCTUnwrap(preview.rows.first { $0.label == "XXL" })
        let second = try XCTUnwrap(preview.examples.first { $0.caption == "커버롤 XXL" })
        XCTAssertEqual(preview.values(for: smaller, garment: second).first { $0.id == "chest_width" }?.delta, 1)
        XCTAssertEqual(preview.values(for: preview.pick, garment: nil).first { $0.id == "shoulder_width" }?.delta, -4)
        XCTAssertEqual(snap.selectedSizeId, preview.pick.id)
        XCTAssertEqual(preview.pick.label, "3XL")
        let inspector = PersonalSizeInspector(preview: preview, imageURL: { _ in nil }, garment: item,
                                              initialAxis: "shoulder_width", choose: { _ in })
        let view = inspector.content.padding().frame(width: 375).background(Color(.systemBackground))
        let attachment = XCTAttachment(image: try await renderPurchaseView(view))
        attachment.name = "qa25-inspector"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testParkaCardRendersWithAndWithoutModelSelection() async throws {
        let data = try JSONSerialization.data(withJSONObject: outerwearFixture(parka: true))
        let snap = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: data)
        try snap.validate(owner: user)
        let example = try XCTUnwrap(FitMatchWardrobeInsight.evidence(for: snap)?.briefing(for: 1))
        for showAI in [false, true] {
            let view = PersonalSizeCard(snapshot: snap, highlight: showAI ? example : nil, onDeviceInsight: showAI)
                .padding(16).frame(width: 375).background(Color(.systemGroupedBackground)).environment(\.colorScheme, .light)
            let attachment = XCTAttachment(image: try await renderPurchaseView(view))
            attachment.name = showAI ? "qa25-parka-simulated" : "qa25-parka"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    // SwiftUI ImageRenderer omits the native Menu. Capture the mounted controls as well.
    private func renderPurchaseView<V: View>(_ view: V) async throws -> UIImage {
        let host = UIHostingController(rootView: view.tint(.primary))
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: 375, height: 1600))
        XCTAssertGreaterThan(size.height, 250)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(180))
        return UIGraphicsImageRenderer(size: size).image { context in
            host.view.layer.render(in: context.cgContext)
        }
    }

    func testSinglePurchaseAndGroundedBriefing() async throws {
        var body = outerwearFixture(parka: false)
        var results = try XCTUnwrap(body["results"] as? [[String:Any]])
        var matches = try XCTUnwrap(body["matches"] as? [[String:Any]])
        let ids = try results.map { try XCTUnwrap(UUID(uuidString: $0["size_id"] as? String ?? "")) }
        func decode() throws -> PersonalSizeSnapshot {
            let snap = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: JSONSerialization.data(withJSONObject: body))
            try snap.validate(owner: user)
            return snap
        }
        let snap = try decode()
        XCTAssertEqual(snap.selection?.label, "XL")
        XCTAssertEqual(snap.supporting.count, 1)
        XCTAssertEqual(snap.selection?.score, 85)
        XCTAssertEqual(snap.results.first(where: { $0.label == "XXL" })?.score, 83)
        let presentation = PersonalSizePresentation(snapshot: snap)
        XCTAssertEqual(presentation.title, "참고 사이즈 XL")
        XCTAssertEqual(presentation.explanation, "아우터 4벌의 실측에 가장 가까워요.")
        XCTAssertEqual(presentation.comparisonBasis, "내 옷 4벌의 중앙값")
        XCTAssertEqual(snap.selection?.metrics.map(\.differenceSentence), [
            "가슴단면이 2cm 더 작아요.", "뒷기장이 5cm 더 짧아요.", "어깨너비가 3cm 더 커요."
        ])
        XCTAssertTrue(snap.sizeTradeoff?.contains("커버롤 3XL") == true)
        XCTAssertTrue(snap.sizeTradeoff?.contains("뒷기장은 1cm") == true)
        XCTAssertTrue(snap.briefing(focus: nil)?.contains("커버롤 XXL") == true)
        XCTAssertNil(snap.fitAlternative)
        let ai = try XCTUnwrap(FitMatchAIDiagnostics.GarmentContext(kind: "down_jacket", focus: ["sleeve_length","chest_width"]))
        XCTAssertTrue(ai.highlight(snap)?.contains("가슴단면") == true)
        let simulated = FitMatchAIDiagnostics.decode(
            Data(#"{"action":"garment_context","subtype":"down_jacket","focus":["chest_width","back_length"],"lens":"layering"}"#.utf8),
            status: 200, feature: .garment,
            rows: FitMatchAIDiagnostics.publicRows(name: snap.productName, category: "아우터 > 다운 > 심리스"), started: .now)
        XCTAssertFalse(simulated.event.verifiedAI) // no usage receipt in this fixture
        let cached = FitMatchAIDiagnostics.decode(
            Data(#"{"action":"garment_context","subtype":"down_jacket","focus":["chest_width"],"lens":"layering","meta":{"provider":"openai","elapsed_ms":1,"cache":"hit","outcome":"success","provider_attempted":false,"provider_responded":false,"usage_recorded":true}}"#.utf8),
            status: 200, feature: .garment,
            rows: FitMatchAIDiagnostics.publicRows(name: snap.productName, category: "아우터 > 다운 > 심리스"), started: .now)
        XCTAssertTrue(cached.event.verifiedAI)
        XCTAssertEqual(cached.event.source, "서버 캐시")
        let cachedText = try XCTUnwrap(cached.context?.highlight(snap))
        XCTAssertTrue(cachedText.contains("커버롤 XXL처럼 가슴단면이 70cm예요."))
        XCTAssertFalse(cachedText.contains("같은 옷보다"))
        let text = try XCTUnwrap(simulated.context?.highlight(snap))
        XCTAssertTrue(text.contains("겹쳐 입을 때"))
        XCTAssertNotEqual(text, snap.briefing(focus: nil))
        XCTAssertNil(FitMatchAIDiagnostics.GarmentContext(kind: "down_jacket", focus: ["waist_width"], lens: "layering"))
        XCTAssertNil(FitMatchAIDiagnostics.GarmentContext(kind: "down_jacket", focus: ["chest_width"], lens: "사이즈 XXL"))
        XCTAssertTrue(text.contains("커버롤 XXL처럼 가슴단면이 70cm예요."))
        XCTAssertTrue(text.contains("같은 옷보다 뒷기장이 4.5cm 더 짧아요."))
        XCTAssertTrue(text.contains("비교한 옷 4벌 중 1벌이 XL 사이즈의 실측과 가장 가까워요."))
        XCTAssertFalse(text.contains("뒷기장이 5cm")) // median is not the named garment
        XCTAssertFalse(text.contains("XL 사이즈를 추천"))
        XCTAssertFalse(text.contains("잘 맞"))
        XCTAssertTrue(snap.briefing(focus: ["back_length"])?.contains("4.5cm 더 짧아요") == true)
        XCTAssertNil(snap.briefing(focus: ["sleeve_length"]))
        body["selected_size_id"] = ids[4].uuidString
        XCTAssertThrowsError(try decode())
        body["selected_size_id"] = ids[3].uuidString
        results[3]["wardrobe_distance"] = 0
        body["results"] = results
        XCTAssertThrowsError(try decode())
        results[3]["wardrobe_distance"] = 4.08088235294
        body["results"] = results
        matches[0]["size_id"] = ids[3].uuidString
        body["matches"] = matches
        XCTAssertThrowsError(try decode())
        matches[0]["id"] = UUID().uuidString
        body["matches"] = matches
        XCTAssertThrowsError(try decode())
        let view = PersonalSizeCard(snapshot: snap, highlight: text).padding(16).frame(width: 375)
            .background(Color(.systemGroupedBackground)).environment(\.colorScheme,.light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = "qa22-reference-simulated-focus"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #endif

    func testRatedFitsExplainOneRecommendationAndAConditionalAlternative() throws {
        let regular = UUID(), over = UUID()
        let members = (0..<4).map { _ in UUID() }
        let sizes = [regular, over]
        let labels = ["L", "XL"]
        var items = [[String:Any]](), matches = [[String:Any]]()
        for i in members.indices {
            var measurements = [[String:Any]]()
            let cut = i == 3 ? 1 : 0
            for n in sizes.indices {
                for axis in ["chest_width", "back_length"] {
                    let base = axis == "chest_width" ? 54 : 69
                    measurements.append(["code":axis,"basis":axis == "chest_width" ? "chest_pit_to_pit" : "back_neck_to_hem",
                                         "weight":1,"unit":"cm","owned":base+cut*3,"target":base+n*3,
                                         "mode":"CANONICAL","size_id":sizes[n].uuidString])
                }
            }
            matches.append(["id":members[i].uuidString,"size_id":sizes[cut].uuidString,"distance":0])
            items.append(["id":members[i].uuidString,"name":cut == 0 ? "코튼 셔츠" : "데님 셔츠",
                          "size":labels[cut],"comfort":"good","fit":cut == 0 ? "regular" : "over",
                          "measurements":measurements])
        }
        var results = [[String:Any]]()
        for n in sizes.indices {
            var metrics = [[String:Any]]()
            for code in ["chest_width","back_length"] {
                let base = code == "chest_width" ? 54 : 69
                metrics.append(["code":code,"basis":code == "chest_width" ? "chest_pit_to_pit" : "back_neck_to_hem",
                                "weight":1,"target":base+n*3,"center":base,"lo":base,"hi":base,
                                "delta":n*3,"step":3,"points":100-n*15,"warning":false])
            }
            results.append(["size_id":sizes[n].uuidString,"label":labels[n],"ranking":n+1,
                            "distance":n*3,"score":100-n*15,"metrics":metrics])
        }
        let value: [String:Any] = [
            "owner_id":user.uuidString,"product_id":UUID().uuidString,"variant_id":UUID().uuidString,
            "request_id":UUID().uuidString,"product_name":"가상 셔츠","group_code":"A","created_at":"2026-12-23",
            "policy":"personal-size-v1","status":"recommended","results":results,
            "garments":items,"used_ids":members.prefix(3).map(\.uuidString),
            "excluded":[["id":members[3].uuidString,"reason":"other_fit"]],
            "sizes":sizes.indices.map { ["id":sizes[$0].uuidString,"label":labels[$0]] },
            "selected_size_id":regular.uuidString,"matches":matches]
        let snap = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: JSONSerialization.data(withJSONObject: value))
        try snap.validate(owner: user)
        XCTAssertEqual(snap.selection?.label, "L")
        XCTAssertEqual(snap.supporting.count, 3)
        XCTAssertTrue(snap.briefing(focus: ["chest_width"])?.contains("정핏") == true)
        #if FITMATCH_QA
        let briefing = try XCTUnwrap(snap.briefing(focus: ["chest_width","back_length"]))
        XCTAssertTrue(briefing.contains("정핏으로 잘 맞았던 코튼 셔츠 L"))
        XCTAssertTrue(briefing.contains("잘 맞는 옷 3벌 모두 L"))
        XCTAssertFalse(briefing.contains("같은 옷보다")) // no material difference on the second axis
        #endif
        XCTAssertTrue(snap.fitAlternative?.contains("오버핏으로 잘 맞았던 데님 셔츠 XL") == true)
        XCTAssertTrue(snap.fitAlternative?.contains("XL 쪽이") == true)
    }

    func testRenderAtCompactWidthAndLargeText() async throws {
        for state in ["recommended", "reference", "dispersed"] {
            let value = try snapshot(state)
            try value.validate(owner: user)
            for width: CGFloat in [320,393] {
                for scheme: ColorScheme in [.light, .dark] {
                    let view = PersonalSizeCard(snapshot: value, onNextAction: { _ in })
                        .padding(16).frame(width: width)
                        .background(Color(.systemGroupedBackground))
                        .environment(\.dynamicTypeSize, width == 320 ? .xxLarge : .large)
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.uiImage)
                    XCTAssertGreaterThan(image.size.height, 130)
                    XCTAssertEqual(image.size.width, width)
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "qa22-personal-\(state)-\(Int(width))-\(scheme)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }
}

#if FITMATCH_QA
@MainActor
final class PersonalSizeRetailerLinkTests: XCTestCase {
    func testLiveE492561Color19() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_CHECK_E492561"] == "1",
                          "Opt in for a live request to the retailer. No sign-in or Supabase mutation.")
        let url = try XCTUnwrap(URL(string: "https://www.uniqlo.com/kr/ko/products/E492561-000/00?colorDisplayCode=19&sizeDisplayCode=005&pldDisplayCode=000&utm_medium=social&utm_source=appshare"))
        let info = try await UniqloParser().parse(from: url)
        XCTAssertEqual(info.productID, "E492561")
        XCTAssertTrue(info.productName.contains("다운"))
        XCTAssertEqual(info.sourceCategoryPath, "아우터 > 다운 > 심리스")
        XCTAssertTrue(info.sourceURL.absoluteString.contains("colorDisplayCode=19"))
        XCTAssertEqual(info.sizes.count, 7)
        let rows = FitMatchAIDiagnostics.publicRows(name: info.productName, category: info.sourceCategoryPath)
        XCTAssertEqual(rows.count, 2)
    }
}
#endif
