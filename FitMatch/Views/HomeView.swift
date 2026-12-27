import Combine
import SwiftUI
import SwiftData
import UIKit

struct HomeView: View {
    let onStartCompare: () -> Void
    let onOpenHistory: () -> Void
    let onOpenCloset: () -> Void
    let onRecompare: (FitMatchHistoryRecompareAction.StartRequest) -> Void
    var onLogout: (() -> Void)?
    var onShop: () -> Void = {}
    var onOpenShopProduct: ((FitMatchDiscovery.Item) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var discovery: FitMatchDiscoveryModel
    @EnvironmentObject private var session: FitMatchAuthSessionStore

    #if FITMATCH_QA
    @ViewBuilder private var styleBriefing: some View {
        if let owner = session.authenticatedUserID {
            let snapshot = discovery.sharedInput(owner: owner, closet: cachedUserFits, history: histories).snapshot
            if snapshot.summary != nil || snapshot.fact != nil {
                let analysis = discovery.interpretation(snapshot, owner: owner)
                let topic = snapshot.feedback?.target ?? analysis?.target ?? snapshot.recent
                let feed = discovery.feed(owner: owner, closet: cachedUserFits, history: histories, shop: nil)
                let related = topic.map { target in
                    (feed.recent + feed.taste).contains { target.matches(.from($0.item)) }
                } ?? false
                StyleBriefingCard(snapshot: snapshot, analysis: analysis, related: related, open: onShop)
            }
        }
    }
    #endif

    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var histories: [RecommendationHistory]
    @Query(sort: \UserFit.updatedAt, order: .reverse) private var cachedUserFits: [UserFit]
    @ObservedObject private var favoriteStore = FavoriteProductStore.shared
    @State private var isTopChromeVisible = true
    @State private var recompareErrorMessage: String?
    @State private var latestPersonalSize: PersonalSizeSnapshot?
    @State private var personalHistoryRevision = UUID()

    private struct PersonalHistoryRequest: Equatable {
        let owner: UUID?
        let revision: UUID
    }

    private var userFits: [UserFit] {
        cachedUserFits.filter(\.isActiveClosetItem)
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let snapshot = latestPersonalSize,
                       snapshot.ownerId == session.authenticatedUserID,
                       let pick = snapshot.selection {
                        latestPersonalSizeCard(snapshot, pick: pick)
                    } else if let latestComparison = recentHistories.first {
                        latestComparisonCard(latestComparison)
                    }
                    compareLink
                    closetDashboardSection
                    #if FITMATCH_QA
                    styleBriefing
                    #endif
                    productRecommendations
                    recentComparisonSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 112)
            }
            .contentMargins(.top, FitMatchTopChromeMetrics.height, for: .scrollContent)
            .hidesBottomTabBarOnScroll(tab: .home, topChrome: $isTopChromeVisible)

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
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("FitMatch.personalSizeSaved"))) { notice in
            guard let owner = session.authenticatedUserID, notice.object as? UUID == owner else { return }
            personalHistoryRevision = UUID()
        }
        .task(id: PersonalHistoryRequest(owner: session.authenticatedUserID, revision: personalHistoryRevision)) {
            await loadLatestPersonalSize(owner: session.authenticatedUserID)
        }
        .task {
            await discovery.refreshOffers()
        }
        .alert("다시 비교할 수 없습니다", isPresented: Binding(
            get: { recompareErrorMessage != nil },
            set: { if !$0 { recompareErrorMessage = nil } }
        )) {
            Button("확인", role: .cancel) {
                recompareErrorMessage = nil
            }
        } message: {
            Text(recompareErrorMessage ?? "")
        }
    }

    private func loadLatestPersonalSize(owner: UUID?) async {
        if latestPersonalSize?.ownerId != owner { latestPersonalSize = nil }
        guard let owner else { return }
        do {
            let history = try await PersonalSizeHistoryView.loadPage(owner: owner, offset: 0)
            guard !Task.isCancelled, session.authenticatedUserID == owner else { return }
            latestPersonalSize = history.first
        } catch {
            // The latest direct comparison remains available if the saved
            // recommendation cannot be refreshed.
        }
    }

    private func latestPersonalSizeCard(_ snapshot: PersonalSizeSnapshot, pick: PersonalSizeSnapshot.Result) -> some View {
        NavigationLink {
            if snapshot.ownerId == session.authenticatedUserID {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(snapshot.productName).font(.title3.bold())
                        PersonalSizeCard(snapshot: snapshot, isHistory: true)
                        FitMatchPurchaseFeedback(snapshot: snapshot).id(snapshot.requestId)
                    }
                    .padding(20)
                    .padding(.bottom, 112)
                }
                .navigationTitle("추천 당시의 결과")
                .navigationBarTitleDisplayMode(.inline)
            }
        } label: {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("최근 사이즈 추천", systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(snapshot.productName)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pick.label.fitMatchKoreanSizeDisplayName)
                            .font(.largeTitle.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text(snapshot.status == .recommended ? "추천 사이즈" : "참고 사이즈")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Label("추천 근거", systemImage: "arrow.right")
                        .font(.subheadline.bold())
                        .padding(.top, 5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !typeSize.isAccessibilitySize {
                    Image(systemName: "ruler")
                        .font(.largeTitle.weight(.light))
                        .foregroundStyle(.secondary)
                        .frame(width: 66, height: 86)
                        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityHidden(true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.latestPersonalSize")
    }

    private func latestComparisonCard(_ history: RecommendationHistory) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))

        return NavigationLink {
            RecommendationResultView(result: history)
        } label: {
            layout {
                VStack(alignment: .leading, spacing: 8) {
                    Label("최근 직접 비교", systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text(history.product.name)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(history.recommendedSizeForDisplay)
                            .font(.largeTitle.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text(history.sizeComparisonDecision.sizeTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Label("비교 근거", systemImage: "arrow.right")
                        .font(.subheadline.bold())
                        .padding(.top, 5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

                if let imageURL = history.product.imageURLStringForDisplay, !imageURL.isEmpty {
                    AtelierProductImage(imageURLString: imageURL, category: history.product.category)
                        .frame(height: typeSize.isAccessibilitySize ? 155 : 196)
                        .frame(minWidth: typeSize.isAccessibilitySize ? 0 : 110, maxWidth: .infinity)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.latestComparison")
    }

    private var compareLink: some View {
        Button(action: onStartCompare) {
            HStack(spacing: 10) {
                Image(systemName: "link").accessibilityHidden(true)
                Text("상품 링크로 사이즈 찾기").fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
            .font(.headline)
            .padding(14)
            .frame(minHeight: 52)
            .foregroundStyle(Color(.systemBackground))
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recentHistories.isEmpty ? "첫 상품 비교 시작하기" : "상품 링크로 사이즈 찾기")
        .accessibilityIdentifier("home.compareLink")
    }

    private var closetDashboardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("내 옷장", count: userFits.count, actionTitle: "전체보기", action: onOpenCloset)
            if userFits.isEmpty {
                Text("잘 맞는 옷을 등록하면 다음 사이즈 추천에 활용해요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(userFits.prefix(5)) { item in
                            HomeClosetPreviewCard(item: item)
                                .frame(width: typeSize.isAccessibilitySize ? 150 : 105)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            }
        }
    }

    private var productRecommendations: some View {
        let feed = discovery.feed(owner: session.authenticatedUserID, closet: cachedUserFits,
                                  history: histories, shop: nil)
        let picks = Array((feed.recent + feed.taste).prefix(2))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)

        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("취향에 맞는 상품", actionTitle: "더보기", action: onShop)

            if picks.isEmpty {
                Text(discovery.isLoading ? "상품을 불러오는 중이에요." : "추천 탭에서 지금 판매 중인 옷을 살펴보세요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(picks) { pick in
                        Button {
                            if let onOpenShopProduct { onOpenShopProduct(pick.item) } else { onShop() }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                AtelierProductImage(imageURLString: pick.item.imageURL, category: pick.item.category)
                                    .aspectRatio(0.87, contentMode: .fit)
                                Text(pick.item.shop.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(pick.item.name)
                                    .font(.subheadline.bold())
                                    .fixedSize(horizontal: false, vertical: true)
                                TasteDiscoveryPrice(item: pick.item, loading: discovery.isLoading)
                                TasteDiscoveryStock(item: pick.item, loading: discovery.isLoading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("home.product.\(pick.item.id)")
                    }
                }
            }
        }
    }

    private var recentComparisonSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("최근 비교", actionTitle: "전체보기", action: onOpenHistory)

            ForEach(recentHistories.prefix(3)) { history in
                NavigationLink {
                    RecommendationResultView(result: history)
                } label: {
                    HStack(spacing: 12) {
                        ProductThumbnailView(imageURLString: history.product.imageURLStringForDisplay,
                                             category: history.product.category, width: 48, height: 58,
                                             cornerRadius: 10)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(history.product.brand?.name ?? history.product.sourceDisplayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(history.product.name)
                                .font(.subheadline.bold())
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(history.sizeComparisonDecision.sizeTitle) \(history.recommendedSizeForDisplay)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(isFavorite(history) ? "관심 해제" : "관심", systemImage: isFavorite(history) ? "heart.slash" : "heart") {
                        _ = favoriteStore.toggle(history.product.sourceURLString)
                    }
                    Button("다시 비교", systemImage: "arrow.trianglehead.clockwise") {
                        recompare(history)
                    }
                    .disabled(history.product.sourceURLString == nil)
                }
                Divider()
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int? = nil, actionTitle: String,
                               action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let count {
                Text("\(count)벌")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(action: action) {
                Label(actionTitle, systemImage: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .labelStyle(HomeTrailingIconStyle())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("\(title) 화면을 엽니다.")
        }
    }

    private var recentHistories: [RecommendationHistory] {
        FitMatchHistoryPresentation.recentHistories(from: histories)
    }

    private func isFavorite(_ history: RecommendationHistory) -> Bool {
        favoriteStore.isFavorite(history.product.sourceURLString)
    }

    private func recompare(_ history: RecommendationHistory) {
        switch FitMatchHistoryRecompareAction.outcome(for: history) {
        case .openCompare(let request):
            onRecompare(request)
        case .unavailable(let message):
            recompareErrorMessage = message
        }
    }
}

private struct HomeTrailingIconStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.title
            configuration.icon.font(.caption.bold()).accessibilityHidden(true)
        }
    }
}

private struct HomeClosetPreviewCard: View {
    let item: UserFit

    var body: some View {
        NavigationLink {
            ClosetItemDetailView(item: item)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                AtelierProductImage(imageURLString: item.imageURLStringForDisplay, category: item.category)
                    .aspectRatio(0.81, contentMode: .fit)
                    .overlay(alignment: .bottomLeading) {
                        Text(item.sizeName.fitMatchKoreanSizeDisplayName)
                            .font(.caption.bold())
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color(.systemBackground), in: Capsule())
                            .padding(6)
                    }
                Text(item.productName)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.productName), \(item.sizeName.fitMatchKoreanSizeDisplayName)")
        }
        .buttonStyle(.plain)
    }
}

private struct EmptyHomeCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        CardView(radius: 22, padding: 18) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .frame(width: 42, height: 42)
                    .background(.primary.opacity(0.06), in: Circle())

                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            if let actionTitle, let action {
                EmptyStateActionButton(title: actionTitle, action: action)
                .padding(.top, 12)
            }
        }
    }
}

#if DEBUG && FITMATCH_LEGACY_COMPARE_START
struct CompareStartSheet: View {
    @Environment(\.openURL) private var openURL
    let onStartCompare: () -> Void
    let onStartCompareWithURL: (String) -> Void
    let onDismiss: () -> Void
    @State private var productURL = ""
    @State private var productURLErrorMessage: String?

    private let platformItems: [(title: String, systemImage: String)] = [
        ("무신사", "m.circle"),
        ("유니클로", "u.circle"),
        ("29CM", "29.circle"),
        ("쿠팡", "cart.circle"),
        ("네이버쇼핑", "n.circle")
    ]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                content
                .padding(.horizontal, 20)

                Spacer(minLength: 0)
            }
            .padding(.top, 8)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("상품 비교 시작")
            .navigationBarTitleDisplayMode(.inline)
            .alert("상품 링크를 확인해 주세요", isPresented: Binding(
                get: { productURLErrorMessage != nil },
                set: { if !$0 { productURLErrorMessage = nil } }
            )) {
                Button("확인", role: .cancel) {
                    productURLErrorMessage = nil
                }
            } message: {
                Text(productURLErrorMessage ?? "")
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            urlInputSection

            Divider()
                .padding(.vertical, 2)

            HStack {
                Text("지원 쇼핑몰 바로가기")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 8)

            ForEach(platformItems, id: \.title) { item in
                let isMusinsa = item.title == "무신사"
                CompareStartRow(
                    title: item.title,
                    subtitle: isMusinsa ? "무신사 앱/웹 열기" : "지원 예정",
                    systemImage: item.systemImage,
                    isPlaceholder: !isMusinsa,
                    placeholderText: "준비중",
                    actionText: isMusinsa ? "열기" : nil,
                    isEnabled: isMusinsa,
                    isProminent: isMusinsa
                ) {
                    if isMusinsa {
                        openMusinsa()
                    }
                }
            }
        }
    }

    private var urlInputSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("상품 URL 입력")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)

                Text("쇼핑몰 상품 링크를 붙여넣으면 사이즈표를 불러와 내 옷장과 비교합니다.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                TextField("상품 URL을 붙여넣어 주세요", text: $productURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.URL)
                    .submitLabel(.search)
                    .onSubmit {
                        submitURL()
                    }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Button(action: submitURL) {
                Label("비교하기", systemImage: "sparkles")
                    .fitMatchActionText()
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func submitURL() {
        switch FitMatchProductLinkInput.entryOutcome(for: productURL) {
        case .begin(let url):
            productURLErrorMessage = nil
            onStartCompareWithURL(url.absoluteString)
        case .blocked(let message):
            productURLErrorMessage = message
        }
    }

    private func openMusinsa() {
        guard let url = URL(string: "https://musinsa.onelink.me/PvkC/7egjf3sd") else {
            return
        }

        UIApplication.shared.open(url)
    }
}

private struct CompareStartRow: View {
    let title: String
    var subtitle: String?
    let systemImage: String
    let isPlaceholder: Bool
    var placeholderText: String = "상품추가"
    var actionText: String?
    var isEnabled: Bool = true
    var isProminent: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(isProminent ? Color(.systemBackground) : .primary)
                    .frame(width: 34, height: 34)
                    .background(isProminent ? Color.black : .primary.opacity(0.06), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .fitMatchActionText()
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if let actionText {
                    Text(actionText)
                        .fitMatchActionText()
                        .fitMatchInlineAction()
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(.systemBackground))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.black, in: Capsule())
                } else if isPlaceholder {
                    Text(placeholderText)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                } else {
                    Image(systemName: "chevron.right")
                        .fitMatchInlineAction()
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, isProminent ? 12 : 0)
            .padding(.vertical, 13)
            .background(
                isProminent ? Color.black.opacity(0.06) : Color.clear,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                if isProminent {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.black.opacity(0.08), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.55)
    }
}

#endif

struct RecentProductPreviewCard: View {
    enum Layout {
        case compact
        case carousel
    }

    let history: RecommendationHistory
    let isFavorite: Bool
    var layout: Layout = .compact
    let onToggleFavorite: () -> Void
    let onRecompare: () -> Void

    var body: some View {
        CardView(radius: 20, padding: cardPadding) {
            if layout == .carousel {
                VStack(alignment: .leading, spacing: 8) {
                    NavigationLink {
                        RecommendationResultView(result: history)
                    } label: {
                        carouselContent
                    }
                    .buttonStyle(.plain)

                    carouselActions
                }
            } else {
                ZStack(alignment: .topTrailing) {
                    NavigationLink {
                        RecommendationResultView(result: history)
                    } label: {
                        compactContent
                    }
                    .buttonStyle(.plain)

                    favoriteButton
                }
            }
        }
    }

    private var carouselContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            resultSummary

            ProductThumbnailView(
                imageURLString: history.product.imageURLStringForDisplay,
                category: history.product.category,
                width: 168,
                height: 78,
                cornerRadius: 15
            )

            productText
        }
    }

    private var compactContent: some View {
        HStack(alignment: .top, spacing: 14) {
            ProductThumbnailView(
                imageURLString: history.product.imageURLStringForDisplay,
                category: history.product.category,
                width: 86,
                height: 108,
                cornerRadius: 18
            )

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    productText
                    Spacer(minLength: 8)
                    Color.clear.frame(width: 34, height: 34)
                }

                HStack {
                    fitSummary
                    Spacer()
                    recompareButton
                }
            }
        }
    }

    private var cardPadding: CGFloat {
        switch layout {
        case .compact:
            18
        case .carousel:
            14
        }
    }

    private var productText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(history.product.brand?.name ?? history.product.sourceDisplayName)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(history.product.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var fitSummary: some View {
        let decision = history.sizeComparisonDecision
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(decision.sizeTitle) \(history.recommendedSizeForDisplay)")
                .font(.subheadline.weight(.bold))
            Text("\(decision.scoreTitle) \(decision.scoreText)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var resultSummary: some View {
        let decision = history.sizeComparisonDecision
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(decision.sizeTitle)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(history.recommendedSizeForDisplay)
                    .font(.title3.weight(.black))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(decision.scoreTitle)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(decision.scoreText)
                    .font(.title2.weight(.black))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(9)
    }

    private var carouselActions: some View {
        HStack(spacing: 8) {
            Button(action: onToggleFavorite) {
                Label(isFavorite ? "관심 해제" : "관심", systemImage: isFavorite ? "heart.fill" : "heart")
                    .fitMatchActionText()
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isFavorite ? .red : .secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(isFavorite ? Color.red.opacity(0.06) : Color.clear, in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(isFavorite ? Color.red.opacity(0.16) : Color.primary.opacity(0.12), lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)

            Button(action: onRecompare) {
                Text("다시 비교")
                    .fitMatchActionText()
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(.systemBackground))
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(history.product.sourceURLString == nil)
            .opacity(history.product.sourceURLString == nil ? 0.45 : 1)
        }
    }

    private var favoriteButton: some View {
        Button(action: onToggleFavorite) {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.headline.weight(.semibold))
                .foregroundStyle(isFavorite ? .red : .primary)
                .frame(width: 34, height: 34)
                .background(.regularMaterial, in: Circle())
        }
        .buttonStyle(.plain)
    }

    private var recompareButton: some View {
        Button(action: onRecompare) {
            Text("다시 비교")
                .fitMatchActionText()
                .font(.caption.weight(.bold))
                .foregroundStyle(Color(.systemBackground))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.primary, in: Capsule())
        }
        .buttonStyle(.plain)
        .fitMatchInlineAction()
        .disabled(history.product.sourceURLString == nil)
        .opacity(history.product.sourceURLString == nil ? 0.45 : 1)
    }
}
