import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatchDiscoveryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ id: String, shop: FitMatchDiscovery.Shop,
                      kind: String, stock: FitMatchDiscovery.Stock = .inStock) -> FitMatchDiscovery.Item {
        let page: URL
        switch shop {
        case .musinsa: page = URL(string: "https://www.musinsa.com/products/854337")!
        case .zara: page = URL(string: "https://www.zara.com/kr/ko/p08618829.html")!
        case .uniqlo: page = URL(string: "https://www.uniqlo.com/kr/ko/products/E422992-000/00")!
        }
        return .init(id: id, familyID: id, shop: shop, name: id, brand: shop.title, url: page,
                     imageURL: nil, category: .top, features: .init(kind: kind, fit: "regular", style: "minimal"),
                     price: 19_900, stock: stock, checkedAt: now)
    }

    private func signal(_ item: FitMatchDiscovery.Item, kind: FitMatchDiscovery.SignalKind, age: TimeInterval = 0) -> FitMatchDiscovery.Signal {
        .init(id: item.id, familyID: item.familyID, name: item.name,
              features: item.features, kind: kind, at: now.addingTimeInterval(-age))
    }

    @Test func realCatalogUsesDistinctOfficialRetailerDestinations() throws {
        let products = FitMatchDiscoveryCatalog.initial
        #expect(Set(products.map(\.shop)) == Set(FitMatchDiscovery.Shop.allCases))
        #expect(Set(products.map(\.id)).count == products.count)
        #expect(Set(products.map(\.familyID)).count == products.count)
        for product in products {
            #expect(product.shop.familyID(of: product.url) == product.familyID)
            #expect(product.price == nil)
            #expect(product.stock == .unknown)
        }
    }

    @Test func latestOpenedStyleReshapesTheRecentSectionAndExcludesSeenItems() throws {
        let shirt = item("shirt-open", shop: .zara, kind: "shirt")
        let tee = item("tee-open", shop: .musinsa, kind: "tee")
        let similarShirt = item("shirt-new", shop: .musinsa, kind: "shirt")
        let similarTee = item("tee-new", shop: .uniqlo, kind: "tee")
        let products = [shirt, tee, similarShirt, similarTee]
        let history = [signal(shirt, kind: .view, age: 60), signal(tee, kind: .view, age: 1_800)]
        let initial = FitMatchDiscovery.feed(items: products, signals: history, now: now)
        #expect(initial.anchorName == shirt.name)
        #expect(initial.recent.map(\.id) == [similarShirt.id])
        let next = FitMatchDiscovery.feed(items: products, signals: history + [signal(tee, kind: .view)], now: now)
        #expect(next.anchorName == tee.name)
        #expect(next.recent.map(\.id) == [similarTee.id])
        #expect(!(next.recent + next.taste).map(\.id).contains(tee.id))
    }

    @Test func ownedAndComparedPrioritizePreferencesWhenNoRecentViewExists() {
        let owned = item("owned", shop: .zara, kind: "tee")
        let compared = item("compared", shop: .zara, kind: "tee")
        let similar = item("best", shop: .uniqlo, kind: "tee")
        let other = item("unrelated", shop: .uniqlo, kind: "shirt")
        let signals = [signal(owned, kind: .owned), signal(compared, kind: .comparison)]
        let feed = FitMatchDiscovery.feed(items: [owned, compared, other, similar], signals: signals, now: now)
        #expect(feed.recent.isEmpty)
        #expect(feed.taste.first?.id == similar.id)
        #expect(feed.taste.first?.reason == "비교 기록과 비슷한 레귤러 핏")
        #expect(feed.highlights?.contains("베이직 스타일") == true)
    }

    @Test func oldViewsDuplicatesAndFutureTimestampsDoNotPerturbTheFeed() {
        let origin = item("viewed", shop: .zara, kind: "tee")
        let compare = item("recent-other", shop: .uniqlo, kind: "shirt")
        let products = [origin, compare, item("new-tee", shop: .musinsa, kind: "tee")]
        let signals = [signal(origin, kind: .view, age: 120)]
        let clean = FitMatchDiscovery.feed(items: products, signals: signals, now: now)
        let extra = Array(repeating: signals[0], count: 50) + [
            signal(compare, kind: .view, age: 15 * 86_400), signal(compare, kind: .view, age: -1)
        ]
        let updated = FitMatchDiscovery.feed(items: products, signals: signals + extra, now: now)
        #expect(clean.anchorName == updated.anchorName)
        #expect(clean.recent == updated.recent)
        #expect(clean.taste == updated.taste)
    }

    @Test func anyUnknownOrExpiredOfferIsNeverDisplayedAsInStock() {
        let inStock = item("good", shop: .zara, kind: "tee")
        let unavailable = item("sold-out", shop: .uniqlo, kind: "tee", stock: .soldOut)
        let available = FitMatchDiscovery.feed(items: [inStock, unavailable], signals: [], now: now)
        #expect(available.taste.map(\.id) == [inStock.id])
        let later = FitMatchDiscovery.feed(items: [inStock, unavailable], signals: [], now: now.addingTimeInterval(901))
        #expect(later.taste.count == 2)
        #expect(later.taste.allSatisfy { $0.item.stock == .unknown && $0.item.price == nil })
    }

    @Test func recentStorageIsIsolatedByOwnerAndDoesNotCachePriceOrStock() throws {
        let namespace = "fitmatch.discovery.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: namespace))
        defer { defaults.removePersistentDomain(forName: namespace) }
        let store = FitMatchDiscoveryRecentStore(defaults: defaults, namespace: "qa-tests")
        let first = UUID()
        let other = UUID()
        let card = item("opened", shop: .zara, kind: "tee")
        store.record(card, owner: nil, now: now)
        store.record(card, owner: first, now: now)
        store.record(card, owner: first, now: now.addingTimeInterval(1))
        let rows = store.entries(owner: first, now: now.addingTimeInterval(1))
        #expect(rows.count == 1)
        #expect(rows[0].item.price == nil && rows[0].item.stock == .unknown)
        #expect(store.entries(owner: other, now: now).isEmpty)
        #expect(store.entries(owner: nil, now: now).isEmpty)
        let production = FitMatchDiscoveryRecentStore(defaults: defaults, namespace: "prod-tests")
        #expect(production.entries(owner: first, now: now).isEmpty)
        store.clear(owner: first)
        #expect(store.entries(owner: first, now: now).isEmpty)
    }

    @Test func zaraUsesSelectedKoreanPriceAndOnlyMatchingVariantInventory() throws {
        let item = try #require(FitMatchDiscoveryCatalog.initial.first { $0.id == "08618829" })
        let html = #"""
        <script>zara.analyticsData = {"productId":589824701,"productRef":"08618829-330","catentryId":589824734,"currency":"KRW","mainPrice":35900};</script>
        <script type="application/ld+json">{"productGroupID":"08618829","hasVariant":[
        {"sku":"589824734-330-1","offers":{"priceCurrency":"KRW","price":"359","availability":"https://schema.org/OutOfStock"}},
        {"sku":"589824734-330-2","offers":{"priceCurrency":"KRW","price":"359","availability":"https://schema.org/InStock"}},
        {"sku":"589824735-250-1","offers":{"priceCurrency":"KRW","price":"599","availability":"https://schema.org/InStock"}}
        ]}</script>
        """#
        let correct = try #require(FitMatchDiscoveryCatalog.zaraOffer(in: html, finalURL: item.url, for: item))
        #expect(correct.price == 35_900)
        #expect(correct.stock == .inStock)
        let noKRW = html.replacingOccurrences(of: #""currency":"KRW""#, with: #""currency":"USD""#)
        #expect(FitMatchDiscoveryCatalog.zaraOffer(in: noKRW, finalURL: item.url, for: item)?.price == nil)
        let wrongOffer = html.replacingOccurrences(of: "589824734-330-2", with: "589824735-250-2")
        #expect(FitMatchDiscoveryCatalog.zaraOffer(in: wrongOffer, finalURL: item.url, for: item)?.stock == .soldOut)
    }

    @Test func inactiveClosetSnapshotsDoNotAffectTaste() {
        let item = UserFit(sourceName: "직접 입력", brandName: "예시", gender: .unisex,
            productName: "코튼 셔츠", category: .top, detailCategory: .shirt, sizeName: "M",
            measurements: GarmentMeasurements(shoulder: 45, chest: 54, totalLength: 70, sleeveLength: 24),
            fitMemo: "", satisfaction: 5, isRepresentative: false)
        #expect(FitMatchDiscovery.interests(closet: [item], history: []).count == 1)
        item.markAsDeletedClosetItem()
        #expect(FitMatchDiscovery.interests(closet: [item], history: []).isEmpty)
    }
}

extension FitMatchDiscoveryTests {
    @Test func sharedAIRejectsWrongActionInvalidOrRepeatedIndices() throws {
        let rows = (0..<4).map { FitMatchAI.Row(label: "상의", value: Double($0)) }
        let advice = FitMatchAI.Request(action: "compare", rows: rows)
        let picks = FitMatchAI.Request(action: "recommend", rows: rows)
        #expect(try FitMatchAI.validated(.init(action: "compare", indices: [2,1]), for: advice) == [2,1])
        #expect(try FitMatchAI.validated(.init(action: "recommend", indices: [1,2,3]), for: picks) == [1,2,3])
        for bad in [[1,1], [-1,0], [0,4], [0], [0,1,2]] {
            #expect(throws: FitMatchAI.Failure.self) {
                try FitMatchAI.validated(.init(action: "compare", indices: bad), for: advice)
            }
        }
        #expect(throws: FitMatchAI.Failure.self) {
            try FitMatchAI.validated(.init(action: "recommend", indices: [1,2]), for: advice)
        }
    }
}
