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
        case .eightSeconds: page = URL(string: "https://www.ssfshop.com/8-seconds/GM0025082219627/good")!
        case .topTen: page = URL(string: "https://topten10.goodwearmall.com/product/MSG1JP1006BK/detail")!
        case .andar: page = URL(string: "https://andar.co.kr/product/detail.html?product_no=9500&item_code=P0000OBK00PV")!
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
        #expect(products.count >= 25)
        let garmentKinds = Set(products.compactMap { FitMatchDiscovery.ShoppingTraits.from($0).garmentType })
        #expect(garmentKinds.isSuperset(of: ["down", "fleece", "chino", "skirt", "training", "cardigan"]))
        #expect(Set(products.map(\.id)).count == products.count)
        #expect(Set(products.map(\.familyID)).count == products.count)
        for product in products {
            #expect(product.shop.familyID(of: product.url) == product.familyID)
            #expect(product.price == nil)
            #expect(product.stock == .unknown)
            #expect(product.sizeInventory == nil)
        }
    }

    @Test func andarRetainedURLKeepsOnlyTheOfficialProductAndSelectedSKU() throws {
        let link = try #require(URL(string:
            "https://m.andar.co.kr/product/legging/9500/?item_code=P0000OBK00PV&utm_source=share#detail"))
        let shop = FitMatchDiscovery.Shop.andar
        #expect(FitMatchDiscovery.Shop.retailer(for: link) == shop)
        #expect(shop.familyID(of: link) == "andar:9500")
        #expect(shop.retainedProductURL(link)?.absoluteString ==
            "https://andar.co.kr/product/detail.html?product_no=9500&item_code=P0000OBK00PV")
        let duplicate = try #require(URL(string: link.absoluteString.replacingOccurrences(
            of: "utm_source=share", with: "item_code=P0000OBK00RC")))
        #expect(shop.retainedProductURL(duplicate) == nil)
    }

    @Test func andarRecommendationQuoteUsesTheSelectedSKUEvenWhenAnotherSizeIsAvailable() throws {
        let entry = try #require(FitMatchDiscoveryCatalog.initial.first { $0.shop == .andar && $0.id == "9500" })
        let selectedCode = try #require(FitMatchProductURLRouting.andarItemCode(entry.url))
        let otherCode = "P0000OBK00OD"
        var metadata = ProductMetadata()
        metadata.checkedSizeName = "M"
        metadata.currencyCode = "KRW"
        metadata.structuredFacts["andar_item_code"] = selectedCode
        let measurements = GarmentMeasurements(shoulder: 0, chest: 0, totalLength: 95, sleeveLength: 0)
        let product = ParsedProductInfo(
            sourceURL: entry.url, sourceType: .officialStore, sourceName: entry.shop.title,
            brandName: entry.brand, productName: entry.name, category: .bottom, detailCategory: .longPants,
            sizes: [
                .init(name: "S", measurements: measurements, availabilityStatus: "AVAILABLE",
                      availabilityEvidence: ["item_code": otherCode]),
                .init(name: "M", measurements: measurements, availabilityStatus: "SOLD_OUT",
                      availabilityEvidence: ["item_code": selectedCode])
            ],
            productID: entry.id, price: 59_000, productMetadata: metadata
        )
        let quote = try #require(FitMatchDiscoveryCatalog.andarOffer(product: product, expectedID: entry.id,
                                                                    itemCode: selectedCode))
        #expect(quote.stock == .soldOut)
        #expect(quote.price == 59_000)
        #expect(quote.sizeInventory?.map(\.stock) == [.inStock, .soldOut])
        #expect(FitMatchDiscoveryCatalog.andarOffer(product: product, expectedID: entry.id, itemCode: otherCode) == nil)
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
        var card = item("opened", shop: .zara, kind: "tee")
        card.sizeInventory = [.init(id: "inventory", label: "M", stock: .inStock)]
        #expect(card.commerce(at: now).sizeInventory == card.sizeInventory)
        #expect(card.commerce(at: now.addingTimeInterval(901)).sizeInventory == nil)
        store.record(card, owner: nil, now: now)
        store.record(card, owner: first, now: now)
        store.record(card, owner: first, now: now.addingTimeInterval(1))
        let rows = store.entries(owner: first, now: now.addingTimeInterval(1))
        #expect(rows.count == 1)
        #expect(rows[0].item.price == nil && rows[0].item.stock == .unknown)
        #expect(rows[0].item.sizeInventory == nil)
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

    @Test func zaraUnpinnedLinkUsesVerifiedSeasonalVariantAndRealSizeSKU() throws {
        let url = try #require(URL(string: "https://www.zara.com/kr/ko/example-p02521404.html"))
        let item = FitMatchDiscovery.Item(
            id: "zara:02521404", familyID: "zara:02521404", shop: .zara, name: "오버셔츠", brand: "ZARA",
            url: url, imageURL: nil, category: .top, features: .init(), price: nil, stock: .unknown, checkedAt: nil
        )
        let html = #"""
        <script>zara.analyticsData = {"productId":555066528,"productRef":"02521404-I2026","catentryId":555071548,"colorCode":"737","currency":"KRW","mainPrice":258900};</script>
        <script type="application/ld+json">{"@type":"ProductGroup","name":"오버셔츠","productGroupID":"02521404","hasVariant":[
          {"sku":"555071548-737-1","offers":{"availability":"https://schema.org/InStock"}},
          {"sku":"555071549-738-1","offers":{"availability":"https://schema.org/OutOfStock"}}
        ]}</script>
        """#
        let htmlOffer = try #require(FitMatchDiscoveryCatalog.zaraOffer(in: html, finalURL: url, for: item))
        #expect(htmlOffer.price == 258_900 && htmlOffer.stock == .inStock)
        #expect(htmlOffer.sizeInventory == nil)
        let identity = try #require(ZARAProductPageParser.identity(requestedURL: url, resolvedURL: url, html: html))
        #expect(ZARAProductPageParser.parse(html: html, sourceURL: url, identity: identity).canonicalURLString
            == "https://www.zara.com/kr/ko/example-p02521404.html?v1=555071548")
        let details = #"""
        {"analyticsData":{"page":{"shop":"KR","currency":"KRW"},"colorCode":"737","mainPrice":258900,
          "catentryId":555071548,"productId":555066528,"productRef":"02521404-I2026"},
         "product":{"id":555066528,"detail":{"reference":"02521404-I2026","colors":[
           {"id":"737","productId":555071548,"price":258900,"oldPrice":369900,
            "pricing":{"price":{"value":258900,"currency":{"code":"KRW","exponent":0}}},
            "sizes":[{"sku":555066529,"name":"S (KR 90)","price":258900,"oldPrice":369900,"availability":"in_stock"},
                     {"sku":555066530,"name":"M (KR 95-100)","price":258900,"oldPrice":369900,"availability":"out_of_stock"}]}]}}}
        """#
        func decode(_ text: String, identity: ZARAProductIdentity?) throws -> FitMatchDiscoveryCatalog.Offer? {
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let payload = try #require(object as? [String: Any])
            return FitMatchDiscoveryCatalog.decodeZaraOffer(payload, for: item, identity: identity)
        }
        let offer = try #require(try decode(details, identity: identity))
        #expect(offer.price == 258_900 && offer.discount?.regular == 369_900)
        #expect(offer.sizeInventory?.last == .init(id: "555066530", label: "M (KR 95-100)", stock: .soldOut))
        #expect(try decode(details, identity: nil) == nil)
        #expect(try decode(details.replacingOccurrences(of: "737", with: "738"), identity: identity) == nil)
        #expect(try decode(details.replacingOccurrences(of: "555066528", with: "555071548"), identity: identity) == nil)
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let sizes = ["S (KR 90)", "M (KR 95-100)", "M"].map {
            ParsedProductSize(name: $0, measurements: .init(shoulder: 45, chest: 54, totalLength: 70, sleeveLength: 24))
        }
        func availability(
            _ body: String = details, variant: String = "555071548", after seconds: TimeInterval = 1
        ) throws -> [ParsedProductSize] {
            let requestURL = try #require(URL(string: url.absoluteString + "?v1=\(variant)&ajax=true"))
            let response = FitMatchRetailerAPIResponseCapture(
                requestURL: requestURL, httpStatus: 200, collectedAt: capturedAt, body: Data(body.utf8))
            return ZARAProductPageParser.applyingAvailability(
                to: sizes, from: response, identity: identity, now: capturedAt.addingTimeInterval(seconds))
        }
        let live = try availability()
        #expect(live.map(\.availabilityStatus) == ["AVAILABLE", "SOLD_OUT", nil])
        #expect(live[1].availabilityEvidence["sku"] == "555066530")
        #expect(live[1].availabilityEvidence["catentry_id"] == "555071548")
        #expect(live[1].availabilityValidUntil == capturedAt.addingTimeInterval(300))
        #expect(try availability(variant: "555071549") == sizes)
        #expect(try availability(after: 300) == sizes)
        #expect(try availability(details.replacingOccurrences(of: "555066530", with: "555066529")) == sizes)
        let selected = try #require(URL(string: url.absoluteString + "?v1=555071549"))
        let pinnedItem = FitMatchDiscovery.Item(
            id: "02521404", familyID: "zara:02521404", shop: .zara, name: "오버셔츠", brand: "ZARA",
            url: selected, imageURL: nil, category: .top, features: .init(), price: nil, stock: .unknown, checkedAt: nil
        )
        #expect(FitMatchDiscoveryCatalog.zaraOffer(in: html, finalURL: url, for: pinnedItem) == nil)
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

#if FITMATCH_QA
extension FitMatchDiscoveryTests {
    @Test func denimSuggestionUsesUnseenMatchesWithinTheSelectedShop() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FitMatchDiscoveryRecentStore(defaults: defaults, namespace: suite)
        let owner = UUID()
        let model = FitMatchDiscoveryModel(store: store)
        let denim = ShoppingTarget(category: .bottom, type: "denim")
        let jeans = model.items.filter { denim.matches(.from($0)) }
        try #require(jeans.count >= 4)
        let viewed = jeans.prefix(2)
        for item in viewed { store.record(item, owner: owner) }
        let insight = model.sharedInput(owner: owner, closet: [], history: []).snapshot
        #expect(insight.question == denim)
        #expect(insight.feedback == nil)
        #expect(!denim.hasMatch(in: model.feed(owner: owner, closet: [], history: [], shop: .andar)))
        #expect(denim.hasMatch(in: model.feed(owner: owner, closet: [], history: [], shop: nil)))

        store.choose(denim, owner: owner, action: .confirm, now: .now)
        let result = model.feed(owner: owner, closet: [], history: [], shop: nil)
        let firstRow = result.taste.prefix(2)
        #expect(firstRow.count == 2)
        #expect(firstRow.allSatisfy { denim.matches(.from($0.item)) })
        #expect(Set(result.taste.map(\.item.familyID)).isDisjoint(with: viewed.map(\.familyID)))
        #expect(result.recent.isEmpty)
    }

    @Test func intentPersistenceExpiryAndIsolation() throws {
        let suite = UUID().uuidString, a = UUID(), b = UUID()
        let defaults = try #require(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let store = FitMatchDiscoveryRecentStore(defaults:defaults,namespace:"qa")
        let target = ShoppingTarget(category:.outer,type:"down")
        store.choose(target,owner:a,action:.confirm,now:now)
        #expect(store.feedback(owner:b,now:now) == nil)
        #expect(FitMatchDiscoveryRecentStore(defaults:defaults,namespace:"prod").feedback(owner:a,now:now) == nil)
        let next = FitMatchDiscoveryRecentStore(defaults:defaults,namespace:"qa")
        #expect(next.feedback(owner:a,now:now)?.target == target)
        #expect(next.feedback(owner:a,now:now.addingTimeInterval(604800)) == nil)
        store.choose(target,owner:a,action:.choose,now:now)
        store.clear(owner:a)
        #expect(next.feedback(owner:a,now:now) == nil)
    }

    @Test func sharedProfileTracksLiveEditsWithElevenGarments() throws {
        let suite = UUID().uuidString, a = UUID()
        let defaults = try #require(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let store = FitMatchDiscoveryRecentStore(defaults:defaults,namespace:"qa")
        let model = FitMatchDiscoveryModel(store:store)
        let closet = (0..<11).map { i in
            UserFit(sourceName:"직접 입력", brandName:" ",gender:.unisex, productName:"예시 \(i)",
                    category:i < 6 ? .top : i < 10 ? .outer : .bottom,detailCategory:.other,sizeName:"M",
                    measurements:GarmentMeasurements(shoulder:45,chest:54,totalLength:70,sleeveLength:24),
                    fitMemo:"",satisfaction:5,isRepresentative:false)
        }
        store.record(item("예시",shop:.zara,kind:"tee"),owner:a,now:now)
        func read() -> ShoppingInsight { model.sharedInput(owner:a,closet:closet,history:[],now:now).snapshot }
        let start = read()
        #expect(start.summary == "옷장에 상의 6벌과 아우터 4벌이 있어요.")
        #expect(start.profile.evaluatedCount == 0 && start.profile.registeredCount == 11)
        #expect(start.profile.displayFits.isEmpty && start.question == nil && start.visits == 1)
        #expect(start.inputRevision == read().inputRevision)
        closet[0].wearFeedback = .init(comfort:.good,fit:.over)
        #expect(read().profile.goodCount == 1 && read().categories[.top] == 6)
        #expect(start.profile.goodCount == 0)
        closet[0].wearFeedback = .init(comfort:.small,fit:nil)
        #expect(read().profile.smallCount == 1)
        closet[0].markAsDeletedClosetItem()
        #expect(read().profile.registeredCount == 10 && read().profile.smallCount == 0)
    }
}
#endif

extension FitMatchDiscoveryTests {
    @Test func verifiedCouponIsDistinctFromPublicPriceEvenWithoutABaseSale() throws {
        var quote: [String: Any] = [
            "currency": "KRW", "normalPrice": 195_000, "salePrice": 156_000,
            "isOptionSalePriceVaried": false, "isSale": true, "couponDiscount": true,
            "couponPrice": 124_800, "extraDiscountAmount": 10_680, "finalPrice": 114_120
        ]
        func offer() throws -> FitMatchDiscoveryCatalog.Offer {
            let row: [String: Any] = ["goodsNo": 1, "goodsPrice": quote]
            return try #require(FitMatchDiscoveryCatalog.decodeMusinsaOffer(["data": row], id: "1"))
        }
        let combined = try offer()
        #expect(combined.price == 195_000)
        #expect(combined.discount == .init(regular: 195_000, sale: 114_120, conditional: true))
        quote["isSale"] = false
        quote["salePrice"] = 195_000
        #expect(try offer().discount == combined.discount)
        quote["finalPrice"] = 1
        #expect(try offer().discount == nil)
    }

    @Test func musinsaSeparatesSaleStateFromStockAndConditions() throws {
        var quote: [String: Any] = [
            "currency": "KRW", "normalPrice": 39_900, "salePrice": 35_990,
            "isOptionSalePriceVaried": false, "isSale": true, "couponDiscount": true,
            "memberDiscountRate": 0.0, "extraDiscountAmount": 0, "partnerDiscountOn": false
        ]
        var data: [String: Any] = [
            "goodsNo": 854337, "goodsSaleType": "SALE", "isOutOfStock": false, "isSalesCountry": true
        ]
        func offer() throws -> FitMatchDiscoveryCatalog.Offer {
            data["goodsPrice"] = quote
            return try #require(FitMatchDiscoveryCatalog.decodeMusinsaOffer(["data": data], id: "854337"))
        }
        let coupon = try offer()
        #expect(coupon.stock == .inStock && coupon.price == 39_900)
        #expect(coupon.discount == .init(regular: 39_900, sale: 35_990, conditional: true))
        quote["couponDiscount"] = false
        let sale = try offer()
        #expect(sale.discount?.conditional == false && sale.price == 35_990)
        quote["salePrice"] = 39_900
        #expect(try offer().discount == nil)
        quote["isOptionSalePriceVaried"] = true
        #expect(try offer().price == nil)
        quote["isOptionSalePriceVaried"] = false
        quote["currency"] = "USD"
        #expect(try offer().price == nil)
        data["isOutOfStock"] = 0
        #expect(try offer().stock == .unknown)
        data["isOutOfStock"] = true
        #expect(try offer().stock == .soldOut)
        data["isOutOfStock"] = false
        data["goodsSaleType"] = "STOP_SALE"
        #expect(try offer().stock == .stopped)
        data["goodsNo"] = 999
        #expect(FitMatchDiscoveryCatalog.decodeMusinsaOffer(["data": data], id: "854337") == nil)
    }

    @Test func musinsaInventoryRequiresTheSameProductAndExactSizeVariants() throws {
        let optionValues: [[String: Any]] = [
            ["no": 11, "name": "M", "sequence": 0, "isDeleted": false],
            ["no": 12, "name": "L", "sequence": 1, "isDeleted": false]
        ]
        let group: [String: Any] = ["name": "사이즈", "isDeleted": false, "optionValues": optionValues]
        let items: [[String: Any]] = [
            ["goodsNo": 854337, "no": 22, "optionValueNos": [12], "isDeleted": false, "activated": true],
            ["goodsNo": 854337, "no": 21, "optionValueNos": [11], "isDeleted": false, "activated": true]
        ]
        func options(_ groups: [[String: Any]]) -> [String: Any] {
            ["meta": ["result": "SUCCESS"], "data": ["basic": groups, "optionItems": items]]
        }
        func row(_ id: Int, variant: Int, soldOut: Bool, country: String) -> [String: Any] {
            ["productId": id, "productVariantId": variant, "outOfStock": soldOut, "isRedirect": false,
             "promiseFacet": ["fulfillmentCountryCode": country]]
        }
        func decode(_ rows: [[String: Any]], groups: [[String: Any]]) -> [FitMatchDiscovery.SizeAvailability]? {
            FitMatchDiscoveryCatalog.decodeMusinsaSizeInventory(
                ["meta": ["result": "SUCCESS"], "data": rows], options: options(groups), productID: "854337")
        }
        let medium = row(854337, variant: 21, soldOut: true, country: "KR")
        let large = row(854337, variant: 22, soldOut: false, country: "KR")
        #expect(decode([large, medium], groups: [group]) == [
            .init(id: "21", label: "M", stock: .soldOut),
            .init(id: "22", label: "L", stock: .inStock)
        ])
        #expect(decode([medium, row(996178, variant: 22, soldOut: false, country: "KR")],
                       groups: [group])?.last?.stock == .unknown)
        #expect(decode([medium, row(854337, variant: 22, soldOut: false, country: "US")],
                       groups: [group])?.last?.stock == .unknown)
        #expect(decode([medium, large, large], groups: [group])?.last?.stock == .unknown)
        #expect(decode([medium, large], groups: [group, ["name": "컬러"]]) == nil)
    }

    @Test func musinsaInventoryUsesOneVerifiedColourAndDomesticSellerDelivery() throws {
        let colorValues: [[String: Any]] = [
            ["no": 10, "name": "오트밀", "sequence": 0, "isDeleted": false],
            ["no": 11, "name": "블랙", "sequence": 1, "isDeleted": false]
        ]
        let sizeValues: [[String: Any]] = [
            ["no": 31, "name": "M", "sequence": 0, "isDeleted": false],
            ["no": 32, "name": "L", "sequence": 1, "isDeleted": false]
        ]
        let groups: [[String: Any]] = [
            ["name": "C", "isDeleted": false, "optionValues": colorValues],
            ["name": "Size", "isDeleted": false, "optionValues": sizeValues]
        ]
        func variant(_ id: Int, size: Int, color: Int, goods: Int = 5968618) -> [String: Any] {
            ["goodsNo": goods, "no": id, "optionValueNos": [size, color], "isDeleted": false, "activated": true]
        }
        let items = [variant(41, size: 31, color: 10), variant(42, size: 32, color: 10)]
        let delivery = ["willReleaseDate": "2026-12-29", "willArrivalDate": "2026-12-31"]
        let promise: [String: Any] = ["fulfillmentType": "DIRECT", "fulfillmentCountryCode": NSNull()]
        let medium: [String: Any] = ["productId": 5968618, "productVariantId": 41, "outOfStock": true,
                                    "isRedirect": false, "promiseFacet": promise]
        let large: [String: Any] = ["productId": 5968618, "productVariantId": 42, "outOfStock": false,
                                   "isRedirect": false, "promiseFacet": promise, "domesticDelivery": delivery]
        func decode(_ quoteRows: [[String: Any]], _ optionItems: [[String: Any]]) -> [FitMatchDiscovery.SizeAvailability]? {
            let options: [String: Any] = ["meta": ["result": "SUCCESS"], "data": ["basic": groups, "optionItems": optionItems]]
            return FitMatchDiscoveryCatalog.decodeMusinsaSizeInventory(
                ["meta": ["result": "SUCCESS"], "data": quoteRows], options: options, productID: "5968618")
        }
        #expect(decode([large, medium], items + [variant(43, size: 31, color: 11, goods: 3154695)]) == [
            .init(id: "41", label: "M", stock: .soldOut), .init(id: "42", label: "L", stock: .inStock)
        ])
        #expect(decode([large, medium], items + [variant(43, size: 31, color: 11)]) == nil)
        var noDelivery = large
        noDelivery.removeValue(forKey: "domesticDelivery")
        #expect(decode([noDelivery, medium], items)?.last?.stock == .unknown)
        noDelivery["domesticDelivery"] = delivery
        noDelivery["promiseFacet"] = ["fulfillmentType": "DIRECT", "fulfillmentCountryCode": "US"]
        #expect(decode([noDelivery, medium], items)?.last?.stock == .unknown)
    }

    @Test func uniqloComparesOnlyPurchasableSizesOfSelectedColorAndLength() throws {
        func row(_ id: String, _ color: String, _ length: String, _ price: Int, _ sale: Int) -> [String: Any] {
            let visible = ["showFlag": true]
            let currency = ["code": "KRW"]
            let prices: [String: Any] = ["base": ["currency": currency, "value": price],
                                         "promo": ["currency": currency, "value": sale]]
            return ["l2Id": id, "color": ["displayCode": color, "display": visible] as [String: Any],
                    "pld": ["displayCode": length], "size": ["name": id, "display": visible],
                    "prices": prices, "sales": true]
        }
        let rows = [row("A", "69", "000", 39_900, 29_900), row("B", "69", "000", 39_900, 39_900),
                    row("C", "00", "000", 14_900, 14_900), row("D", "69", "001", 12_900, 12_900)]
        let payload: [String: Any] = ["result": ["productId": "E450259-000", "l2s": rows] as [String: Any]]
        #expect(FitMatchDiscoveryCatalog.decodeUniqloOffer(
            payload, inventory: nil, id: "E450259", color: "69", length: nil) == nil)
        #expect(FitMatchDiscoveryCatalog.decodeUniqloOffer(
            payload, inventory: nil, id: "E450259", color: "00", length: nil)?.price == 14_900)
        func offer(_ a: String, _ b: String, color: String = "69") throws -> FitMatchDiscoveryCatalog.Offer {
            let stock = ["result": ["A": ["statusCode": a], "B": ["statusCode": b],
                                    "C": ["statusCode": "IN_STOCK"], "D": ["statusCode": "IN_STOCK"]]]
            return try #require(FitMatchDiscoveryCatalog.decodeUniqloOffer(
                payload, inventory: stock, id: "E450259", color: color, length: "000"))
        }
        let discount = try offer("LOW_STOCK", "STOCK_OUT")
        #expect(discount.price == 29_900 && discount.stock == .inStock)
        #expect(discount.discount == .init(regular: 39_900, sale: 29_900))
        #expect(discount.sizeInventory == [
            .init(id: "A", label: "A", stock: .inStock),
            .init(id: "B", label: "B", stock: .soldOut)
        ])
        #expect(try offer("IN_STOCK", "IN_STOCK").price == nil)
        #expect(try offer("STOCK_OUT", "STOCK_OUT").stock == .soldOut)
        let unknown = try offer("STOCK_OUT", "UNKNOWN")
        #expect(unknown.stock == .unknown)
        #expect(unknown.sizeInventory?.last?.stock == .unknown)
        #expect(try offer("IN_STOCK", "IN_STOCK", color: "00").discount == nil)
    }

    @Test func zaraSeasonalReferenceRequiresMatchingColorAndKRWAmounts() throws {
        let jeans = try #require(FitMatchDiscoveryCatalog.initial.first { $0.id == "00774360" })
        let source = """
        {"analyticsData":{"page":{"shop":"KR","currency":"KRW"},"colorCode":"251","mainPrice":59900,
          "catentryId":605259822,"productId":605255603,"productRef":"00774360-V2027"},
         "product":{"id":605255603,"detail":{"reference":"00774360-V2027","colors":[
          {"id":"800","productId":605259818,"price":49900,"sizes":[{"availability":"in_stock"}]},
          {"id":"251","productId":605259822,"price":59900,"oldPrice":79900,
           "pricing":{"price":{"value":59900,"currency":{"code":"KRW","exponent":0}}},
           "sizes":[{"sku":1,"name":"EU 36 (KR 29)","price":59900,"oldPrice":79900,"availability":"low_on_stock"},
                    {"sku":2,"name":"EU 38 (KR 30)","price":59900,"oldPrice":79900,"availability":"out_of_stock"}]}]}}}
        """
        func decode(_ text: String) throws -> FitMatchDiscoveryCatalog.Offer? {
            let result = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let payload = try #require(result as? [String: Any])
            return FitMatchDiscoveryCatalog.decodeZaraOffer(payload, for: jeans)
        }
        let offer = try #require(try decode(source))
        #expect(offer.price == 59_900 && offer.stock == .inStock)
        #expect(offer.discount?.regular == 79_900)
        #expect(offer.sizeInventory == [
            .init(id: "1", label: "EU 36 (KR 29)", stock: .inStock),
            .init(id: "2", label: "EU 38 (KR 30)", stock: .soldOut)
        ])
        #expect(try decode(source.replacingOccurrences(of: #""sku":2"#, with: #""sku":1"#))?.sizeInventory == nil)
        #expect(try decode(source.replacingOccurrences(of: "251", with: "800")) == nil)
        #expect(try decode(source.replacingOccurrences(of: "605259822", with: "605255603")) == nil)
        #expect(try decode(source.replacingOccurrences(of: "low_on_stock", with: "out_of_stock"))?.stock == .soldOut)
        #expect(try decode(source.replacingOccurrences(of: "KRW", with: "USD"))?.price == nil)
        #expect(try decode(source.replacingOccurrences(of: "mainPrice\":59900", with: "mainPrice\":599"))?.price == nil)
    }

    #if FITMATCH_QA
    @Test func cachedTasteSnapshotDoesNotBackdateFreshOffersOrReviveStaleOnes() throws {
        let model = FitMatchDiscoveryModel()
        let clock = Date.now
        let owner = UUID()
        let cached = model.sharedInput(owner: owner, closet: [], history: [], now: clock.addingTimeInterval(-12))
        var tee = try #require(model.items.first { $0.id == "996178" })
        tee.price = 15_900
        tee.discount = .init(regular: 19_900, sale: 15_900)
        tee.checkedAt = clock
        tee.stock = .inStock
        model.applyOffer(tee)
        var older = tee
        older.checkedAt = clock.addingTimeInterval(-5)
        older.price = 9_900
        model.applyOffer(older)
        var stopped = try #require(model.items.first { $0.id == "3775960" })
        stopped.checkedAt = clock
        stopped.stock = .stopped
        model.applyOffer(stopped)
        let shown = model.feed(owner: owner, closet: [], history: [], shop: .musinsa).taste.map(\.item)
        #expect(model.sharedInput(owner: owner, closet: [], history: []).snapshot.inputRevision == cached.snapshot.inputRevision)
        #expect(shown.first { $0.id == tee.id } == tee)
        #expect(!shown.contains { $0.id == stopped.id })
        #expect(tee.commerce(at: clock.addingTimeInterval(901)).discount == nil)
        #expect(tee.commerce(at: clock.addingTimeInterval(-1)).price == nil)
        #expect(tee.withoutCommerce().discount == nil)
    }
    #endif
}
