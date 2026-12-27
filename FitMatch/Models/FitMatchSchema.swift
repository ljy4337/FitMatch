import SwiftData

enum FitMatchSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            Brand.self,
            Product.self,
            ProductSize.self,
            UserFit.self,
            RecommendationHistory.self,
            GarmentMeasurementRecord.self
        ]
    }
}

enum FitMatchSchemaMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [FitMatchSchemaBeforeWearFeedback.self, FitMatchSchemaV2.self]
    }

    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: FitMatchSchemaBeforeWearFeedback.self,
                      toVersion: FitMatchSchemaV2.self)]
    }
}

// Existing test fixtures use this historical model-list name to create a
// current transient store. Real version 1 migration fixtures use the frozen schema.
typealias FitMatchSchemaV1 = FitMatchSchemaV2
