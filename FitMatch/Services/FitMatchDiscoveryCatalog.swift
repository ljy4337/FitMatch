import Foundation
import CoreFoundation

/// Small QA starting catalog drawn from Korean retailer product pages. Prices and
/// stock are checked separately and never inferred from a listed product name.
enum FitMatchDiscoveryCatalog {
    private typealias Item = FitMatchDiscovery.Item
    private typealias Features = FitMatchDiscovery.Features
    private typealias Stock = FitMatchDiscovery.Stock
    private typealias Shop = FitMatchDiscovery.Shop

    static let initial: [FitMatchDiscovery.Item] = [
        zara("04424807", slug: "러스틱-코튼-티셔츠", name: "러스틱 코튼 티셔츠",
             image: "https://static.zara.net/assets/public/a8b6/8f0e/23be42758555/2efaaf35005b/04424807250-p/04424807250-p.jpg?w=560",
             category: .top, .init(kind: "tee", fit: "regular", color: "white", fabric: "cotton")),
        musinsa("996178", name: "릴렉스 핏 크루 넥 티셔츠 [블랙]",
                image: "20190327/996178/996178_17845256844062_500.jpg",
                category: .top, .init(kind: "tee", fit: "relaxed", style: "minimal", color: "black", fabric: "cotton")),
        uniqlo("E422992", color: "00", name: "크루넥T", category: .top,
               features: .init(kind: "tee", fit: "regular", style: "minimal", color: "white", fabric: "cotton")),
        zara("08618829", variant: "589824734", slug: "스트라이프-셔츠", name: "스트라이프 셔츠",
             image: "https://static.zara.net/assets/public/b5d0/93bd/276d4160965e/dd7bfe3bf1ff/08618829330-p/08618829330-p.jpg?w=560",
             category: .top, .init(kind: "shirt")),
        musinsa("854337", name: "릴렉스 핏 옥스포드 셔츠 [화이트]",
                image: "20180910/854337/854337_17829584758706_big.jpg",
                category: .top, .init(kind: "shirt", fit: "relaxed", color: "white")),
        uniqlo("E450259", color: "69", name: "옥스포드셔츠", category: .top,
               features: .init(kind: "shirt", style: "classic", color: "navy", fabric: "cotton")),
        zara("00774360", slug: "스트레이트-핏-청바지", name: "스트레이트 핏 청바지",
             image: "https://static.zara.net/assets/public/e787/b261/3ec84291aace/b68c3f426445/04365330251-p/04365330251-p.jpg?w=560",
             category: .bottom, .init(kind: "denim", color: "white", fabric: "denim")),
        musinsa("4780660", name: "린넨 라이크 와이드 데님 팬츠 [다크 블루]",
                image: "20250212/4780660/4780660_17454753817148_500.jpg",
                category: .bottom, .init(kind: "denim", fit: "relaxed", color: "blue", fabric: "denim")),
        uniqlo("E470542", color: "66", name: "와이드스트레이트진", category: .bottom,
               features: .init(kind: "denim", fit: "relaxed", color: "blue", fabric: "denim")),
        musinsa("3775960", name: "릴렉스드 베이식 블레이저 [블랙]",
                image: "20240104/3775960/3775960_17258472259102_big.jpg",
                category: .outer, .init(kind: "blazer", fit: "relaxed", style: "minimal", color: "black")),
        uniqlo("E482514", color: "69", name: "AIRism크루넥T", category: .top,
               features: .init(kind: "tee", color: "navy", fabric: "polyester"))
    ]

    private static func zara(
        _ style: String, variant: String? = nil, slug: String, name: String,
        image: String, category: ClothingCategory, _ features: Features
    ) -> Item {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.zara.com"
        url.path = "/kr/ko/\(slug.decomposedStringWithCanonicalMapping)-p\(style).html"
        url.queryItems = variant.map { [URLQueryItem(name: "v1", value: $0)] }
        return seed(style, shop: .zara, name: name, brand: "ZARA", url: url.url!,
                    image: image, category: category, features: features)
    }

    private static func musinsa(
        _ goods: String, name: String, image: String, category: ClothingCategory, _ features: Features
    ) -> Item {
        seed(goods, shop: .musinsa, name: name, brand: "무신사 스탠다드",
             url: URL(string: "https://www.musinsa.com/products/\(goods)")!,
             image: "https://image.msscdn.net/thumbnails/images/goods_img/\(image)?w=384",
             category: category, features: features)
    }

    private static func uniqlo(
        _ product: String, color: String, name: String, category: ClothingCategory, features: Features
    ) -> Item {
        let goods = product.dropFirst()
        return seed(product, shop: .uniqlo, name: name, brand: "유니클로",
                    url: URL(string: "https://www.uniqlo.com/kr/ko/products/\(product)-000/00?colorDisplayCode=\(color)")!,
                    image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/\(goods)/item/krgoods_\(color)_\(goods)_3x4.jpg?width=400",
                    category: category, features: features)
    }

    private static func seed(
        _ id: String, shop: Shop, name: String, brand: String, url: URL,
        image: String, category: ClothingCategory, features: Features
    ) -> Item {
        .init(id: id, familyID: "\(shop.rawValue):\(id)", shop: shop, name: name, brand: brand,
              url: url, imageURL: image, category: category, features: features,
              price: nil, stock: .unknown, checkedAt: nil)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 7
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    static func refresh(_ items: [FitMatchDiscovery.Item]) async -> [FitMatchDiscovery.Item] {
        // Each retailer progresses independently without a burst of identical
        // requests. Only Uniqlo's product/stock pair is fetched together.
        await withTaskGroup(of: [(Int, Item)].self) { group in
            for shop in Shop.allCases {
                let entries = items.enumerated().filter { $0.element.shop == shop }
                group.addTask {
                    var result: [(Int, Item)] = []
                    for (index, item) in entries {
                        guard !Task.isCancelled else { break }
                        result.append((index, await refreshed(item)))
                    }
                    return result
                }
            }
            var result = items
            for await entries in group {
                for (index, item) in entries { result[index] = item }
            }
            return result
        }
    }

    struct Offer {
        let price: Int?
        let stock: FitMatchDiscovery.Stock
        var checkedAt: Date? { price != nil || stock != .unknown ? Date() : nil }
    }

    /// Explicit product opens can use the same ordinary storefront view as
    /// the app's existing ZARA detail flow. Bulk feed loading stays lightweight.
    static func refreshOpened(_ item: FitMatchDiscovery.Item) async -> FitMatchDiscovery.Item {
        guard item.shop == .zara else { return await refreshed(item) }
        guard let page = try? await ZARAWebViewProductPageLoader().load(url: item.url),
              page.statusCode == 200, !Task.isCancelled else {
            return item.commerce(at: Date())
        }
        guard let offer = zaraOffer(in: page.html, finalURL: page.url, for: item) else {
            return item.commerce(at: Date())
        }
        return applying(offer, to: item)
    }

    private static func refreshed(_ item: Item) async -> Item {
        if let checked = item.checkedAt, (0..<300).contains(Date().timeIntervalSince(checked)) { return item }
        let offer: Offer?
        switch item.shop {
        case .uniqlo: offer = await uniqloOffer(for: item)
        case .musinsa: offer = await musinsaOffer(for: item)
        case .zara: offer = await zaraOffer(for: item)
        }
        return applying(offer, to: item)
    }

    private static func applying(_ offer: Offer?, to item: Item) -> Item {
        return .init(id: item.id, familyID: item.familyID, shop: item.shop, name: item.name, brand: item.brand,
                     url: item.url, imageURL: item.imageURL, category: item.category, features: item.features,
                     price: offer?.price, stock: offer?.stock ?? .unknown, checkedAt: offer?.checkedAt)
    }

    private static func fetch(_ url: URL, accept: String, referer: String? = nil) async -> (Data, URL)? {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("FitMatch/1.0 (iPhone)", forHTTPHeaderField: "User-Agent")
        request.setValue("ko-KR,ko;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
        guard let (data, response) = try? await session.data(for: request),
              let response = response as? HTTPURLResponse, response.statusCode == 200,
              let finalURL = response.url, finalURL.scheme == "https",
              finalURL.host?.lowercased() == url.host?.lowercased() else { return nil }
        return (data, finalURL)
    }

    private static func json(_ url: URL, referer: String) async -> [String: Any]? {
        guard let (data, _) = await fetch(url, accept: "application/json", referer: referer) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func uniqloOffer(for item: Item) async -> Offer? {
        guard item.id.range(of: #"^E[0-9]{6}$"#, options: .regularExpression) != nil,
              let color = URLComponents(url: item.url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "colorDisplayCode" })?.value else { return nil }
        let root = "https://www.uniqlo.com/kr/api/commerce/v5/ko/products/\(item.id)-000/price-groups/00"
        let referer = "https://www.uniqlo.com/kr/ko/"
        guard let productURL = URL(string: root + "?httpFailure=true"),
              let stockURL = URL(string: root + "/stock?httpFailure=true") else { return nil }
        async let product = json(productURL, referer: referer)
        async let inventory = json(stockURL, referer: referer)
        let (productEnvelope, stockEnvelope) = await (product, inventory)
        return decodeUniqloOffer(productEnvelope, inventory: stockEnvelope, id: item.id, color: color)
    }

    private static func decodeUniqloOffer(
        _ product: [String: Any]?, inventory: [String: Any]?, id: String, color: String
    ) -> Offer? {
        guard let record = product?["result"] as? [String: Any],
              record["productId"] as? String == id + "-000",
              let variants = record["l2s"] as? [[String: Any]] else { return nil }
        let selected = variants.filter { row in
            let option = row["color"] as? [String: Any]
            let length = row["pld"] as? [String: Any]
            let size = row["size"] as? [String: Any]
            return option?["displayCode"] as? String == color
                && length?["displayCode"] as? String == "000"
                && (option?["display"] as? [String: Any])?["showFlag"] as? Bool == true
                && (size?["display"] as? [String: Any])?["showFlag"] as? Bool == true
        }
        guard !selected.isEmpty else { return nil }
        let statuses = inventory?["result"] as? [String: [String: Any]]
        let rows = selected.map { variant in
            let status = (variant["l2Id"] as? String).flatMap { statuses?[$0]?["statusCode"] as? String }
            return (stock: stockStatus(status), price: uniqloPrice(variant["prices"] as? [String: Any]))
        }
        let availability = aggregateStock(rows.map(\.stock))
        // The card displays one price. Do not choose an arbitrary size from
        // the retailer's differently priced offers.
        let purchasable = rows.filter { $0.stock == .inStock }
        let price = uniformPrice((purchasable.isEmpty ? rows : purchasable).map(\.price))
        return Offer(price: price, stock: availability)
    }

    private static func uniqloPrice(_ prices: [String: Any]?) -> Int? {
        guard let prices else { return nil }
        let quote = (prices["promo"] is NSNull || prices["promo"] == nil) ? prices["base"] : prices["promo"]
        guard let offer = quote as? [String: Any],
              (offer["currency"] as? [String: Any])?["code"] as? String == "KRW" else { return nil }
        return positiveAmount(offer["value"])
    }

    private static func musinsaOffer(for item: Item) async -> Offer? {
        guard item.id.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://goods-detail.musinsa.com/api2/goods/\(item.id)"),
              let envelope = await json(url, referer: "https://www.musinsa.com"),
              let product = envelope["data"] as? [String: Any],
              let goodsNo = product["goodsNo"] as? Int, String(goodsNo) == item.id else { return nil }
        let price = musinsaPublicPrice(product["goodsPrice"] as? [String: Any])
        // A retailer-wide sellout is explicit. A false aggregate flag does
        // not establish which options are actually purchasable.
        let stock: Stock = product["isOutOfStock"] as? Bool == true ? .soldOut : .unknown
        return Offer(price: price, stock: stock)
    }

    private static func musinsaPublicPrice(_ quote: [String: Any]?) -> Int? {
        guard let quote, quote["currency"] as? String == "KRW",
              quote["isOptionSalePriceVaried"] as? Bool == false else { return nil }
        // In the live API salePrice itself can include a first-purchase
        // coupon (e.g. goods 3210261). The normal price is the only common
        // amount when the seller reports a conditional discount.
        let normal = positiveAmount(quote["normalPrice"])
        let publicSale = quote["couponDiscount"] as? Bool == false
            && quote["partnerDiscountOn"] as? Bool == false
            && quote["memberDiscountRate"] as? Int == 0
            && quote["extraDiscountAmount"] as? Int == 0
        return publicSale ? positiveAmount(quote["salePrice"]) ?? normal : normal
    }

    private static func zaraOffer(for item: Item) async -> Offer? {
        guard let (data, finalURL) = await fetch(item.url, accept: "text/html"),
              let html = String(data: data, encoding: .utf8) else { return nil }
        return zaraOffer(in: html, finalURL: finalURL, for: item)
    }

    static func zaraOffer(in html: String, finalURL: URL, for item: FitMatchDiscovery.Item) -> Offer? {
        guard finalURL.scheme == "https", finalURL.path.hasPrefix("/kr/ko/"),
              finalURL.host == "www.zara.com" || finalURL.host == "zara.com",
              !ZARAProductPageParser.isBotChallenge(html),
              let identity = ZARAProductPageParser.identity(requestedURL: item.url, resolvedURL: finalURL, html: html),
              identity.styleNumber == item.id else { return nil }
        // Color-specific initial thumbnails are safe to pair with a quote
        // only when the exact displayed variant has been established.
        let color = ["04424807": "250", "08618829": "330", "00774360": "251"][item.id]
        guard let color, identity.productReference == "\(item.id)-\(color)"
            || ZARAProductPageParser.variantID(from: item.url) == identity.catentryID else { return nil }
        let offers = zaraOffers(in: html, style: identity.styleNumber, variant: identity.catentryID, color: color)
        let price = ZARAProductPageParser.selectedKRWPrice(in: html, identity: identity)
        return Offer(price: price,
                     stock: aggregateStock(offers.map { stockStatus($0["availability"] as? String) }))
    }

    private static func zaraOffers(in html: String, style: String, variant: String, color: String) -> [[String: Any]] {
        let pattern = #"<script[^>]+type=["']application/ld\+json["'][^>]*>(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let results = regex.matches(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html))
        for result in results {
            guard let range = Range(result.range(at: 1), in: html),
                  let root = (try? JSONSerialization.jsonObject(with: Data(html[range].utf8))) as? [String: Any],
                  root["productGroupID"] as? String == style else { continue }
            let selected = dictionaries(root["hasVariant"]).filter { entry in
                if let sku = entry["sku"] as? String {
                    let parts = sku.split(separator: "-")
                    if parts.count == 3, parts[0] == variant, parts[1] == color,
                       parts[2].allSatisfy(\.isNumber) { return true }
                }
                let urls = [entry["url"] as? String] + dictionaries(entry["offers"]).map { $0["url"] as? String }
                return urls.compactMap { $0.flatMap(URL.init(string:)) }.contains {
                    ZARAProductPageParser.styleNumber(from: $0) == style
                        && ZARAProductPageParser.variantID(from: $0) == variant
                }
            }
            let offers = selected.flatMap { dictionaries($0["offers"]) }
            if !offers.isEmpty { return offers }
        }
        return []
    }

    private static func dictionaries(_ value: Any?) -> [[String: Any]] {
        if let object = value as? [String: Any] { return [object] }
        return value as? [[String: Any]] ?? []
    }

    private static func positiveAmount(_ value: Any?) -> Int? {
        if let number = value as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID(),
           let integer = Int(number.stringValue), integer > 0 { return integer }
        if let text = value as? String, let number = Int(text), number > 0 { return number }
        return nil
    }

    private static func uniformPrice(_ values: [Int?]) -> Int? {
        guard let price = values.first ?? nil, values.allSatisfy({ $0 == price }) else { return nil }
        return price
    }

    private static func stockStatus(_ raw: String?) -> Stock {
        let code = raw?.split(separator: "/").last?.uppercased()
        switch code {
        case "IN_STOCK", "LOW_STOCK", "INSTOCK": return .inStock
        case "STOCK_OUT", "OUT_OF_STOCK", "SOLD_OUT", "OUTOFSTOCK", "SOLDOUT": return .soldOut
        default: return .unknown
        }
    }

    private static func aggregateStock(_ states: [Stock]) -> Stock {
        if states.contains(.inStock) { return .inStock }
        if !states.isEmpty, states.allSatisfy({ $0 == .soldOut }) { return .soldOut }
        return .unknown
    }
}
