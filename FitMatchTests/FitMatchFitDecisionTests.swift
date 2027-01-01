import Foundation
import XCTest
@testable import FitMatch

@MainActor
final class FitMatchFitDecisionTests: XCTestCase {
    func testSaveRecoveryRetriesTheSameReceiptAndDoesNotNeedAnotherAnalysis() async throws {
        let result = try decode(verdict: "tryOn", primary: Self.xxl)
        let pending = FitMatchFitDecisionSaveAttempt(result: result, consentID: UUID())
        var accepted: [UUID: FitMatchFitDecisionResult] = [:]
        var confirmations = 0

        let save: (FitMatchFitDecisionResult, UUID) async throws -> Void = { snapshot, owner in
            XCTAssertEqual(owner, result.ownerId)
            XCTAssertEqual(snapshot.requestId, result.requestId)
            XCTAssertEqual(snapshot.inputVersion, result.inputVersion)
            XCTAssertEqual(snapshot, result)
            accepted[snapshot.requestId] = snapshot
            confirmations += 1
            if confirmations == 1 { throw URLError(.networkConnectionLost) }
        }

        do {
            _ = try await pending.commit(isCurrent: { true }, save: save)
            XCTFail("A lost acknowledgement cannot report successful persistence")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }

        let committedAfterRetry = try await pending.commit(isCurrent: { true }, save: save)
        XCTAssertTrue(committedAfterRetry)
        XCTAssertEqual(confirmations, 2)
        XCTAssertEqual(accepted.values.first, result)
        XCTAssertEqual(accepted.count, 1)
    }

    func testSaveRecoveryRejectsStaleViewBeforeAndAfterAcknowledgement() async throws {
        let result = try decode(verdict: "tryOn", primary: Self.xxl)
        let pending = FitMatchFitDecisionSaveAttempt(result: result, consentID: UUID())
        let rejected = try await pending.commit(isCurrent: { false }, save: { _, _ in
            XCTFail("A stale view cannot submit a save")
        })
        XCTAssertFalse(rejected)

        var current = true
        let becameStale = try await pending.commit(isCurrent: { current }, save: { _, _ in
            current = false
        })
        XCTAssertFalse(becameStale)
    }

    func testOptionalGuidanceSurvivesSnapshotReplayAndOlderDecisionsStillDecode() throws {
        let previous = try decode(verdict: "insufficientEvidence")
        let content = "상품의 신축성을 판매처에서 확인하고, 같은 유형의 내 옷 실측을 추가해 보세요."
        let next = try decode(verdict: "insufficientEvidence", guidance: content)
        let replay = try FitMatchFitDecisionService.decode(JSONEncoder().encode(next))
        XCTAssertNil(FitMatchFitDecisionPresentation(previous).guidance)
        XCTAssertEqual(FitMatchFitDecisionPresentation(replay).guidance, content)
        XCTAssertEqual(FitMatchFitDecisionPresentation(replay).missingEvidence, ["상품 구조"])
        XCTAssertEqual(next, replay)
        for invalid in ["   ", "첫 줄\n둘째 줄", String(repeating: "가", count: 281)] {
            XCTAssertThrowsError(try decode(verdict: "insufficientEvidence", guidance: invalid))
        }
    }

    func testNewConditionCodesHaveSpecificLabels() throws {
        let thin = try decode(verdict: "conditional", primary: Self.xxl, condition: "thinInner")
        let similar = try decode(verdict: "conditional", primary: Self.xxl, condition: "similarFit")
        XCTAssertEqual(FitMatchFitDecisionPresentation(thin).title, "안에 얇은 옷을 입는다면 XXL을 추천해요")
        XCTAssertEqual(FitMatchFitDecisionPresentation(similar).title, "비교한 내 옷과 비슷한 핏을 원하면 XXL을 추천해요")
    }

    /// Opt-in export from dedicated QA accounts. No network or app keychain.
    func testRealServerReceiptCorpus() throws {
        guard let path = ProcessInfo.processInfo.environment["FITMATCH_REAL_RECEIPTS"] else {
            throw XCTSkip("Requires the protected QA history export.")
        }
        let url = URL(fileURLWithPath: path)
        let records = try JSONDecoder().decode([FitMatchFitDecisionResult].self, from: Data(contentsOf: url))
        XCTAssertEqual(records.count, 100)
        XCTAssertEqual(Set(records.map(\.requestId)).count, records.count)
        XCTAssertEqual(Set(records.map(\.productId)).count, records.count)
        for (index, snapshot) in records.enumerated() {
            do {
                try snapshot.validate(owner: snapshot.ownerId)
                let saved = try JSONEncoder().encode(snapshot)
                let restored = try JSONDecoder().decode(FitMatchFitDecisionResult.self, from: saved)
                let projection = FitMatchFitDecisionPresentation(restored)
                XCTAssertTrue(restored == snapshot, "Round-trip failed at row \(index + 1)")
                XCTAssertEqual(projection.summary, FitMatchFitDecisionPresentation(snapshot).summary)
                XCTAssertTrue(projection.primary?.id == snapshot.decision?.primarySizeID)
                XCTAssertTrue(projection.alternative?.id == snapshot.decision?.alternativeSizeID)
                XCTAssertEqual(restored.origin, .ai)
                for size in restored.sizes {
                    XCTAssertTrue(projection.preview(size.id)?.id == size.id)
                    XCTAssertTrue(projection.primary?.id == snapshot.decision?.primarySizeID)
                }
            } catch {
                XCTFail("Receipt validation failed at row \(index + 1)")
            }
        }
    }

    /// The local HTTP harness stages and commits two model choices per build
    /// configuration, changes the inputs and restarts the database before export.
    func testReplayOfRestartedPostgresHistory() throws {
        guard let path = ProcessInfo.processInfo.environment["FITMATCH_FIT_HTTP_REPLAY"] else {
            throw XCTSkip("Run supabase/sql/tests/run_fit_http_v2.sh with FITMATCH_FIT_HTTP_REPLAY")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let page = try JSONDecoder().decode([FitMatchFitDecisionResult].self, from: data)
        let owner = try XCTUnwrap(page.first?.ownerId)
        XCTAssertEqual(page.count, 4)
        XCTAssertEqual(Set(page.map(\.id)).count, 4)
        XCTAssertEqual(Set(page.map(\.inputVersion)).count, 1)
        for (snapshot, label) in zip(page, ["XL", "S", "XL", "S"]) {
            try snapshot.validate(owner: owner)
            XCTAssertEqual(snapshot.origin, .ai)
            XCTAssertEqual(snapshot.decision?.verdict, .tryOn)
            XCTAssertEqual(snapshot.productName, "Synthetic seamless jacket")
            XCTAssertEqual(snapshot.garments.first?.comfort, "good")
            let projection = FitMatchFitDecisionPresentation(snapshot)
            XCTAssertEqual(projection.primary?.label, label)
            XCTAssertEqual(projection.preview(nil)?.label, label)
            XCTAssertEqual(projection.reasons.count, 1)
            for size in snapshot.sizes {
                XCTAssertEqual(projection.preview(size.id)?.id, size.id)
                XCTAssertEqual(projection.summary, "OpenAI 판단 · 구매 전 \(label)을 입어 보세요")
            }
        }
    }

    func testReanalysisPreservesOfficialVariantWithoutTrackingOrPreview() throws {
        let uniqlo = try XCTUnwrap(URL(string: "https://www.uniqlo.com/kr/ko/products/E123456-000/00?colorDisplayCode=01&tracking=123&colorDisplayCode=02"))
        let zara = try XCTUnwrap(URL(string: "https://www.zara.com/kr/ko/example-p12345678.html?v1=123&tracking=123"))
        XCTAssertEqual(FitMatchFitDecisionResult.replayURL(uniqlo, variantKey: "09")?.query, "colorDisplayCode=09")
        XCTAssertEqual(FitMatchFitDecisionResult.replayURL(zara, variantKey: "987")?.query, "v1=987")
        XCTAssertNil(FitMatchFitDecisionResult.replayURL(uniqlo, variantKey: "XXL"))
        XCTAssertNil(FitMatchFitDecisionResult.replayURL(zara, variantKey: "1&x=0"))
    }

    func testServerWireAndHistoryRoundTrip() throws {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: "FitDecisionWire", withExtension: "json"))
        let body = try Data(contentsOf: url)
        let receipt = try FitMatchFitDecisionService.decode(body)
        try receipt.validate(owner: receipt.ownerId)
        XCTAssertEqual(receipt.sizes.count, 7)
        let presentation = FitMatchFitDecisionPresentation(receipt)
        XCTAssertEqual(presentation.title, "구매 전 XXL을 입어 보세요")
        XCTAssertEqual(presentation.alternative?.label, "3XL")
        XCTAssertEqual(presentation.primary?.measurements.compactMap(\.delta), [-1, 9, -3.5])
        XCTAssertEqual(presentation.primary?.originalMeasurements?.count, 3)
        XCTAssertEqual(presentation.alternativeBenefits.map(\.delta), [4])
        XCTAssertEqual(presentation.alternativeCosts.map(\.delta), [2])
        let primary = try XCTUnwrap(presentation.primary)
        let chest = try XCTUnwrap(primary.measurements.first { $0.code == "chest_width" })
        XCTAssertEqual(presentation.selectedFacts(for: chest, in: primary.id).map(\.delta), [-1])
        let alternate = try XCTUnwrap(presentation.alternative)
        XCTAssertTrue(presentation.selectedFacts(for: chest, in: alternate.id).isEmpty)
        XCTAssertTrue(presentation.sentence(try XCTUnwrap(presentation.reasons.first)).contains("내 옷보다"))
        XCTAssertEqual(FitMatchFitDecisionPresentation(try JSONDecoder().decode(
            FitMatchFitDecisionResult.self, from: JSONEncoder().encode(receipt)
        )).summary, presentation.summary)
    }

    func testAllOptionsReachTheSameRequestContractWithoutSendingAClientVerdict() throws {
        let ids = (0..<15).map { _ in UUID() }
        let grant = UUID(), request = UUID(), variant = UUID()
        let value = FitMatchFitDecisionService.Request(
            requestId: request, productId: productID, variantId: variant, requestedGroup: "D",
            consent: true, consentId: grant, reanalyze: true, checkOnly: false, sizeIds: ids, build: "40"
        )
        let data = try JSONEncoder().encode(value)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["action", "requestId", "productId", "variantId", "requestedGroup",
                                           "consent", "consentId", "reanalyze", "checkOnly", "sizeIds", "build"])
        XCTAssertEqual(payload["sizeIds"] as? [String], ids.map(\.uuidString))
        XCTAssertEqual(payload["action"] as? String, "size_decision_v2")
        XCTAssertEqual(payload["consentId"] as? String, grant.uuidString)
        XCTAssertEqual(payload["requestId"] as? String, request.uuidString)
        XCTAssertEqual(payload["variantId"] as? String, variant.uuidString)
        XCTAssertEqual(payload["reanalyze"] as? Bool, true)
    }

    func testUnrecognizedExplanationOrDuplicatedUncertaintyCannotDisappearDuringReplay() throws {
        let original = try decode(verdict: "tryOn", primary: Self.xxl)
        let data = try JSONEncoder().encode(original)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for codes in [["invented"], ["unrated", "unrated"]] {
            var root = json
            var decision = try XCTUnwrap(root["decision"] as? [String: Any])
            decision["uncertaintyCodes"] = codes
            root["decision"] = decision
            let invalid = try FitMatchFitDecisionService.decode(JSONSerialization.data(withJSONObject: root))
            XCTAssertThrowsError(try invalid.validate(owner: owner))
        }
    }

    func testValidDifferentModelChoicesRemainDistinctAfterRoundTrip() throws {
        let first = try decode(verdict: "tryOn", primary: Self.xxl, alternative: Self.xxxl)
        let second = try decode(verdict: "conditional", primary: Self.xxxl, alternative: Self.xxl)
        XCTAssertEqual(FitMatchFitDecisionPresentation(first).title, "구매 전 XXL을 입어 보세요")
        XCTAssertEqual(FitMatchFitDecisionPresentation(second).title, "조금 더 여유 있게 입고 싶다면 3XL을 추천해요")
        XCTAssertEqual(first.decision?.alternativeSizeID, Self.xxxl)
        XCTAssertEqual(second.decision?.alternativeSizeID, Self.xxl)
        XCTAssertEqual(try FitMatchFitDecisionService.decode(JSONEncoder().encode(first)), first)
        XCTAssertEqual(try FitMatchFitDecisionService.decode(JSONEncoder().encode(second)), second)
    }

    func testTryOnWithoutAlternativeAndPreviewDoNotChangeDecision() throws {
        let result = try decode(verdict: "tryOn", primary: Self.xxl, alternative: nil)
        let presentation = FitMatchFitDecisionPresentation(result)
        XCTAssertEqual(presentation.preview(Self.xxxl)?.id, Self.xxxl)
        XCTAssertEqual(presentation.preview(nil)?.id, Self.xxl)
        XCTAssertEqual(presentation.title, "구매 전 XXL을 입어 보세요")
        XCTAssertNil(presentation.alternative)
    }

    func testDisabledNeverHasDecisionOrSuggestedSize() throws {
        let response = try decode(verdict: nil)
        let presentation = FitMatchFitDecisionPresentation(response)
        XCTAssertEqual(response.origin, .measurementsOnly)
        XCTAssertNil(response.decision)
        XCTAssertNil(presentation.primary)
        XCTAssertNil(presentation.alternative)
        XCTAssertEqual(presentation.title, "실측 비교")
        XCTAssertEqual(presentation.preview(nil)?.id, Self.xxl)
        XCTAssertThrowsError(try decode(verdict: "tryOn", primary: Self.xxl, measurementOnly: true))
    }

    func testRejectsForeignOwnersSizesAndInconsistentFacts() throws {
        let response = try decode(verdict: "tryOn", primary: Self.xxl)
        XCTAssertThrowsError(try response.validate(owner: UUID()))
        XCTAssertThrowsError(try decode(verdict: "tryOn", primary: UUID()))
        XCTAssertThrowsError(try decode(verdict: "tryOn", primary: Self.xxl, delta: -9))
        XCTAssertThrowsError(try decode(verdict: "tryOn", primary: Self.xxl, alternative: Self.xxl))
    }

    func testAllFiveDecisionsReplayWithStableIDAndNoPreviewMutation() throws {
        let cases: [(String, UUID?, String)] = [
            ("recommend", Self.xxl, "XXL 추천"),
            ("conditional", Self.xxxl, "조금 더 여유 있게 입고 싶다면 3XL을 추천해요"),
            ("tryOn", Self.xxl, "구매 전 XXL을 입어 보세요"),
            ("hold", nil, "이번 상품은 구매를 보류하세요"),
            ("insufficientEvidence", nil, "사이즈를 판단할 정보가 부족해요")
        ]
        for (verdict, primary, title) in cases {
            let first = try decode(verdict: verdict, primary: primary)
            let persisted = try JSONEncoder().encode(first)
            for i in 0..<10 {
                let replay = try FitMatchFitDecisionService.decode(persisted)
                try replay.validate(owner: owner)
                let view = FitMatchFitDecisionPresentation(replay)
                XCTAssertEqual(first, replay)
                XCTAssertEqual(view.title, title)
                XCTAssertTrue(replay.canRecord)
                XCTAssertEqual(view.preview(i.isMultiple(of: 2) ? Self.xxxl : Self.xxl)?.id,
                               i.isMultiple(of: 2) ? Self.xxxl : Self.xxl)
                XCTAssertEqual(view.primary?.id, primary)
            }
        }
    }

    func testHistoryGroupingUsesOnlyUnambiguousExplicitLinks() throws {
        let linked = UUID()
        let first = try decode(verdict: "tryOn", primary: Self.xxl, directIDs: [linked])
        let sameProductDifferentVariant = try decode(verdict: "hold")
        XCTAssertEqual(FitMatchFitHistoryGrouping.directToAnalysis([first, sameProductDifferentVariant]), [linked: first.id])
        XCTAssertEqual(FitMatchFitHistoryGrouping.directToAnalysis([first, first]), [linked: first.id])
        let colliding = try decode(verdict: "tryOn", primary: Self.xxl, directIDs: [linked])
        XCTAssertTrue(FitMatchFitHistoryGrouping.directToAnalysis([first, colliding]).isEmpty)
    }

    private static let xxl = UUID(uuidString: "00000000-0000-0000-0000-000000000014")!
    private static let xxxl = UUID(uuidString: "00000000-0000-0000-0000-000000000015")!
    private let owner = UUID()
    private let productID = UUID()

    private func decode(
        verdict: String?, primary: UUID? = nil, alternative: UUID? = nil, delta: Double = 9,
        measurementOnly: Bool = false, directIDs: [UUID]? = nil, guidance: String? = nil,
        condition: String = "moreRoom"
    ) throws -> FitMatchFitDecisionResult {
        let first = Self.xxl.uuidString, second = Self.xxxl.uuidString
        let primaryRef = primary == Self.xxxl ? "3xl.shoulder" : "xxl.shoulder"
        let value: [String: Any] = [
            "schemaVersion": "fit_decision_v2",
            "requestId": UUID().uuidString, "ownerId": owner.uuidString,
            "productId": productID.uuidString, "variantId": UUID().uuidString, "productName": "아우터",
            "directRecordIds": directIDs?.map(\.uuidString) as Any? ?? NSNull(),
            "groupCode": "B", "createdAt": "2027-01-01T04:00:00.000Z",
            "origin": verdict == nil || measurementOnly ? "measurementsOnly" : "ai",
            "state": verdict == nil || measurementOnly ? "unavailable" : "ready",
            "failureCode": verdict == nil || measurementOnly ? "disabled" : NSNull(),
            "inputVersion": "snapshot-1", "cacheHit": false,
            "sizes": [
                ["id": first, "label": "XXL", "stock": "available", "measurements": [
                    ["code": "shoulder_width", "basis": "shoulder", "unit": "cm", "target": 62,
                     "center": 53, "delta": 9, "count": 1, "good": 1, "lo": 53, "hi": 53]
                ]],
                ["id": second, "label": "3XL", "stock": "available", "measurements": [
                    ["code": "shoulder_width", "basis": "shoulder", "unit": "cm", "target": 64,
                     "center": 53, "delta": 11, "count": 1, "good": 1, "lo": 53, "hi": 53]
                ]]
            ],
            "garments": [],
            "facts": [
                ["ref": "xxl.shoulder", "sizeId": first, "code": "shoulder_width", "basis": "shoulder",
                 "delta": delta, "center": 53, "target": 62, "unit": "cm", "count": 1, "good": 1],
                ["ref": "3xl.shoulder", "sizeId": second, "code": "shoulder_width", "basis": "shoulder",
                 "delta": 11, "center": 53, "target": 64, "unit": "cm", "count": 1, "good": 1],
                ["ref": "3xl.tradeoff", "sizeId": second, "comparisonSizeId": first, "code": "shoulder_width",
                 "basis": "shoulder", "delta": 2, "center": 62, "target": 64, "unit": "cm", "count": 0, "good": 0],
                ["ref": "xxl.tradeoff", "sizeId": first, "comparisonSizeId": second, "code": "shoulder_width",
                 "basis": "shoulder", "delta": -2, "center": 64, "target": 62, "unit": "cm", "count": 0, "good": 0]
            ],
            "decision": verdict.map { verdict -> [String: Any] in
                ["schemaVersion": "fit_decision_v2", "verdict": verdict,
                 "primarySizeID": primary?.uuidString as Any? ?? NSNull(),
                 "alternativeSizeID": alternative?.uuidString as Any? ?? NSNull(),
                 "reasonRefs": primary == nil ? [] : [primaryRef], "riskRefs": [],
                 "conditionCode": verdict == "conditional" ? condition : NSNull(),
                 "guidance": guidance as Any? ?? NSNull(),
                 "alternativeBenefitRefs": alternative == nil ? [] : [alternative == Self.xxxl ? "3xl.tradeoff" : "xxl.tradeoff"],
                 "alternativeCostRefs": [], "uncertaintyCodes": ["singleObservation"],
                 "holdEvidenceBySize": verdict == "hold" ? [
                    ["sizeID": first, "refs": ["xxl.shoulder"]], ["sizeID": second, "refs": ["3xl.shoulder"]]
                 ] : [], "missingEvidenceCodes": verdict == "insufficientEvidence" ? ["structure"] : []]
            } as Any? ?? NSNull()
        ]
        let result = try FitMatchFitDecisionService.decode(JSONSerialization.data(withJSONObject: value))
        try result.validate(owner: owner)
        return result
    }
}
