import SwiftUI
import SwiftData

struct RecommendationHistoryView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var modelContext
    @Environment(\.fitMatchComparisonSyncCoordinator) private var comparisonSync
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var histories: [RecommendationHistory]
    @AppStorage("FitMatch.historyViewLayout") private var historyViewLayoutRaw = ContentListLayout.list.rawValue
    @State private var showPersonalHistory = false
    @State private var sortOption: FitMatchHistorySortOption = .latest
    @State private var selectedScope: FitMatchHistoryScope = .all
    @State private var selectedCategory: ClothingCategory?
    @ObservedObject private var favoriteStore = FavoriteProductStore.shared
    @State private var closetRegistrationPreparation: FitMatchResultClosetRegistrationPreparation?
    @State private var preparingHistoryClosetIDs = Set<UUID>()
    @State private var preparationTask: Task<Void, Never>?
    @State private var preparationRequestGate = FitMatchHistoryClosetPreparationRequestGate()
    @State private var selectedHistoryIDForDetail: UUID?
    @State private var saveErrorMessage: String?
    @State private var isTopChromeVisible = true
    @State private var isShowingClosetSavedToast = false
    @State private var hidingHistoryIDs = Set<UUID>()
    @State private var pendingDeleteIDs: [UUID] = []
    @State private var selection = ContentCollectionSelection()
    var onRecompare: ((FitMatchHistoryRecompareAction.StartRequest) -> Void)?
    var onStartCompare: (() -> Void)?
    var onLogout: (() -> Void)?

    init(onRecompare: ((FitMatchHistoryRecompareAction.StartRequest) -> Void)? = nil, onStartCompare: (() -> Void)? = nil, onLogout: (() -> Void)? = nil) {
        self.onRecompare = onRecompare
        self.onStartCompare = onStartCompare
        self.onLogout = onLogout
    }

    var body: some View {
        ZStack(alignment: .top) {
            historyContent
            historyTopChrome
                .zIndex(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(
            get: { selectedHistoryIDForDetail != nil },
            set: { if !$0 { selectedHistoryIDForDetail = nil } }
        )) {
            if let selectedHistoryForDetail {
                RecommendationResultView(result: selectedHistoryForDetail)
            }
        }
        .sheet(isPresented: $showPersonalHistory) {
            if let owner = authSession.authenticatedUserID {
                PersonalSizeHistoryView(owner: owner)
            }
        }
        .sheet(item: $closetRegistrationPreparation) { preparation in
            AddComparedProductToClosetSheet(
                product: preparation.product,
                productDetailCategory: preparation.productDetailCategory,
                recommendedSize: preparation.preferredSize,
                isParsedProductReadOnly: preparation.serverRegistrationContext != nil,
                serverRegistrationContext: preparation.serverRegistrationContext,
                startsAtRegistrationConfirmation: true,
                requiresExplicitSizeSelection: preparation.requiresExplicitSizeSelection,
                initialSizeSelectionMessage: preparation.initialSizeSelectionMessage
            ) { _ in
                showClosetSavedToast()
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .alert("요청을 완료하지 못했어요", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("확인", role: .cancel) {
                saveErrorMessage = nil
            }
        } message: {
            Text(saveErrorMessage ?? "")
        }
        .alert("선택한 비교 기록을 삭제할까요?", isPresented: Binding(
            get: { !pendingDeleteIDs.isEmpty },
            set: { if !$0 { pendingDeleteIDs = [] } }
        )) {
            Button("취소", role: .cancel) {
                pendingDeleteIDs = []
            }
            Button("삭제", role: .destructive) {
                let ids = pendingDeleteIDs
                pendingDeleteIDs = []
                deleteHistories(ids)
            }
        } message: {
            Text("비교 기록 \(pendingDeleteIDs.count)건이 목록에서 삭제됩니다.")
        }
        .overlay(alignment: .top) {
            if isShowingClosetSavedToast {
                FitMatchSuccessToast(message: "보유한 옷으로 등록했어요.")
                    .padding(.top, 18)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onDisappear {
            invalidateClosetPreparation()
        }
        .onChange(of: authSession.authenticatedUserID) {
            selection = .init()
            pendingDeleteIDs = []
            showPersonalHistory = false
            invalidateClosetPreparation()
            closetRegistrationPreparation = nil
        }
    }

    private func showClosetSavedToast() {
        withAnimation { isShowingClosetSavedToast = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation { isShowingClosetSavedToast = false }
        }
    }

    private var historyControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { showPersonalHistory = true } label: {
                HStack(spacing: 10) {
                    Label("사이즈 추천 기록", systemImage: "ruler")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .font(.headline)
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("사이즈 추천 기록")
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            Text("직접 비교")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20)
            if selection.active {
                ContentSelectionBar(selection: $selection) { pendingDeleteIDs = Array(selection.ids) }
            } else {
                ContentFilterBar(filters: historyFilterItems, layout: historyLayoutBinding,
                                 onSelectItems: makeFilteredHistories().isEmpty ? nil : { selection.active = true })
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var historyTopChrome: some View {
        CollapsibleTopChrome(isVisible: isTopChromeVisible) {
            FitMatchNavigationHeader(onLogout: onLogout)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)
                .background(Color(.systemBackground))
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        switch historyLayout {
        case .list, .largeList:
            historyList
        case .grid, .denseGrid:
            historyGrid
        }
    }

    private var historyList: some View {
        List {
            let displayedHistories = makeFilteredHistories()
            historyControls
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())

            if displayedHistories.isEmpty {
                EmptyRecommendationHistoryView(onStartCompare: histories.isEmpty ? onStartCompare : nil)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 36, leading: 20, bottom: 24, trailing: 20))
            } else {
                ForEach(displayedHistories) { history in
                    historyEntry(history, grid: false)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !selection.active { deleteSwipeButton(for: history) }
                    }
                }
            }
        }
        .diagnosesScrollPerformance(screen: "history_list")
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, FitMatchTopChromeMetrics.height, for: .scrollContent)
        .hidesBottomTabBarOnScroll(tab: .history, topChrome: $isTopChromeVisible)
    }

    private var historyGrid: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                let displayedHistories = makeFilteredHistories()
                historyControls

                if displayedHistories.isEmpty {
                    EmptyRecommendationHistoryView(onStartCompare: histories.isEmpty ? onStartCompare : nil)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 20)
                        .padding(.top, 36)
                } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(displayedHistories) { history in
                        historyEntry(history, grid: true)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                }
            }
        }
        .contentMargins(.top, FitMatchTopChromeMetrics.height, for: .scrollContent)
        .hidesBottomTabBarOnScroll(tab: .history, topChrome: $isTopChromeVisible)
    }

    private var historyLayout: ContentListLayout {
        get { ContentListLayout(rawValue: historyViewLayoutRaw) ?? .list }
        nonmutating set { historyViewLayoutRaw = newValue.rawValue }
    }

    private func showDetail(_ history: RecommendationHistory) {
        FitMatchPerformanceDiagnosticsStore.shared.begin(.historyToResult)
        #if !DEBUG
        FitMatchReleaseHistoryResultTransitionMonitor.shared.begin()
        #endif
        DetailPerformanceDiagnostics.beginHistoryResultNavigation(
            productName: history.productNameForDisplay
        )
        selectedHistoryIDForDetail = history.id
    }

    private func invalidateClosetPreparation() {
        preparationRequestGate.invalidate()
        preparationTask?.cancel()
        preparationTask = nil
        preparingHistoryClosetIDs.removeAll()
    }

    private func prepareHistoryClosetRegistration(_ history: RecommendationHistory) {
        guard let requestID = preparationRequestGate.begin(historyID: history.id) else { return }
        preparingHistoryClosetIDs.insert(history.id)
        let userID = authSession.authenticatedUserID
        preparationTask = Task { @MainActor in
            let outcome = await FitMatchResultClosetRegistrationPreparationAction.prepare(
                historicalProduct: history.product,
                productDetailCategory: history.productDetailCategory,
                // A History row is evidence from a completed comparison, not
                // an exact size currently selected in a live Result screen.
                // Never treat its local ProductSize ID or displayed label as
                // a production server identity.
                preferredProductSizeID: nil,
                legacyPreferredSize: nil,
                requiresExplicitSizeSelectionWhenNoPreferred: true,
                makeViewModel: { ShoppingProductViewModel() }
            )
            guard preparationRequestGate.finish(requestID: requestID) else { return }
            preparingHistoryClosetIDs.remove(history.id)
            preparationTask = nil
            guard !Task.isCancelled, authSession.authenticatedUserID == userID else { return }
            switch outcome {
            case .prepared(let preparation):
                closetRegistrationPreparation = preparation
            case .blocked(let message):
                saveErrorMessage = message
            case .cancelled:
                break
            }
        }
    }

    private var historyLayoutBinding: Binding<ContentListLayout> {
        Binding(
            get: { historyLayout },
            set: { historyLayout = $0 }
        )
    }

    private var historyFilterItems: [ContentFilterItem] {
        [
            ContentFilterItem(
                id: "scope",
                selectedID: selectedScope.rawValue,
                selectedTitle: selectedScope.title,
                options: FitMatchHistoryScope.allCases.map { ContentFilterOption(id: $0.rawValue, title: $0.title) },
                onSelect: { id in
                    selectedScope = FitMatchHistoryScope(rawValue: id) ?? .all
                }
            ),
            ContentFilterItem(
                id: "category",
                selectedID: selectedCategory?.rawValue ?? "all",
                selectedTitle: selectedCategory?.rawValue ?? "전체 카테고리",
                options: [ContentFilterOption(id: "all", title: "전체 카테고리")]
                    + availableCategories.map { ContentFilterOption(id: $0.rawValue, title: $0.rawValue) },
                onSelect: { id in
                    selectedCategory = id == "all" ? nil : ClothingCategory(rawValue: id)
                }
            ),
            ContentFilterItem(
                id: "sort",
                selectedID: sortOption.rawValue,
                selectedTitle: sortOption.title,
                options: FitMatchHistorySortOption.allCases.map { ContentFilterOption(id: $0.rawValue, title: $0.title) },
                onSelect: { id in
                    sortOption = FitMatchHistorySortOption(rawValue: id) ?? .latest
                }
            )
        ]
    }

    private var availableCategories: [ClothingCategory] {
        Array(Set(histories.map { $0.product.category }))
            .sorted { $0.rawValue < $1.rawValue }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: historyLayout.columnCount(accessible: typeSize.isAccessibilitySize))
    }

    private var selectedHistoryForDetail: RecommendationHistory? {
        guard let selectedHistoryIDForDetail else {
            return nil
        }

        return histories.first { $0.id == selectedHistoryIDForDetail }
    }

    private func openShoppingMall(_ history: RecommendationHistory) {
        guard let urlString = history.product.sourceURLString,
              let url = URL(string: urlString) else {
            return
        }
        openURL(url)
    }

    private func recompare(_ history: RecommendationHistory) {
        switch FitMatchHistoryRecompareAction.outcome(for: history) {
        case .openCompare(let request):
            onRecompare?(request)
        case .unavailable(let message):
            saveErrorMessage = message
        }
    }

    private func deleteHistories(_ ids: [UUID]) {
        guard hidingHistoryIDs.isEmpty, !ids.isEmpty else { return }
        let owner = authSession.authenticatedUserID
        selection = .init()
        hidingHistoryIDs = Set(ids)
        Task { @MainActor in
            defer { hidingHistoryIDs = [] }
            var removed = 0
            for id in ids {
                guard authSession.authenticatedUserID == owner else { return }
                guard let history = histories.first(where: { $0.id == id }) else { continue }
                let outcome = await FitMatchHistoryVisibilityAction.delete(
                    history, in: modelContext, comparisonSync: comparisonSync
                )
                guard authSession.authenticatedUserID == owner else { return }
                if let message = outcome.userVisibleMessage {
                    saveErrorMessage = removed == 0 ? message : "\(removed)건 삭제 후 중단했어요. " + message
                    break
                }
                removed += 1
            }
        }
    }

    private func historyEntry(_ history: RecommendationHistory, grid: Bool) -> some View {
        let large = historyLayout == .largeList
        let decision = history.sizeComparisonDecision
        return ZStack(alignment: grid ? .topTrailing : .trailing) {
            Group {
                if grid {
                    VStack(alignment: .leading, spacing: 8) {
                        AtelierProductImage(imageURLString: history.productImageURLStringForDisplay,
                                            category: history.product.category)
                            .aspectRatio(0.87, contentMode: .fit)
                        historyEntryText(history, title: decision.sizeTitle)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 8)
                    }
                } else {
                    HStack(spacing: 12) {
                        ProductThumbnailView(imageURLString: history.productImageURLStringForDisplay,
                                             category: history.product.category,
                                             width: large ? 88 : 56, height: large ? 98 : 62,
                                             cornerRadius: 12)
                        historyEntryText(history, title: decision.sizeTitle)
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .padding(.trailing, 44)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(Rectangle())
            .highPriorityGesture(
                LongPressGesture(minimumDuration: 0.45, maximumDistance: 12)
                    .exclusively(before: TapGesture())
                    .onEnded { gesture in
                        switch gesture {
                        case .first:
                            if !selection.active { selection.toggle(history.id) }
                        case .second:
                            if selection.active { selection.toggle(history.id) }
                            else { showDetail(history) }
                        }
                    }
            )
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selection.ids.contains(history.id) ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction {
                if selection.active { selection.toggle(history.id) }
                else { showDetail(history) }
            }
            .accessibilityAction(named: "선택") { selection.toggle(history.id) }

            if selection.active {
                ContentSelectionMark(selected: selection.ids.contains(history.id))
                    .padding(4)
            } else {
                Button { toggleFavorite(history) } label: {
                    Image(systemName: isFavorite(history) ? "heart.fill" : "heart")
                        .foregroundStyle(isFavorite(history) ? .red : .primary)
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.borderless)
                .padding(4)
                .accessibilityLabel(isFavorite(history) ? "관심 해제" : "관심 등록")
                .contextMenu {
                    Button("보유한 옷으로 등록", systemImage: "plus") { prepareHistoryClosetRegistration(history) }
                        .disabled(!preparingHistoryClosetIDs.isEmpty)
                    Button("사러 가기", systemImage: "arrow.up.right") { openShoppingMall(history) }
                        .disabled(history.product.sourceURLString == nil)
                    Button("지금 옷장으로 비교", systemImage: "arrow.clockwise") { recompare(history) }
                        .disabled(history.product.sourceURLString == nil)
                }
            }
        }
        .disabled(!hidingHistoryIDs.isEmpty)
    }

    private func historyEntryText(_ history: RecommendationHistory, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(history.productNameForDisplay)
                .font(.subheadline.bold())
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            Text(title + " " + history.recommendedSizeForDisplay)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    // A new completed comparison can replace a row without changing the count.
    // Keep the query as the only owner of the current list and grid projections.
    private func makeFilteredHistories() -> [RecommendationHistory] {
        FitMatchHistoryPresentation.displayedHistories(
            from: histories,
            searchText: "",
            scope: selectedScope,
            category: selectedCategory,
            favoriteURLs: favoriteStore.urls,
            sort: sortOption
        )
    }

    private func isFavorite(_ history: RecommendationHistory) -> Bool {
        favoriteStore.isFavorite(history.product.sourceURLString)
    }

    private func toggleFavorite(_ history: RecommendationHistory) {
        _ = favoriteStore.toggle(history.product.sourceURLString)
    }

    @ViewBuilder
    private func favoriteSwipeButton(for history: RecommendationHistory) -> some View {
        Button {
            toggleFavorite(history)
        } label: {
            Label(
                isFavorite(history) ? "관심 해제" : "관심 등록",
                systemImage: isFavorite(history) ? "heart.slash" : "heart.fill"
            )
        }
        .tint(isFavorite(history) ? .gray : .black)
    }

    @ViewBuilder
    private func deleteSwipeButton(for history: RecommendationHistory) -> some View {
        // Keep the row visible while confirmation is pending.
        Button {
            pendingDeleteIDs = [history.id]
        } label: {
            Label("삭제", systemImage: "trash")
        }
        .disabled(hidingHistoryIDs.contains(history.id))
        .tint(.red)
    }
}


private struct EmptyRecommendationHistoryView: View {
    let onStartCompare: (() -> Void)?

    var body: some View {
        VStack {
            Spacer(minLength: 0)

            VStack(spacing: 18) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(.secondary)
                    .frame(width: 132, height: 132)

                VStack(spacing: 6) {
                    Text("아직 직접 비교한 상품이 없어요.")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("상품을 비교하면 결과가 여기에 저장돼요.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let onStartCompare {
                    EmptyStateActionButton(title: "비교 시작", action: onStartCompare)
                        .padding(.top, 2)
                }
            }
            .offset(y: -24)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }
}

private struct HistoryCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let history: RecommendationHistory
    let isFavorite: Bool
    let isPreparingClosetRegistration: Bool
    let isClosetRegistrationBusy: Bool
    let onToggleFavorite: () -> Void
    let onOpen: () -> Void
    let onRecompare: () -> Void
    let onAddToCloset: () -> Void
    let onShowDetail: () -> Void
    private static let historyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy. M. d. (E)"
        return formatter
    }()

    var body: some View {
        let comparedKinds = resolvedComparedMeasurementKinds
        currentCardContent(comparedKinds: comparedKinds)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture(perform: onShowDetail)
            .accessibilityAction(named: "비교 결과 보기") { onShowDetail() }
            .overlay(alignment: .trailing) {
                if isPreparingClosetRegistration {
                    ProgressView()
                        .padding(14)
                        .background(.regularMaterial, in: Circle())
                }
            }
        .contextMenu {
            Button {
                onAddToCloset()
            } label: {
                Label(
                    isPreparingClosetRegistration ? "등록 정보 확인 중" : "보유한 옷으로 등록",
                    systemImage: "plus"
                )
            }
            .disabled(isClosetRegistrationBusy)
            Button("쇼핑몰에서 보기", systemImage: "arrow.up.right", action: onOpen)
                .disabled(history.product.sourceURLString == nil)
            Button("다시 비교", systemImage: "arrow.clockwise", action: onRecompare)
                .disabled(history.product.sourceURLString == nil)
        }
        .accessibilityAction(named: "보유한 옷으로 등록") {
            onAddToCloset()
        }
    }

    private func currentCardContent(comparedKinds: [MeasurementKind]) -> some View {
        let decision = history.sizeComparisonDecision
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        return VStack(alignment: .leading, spacing: 10) {
            layout {
                ProductThumbnailView(imageURLString: history.productImageURLStringForDisplay,
                                     category: history.product.category, width: 66, height: 82,
                                     cornerRadius: 13)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(historyBrandText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(history.productNameForDisplay)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(formattedHistoryDate)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(isFavorite ? .red : .primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavorite ? "관심 해제" : "관심 등록")
            }

            HistoryResultRows(history: history)
            Text(decision.badge)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(measurementSummaryText(comparedKinds: comparedKinds))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Divider()
        }
    }

    private func historyMetric(title: String, value: String, badge: String? = nil) -> some View {
        RecommendationMetricColumn(
            title: title,
            value: value,
            detail: badge ?? " ",
            isPrimary: title == history.sizeComparisonDecision.sizeTitle,
            style: .historyCompact
        )
    }

    // TODO: Legacy UI, 삭제 금지. currentCardContent 대신 연결하면 기존 목록 카드로 즉시 원복할 수 있습니다.
    private var historyCardLegacy: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                ProductThumbnailView(
                    imageURLString: history.productImageURLStringForDisplay,
                    category: history.product.category,
                    width: 88,
                    height: 112,
                    cornerRadius: 16
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text(history.productBrandNameForDisplay)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(history.productNameForDisplay)
                        .font(.headline.weight(.bold))
                        .lineLimit(2)
                    Text("출처: \(history.productSourceNameForDisplay)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(historySourceCategoryText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                historyMetric(title: history.sizeComparisonDecision.sizeTitle, value: history.recommendedSizeForDisplay)
                historyMetric(title: history.sizeComparisonDecision.scoreTitle, value: history.sizeComparisonDecision.scoreText)
            }
            .padding(14)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(measurementSummaryText(comparedKinds: resolvedComparedMeasurementKinds))
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
        }
    }

    private func measurementSummaryText(comparedKinds: [MeasurementKind]) -> String {
        comparedKinds.isEmpty ? "실측 부족" : "실측 \(comparedKinds.count)개 항목 비교"
    }

    private var resolvedComparedMeasurementKinds: [MeasurementKind] {
        if history.comparisonSchemaVersion >= 1 {
            return history.comparedMeasurementUsages.map(\.kind)
        }

        return history.product.category
            .measurementKinds(detailCategory: history.productDetailCategory, gender: .unisex)
            .filter {
                history.recommendedSize.measurements.value(for: $0) > 0
                    && history.userFit.measurements.value(for: $0) > 0
            }
    }

    private var historyBrandText: String {
        isMusinsaProduct
            ? "\(history.productBrandNameForDisplay) (무신사)"
            : history.productBrandNameForDisplay
    }

    private var isMusinsaProduct: Bool {
        let source = history.productSourceNameForDisplay.lowercased()
        if source.contains("무신사") || source.contains("musinsa") {
            return true
        }
        return history.product.sourceURLString?.lowercased().contains("musinsa") == true
    }

    private var formattedHistoryDate: String {
        Self.historyDateFormatter.string(from: history.createdAt)
    }

    private var historySourceCategoryText: String {
        if let sourceCategoryPath = history.product.sourceCategoryPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sourceCategoryPath.isEmpty {
            return sourceCategoryPath
        }

        return "카테고리 정보 없음"
    }
}

private struct HistoryPriceSnapshotView: View {
    let history: RecommendationHistory

    var body: some View {
        EmptyView()
    }

    private var currentPrice: Int? {
        history.finalPriceSnapshot ?? history.salePriceSnapshot
    }

    private var displayPrice: String? {
        (currentPrice ?? history.normalPriceSnapshot).map(formatPrice)
    }

    private var normalPriceText: String? {
        guard let normal = history.normalPriceSnapshot,
              let current = currentPrice,
              normal > current else {
            return nil
        }
        return formatPrice(normal)
    }

    private var discountText: String? {
        if let rate = history.discountRateSnapshot, rate > 0 {
            let normalizedRate = rate <= 1 ? rate * 100 : rate
            return "\(Int(normalizedRate.rounded()))% 할인"
        }

        guard let normal = history.normalPriceSnapshot,
              let current = currentPrice,
              normal > current else {
            return nil
        }
        let rate = Double(normal - current) / Double(normal) * 100
        return "\(Int(rate.rounded()))% 할인"
    }

    private func formatPrice(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let formatted = formatter.string(from: NSNumber(value: value)) ?? "\(value)"
        return "\(formatted)원"
    }
}

private struct HistoryResultRows: View {
    let history: RecommendationHistory

    var body: some View {
        let decision = history.sizeComparisonDecision
        VStack(alignment: .leading, spacing: 6) {
            row(decision.sizeTitle, history.recommendedSizeForDisplay)
            row(decision.scoreTitle, decision.scoreText)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        let label = Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        let result = Text(value).font(.headline.weight(.black)).foregroundStyle(.primary).monospacedDigit()
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                label
                Spacer(minLength: 6)
                result
            }
            VStack(alignment: .leading, spacing: 2) {
                label
                result
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HistoryGridCard: View {
    let history: RecommendationHistory
    let isFavorite: Bool
    let onToggleFavorite: () -> Void
    let onShowDetail: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onShowDetail) {
                currentGridContent
            }
            .buttonStyle(.plain)

            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isFavorite ? .red : .primary)
                    .frame(width: 44, height: 44)
                    .background(Color(.systemBackground), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(7)
            .accessibilityLabel(isFavorite ? "관심 해제" : "관심 등록")
        }
    }

    private var currentGridContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            AtelierProductImage(imageURLString: history.productImageURLStringForDisplay,
                                category: history.product.category)
                .aspectRatio(0.87, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    Text(relativeDateText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(.systemBackground), in: Capsule())
                        .padding(8)
                }

            VStack(alignment: .leading, spacing: 5) {
                Text(history.productBrandNameForDisplay)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(history.productNameForDisplay)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
                .overlay(.secondary.opacity(0.12))

            HistoryResultRows(history: history)
        }
    }

    private var relativeDateText: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(history.createdAt) { return "오늘" }
        if calendar.isDateInYesterday(history.createdAt) { return "어제" }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: history.createdAt),
            to: calendar.startOfDay(for: Date())
        ).day ?? 0
        return days > 0 ? "\(days)일 전" : history.createdAt.formatted(date: .abbreviated, time: .omitted)
    }

    // TODO: Legacy UI, 삭제 금지. currentGridContent 대신 연결하면 기존 그리드 카드로 원복할 수 있습니다.
    private var historyGridCardLegacy: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProductThumbnailView(
                imageURLString: history.productImageURLStringForDisplay,
                category: history.product.category,
                width: 126,
                height: 142,
                cornerRadius: 16
            )
            Text(history.productBrandNameForDisplay)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            Text(history.productNameForDisplay)
                .font(.subheadline.weight(.bold))
                .lineLimit(2)
            Text("\(history.sizeComparisonDecision.sizeTitle) \(history.recommendedSizeForDisplay) · \(history.sizeComparisonDecision.scoreText)")
                .font(.caption.weight(.bold))
        }
    }
}
