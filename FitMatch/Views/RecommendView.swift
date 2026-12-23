import SwiftUI
import SwiftData

@MainActor
struct RecommendView: View {
    var onLogout: (() -> Void)?
    let onCompare: (String) -> Void

    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var closet: [UserFit]
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var history: [RecommendationHistory]
    @StateObject private var model = FitMatchDiscoveryModel()
    @State private var selectedShop: FitMatchDiscovery.Shop?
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
        .task { await model.load() }
        .sheet(item: $activeSheet, onDismiss: openPendingComparison) { sheet in
            NavigationStack {
                switch sheet {
                case .recent(let owner):
                    recentProducts(owner: owner)
                case .product(let item, let owner):
                    productDetail(item, owner: owner)
                }
            }
        }
        .onChange(of: authSession.authenticatedUserID) { _, _ in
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
            heading
            shopFilters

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
    }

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
                .background(
                    isSelected ? Color.primary : Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 8)
                )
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
                    TasteDiscoveryProductCard(item: pick.item, reason: pick.reason) {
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
        case recent(UUID)
        case product(FitMatchDiscovery.Item, owner: UUID)

        var id: String {
            switch self {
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
                            .fixedSize(horizontal: false, vertical: true)
                        Text(TasteDiscoveryPresentation.price(item.price))
                            .font(.subheadline.bold())
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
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
                TasteDiscoveryStock(item: item)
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
            .padding(.horizontal, 9)

            if let reason, !reason.isEmpty {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 7)
                    .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 5))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(.separator).opacity(0.26))
                .allowsHitTesting(false)
        }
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
        .aspectRatio(1.18, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct TasteDiscoveryStock: View {
    let item: FitMatchDiscovery.Item

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: item.stock == .inStock ? "checkmark.circle.fill" : "info.circle")
                .foregroundStyle(item.stock == .inStock ? Color(.systemGreen) : .secondary)
                .accessibilityHidden(true)
            Text(item.stock.title)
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
                    Text(TasteDiscoveryPresentation.price(item.price))
                        .font(.headline)
                        .accessibilityIdentifier("discovery.detail.price")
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
