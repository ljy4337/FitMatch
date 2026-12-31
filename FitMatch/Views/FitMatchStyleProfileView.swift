import SwiftUI
import SwiftData

struct StyleBriefingCard: View {
    @Query private var closet: [UserFit]

    var body: some View {
        let sections = FitMatchClosetGuide.sections(in: closet)
        let useful = sections.lazy.map { FitMatchClosetGuide.finding(in: $0) }
            .first { !$0.readings.isEmpty }
        NavigationLink {
            StyleProfileView(group: nil)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("옷장 분석").font(.headline)
                    Text(useful?.title ?? "잘 맞는 옷의 치수를 모아 보세요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("qa.style.home")
    }
}

struct StyleProfileView: View {
    let group: FitMatchComparisonGroup?
    @EnvironmentObject private var session: FitMatchAuthSessionStore
    @EnvironmentObject private var model: FitMatchDiscoveryModel
    @EnvironmentObject private var tabBarVisibilityController: TabBarVisibilityController
    @Environment(\.startFitMatchComparison) private var startComparison
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var closet: [UserFit]
    #if FITMATCH_QA
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var records: [RecommendationHistory]
    #endif
    @ObservedObject private var sizeGuide = FitMatchRecentSizeGuide.shared
    @State private var selectedKind: FitMatchClosetGuide.Kind?
    @State private var edit = false
    @State private var comparison: ComparisonRoute?

    private struct ComparisonRoute: Identifiable {
        let id = UUID()
        let url: String?
    }

    var body: some View {
        let active = closet.filter(\.isActiveClosetItem)
        let sections = FitMatchClosetGuide.sections(in: active, group: group)
        let selection = sections.first { $0.kind == selectedKind } ?? sections.first
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let selection {
                    if sections.count > 1 {
                        kindPicker(sections, selected: selection.kind)
                    }
                    findingSection(selection, closet: active)
                } else {
                    empty
                }
                #if FITMATCH_QA
                if let owner = session.authenticatedUserID {
                    let input = model.sharedInput(owner: owner, closet: closet, history: records).snapshot.aggregate
                    Divider().padding(.top, 4)
                    StyleConsentSection(owner: owner, input: input, analysis: model.shadow)
                        .modifier(StyleAnalysisTask(owner: owner, input: input, analysis: model.shadow))
                }
                #endif
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color(.systemBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selection != nil { comparisonFooter }
        }
        .navigationTitle("옷장 분석")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            tabBarVisibilityController.hide(reason: .navigationDetail, source: "closet guide")
        }
        .onDisappear {
            tabBarVisibilityController.release(reason: .navigationDetail, source: "closet guide")
        }
        .sheet(isPresented: $edit) {
            if let selection {
                let pending = selection.items.filter { $0.wearFeedback.comfort == nil }
                FitMatchClosetWearFeedbackSheet(items: pending.isEmpty ? selection.items : pending)
            }
        }
        .sheet(item: $comparison) { route in
            NavigationStack {
                CompareFlowSheet(initialURL: route.url)
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func kindPicker(_ sections: [FitMatchClosetGuide.Section],
                            selected: FitMatchClosetGuide.Kind) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(sections) { section in
                    let isSelected = section.kind == selected
                    Button {
                        selectedKind = section.kind
                    } label: {
                        HStack(spacing: 5) {
                            Text(section.kind.title).font(.subheadline.weight(.semibold))
                            Text("\(section.items.count)").font(.footnote).monospacedDigit()
                        }
                        .foregroundStyle(isSelected ? Color(.systemBackground) : .primary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                        .background {
                            Capsule().fill(isSelected ? Color.primary : Color(.secondarySystemBackground))
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(section.kind.title) \(section.items.count)벌")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("qa.closetGuide.kind.\(section.kind.type ?? section.kind.group?.rawValue ?? "unclassified")")
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func findingSection(_ selection: FitMatchClosetGuide.Section, closet: [UserFit]) -> some View {
        let finding = FitMatchClosetGuide.finding(in: selection)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .leading),
                            count: typeSize.isAccessibilitySize ? 1 : 2)
        return Group {
            VStack(alignment: .leading, spacing: 7) {
                Text(finding.title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("qa.style.count")
                Text(finding.explanation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)

            if !finding.readings.isEmpty {
                measurementRange(finding.readings)
            }

            if !finding.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle("잘 맞는다고 한 옷 \(finding.evidence.count)벌")
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(finding.evidence) { item in
                            NavigationLink {
                                ClosetItemDetailView(item: item)
                            } label: {
                                garment(item, compact: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("qa.closetGuide.evidence")
                        }
                    }
                }
            }

            if let item = recentItem(for: selection.kind, closet: closet) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle("최근 본 \(selection.kind.title)")
                    recentProduct(item, closet: closet)
                }
            }

            if !finding.otherItems.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    if !finding.evidence.isEmpty { sectionTitle("다른 \(selection.kind.title)") }
                    ForEach(finding.otherItems) { item in
                        NavigationLink {
                            ClosetItemDetailView(item: item)
                        } label: {
                            garment(item, compact: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button {
                edit = true
            } label: {
                Label(selection.items.contains(where: { $0.wearFeedback.comfort == nil })
                      ? "착용감 기록하기" : "착용감·핏 수정", systemImage: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("qa.style.edit")
        }
    }

    private func measurementRange(_ readings: [FitMatchClosetGuide.Reading]) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 9))
            : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(readings) { reading in
                let row = typeSize.isAccessibilitySize
                    ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                    : AnyLayout(VStackLayout(spacing: 4))
                row {
                    Text(reading.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .center)
                    Text(reading.centimeters)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .trailing : .center)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityHint(reading.code.comparisonDefinition ?? "")
                if !typeSize.isAccessibilitySize, reading.id != readings.last?.id {
                    Rectangle()
                        .fill(Color(.separator))
                        .frame(width: 1, height: 34)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("qa.closetGuide.measurements")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private func garment(_ item: UserFit, compact: Bool) -> some View {
        HStack(spacing: 8) {
            ProductThumbnailView(imageURLString: item.imageURLStringForDisplay, category: item.category,
                                 width: 46, height: 56, cornerRadius: 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if compact {
                    Text(item.brandName.isEmpty ? item.productName : item.brandName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.sizeName).font(.subheadline.weight(.semibold))
                } else {
                    Text(item.productName).font(.subheadline.weight(.semibold))
                    Text([FitMatchClosetGuide.label(item), item.wearFeedback.comfort?.title ?? "착용감 미기록"]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.productName), \(FitMatchClosetGuide.label(item)), \(item.wearFeedback.comfort?.title ?? "착용감 미기록")")
    }

    private func recentItem(for kind: FitMatchClosetGuide.Kind, closet: [UserFit]) -> FitMatchDiscovery.Item? {
        let owned = Set(closet.compactMap { item -> String? in
            guard let source = item.sourceProduct?.sourceURLString,
                  let url = URL(string: source), let shop = FitMatchDiscovery.Shop.retailer(for: url)
            else { return nil }
            return shop.familyID(of: url)
        })
        return model.recent(owner: session.authenticatedUserID).first { kind.matches($0) && !owned.contains($0.familyID) }
    }

    private func recentProduct(_ item: FitMatchDiscovery.Item, closet: [UserFit]) -> some View {
        let note = sizeGuide.note(for: item, owner: session.authenticatedUserID, closet: closet)
        return Button {
            openComparison(item.url.absoluteString)
        } label: {
            HStack(spacing: 12) {
                ProductThumbnailView(imageURLString: item.imageURL, category: item.category,
                                     width: 60, height: 70, cornerRadius: 11)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.shop.title).font(.caption).foregroundStyle(.secondary)
                    Text(item.name).font(.subheadline.weight(.semibold))
                    Text(note?.summary ?? "내 옷과 사이즈 비교")
                        .font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("qa.closetGuide.recent")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("등록된 옷이 없어요")
                .font(.title2.bold())
                .accessibilityIdentifier("qa.style.count")
            Text("잘 맞는 옷을 등록하면 새 옷을 고를 때 치수를 참고할 수 있어요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            NavigationLink { AddClosetItemView() } label: {
                Label("내 옷장에 추가", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private var comparisonFooter: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                openComparison(nil)
            } label: {
                Label("새 상품 사이즈 찾기", systemImage: "ruler")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 508, minHeight: 50)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                    .foregroundStyle(Color(.systemBackground))
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 16))
                    .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("qa.closetGuide.findSize")
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    private func openComparison(_ url: String?) {
        if let startComparison {
            startComparison(url)
        } else {
            comparison = .init(url: url)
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
                if FitMatchClosetGuide.isEnabled && phase == .active { await analysis.update(.status, owner: owner, input: input) }
            }
            .onChange(of: phase) { _, phase in
                if FitMatchClosetGuide.isEnabled && phase == .active {
                    Task { await analysis.update(.status, owner: owner, input: input, force: true) }
                }
            }
    }
}

struct StyleConsentSection: View {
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
            } else if FitMatchClosetGuide.isEnabled {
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
    let clear: () -> Void
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let feedback = insight.feedback {
                Label(feedback.target.title, systemImage: "checkmark.circle.fill")
                    .font(.headline).accessibilityIdentifier("qa.intent.chosen")
                if !feedback.target.hasMatch(in: feed) {
                    Text("현재 목록에 일치하는 상품이 없어 기존 순서로 보여드려요.")
                }
                Text("이 기기에서 \(feedback.expiresAt.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "ko_KR"))))까지 반영해요.")
                    .font(.footnote).foregroundStyle(.secondary)
                IntentActions {
                    Button("찾는 옷 변경", action: open)
                    Button("관심사 초기화", action: clear).accessibilityIdentifier("qa.intent.clear")
                }
            } else if let analysis {
                Label("FitMatch AI", systemImage: "sparkles").font(.headline)
                Text(analysis.explanation).lineSpacing(3)
                picker
            } else {
                if insight.question == nil, let fact = insight.fact { Text(fact) }
                picker
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .padding(.vertical, insight.feedback == nil && analysis == nil && (insight.question != nil || insight.fact == nil) ? 3 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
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
