import SwiftUI
import SwiftData

@MainActor
struct RecommendView: View {
    var onLogout: (() -> Void)?
    let onCompare: (String) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var closet: [UserFit]
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var history: [RecommendationHistory]
    #if FITMATCH_QA
    @EnvironmentObject private var model: FitMatchDiscoveryModel
    private var selectedShop: FitMatchDiscovery.Shop? {
        get { model.selectedShop }
        nonmutating set { model.selectedShop = newValue }
    }
    #else
    @StateObject private var model = FitMatchDiscoveryModel()
    @State private var selectedShop: FitMatchDiscovery.Shop?
    #endif
    @State private var activeSheet: Sheet?
    @State private var pendingComparison: (owner: UUID, url: String)?
    @State private var isTopChromeVisible = true

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                feedContent
                .padding(20)
                .padding(.bottom, 112)
            }
            .contentMargins(.top, FitMatchTopChromeMetrics.height, for: .scrollContent)
            .hidesBottomTabBarOnScroll(tab: .recommend, topChrome: $isTopChromeVisible)

            CollapsibleTopChrome(isVisible: isTopChromeVisible) {
                FitMatchNavigationHeader(onLogout: onLogout)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 12)
                    .background(Color(.systemGroupedBackground))
            }
            .zIndex(1)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.load()
            // Refresh storefront data while this tab stays open, without
            // re-running AI analysis or marking any item as viewed.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
                await model.refreshOffers()
            }
        }
        .sheet(item: $activeSheet, onDismiss: openPendingComparison) { sheet in
            NavigationStack {
                switch sheet {
                #if FITMATCH_QA
                case .intent(let owner):
                    ShoppingIntentPicker { target in
                        guard authSession.authenticatedUserID == owner else { return }
                        model.choose(target, owner: owner)
                        activeSheet = nil
                    }
                #endif
                case .recent(let owner):
                    recentProducts(owner: owner)
                case .product(let item, let owner):
                    productDetail(item, owner: owner)
                }
            }
        }
        .onChange(of: authSession.authenticatedUserID) { _, _ in
            #if FITMATCH_QA
            selectedShop = nil
            #endif
            pendingComparison = nil
            activeSheet = nil
        }
    }

    private var feedContent: some View {
        let feed = model.feed(
            owner: authSession.authenticatedUserID,
            closet: closet,
            history: history,
            shop: selectedShop
        )

        return LazyVStack(alignment: .leading, spacing: 20) {
            #if FITMATCH_QA
            VStack(alignment: .leading, spacing: 8) {
                heading
                shopFilters
            }
            if let owner = authSession.authenticatedUserID {
                let snapshot = model.sharedInput(owner: owner, closet: closet, history: history).snapshot
                ShoppingIntentCard(insight: snapshot, analysis: model.interpretation(snapshot, owner: owner),
                                   feed: feed, choose: { model.choose($0, owner: owner, action: $1) },
                                   open: { activeSheet = .intent(owner) })
                .modifier(StyleAnalysisTask(owner: owner, input: snapshot.aggregate, analysis: model.shadow))
            }
            #else
            heading
            shopFilters
            #endif

            if !feed.recent.isEmpty {
                let anchor = feed.anchorName.map { "\($0)와 비슷한 상품" }
                productSection(
                    title: "최근 본 옷과 비슷해요",
                    subtitle: anchor,
                    subtitleID: "discovery.recent.anchor",
                    picks: feed.recent
                )
            }
            if !feed.taste.isEmpty {
                if !feed.recent.isEmpty { Divider() }
                productSection(
                    title: feed.hasSignals ? "취향에 맞는 상품" : "쇼핑몰별 둘러보기",
                    subtitle: feed.highlights,
                    subtitleID: "discovery.taste.highlights",
                    picks: feed.taste
                )
            }
            if feed.recent.isEmpty && feed.taste.isEmpty {
                emptyFeed
            }
        }
    }

    private var heading: some View {
        #if FITMATCH_QA
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                headingTitle.fixedSize()
                Spacer(minLength: 0)
                headingActions.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                headingTitle
                headingActions
            }
        }
        #else
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))

        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text("추천")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("discovery.title")
                Text("요즘 관심 있는 스타일을 모았어요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Button {
                guard let owner = authSession.authenticatedUserID else { return }
                activeSheet = .recent(owner)
            } label: {
                Label("최근 본 옷", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 9)
                    .frame(minHeight: 44)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(Color(.separator).opacity(0.35))
                    }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("discovery.recent")
        }
        #endif
    }

    #if FITMATCH_QA
    private var headingTitle: some View {
        Text("추천")
            .font(.largeTitle.bold())
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("discovery.title")
    }

    private var headingActions: some View {
        Button {
            guard let owner = authSession.authenticatedUserID else { return }
            activeSheet = .recent(owner)
        } label: {
            Label("최근 본 옷", systemImage: "clock.arrow.circlepath")
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("discovery.recent")
    }
    #endif

    private var shopFilters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                shopFilter(nil, title: "전체")
                ForEach(FitMatchDiscovery.Shop.allCases) { shop in
                    shopFilter(shop, title: shop.title)
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityLabel("쇼핑몰 선택")
    }

    private func shopFilter(_ shop: FitMatchDiscovery.Shop?, title: String) -> some View {
        let isSelected = selectedShop == shop
        return Button {
            selectedShop = shop
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(isSelected ? Color(.systemBackground) : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                #if FITMATCH_QA
                .background(isSelected ? Color.primary : Color(.secondarySystemGroupedBackground), in: Capsule())
                #else
                .background(
                    isSelected ? Color.primary : Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                #endif
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("discovery.shop.\(shop?.rawValue ?? "all")")
    }

    private func productSection(
        title: String,
        subtitle: String?,
        subtitleID: String,
        picks: [FitMatchDiscovery.Pick]
    ) -> some View {
        let column = GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(subtitleID)
                }
            }
            LazyVGrid(
                columns: typeSize.isAccessibilitySize ? [column] : [column, column],
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(picks) { pick in
                    let owner = authSession.authenticatedUserID
                    TasteDiscoveryProductCard(item: pick.item, reason: pick.reason, loading: model.isLoading) {
                        guard let owner, authSession.authenticatedUserID == owner else { return }
                        activeSheet = .product(pick.item, owner: owner)
                    } onShopOpened: {
                        guard let owner, authSession.authenticatedUserID == owner else { return }
                        model.recordView(pick.item, owner: owner)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyFeed: some View {
        if model.isLoading {
            ProgressView("상품 정보 불러오는 중")
                .frame(maxWidth: .infinity, minHeight: 120)
                .accessibilityIdentifier("discovery.loading")
        } else {
            CardView(radius: 12, padding: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(emptyFeedTitle)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("discovery.empty")
                    if selectedShop != nil && !model.items.isEmpty {
                        Button("전체 상품 보기") { selectedShop = nil }
                            .frame(minHeight: 44)
                    } else if model.didFail {
                        Button("다시 시도") {
                            Task { await model.load(force: true) }
                        }
                        .frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var emptyFeedTitle: String {
        if model.didFail && model.items.isEmpty {
            return "상품 정보를 불러오지 못했어요."
        }
        if selectedShop != nil {
            return "이 쇼핑몰에서 추천할 상품이 없어요."
        }
        return "지금 추천할 상품이 없어요."
    }

    private func recentProducts(owner: UUID) -> some View {
        let items = authSession.authenticatedUserID == owner ? model.recent(owner: owner) : []
        return Group {
            if items.isEmpty {
                ContentUnavailableView(
                    "아직 최근에 본 옷이 없어요.",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("상품을 열어보면 여기에 표시돼요.")
                )
            } else {
                List(items) { item in
                    NavigationLink(value: item) {
                        HStack(spacing: 11) {
                            ProductThumbnailView(
                                imageURLString: item.imageURL, category: item.category,
                                width: 54, height: 54, cornerRadius: 7
                            )
                            .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.shop.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(item.name)
                                    .font(.subheadline.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .accessibilityIdentifier("discovery.recent.item.\(item.id)")
                }
            }
        }
        .navigationTitle("최근 본 옷")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: FitMatchDiscovery.Item.self) { item in
            productDetail(item, owner: owner)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("닫기") { activeSheet = nil }
                    .accessibilityIdentifier("discovery.recent.close")
            }
        }
    }

    private func productDetail(_ item: FitMatchDiscovery.Item, owner: UUID) -> some View {
        TasteDiscoveryDetail(item: model.detailItem(item)) {
            guard authSession.authenticatedUserID == owner else { return }
            pendingComparison = (owner, item.url.absoluteString)
            activeSheet = nil
        }
        .task(id: item.url) {
            guard authSession.authenticatedUserID == owner else { return }
            model.recordView(item, owner: owner)
            await model.refreshOpened(item) { authSession.authenticatedUserID == owner }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("닫기") { activeSheet = nil }
                    .accessibilityIdentifier("discovery.detail.close")
            }
        }
    }

    private func openPendingComparison() {
        guard let comparison = pendingComparison else { return }
        pendingComparison = nil
        guard authSession.authenticatedUserID == comparison.owner else { return }
        onCompare(comparison.url)
    }

    private enum Sheet: Identifiable {
        #if FITMATCH_QA
        case intent(UUID)
        #endif
        case recent(UUID)
        case product(FitMatchDiscovery.Item, owner: UUID)

        var id: String {
            switch self {
            #if FITMATCH_QA
            case .intent(let owner): "intent.\(owner)"
            #endif
            case .recent(let owner): "recent.\(owner)"
            case .product(let item, let owner): "product.\(owner).\(item.id)"
            }
        }
    }
}

private struct TasteDiscoveryProductCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    let item: FitMatchDiscovery.Item
    let reason: String?
    let loading: Bool
    let onOpen: () -> Void
    let onShopOpened: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    TasteDiscoveryPhoto(item: item)
                    #if FITMATCH_QA
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    #endif
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.shop.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                            #if FITMATCH_QA
                            .lineLimit(2...)
                            #endif
                            .fixedSize(horizontal: false, vertical: true)
                        TasteDiscoveryPrice(item: item, loading: loading)
                            .padding(.top, 2)
                    }
                    #if FITMATCH_QA
                    .padding(.horizontal, 4).padding(.top, 10)
                    #else
                    .padding(9)
                    #endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("discovery.product.\(item.id)")

            let preference = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 4))
            preference {
                TasteDiscoveryStock(item: item, loading: loading)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button {
                    openURL(item.url) { accepted in
                        if accepted { onShopOpened() }
                    }
                } label: {
                    Label("쇼핑몰", systemImage: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
                .accessibilityLabel("\(item.name) 쇼핑몰에서 보기")
                .accessibilityIdentifier("discovery.shop.link.\(item.id)")
            }
            #if FITMATCH_QA
            .padding(.horizontal, 4)
            #else
            .padding(.horizontal, 9)
            #endif

            if let reason, !reason.isEmpty {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if FITMATCH_QA
                    .lineSpacing(2)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 10)
                    #else
                    .padding(.vertical, 5)
                    .padding(.horizontal, 7)
                    .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 5))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    #endif
            }
        }
        #if !FITMATCH_QA
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(.separator).opacity(0.26))
                .allowsHitTesting(false)
        }
    #endif
    }
}

private struct TasteDiscoveryPhoto: View {
    let item: FitMatchDiscovery.Item

    var body: some View {
        GeometryReader { geometry in
            ProductThumbnailView(
                imageURLString: item.imageURL,
                category: item.category,
                width: geometry.size.width,
                height: geometry.size.height,
                cornerRadius: 0
            )
        }
        #if FITMATCH_QA
        .aspectRatio(0.82, contentMode: .fit)
        #else
        .aspectRatio(1.18, contentMode: .fit)
        #endif
        .accessibilityHidden(true)
    }
}

private struct TasteDiscoveryPrice: View {
    let item: FitMatchDiscovery.Item
    var loading = false
    var detail = false

    var body: some View {
        let discount = item.discount
        let amount = discount?.sale ?? item.price
        let price = amount == nil && loading ? "가격 확인 중" : TasteDiscoveryPresentation.price(amount)
        let conditional = discount?.conditional == true
        VStack(alignment: .leading, spacing: 2) {
            if let discount {
                let regular = TasteDiscoveryPresentation.price(discount.regular)
                Text(regular)
                    .strikethrough(!conditional)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("정가 \(regular)")
            }
            Text(conditional ? "조건부 \(price)" : price)
                .font(amount == nil ? .subheadline.weight(.medium) : .headline)
                .foregroundStyle(amount == nil ? Color.secondary : Color.primary)
                .accessibilityLabel(discount == nil ? price : (conditional ? "조건부 할인가 \(price)" : "할인가 \(price)"))
                .accessibilityIdentifier(detail ? "discovery.detail.price" : "discovery.price.\(item.id)")
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TasteDiscoveryStock: View {
    let item: FitMatchDiscovery.Item
    var loading = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: item.stock == .inStock ? "checkmark.circle.fill" : "info.circle")
                .foregroundStyle(item.stock == .inStock ? Color(.systemGreen) : .secondary)
                .accessibilityHidden(true)
            Text(loading && item.checkedAt == nil ? "재고 확인 중" : item.stock.title)
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct TasteDiscoveryDetail: View {
    let item: FitMatchDiscovery.Item
    let onCompare: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TasteDiscoveryPhoto(item: item)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.shop.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.name)
                        .font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("discovery.detail.title")
                    if item.brand != item.shop.title && !item.brand.isEmpty {
                        Text(item.brand)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    TasteDiscoveryPrice(item: item, detail: true)
                    TasteDiscoveryStock(item: item)
                        .accessibilityIdentifier("discovery.detail.stock")
                    if let checkedAt = item.checkedAt {
                        Text("상품 정보 확인 \(checkedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button("사이즈 비교", action: onCompare)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("discovery.detail.compare")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("상품 상세")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Link(destination: item.url) {
                Label("쇼핑몰에서 보기", systemImage: "arrow.up.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.systemBackground))
                    .frame(maxWidth: .infinity, minHeight: 47)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("discovery.detail.shop")
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.regularMaterial)
        }
    }
}

private enum TasteDiscoveryPresentation {
    static func price(_ value: Int?) -> String {
        guard let value else { return "가격 확인 필요" }
        return value.formatted(.number.locale(Locale(identifier: "ko_KR"))) + "원"
    }
}
