import Foundation

/// Projects the accepted snapshot. The selected table row is separate from the
/// model's verdict, and the same projection is used when reopening history.
struct FitMatchFitDecisionPresentation {
    typealias Result = FitMatchFitDecisionResult
    let result: Result
    private let factsByRef: [String: Result.Fact]

    init(_ result: Result) {
        self.result = result
        // The receipt validator guarantees unique references. Only index
        // evidence the model actually selected, not every size/garment pair.
        let used = Set(result.decision?.allRefs ?? [])
        factsByRef = Dictionary(uniqueKeysWithValues: result.facts.compactMap {
            used.contains($0.ref) ? ($0.ref, $0) : nil
        })
    }

    var primary: Result.Size? { size(result.decision?.primarySizeID) }
    var alternative: Result.Size? { size(result.decision?.alternativeSizeID) }

    var source: String { result.origin == .ai ? "OpenAI 판단" : "실측 비교" }

    var title: String {
        guard let decision = result.decision, result.origin == .ai else { return "실측 비교" }
        switch decision.verdict {
        case .recommend: return primary.map { "\($0.label) 추천" } ?? "AI 판단을 확인할 수 없어요"
        case .conditional:
            guard let primary else { return "AI 판단을 확인할 수 없어요" }
            let prefix = Self.condition(decision.conditionCode)
            return prefix.map { "\($0) \(primary.label)을 추천해요" } ?? "조건부 추천 · \(primary.label)"
        case .tryOn: return primary.map { "구매 전 \($0.label)을 입어 보세요" } ?? "AI 판단을 확인할 수 없어요"
        case .hold: return "이번 상품은 구매를 보류하세요"
        case .insufficientEvidence: return "사이즈를 판단할 정보가 부족해요"
        }
    }

    var category: ClothingCategory {
        switch result.groupCode.flatMap(FitMatchComparisonGroup.init(rawValue:)) {
        case .tops: .top
        case .outerwear: .outer
        case .pants, .skirts: .bottom
        case .onePiece: .dress
        case .innerwear: .underwear
        case .homewear, nil: .other
        }
    }

    var summary: String { result.origin == .ai ? "\(source) · \(title)" : title }

    var stateMessage: String? {
        guard result.origin == .measurementsOnly else { return nil }
        if result.state == .noComparableData { return "같은 기준으로 잰 내 옷의 실측이 없어요. 상품 실측을 확인해 보세요." }
        switch result.failureCode {
        case "consentRequired": return "OpenAI 사이즈 추천은 My의 개인정보처리방침에서 켤 수 있어요."
        case "disabled": return "지금은 AI 분석을 사용할 수 없어요."
        case "quota": return "AI 분석 사용 한도에 도달했어요."
        case "timeout": return "AI 분석 응답이 늦어 실측만 표시해요."
        case "tooLarge": return "이 상품의 실측이 많아 AI 분석을 완료하지 못했어요."
        case "duplicate": return "같은 상품의 AI 분석을 진행 중이에요."
        case "saveFailed": return "비교 결과 저장을 확인하지 못했어요. 저장을 다시 시도할 수 있어요."
        case "saveRejected": return "이 비교 결과를 저장할 수 없어요. 새 결과가 필요하면 다시 분석해 주세요."
        case "consentUnavailable": return "AI 추천을 켜지 못했어요. 실측은 계속 볼 수 있어요."
        case "soldOut": return "현재 구매할 수 있는 사이즈가 없어요."
        case "nonApparel": return nil
        default: return "AI 분석을 완료하지 못했어요."
        }
    }

    var reasons: [Result.Fact] { resolve(result.decision?.reasonRefs ?? []) }
    var risks: [Result.Fact] { resolve(result.decision?.riskRefs ?? []) }
    var guidance: String? { result.decision?.guidance }
    var alternativeBenefits: [Result.Fact] { resolve(result.decision?.alternativeBenefitRefs ?? []) }
    var alternativeCosts: [Result.Fact] { resolve(result.decision?.alternativeCostRefs ?? []) }
    var holdFacts: [Result.Fact] { resolve(result.decision?.holdEvidenceBySize.flatMap(\.refs) ?? []) }

    var uncertainties: [String] {
        (result.decision?.uncertaintyCodes ?? []).compactMap { code in
            switch code {
            case "singleObservation": "내 옷 한 벌의 실측과 비교했어요."
            case "unknownShoulderStructure": "상품의 어깨 구조를 확인하지 못했어요."
            case "unknownStretch": "상품이 얼마나 늘어나는지 확인하지 못했어요."
            case "unknownFit": "쇼핑몰에서 안내한 핏을 확인하지 못했어요."
            case "unknownStock": "재고는 쇼핑몰에서 확인해 주세요."
            case "partialMeasurements": "일부 부위의 실측만 비교했어요."
            case "mixedFeedback": "옷에 따라 착용감 기록이 달라요."
            case "unrated": "비교한 옷의 착용감 기록이 부족해요."
            case "unknownStructure": "상품의 구조를 확인하지 못했어요."
            case "limitedEvidence": "비교에 사용할 수 있는 정보가 적어요."
            default: nil
            }
        }
    }

    var missingEvidence: [String] {
        (result.decision?.missingEvidenceCodes ?? []).compactMap { code in
            switch code {
            case "measurements": "상품 실측"
            case "feedback": "내 옷의 착용감"
            case "structure": "상품 구조"
            case "fit": "상품의 핏"
            case "stretch": "신축성"
            case "bodyChart": "권장 신체 치수"
            case "comparableGarment": "비교할 내 옷"
            case "coverage": "같은 기준으로 잰 부위의 실측"
            default: nil
            }
        }
    }

    func preview(_ id: UUID?) -> Result.Size? {
        size(id) ?? primary ?? result.sizes.first
    }

    /// Avoid presenting a rejected fit as a comfortable reference. A fact may
    /// use a different feedback cohort from the default measurement row.
    func basisDescription(for fact: Result.Fact) -> String {
        let ids = Set(fact.garmentIds ?? [])
        let garments = result.garments.filter { ids.contains($0.id) }
        let feedback = Set(garments.map(\.comfort))
        let subject: String
        if feedback.count == 1, let garment = garments.first {
            switch garment.comfort {
            case "small": subject = "작았던 내 옷"
            case "large", "big": subject = "컸던 내 옷"
            case "good", "wellFitting": subject = result.garments.count > 1 ? "잘 맞았던 내 옷" : "비교한 내 옷"
            case nil, "unrated": subject = "착용감을 기록하지 않은 내 옷"
            default: subject = "비교한 내 옷"
            }
        } else {
            subject = "비교한 내 옷"
        }
        return fact.count > 1 ? "\(subject) \(fact.count)벌의 중간값" : subject
    }

    func selectedFacts(for metric: Result.Measurement, in size: UUID) -> [Result.Fact] {
        (reasons + risks + holdFacts).filter {
            $0.sizeId == size && $0.code == metric.code && $0.unit == metric.unit &&
            $0.basis == metric.basis && $0.component == metric.component && $0.representation == metric.representation
        }
    }

    func sentence(_ fact: Result.Fact, includeSize: Bool = false) -> String {
        let comparator: String
        if let comparison = size(fact.comparisonSizeId) {
            comparator = "\(comparison.label)보다"
        } else {
            comparator = basisDescription(for: fact) + "보다"
        }
        let title = Self.measurementTitle(code: fact.code, label: fact.label, component: fact.component)
        let particle = title.unicodeScalars.last.map { value in
            (0xAC00...0xD7A3).contains(value.value) && (value.value - 0xAC00) % 28 == 0 ? "가" : "이"
        } ?? "이"
        let prefix = includeSize ? size(fact.sizeId).map { "\($0.label) · " } ?? "" : ""
        if abs(fact.delta) < 0.000001 { return "\(prefix)\(comparator) \(title) 차이가 없어요." }
        let amount = abs(fact.delta) < 0.005 ? "0.01cm 미만으로" : "\(abs(fact.delta).cm)cm"
        let length = fact.code.contains("length") || fact.code.contains("rise")
            || ["inseam", "outseam"].contains(fact.code)
        let direction = length ? (fact.delta > 0 ? "길어요" : "짧아요") : (fact.delta > 0 ? "커요" : "작아요")
        return "\(prefix)\(comparator) \(title)\(particle) \(amount) 더 \(direction)."
    }

    static func measurementTitle(code: String, label: String?, component: String? = nil) -> String {
        let title: String
        switch component {
        case "lining":
            title = bareMeasurementTitle(code: code.replacingOccurrences(of: "lining_", with: ""), label: label)
            return "안감 " + title
        case "petticoat":
            title = bareMeasurementTitle(code: code.replacingOccurrences(of: "petticoat_", with: ""), label: label)
            return "속치마 " + title
        default:
            return bareMeasurementTitle(code: code, label: label)
        }
    }

    private static func bareMeasurementTitle(code: String, label: String?) -> String {
        let canonical = PersonalSizeSnapshot.Metric.title(for: code)
        if canonical != "실측 항목" { return canonical }
        if let label, !label.isEmpty { return label }
        switch code {
        case "front_length": return "앞기장"
        case "back_panel_length": return "뒤판 기장"
        case "sleeve_raglan_length": return "래글런 소매길이"
        case "sleeve_width": return "소매단면"
        case "sleeve_circumference": return "소매둘레"
        case "armhole_width", "armhole_length": return "암홀"
        case "body_length", "torso_length": return "몸통길이"
        case "waist_relaxed", "waist_width_relaxed": return "허리단면 (늘리기 전)"
        case "waist_stretched", "waist_width_stretched": return "허리단면 (늘렸을 때)"
        case "waist_circumference_relaxed": return "허리둘레 (늘리기 전)"
        case "waist_circumference_stretched": return "허리둘레 (늘렸을 때)"
        case "underbust_circumference": return "밑가슴둘레"
        case "neck_circumference": return "목둘레"
        default: return canonical
        }
    }

    static func condition(_ condition: String?) -> String? {
        switch condition {
        case "moreRoom": "조금 더 여유 있게 입고 싶다면"
        case "closerFit": "몸에 가깝게 입고 싶다면"
        case "layering": "안에 옷을 겹쳐 입는다면"
        case "shorterLength": "기장이 짧은 쪽을 원하면"
        case "longerLength": "기장이 긴 쪽을 원하면"
        case "checkFit": "착용감을 확인할 수 있다면"
        case "thinInner": "안에 얇은 옷을 입는다면"
        case "similarFit": "비교한 내 옷과 비슷한 핏을 원하면"
        default: nil
        }
    }

    private func size(_ id: UUID?) -> Result.Size? {
        guard let id else { return nil }
        return result.sizes.first { $0.id == id }
    }

    private func resolve(_ refs: [String]) -> [Result.Fact] {
        refs.compactMap { factsByRef[$0] }
    }
}
