import SwiftUI
import SwiftData

@MainActor
struct RecommendView: View {
    var onLogout: (() -> Void)?
    @Binding var productFromHome: FitMatchDiscovery.Item?
    @Binding var interestPrompt: InterestPrompt
    let onCompare: (String) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var sizeGuide = FitMatchRecentSizeGuide.shared
    @Query private var closet: [UserFit]
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var history: [RecommendationHistory]
    @EnvironmentObject private var model: FitMatchDiscoveryModel
    private var selectedShop: FitMatchDiscovery.Shop? {
        get { model.selectedShop }
        nonmutating set { model.selectedShop = newValue }
    }
    // MainTabView keeps this across tab changes and is scoped to the signed-in account.
    struct InterestPrompt {
        var requested = false
        var declined: Set<ShoppingTarget> = []
    }

    @State private var suggestion: (owner: UUID, target: ShoppingTarget)?
    @State private var activeSheet: Sheet?
    @State private var order: Order = .recommended
    @State private var favoritesOnly = false
    @ObservedObject private var favorites = FavoriteProductStore.shared

    private enum Order: String, CaseIterable {
        case recommended = "추천순", low = "낮은 가격순", high = "높은 가격순"
    }

    private func display(_ picks: [FitMatchDiscovery.Pick]) -> [FitMatchDiscovery.Pick] {
        let visible = favoritesOnly ? picks.filter { favorites.isFavorite($0.item.url.absoluteString) } : picks
        guard order != .recommended else { return visible }
        // The unconditional price is the comparable price. Keep unknowns last.
        return visible.sorted {
            guard let left = $0.item.price else { return false }
            guard let right = $1.item.price else { return true }
            return order == .low ? left < right : left > right
        }
    }
    @State private var pendingComparison: (owner: UUID, url: String)?
    @State private var isTopChromeVisible = true

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                feedContent
                .padding(20)
                .padding(.bottom, 112)
            }
            .refreshable { await model.refreshOffers(force: true) }
            .contentMargins(.top, FitMatchTopChromeMetrics.height, for: .scrollContent)
            .hidesBottomTabBarOnScroll(tab: .recommend, topChrome: $isTopChromeVisible)

            CollapsibleTopChrome(isVisible: isTopChromeVisible) {
                FitMatchNavigationHeader(onLogout: onLogout)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 12)
                    .background(Color(.systemBackground))
            }
            .zIndex(1)
        }
        .background(Color(.systemBackground))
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
                case .intent(let owner):
                    ShoppingIntentPicker { target in
                        guard authSession.authenticatedUserID == owner else { return }
                        model.choose(target, owner: owner)
                        activeSheet = nil
                    }
                case .recent(let owner):
                    recentProducts(owner: owner)
                case .product(let item, let owner, let reason):
                    productDetail(item, owner: owner, reason: reason)
                }
            }
        }
        .onChange(of: productFromHome?.id, initial: true) { _, _ in
            guard let item = productFromHome else { return }
            productFromHome = nil
            guard let owner = authSession.authenticatedUserID else { return }
            activeSheet = .product(item, owner: owner, reason: nil)
        }
        .onChange(of: authSession.authenticatedUserID) { _, _ in
            suggestion = nil
            interestPrompt = InterestPrompt()
            productFromHome = nil
            selectedShop = nil
            pendingComparison = nil
            favoritesOnly = false
            order = .recommended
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

        let recent = favoritesOnly ? [] : display(feed.recent)
        let taste = display(favoritesOnly ? model.savedOffers(shop: selectedShop) : feed.taste)
        let notices = model.currentNotices().count
        return LazyVStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                heading
                shopFilters
            }
            if !favoritesOnly, let owner = authSession.authenticatedUserID {
                let snapshot = model.sharedInput(owner: owner, closet: closet, history: history).snapshot
                ShoppingIntentCard(insight: snapshot, analysis: model.interpretation(snapshot, owner: owner),
                                   feed: feed, clear: { model.choose(nil, owner: owner) },
                                   open: { activeSheet = .intent(owner) })
                #if FITMATCH_QA
                .modifier(StyleAnalysisTask(owner: owner, input: snapshot.aggregate, analysis: model.shadow))
                #endif
            }

            if !favoritesOnly, notices > 0 {
                Button {
                    selectedShop = nil
                    favoritesOnly = true
                } label: {
                    HStack {
                        Label("관심 상품 \(notices)개에 가격 인하·재입고 소식이 있어요", systemImage: "bell.badge")
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("discovery.offer.alerts")
            }
            if favoritesOnly && recent.isEmpty && taste.isEmpty {
                ContentUnavailableView {
                    Label("저장한 추천 상품이 없어요", systemImage: "heart")
                } actions: {
                    Button("전체 추천 보기") { favoritesOnly = false; selectedShop = nil }
                }
            }
            if !recent.isEmpty {
                let anchor = feed.anchorName.map { "\($0)와 비슷한 상품" }
                productSection(
                    title: "최근 본 옷과 비슷해요",
                    subtitle: anchor,
                    subtitleID: "discovery.recent.anchor",
                    picks: recent, showsOrder: true
                )
            }
            if !taste.isEmpty {
                if !recent.isEmpty { Divider() }
                productSection(
                    title: favoritesOnly ? "관심 상품" : (feed.hasSignals ? "추천 상품" : "쇼핑몰별 둘러보기"),
                    subtitle: favoritesOnly ? "추천 탭을 열면 가격과 재고를 확인해요." : feed.highlights,
                    subtitleID: "discovery.taste.highlights",
                    picks: taste, showsOrder: recent.isEmpty
                )
            }
            if !favoritesOnly && recent.isEmpty && taste.isEmpty {
                emptyFeed
            }
        }
        .onChange(of: interestPrompt.requested, initial: true) { _, requested in
            guard requested else { return }
            interestPrompt.requested = false
            guard let owner = authSession.authenticatedUserID,
                  let target = suggestedTarget(owner: owner, feed: feed) else { return }
            suggestion = (owner, target)
        }
        .alert("비슷한 상품을 더 보여드릴까요?", isPresented: Binding(
            get: { suggestion != nil },
            set: { if !$0 { suggestion = nil } }
        ), presenting: suggestion) { prompt in
            Button("예") {
                guard authSession.authenticatedUserID == prompt.owner,
                      suggestedTarget(owner: prompt.owner, feed: feed) == prompt.target else { return }
                model.choose(prompt.target, owner: prompt.owner, action: .confirm)
            }
            Button("아니요", role: .cancel) {
                interestPrompt.declined.insert(prompt.target)
            }
        } message: { prompt in
            Text("요즘 \(prompt.target.title)에 관심이 있으신 것 같아요.")
        }
    }

    private func suggestedTarget(owner: UUID, feed: FitMatchDiscovery.Feed) -> ShoppingTarget? {
        guard activeSheet == nil, productFromHome == nil, !favoritesOnly, order == .recommended else { return nil }
        let insight = model.sharedInput(owner: owner, closet: closet, history: history).snapshot
        guard insight.feedback == nil, let target = insight.question,
              !interestPrompt.declined.contains(target), target.hasMatch(in: feed) else { return nil }
        return target
    }

    private var heading: some View {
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
    }

    private var headingTitle: some View {
        Text("추천")
            .font(.largeTitle.bold())
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("discovery.title")
    }

    @ViewBuilder private var headingActions: some View {
        Button {
            guard let owner = authSession.authenticatedUserID else { return }
            activeSheet = .recent(owner)
        } label: {
            Label("최근 본 옷", systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly)
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("discovery.recent")
        .frame(minWidth: 44, minHeight: 44)
        Button { favoritesOnly.toggle() } label: {
            Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("관심 상품만 보기")
        .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
        .accessibilityIdentifier("discovery.favorites")
    }

    private var shopFilters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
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
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .overlay(alignment: .bottom) {
                    if isSelected { Rectangle().frame(height: 2).accessibilityHidden(true) }
                }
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
        picks: [FitMatchDiscovery.Pick], showsOrder: Bool
    ) -> some View {
        let column = GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    if showsOrder {
                        Spacer()
                        Menu {
                            Picker("상품 정렬", selection: $order) {
                                ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                        } label: {
                            Label(order.rawValue, systemImage: "arrow.up.arrow.down")
                                .font(.caption.weight(.medium)).frame(minHeight: 44)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("discovery.sort")
                    }
                }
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
                    TasteDiscoveryProductCard(item: pick.item, reason: pick.reason, loading: model.isLoading,
                        fit: sizeGuide.note(for: pick.item, owner: authSession.authenticatedUserID, closet: closet)) {
                        guard let owner, authSession.authenticatedUserID == owner else { return }
                        activeSheet = .product(pick.item, owner: owner, reason: pick.reason)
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

    private func productDetail(_ item: FitMatchDiscovery.Item, owner: UUID, reason: String? = nil) -> some View {
        TasteDiscoveryDetail(item: model.detailItem(item), reason: favoritesOnly ? nil : reason,
                             fit: sizeGuide.note(for: item, owner: owner, closet: closet),
                             observations: model.watched[item.url.absoluteString]?.history ?? []) {
            guard authSession.authenticatedUserID == owner else { return }
            pendingComparison = (owner, item.url.absoluteString)
            activeSheet = nil
        }
        .task(id: item.url) {
            guard authSession.authenticatedUserID == owner else { return }
            model.recordView(item, owner: owner)
            await model.refreshOpened(item) { authSession.authenticatedUserID == owner }
            guard !Task.isCancelled, authSession.authenticatedUserID == owner else { return }
            model.markOfferRead(item, owner: owner)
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
        case intent(UUID)
        case recent(UUID)
        case product(FitMatchDiscovery.Item, owner: UUID, reason: String?)

        var id: String {
            switch self {
            case .intent(let owner): "intent.\(owner)"
            case .recent(let owner): "recent.\(owner)"
            case .product(let item, let owner, _): "product.\(owner).\(item.id)"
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
    let fit: FitMatchRecentSizeGuide.Note?
    let onOpen: () -> Void
    let onShopOpened: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    TasteDiscoveryPhoto(item: item)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.shop.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2...)
                            .fixedSize(horizontal: false, vertical: true)
                        TasteDiscoveryPrice(item: item, loading: loading)
                            .padding(.top, 2)
                        if let fit {
                            Text(fit.summary)
                                .font(.footnote.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, 9).padding(.top, 10)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("discovery.product.\(item.id)")
            .overlay(alignment: .topTrailing) {
                DiscoveryHeart(item: item).padding(4)
            }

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
                    Label("사러 가기", systemImage: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
                .accessibilityLabel("\(item.name) 사러 가기")
                .accessibilityIdentifier("discovery.shop.link.\(item.id)")
            }
            .padding(.horizontal, 9)

            if let reason, !reason.isEmpty {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineSpacing(2)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 10)
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct DiscoveryHeart: View {
    let item: FitMatchDiscovery.Item
    @ObservedObject private var store = FavoriteProductStore.shared

    var body: some View {
        let saved = store.isFavorite(item.url.absoluteString)
        Button { _ = store.toggle(item.url.absoluteString) } label: {
            Image(systemName: saved ? "heart.fill" : "heart")
                .foregroundStyle(saved ? .red : .primary)
                .font(.body.weight(.medium)).frame(width: 32, height: 32)
                .background(.regularMaterial, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name + (saved ? " 관심 해제" : " 관심 등록"))
        .accessibilityIdentifier("discovery.favorite." + item.id)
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
        .aspectRatio(0.82, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct TasteDiscoveryPrice: View {
    let item: FitMatchDiscovery.Item
    var loading = false
    var detail = false

    private var percentage: Int? {
        guard let offer = item.discount, !offer.conditional, offer.regular > offer.sale,
              offer.sale > 0 else { return nil }
        let difference = offer.regular - offer.sale
        guard difference <= Int.max / 100 else { return nil }
        return difference * 100 / offer.regular
    }

    private var amount: Int? { item.discount?.sale ?? item.price }
    private var price: String {
        amount == nil && loading ? "가격 확인 중" : TasteDiscoveryPresentation.price(amount)
    }
    private var spokenPrice: String {
        guard let offer = item.discount else { return price }
        return (offer.conditional ? "조건부 할인가 " : "할인가 ") + price
    }
    private var currentPrice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let percentage, percentage > 0 {
                Text(String(percentage) + "%").foregroundStyle(.red).accessibilityHidden(true)
            }
            Text(item.discount?.conditional == true ? "조건부 " + price : price)
        }
        .font(amount == nil ? Font.subheadline.weight(.medium) : Font.headline)
        .foregroundStyle(amount == nil ? Color.secondary : Color.primary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenPrice)
        .accessibilityIdentifier(detail ? "discovery.detail.price" : "discovery.price.\(item.id)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let discount = item.discount {
                let regular = TasteDiscoveryPresentation.price(discount.regular)
                Text(regular)
                    .strikethrough(!discount.conditional)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("정가 " + regular)
            }
            currentPrice
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct TasteDiscoveryStock: View {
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
    let reason: String?
    let fit: FitMatchRecentSizeGuide.Note?
    let observations: [FitMatchOfferWatch.Change]
    let onCompare: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AtelierProductImage(imageURLString: item.imageURL, category: item.category)
                    .aspectRatio(1.14, contentMode: .fit)
                    .overlay(alignment: .topTrailing) { DiscoveryHeart(item: item).padding(8) }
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
                    if let fit {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(fit.heading, systemImage: "sparkles").font(.subheadline.bold())
                            Text(fit.explanation).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 17))
                        .padding(.vertical, 8)
                    }
                    TasteDiscoveryStock(item: item)
                        .accessibilityIdentifier("discovery.detail.stock")
                    if let checkedAt = item.checkedAt {
                        Text("상품 정보 확인 \(checkedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let options = item.sizeInventory, !options.isEmpty {
                    Divider()
                    Text("옵션별 온라인 재고").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: 8) {
                        ForEach(options) { size in
                            VStack(spacing: 4) {
                                Text(size.label).font(.subheadline.bold())
                                Text(size.stock.title).font(.caption)
                                    .foregroundStyle(size.stock == .inStock ? Color.primary : .secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .accessibilityIdentifier("discovery.detail.inventory")
                } else if item.stock == .inStock {
                    Text("상품 기준 재고예요. 사이즈별 재고는 쇼핑몰에서 확인해 주세요.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !observations.isEmpty {
                    Divider()
                    DisclosureGroup("관심 등록 후 가격·재고 기록") {
                        ForEach(observations) { observation in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(observation.date.formatted(.dateTime.month().day().hour().minute()))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let price = observation.price {
                                    Text(TasteDiscoveryPresentation.price(price)).monospacedDigit()
                                }
                                if !observation.message.isEmpty { Text(observation.message).font(.subheadline.weight(.semibold)) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                        }
                        Text("이 기기에서 확인한 최근 90일의 변동을 최대 30건 보여드려요. 관심을 해제하면 기록이 삭제돼요.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.tint(.primary).accessibilityIdentifier("discovery.offer.history")
                }
                if let reason, !reason.isEmpty {
                    Divider()
                    Text("추천 이유").font(.headline)
                    Text(reason).font(.subheadline).accessibilityIdentifier("discovery.detail.reason")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .background(Color(.systemBackground))
        .navigationTitle("상품 정보")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button(action: onCompare) {
                    Text(fit == nil ? "내 사이즈 찾기" : "사이즈별 차이 보기")
                        .foregroundStyle(Color(.systemBackground))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: 15))
                }
                .accessibilityIdentifier("discovery.detail.compare")
                Link(destination: item.url) {
                    Label("사러 가기", systemImage: "arrow.up.right")
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay { RoundedRectangle(cornerRadius: 15).stroke(Color(.separator)) }
                }
                .accessibilityIdentifier("discovery.detail.shop")
            }
            .font(.subheadline.bold())
            .buttonStyle(.plain)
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
