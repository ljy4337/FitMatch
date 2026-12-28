import SwiftUI

struct PersonalSizePresentation {
    enum NextAction: Equatable {
        case addGarment, checkMeasurements

        var title: String {
            switch self {
            case .addGarment: "비슷한 내 옷 등록"
            case .checkMeasurements: "필요한 실측 확인"
            }
        }

        var symbol: String {
            switch self {
            case .addGarment: "plus"
            case .checkMeasurements: "ruler"
            }
        }
    }

    let snapshot: PersonalSizeSnapshot

    var selection: PersonalSizeSnapshot.Result? {
        guard snapshot.status.offersSize, let result = snapshot.selection, result.ranking == 1,
              snapshot.results.filter({ $0.ranking == 1 }).count == 1,
              snapshot.sizes.contains(where: { $0.id == result.id && $0.label == result.label }),
              snapshot.used.count == snapshot.usedIds.count, !snapshot.used.isEmpty
        else { return nil }
        switch snapshot.status {
        case .recommended:
            return snapshot.used.allSatisfy { $0.comfort == .good } ? result : nil
        case .reference:
            return snapshot.hasReferenceEvidence ? result : nil
        default:
            return nil
        }
    }

    var title: String {
        if let selection {
            switch snapshot.status {
            case .recommended: return "\(selection.label) 사이즈를 추천해요"
            case .reference: return "참고 사이즈 \(selection.label)"
            default: break
            }
        }
        switch snapshot.status {
        case .unratedSingle: return "내 옷은 어떻게 맞나요?"
        case .tie: return "실측이 비슷한 사이즈가 있어요"
        case .largeDifference:
            #if FITMATCH_QA
            if let nearestHeldSize { return "실측이 가장 가까운 \(nearestHeldSize.label) 사이즈" }
            #endif
            return "구매 전 치수를 확인해 주세요"
        case .directionOnly: return "잘 맞는 옷이 더 필요해요"
        case .noGarments: return "비교할 내 옷이 없어요"
        case .dispersed:
            #if FITMATCH_QA
            if let candidate = dispersedClosest { return "실측이 가장 가까운 \(candidate.label) 사이즈" }
            if !dispersedMatches.isEmpty { return "내 옷별로 가까운 사이즈를 확인해요" }
            #endif
            return "사이즈 한 가지를 추천하기 어려워요"
        case .missingCore:
            #if FITMATCH_QA
            if let (_, _, size) = snapshot.verifiedDenimReference {
                return "참고 사이즈 \(size.label)"
            }
            if let (hint, size) = widthHint {
                return "\(PersonalSizeSnapshot.Metric.title(for: hint.code)) 기준 \(size.label)"
            }
            #endif
            return "비교할 실측이 부족해요"
        case .reference, .recommended: return "사이즈를 확인하지 못했어요"
        default: return "사이즈 한 가지를 추천하기 어려워요"
        }
    }

    var purchaseTitle: String {
        guard let selection else { return title }
        return "\(selection.label) 사이즈를 추천해요"
    }

    func purchaseTitle(for stock: FitMatchDiscovery.Stock) -> String {
        guard stock == .soldOut, let selection else { return purchaseTitle }
        return "실측상 \(selection.label)\(shortSizeEnding ? "이" : " 사이즈가") 가장 가까워요"
    }

    func stockNotice(for stock: FitMatchDiscovery.Stock) -> String? {
        guard let selection else { return nil }
        switch stock {
        case .soldOut: return "\(selection.label)\(shortSizeEnding ? "은" : " 사이즈는") 현재 품절이에요."
        case .inStock: return nil
        case .unknown, .stopped: return "\(selection.label) 재고는 쇼핑몰에서 확인해 주세요."
        }
    }

    // Keep particles natural for numeric and composite labels such as 32 or M (KR 95).
    private var shortSizeEnding: Bool {
        guard let last = selection?.label.last else { return false }
        return last == "L" || last == "M"
    }

    var sizeBadge: String? {
        guard selection != nil else { return nil }
        return snapshot.status == .reference ? "참고" : "추천"
    }

    var nextAction: NextAction? {
        guard selection == nil else { return nil }
        switch snapshot.status {
        case .noGarments: return .addGarment
        case .missingCore:
            #if FITMATCH_QA
            if snapshot.verifiedDenimReference != nil { return nil }
            #endif
            return .checkMeasurements
        default: return nil
        }
    }

    var note: String? {
        guard selection != nil, snapshot.status == .reference else { return nil }
        if snapshot.singleReference != nil {
            return "착용감 기록이 없어 한 벌의 실측만 비교했어요."
        }
        if snapshot.balance != nil {
            return "착용감 기록이 없어 옷의 실측만 반영했어요."
        }
        if snapshot.garments.allSatisfy({ $0.comfort == nil }) {
            return "착용감 평가가 없어 실제 핏은 다를 수 있어요."
        }
        return "이번 비교에 사용한 옷의 착용감은 아직 평가되지 않았어요."
    }

    var explanation: String {
        let group = FitMatchComparisonGroup(rawValue: snapshot.groupCode)?.displayName ?? "옷"
        let count = snapshot.used.count
        switch snapshot.status {
        case .recommended, .reference:
            guard selection != nil else { return "비교 결과를 다시 확인해 주세요." }
            if snapshot.singleReference != nil, let garment = snapshot.used.first {
                return "내 옷장 속 ‘\(garment.caption)’에 가장 가까운 실측이에요."
            }
            if let balance = snapshot.balance {
                let clothes = snapshot.status == .recommended ? "잘 맞는 \(group)" : "내 \(group)"
                let why = "\(clothes) \(count)벌과 비교하면 이 사이즈가 전체적으로 가장 비슷해요."
                if let pick = selection, let index = snapshot.sizes.firstIndex(where: { $0.id == pick.id }),
                   index > 0, let smaller = snapshot.results.first(where: { $0.id == snapshot.sizes[index - 1].id }),
                   let shoulder = pick.metrics.first(where: { $0.code == "shoulder_width" }),
                   let previous = smaller.metrics.first(where: { $0.code == shoulder.code && $0.basis == shoulder.basis }),
                   previous.target < shoulder.target, shoulder.target < shoulder.lo {
                    return why + " 한 사이즈 내리면 어깨가 여기서 \((shoulder.target - previous.target).cm)cm 더 좁아져요."
                }
                if let chest = selection?.metrics.first(where: { $0.code == "chest_width" }), snapshot.groupCode != "E" {
                    return why + " \(balance.nearbyCount)벌은 가슴단면 차이가 \(chest.step.cm)cm 이내예요."
                }
                return why
            }
            return snapshot.status == .recommended ? "잘 맞는 \(group) \(count)벌 기준"
                : "\(group) \(count)벌의 실측에 가장 가까워요."
        case .dispersed:
            #if FITMATCH_QA
            if let candidate = dispersedClosest {
                let basis = "옷장 \(snapshot.used.count)벌과의 실측 차이를 합쳐 가장 가까운 사이즈예요."
                if let metric = candidate.metrics.filter(\.warning).max(by: {
                    abs($0.delta) / $0.step < abs($1.delta) / $1.step
                }) {
                    return basis + " 내 옷의 중간 치수보다 " + metric.differenceSentence
                }
                return basis + " 옷마다 여유가 달라 아래에서 평소 자주 입는 옷과의 차이를 확인해 보세요."
            }
            if !dispersedMatches.isEmpty { return dispersedMatches.joined(separator: " · ") }
            #endif
            return "보유한 옷의 실측 차이가 커요. 잘 맞는 옷의 착용감을 옷장에 기록하고 다시 비교해 보세요."
        case .tie:
            let sizes = snapshot.results.filter { $0.ranking == 1 }.map(\.label)
            if sizes.count > 1 {
                return "\(sizes.joined(separator: " · "))의 실측이 내 옷과 비슷해요. 부위별 차이를 확인해 보세요."
            }
            return "여러 사이즈의 실측이 옷장 치수에 비슷한 정도로 가까워요."
        case .mixedFit: return "옷마다 핏이 다르거나 기록이 부족해요. 옷장에서 잘 맞는 옷의 실제 핏을 확인해 주세요."
        case .unratedSingle:
            if let garment = snapshot.used.first, count == 1 {
                return "내 옷장에서 ‘\(garment.caption)’ 한 벌을 찾았어요. 착용감을 알려주시면 다시 계산해요."
            }
            return "비교할 옷의 착용감을 확인해 주세요."
        case .missingCore:
            #if FITMATCH_QA
            if let (advice, garment, _) = snapshot.verifiedDenimReference {
                let waist = PersonalSizeSnapshot.Metric.differenceSentence(code: "waist_width", delta: advice.waistDelta)
                let hip = PersonalSizeSnapshot.Metric.differenceSentence(code: "hip_width", delta: advice.hipDelta)
                let length = PersonalSizeSnapshot.Metric.differenceSentence(code: "outseam", delta: advice.lengthDelta)
                return "내 옷장 ‘\(garment.caption)’과 비교했어요. 허리와 엉덩이는 상품 둘레를 반으로 나눈 참고치예요. \(waist) \(hip) \(length)"
            }
            if let (hint, _) = widthHint {
                let difference = PersonalSizeSnapshot.Metric.differenceSentence(code: hint.code, delta: hint.delta)
                if hint.itemIds.count == 1,
                   let item = snapshot.garments.first(where: { $0.id == hint.itemIds.first }) {
                    return "내 옷 ‘\(item.caption)’ 기준으로 \(difference)"
                }
                return "내 옷 \(hint.itemIds.count)벌을 기준으로 \(difference)"
            }
            #endif
            if snapshot.groupCode == "C", let garment = snapshot.garments.first, snapshot.garments.count == 1 {
                return "내 옷장에 ‘\(garment.caption)’이 있어요. \(requirement)"
            }
            return "상품과 내 옷에서 같은 기준으로 비교할 치수가 부족해요. 쇼핑몰 사이즈표와 내 옷의 측정 방법을 함께 확인해 주세요."
        case .noGarments: return "같은 종류의 옷을 등록하면 실측을 비교할 수 있어요."
        case .largeDifference:
            #if FITMATCH_QA
            if let nearest = nearestHeldSize, let risk = heldSizeWarning {
                var text = "\(comparisonBasis) 기준으로 " + risk.differenceSentence
                if let close = nearest.metrics.first(where: { metric in
                    ["chest_width", "chest_circumference", "waist_width", "waist_circumference",
                     "hip_width", "hip_circumference"].contains(metric.code) && !metric.warning
                }) {
                    text += " \(close.differenceSentence)"
                }
                return text
            }
            #else
            if let nearest = snapshot.results.first(where: { $0.ranking == 1 }),
               let risk = nearest.metrics.first(where: { $0.warning }) {
                return "가장 가까운 \(nearest.label)도 \(comparisonBasis) 기준으로 " + risk.differenceSentence
            }
            #endif
            return "가장 가까운 사이즈도 부위에 따라 옷장 실측과 차이가 커요."
        case .directionOnly:
            let action = " 옷장에 잘 맞는 옷을 추가하고 다시 비교해 보세요."
            let ratings = Set(snapshot.garments.compactMap(\.comfort))
            if ratings == [.small] { return "작게 느꼈다고 기록한 옷만 있어요." + action }
            if ratings == [.large] { return "크게 느꼈다고 기록한 옷만 있어요." + action }
            return "작거나 크게 느꼈다고 기록한 옷만 있어요." + action
        }
    }

    #if FITMATCH_QA
    fileprivate var widthHint: (PersonalSizeSnapshot.WidthHint, PersonalSizeSnapshot.Size)? {
        guard snapshot.status == .missingCore, let hint = snapshot.validatedHint,
              let size = snapshot.sizes.first(where: { $0.id == hint.sizeId })
        else { return nil }
        return (hint, size)
    }

    // Describe the server's validated wardrobe distances separately from a purchase recommendation.
    private var dispersedClosest: PersonalSizeSnapshot.Result? {
        guard snapshot.status == .dispersed, snapshot.decisionMethod == .wardrobe,
              snapshot.used.count >= 2, snapshot.results.count >= 2,
              let minimum = snapshot.results.compactMap(\.wardrobeDistance).min(),
              snapshot.results.allSatisfy({ $0.wardrobeDistance != nil })
        else { return nil }
        let closest = snapshot.results.filter { abs(($0.wardrobeDistance ?? .infinity) - minimum) < 0.000001 }
        return closest.count == 1 ? closest.first : nil
    }

    private var dispersedMatches: [String] {
        guard snapshot.status == .dispersed else { return [] }
        let used = snapshot.used
        let facts = (snapshot.matches ?? []).compactMap { match -> String? in
            guard let garment = used.first(where: { $0.id == match.id }),
                  let size = snapshot.sizes.first(where: { $0.id == match.sizeId })
            else { return nil }
            return "\(garment.caption) → \(size.label)"
        }
        return Array(facts.prefix(2))
    }

    private var nearestHeldSize: PersonalSizeSnapshot.Result? {
        guard snapshot.source == "eight_seconds", snapshot.status == .largeDifference else { return nil }
        let leaders = snapshot.results.filter { $0.ranking == 1 }
        return leaders.count == 1 ? leaders.first : nil
    }

    private var heldSizeWarning: PersonalSizeSnapshot.Metric? {
        nearestHeldSize?.metrics.filter(\.warning).max {
            abs($0.delta) / $0.step < abs($1.delta) / $1.step
        }
    }

    var heldSizeCaution: String? {
        if let (hint, _) = widthHint {
            let missing = hint.missing.compactMap { code -> String? in
                switch code {
                case "length": "기장"
                case "waist": "허리둘레"
                case "hip": "엉덩이둘레"
                case "waist_or_hip": "허리둘레 또는 엉덩이둘레"
                default: nil
                }
            }.joined(separator: ", ")
            guard !missing.isEmpty else { return nil }
            let caution = abs(hint.delta) > hint.step ? "\(PersonalSizeSnapshot.Metric.title(for: hint.code)) 차이가 커요. " : ""
            let requirement = caution + "구매 전 같은 기준의 \(missing) 실측을 확인해 주세요."
            if let code = hint.cautionCode, let delta = hint.cautionDelta {
                return "내 옷 기준으로 " + PersonalSizeSnapshot.Metric.differenceSentence(code: code, delta: delta) + " " + requirement
            }
            return requirement
        }
        if let warning = heldSizeWarning {
            return "구매 전 \(warning.title) 차이를 확인해 주세요."
        }
        return nil
    }
    #endif

    var comparisonBasis: String {
        let count = snapshot.used.count
        return count == 1 ? "내 옷 1벌" : "내 옷 \(count)벌의 중앙값"
    }

    var requirement: String {
        switch snapshot.groupCode {
        case "C", "D": "같은 기준의 허리·엉덩이 실측과 기장이 필요해요."
        case "E": "같은 기준의 가슴 실측과 기장, 허리 또는 엉덩이 실측이 필요해요."
        case "A", "B": "같은 기준의 가슴 실측과 기장이 필요해요."
        default: "상품과 내 옷에서 같은 방법으로 잰 치수를 확인해 주세요."
        }
    }
}

private struct SizeDifferenceList: View {
    let metrics: [PersonalSizeSnapshot.Metric]
    let basis: String

    var body: some View {
        let warnings = metrics.filter(\.warning).map(\.title)
        VStack(alignment: .leading, spacing: 10) {
            Text("실측 차이 · \(basis) 기준")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary.opacity(0.72))
            ForEach(metrics.prefix(3)) { metric in
                LabeledContent {
                    Text(metric.differenceValue)
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(.primary)
                } label: {
                    Text(metric.title)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(metric.differenceSentence)
                .accessibilityAddTraits(.isStaticText)
            }
            if !warnings.isEmpty {
                Label("차이가 큰 부위 · \(warnings.joined(separator: " · "))",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.semibold))
                    .padding(.top, 2)
            }
        }
        Divider()
    }
}

struct PersonalSizeCard: View {
    let snapshot: PersonalSizeSnapshot
    var purchaseStock: PersonalSizeStock? = nil
    var highlight: String? = nil
    var onDeviceInsight = false
    var isHistory = false
    var comparisonsOnly = false
    var priorFit: String? = nil
    var onNextAction: ((PersonalSizePresentation.NextAction) -> Void)? = nil
    var imageURL: (UUID) -> String? = { _ in nil }
    var onRate: (() -> Void)? = nil
    @State private var showEvidence = false
    @State private var showSizes = false
    @State private var showMatches = false

    private var presentation: PersonalSizePresentation { .init(snapshot: snapshot) }

    var body: some View {
        if comparisonsOnly {
            comparisonRows
        } else if !isHistory, let pick = presentation.selection {
            VStack(spacing: 12) {
                purchaseCard(pick)
                PersonalSizePreviewCard(preview: .init(snapshot: snapshot, pick: pick), imageURL: imageURL)
                    .id(snapshot.requestId)
                Divider()
                Button { showEvidence = true } label: {
                    HStack {
                        if highlight != nil {
                            Label(onDeviceInsight ? "FitMatch AI 옷장 분석" : "FitMatch AI 비교 포인트", systemImage: "sparkles")
                                .accessibilityIdentifier("personal-ai-focus")
                        } else {
                            Label("상세 비교 결과", systemImage: "ruler")
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.bold())
                    }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("personal-size-evidence")
                .buttonStyle(.plain)
            }
            .sheet(isPresented: $showEvidence) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            purchaseHeading(font: .title2.bold())
                            Text(presentation.explanation).font(.subheadline)
                            if let note = presentation.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                            Divider()
                            if let links = snapshot.matches, !links.isEmpty {
                                Text("내 옷별로 가장 가까운 사이즈").font(.headline)
                                matchRows(links)
                                Divider()
                            }
                            details
                            DisclosureGroup("전체 사이즈별 계산", isExpanded: $showSizes) { sizeRows }
                        }
                        .padding()
                    }
                    .navigationTitle("상세 비교 결과")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("닫기") { showEvidence = false } }
                }
                .presentationDragIndicator(.visible)
                .tint(.primary)
            }
        } else {
            originalCard
        }
    }

    @ViewBuilder
    private func purchaseHeading(font: Font) -> some View {
        let stock = purchaseStock?.status(for: snapshot, at: .now) ?? .unknown
        Text(presentation.purchaseTitle(for: stock))
            .font(font)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("personal-size-decision")
        if let notice = presentation.stockNotice(for: stock) {
            Label(notice, systemImage: stock == .soldOut ? "exclamationmark.circle" : "info.circle")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(notice))
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("personal-size-stock")
        }
    }

    private func purchaseCard(_ pick: PersonalSizeSnapshot.Result) -> some View {
        Group {
            VStack(alignment: .leading, spacing: 10) {
                purchaseHeading(font: .title.weight(.bold))
                Text(presentation.explanation)
                if let priorFit {
                    Label(priorFit, systemImage: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.medium))
                        .accessibilityIdentifier("personal-size-purchase-feedback")
                }
                if let note = presentation.note {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("personal-size-fit-caution")
                }
                if snapshot.singleReference != nil, let onRate {
                    Button("착용감 반영하기", systemImage: "pencil", action: onRate)
                        .font(.subheadline.bold()).buttonStyle(.plain).frame(minHeight: 44)
                        .accessibilityIdentifier("personal-size-rate")
                }
                if let highlight {
                    Text(highlight)
                    if let alternative = snapshot.fitAlternative { Text(alternative).bold() }
                }
                if let warning = snapshot.shoulderCaution, highlight?.contains(warning) != true {
                    Text(warning)
                }
                let risks = pick.metrics.filter { $0.warning && ($0.code != "shoulder_width" || snapshot.shoulderCaution == nil) }
                if !risks.isEmpty {
                    Label("차이가 큰 부위 · " + risks.map(\.title).joined(separator: " · "),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.semibold))
                }
            }
            .font(.subheadline)
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var originalCard: some View {
        FitMatchCard(shadowRadius: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isHistory ? presentation.title : presentation.purchaseTitle)
                        .font(.title.weight(.heavy))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("personal-size-decision")
                    Text(presentation.explanation)
                        .font(.subheadline)
                    #if FITMATCH_QA
                    if let caution = presentation.heldSizeCaution {
                        Label(caution, systemImage: "exclamationmark.triangle")
                            .font(.footnote.weight(.semibold))
                            .accessibilityIdentifier("personal-size-held-caution")
                    }
                    #endif
                    if !isHistory, let priorFit { Text(priorFit).font(.subheadline.weight(.medium)) }
                    if let note = presentation.note {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(.primary.opacity(0.76))
                            .accessibilityIdentifier("personal-size-fit-caution")
                    }
                }

                if let selection = presentation.selection {
                    if snapshot.balance != nil {
                        let risks = selection.metrics.filter(\.warning)
                        if !risks.isEmpty {
                            Label("차이가 큰 부위 · " + risks.map(\.title).joined(separator: " · "),
                                  systemImage: "exclamationmark.triangle")
                                .font(.footnote.weight(.semibold))
                            if let warning = snapshot.shoulderCaution, highlight?.contains(warning) != true {
                                Text(warning).font(.subheadline)
                            }
                        }
                    } else {
                        Divider()
                        SizeDifferenceList(metrics: selection.metrics, basis: presentation.comparisonBasis)
                    }
                }

                if !isHistory, snapshot.status == .unratedSingle, let onRate {
                    PrimaryButton(title: "착용감 입력하고 다시 계산", systemImage: "pencil") { onRate() }
                        .accessibilityIdentifier("personal-size-rate")
                }
                if let action = presentation.nextAction, let onNextAction {
                    Button {
                        if action == .checkMeasurements {
                            withAnimation { showEvidence = true }
                        } else {
                            onNextAction(action)
                        }
                    } label: {
                        Label(action.title, systemImage: action.symbol)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color(.systemBackground))
                    .accessibilityIdentifier("personal-size-next-action")
                }
                VStack(alignment: .leading, spacing: 0) {
                    comparisonRows
                    if !snapshot.garments.isEmpty || snapshot.status == .missingCore {
                        #if FITMATCH_QA
                        let title = presentation.heldSizeCaution == nil ? "상세 비교 결과" : "비교 근거 자세히 보기"
                        #else
                        let title = "상세 비교 결과"
                        #endif
                        if isHistory {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("상세 비교 결과").font(.headline)
                                details
                            }
                            .padding(.vertical, 7)
                            .accessibilityIdentifier("personal-size-evidence")
                        } else {
                            DisclosureGroup(title, isExpanded: $showEvidence) { details }
                                .padding(.vertical, 7)
                                .frame(minHeight: 46)
                                .accessibilityIdentifier("personal-size-evidence")
                        }
                    }
                }
            }
            .font(.subheadline.weight(.medium))
            .tint(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var comparisonRows: some View {
        if !snapshot.results.isEmpty {
            DisclosureGroup(presentation.selection == nil ? "사이즈별 차이 보기" : "다른 사이즈 확인", isExpanded: $showSizes) {
                sizeRows
            }
            .padding(.vertical, 7)
            .frame(minHeight: 46)
            .accessibilityIdentifier("personal-size-other-sizes")
        }
        if let links = snapshot.matches, !links.isEmpty {
            DisclosureGroup("내 옷별로 가장 가까운 사이즈", isExpanded: $showMatches) {
                matchRows(links)
            }
            .padding(.vertical, 7)
            .frame(minHeight: 46)
            .accessibilityIdentifier("personal-size-closet-matches")
        }
    }

    private var sizeRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(snapshot.sizes) { size in
                if let row = snapshot.results.first(where: { $0.id == size.id }) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.label).font(.headline)
                            if row.id == presentation.selection?.id, let badge = presentation.sizeBadge {
                                Text(badge).font(.caption.bold())
                            } else if snapshot.status == .tie && row.ranking == 1 {
                                Text("공동 1순위").font(.caption)
                            }
                        }
                        ForEach(row.metrics) { metric in
                            Text("\(metric.title) \(metric.target.cm)cm")
                                .font(.footnote)
                        }
                        Text("치수 유사도 \(row.score)점 · \(presentation.comparisonBasis) 기준")
                            .foregroundStyle(.secondary).font(.footnote)
                        Text(row.metrics.map(\.summary).joined(separator: " · "))
                            .foregroundStyle(.secondary).font(.footnote)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5)
                }
            }
        }
        .padding(.top, 8)
    }

    private func matchRows(_ links: [PersonalSizeSnapshot.Match]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(links) { match in
                if let item = snapshot.garments.first(where: { $0.id == match.id }),
                   let size = snapshot.sizes.first(where: { $0.id == match.sizeId }) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.caption)
                        Spacer()
                        Text(size.label).bold().fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            if presentation.selection != nil {
                if highlight == nil, let briefing = snapshot.briefing(focus: nil) {
                    Text(briefing).font(.footnote)
                }
                if let tradeoff = snapshot.sizeTradeoff { Text(tradeoff).font(.footnote) }
                if highlight == nil, let alternative = snapshot.fitAlternative {
                    Text(alternative).font(.footnote)
                }
            }
        }
        .padding(.vertical, 10)
    }

    private var details: some View {
        #if FITMATCH_QA
        let hint = presentation.widthHint?.0
        let hintIds = Set(hint?.itemIds ?? [])
        let hintCodes = [hint?.code, hint?.cautionCode].compactMap { $0 }
        #else
        let hintIds: Set<UUID> = []
        let hintCodes: [String] = []
        #endif
        let excludedMetrics = snapshot.excludedMetrics?.filter { !hintCodes.contains($0.code) } ?? []
        return VStack(alignment: .leading, spacing: 10) {
            if snapshot.status == .missingCore {
                #if FITMATCH_QA
                if snapshot.verifiedDenimReference != nil {
                    Text("허리·엉덩이는 둘레를 단면으로 환산했고 기장은 허리부터 밑단까지의 바깥 길이를 비교했어요. 원단과 핏에 따라 착용감은 달라질 수 있어요.")
                } else if let hint {
                    let title = PersonalSizeSnapshot.Metric.title(for: hint.code)
                    Text("\(title) · 내 옷 기준 \(hint.center.cm)cm · 상품 \(hint.target.cm)cm").bold()
                    if let caution = presentation.heldSizeCaution { Text(caution) }
                } else {
                    Text(presentation.requirement)
                }
                #else
                Text(presentation.requirement)
                #endif
            }
            if let row = presentation.selection {
                Text("치수 유사도 \(row.score)점 · 공통 실측 \(row.metrics.count)개").bold()
                if snapshot.balance != nil {
                    Text("점수는 내 옷의 중앙값과 비교한 값이에요. 사이즈는 각 옷과의 차이를 부위별 가중치로 합산해 골랐어요.")
                    SizeDifferenceList(metrics: row.metrics, basis: presentation.comparisonBasis)
                } else {
                    Text("모든 사이즈에 같은 실측 기준을 적용했어요. 점수는 치수가 가까운 정도를 나타내요.")
                }
                ForEach(row.metrics) { metric in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metric.title).bold()
                        if let measurementBasis = metric.measurementBasis {
                            Text(measurementBasis)
                        }
                        Text("\(presentation.comparisonBasis) \(metric.center.cm)cm · 상품 \(metric.target.cm)cm")
                        Text("내 옷 범위 \(metric.lo.cm)~\(metric.hi.cm)cm · 가중치 \(metric.weight.cm)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !excludedMetrics.isEmpty {
                Text("비교에서 제외한 실측").bold()
                ForEach(excludedMetrics, id: \.code) { metric in
                    Text("\(PersonalSizeSnapshot.Metric.title(for: metric.code)) · \(metric.title)")
                }
            }
            if !snapshot.garments.isEmpty {
                Divider()
                let heading = hintIds.isEmpty
                    ? (presentation.selection == nil ? "검토한 내 옷" : "비교에 사용한 내 옷")
                    : "참고 치수에 사용한 내 옷"
                Text(heading).bold()
                ForEach(hintIds.isEmpty ? snapshot.used : snapshot.garments.filter { hintIds.contains($0.id) }) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.caption)
                        Text([item.comfort?.title ?? "착용감 미선택", item.fit?.title ?? "핏 미선택"].joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(snapshot.excluded.filter { !hintIds.contains($0.id) }) { exclusion in
                    if let item = snapshot.garments.first(where: { $0.id == exclusion.id }) {
                        Text("\(item.caption) · 제외 (\(exclusion.title))")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
    }
}

extension PersonalSizeSnapshot.Garment {
    var caption: String {
        let parts = [name, size].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "내 옷" : parts.joined(separator: " ")
    }
}

extension PersonalSizeSnapshot {
    /// AI orders the evidence to explain. Only validated server matches and the
    /// signed-in user's frozen facts can fill the garment, fit and number slots.
    func briefing(focus: [String]?) -> String? {
        guard let pick = selection else { return nil }
        let metrics = focus?.compactMap { code in pick.metrics.first { $0.code == code } } ?? pick.metrics
        guard !metrics.isEmpty else { return nil }
        if focus != nil { return purchaseBriefing(for: pick, metrics: metrics) }
        let support = supporting
        let count = usedIds.count
        let majority = support.count * 2 > count && count > 1
        let fit = used.first?.fit
        var facts = [String]()
        if let fit, status == .recommended, excluded.contains(where: { $0.reason == "other_fit" }) {
            facts.append("잘 맞는 옷 중 \(fit.title)이 가장 많아 \(count)벌의 실측을 우선했어요.")
        } else if majority {
            facts.append("비교한 \(count)벌 중 \(support.count)벌이 이 사이즈와 가장 가까워요.")
        } else if decisionMethod == .wardrobe {
            facts.append("\(count)벌을 모두 비교해도 \(pick.label) 쪽이 가장 가까워요.")
        }
        // Among garments for which this size is the closest, describe the
        // model's first supported axis. Never enter a direct comparison.
        let named = used.filter { $0.name?.isEmpty == false }
        if let metric = metrics.first,
           let example = support.sorted(by: { $0.distance < $1.distance }).compactMap({ match in
               named.first { $0.id == match.id }
           }).first,
           let evidence = example.measurements.first(where: { $0.sizeId == pick.id && $0.code == metric.code }) {
            let title = metric.title
            let delta = evidence.target - evidence.owned
            let fitName = example.fit.map { "\($0.title)으로 " } ?? ""
            let prefix = example.comfort == .good ? "\(fitName)잘 맞았던 " : ""
            let subject = "\(prefix)\(example.caption)"
            if abs(delta) < 0.000001 {
                facts.insert("\(subject)처럼 \(title)\(metric.particle) \(metric.target.cm)cm예요.", at: 0)
            } else {
                let length = metric.code.contains("length") || metric.code.contains("rise") || ["outseam","inseam"].contains(metric.code)
                let word = length ? (delta > 0 ? "길어요" : "짧아요") : (delta > 0 ? "커요" : "작아요")
                facts.insert("\(subject)보다 \(title)\(metric.particle) \(abs(delta).cm)cm 더 \(word)", at: 0)
            }
        } else if let metric = metrics.first {
            if count == 1, let item = used.first, item.comfort == .good, let name = item.name, !name.isEmpty {
                if abs(metric.delta) < 0.000001 {
                    facts.append("잘 맞는다고 한 \(item.caption)처럼 \(metric.title)\(metric.particle) \(metric.target.cm)cm예요.")
                } else {
                    facts.append("잘 맞는다고 한 \(item.caption) 기준으로 " + metric.summary)
                }
            } else {
                if count > 1 && facts.isEmpty {
                    let reason = balance != nil ? "내 옷 \(count)벌의 실측 분포를 고려해 \(pick.label) 사이즈를 골랐어요."
                        : "\(count)벌의 실측을 종합하면 \(pick.label) 쪽이 가장 가까워요."
                    facts.append(reason)
                }
                facts.append("비교에 사용한 \(PersonalSizePresentation(snapshot: self).comparisonBasis) 기준으로 \(metric.differenceSentence)")
            }
        }
        return facts.joined(separator: " ")
    }

    var shoulderCaution: String? {
        guard let pick = selection,
              let shoulder = pick.metrics.first(where: { $0.code == "shoulder_width" && $0.warning })
        else { return nil }
        let gaps = used.compactMap { $0.comparableEvidence(for: shoulder, size: pick.id) }
            .map { $0.target - $0.owned }
        guard gaps.count == used.count, let low = gaps.min(), let high = gaps.max(),
              high < 0 || low > 0 else { return nil }
        let minGap = min(abs(low), abs(high)), maxGap = max(abs(low), abs(high))
        let range = minGap == maxGap ? minGap.cm : "\(minGap.cm)~\(maxGap.cm)"
        return "내 옷 \(gaps.count)벌보다 어깨너비가 \(range)cm 더 \(high < 0 ? "좁아요" : "넓어요")."
    }

    var closestWidthExample: String? {
        guard let pick = selection,
              let width = pick.metrics.first(where: { ["chest_width", "waist_width"].contains($0.code) }),
              let match = supporting.min(by: { $0.distance < $1.distance }),
              let item = used.first(where: { $0.id == match.id }), item.name?.isEmpty == false,
              let evidence = item.comparableEvidence(for: width, size: pick.id) else { return nil }
        let gap = width.target - evidence.owned
        if width.code == "chest_width", abs(gap) > 0.000001,
           let shoulder = pick.metrics.first(where: { $0.code == "shoulder_width" }),
           let other = item.comparableEvidence(for: shoulder, size: pick.id),
           abs(other.target - other.owned) > shoulder.step {
            let chest = gap > 0 ? "넓고" : "좁고"
            let direction = other.target > other.owned ? "넓어요" : "좁아요"
            return "\(item.caption)보다 가슴단면은 \(abs(gap).cm)cm \(chest) 어깨는 \(abs(other.target - other.owned).cm)cm \(direction)."
        }
        if abs(gap) < 0.000001 {
            return "\(item.caption)처럼 \(width.title)\(width.particle) \(width.target.cm)cm예요."
        }
        return "\(item.caption)보다 " + width.differenceSentence(comparedWith: evidence.owned)
    }

    private func purchaseBriefing(for pick: Result, metrics: [Metric]) -> String? {
        guard let first = metrics.first else { return nil }
        let wardrobe = used
        let count = wardrobe.count
        let support = supporting.sorted { $0.distance < $1.distance }
        let closest = support.lazy.compactMap { match in
            wardrobe.first { $0.id == match.id && $0.name?.isEmpty == false }
        }.first
        // Old decisions can omit per-garment matches. A single evaluated
        // garment still provides the same approved measurements.
        let singleRated = count == 1 && wardrobe.first?.comfort == .good ? wardrobe.first : nil
        var advice: [String] = []
        if let item = closest ?? singleRated, item.name?.isEmpty == false,
           let firstFact = item.comparableEvidence(for: first, size: pick.id) {
            let fit = item.fit.map { "\($0.title)으로 잘 맞았던 " } ?? "잘 맞는다고 한 "
            let name = (item.comfort == .good ? fit : "") + item.caption
            if abs(firstFact.target - firstFact.owned) < 0.000001 {
                advice.append("\(name)처럼 \(first.title)\(first.particle) \(firstFact.target.cm)cm예요.")
            } else {
                advice.append("\(name)보다 \(first.differenceSentence(comparedWith: firstFact.owned))")
            }
            // A second focus can reveal a meaningful tradeoff even when the
            // first dimension matches. Compare with the same garment.
            for metric in metrics.dropFirst() {
                guard let fact = item.comparableEvidence(for: metric, size: pick.id),
                      abs(fact.target - fact.owned) > metric.step else { continue }
                advice.append("같은 옷보다 \(metric.differenceSentence(comparedWith: fact.owned))")
                break
            }
        } else {
            let basis = PersonalSizePresentation(snapshot: self).comparisonBasis
            advice.append("\(basis) 기준으로 \(first.differenceSentence)")
        }
        // Describe observed agreement only when every garment used in the
        // decision has an individual nearest-size match on the approved axes.
        if count > 1, !support.isEmpty, (balance == nil || support.count * 2 > count),
           (matches ?? []).filter({ usedIds.contains($0.id) }).count == count {
            let quantity = support.count == count ? "\(count)벌 모두" : "\(count)벌 중 \(support.count)벌이"
            let source = status == .recommended ? "잘 맞는 옷" : "비교한 옷"
            advice.append("\(source) \(quantity) \(pick.label) 사이즈의 실측과 가장 가까워요.")
        }
        return advice.joined(separator: " ")
    }

    var fitAlternative: String? {
        guard let pick = selection, let matches, let preferred = used.first?.fit,
              status == .recommended else { return nil }
        let otherIDs = Set(excluded.filter { $0.reason == "other_fit" }.map(\.id))
        for match in matches where otherIDs.contains(match.id) && match.sizeId != pick.id {
            guard let item = garments.first(where: { $0.id == match.id }), item.comfort == .good,
                  let fit = item.fit, fit != preferred, item.name?.isEmpty == false,
                  let size = sizes.first(where: { $0.id == match.sizeId }) else { continue }
            return "\(fit.title)으로 잘 맞았던 \(item.caption)처럼 입고 싶다면 \(size.label) 쪽이 더 가까워요."
        }
        return nil
    }

    /// Explain the cost of sizing up only when the official next row confirms
    /// the direction, across the same evidence. The winner stays server-owned.
    var sizeTradeoff: String? {
        guard let pick = selection, let i = sizes.firstIndex(where: { $0.id == pick.id }),
              sizes.indices.contains(i + 1),
              let next = results.first(where: { $0.id == sizes[i + 1].id }),
              let chest = pick.metrics.first(where: { $0.code == "chest_width" || $0.code == "chest_circumference" }),
              let shoulder = pick.metrics.first(where: { $0.code == "shoulder_width" }), shoulder.delta >= 0,
              let length = pick.metrics.first(where: { $0.code == "back_length" }), length.delta < 0
        else { return nil }
        func gain(_ metric: Metric) -> Double? {
            next.metrics.first { $0.code == metric.code && $0.basis == metric.basis }.map { $0.target - metric.target }
        }
        guard let width = gain(chest), width > 0, let wider = gain(shoulder), let longer = gain(length),
              longer > 0, wider > longer, length.delta + longer <= 0 else { return nil }
        let other = (matches ?? []).first { $0.sizeId == next.id && usedIds.contains($0.id) }
        let alternative = used.first { item in
            item.id == other?.id && item.name?.isEmpty == false &&
            item.measurements.contains { $0.sizeId == next.id && $0.code == chest.code && $0.owned == $0.target }
        }
        let lead = alternative.map { "한 사이즈 올리면 \($0.caption)만큼 품이 넓어져요. 다만" } ?? "한 사이즈 올리면"
        return "\(lead) 어깨가 \(wider.cm)cm 넓어지는 데 비해 뒷기장은 \(longer.cm)cm만 길어져요."
    }
}

private extension PersonalSizeSnapshot.Exclusion {
    var title: String {
        switch reason {
        case "small": "작아요"
        case "large": "커요"
        case "missing_core": "핵심 실측 부족"
        case "outlier": "다른 옷과 실측 차이가 큼"
        case "unrated": "착용감 미선택"
        case "other_subtype": "세부 유형이 다름"
        case "other_fit": "다른 착용 핏"
        case "fit_unset": "착용 핏 미선택"
        default: "비교 근거 부족"
        }
    }
}

private extension PersonalSizeSnapshot.ExcludedMetric {
    var title: String {
        switch reason {
        case "not_shared_by_all": "일부 옷이나 사이즈에 같은 기준의 실측 없음"
        case "inconsistent_target": "대상 상품 치수가 일치하지 않음"
        default: "비교에 사용되지 않음"
        }
    }
}

extension Double {
    var cm: String { formatted(.number.precision(.fractionLength(0...2))) }
}

extension PersonalSizeSnapshot.Garment {
    func comparableEvidence(for metric: PersonalSizeSnapshot.Metric, size: UUID) -> PersonalSizeSnapshot.Evidence? {
        measurements.first {
            $0.sizeId == size && $0.code == metric.code && $0.basis == metric.basis && $0.unit == "cm" &&
            $0.target == metric.target && $0.owned > 0 && ($0.mode == "CANONICAL" || $0.mode == "SOURCE_NATIVE_OVERRIDE")
        }
    }
}

extension PersonalSizeSnapshot.Metric {
    var title: String { Self.title(for: code) }

    static func title(for code: String) -> String {
        switch code {
        case "chest_width": "가슴단면"
        case "chest_circumference": "가슴둘레"
        case "back_length": "뒷기장"
        case "front_length_shoulder_to_hem": "앞기장"
        case "total_length","source_total_length": "총장"
        case "sleeve_center_back_length": "등 중심부터 소매 끝"
        case "sleeve_length": "소매길이"
        case "shoulder_width": "어깨너비"
        case "waist_width": "허리단면"
        case "waist_circumference": "허리둘레"
        case "hip_width": "엉덩이단면"
        case "hip_circumference": "엉덩이둘레"
        case "inseam": "안쪽 다리길이"
        case "outseam": "바지 바깥길이"
        case "hem_width": "밑단단면"
        case "hem_circumference": "밑단둘레"
        case "thigh_width": "허벅지단면"
        case "thigh_circumference": "허벅지둘레"
        case "front_rise","source_rise_length": "밑위"
        case "back_width": "등너비"
        case "upper_arm_width": "팔 단면"
        default: "실측 항목"
        }
    }

    var measurementBasis: String? {
        switch basis {
        case "chest_pit_to_pit": "겨드랑이 사이 단면"
        case "shoulder_seam_to_seam": "양쪽 어깨 봉제선 사이"
        case "back_neck_to_hem": "뒷목부터 밑단까지"
        case "sleeve_center_back_to_cuff": "등 중심부터 소맷단까지"
        default: nil
        }
    }
    var particle: String {
        Self.particle(for: title)
    }

    private static func particle(for title: String) -> String {
        guard let last = title.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return "" }
        return (last.value - 0xAC00) % 28 == 0 ? "가" : "이"
    }
    private var direction: String {
        Self.direction(code: code, delta: delta)
    }

    var summary: String {
        if abs(delta) < 0.000001 { return title + " 같음" }
        return "\(title) \(abs(delta).cm)cm \(direction)"
    }

    var differenceSentence: String {
        Self.differenceSentence(code: code, delta: delta)
    }

    fileprivate func differenceSentence(comparedWith owned: Double) -> String {
        Self.differenceSentence(code: code, delta: target - owned)
    }

    private static func direction(code: String, delta: Double) -> String {
        let length = code.contains("length") || code == "outseam" || code == "inseam" || code.contains("rise")
        return length ? (delta > 0 ? "길어요" : "짧아요") : (delta > 0 ? "커요" : "작아요")
    }

    fileprivate var differenceValue: String { Self.differenceValue(code: code, delta: delta) }

    static func differenceSentence(code: String, delta: Double) -> String {
        let title = title(for: code)
        return "\(title)\(particle(for: title)) \(differenceValue(code: code, delta: delta))."
    }

    private static func differenceValue(code: String, delta: Double) -> String {
        let magnitude = abs(delta)
        if magnitude < 0.000001 { return "같아요" }
        let amount = magnitude < 0.005 ? "0.01cm 미만으로" : "\(magnitude.cm)cm"
        return "\(amount) 더 \(direction(code: code, delta: delta))"
    }
}

struct PersonalSizeHistoryView: View {
    let owner: UUID
    @EnvironmentObject private var auth: FitMatchAuthSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var records: [PersonalSizeSnapshot] = []
    @State private var failed = false
    @State private var loading = true
    @State private var hasNext = true
    @State private var page = 0
    @State private var pendingHideID: UUID?
    @State private var hiding = false
    @State private var hideFailed = false

    var body: some View {
        NavigationStack {
            List {
                if auth.authenticatedUserID == owner {
                    ForEach(records) { record in
                        NavigationLink {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 16) {
                                    Text(record.productName).font(.title3.bold())
                                    #if DEBUG && FITMATCH_QA
                                    #if targetEnvironment(simulator)
                                    if isPreviewFixture, record.selection == nil,
                                       let plan = FitMatchSizeAdvice.plan(record, owner: owner) {
                                        ShoppingDecisionTestHost(plan)
                                    } else {
                                        PersonalSizeCard(snapshot: record, isHistory: !isPreviewFixture)
                                    }
                                    #else
                                    PersonalSizeCard(snapshot: record, isHistory: !isPreviewFixture)
                                    #endif
                                    #else
                                    PersonalSizeCard(snapshot: record, isHistory: true)
                                    #endif
                                    FitMatchPurchaseFeedback(snapshot: record)
                                        .id(record.requestId)
                                }.padding()
                            }
                            .navigationTitle("추천 당시의 결과")
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(record.productName).font(.headline)
                                Text(PersonalSizePresentation(snapshot: record).title)
                                    .font(.subheadline)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                pendingHideID = record.id
                            } label: {
                                Label("삭제", systemImage: "trash")
                            }
                            .tint(.red)
                            .disabled(loading || hiding)
                        }
                        .accessibilityAction(named: "삭제") {
                            if !loading && !hiding { pendingHideID = record.id }
                        }
                    }
                    if loading || hiding { ProgressView() }
                    else if failed { Button("추천 기록 다시 불러오기") { page += 1 } }
                    else if hasNext { Button("더 보기") { page += 1 } }
                    else if records.isEmpty { Text("저장된 사이즈 추천이 없어요.") }
                }
            }
            .navigationTitle("개인화 추천 기록")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
            .alert("추천 기록을 삭제할까요?", isPresented: Binding(
                get: { pendingHideID != nil },
                set: { if !$0 { pendingHideID = nil } }
            )) {
                Button("취소", role: .cancel) { pendingHideID = nil }
                Button("삭제", role: .destructive) {
                    guard let id = pendingHideID else { return }
                    pendingHideID = nil
                    hideRecord(id)
                }
            } message: {
                Text("기록과 홈의 최근 비교에서 사라져요.")
            }
            .alert("추천 기록을 삭제하지 못했어요", isPresented: $hideFailed) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("연결 상태를 확인하고 다시 시도해 주세요.")
            }
            .task(id: page) {
                guard auth.authenticatedUserID == owner else { return }
                #if FITMATCH_QA
                let generation = FitMatchAIDiagnostics.shared.generation
                #endif
                @MainActor func isCurrent() -> Bool {
                    guard !Task.isCancelled, auth.authenticatedUserID == owner else { return false }
                    #if FITMATCH_QA
                    return FitMatchAIDiagnostics.shared.generation == generation
                    #else
                    return true
                    #endif
                }
                loading = true
                defer { if isCurrent() { loading = false } }
                do {
                    let batch = try await Self.loadPage(owner: owner, offset: records.count)
                    guard isCurrent() else { return }
                    let ids = Set(records.map(\.id))
                    records += batch.filter { !ids.contains($0.id) }
                    hasNext = batch.count == 10
                    failed = false
                } catch {
                    if isCurrent() { failed = true }
                }
            }
        }
        .onChange(of: auth.authenticatedUserID) { records = []; dismiss() }
    }

    private func hideRecord(_ id: UUID) {
        guard !loading, !hiding, auth.authenticatedUserID == owner else { return }
        hiding = true
        Task { @MainActor in
            defer { hiding = false }
            do {
                try await PersonalSizeService.hideHistory(owner: owner, requestID: id)
                guard auth.authenticatedUserID == owner else { return }
                records.removeAll { $0.id == id }
                NotificationCenter.default.post(
                    name: PersonalSizeService.historyHiddenNotification,
                    object: owner,
                    userInfo: ["requestID": id]
                )
            } catch {
                if auth.authenticatedUserID == owner { hideFailed = true }
            }
        }
    }

    #if DEBUG && FITMATCH_QA
    private var isPreviewFixture: Bool {
        let process = ProcessInfo.processInfo
        return process.arguments.contains("-fitmatchUITesting") && process.arguments.contains("-qaPurchasePreview")
            && process.environment["FITMATCH_UI_TEST_PERSONAL_SIZE_HISTORY"] != nil
    }
    #endif

    static func loadPage(owner: UUID, offset: Int) async throws -> [PersonalSizeSnapshot] {
        #if DEBUG
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-fitmatchUITesting") {
            #if FITMATCH_QA
            if let fixture = process.environment["FITMATCH_UI_TEST_PERSONAL_SIZE_HISTORY"] {
                guard offset == 0 else { return [] }
                let payload = fixture.replacingOccurrences(of: "UI_TEST_OWNER", with: owner.uuidString)
                let page = try PersonalSizeService.decode([PersonalSizeSnapshot].self, data: Data(payload.utf8))
                for record in page { try record.validate(owner: owner) }
                return page
            }
            #endif
            return []
        }
        #endif
        return try await PersonalSizeService.history(owner: owner, offset: offset)
    }

}
