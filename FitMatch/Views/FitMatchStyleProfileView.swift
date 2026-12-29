import SwiftUI
import SwiftData

struct StyleBriefingCard: View {
    var body: some View {
        NavigationLink {
            StyleProfileView(group: nil)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "chart.bar.xaxis")
                    .frame(width: 38, height: 38)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("옷장 분석").font(.headline)
                    Text("사이즈 비교에 활용할 옷을 확인해요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("qa.style.home")
    }
}

private struct BrandSizeSummary: View {
    let items: [UserFit]

    var body: some View {
        let groups = Self.counts(items)
        if !groups.isEmpty {
            Section("브랜드별 잘 맞는 사이즈") {
                ForEach(groups.keys.sorted(), id: \.self) { key in
                    if let sizes = groups[key] {
                        let description = sizes.keys.sorted().map { "\($0) \(sizes[$0] ?? 0)벌" }.joined(separator: " · ")
                        LabeledContent(key, value: description)
                    }
                }
            }
        }
    }

    static func counts(_ items: [UserFit]) -> [String: [String: Int]] {
        var groups: [String: [String: Int]] = [:]
        for item in items {
            let brand = item.brandName.trimmingCharacters(in: .whitespacesAndNewlines)
            let size = item.sizeName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let group = item.comparisonGroup, !brand.isEmpty, !size.isEmpty else { continue }
            groups[brand + " · " + group.displayName, default: [:]][size, default: 0] += 1
        }
        return groups
    }
}

struct StyleProfileView: View {
    let group: FitMatchComparisonGroup?
    @EnvironmentObject private var session: FitMatchAuthSessionStore
    @EnvironmentObject private var model: FitMatchDiscoveryModel
    @Query private var closet: [UserFit]
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var records: [RecommendationHistory]
    @State private var edit = false

    var body: some View {
        let active = closet.filter { $0.isActiveClosetItem && (group == nil || $0.comparisonGroup == group) }
        let insight = model.sharedInput(owner: session.authenticatedUserID, closet: closet, history: records).snapshot
        let good = active.filter { $0.wearFeedback.comfort == .good }
        let fits = Dictionary(grouping: good.compactMap { $0.wearFeedback.fit }, by: { $0 })
        let rated = active.filter { $0.wearFeedback.comfort != nil }.count
        List {
            if !active.isEmpty {
                Section {
                    ForEach(FitMatchComparisonGroup.allCases, id: \.self) { group in
                        let inGroup = active.filter { $0.comparisonGroup == group }
                        let ratedGood = inGroup.filter { $0.wearFeedback.comfort == .good }
                        if !inGroup.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                LabeledContent(group.displayName, value: "\(inGroup.count)벌")
                                    .font(.subheadline.weight(.semibold))
                                if ratedGood.isEmpty {
                                    Text("잘 맞는다고 기록한 옷이 아직 없어요.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                ForEach(ratedGood) { item in
                                    NavigationLink { ClosetItemDetailView(item: item) } label: {
                                        evidenceRow(item)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if active.allSatisfy({ $0.comparisonGroup == nil }) {
                        Text("비교 그룹이 등록된 옷이 없어요.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("잘 맞는 옷과 등록 실측")
                } footer: {
                    Text("실측은 옷장에 저장된 값이에요. 새 옷과 비교할 때는 측정 기준이 맞는 항목을 사용해요.")
                }
            }
            Section {
                if !active.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        LabeledContent("착용감 평가", value: "\(rated)/\(active.count)벌")
                            .font(.headline)
                            .monospacedDigit()
                        ProgressView(value: Double(rated), total: Double(active.count))
                            .tint(.primary)
                        Label("잘 맞아요 \(good.count)벌", systemImage: "checkmark.circle")
                            .font(.subheadline)
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("착용감 평가 \(rated)/\(active.count)벌 · 잘 맞아요 \(good.count)벌")
                    .accessibilityIdentifier("qa.style.count")
                    Button { edit = true } label: {
                        HStack {
                            Label(rated < active.count ? "착용감 기록하기" : "착용감·핏 수정", systemImage: "pencil")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("qa.style.edit")
                } else {
                    Text("아직 등록한 옷이 없어요.").accessibilityIdentifier("qa.style.count")
                }
            } header: {
                Text((group?.displayName ?? "전체 옷장") + " · \(active.count)벌")
            }
            #if FITMATCH_QA
            if let owner = session.authenticatedUserID {
                StyleConsentSection(owner: owner, input: insight.aggregate, analysis: model.shadow)
                    .modifier(StyleAnalysisTask(owner: owner, input: insight.aggregate, analysis: model.shadow))
            }
            #endif
            if group == nil, !insight.categories.isEmpty {
                Section("보유 의류") {
                    ForEach(insight.categories.keys.sorted { $0.rawValue < $1.rawValue }) { key in
                        LabeledContent(key.rawValue, value: "\(insight.categories[key] ?? 0)벌")
                    }
                    if let type = insight.longTypes.sorted(by: {
                        $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
                    }).first, let label = FitMatchDiscovery.ShoppingTraits.typeLabels[type.key] {
                        LabeledContent("보유한 \(label)", value: "\(type.value)벌")
                    }
                }
            }
            BrandSizeSummary(items: good)
            if !fits.isEmpty {
                Section("잘 맞는 옷의 실제 착용 핏") {
                    ForEach(FitMatchWearFit.allCases, id: \.rawValue) { fit in
                        if let values = fits[fit] { LabeledContent(fit.title, value: "\(values.count)벌") }
                    }
                }
            }
            Section("최근 관심사 · 전체") {
                Text(insight.fact ?? "최근 살펴본 옷이 없어요.")
                if insight.views > 0 { Text("살펴본 상품 \(insight.views)개 · 방문 \(insight.visits)회") }
            }
        }
        .listSectionSpacing(16)
        .contentMargins(.bottom, 112, for: .scrollContent)
        .navigationTitle("옷장 분석").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(isPresented: $edit) { FitMatchClosetWearFeedbackSheet(items: rated < active.count ? active.filter { $0.wearFeedback.comfort == nil } : active) }
    }

    private func evidenceRow(_ item: UserFit) -> some View {
        let source = MeasurementResolver.sourceDisplayRows(records: item.measurementRecords)
        let snapshot = MeasurementResolver.snapshot(measurements: item.measurements, records: item.measurementRecords)
        let registered = source.isEmpty
            ? MeasurementKind.allCases.compactMap { kind in
                snapshot.value(for: kind).map { snapshot.title(for: kind) + " " + $0.cmText }
            }
            : source.map { $0.title + " " + $0.valueText }
        return HStack(spacing: 10) {
            ProductThumbnailView(imageURLString: item.imageURLStringForDisplay,
                                 category: item.category, width: 38, height: 47, cornerRadius: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.productName).font(.subheadline.weight(.semibold))
                Text(item.sizeName.fitMatchKoreanSizeDisplayName)
                    .font(.footnote).foregroundStyle(.secondary)
                Text(registered.isEmpty ? "등록한 실측이 없어요." : registered.prefix(2).joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

#if FITMATCH_QA
struct StyleAnalysisTask: ViewModifier {
    let owner: UUID
    let input: ShoppingAggregate
    let analysis: ShoppingShadow
    @Environment(\.scenePhase) private var phase
    private struct Key: Equatable {
        let owner: UUID
        let input: ShoppingAggregate
    }

    func body(content: Content) -> some View {
        content
            .task(id: Key(owner: owner, input: input)) {
                if phase == .active { await analysis.update(.status, owner: owner, input: input) }
            }
            .onChange(of: phase) { _, phase in
                if phase == .active {
                    Task { await analysis.update(.status, owner: owner, input: input, force: true) }
                }
            }
    }
}

private struct StyleConsentSection: View {
    let owner: UUID
    let input: ShoppingAggregate
    @ObservedObject var analysis: ShoppingShadow
    @State private var confirming = false

    var body: some View {
        Section("FitMatch AI · 전체 옷장") {
            if let answer = analysis.answer(owner: owner, input: input, now: .now) {
                Text(answer.explanation)
            }
            Text(analysis.status(owner, input: input)).font(.subheadline).foregroundStyle(.primary.opacity(0.75))
            if analysis.pending(owner) || analysis.enabled(owner) || analysis.unavailable(owner) {
                Button(analysis.pending(owner) ? "동의 철회 다시 시도" : "AI 취향 분석 끄고 동의 철회", role: .destructive) {
                    Task { await analysis.update(.revoke, owner: owner, input: input) }
                }.accessibilityIdentifier("qa.intent.revoke")
                if analysis.unavailable(owner) && !analysis.pending(owner) {
                    Button("동의 상태 다시 확인") {
                        Task { await analysis.update(.status, owner: owner, input: input, force: true) }
                    }
                }
            } else {
                Button { confirming = true } label: {
                    Label("AI 취향 분석 켜기", systemImage: "sparkles")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("qa.intent.enable")
                .alert("AI 취향 분석에 동의하시겠어요?", isPresented: $confirming) {
                    Button("취소", role: .cancel) {}
                    Button("동의하고 켜기") {
                        Task { await analysis.update(.grant, owner: owner, input: input) }
                    }
                } message: {
                    Text("30일간 쇼핑 추천을 위해 보유 옷 유형별 수량 구간, 최근 14일간 본·비교한·관심 표시한 상품의 유형별 개수(최대 8), 잘 맞는 옷의 대표 핏과 수량 구간을 OpenAI에 보내요. 계정 정보와 실측은 보내지 않아요. 분석은 24시간에 최대 한 번이며 여기서 언제든 철회할 수 있어요. 동의하지 않아도 기본 추천을 받을 수 있어요.")
                }
            }
        }
        .disabled(analysis.busy(owner))
    }
}

#endif

struct ShoppingIntentCard: View {
    let insight: ShoppingInsight
    let analysis: ShoppingAggregate.Answer?
    let feed: FitMatchDiscovery.Feed
    let choose: (ShoppingTarget?, ShoppingFeedback.Action) -> Void
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let feedback = insight.feedback {
                Label(feedback.target.title, systemImage: "checkmark.circle.fill")
                    .font(.headline).accessibilityIdentifier("qa.intent.chosen")
                if !(feed.recent + feed.taste).contains(where: { feedback.target.matches(.from($0.item)) }) {
                    Text("현재 목록에 일치하는 상품이 없어 기존 순서로 보여드려요.")
                }
                Text("이 기기에서 \(feedback.expiresAt.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "ko_KR"))))까지 반영해요.")
                    .font(.footnote).foregroundStyle(.secondary)
                IntentActions {
                    Button("찾는 옷 변경", action: open)
                    Button("관심사 초기화") { choose(nil, .choose) }.accessibilityIdentifier("qa.intent.clear")
                }
            } else if let analysis {
                Label("FitMatch AI", systemImage: "sparkles").font(.headline)
                Text(analysis.explanation).lineSpacing(3)
                picker
            } else if let topic = insight.question {
                Text("요즘 \(topic.objectName) 찾으세요?").font(.headline)
                IntentActions {
                    Button("맞아요") { choose(topic, .confirm) }
                    Button("다른 옷 찾기", action: open)
                }
            } else {
                if let fact = insight.fact { Text(fact) }
                picker
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .padding(.vertical, insight.feedback == nil && analysis == nil && insight.question == nil && insight.fact == nil ? 3 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var picker: some View {
        Button(action: open) {
            HStack {
                Label("찾는 옷 선택", systemImage: "slider.horizontal.3")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("qa.intent.pick")
    }
}

private struct IntentActions<Actions: View>: View {
    @ViewBuilder let actions: Actions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { actions }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { actions }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(InterestActionStyle())
    }

    private struct InterestActionStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(.tertiarySystemFill), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.55 : 1)
        }
    }
}

struct ShoppingIntentPicker: View {
    @Environment(\.dismiss) private var dismiss
    let choose: (ShoppingTarget) -> Void
    var body: some View {
        List {
            ForEach([ClothingCategory.top, .bottom, .outer]) { category in
                NavigationLink(category.rawValue) {
                    List {
                        Button(category.rawValue + " 전체") { choose(.init(category: category, type: nil)) }
                        ForEach(ShoppingPolicy.types[category] ?? [], id: \.self) { code in
                            let target = ShoppingTarget(category: category, type: code)
                            Button(target.title) { choose(target) }.accessibilityIdentifier("qa.intent." + code)
                        }
                    }.navigationTitle(category.rawValue)
                }
            }
        }
        .navigationTitle("찾는 옷 선택").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } } }
    }
}
