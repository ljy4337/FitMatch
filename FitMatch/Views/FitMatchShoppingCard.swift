#if FITMATCH_QA
import SwiftUI

/// Live advice only. Saved decisions continue to show the original receipt.
struct FitMatchShoppingCard: View {
    let decision: FitMatchShoppingDecision
    let stock: FitMatchDiscovery.Stock
    let alternative: String?
    let image: (UUID) -> String?
    let add: () -> Void
    let answer: (UUID) -> Void
    @State private var details = false

    var body: some View {
        FitMatchCard(shadowRadius: 0) {
            VStack(alignment: .leading, spacing: 12) {
                switch decision.action {
                case .ask(let question):
                    heading(question.title)
                    Text(question.note)
                    VStack(spacing: 0) {
                        ForEach(question.answers) { option in
                            Divider()
                            Button {
                                answer(option.id)
                            } label: {
                                HStack(spacing: 12) {
                                    if let id = option.itemID, let url = image(id) {
                                        ProductThumbnailView(imageURLString: url, width: 40, height: 48, cornerRadius: 9)
                                            .accessibilityHidden(true)
                                    }
                                    Text(option.title).font(.body.weight(.semibold))
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right").font(.footnote.bold())
                                        .foregroundStyle(.secondary).accessibilityHidden(true)
                                }
                                .frame(minHeight: 48).padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("이 선택으로 사이즈 한 가지를 확인해요")
                            .accessibilityIdentifier("shopping-size-answer-\(option.id)")
                        }
                    }
                case .suggest(let pick):
                    suggestion(pick)
                case .recover(let title, let message):
                    heading(title)
                    Text(message)
                    if decision.plan.allowsRegistration {
                        PrimaryButton(title: "내 옷 실측 입력하기", systemImage: "ruler", action: add)
                            .accessibilityIdentifier("personal-size-next-action")
                    }
                }
            }
            .font(.subheadline)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(.primary)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("personal-size-decision")
    }

    @ViewBuilder
    private func suggestion(_ pick: FitMatchSizeAdvice.Pick) -> some View {
        let label = pick.size.label
        let isFar = pick.warning != nil || decision.plan.snapshot.status == .largeDifference
        if stock == .soldOut || isFar {
            heading("실측으로 보면 \(label) 사이즈예요")
        } else if pick.caveat != nil {
            heading("\(label) 사이즈로 예상해요")
        } else {
            heading("\(label) 사이즈를 추천해요")
        }
        if stock == .soldOut {
            Label("\(label) 사이즈는 현재 품절이에요.", systemImage: "exclamationmark.circle")
                .fontWeight(.semibold).accessibilityIdentifier("personal-size-stock")
            if let alternative { Text(alternative) }
        }
        Text(pick.answer)
        if let risk = pick.warning {
            let message = pick.selectedAxis?.code == risk.code
                ? "\(risk.title) 차이가 커요. 구매 전에 확인해 주세요."
                : "\(risk.difference) 구매 전에 확인해 주세요."
            Label(message, systemImage: "exclamationmark.triangle")
                .fontWeight(.medium).accessibilityIdentifier("personal-size-held-caution")
        }
        if let caution = pick.caveat {
            Text(caution).foregroundStyle(.secondary)
        } else if pick.items.allSatisfy({ $0.comfort == nil }) {
            Text("착용감 기록이 없어 실측으로 예상했어요.").foregroundStyle(.secondary)
        }
        if !pick.axes.isEmpty {
            Divider()
            DisclosureGroup("추천 근거 자세히 보기", isExpanded: $details) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(pick.items) { item in
                        Text([item.caption, item.fit?.title, item.comfort?.title].compactMap { $0 }.joined(separator: " · "))
                    }
                    let basis = pick.items.count > 1 ? "내 옷 중간값" : "내 옷"
                    ForEach(pick.axes) { axis in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(axis.title).bold()
                            Text("\(basis) \(axis.owned.cm)cm · 상품 \(axis.target.cm)cm")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }.padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            .accessibilityIdentifier("personal-size-evidence")
        }
        if !decision.plan.snapshot.results.isEmpty && !decision.plan.usedFeedback {
            PersonalSizeCard(snapshot: decision.plan.snapshot, comparisonsOnly: true)
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Available only in the existing in-memory UI test launch. No requests, saves or purchases.
struct ShoppingDecisionTestHost: View {
    @State private var decision: FitMatchShoppingDecision

    init(_ plan: FitMatchSizeAdvice.Plan) {
        _decision = State(initialValue: FitMatchShoppingDecision(plan: plan))
    }

    var body: some View {
        FitMatchShoppingCard(decision: decision, stock: .unknown, alternative: nil,
            image: { _ in nil }, add: {}) { choice in
            let snapshot = decision.plan.snapshot
            decision.answer(choice, for: snapshot)
        }
    }
}
#endif
#endif
