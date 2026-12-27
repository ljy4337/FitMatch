import Foundation
import SwiftData

/// Exact persistent model graph shipped before Closet wearing feedback.
/// Keep historical fields, defaults and inverses frozen for store upgrades.
enum FitMatchSchemaBeforeWearFeedback: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Brand.self, Product.self, ProductSize.self, UserFit.self,
         RecommendationHistory.self, GarmentMeasurementRecord.self]
    }

    @Model
    final class Brand {
        @Attribute(.unique)
        var id: UUID
        var name: String
        var normalizedName: String
        var countryCode: String?
        var websiteURL: String?
        var notes: String
        var createdAt: Date
        var updatedAt: Date

        @Relationship(deleteRule: .cascade, inverse: \Product.brand)
        var products: [Product]

        init(
            id: UUID,
            name: String,
            normalizedName: String,
            notes: String,
            createdAt: Date,
            updatedAt: Date,
            products: [Product]
        ) {
            self.id = id
            self.name = name
            self.normalizedName = normalizedName
            self.notes = notes
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.products = products
        }
    }

    @Model
    final class Product {
        @Attribute(.unique)
        var id: UUID
        var name: String
        var categoryRawValue: String
        var categoryCode: String?
        var normalizedProductTypeCode: String?
        var garmentTypeRawValue: String?
        var sleeveTypeRawValue: String?
        var constructionTypeRawValue: String?
        var canonicalProfileSnapshotJSON: String?
        var canonicalPolicyVersion: String?
        var canonicalResolutionMethod: String?
        var canonicalSourceIdentity: String?
        var canonicalEligibility: Bool?
        var productCode: String?
        var sourceURLString: String?
        var imageURLString: String?
        var styleNo: String?
        var englishName: String?
        var brandCode: String?
        var brandEnglishName: String?
        var brandLogoImageURLString: String?
        var brandNationName: String?
        var sourceCategoryPath: String?
        var sourceCategoryDepth1: String?
        var sourceCategoryDepth2: String?
        var sourceCategoryDepth3: String?
        var sourceCategoryDepth4: String?
        var baseCategoryFullPath: String?
        var categoryDepth1Code: String?
        var categoryDepth1Name: String?
        var categoryDepth2Code: String?
        var categoryDepth2Name: String?
        var categoryDepth3Code: String?
        var categoryDepth3Name: String?
        var categoryDepth4Code: String?
        var categoryDepth4Name: String?
        var sizeType: String?
        var genderCodes: String = ""
        var labelNames: String = ""
        var imageURLStrings: String = ""
        var normalPrice: Int?
        var salePrice: Int?
        var finalPrice: Int?
        var currencyCode: String?
        var discountRate: Double?
        var isSale: Bool = false
        var isOutOfStock: Bool = false
        var stockStatusRawValue: String?
        var isRestock: Bool = false
        var isSoonOutOfStock: Bool = false
        var isLimitedQuantity: Bool = false
        var reviewCount: Int?
        var reviewSatisfactionScore: Double?
        var seasonYear: String?
        var season: String?
        var checkedColorName: String?
        var checkedSizeName: String?
        var sourceTypeRawValue: String = "manual"
        var sourceName: String = "직접 입력"
        var sourcePlatformCode: String?
        var sourceRawValue: String
        var notes: String
        var createdAt: Date
        var updatedAt: Date

        var brand: Brand?

        @Relationship(deleteRule: .cascade, inverse: \ProductSize.product)
        var sizes: [ProductSize]

        init(
            id: UUID,
            name: String,
            categoryRawValue: String,
            sourceRawValue: String,
            notes: String,
            createdAt: Date,
            updatedAt: Date,
            sizes: [ProductSize]
        ) {
            self.id = id
            self.name = name
            self.categoryRawValue = categoryRawValue
            self.sourceRawValue = sourceRawValue
            self.notes = notes
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.sizes = sizes
        }
    }

    @Model
    final class ProductSize {
        @Attribute(.unique)
        var id: UUID
        var name: String
        var shoulder: Double
        var chest: Double
        var totalLength: Double
        var sleeveLength: Double
        var waist: Double = 0
        var hip: Double = 0
        var thigh: Double = 0
        var rise: Double = 0
        var hem: Double = 0
        var footLength: Double = 0
        var underBust: Double = 0
        var displayOrder: Int
        var createdAt: Date
        var updatedAt: Date

        var measurementSchemaVersion: Int = 0
        var measurementMigrationVersion: Int = 0
        var measurementMigrationStatusRawValue: String = "not_started"
        var measurementMigrationErrorCode: String?

        var product: Product?

        @Relationship(deleteRule: .cascade, inverse: \GarmentMeasurementRecord.productSize)
        var measurementRecords: [GarmentMeasurementRecord] = []

        init(
            id: UUID,
            name: String,
            shoulder: Double,
            chest: Double,
            totalLength: Double,
            sleeveLength: Double,
            displayOrder: Int,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.name = name
            self.shoulder = shoulder
            self.chest = chest
            self.totalLength = totalLength
            self.sleeveLength = sleeveLength
            self.displayOrder = displayOrder
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    @Model
    final class UserFit {
        @Attribute(.unique)
        var id: UUID
        var sourceTypeRawValue: String = "manual"
        var sourceName: String = "직접 입력"
        var sourcePlatformCode: String?
        var sourceCategoryPath: String?
        var sourceCategoryDepth1: String?
        var sourceCategoryDepth2: String?
        var sourceCategoryDepth3: String?
        var sourceCategoryDepth4: String?
        var brandName: String
        var genderRawValue: String = "공용"
        var genderCode: String?
        var productName: String
        var categoryRawValue: String
        var detailCategoryRawValue: String = "기타"
        var categoryCode: String?
        var detailCategoryCode: String?
        var comparisonGroupCode: String?
        var comparisonGroupSource: String?
        var comparisonGroupPolicyVersion: String?
        var normalizedProductTypeCode: String?
        var garmentTypeRawValue: String?
        var sleeveTypeRawValue: String?
        var constructionTypeRawValue: String?
        var canonicalProfileSnapshotJSON: String?
        var canonicalPolicyVersion: String?
        var canonicalResolutionMethod: String?
        var canonicalSourceIdentity: String?
        var canonicalEligibility: Bool?
        var sizeName: String
        var shoulder: Double
        var chest: Double
        var totalLength: Double
        var sleeveLength: Double
        var waist: Double = 0
        var hip: Double = 0
        var thigh: Double = 0
        var rise: Double = 0
        var hem: Double = 0
        var footLength: Double = 0
        var underBust: Double = 0
        var fitMemo: String
        var fitPreferenceRawValue: String = "정핏"
        var satisfaction: Int
        var isRepresentative: Bool = false
        var createdAt: Date
        var updatedAt: Date

        var measurementSchemaVersion: Int = 0
        var measurementInputSourceRawValue: String = "migrated_legacy"
        var measurementMigrationVersion: Int = 0
        var measurementMigrationStatusRawValue: String = "not_started"
        var measurementMigrationErrorCode: String?

        var sourceProduct: Product?
        var sourceProductSize: ProductSize?
        var imageURLStringSnapshot: String?

        @Relationship(deleteRule: .cascade, inverse: \GarmentMeasurementRecord.userFit)
        var measurementRecords: [GarmentMeasurementRecord] = []

        init(
            id: UUID,
            brandName: String,
            productName: String,
            categoryRawValue: String,
            sizeName: String,
            shoulder: Double,
            chest: Double,
            totalLength: Double,
            sleeveLength: Double,
            fitMemo: String,
            satisfaction: Int,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.brandName = brandName
            self.productName = productName
            self.categoryRawValue = categoryRawValue
            self.sizeName = sizeName
            self.shoulder = shoulder
            self.chest = chest
            self.totalLength = totalLength
            self.sleeveLength = sleeveLength
            self.fitMemo = fitMemo
            self.satisfaction = satisfaction
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    @Model
    final class RecommendationHistory {
        @Attribute(.unique)
        var id: UUID
        var totalDifference: Double
        var shoulderDifference: Double
        var chestDifference: Double
        var totalLengthDifference: Double
        var sleeveLengthDifference: Double
        var waistDifference: Double = 0
        var hipDifference: Double = 0
        var thighDifference: Double = 0
        var riseDifference: Double = 0
        var hemDifference: Double = 0
        var footLengthDifference: Double = 0
        var underBustDifference: Double = 0
        var recommendationScore: Int = 0
        var trueToSizeRecommendation: String = ""
        var oversizedRecommendation: String = ""
        var comparisonMethod: String = "같은 종류 기준 비교"
        var fallbackReason: String = ""
        var productDetailCategoryRawValue: String = "기타"
        var comparisonSchemaVersion: Int = 0
        var comparisonStatusRawValue: String = "legacy"
        var comparedMeasurementUsagesJSON: String = "[]"
        var measurementExclusionsJSON: String = "[]"
        var normalPriceSnapshot: Int?
        var salePriceSnapshot: Int?
        var finalPriceSnapshot: Int?
        var currencyCodeSnapshot: String?
        var isSaleSnapshot: Bool = false
        var discountRateSnapshot: Double?
        var priceCheckedAt: Date?
        var stockStatusRawValue: String?
        var stockCheckedAt: Date?
        var selectedColorNameSnapshot: String?
        var selectedSizeNameSnapshot: String?
        var productSourceNameSnapshot: String?
        var productBrandNameSnapshot: String?
        var productNameSnapshot: String?
        var productImageURLStringSnapshot: String?
        var referenceImageURLStringSnapshot: String? = nil
        var productURLStringSnapshot: String?
        var productCodeSnapshot: String?
        var productTargetGenderRawValueSnapshot: String?
        var sourceCategoryPathSnapshot: String?
        var productCanonicalProfileSnapshotJSON: String?
        var referenceCanonicalProfileSnapshotJSON: String?
        var canonicalPolicyVersionSnapshot: String?
        var reason: String
        var createdAt: Date

        var product: Product
        var recommendedSize: ProductSize
        var userFit: UserFit

        init(
            id: UUID,
            totalDifference: Double,
            shoulderDifference: Double,
            chestDifference: Double,
            totalLengthDifference: Double,
            sleeveLengthDifference: Double,
            reason: String,
            createdAt: Date,
            product: Product,
            recommendedSize: ProductSize,
            userFit: UserFit
        ) {
            self.id = id
            self.totalDifference = totalDifference
            self.shoulderDifference = shoulderDifference
            self.chestDifference = chestDifference
            self.totalLengthDifference = totalLengthDifference
            self.sleeveLengthDifference = sleeveLengthDifference
            self.reason = reason
            self.createdAt = createdAt
            self.product = product
            self.recommendedSize = recommendedSize
            self.userFit = userFit
        }
    }

    @Model
    final class GarmentMeasurementRecord {
        @Attribute(.unique)
        var id: UUID
        var value: Double
        var unitRawValue: String
        var measurementCodeRawValue: String
        var displayKindRawValue: String
        var methodSource: String
        var methodProfile: String?
        var inputSourceRawValue: String
        var standardVersion: String?
        var mappingVersion: String
        var rawCode: String?
        var rawLabel: String
        var rawInfo: String?
        var rawValueText: String?
        var evidenceLevelRawValue: String
        var semanticStatusRawValue: String
        var createdAt: Date
        var updatedAt: Date

        var productSize: ProductSize?
        var userFit: UserFit?

        init(
            id: UUID,
            value: Double,
            unitRawValue: String,
            measurementCodeRawValue: String,
            displayKindRawValue: String,
            methodSource: String,
            inputSourceRawValue: String,
            mappingVersion: String,
            rawLabel: String,
            evidenceLevelRawValue: String,
            semanticStatusRawValue: String,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.value = value
            self.unitRawValue = unitRawValue
            self.measurementCodeRawValue = measurementCodeRawValue
            self.displayKindRawValue = displayKindRawValue
            self.methodSource = methodSource
            self.inputSourceRawValue = inputSourceRawValue
            self.mappingVersion = mappingVersion
            self.rawLabel = rawLabel
            self.evidenceLevelRawValue = evidenceLevelRawValue
            self.semanticStatusRawValue = semanticStatusRawValue
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}
