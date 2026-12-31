import Foundation
import Combine

enum ClosetProductSourceOption: String, CaseIterable, Hashable, Identifiable {
    case uniqlo
    case musinsa
    case zara
    case eightSeconds = "eight_seconds"
    case andar
    case topTen = "topten"
    case manual

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .uniqlo: return "유니클로 공식몰"
        case .musinsa: return "무신사"
        case .zara: return "ZARA 공식몰"
        case .eightSeconds: return "에잇세컨즈"
        case .andar: return "안다르"
        case .topTen: return "탑텐"
        case .manual: return "직접 등록"
        }
    }
}

final class AddClosetItemViewModel: ObservableObject {
    // No UI work during teardown. Avoid the crashing implicit main-actor
    // back-deployment thunk on the Intel iOS simulator.
    nonisolated deinit {}

    @Published var sourceType: ProductSourceType = .manual
    @Published var sourceName = "직접 입력"
    @Published var brand = ""
    @Published var usesCustomBrand = true
    @Published var gender: UserGender = .men
    @Published var genderCode = "male"
    @Published var productName = ""
    @Published var category: ClothingCategory = .top
    @Published var categoryCode = "tops"
    @Published var detailCategory: ClosetDetailCategory = .shortSleeve
    @Published var detailCategoryCode = "short_sleeve"
    @Published var size = "기준"
    @Published var shoulder = ""
    @Published var chest = ""
    @Published var totalLength = ""
    @Published var sleeveLength = ""
    @Published var waist = ""
    @Published var hip = ""
    @Published var thigh = ""
    @Published var rise = ""
    @Published var hem = ""
    @Published var footLength = ""
    @Published var underBust = ""
    @Published var measurementEntrySource: MeasurementEntrySource?
    @Published var measurementSourceName = ""
    @Published var measurementSourceLabels: [MeasurementKind: String] = [:]
    @Published var musinsaSleeveMeasurementMethod: MusinsaSleeveMeasurementMethod = .unknown
    @Published var fitMemo = ""
    @Published var fitPreference: FitPreference = .regular
    @Published var satisfaction = 4
    @Published var wearFeedback = FitMatchClosetWearFeedback()
    @Published var isRepresentative = false
    let isEditingExistingItem: Bool

    init(
        item: UserFit? = nil,
        prefillCategory: ClothingCategory? = nil,
        prefillDetailCategory: ClosetDetailCategory? = nil,
        prefillGender: UserGender? = nil,
        prefillSourceOption: ClosetProductSourceOption? = nil,
        prefillBrand: String? = nil,
        prefillProductName: String? = nil,
        prefersRepresentativeByDefault _: Bool = false
    ) {
        isEditingExistingItem = item != nil
        guard let item else {
            measurementEntrySource = .fitmatchMeasured
            isRepresentative = false
            if let prefillSourceOption {
                selectProductSource(prefillSourceOption)
            }
            if let prefillCategory {
                category = prefillCategory
                categoryCode = prefillCategory.taxonomyCode
            }
            if let prefillDetailCategory {
                detailCategory = prefillDetailCategory
                detailCategoryCode = FitMatchTaxonomyProvider.shared.detailCode(
                    for: prefillDetailCategory.rawValue,
                    categoryCode: categoryCode
                ) ?? detailCategoryCode
            }
            if let prefillGender {
                gender = prefillGender
                genderCode = prefillGender.taxonomyCode
            }
            if let prefillBrand, !prefillBrand.trimmed.isEmpty {
                brand = prefillBrand.trimmed
                usesCustomBrand = true
            }
            if let prefillProductName, !prefillProductName.trimmed.isEmpty {
                productName = prefillProductName.trimmed
            }
            // A new manual form starts with the same active taxonomy tuple
            // that the View's picker normalizes on appearance.  Keeping the
            // initial model valid avoids a headless/non-rendered caller
            // persisting the legacy display code (for example
            // `short_sleeve`) instead of the current taxonomy detail code.
            detailCategoryCode = FitMatchTaxonomyProvider.shared.detailCode(
                for: detailCategory.rawValue,
                categoryCode: categoryCode
            ) ?? detailCategoryCode
            return
        }

        sourceType = item.sourceType
        sourceName = item.sourceName
        brand = item.brandName
        usesCustomBrand = true
        gender = item.gender
        genderCode = item.resolvedGenderCode
        productName = item.productName
        category = item.category
        categoryCode = item.resolvedCategoryCode ?? item.category.taxonomyCode
        detailCategory = item.detailCategory
        detailCategoryCode = item.resolvedDetailCategoryCode ?? ""
        size = item.sizeName
        shoulder = item.measurements.shoulder.formText
        chest = item.measurements.chest.formText
        totalLength = item.measurements.totalLength.formText
        sleeveLength = item.measurements.sleeveLength.formText
        waist = item.measurements.waist.formText
        hip = item.measurements.hip.formText
        thigh = item.measurements.thigh.formText
        rise = item.measurements.rise.formText
        hem = item.measurements.hem.formText
        footLength = item.measurements.footLength.formText
        underBust = item.measurements.underBust.formText
        measurementEntrySource = MeasurementEntrySource.infer(from: item.measurementRecords)
        if let profile = item.measurementRecords.first?.methodProfile,
           profile.hasPrefix("other_size_chart_manual:") {
            measurementSourceName = String(profile.dropFirst("other_size_chart_manual:".count))
            measurementSourceLabels = Dictionary(uniqueKeysWithValues: item.measurementRecords.compactMap { record -> (MeasurementKind, String)? in
                guard let displayKind = record.displayKind,
                      let kind = MeasurementKind.allCases.first(where: { $0.displayKind == displayKind }) else {
                    return nil
                }
                let rawLabel = record.rawLabel.trimmed
                guard !rawLabel.isEmpty else { return nil }
                return (kind, rawLabel)
            })
        }
        musinsaSleeveMeasurementMethod = MusinsaSleeveMeasurementMethod.infer(from: item.measurementRecords)
        fitMemo = item.fitMemo
        fitPreference = item.fitPreference
        satisfaction = item.satisfaction
        wearFeedback = item.wearFeedback
        isRepresentative = false
    }

    var productSourceOption: ClosetProductSourceOption? {
        switch sourceType {
        case .officialStore where resolvedSourceName.localizedCaseInsensitiveContains("유니클로"):
            return .uniqlo
        case .marketplace where resolvedSourceName.localizedCaseInsensitiveContains("무신사"):
            return .musinsa
        case .officialStore where resolvedSourceName.localizedCaseInsensitiveContains("zara")
            || resolvedSourceName.localizedCaseInsensitiveContains("자라"):
            return .zara
        case .officialStore where resolvedSourceName == "에잇세컨즈":
            return .eightSeconds
        case .officialStore where resolvedSourceName == "탑텐":
            return .topTen
        case .officialStore where resolvedSourceName == "안다르":
            return .andar
        case .manual:
            return .manual
        default:
            return nil
        }
    }

    var measurementEntrySourceOptions: [MeasurementEntrySource] {
        if isEditingExistingItem {
            return MeasurementEntrySource.allCases
        }

        switch productSourceOption {
        case .uniqlo:
            return [.uniqloSizeChart, .fitmatchMeasured]
        case .musinsa:
            return [.musinsaSizeChart, .fitmatchMeasured]
        case .zara, .eightSeconds, .andar, .topTen:
            return [.fitmatchMeasured]
        case .manual, nil:
            return [.fitmatchMeasured]
        }
    }

    var skipsMeasurementSourceSelection: Bool {
        !isEditingExistingItem && productSourceOption == .manual
    }

    func selectProductSource(_ option: ClosetProductSourceOption) {
        switch option {
        case .uniqlo:
            sourceType = .officialStore
            sourceName = "유니클로 공식몰"
            brand = "유니클로"
            usesCustomBrand = false
            measurementEntrySource = .uniqloSizeChart
        case .musinsa:
            sourceType = .marketplace
            sourceName = "무신사"
            if brand == "유니클로" || brand == "에잇세컨즈" || brand == "안다르" || brand == "탑텐" {
                brand = ""
            }
            usesCustomBrand = true
            measurementEntrySource = .musinsaSizeChart
        case .zara:
            sourceType = .officialStore
            sourceName = "ZARA 공식몰"
            brand = "ZARA"
            usesCustomBrand = false
            measurementEntrySource = .fitmatchMeasured
        case .eightSeconds, .andar, .topTen:
            sourceType = .officialStore
            sourceName = option.displayName
            brand = option.displayName
            usesCustomBrand = false
            measurementEntrySource = .fitmatchMeasured
        case .manual:
            sourceType = .manual
            sourceName = "직접 입력"
            if brand == "유니클로" || brand == "에잇세컨즈" || brand == "안다르" || brand == "탑텐" {
                brand = ""
            }
            usesCustomBrand = true
            measurementEntrySource = .fitmatchMeasured
        }
    }

    var canSave: Bool {
        gender != .unknown
            && (!isEditingExistingItem || (!brand.trimmed.isEmpty && !productName.trimmed.isEmpty))
            && hasValidTaxonomySelection
            && measurements != nil
            && (measurementKinds.isEmpty || measurementEntrySource != nil)
            && (measurementEntrySource != .otherSizeChart || !measurementSourceName.trimmed.isEmpty)
            && (measurementEntrySource != .otherSizeChart || hasAllRequiredSourceLabels)
            && directMeasurementValidationMessage == nil
    }

    /// The manual form presents the same seven category groups used by linked
    /// registration. The existing taxonomy tuple stays internal so the
    /// established measurement and persistence contracts remain unchanged.
    func selectManualCategory(_ group: FitMatchComparisonGroup) {
        let categoryCode = Self.taxonomyCategoryCode(for: group)
        let details = FitMatchTaxonomyProvider.shared.activeDetails(categoryCode: categoryCode)
        guard FitMatchTaxonomyProvider.shared.isActiveCategory(categoryCode),
              let detail = details.first(where: { $0.code == detailCategoryCode }) ?? details.first else {
            return
        }

        self.categoryCode = categoryCode
        category = ClothingCategory.fromTaxonomyCode(categoryCode)
        detailCategoryCode = detail.code
        detailCategory = ClosetDetailCategory.fromTaxonomyCode(detail.code)
    }

    var selectedManualCategory: FitMatchComparisonGroup? {
        switch categoryCode {
        case "tops": return .tops
        case "outerwear": return .outerwear
        case "bottoms": return .pants
        case "skirts": return .skirts
        case "dresses": return .onePiece
        case "underwear": return .innerwear
        case "homewear": return .homewear
        default: return nil
        }
    }

    /// Picker-driven UI normally keeps this tuple valid, but linked recovery
    /// and any future non-visual caller must not persist a mismatched taxonomy
    /// code/value pair. The same current taxonomy contract is used by the
    /// compared-product registration path.
    var hasValidTaxonomySelection: Bool {
        FitMatchTaxonomyProvider.shared.isActiveCategory(categoryCode)
            && FitMatchTaxonomyProvider.shared.isValidDetail(
                detailCategoryCode,
                for: categoryCode
            )
            && ParsedClosetClassification.isConsistent(
                category: category,
                detailCategory: detailCategory,
                categoryCode: categoryCode,
                detailCode: detailCategoryCode
            )
    }

    var measurements: GarmentMeasurements? {
        var hasAtLeastOneMeasurement = measurementKinds.isEmpty

        for kind in measurementKinds {
            let rawValue = value(for: kind).trimmed
            guard !rawValue.isEmpty else {
                continue
            }

            guard let number = Double(rawValue), number > 0 else {
                return nil
            }

            hasAtLeastOneMeasurement = true
        }

        guard hasAtLeastOneMeasurement else {
            return nil
        }

        return GarmentMeasurements(
            shoulder: Double(shoulder.trimmed) ?? 0,
            chest: Double(chest.trimmed) ?? 0,
            totalLength: Double(totalLength.trimmed) ?? 0,
            sleeveLength: Double(sleeveLength.trimmed) ?? 0,
            waist: Double(waist.trimmed) ?? 0,
            hip: Double(hip.trimmed) ?? 0,
            thigh: Double(thigh.trimmed) ?? 0,
            rise: Double(rise.trimmed) ?? 0,
            hem: Double(hem.trimmed) ?? 0,
            footLength: Double(footLength.trimmed) ?? 0,
            underBust: Double(underBust.trimmed) ?? 0
        )
    }

    var measurementKinds: [MeasurementKind] {
        category.measurementKinds(detailCategory: detailCategory, gender: gender)
    }

    var directMeasurementValidationMessage: String? {
        guard measurementEntrySource == .fitmatchMeasured else { return nil }

        for kind in measurementKinds {
            let rawValue = value(for: kind).trimmed
            guard !rawValue.isEmpty, let number = Double(rawValue), number > 0 else { continue }
            let definition = FitMatchMeasurementStandard.definition(for: kind, category: category)
            guard !definition.validRange.contains(number) else { continue }
            return "\(kind.title)은 \(definition.rangeDescription) 범위로 입력해 주세요. 측정 위치와 단위를 확인해 주세요."
        }

        return nil
    }

    func value(for kind: MeasurementKind) -> String {
        switch kind {
        case .shoulder: return shoulder
        case .chest: return chest
        case .totalLength: return totalLength
        case .sleeveLength: return sleeveLength
        case .upperAbdomen, .upperWaist, .upperArmWidth: return ""
        case .waist: return waist
        case .hip: return hip
        case .thigh: return thigh
        case .rise: return rise
        case .hem: return hem
        case .footLength: return footLength
        case .underBust: return underBust
        }
    }

    func makeUserFit() -> UserFit? {
        // The View disables its save button when this is false, but the model
        // is also used by linked-registration recovery and headless callers.
        // Keep the same required-field/source gate at the construction
        // boundary so no caller can persist a form the user could not save.
        guard canSave,
              let measurements,
              directMeasurementValidationMessage == nil else {
            return nil
        }

        let item = UserFit(
            sourceType: sourceType,
            sourceName: resolvedSourceName,
            brandName: brand.trimmed,
            gender: gender,
            productName: productName.trimmed,
            category: category,
            detailCategory: detailCategory,
            sizeName: resolvedSizeName,
            measurements: measurements,
            fitMemo: fitMemo.trimmed,
            fitPreference: fitPreference,
            satisfaction: satisfaction,
            isRepresentative: false
        )
        item.wearFeedback = wearFeedback
        item.genderCode = genderCode
        item.categoryCode = categoryCode
        item.detailCategoryCode = detailCategoryCode
        item.normalizedProductTypeCode = FitMatchTaxonomyProvider.shared.normalizedProductTypeCode(
            sourceCategoryPath: item.sourceCategoryPath,
            categoryCode: categoryCode
        )
        if let measurementEntrySource {
            let records = ManualMeasurementRecordFactory.records(
                source: measurementEntrySource,
                musinsaSleeveMethod: musinsaSleeveMeasurementMethod,
                measurements: measurements,
                rawValues: Dictionary(uniqueKeysWithValues: measurementKinds.map { ($0, value(for: $0).trimmed) }),
                rawLabels: measurementSourceLabels,
                kinds: measurementKinds,
                otherSourceName: measurementSourceName.trimmed,
                userFit: item
            )
            item.measurementRecords = records
            if !records.isEmpty {
                item.measurementSchemaVersion = 1
                item.measurementInputSourceRawValue = measurementEntrySource.inputSource.rawValue
                item.measurementMigrationVersion = MeasurementLegacyBackfillService.migrationVersion
                item.measurementMigrationStatus = .completed
                item.measurementMigrationErrorCode = nil
            }
        }
        let canonicalTarget: String
        switch gender {
        case .men: canonicalTarget = "MEN"
        case .women: canonicalTarget = "WOMEN"
        case .baby: canonicalTarget = "BABY"
        case .kids: canonicalTarget = "KIDS"
        default: canonicalTarget = "UNKNOWN"
        }
        let canonicalProfile = CanonicalComparisonProfileResolver().resolve(
            source: resolvedSourceName,
            externalCategoryID: nil,
            target: canonicalTarget,
            sourceCategoryPath: item.sourceCategoryPath
        )
        CanonicalComparisonProfileResolver().apply(canonicalProfile, to: item)
        _ = ComparisonProfileMatcher().profile(for: item)
        // The form records an explicit user selection for a single garment,
        // but the existing composite-set safety gate always wins. A manual set
        // may remain in Closet; it cannot become a reference or comparison
        // authority without a server not-comparable result.
        if ParsedClosetClassification.isExplicitCompositeGarmentSet(item.productName) {
            item.markClassificationAuthority(.localHint)
        } else {
            item.markClassificationAuthority(.userExplicit)
        }
        return item
    }

    func measurementGuide(for kind: MeasurementKind) -> String {
        guard let measurementEntrySource else { return "먼저 실측 정보 출처를 선택해 주세요" }
        return ManualMeasurementRecordFactory.guide(
            for: kind,
            source: measurementEntrySource,
            category: category
        )
    }

    private var hasAllRequiredSourceLabels: Bool {
        measurementKinds.allSatisfy { kind in
            value(for: kind).trimmed.isEmpty || !(measurementSourceLabels[kind]?.trimmed.isEmpty ?? true)
        }
    }

    private static func taxonomyCategoryCode(for group: FitMatchComparisonGroup) -> String {
        switch group {
        case .tops: return "tops"
        case .outerwear: return "outerwear"
        case .pants: return "bottoms"
        case .skirts: return "skirts"
        case .onePiece: return "dresses"
        case .innerwear: return "underwear"
        case .homewear: return "homewear"
        }
    }

    var resolvedSourceName: String {
        switch sourceType {
        case .officialStore:
            return sourceName.trimmed.isEmpty ? "\(brand.trimmed) 공식몰" : sourceName.trimmed
        case .marketplace:
            return sourceName.trimmed
        case .manual:
            return sourceName.trimmed.isEmpty ? "직접 입력" : sourceName.trimmed
        }
    }

    private var resolvedSizeName: String {
        let trimmedSize = size.trimmed
        return trimmedSize.isEmpty ? "기준" : trimmedSize
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension Double {
    var formText: String {
        // Legacy scalar storage uses zero for missing input. Do not turn
        // that placeholder into a user-entered zero on the next edit.
        guard self != 0 else { return "" }
        return truncatingRemainder(dividingBy: 1) == 0 ? String(Int(self)) : String(self)
    }
}
