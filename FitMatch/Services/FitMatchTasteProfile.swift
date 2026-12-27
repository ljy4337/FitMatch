import Foundation

/// The signals describe shopping. Their labels never establish measurement or
/// comparison authority. Omitted attributes mean that the source is unknown.
extension FitMatchDiscovery {
    struct ShoppingTraits: Hashable {
        let category: ClothingCategory
        let garmentType: String?
        let designFit: String?
        let material: String?
        let style: String?
        let color: String?
        let brand: String?
        let priceBand: Int?

        var categoryName: String { category == .bottom ? "하의" : category.rawValue }

        static let typeLabels = [
            "denim": "데님", "slacks": "슬랙스", "chino": "치노", "cargo": "카고",
            "jogger": "조거", "training": "트레이닝복", "shorts": "쇼츠",
            "pants": "바지", "leggings": "레깅스", "skirt": "스커트", "dress": "원피스",
            "tee": "티셔츠", "short_tee": "반팔 티셔츠", "long_tee": "긴팔 티셔츠",
            "tank": "민소매", "shirt": "셔츠", "sweatshirt": "맨투맨", "hoodie": "후드",
            "knit": "니트", "cardigan": "가디건", "sport": "스포츠웨어", "fleece": "플리스",
            "blouson": "블루종", "ma1": "MA-1", "down": "다운재킷", "windbreaker": "바람막이",
            "coat": "코트", "blazer": "블레이저", "denim_jacket": "데님재킷", "jacket": "재킷"
        ]
        static let fitLabels = [
            "wide": "와이드", "relaxed": "릴렉스 핏", "over": "오버핏",
            "semi_over": "세미오버핏", "regular": "정핏", "slim": "슬림핏", "straight": "스트레이트"
        ]
        static let styleLabels = ["minimal": "베이직", "classic": "클래식", "sport": "스포츠", "street": "스트리트"]
        static let materialLabels = [
            "denim": "데님", "cotton": "코튼", "linen": "리넨", "wool": "울", "polyester": "폴리에스터"
        ]
        static let colorLabels = [
            "black": "블랙", "gray": "그레이", "navy": "네이비", "blue": "블루",
            "white": "화이트", "beige": "베이지", "brown": "브라운", "green": "그린", "pink": "핑크", "red": "레드"
        ]
        static let priceLabels = ["3만원 미만", "3만~6만원", "6만~10만원", "10만~20만원", "20만원 이상"]

        var typeName: String? { garmentType.flatMap { Self.typeLabels[$0] } }
        var fitName: String? { designFit.flatMap { Self.fitLabels[$0] } }
        var styleName: String? { style.flatMap { Self.styleLabels[$0] } }

        static func priceBand(for price: Int?) -> Int? {
            guard let price, price > 0 else { return nil }
            return [30_000, 60_000, 100_000, 200_000].firstIndex(where: { price < $0 }) ?? 4
        }

        static func from(
            category: ClothingCategory?, name: String, initial: Features,
            detail: ClosetDetailCategory = .other, brand: String? = nil, priceBand: Int? = nil
        ) -> Self {
            let category = category?.serviceGroup ?? .other
            let title = name.lowercased()
            func mentions(_ terms: String...) -> Bool {
                terms.contains { title.contains($0) }
            }
            let type: String?
            switch category {
            case .bottom:
                if detail == .shortPants || detail == .shorts || mentions("쇼츠", "반바지", " shorts") { type = "shorts" }
                else if detail == .skirt || mentions("스커트", " skirt") { type = "skirt" }
                else if mentions("카고", "cargo") { type = "cargo" }
                else if mentions("조거", "jogger") { type = "jogger" }
                else if mentions("치노", "chino") { type = "chino" }
                else if detail == .denim || mentions("데님", "청바지", "스트레이트진", "denim", "jeans") { type = "denim" }
                else if detail == .slacks || mentions("슬랙스", "slacks") { type = "slacks" }
                else if detail == .trainingPants || mentions("트레이닝", "스웨트팬츠", "스웨트 팬츠", "track pants") { type = "training" }
                else if detail == .leggings || mentions("레깅스", "leggings") { type = "leggings" }
                else { type = initial.kind.flatMap { Self.typeLabels[$0] != nil ? $0 : nil } }
            case .top:
                if detail == .sportswear { type = "sport" }
                else if detail == .hoodie || mentions("후드", "hoodie") { type = "hoodie" }
                else if detail == .cardigan || mentions("가디건", "카디건", "cardigan") { type = "cardigan" }
                else if detail == .sweatshirt || mentions("맨투맨", "스웨트셔츠", "sweatshirt") { type = "sweatshirt" }
                else if detail == .shirt || mentions("옥스포드", "oxford", "셔츠") && !mentions("티셔츠", "t-shirt") { type = "shirt" }
                else if detail == .knitTop || mentions("니트", "knit") { type = "knit" }
                else if detail == .sleeveless || mentions("민소매", "탱크탑", "tank top") { type = "tank" }
                else if detail == .shortSleeve || mentions("반팔", "short sleeve") { type = "short_tee" }
                else if detail == .longSleeve || mentions("긴팔", "long sleeve") { type = "long_tee" }
                else { type = initial.kind }
            case .outer:
                if detail == .cardigan || mentions("카디건", "가디건", "cardigan") { type = "cardigan" }
                else if mentions("ma-1", "ma1") { type = "ma1" }
                else if mentions("데님재킷", "데님 재킷", "데님 자켓", "denim jacket") { type = "denim_jacket" }
                else if mentions("다운재킷", "다운 재킷", "다운자켓", "다운 자켓", "다운 패딩",
                                 "다운패딩", "다운 파카", "다운 점퍼", "다운점퍼", "down jacket",
                                 "down parka", "duck down", "goose down") { type = "down" }
                else if detail == .windbreaker || mentions("바람막이", "windbreaker") { type = "windbreaker" }
                else if detail == .blouson || mentions("블루종", "블루숑", "blouson") { type = "blouson" }
                else if detail == .blazer || mentions("블레이저", "blazer") { type = "blazer" }
                else if detail == .coat || detail == .trenchCoat || mentions("코트", " coat") { type = "coat" }
                else if detail == .fleece || mentions("후리스", "플리스", " fleece") { type = "fleece" }
                else { type = initial.kind }
            default:
                type = initial.kind
            }

            let fit: String?
            if mentions("세미오버", "세미 오버", "semi-over") { fit = "semi_over" }
            else if mentions("오버핏", "오버사이즈", "oversized", "oversize fit") { fit = "over" }
            else if category == .bottom && mentions("와이드", "wide leg", "wide-leg") { fit = "wide" }
            else if mentions("스트레이트", "straight fit") { fit = "straight" }
            else if mentions("정핏", "레귤러", "스탠다드 핏", "regular fit") { fit = "regular" }
            else { fit = initial.fit }

            return .init(category: category, garmentType: type, designFit: fit,
                         material: initial.fabric, style: initial.style, color: initial.color,
                         brand: brand.flatMap { $0.isEmpty ? nil : $0.lowercased() }, priceBand: priceBand)
        }

        static func from(_ item: Item, priceBand: Int? = nil) -> Self {
            let observed = Features.observed(name: item.name, detail: .other)
            let features = item.features.fillingUnknown(from: observed)
            return from(category: item.category, name: item.name, initial: features,
                        brand: publicBrand(item.brand, shop: item.shop), priceBand: priceBand ?? Self.priceBand(for: item.price))
        }

        /// A marketplace name says which shop supplied the card.
        static func publicBrand(_ name: String?, shop: Shop?) -> String? {
            guard let name, shop != nil else { return nil }
            let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if shop == .musinsa && ["무신사", "musinsa"].contains(normalized.lowercased()) { return nil }
            return normalized.isEmpty ? nil : normalized
        }
    }

    struct ShoppingSignal: Hashable {
        enum Source: String, CaseIterable {
            case view, comparison, owned, favorite, goodFit

            var title: String {
                switch self {
                case .view: "최근 열람"
                case .comparison: "비교 완료"
                case .owned: "내 옷장"
                case .favorite: "관심 상품"
                case .goodFit: "잘 맞는 옷"
                }
            }

            var share: Double {
                switch self {
                case .view: 0.48
                case .comparison: 0.22
                case .owned: 0.13
                case .favorite: 0.10
                case .goodFit: 0.07
                }
            }
        }

        let source: Source
        let familyID: String?
        let traits: ShoppingTraits
        let at: Date
        var repeats: Int = 1
        var actualFit: FitMatchWearFit? = nil
        var automatic = false

        func weight(now: Date) -> Double? {
            let age = now.timeIntervalSince(at)
            guard age >= 0 else { return nil }
            switch source {
            case .view:
                guard let weight = SignalKind.view.weight(age: age) else { return nil }
                return weight * (1 + 0.28 * Double(min(max(0, repeats - 1), 3)))
            case .comparison:
                return SignalKind.comparison.weight(age: age)
            case .owned, .favorite, .goodFit:
                return 1
            }
        }
    }
}

struct FitMatchTasteProfile {
    static let version = "taste-v1"
    typealias Traits = FitMatchDiscovery.ShoppingTraits
    typealias Source = FitMatchDiscovery.ShoppingSignal.Source

    struct Garment: Hashable {
        let id: UUID
        let category: String
        let type: String?
        let comfort: FitMatchWearComfort?
        let fit: FitMatchWearFit?
        let measurements: [String: Double]

        init(id: UUID, category: String, type: String?, comfort: FitMatchWearComfort?,
             fit: FitMatchWearFit?, measurements: [String: Double]) {
            self.id = id
            self.category = category
            self.type = type
            self.comfort = comfort
            self.fit = fit
            self.measurements = measurements
        }

        @MainActor
        init(item: UserFit, type: String?) {
            let eligible = item.measurementRecords.filter {
                $0.isComparable && $0.unitRawValue.lowercased() == "cm"
                    && $0.measurementCode != .standardBodyChestCircumference
                    && MeasurementEvidenceLevel(rawValue: $0.evidenceLevelRawValue).map { $0 != .unknown } == true
                    && $0.measurementCodeRawValue != "total_length"
            }
            // The method-specific code distinguishes shoulder and centre-back,
            // front and back length, and flat and circumference readings.
            // Conflicting duplicates cannot count as a garment sample.
            let measurements = Dictionary(grouping: eligible, by: { $0.measurementCode.rawValue })
                .compactMapValues { rows -> Double? in
                    let values = Set(rows.map(\.value))
                    return values.count == 1 ? values.first : nil
                }
            self.init(id: item.id, category: item.comparisonGroup?.displayName ?? item.category.serviceGroup.rawValue,
                      type: type, comfort: item.wearFeedback.comfort, fit: item.wearFeedback.fit,
                      measurements: measurements)
        }
    }

    struct Distribution: Identifiable {
        let category: String
        let type: String?
        let fit: FitMatchWearFit?
        let metric: String
        let count: Int
        let minimum: Double
        let median: Double
        let maximum: Double
        var id: String { [category, type ?? "", fit?.rawValue ?? "", metric].joined(separator: "/") }
        var evidenceLevel: String { count == 1 ? "단일 실측" : "실측 \(count)벌" }
    }

    struct Trend {
        let axis: String
        let value: String
        let count: Int
        let weight: Double
    }

    let generatedAt: Date
    let registeredCount: Int
    let evaluatedCount: Int
    let goodCount: Int
    let smallCount: Int
    let largeCount: Int
    let measurementGarmentCount: Int
    let usedGarmentCount: Int
    let excluded: [String: Int]
    let displayFits: [FitMatchWearFit: Int]
    let measurements: [Distribution]
    let longTerm: [Trend]
    let recent: [Trend]
    let samples: [Source: Int]

    init(garments: [Garment], signals: [FitMatchDiscovery.ShoppingSignal], now: Date,
         reusingMeasurements: [Distribution]? = nil) {
        generatedAt = now
        registeredCount = garments.count
        let good = garments.filter { $0.comfort == .good }
        goodCount = good.count
        smallCount = garments.filter { $0.comfort == .small }.count
        largeCount = garments.filter { $0.comfort == .large }.count
        evaluatedCount = goodCount + smallCount + largeCount
        measurementGarmentCount = garments.filter { !$0.measurements.isEmpty }.count
        let used = good.filter { !$0.measurements.isEmpty }
        usedGarmentCount = used.count
        excluded = ["착용감 미평가": registeredCount - evaluatedCount, "작아요": smallCount,
                    "커요": largeCount, "잘 맞지만 검증된 실측 없음": good.count - used.count].filter { $0.value > 0 }
        displayFits = Dictionary(grouping: good.compactMap(\.fit), by: { $0 }).mapValues(\.count)
        measurements = reusingMeasurements ?? Self.distributions(used)
        let valid = signals.compactMap { signal in signal.weight(now: now).map { (signal, $0) } }
        samples = Dictionary(grouping: valid, by: { $0.0.source }).mapValues(\.count)
        recent = Self.trends(valid.filter { [Source.view, .comparison].contains($0.0.source) })
        longTerm = Self.trends(valid.filter { [Source.owned, .favorite].contains($0.0.source) })
    }

    private struct Axis: Hashable {
        let category: String
        let type: String?
        let fit: FitMatchWearFit?
        let metric: String
    }

    private static func distributions(_ garments: [Garment]) -> [Distribution] {
        var points: [Axis: [Double]] = [:]
        for garment in garments {
            for (code, value) in garment.measurements {
                let byGroup = Axis(category: garment.category, type: nil, fit: garment.fit, metric: code)
                points[byGroup, default: []].append(value)
                if let type = garment.type {
                    let byType = Axis(category: garment.category, type: type, fit: garment.fit, metric: code)
                    points[byType, default: []].append(value)
                }
            }
        }
        return points.compactMap { key, unsorted in
            let values = unsorted.sorted()
            guard let low = values.first, let high = values.last else { return nil }
            let median = (values[values.count / 2] + values[(values.count - 1) / 2]) / 2
            return Distribution(category: key.category, type: key.type, fit: key.fit,
                                metric: key.metric, count: values.count, minimum: low, median: median, maximum: high)
        }.sorted { $0.id < $1.id }
    }

    private static func trends(_ rows: [(FitMatchDiscovery.ShoppingSignal, Double)]) -> [Trend] {
        let axes: [(String, (Traits) -> String?)] = [
            ("카테고리", { $0.category == .other ? nil : $0.categoryName }),
            ("의류 유형", \.typeName), ("디자인 핏", \.fitName), ("스타일", \.styleName),
            ("색상", { $0.color.flatMap { Traits.colorLabels[$0] } }), ("브랜드", \.brand),
            ("가격대", { $0.priceBand.flatMap { Traits.priceLabels.indices.contains($0) ? Traits.priceLabels[$0] : nil } }),
            ("소재", { $0.material.flatMap { Traits.materialLabels[$0] } })
        ]
        var result: [Trend] = []
        for (axis, valueFor) in axes {
            var totals: [String: (count: Int, weight: Double)] = [:]
            for (signal, weight) in rows {
                guard let value = valueFor(signal.traits)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { continue }
                let previous = totals[value, default: (count: 0, weight: 0)]
                totals[value] = (previous.count + 1, previous.weight + weight * signal.source.share)
            }
            let matches: [Trend] = totals.map { value, total in
                Trend(axis: axis, value: value, count: total.count, weight: total.weight)
            }
            result += matches.sorted { first, second in
                first.weight == second.weight ? first.value < second.value : first.weight > second.weight
            }
        }
        return result
    }

    @MainActor
    var lines: [String] {
        var result = [
            "프로필 \(Self.version) · 옷 \(registeredCount)벌 · 착용감 평가 \(evaluatedCount)벌",
            "실측 보유 \(measurementGarmentCount)벌 · 잘 맞는 옷의 실측 사용 \(usedGarmentCount)벌",
            "잘 맞아요 \(goodCount)벌 · 작아요 \(smallCount)벌 · 커요 \(largeCount)벌"
        ]
        if !excluded.isEmpty {
            result.append(excluded.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)벌" }.joined(separator: " · "))
        }
        if !displayFits.isEmpty {
            let fitCounts = displayFits.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.key.title) \($0.value)벌" }.joined(separator: " · ")
            result.append("잘 맞는 옷의 실제 착용 핏 · " + fitCounts)
        }
        for row in measurements {
            let scope = [row.category, row.type.flatMap { Traits.typeLabels[$0] }, row.fit?.title ?? "핏 미선택"]
                .compactMap { $0 }.joined(separator: " / ")
            let unit = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            let metric = MeasurementCode(rawValue: row.metric)?.comparisonDefinition ?? row.metric
            result.append("\(scope) · \(metric) (\(row.metric)) · 중앙값 \(row.median.formatted(unit))cm · "
                          + "\(row.minimum.formatted(unit))~\(row.maximum.formatted(unit))cm · \(row.evidenceLevel)")
        }
        for (heading, trends) in [("최근 행동", recent), ("보유·관심", longTerm)] {
            let axes = Array(Set(trends.map(\.axis))).sorted()
            for axis in axes {
                // Keep imported brand labels out of the session diagnostics.
                let rows = trends.filter { $0.axis == axis }.prefix(3)
                if axis == "브랜드" { continue }
                let names = rows.map { "\($0.value) \($0.count)건" }
                result.append("\(heading) · \(axis) · \(names.joined(separator: " / "))")
            }
        }
        return result
    }
}
