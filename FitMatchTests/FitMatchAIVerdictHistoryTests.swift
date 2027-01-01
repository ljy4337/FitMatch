import XCTest
@testable import FitMatch

@MainActor
final class FitMatchAIVerdictHistoryTests: XCTestCase {
    private let owner = UUID()
    private let request = UUID()
    private let product = UUID()
    private let variant = UUID()
    private let sizes = [UUID(), UUID()]
    private let garment = UUID()

    func testSavedAIChoiceReplaysDifferentSizeAndItsOwnMeasurements() throws {
        try withStore { store, defaults in
            let receipt = try snapshot()
            XCTAssertEqual(receipt.selection?.label, "3XL")
            let entry = FitMatchAIVerdictHistory.Entry(
                snapshot: receipt, sizeID: sizes[1], focus: "shoulder_width", hold: false
            )
            try store.save(entry, in: receipt, owner: owner)

            let reopened = FitMatchAIVerdictHistory(defaults: defaults)
            guard case .available(let facts) = reopened.lookup(in: receipt, owner: owner) else {
                return XCTFail("The original AI choice must survive reopening the receipt.")
            }
            XCTAssertEqual(facts.title, "AI 추천 · 4XL")
            XCTAssertEqual(facts.axes.first?.code, "shoulder_width")
            XCTAssertEqual(facts.axes.first?.target, 57)
            XCTAssertEqual(facts.axes.first?.owned, 57)
            XCTAssertEqual(facts.axes.first?.delta, 0)
            XCTAssertEqual(receipt.selection?.label, "3XL")

            let data = try XCTUnwrap(defaults.dictionaryRepresentation()
                .first { $0.key.hasPrefix("FitMatch.ai-size-verdicts.v1.") }?.value as? Data)
            let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            XCTAssertEqual(Set(try XCTUnwrap(encoded.first).keys),
                           ["owner", "request", "product", "variant", "sizeID", "focus", "hold"])
        }
    }

    func testHoldSurvivesReopenAndOnlyMatchingOwnerCanRemoveIt() throws {
        try withStore { store, defaults in
            let receipt = try snapshot()
            let entry = FitMatchAIVerdictHistory.Entry(
                snapshot: receipt, sizeID: sizes[1], focus: nil, hold: true
            )
            try store.save(entry, in: receipt, owner: owner)
            try store.remove(owner: UUID(), requestID: receipt.requestId)
            let reopened = FitMatchAIVerdictHistory(defaults: defaults)
            guard case .available(let held) = reopened.lookup(in: receipt, owner: owner) else {
                return XCTFail("Purchase hold must remain associated with its original owner.")
            }
            XCTAssertEqual(held.title, "AI 판단 · 구매 보류")
            XCTAssertEqual(held.sizeLabel, "4XL")
            let differentVariant = try snapshot(variantID: UUID())
            guard case .unavailable = reopened.lookup(in: differentVariant, owner: owner),
                  case .unavailable = reopened.lookup(in: receipt, owner: UUID()) else {
                return XCTFail("A conflicting identity must not surface AI or server-size advice as the original verdict.")
            }
            try reopened.remove(owner: owner, requestID: receipt.requestId)
            guard case .absent = reopened.lookup(in: receipt, owner: owner) else {
                return XCTFail("Server hide cleanup must remove the associated device verdict.")
            }
        }
    }

    func testRejectsMissingEvidenceAndNeverPersistsTemporaryResult() throws {
        try withStore { store, _ in
            let receipt = try snapshot()
            let unknownFocus = FitMatchAIVerdictHistory.Entry(
                snapshot: receipt, sizeID: sizes[1], focus: "inseam", hold: false
            )
            let unknownSize = FitMatchAIVerdictHistory.Entry(
                snapshot: receipt, sizeID: UUID(), focus: nil, hold: false
            )
            XCTAssertThrowsError(try store.save(unknownFocus, in: receipt, owner: owner))
            XCTAssertThrowsError(try store.save(unknownSize, in: receipt, owner: owner))

            let temporary = try snapshot(saved: false)
            let entry = FitMatchAIVerdictHistory.Entry(
                snapshot: temporary, sizeID: sizes[1], focus: "shoulder_width", hold: false
            )
            XCTAssertThrowsError(try store.save(entry, in: temporary, owner: owner))
            guard case .absent = store.lookup(in: receipt, owner: owner) else {
                return XCTFail("An unverified or temporary result must not reach the persistent device store.")
            }
        }
    }

    private func withStore(_ run: (FitMatchAIVerdictHistory, UserDefaults) throws -> Void) throws {
        let name = "FitMatchAIVerdictHistoryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try run(FitMatchAIVerdictHistory(defaults: defaults), defaults)
    }

    func testReadUsesTheOriginalVerifiedFactsWithoutRescoring() throws {
        let historical = try snapshot(historicalPoints: true)
        XCTAssertNoThrow(try historical.validateHistory(owner: owner))
        XCTAssertThrowsError(try historical.validateHistory(owner: UUID()))
        XCTAssertThrowsError(try historical.validate(owner: owner))
        let original = FitMatchAIVerdictHistory.Entry(snapshot: historical, sizeID: sizes[1],
                                                       focus: "shoulder_width", hold: true, tryOn: true)
        for _ in 0..<10 {
            let facts = try XCTUnwrap(original.savedFacts(in: historical, owner: owner))
            XCTAssertEqual(facts.title, "AI 시착 후보 · 4XL")
            XCTAssertEqual(facts.axes.first?.step, 4)
        }
    }

    func testRoundedMedianStillReplaysHold() throws {
        let receipt = try snapshot(centerOffset: 1e-12)
        let entry = FitMatchAIVerdictHistory.Entry(snapshot: receipt, sizeID: sizes[0],
                                                     focus: "shoulder_width", hold: true)
        XCTAssertTrue(try XCTUnwrap(entry.savedFacts(in: receipt, owner: owner)).hold)
    }

    private func snapshot(variantID: UUID? = nil, saved: Bool = true, centerOffset: Double = 0, historicalPoints: Bool = false) throws -> PersonalSizeSnapshot {
        let labels = ["3XL", "4XL"]
        let specs = [
            ("chest_width", "chest_pit_to_pit", 70.0, [68.0, 74.0]),
            ("shoulder_width", "shoulder_seam_to_seam", 57.0, [53.0, 57.0]),
            ("back_length", "back_neck_to_hem", 76.0, [76.0, 80.0])
        ]
        var rows: [[String: Any]] = []
        var raw: [[String: Any]] = []
        for index in sizes.indices {
            var metrics: [[String: Any]] = []
            var points = 0.0
            var distance = 0.0
            for (code, basis, owned, targets) in specs {
                let value = targets[index]
                let delta = value - (owned + centerOffset)
                let score = historicalPoints ? 94 : Int((100 - 5 * abs(delta)).rounded())
                metrics.append(["code": code, "basis": basis, "center": owned + centerOffset, "target": value,
                                "delta": delta, "weight": 1.0, "step": 4.0, "lo": owned, "hi": owned,
                                "points": score, "warning": abs(delta) > 4])
                raw.append(["code": code, "basis": basis, "unit": "cm", "mode": "CANONICAL",
                            "owned": owned, "target": value, "weight": 1.0, "size_id": sizes[index].uuidString])
                points += Double(score)
                distance += abs(delta)
            }
            rows.append(["size_id": sizes[index].uuidString, "label": labels[index],
                         "score": Int((points / 3).rounded()), "distance": distance / 3,
                         "ranking": index + 1, "metrics": metrics])
        }
        var json: [String: Any] = [
            "owner_id": owner.uuidString, "request_id": request.uuidString, "product_id": product.uuidString,
            "variant_id": (variantID ?? variant).uuidString, "product_name": "예시 아우터", "group_code": "B",
            "policy": "personal-size-v1", "status": saved ? "recommended" : "dispersed",
            "created_at": "2026-12-30T15:31:00Z",
            "sizes": sizes.indices.map { ["id": sizes[$0].uuidString, "label": labels[$0]] },
            "used_ids": [garment.uuidString], "excluded": [], "results": rows,
            "garments": [["id": garment.uuidString, "comfort": "good", "measurements": raw]]
        ]
        if saved { json["selected_size_id"] = sizes[0].uuidString }
        let receipt = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: JSONSerialization.data(withJSONObject: json))
        if !historicalPoints { try receipt.validate(owner: owner) }
        return receipt
    }
}
