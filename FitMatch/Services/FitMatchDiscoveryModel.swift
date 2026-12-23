import Combine
import Foundation

/// Stores only the official product card that was deliberately opened on this
/// device. Session identity is required for every read and write.
@MainActor
final class FitMatchDiscoveryRecentStore: ObservableObject {
    struct Entry: Codable {
        let item: FitMatchDiscovery.Item
        let viewedAt: Date
    }

    static let shared = FitMatchDiscoveryRecentStore()
    private let defaults: UserDefaults
    private let namespace: String

    init(defaults: UserDefaults = .standard, namespace: String? = nil) {
        self.defaults = defaults
        self.namespace = namespace ?? FitMatchSupabaseConfiguration.live()?.url.host()
            ?? Bundle.main.bundleIdentifier ?? "fitmatch"
    }

    func entries(owner: UUID?, now: Date = .now) -> [Entry] {
        guard let owner, let bytes = defaults.data(forKey: key(for: owner)),
              let entries = try? JSONDecoder().decode([Entry].self, from: bytes) else { return [] }
        return entries.filter {
            FitMatchDiscovery.SignalKind.view.weight(age: now.timeIntervalSince($0.viewedAt)) != nil
                && FitMatchDiscovery.Shop.retailer(for: $0.item.url) == $0.item.shop
        }
    }

    func record(_ item: FitMatchDiscovery.Item, owner: UUID?, now: Date = .now) {
        guard let owner, FitMatchDiscovery.Shop.retailer(for: item.url) == item.shop,
              item.name.isEmpty == false, item.familyID.isEmpty == false else { return }
        var revised = entries(owner: owner, now: now).filter { $0.item.familyID != item.familyID }
        // Prices and stock are never restored from a previously viewed item.
        revised.insert(Entry(item: item.withoutCommerce(), viewedAt: now), at: 0)
        guard let data = try? JSONEncoder().encode(Array(revised.prefix(40))) else { return }
        objectWillChange.send()
        defaults.set(data, forKey: key(for: owner))
    }

    func clear(owner: UUID?) {
        guard let owner else { return }
        objectWillChange.send()
        defaults.removeObject(forKey: key(for: owner))
    }

    func record(_ product: ShoppingProductViewModel, owner: UUID?) {
        guard product.hasLoadedProductInfo,
              let url = URL(string: product.productCanonicalURLString ?? product.productURL),
              let shop = FitMatchDiscovery.Shop.retailer(for: url),
              let family = shop.familyID(of: url),
              let retainedURL = shop.retainedProductURL(url) else { return }
        let item = FitMatchDiscovery.Item(
            id: family, familyID: family, shop: shop, name: product.productName,
            brand: product.brand, url: retainedURL, imageURL: product.productImageURLString,
            category: product.category,
            features: .observed(name: product.productName, detail: product.detailCategory,
                                colorName: product.productMetadata.checkedColorName),
            price: nil, stock: .unknown, checkedAt: nil
        )
        record(item, owner: owner)
    }

    private func key(for owner: UUID) -> String {
        "fitmatch.discovery.recent.v1.\(namespace).\(owner.uuidString)"
    }
}

@MainActor
final class FitMatchDiscoveryModel: ObservableObject {
    @Published private(set) var items: [FitMatchDiscovery.Item]
    @Published private(set) var isLoading = false
    @Published private(set) var didFail = false
    @Published private var openedOffer: FitMatchDiscovery.Item?

    private var refreshedAt: Date?
    private var recentObserver: AnyCancellable?
    private let store: FitMatchDiscoveryRecentStore

    init(store: FitMatchDiscoveryRecentStore = .shared) {
        self.store = store
        #if DEBUG
        if Self.isUITesting {
            self.items = Self.testItems()
        } else {
            self.items = FitMatchDiscoveryCatalog.initial
        }
        #else
        self.items = FitMatchDiscoveryCatalog.initial
        #endif
        recentObserver = store.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    func load(force: Bool = false) async {
        #if DEBUG
        if Self.isUITesting { return }
        #endif
        guard !isLoading, force || (refreshedAt.map({ Date.now.timeIntervalSince($0) > 300 }) ?? true) else { return }
        isLoading = true
        defer { isLoading = false }
        let refreshed = await FitMatchDiscoveryCatalog.refresh(items)
        guard !Task.isCancelled else { return }
        let now = Date.now
        items = refreshed.map { $0.commerce(at: now) }
        refreshedAt = now
        didFail = items.allSatisfy { $0.checkedAt == nil }

        let tags = await FitMatchDiscoveryCatalogAI.styleTags(for: items)
        guard !Task.isCancelled, !tags.isEmpty else { return }
        items = items.map { item in
            var enriched = item
            enriched.features.style = item.features.style ?? tags[item.id]
            return enriched
        }
    }

    func feed(owner: UUID?, closet: [UserFit], history: [RecommendationHistory], shop: FitMatchDiscovery.Shop?) -> FitMatchDiscovery.Feed {
        let now = Date.now
        let local = owner.map { _ in FitMatchDiscovery.interests(closet: closet, history: history) } ?? []
        let views = store.entries(owner: owner, now: now).map {
            FitMatchDiscovery.Signal(id: $0.item.id, familyID: $0.item.familyID, name: $0.item.name,
                                     features: $0.item.features, kind: .view, at: $0.viewedAt)
        }
        return FitMatchDiscovery.feed(items: items, signals: local + views, shop: shop, now: now)
    }

    func recordView(_ item: FitMatchDiscovery.Item, owner: UUID?) {
        store.record(item, owner: owner)
    }

    func detailItem(_ selected: FitMatchDiscovery.Item) -> FitMatchDiscovery.Item {
        let current = [openedOffer, items.first(where: { $0.id == selected.id && $0.url == selected.url }), selected]
            .compactMap { $0 }
            .filter { $0.id == selected.id && $0.url == selected.url }
            .max { ($0.checkedAt ?? .distantPast) < ($1.checkedAt ?? .distantPast) } ?? selected
        return current.commerce(at: .now)
    }

    func refreshOpened(_ selected: FitMatchDiscovery.Item, isCurrentOwner: () -> Bool) async {
        #if DEBUG
        if Self.isUITesting { return }
        #endif
        guard isCurrentOwner() else { return }
        let current = detailItem(selected)
        if let checked = current.checkedAt, Date.now.timeIntervalSince(checked) < 300,
           current.price != nil && current.stock != .unknown { return }
        let loaded = await FitMatchDiscoveryCatalog.refreshOpened(current)
        guard !Task.isCancelled, isCurrentOwner(), loaded.checkedAt != nil else { return }
        openedOffer = loaded
        if let index = items.firstIndex(where: { $0.id == loaded.id && $0.url == loaded.url }) {
            items[index] = loaded
        }
    }

    func recent(owner: UUID?) -> [FitMatchDiscovery.Item] {
        // A same-family sibling can be a different colour/offer. Do not
        // transfer its current commerce values to the product viewed.
        store.entries(owner: owner).map { detailItem($0.item) }
    }

    #if DEBUG
    private static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-fitmatchUITesting") }

    private static func testItems() -> [FitMatchDiscovery.Item] {
        func item(_ id: String, _ shop: FitMatchDiscovery.Shop, _ title: String,
                  _ kind: String, _ url: String) -> FitMatchDiscovery.Item {
            FitMatchDiscovery.Item(
                id: id, familyID: "\(shop.rawValue):\(id)", shop: shop, name: title,
                brand: shop.title, url: URL(string: url)!, imageURL: nil, category: .top,
                features: .init(kind: kind, fit: "relaxed", style: "minimal", fabric: "cotton"),
                price: 39_900, stock: .inStock, checkedAt: .now
            )
        }
        return [
            item("854337", .musinsa, "릴렉스 핏 옥스포드 셔츠", "shirt", "https://www.musinsa.com/products/854337"),
            item("3210261", .musinsa, "릴렉스 핏 크루 넥 반팔 티셔츠", "tee", "https://www.musinsa.com/products/3210261"),
            item("qa-fixture-shirt", .zara, "코튼 셔츠", "shirt", "https://www.zara.com/kr/ko/p04424807.html"),
            item("qa-fixture-tee", .uniqlo, "크루넥 티셔츠", "tee", "https://www.uniqlo.com/kr/ko/products/E422992-000/00")
        ]
    }
    #endif
}
