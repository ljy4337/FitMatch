import Foundation
import SwiftData
import Testing
@testable import FitMatch

@MainActor
struct FitMatchClosetWearFeedbackTests {
    @Test func comfortAndActualFitEncodeIndependentlyInNormalMutationPayload() throws {
        let item = UserFit(
            brandName: "QA Fixture", productName: "테스트 재킷", category: .outer,
            sizeName: "M", measurements: GarmentMeasurements(
                shoulder: 48, chest: 57, totalLength: 69, sleeveLength: 62
            ),
            fitMemo: "", satisfaction: 0
        )
        let initial = FitMatchClosetWearFeedback(comfort: .good, fit: .over)
        let correction = FitMatchClosetWearFeedback(comfort: .good, fit: nil)
        let productID = UUID()
        let variantID = UUID()
        let sizeID = UUID()

        func payload(_ update: FitMatchClosetWearFeedbackUpdate) -> FitMatchUpsertClosetItemRequest {
            .init(
                clientItemID: item.id,
                item: FitMatchClosetSyncCoordinator().payload(for: item, wearFeedback: update),
                productID: productID, productVariantID: variantID, productSizeID: sizeID,
                override: nil
            )
        }

        let creation = try decodedJSON(
            FitMatchSupabaseDomainClient.encodedVNextClosetCreationPayload(payload(initial.changes()))
        )
        #expect(creation["wear_comfort"] as? String == "good")
        #expect(creation["wear_fit"] as? String == "over")
        #expect(creation["product_size_id"] as? String == sizeID.uuidString)
        #expect(creation["use_server_measurements"] as? Bool == true)

        let edit = try decodedJSON(
            FitMatchSupabaseDomainClient.encodedVNextClosetUpdatePayload(payload(correction.changes(from: initial)))
        )
        #expect(edit["wear_comfort"] == nil)
        #expect(edit["wear_fit"] is NSNull)
        #expect(edit["product_size_id"] as? String == sizeID.uuidString)

        let unchanged = try decodedJSON(
            FitMatchSupabaseDomainClient.encodedVNextClosetUpdatePayload(payload(.unchanged))
        )
        #expect(unchanged["wear_comfort"] == nil)
        #expect(unchanged["wear_fit"] == nil)
        #expect(correction.changes(from: initial).matches(.init(comfort: .large)))
        #expect(!correction.changes(from: initial).matches(.init(comfort: .good, fit: .over)))
    }

    @Test func legacyClosetDTOLeavesUnknownWearingFeedbackUnselected() throws {
        let id = UUID()
        let clientID = UUID()
        let json: [String: Any] = [
            "id": id.uuidString, "client_item_id": clientID.uuidString,
            "item_name": "테스트 재킷", "audience_code": "unisex",
            "garment_type_code": "unknown", "classification_source": "manual",
            "source_code": "manual", "is_reference": false,
            "fit_preference_code": "over", "satisfaction": 5,
            "created_at": "2026-12-23T00:00:00Z", "updated_at": "2026-12-23T00:00:00Z",
            "measurements": []
        ]
        let legacy = try JSONDecoder().decode(
            VNextClosetItemDTO.self, from: JSONSerialization.data(withJSONObject: json)
        )
        #expect(legacy.wearComfort == nil)
        #expect(legacy.wearFit == nil)
        #expect(legacy.fitPreferenceCode == "over")

        var patched = json
        patched["wear_comfort"] = "small"
        patched["wear_fit"] = "semi_over"
        let current = try JSONDecoder().decode(
            VNextClosetItemDTO.self, from: JSONSerialization.data(withJSONObject: patched)
        )
        #expect(current.wearComfort == .small)
        #expect(current.wearFit == .semiOver)
    }

    @Test func frozenV1StoreUpgradesWithoutInferringFeedbackAndReopensV2() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("wear-migration.store")
        let id = UUID()
        let historyID = UUID()
        try createV1Store(url: url, id: id, historyID: historyID)

        do {
            let container = try v2Container(url: url)
            let context = ModelContext(container)
            let item = try #require(context.fetch(FetchDescriptor<UserFit>()).first)
            #expect(item.id == id)
            #expect(item.fitPreference == .over)
            #expect(item.wearFeedback == .init())
            #expect(item.measurementRecords.count == 1)
            #expect(item.measurementRecords.first?.value == 57)
            item.wearFeedback = .init(comfort: .good, fit: .over)
            try context.save()
        }
        let container = try v2Container(url: url)
        let item = try #require(ModelContext(container).fetch(FetchDescriptor<UserFit>()).first)
        #expect(item.wearFeedback == .init(comfort: .good, fit: .over))
        let histories = try ModelContext(container).fetch(FetchDescriptor<RecommendationHistory>())
        #expect(histories.count == 1)
        let history = try #require(histories.first)
        #expect(history.id == historyID)
        #expect(history.userFit.id == id)
        #expect(history.product.name == "이전 비교 상품")
        #expect(history.recommendedSize.name == "L")
        #expect(history.product.sizes.contains { $0.id == history.recommendedSize.id })
    }

    private func createV1Store(url: URL, id: UUID, historyID: UUID) throws {
        let schema = Schema(versionedSchema: FitMatchSchemaBeforeWearFeedback.self)
        let container = try ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, url: url)]
        )
        let context = ModelContext(container)
        let now = Date()
        let item = FitMatchSchemaBeforeWearFeedback.UserFit(
            id: id, brandName: "QA Fixture", productName: "테스트 재킷",
            categoryRawValue: ClothingCategory.outer.rawValue,
            sizeName: "M", shoulder: 48, chest: 57, totalLength: 69,
            sleeveLength: 62, fitMemo: "기존 테스트 메모", satisfaction: 5,
            createdAt: now, updatedAt: now
        )
        item.fitPreferenceRawValue = FitPreference.over.rawValue
        let measurement = FitMatchSchemaBeforeWearFeedback.GarmentMeasurementRecord(
            id: UUID(), value: 57, unitRawValue: "cm",
            measurementCodeRawValue: MeasurementCode.chestWidthPitToPit.rawValue,
            displayKindRawValue: MeasurementDisplayKind.chest.rawValue,
            methodSource: "fixture", inputSourceRawValue: "user_measured", mappingVersion: "fixture-1",
            rawLabel: "가슴단면", evidenceLevelRawValue: "fitmatch_defined",
            semanticStatusRawValue: "mapped", createdAt: now, updatedAt: now
        )
        item.measurementRecords = [measurement]
        let size = FitMatchSchemaBeforeWearFeedback.ProductSize(
            id: UUID(), name: "L", shoulder: 49, chest: 58, totalLength: 70,
            sleeveLength: 63, displayOrder: 0, createdAt: now, updatedAt: now
        )
        let product = FitMatchSchemaBeforeWearFeedback.Product(
            id: UUID(), name: "이전 비교 상품", categoryRawValue: ClothingCategory.outer.rawValue,
            sourceRawValue: "uniqlo", notes: "", createdAt: now, updatedAt: now, sizes: [size]
        )
        let history = FitMatchSchemaBeforeWearFeedback.RecommendationHistory(
            id: historyID, totalDifference: 4, shoulderDifference: 1, chestDifference: 1,
            totalLengthDifference: 1, sleeveLengthDifference: 1, reason: "기존 비교",
            createdAt: now, product: product, recommendedSize: size, userFit: item
        )
        context.insert(item)
        context.insert(history)
        try context.save()
    }

    private func v2Container(url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: FitMatchSchemaV2.self)
        return try ModelContainer(
            for: schema, migrationPlan: FitMatchSchemaMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: url)]
        )
    }

    private func decodedJSON(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
