import Combine
import Foundation

/// Stores only the official product card that was deliberately opened on this
/// device. Session identity is required for every read and write.
@MainActor
final class FitMatchDiscoveryRecentStore: ObservableObject {
    struct Entry: Codable {
        let item: FitMatchDiscovery.Item
        let viewedAt: Date
        var visits: [Date]? = nil
        var observedPriceBand: Int? = nil
        var observedPriceAt: Date? = nil

        func recentPriceBand(now: Date) -> Int? {
            guard let observedPriceAt, (0...7 * 86_400).contains(now.timeIntervalSince(observedPriceAt))
            else { return nil }
            return observedPriceBand
        }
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
        let existing = entries(owner: owner, now: now)
        let prior = existing.first { $0.item.familyID == item.familyID }
        var revised = existing.filter { $0.item.familyID != item.familyID }
        var visits = (prior?.visits ?? prior.map { [$0.viewedAt] } ?? []).filter {
            FitMatchDiscovery.SignalKind.view.weight(age: now.timeIntervalSince($0)) != nil
        }.sorted(by: >)
        // SwiftUI may mount one detail several times. Count intentional revisits
        // separated by at least twenty minutes and cap the evidence at four.
        if visits.first.map({ now.timeIntervalSince($0) >= 1_200 }) ?? true {
            visits.insert(now, at: 0)
        }
        let commerce = item.commerce(at: now)
        let observedBand = FitMatchDiscovery.ShoppingTraits.priceBand(for: commerce.price)
        let priorBand = prior.flatMap { $0.item.url == item.url ? $0.recentPriceBand(now: now) : nil }
        // A band is a past shopping signal. The retained card always strips
        // price, stock and verification date so they cannot be displayed.
        revised.insert(Entry(item: item.withoutCommerce(), viewedAt: visits.first ?? now, visits: Array(visits.prefix(4)),
                             observedPriceBand: observedBand ?? priorBand,
                             observedPriceAt: observedBand == nil ? prior?.observedPriceAt : commerce.checkedAt), at: 0)
        guard let data = try? JSONEncoder().encode(Array(revised.prefix(40))) else { return }
        objectWillChange.send()
        defaults.set(data, forKey: key(for: owner))
    }

    func clear(owner: UUID?) {
        guard let owner else { return }
        objectWillChange.send()
        defaults.removeObject(forKey: key(for: owner))
        defaults.removeObject(forKey: key(for: owner) + ".intent")
        defaults.removeObject(forKey: key(for: owner) + ".completed")
    }

    func record(_ product: ShoppingProductViewModel, owner: UUID?) {
        capture(product, owner: owner, completed: false)
    }

    func feedback(owner: UUID?, now: Date) -> ShoppingFeedback? {
        guard let owner else { return nil }
        let k = key(for: owner) + ".intent"
        guard let data = defaults.data(forKey: k),
              let value = try? JSONDecoder().decode(ShoppingFeedback.self, from: data) else { return nil }
        guard value.active(now) else {
            if now >= value.expiresAt { defaults.removeObject(forKey: k) }
            return nil
        }
        return value
    }

    func choose(_ target: ShoppingTarget?, owner: UUID, action: ShoppingFeedback.Action, now: Date) {
        let k = key(for: owner) + ".intent"
        if let target {
            guard target.valid, let data = try? JSONEncoder().encode(
                ShoppingFeedback(target: target, action: action, createdAt: now)) else { return }
            defaults.set(data, forKey: k)
        } else { defaults.removeObject(forKey: k) }
        objectWillChange.send()
    }

    func completions(owner: UUID?, now: Date) -> [Entry] {
        guard let owner, let data = defaults.data(forKey: key(for: owner) + ".completed"),
              let values = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return values.filter {
            $0.item.shop == FitMatchDiscovery.Shop.retailer(for: $0.item.url) &&
            $0.item.familyID == $0.item.shop.familyID(of: $0.item.url) &&
            FitMatchDiscovery.SignalKind.comparison.weight(age: now.timeIntervalSince($0.viewedAt)) != nil
        }
    }

    func recordCompletion(_ product: ShoppingProductViewModel, owner: UUID) {
        #if FITMATCH_QA
        guard FitMatchAIDiagnostics.shared.owner == owner else { return }
        #endif
        capture(product, owner: owner, completed: true)
    }

    private func capture(_ product: ShoppingProductViewModel, owner: UUID?, completed: Bool) {
        guard product.hasLoadedProductInfo,
              let url = URL(string: product.productCanonicalURLString ?? product.productURL),
              let shop = FitMatchDiscovery.Shop.retailer(for: url),
              let family = shop.familyID(of: url),
              let retainedURL = shop.retainedProductURL(url) else { return }
        let price = product.productMetadata.currencyCode?.uppercased() == "KRW"
            ? product.productMetadata.finalPrice : nil
        let item = FitMatchDiscovery.Item(
            id: family, familyID: family, shop: shop, name: product.productName,
            brand: product.brand, url: retainedURL, imageURL: product.productImageURLString,
            category: product.category,
            features: .observed(name: product.productName, detail: product.detailCategory,
                                colorName: product.productMetadata.checkedColorName),
            price: price, stock: .unknown, checkedAt: price.map { _ in .now }
        )
        if completed, let owner {
            let now = Date.now
            let entries = [Entry(item: item.withoutCommerce(), viewedAt: now)] +
                completions(owner: owner, now: now).filter { $0.item.familyID != family }
            if let data = try? JSONEncoder().encode(Array(entries.prefix(40))) {
                defaults.set(data, forKey: key(for: owner) + ".completed")
                objectWillChange.send()
            }
            return
        }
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

    @Published private(set) var watched: [String: FitMatchOfferWatch.Record] = [:]
    private var watchOwner: UUID?
    private let watch = FitMatchOfferWatch()
    private var styleCheckDate: Date?

    func bindSavedOffers(owner: UUID?) {
        if owner != watchOwner { watched = [:] }
        watchOwner = owner
        guard let owner else { return }
        let next = watch.update(items, favorites: FavoriteProductStore.shared.urls, owner: owner)
        if next != watched { watched = next }
    }

    func markOfferRead(_ item: FitMatchDiscovery.Item, owner: UUID) {
        guard owner == watchOwner, watched[item.url.absoluteString]?.unread != nil else { return }
        watched = watch.update([item], favorites: FavoriteProductStore.shared.urls, owner: owner, read: item.url)
    }

    func currentNotices(now: Date = .now) -> [String: FitMatchOfferWatch.Change] {
        var result: [String: FitMatchOfferWatch.Change] = [:]
        for item in items {
            let url = item.url.absoluteString
            let fresh = item.commerce(at: now)
            guard let notice = watched[url]?.unread, fresh.stock == .inStock,
                  notice.reduction == nil || fresh.price == notice.price else { continue }
            result[url] = notice
        }
        return result
    }

    func savedOffers(shop: FitMatchDiscovery.Shop?, now: Date = .now) -> [FitMatchDiscovery.Pick] {
        let favorites = FavoriteProductStore.shared
        let notices = currentNotices(now: now)
        return items.filter {
            (shop == nil || $0.shop == shop) && favorites.isFavorite($0.url.absoluteString)
        }.sorted {
            let lhs = notices[$0.url.absoluteString]?.date
            let rhs = notices[$1.url.absoluteString]?.date
            if lhs != rhs { return (lhs ?? .distantPast) > (rhs ?? .distantPast) }
            return (favorites.savedAt($0.url.absoluteString) ?? .distantPast) >
                   (favorites.savedAt($1.url.absoluteString) ?? .distantPast)
        }.map { item in
            let url = item.url.absoluteString
            return .init(item: item.commerce(at: now), reason: notices[url]?.message)
        }
    }
    private var offerRefresh: Task<Void, Never>?
    private var recentObserver: AnyCancellable?
    private let store: FitMatchDiscoveryRecentStore

    @Published var selectedShop: FitMatchDiscovery.Shop?
    private var favoriteObserver: AnyCancellable?
    private var lastProfile: ProfileCache?

    @Published private var catalogStyles: [String: String] = [:]
    #if FITMATCH_QA
    let shadow = ShoppingShadow()
    private var shadowObserver: AnyCancellable?
    func interpretation(_ snapshot: ShoppingInsight, owner: UUID?) -> ShoppingAggregate.Answer? {
        shadow.answer(owner: owner, input: snapshot.aggregate, now: .now)
    }
    #else
    func interpretation(_ snapshot: ShoppingInsight, owner: UUID?) -> ShoppingAggregate.Answer? { nil }
    #endif
    private var styleRequestRevision = UUID()

    private struct ProfileCache {
        let owner: UUID?
        let stamps: [Stamp]
        let garments: [FitMatchTasteProfile.Garment]
        let snapshot: ShoppingInsight
        let signals: [FitMatchDiscovery.ShoppingSignal]
    }
    private struct Stamp: Equatable {
        let id: UUID
        let updated: Date
        let rating: FitMatchClosetWearFeedback
    }
    func choose(_ target: ShoppingTarget?, owner: UUID, action: ShoppingFeedback.Action = .choose, now: Date = .now) {
        #if FITMATCH_QA
        guard owner == FitMatchAIDiagnostics.shared.owner else { return }
        #endif
        store.choose(target, owner: owner, action: action, now: now)
        invalidateQAProfile()
    }
    func refreshTime() {
        objectWillChange.send()
    }

    init(store: FitMatchDiscoveryRecentStore? = nil) {
        let store = store ?? .shared
        self.store = store
        #if DEBUG
        if Self.usesFixtureOffers {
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
        #if FITMATCH_QA
        shadowObserver = shadow.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        #endif
        favoriteObserver = FavoriteProductStore.shared.$urls.dropFirst().sink { [weak self] urls in
            guard let self else { return }
            self.objectWillChange.send()
            // Published sends before assignment; use this selection, not the previous value.
            if let owner = self.watchOwner {
                self.watched = self.watch.update(self.items, favorites: urls, owner: owner)
            }
        }
    }

    func applyOffer(_ loaded: FitMatchDiscovery.Item) {
        guard let index = items.firstIndex(where: { $0.id == loaded.id && $0.url == loaded.url }) else { return }
        // A detail screen may have received a newer offer during this request.
        let current = items[index].commerce(at: .now)
        if let date = current.checkedAt {
            let received = loaded.checkedAt ?? .distantPast
            let addsSizeInventory = date == received && current.sizeInventory == nil && loaded.sizeInventory != nil
            if date >= received && !addsSizeInventory { return }
        }
        guard items[index] != loaded else { return }
        items[index] = loaded
        if let owner = watchOwner, FavoriteProductStore.shared.isFavorite(loaded.url.absoluteString) {
            watched = watch.update([loaded], favorites: FavoriteProductStore.shared.urls, owner: owner)
        }
    }

    func refreshOffers(force: Bool = false) async {
        #if DEBUG
        if Self.usesFixtureOffers { return }
        #endif
        // Home and discovery share this catalog. Switching tabs must not cancel
        // the retailer requests that the destination is about to display.
        if let offerRefresh {
            await offerRefresh.value
            return
        }
        let needsRefresh = items.contains { item in
            guard let date = item.checkedAt, item.price != nil, item.stock != .unknown else { return true }
            return !(0..<300).contains(Date.now.timeIntervalSince(date))
        }
        guard force || needsRefresh else { return }
        // Process the saved options first in each store's serial queue.
        let favorites = FavoriteProductStore.shared.urls
        let current = items.filter { favorites.contains($0.url.absoluteString) }
            + items.filter { !favorites.contains($0.url.absoluteString) }
        let task = Task { @MainActor [weak self] in
            await FitMatchDiscoveryCatalog.refresh(current, force: force) { [weak self] loaded in
                guard !Task.isCancelled else { return }
                self?.applyOffer(loaded)
            }
            guard let self else { return }
            let now = Date.now
            self.didFail = self.items.allSatisfy { $0.commerce(at: now).checkedAt == nil }
            self.offerRefresh = nil
            self.isLoading = false
        }
        offerRefresh = task
        isLoading = true
        await task.value
    }

    func load(force: Bool = false) async {
        #if DEBUG
        if Self.usesFixtureOffers { return }
        #endif
        await refreshOffers(force: force)
        guard !Task.isCancelled else { return }
        #if DEBUG
        if Self.isUITesting { return }
        #endif
        // A home-only price refresh is not a catalog style check.
        let now = Date.now
        guard force || styleCheckDate.map({ now.timeIntervalSince($0) >= 300 }) != false else { return }
        styleCheckDate = now
        await refreshCatalogStyles(bypass: false)
        if Task.isCancelled, styleCheckDate == now { styleCheckDate = nil }
    }

    func refreshCatalogStyles(bypass: Bool) async {
        #if DEBUG
        if Self.isUITesting { return }
        #endif
        #if FITMATCH_QA
        let session = FitMatchAIDiagnostics.shared.generation
        #endif
        let revision = UUID()
        styleRequestRevision = revision
        let tags = await FitMatchDiscoveryCatalogAI.styleTags(for: items, bypass: bypass)
        guard !Task.isCancelled, styleRequestRevision == revision else { return }
        #if FITMATCH_QA
        guard session == FitMatchAIDiagnostics.shared.generation else { return }
        #endif
        catalogStyles = tags
    }

    private var styledItems: [FitMatchDiscovery.Item] {
        items.map { item in
            guard let tag = catalogStyles[item.id],
                  FitMatchDiscovery.ShoppingTraits.styleLabels[tag] != nil else { return item }
            var styled = item
            let known = FitMatchDiscovery.ShoppingTraits.from(item).style
            styled.features.style = known ?? tag
            return styled
        }
    }

    func invalidateQAProfile() {
        lastProfile = nil
        objectWillChange.send()
    }

    func feed(owner: UUID?, closet: [UserFit], history: [RecommendationHistory], shop: FitMatchDiscovery.Shop?) -> FitMatchDiscovery.Feed {
        let now = Date.now
        let input = sharedInput(owner: owner, closet: closet, history: history, now: now)
        #if FITMATCH_QA
        return FitMatchDiscovery.personalizedRanking(items: styledItems, signals: input.signals, shop: shop,
                                                      recentName: input.anchor, now: now, feedback: input.snapshot.feedback?.target,
                                                      analysis: interpretation(input.snapshot, owner: owner), aggregate: input.snapshot.aggregate).feed
        #else
        return FitMatchDiscovery.personalizedRanking(items: styledItems, signals: input.signals, shop: shop,
                                                      recentName: input.anchor, now: now, feedback: input.snapshot.feedback?.target).feed
        #endif
    }

    #if FITMATCH_QA
    private func originalFeed(owner: UUID?, closet: [UserFit], history: [RecommendationHistory],
                              shop: FitMatchDiscovery.Shop?, now: Date) -> FitMatchDiscovery.Feed {
        let local = owner.map { _ in FitMatchDiscovery.interests(closet: closet, history: history) } ?? []
        let views = store.entries(owner: owner, now: now).map {
            FitMatchDiscovery.Signal(id: $0.item.id, familyID: $0.item.familyID, name: $0.item.name,
                                     features: $0.item.features, kind: .view, at: $0.viewedAt)
        }
        return FitMatchDiscovery.feed(items: items, signals: local + views, shop: shop, now: now)
    }

    #endif

    func recordView(_ item: FitMatchDiscovery.Item, owner: UUID?) {
        // A model-generated catalog tag is a provisional attribute. Retain
        // only the base card's facts for a behavioural signal.
        if let base = items.first(where: { $0.id == item.id && $0.url == item.url }) {
            store.record(detailItem(base), owner: owner)
            return
        }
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
        if Self.usesFixtureOffers { return }
        #endif
        guard isCurrentOwner() else { return }
        let current = detailItem(selected)
        if let checked = current.checkedAt, Date.now.timeIntervalSince(checked) < 300,
           current.price != nil, current.stock != .unknown,
           current.shop != .musinsa || current.stock != .inStock || current.sizeInventory != nil { return }
        let loaded = await FitMatchDiscoveryCatalog.refreshOpened(current)
        guard !Task.isCancelled, isCurrentOwner(), loaded.checkedAt != nil else { return }
        openedOffer = loaded
        applyOffer(loaded)
    }

    func recent(owner: UUID?) -> [FitMatchDiscovery.Item] {
        // A same-family sibling can be a different colour/offer. Do not
        // transfer its current commerce values to the product viewed.
        store.entries(owner: owner).map { detailItem($0.item) }
    }

    #if DEBUG
    private static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-fitmatchUITesting") }

    private static var usesFixtureOffers: Bool {
        isUITesting && !ProcessInfo.processInfo.arguments.contains("-fitmatchLiveDiscovery")
    }

    private static func testItems() -> [FitMatchDiscovery.Item] {
        func item(_ id: String, _ shop: FitMatchDiscovery.Shop, _ title: String,
                  _ kind: String, _ url: String) -> FitMatchDiscovery.Item {
            FitMatchDiscovery.Item(
                id: id, familyID: "\(shop.rawValue):\(id)", shop: shop, name: title,
                brand: shop.title, url: URL(string: url)!, imageURL: nil, category: .top,
                features: .init(kind: kind, fit: "relaxed", style: "minimal", fabric: "cotton"),
                price: 39_900, stock: .inStock, checkedAt: .now,
                discount: id == "854337" ? .init(regular: 39_900, sale: 35_990, conditional: true) : nil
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

extension FitMatchDiscoveryModel {
    private typealias Signal = FitMatchDiscovery.ShoppingSignal
    private typealias Traits = FitMatchDiscovery.ShoppingTraits

    struct SharedInput {
        let snapshot: ShoppingInsight
        let signals: [FitMatchDiscovery.ShoppingSignal]
        let anchor: String?
    }

    func sharedInput(owner: UUID?, closet: [UserFit], history: [RecommendationHistory], now: Date = .now) -> SharedInput {
        let entries = store.entries(owner: owner, now: now)
        let active = closet.filter(\.isActiveClosetItem).sorted { $0.id.uuidString < $1.id.uuidString }
        let stamps = active.map { Stamp(id: $0.id, updated: $0.updatedAt, rating: $0.wearFeedback) }
        let input = personalInput(owner: owner, closet: active, history: history, entries: entries,
                                  includeMeasurements: false, now: now)
        let feedback = store.feedback(owner: owner, now: now)
        if let cached = lastProfile, cached.owner == owner, cached.stamps == stamps, cached.signals == input.signals,
           cached.snapshot.feedback == feedback, (0..<60).contains(now.timeIntervalSince(cached.snapshot.profile.generatedAt)) {
            return SharedInput(snapshot: cached.snapshot, signals: cached.signals, anchor: entries.first?.item.name)
        }
        let previous = lastProfile.flatMap { $0.owner == owner && $0.stamps == stamps ? $0 : nil }
        let garments = previous?.garments ?? zip(active, input.signals.filter { $0.source == .owned }).map {
            FitMatchTasteProfile.Garment(item: $0.0, type: $0.1.traits.garmentType)
        }
        let profile = FitMatchTasteProfile(garments: garments, signals: input.signals, now: now,
            reusingMeasurements: previous?.snapshot.profile.measurements)
        let snapshot = ShoppingInsight(profile: profile, revision: UUID(), signals: input.signals, feedback: feedback, now: now)
        lastProfile = ProfileCache(owner: owner, stamps: stamps, garments: garments, snapshot: snapshot, signals: input.signals)
        return SharedInput(snapshot: snapshot, signals: input.signals, anchor: entries.first?.item.name)
    }

    #if FITMATCH_QA
    func diagnostics(
        owner: UUID?, closet: [UserFit], history: [RecommendationHistory],
        shop: FitMatchDiscovery.Shop? = nil
    ) -> FitMatchDiscovery.Diagnostics {
        let now = Date.now
        let input = sharedInput(owner: owner, closet: closet, history: history, now: now)
        let snapshot = input.snapshot, profile = snapshot.profile
        let baseline = originalFeed(owner: owner, closet: closet, history: history, shop: shop, now: now)
        let rules = FitMatchDiscovery.personalizedRanking(items: items, signals: input.signals, shop: shop,
                                                          recentName: input.anchor, now: now)
        let chosen = FitMatchDiscovery.personalizedRanking(items: items, signals: input.signals, shop: shop,
            recentName: input.anchor, now: now, feedback: snapshot.feedback?.target)
        let enriched = styledItems
        let classified = FitMatchDiscovery.personalizedRanking(items: enriched, signals: input.signals, shop: shop,
                                                            recentName: input.anchor, now: now, feedback: snapshot.feedback?.target)
        let applied = FitMatchDiscovery.personalizedRanking(items: enriched, signals: input.signals, shop: shop,
                    recentName: input.anchor, now: now, feedback: snapshot.feedback?.target,
                    analysis: interpretation(snapshot, owner: owner), aggregate: snapshot.aggregate)
        let interpretation = shadow.answer(owner: owner, input: snapshot.aggregate, now: .now)
        let enrichedByID = Dictionary(uniqueKeysWithValues: enriched.map { ($0.id, $0) })
        let affected = items.compactMap { base -> String? in
            guard let tag = enrichedByID[base.id]?.features.style, tag != base.features.style,
                  let label = Traits.styleLabels[tag], Traits.from(base).style == nil else { return nil }
            return "\(base.name) · \(label)"
        }
        var lines: [String] = [
            "상품 \(items.count)개 · 추천 목록 \(applied.scores.count)개 · 취향 근거 있는 후보 \(applied.matchedCount)개",
            FitMatchDiscovery.ShoppingSignal.Source.allCases.map {
                "\($0.title) \(profile.samples[$0, default: 0])건"
            }.joined(separator: " · "),
            "선택 반영 · 순서 \(rules.scores.map(\.id) == chosen.scores.map(\.id) ? "동일" : "변경")",
            "추가된 AI 스타일 \(affected.count)개 · 순서 \(chosen.scores.map(\.id) == classified.scores.map(\.id) ? "동일" : "변경")",
            "관심사 AI · 가점 \(applied.scores.filter { $0.aiDelta > 0 }.count)개 · 순서 \(classified.scores.map(\.id) == applied.scores.map(\.id) ? "동일" : "변경")",
            interpretation.map { "프로필 · " + $0.evidence.joined(separator: ", ") + " · " + $0.explanation } ?? "개인화 해석 없음",
            "카탈로그 후보의 승인 실측은 비교 시 확인"
        ]
        lines.append(contentsOf: affected)
        let excluded = applied.exclusions.sorted { $0.key < $1.key }.map {
            "\($0.key) \($0.value)개 제외"
        }
        lines.append(contentsOf: excluded)
        for row in applied.scores {
            let start = rules.scores.first { $0.id == row.id }
            let styled = classified.scores.first { $0.id == row.id }
            let explicit = chosen.scores.first { $0.id == row.id }
            let fmt: (Double) -> String = { String(format: "%.3f", $0) }
            let changes = "기존 \(fmt(start?.total ?? row.baseline)) · 선택 +\(fmt(row.feedbackDelta)) · 공개 AI \(fmt((styled?.total ?? row.total) - (explicit?.total ?? row.total))) · 관심 AI \(fmt(row.aiDelta))"
            let ranks = "순위 \(start?.rank ?? 0) → \(explicit?.rank ?? 0) → \(styled?.rank ?? 0) → \(row.rank)"
            let score = row.total.formatted(.number.precision(.fractionLength(3)))
            let sources = Signal.Source.allCases.compactMap { source in
                row.contributions[source].map { "\(source.title) \($0.formatted(.number.precision(.fractionLength(3))))" }
            }.joined(separator: " / ")
            let diversity = row.diversityDeduction.formatted(.number.precision(.fractionLength(3)))
            let availability = row.availability.formatted(.number.precision(.fractionLength(3)))
            let description = "\(row.rank)위 \(row.pick.item.name) · 점수 \(score) · 재고 \(availability) · 다양성 차감 \(diversity)"
                + "\n\(changes)\n\(ranks)"
                + (sources.isEmpty ? "" : " · \(sources)")
                + (row.pick.reason.map { " · \($0)" } ?? "")
            lines.append(description)
        }
        return .init(catalogCount: items.count, profile: profile, profileLines: [
                        snapshot.profileVersion + " · " + snapshot.inputRevision.uuidString.prefix(8),
                        "열람 상품 \(snapshot.views)개 · 방문 \(snapshot.visits)회",
                        snapshot.feedback.map { "직접 선택 · " + $0.target.title } ?? "직접 선택 없음"
                     ] + profile.lines,
                     shoppingLines: lines, baselineOrder: (baseline.recent + baseline.taste).map(\.item.name),
                     rulesOrder: rules.scores.map(\.pick.item.name), appliedOrder: applied.scores.map(\.pick.item.name),
                     feedbackOrder: chosen.scores.map(\.pick.item.name), publicOrder: classified.scores.map(\.pick.item.name))
    }

    #endif

    private func personalInput(
        owner: UUID?, closet: [UserFit], history: [RecommendationHistory],
        entries: [FitMatchDiscoveryRecentStore.Entry], includeMeasurements: Bool = true, now: Date
    ) -> (garments: [FitMatchTasteProfile.Garment], signals: [Signal]) {
        // ContentView has checked the owning account of the SwiftData cache
        // before mounting the tabs. Device view events have their own owner key.
        guard owner != nil else { return ([], []) }
        var garments: [FitMatchTasteProfile.Garment] = []
        var signals = entries.map { row in
            Signal(source: .view, familyID: row.item.familyID,
                   traits: .from(row.item.withoutCommerce(), priceBand: row.recentPriceBand(now: now)),
                   at: row.viewedAt, repeats: row.visits?.filter {
                       FitMatchDiscovery.SignalKind.view.weight(age: now.timeIntervalSince($0)) != nil
                   }.count ?? 1)
        }
        for item in closet where item.isActiveClosetItem {
            let url = retailerURL(item.sourceProduct?.sourceURLString)
            let title = item.sourceProduct?.name ?? item.productName
            let observed = FitMatchDiscovery.Features.observed(name: title, detail: item.detailCategory,
                                                                colorName: item.sourceProduct?.checkedColorName)
            let traits = Traits.from(category: item.category, name: title, initial: observed,
                                     detail: item.detailCategory,
                                     brand: Traits.publicBrand(item.sourceProduct?.brand?.name, shop: url?.shop))
            let fit = item.wearFeedback
            if includeMeasurements { garments.append(.init(item: item, type: traits.garmentType)) }
            signals.append(.init(source: .owned, familyID: url?.family, traits: traits, at: item.createdAt))
            if fit.comfort == .good {
                signals.append(.init(source: .goodFit, familyID: url?.family, traits: traits,
                                     at: item.createdAt, actualFit: fit.fit))
            }
        }
        for record in history {
            let rawURL = record.productURLStringSnapshot ?? record.product.sourceURLString
            let url = retailerURL(rawURL)
            let favorite = FavoriteProductStore.shared.isFavorite(rawURL)
                || FavoriteProductStore.shared.isFavorite(record.product.sourceURLString)
            guard favorite || record.comparisonStatus == .confirmed else { continue }
            guard url != nil else { continue }
            let title = record.productNameSnapshot ?? record.product.name
            let observed = FitMatchDiscovery.Features.observed(name: title, detail: record.productDetailCategory,
                                                                colorName: record.selectedColorNameSnapshot)
            let price = record.currencyCodeSnapshot?.uppercased() == "KRW" ? record.finalPriceSnapshot : nil
            let traits = Traits.from(category: record.product.category, name: title, initial: observed,
                                     detail: record.productDetailCategory,
                                     brand: Traits.publicBrand(record.productBrandNameSnapshot, shop: url?.shop),
                                     priceBand: Traits.priceBand(for: price))
            if record.comparisonStatus == .confirmed {
                signals.append(.init(source: .comparison, familyID: url?.family, traits: traits, at: record.createdAt))
            }
            if favorite {
                // Do not date a bookmark from the original comparison.
                let saved = FavoriteProductStore.shared.savedAt(rawURL)
                    ?? FavoriteProductStore.shared.savedAt(record.product.sourceURLString)
                signals.append(.init(source: .favorite, familyID: url?.family, traits: traits, at: saved ?? .distantPast))
            }
        }
        for row in entries {
            guard let date = FavoriteProductStore.shared.savedAt(row.item.url.absoluteString) else { continue }
            signals.append(.init(source: .favorite, familyID: row.item.familyID, traits: .from(row.item), at: date))
        }
        var seen = Set<String>()
        signals = signals.filter { signal in
            guard let id = signal.familyID, [.comparison, .favorite].contains(signal.source) else { return true }
            return seen.insert(signal.source.rawValue + id).inserted
        }
        for event in store.completions(owner: owner, now: now) {
            let key = event.item.familyID
            let direct = signals.firstIndex { $0.source == .comparison && $0.familyID == key }
            if let direct {
                if event.viewedAt.timeIntervalSince(signals[direct].at) < 1_200 { continue }
                signals.remove(at: direct)
            }
            signals.append(.init(source: .comparison, familyID: key, traits: .from(event.item),
                                 at: event.viewedAt, automatic: true))
        }
        return (garments, signals)
    }

    private func retailerURL(_ text: String?) -> (shop: FitMatchDiscovery.Shop, family: String)? {
        guard let url = text.flatMap(URL.init(string:)), let shop = FitMatchDiscovery.Shop.retailer(for: url),
              let family = shop.familyID(of: url) else { return nil }
        return (shop, family)
    }
}
