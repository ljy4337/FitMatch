import Foundation

/// Describes the closet's recorded fit and measurements. Product comparison and
/// size recommendations still require the existing server-approved path.
@MainActor
enum FitMatchClosetGuide {
    // 1.3 서비스 보류. 옷장 등록과 상품별 사이즈 비교는 계속 제공한다.
    static let isEnabled = false

    private typealias Traits = FitMatchDiscovery.ShoppingTraits

    struct Kind: Hashable, Identifiable {
        let group: FitMatchComparisonGroup?
        let type: String?

        var id: Self { self }

        var title: String {
            type.flatMap { Traits.typeLabels[$0] } ?? group?.displayName ?? "그룹 미지정"
        }

        func matches(_ item: FitMatchDiscovery.Item) -> Bool {
            let traits = Traits.from(item)
            let itemGroup: FitMatchComparisonGroup? = traits.garmentType == "skirt" && traits.category == .bottom
                ? .skirts
                : FitMatchComparisonGroup.legacyFallback(category: traits.category, detailCategory: .other)
            guard let group, group == itemGroup else { return false }
            return type == nil || Self.displayType(traits.garmentType) == type
        }

        init(_ item: UserFit) {
            group = item.comparisonGroupCode.flatMap(FitMatchComparisonGroup.init(rawValue:))
            let features = FitMatchDiscovery.Features.observed(name: item.productName, detail: item.detailCategory)
            let traits = Traits.from(category: item.category, name: item.productName,
                                     initial: features, detail: item.detailCategory)
            type = group == nil ? nil : Self.displayType(traits.garmentType)
        }

        private static func displayType(_ type: String?) -> String? {
            if let type, ["tee", "short_tee", "long_tee"].contains(type) { return "tee" }
            return type
        }
    }

    struct Section: Identifiable {
        let kind: Kind
        let items: [UserFit]
        var id: Kind { kind }
    }

    struct Reading: Identifiable {
        let code: MeasurementCode
        let bounds: ClosedRange<Double>
        var id: MeasurementCode { code }

        var isLength: Bool { code.presentationDisplayKind == .totalLength }

        var title: String {
            switch code {
            case .chestWidthPitToPit, .chestWidthUniqloBodyWidth: "가슴단면"
            case .chestCircumferenceGarment: "가슴둘레"
            case .shoulderWidthSeamToSeam: "어깨너비"
            case .bodyLengthFrontShoulderSeamToHem, .bodyLengthHPSToHemFront, .bodyLengthUniqloKnitFront: "앞기장"
            case .pantsInseamCrotchToHem: "안쪽 길이"
            case .waistWidthEdgeToEdge, .upperWaistWidthEdgeToEdge: "허리단면"
            case .waistCircumferenceGarment: "허리둘레"
            case .hipWidthAtWidest: "엉덩이단면"
            case .sleeveShoulderSeamToCuff, .sleeveCenterBackToCuff, .sleeveRaglanNeckToCuff: "소매길이"
            default: isLength ? "총장" : code.comparisonDefinition ?? "실측"
            }
        }

        var value: String {
            let lower = FitMatchClosetGuide.number(bounds.lowerBound)
            let upper = FitMatchClosetGuide.number(bounds.upperBound)
            return lower == upper ? lower : "\(lower)~\(upper)"
        }

        var centimeters: String { value + "cm" }
    }

    struct Finding {
        let title: String
        let explanation: String
        let readings: [Reading]
        let evidence: [UserFit]
        let otherItems: [UserFit]
    }

    static func sections(in closet: [UserFit], group: FitMatchComparisonGroup? = nil) -> [Section] {
        let items = closet.filter { $0.isActiveClosetItem && (group == nil || $0.comparisonGroup == group) }
        return Dictionary(grouping: items, by: Kind.init).map { kind, items in
            Section(kind: kind, items: items.sorted {
                $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt
            })
        }.sorted {
            if $0.kind.group != $1.kind.group {
                return ($0.kind.group?.rawValue ?? "Z") < ($1.kind.group?.rawValue ?? "Z")
            }
            if $0.kind.type == "shirt" && $1.kind.type != "shirt" { return true }
            if $1.kind.type == "shirt" && $0.kind.type != "shirt" { return false }
            return $0.kind.title < $1.kind.title
        }
    }

    static func finding(in section: Section) -> Finding {
        let good = section.items.filter { $0.wearFeedback.comfort == .good }
        let others = section.items.filter { $0.wearFeedback.comfort != .good }
        guard !good.isEmpty else {
            return .init(title: "잘 맞았던 옷이 있나요?",
                         explanation: "입어 본 느낌을 남기면 다음에 옷을 고를 때 참고할 치수를 정리해 드려요.",
                         readings: [], evidence: [], otherItems: section.items)
        }

        guard section.kind.group != nil else {
            return .init(title: "잘 맞는 옷 \(good.count)벌",
                         explanation: "비교 그룹이 확인되지 않은 옷이에요. 옷별 상세 화면에서 치수를 확인해 보세요.",
                         readings: [], evidence: good, otherItems: others)
        }

        let samples = good.map { FitMatchTasteProfile.Garment(item: $0, type: section.kind.type) }
            .filter { !$0.measurements.isEmpty }
        let readings = sharedReadings(from: samples)

        guard let first = readings.first else {
            let explanation = samples.isEmpty
                ? "잘 맞는 옷의 실측을 등록하면 다음에 옷을 고를 때 참고할 수 있어요."
                : "옷마다 실측 항목이나 측정 기준이 달라요. 옷별 상세 화면에서 치수를 확인해 보세요."
            return .init(title: "잘 맞는 옷 \(good.count)벌", explanation: explanation,
                         readings: [], evidence: good, otherItems: others)
        }

        let sampleIDs = Set(samples.map(\.id))
        let evidence = good.filter { sampleIDs.contains($0.id) }
        let otherItems = section.items.filter { !sampleIDs.contains($0.id) }
        let length = readings.first { $0.isLength && $0.bounds.lowerBound == $0.bounds.upperBound }
        if samples.count > 1, let length {
            let width = readings.first { !$0.isLength && $0.code != .shoulderWidthSeamToSeam }
            let detail = width.map { " \($0.title)\($0.title.guideHasFinalConsonant ? "은" : "는") \($0.centimeters)일 때 잘 맞았어요." } ?? ""
            return .init(
                title: "\(length.title) \(length.centimeters)를 먼저 보세요",
                explanation: "\(source(for: evidence))의 \(length.title)\(length.title.guideHasFinalConsonant ? "이" : "가") 같아요." + detail,
                readings: readings, evidence: evidence, otherItems: otherItems
            )
        }

        let explanation: String
        if let one = evidence.first, evidence.count == 1 {
            explanation = oneGarmentExplanation(item: one, reading: first, others: others)
        } else {
            explanation = "\(source(for: evidence))에서 확인한 실측이에요. 다음에 고를 옷도 같은 측정 기준에서 비교해 보세요."
        }
        return .init(title: "\(first.title) \(first.centimeters)가 잘 맞았어요",
                     explanation: explanation, readings: readings, evidence: evidence, otherItems: otherItems)
    }

    // Compare identical method-specific codes only. A missing axis stays
    // missing and never becomes a range across mismatched measurement methods.
    static func sharedReadings(from samples: [FitMatchTasteProfile.Garment]) -> [Reading] {
        guard let first = samples.first else { return [] }
        let priority: [MeasurementCode] = [
            .chestWidthPitToPit, .chestWidthUniqloBodyWidth, .chestCircumferenceGarment,
            .shoulderWidthSeamToSeam, .waistWidthEdgeToEdge, .waistCircumferenceGarment,
            .hipWidthAtWidest, .bodyLengthBackNeckToHem, .bodyLengthFrontShoulderSeamToHem,
            .bodyLengthHPSToHemFront, .bodyLengthMusinsaType5, .bodyLengthMusinsaType20,
            .bodyLengthMusinsaType21, .bodyLengthUniqloBack, .bodyLengthUniqloShirt,
            .bodyLengthUniqloKnitFront, .pantsOutseamWaistToHem, .skirtLengthWaistToHem,
            .pantsInseamCrotchToHem, .underBustWidthEdgeToEdge, .sleeveShoulderSeamToCuff,
            .sleeveCenterBackToCuff, .sleeveRaglanNeckToCuff, .hemWidthEdgeToEdge
        ]
        let readings: [Reading] = priority.compactMap { code in
            guard first.measurements[code.rawValue] != nil else { return nil }
            let values = samples.compactMap { $0.measurements[code.rawValue] }
            guard values.count == samples.count, values.allSatisfy({ $0.isFinite && $0 > 0 }),
                  let low = values.min(), let high = values.max() else { return nil }
            return Reading(code: code, bounds: low...high)
        }
        // If the same garment has multiple definitions for an axis, show only
        // the most useful method present in all garments and retain its label.
        var axes = Set<MeasurementDisplayKind>()
        return Array(readings.filter { reading in
            guard let axis = reading.code.presentationDisplayKind else { return false }
            return axes.insert(axis).inserted
        }.prefix(3))
    }

    static func source(for garments: [UserFit]) -> String {
        if garments.count == 2, let first = garments.first, let last = garments.last {
            let a = label(first)
            let b = label(last)
            if a != b { return "\(a)\(conjunction(after: a)) \(b)" }
        }
        return "잘 맞는다고 한 옷 \(garments.count)벌"
    }

    static func label(_ item: UserFit) -> String {
        let brand = item.brandName.trimmingCharacters(in: .whitespacesAndNewlines)
        return [brand.isEmpty ? item.productName : brand, item.sizeName]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func oneGarmentExplanation(item: UserFit, reading: Reading, others: [UserFit]) -> String {
        let name = label(item)
        if [.chestWidthPitToPit, .chestWidthUniqloBodyWidth, .waistWidthEdgeToEdge].contains(reading.code) {
            for other in others {
                guard let comfort = other.wearFeedback.comfort,
                      let value = FitMatchTasteProfile.Garment(item: other, type: nil).measurements[reading.code.rawValue]
                else { continue }
                let gap = reading.bounds.lowerBound - value
                guard (comfort == .small && gap >= 0.1) || (comfort == .large && gap <= -0.1) else { continue }
                let marked = comfort == .small ? "작았던" : "컸던"
                let relation = gap > 0 ? "넓어요" : "좁아요"
                return "\(marked) \(label(other))(\(number(value))cm)보다 \(number(abs(gap)))cm \(relation). 다음엔 \(name)의 치수와 비교해 보세요."
            }
        }
        return "잘 맞는다고 한 \(name) 한 벌의 실측이에요. 새 옷을 고를 때 같은 부위의 치수와 비교해 보세요."
    }

    private static func conjunction(after label: String) -> String {
        guard let last = label.uppercased().unicodeScalars.last else { return "와" }
        if (0xAC00...0xD7A3).contains(last.value) { return (last.value - 0xAC00) % 28 == 0 ? "와" : "과" }
        return ["L", "M", "N", "0", "1", "3", "6", "7", "8"].contains(Character(last))
            ? "과" : "와"
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }
}
