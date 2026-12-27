import Foundation
import CoreFoundation

/// Curated catalog drawn from Korean retailer product pages. Prices and
/// stock are checked separately and never inferred from a listed product name.
enum FitMatchDiscoveryCatalog {
    private typealias Item = FitMatchDiscovery.Item
    private typealias Features = FitMatchDiscovery.Features
    private typealias Stock = FitMatchDiscovery.Stock
    private typealias SizeAvailability = FitMatchDiscovery.SizeAvailability
    private typealias Shop = FitMatchDiscovery.Shop

    static let initial: [FitMatchDiscovery.Item] = [
        zara("04424807", variant: "605310762", slug: "러스틱-코튼-티셔츠", name: "러스틱 코튼 티셔츠",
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
        zara("00774360", variant: "605259822", slug: "스트레이트-핏-청바지", name: "스트레이트 핏 청바지",
             image: "https://static.zara.net/assets/public/e787/b261/3ec84291aace/b68c3f426445/04365330251-p/04365330251-p.jpg?w=560",
             category: .bottom, .init(kind: "denim", color: "white", fabric: "denim")),
        musinsa("4780660", name: "린넨 라이크 와이드 데님 팬츠 [다크 블루]",
                image: "20250212/4780660/4780660_17454753817148_500.jpg",
                category: .bottom, .init(kind: "denim", fit: "relaxed", color: "blue", fabric: "denim")),
        uniqlo("E470542", color: "66", name: "와이드스트레이트진", category: .bottom,
               features: .init(kind: "denim", fit: "relaxed", color: "blue", fabric: "denim")),
        musinsa("1337094", name: "릴렉스드 데님 트러커 재킷 [워시드 블랙]",
                image: "20200305/1337094/1337094_17514465029686_500.jpg",
                category: .outer, .init(kind: "denim_jacket", fit: "relaxed", color: "black", fabric: "denim")),
        musinsa("2124226", name: "헤비웨이트 속기모 와이드 히든 밴딩 슬랙스 [미디엄 그레이]",
                image: "20210910/2124226/2124226_16722981193162_500.jpg",
                category: .bottom, .init(kind: "slacks", fit: "wide", color: "gray")),
        musinsa("3775960", name: "릴렉스드 베이식 블레이저 [블랙]",
                image: "20240104/3775960/3775960_17258472259102_big.jpg",
                category: .outer, .init(kind: "blazer", fit: "relaxed", style: "minimal", color: "black")),
        uniqlo("E482514", color: "69", name: "AIRism크루넥T", category: .top,
               features: .init(kind: "tee", color: "navy", fabric: "polyester")),
        zara("04661533", variant: "595680183", slug: "미디-스커트", name: "미디 스커트",
             image: "https://static.zara.net/assets/public/e05c/d51d/52754808963f/0a2511a73eae/04661533800-p/04661533800-p.jpg?w=560",
             category: .bottom, .init(kind: "skirt", color: "black")),
        zara("03920133", variant: "553966053", slug: "울-버튼-재킷", name: "울 버튼 재킷",
             image: "https://static.zara.net/assets/public/9aaf/7a48/e9c5452792a3/6cb682a6057b/03920133704-p/03920133704-p.jpg?w=560",
             category: .top, .init(kind: "cardigan", color: "beige")),
        uniqlo("E492561", color: "19", name: "심리스다운재킷", category: .outer,
               features: .init(kind: "down", color: "red")),
        uniqlo("E450195", color: "30", name: "후리스풀집재킷", category: .outer,
               features: .init(kind: "fleece")),
        uniqlo("E470549", color: "09", name: "와이드치노팬츠(다리길이72.5~74.5cm)", category: .bottom,
               features: .init(kind: "chino", fit: "wide", color: "black", fabric: "cotton")),
        uniqlo("E479620", color: "03", name: "스웨트와이드팬츠(다리길이70~73cm)", category: .bottom,
               features: .init(kind: "training", fit: "wide", color: "gray")),
        uniqlo("E486471", color: "34", name: "코듀로이이지앵클팬츠", category: .bottom,
               features: .init(kind: "pants", color: "brown")),
        uniqlo("E488364", color: "32", name: "와이드플리츠미디스커트(치마길이67~71cm·짧은기장)", category: .bottom,
               features: .init(kind: "skirt", color: "beige")),
        uniqlo("E486080", color: "65", name: "수플레얀크루넥스웨터", category: .top,
               features: .init(kind: "knit", color: "blue")),
        uniqlo("E487005", color: "16", name: "스무드코튼풀집가디건", category: .top,
               features: .init(kind: "cardigan", color: "red", fabric: "cotton")),
        uniqlo("E469411", color: "69", name: "메리노크루넥가디건", category: .top,
               features: .init(kind: "cardigan", color: "navy", fabric: "wool")),
        uniqlo("E488228", color: "09", name: "터틀넥롱T(긴팔)", category: .top,
               features: .init(kind: "long_tee", color: "black")),
        seed("GM0025082219627", shop: .eightSeconds, name: "워시드 코튼 와이드핏 팬츠 - 네이비", brand: "에잇세컨즈",
             url: EightSecondsStorefront.canonicalURL(productID: "GM0025082219627")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/25/08/22/GM0025082219627_0_THNAIL_ORGINL_20250828185808617.jpg",
             category: .bottom, features: .init(kind: "pants", fit: "wide", color: "navy", fabric: "cotton")),
        seed("GM0026073163535", shop: .eightSeconds, name: "스트라이프 라운드넥 카디건 - 브라운", brand: "에잇세컨즈",
             url: EightSecondsStorefront.canonicalURL(productID: "GM0026073163535")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/07/31/GM0026073163535_0_THNAIL_ORGINL_20260813164441396.jpg",
             category: .outer, features: .init(kind: "cardigan", color: "brown")),
        seed("GM0025121591698", shop: .eightSeconds, name: "에센셜 세미와이드 핏 데님 팬츠 - 네이비", brand: "에잇세컨즈",
             url: EightSecondsStorefront.canonicalURL(productID: "GM0025121591698")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/25/12/15/GM0025121591698_0_THNAIL_ORGINL_20251231180247774.jpg",
             category: .bottom, features: .init(kind: "denim", color: "navy", fabric: "denim")),
        seed("GM0026090910772", shop: .eightSeconds, name: "집업 스트라이프 카디건 - 베이지", brand: "에잇세컨즈",
             url: EightSecondsStorefront.canonicalURL(productID: "GM0026090910772")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/09/09/GM0026090910772_0_THNAIL_ORGINL_20261001185821427.jpg",
             category: .outer, features: .init(kind: "cardigan", color: "beige"))
    ] + supplemental

    // Verified Korean storefront candidates collected on 2026-12-28.
    // scripts/refresh_discovery_catalog.py prepares reviewable replacement candidates.
    private static let supplemental: [FitMatchDiscovery.Item] = [
        seed("E450535", shop: .uniqlo, name: "메리노크루넥스웨터", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E450535-000/00?colorDisplayCode=65")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/450535/item/krgoods_65_450535_3x4.jpg",
             category: .top, features: .init(kind: "knit", color: "blue")),
        seed("E450536", shop: .uniqlo, name: "메리노V넥스웨터", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E450536-000/00?colorDisplayCode=69")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/450536/item/krgoods_69_450536_3x4.jpg",
             category: .top, features: .init(kind: "knit", color: "navy")),
        seed("E486066", shop: .uniqlo, name: "메리노터틀넥스웨터", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E486066-000/00?colorDisplayCode=09")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/486066/item/krgoods_09_486066_3x4.jpg",
             category: .top, features: .init(kind: "knit", color: "black")),
        seed("E471808", shop: .uniqlo, name: "스웨트오버사이즈풀파카", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E471808-000/00?colorDisplayCode=09")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/471808/item/krgoods_09_471808_3x4.jpg",
             category: .top, features: .init(kind: "hoodie", color: "black")),
        seed("E485735", shop: .uniqlo, name: "스웨트오버사이즈풀집파카", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E485735-000/00?colorDisplayCode=34")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/485735/item/krgoods_34_485735_3x4.jpg",
             category: .top, features: .init(kind: "hoodie", color: "brown")),
        seed("E486119", shop: .uniqlo, name: "스웨트풀집파카", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E486119-000/00?colorDisplayCode=19")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/486119/item/krgoods_19_486119_3x4.jpg",
             category: .top, features: .init(kind: "hoodie", color: "red")),
        seed("E487209", shop: .uniqlo, name: "슬림치노팬츠", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E487209-000/00?colorDisplayCode=32")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/487209/item/krgoods_32_487209_3x4.jpg",
             category: .bottom, features: .init(kind: "chino", color: "beige")),
        seed("E487214", shop: .uniqlo, name: "배럴치노팬츠", brand: "유니클로",
             url: URL(string: "https://store-kr.uniqlo.com/kr/ko/products/E487214-000/00?colorDisplayCode=35")!,
             image: "https://image.uniqlo.com/UQ/ST3/kr/imagesgoods/487214/item/krgoods_35_487214_3x4.jpg",
             category: .bottom, features: .init(kind: "chino", color: "brown")),
        seed("GM0026091416688", shop: .eightSeconds, name: "램스울100 하이넥 카디건 - 베이지", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026091416688/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/09/14/GM0026091416688_0_THNAIL_ORGINL_20261001192058441.jpg",
             category: .outer, features: .init(kind: "cardigan", color: "beige")),
        seed("GM0026081376736", shop: .eightSeconds, name: "[올데이캐시미어]캐시미어100 라운드넥 카디건-그레이", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026081376736/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/08/13/GM0026081376736_0_THNAIL_ORGINL_20260903173859374.jpg",
             category: .outer, features: .init(kind: "cardigan", color: "gray")),
        seed("GM0026103074684", shop: .eightSeconds, name: "[나야와시 PICK] 울혼방 자카드 카디건 - 라이트 그레이", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026103074684/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/10/30/GM0026103074684_0_THNAIL_ORGINL_20261106145116747.jpg",
             category: .outer, features: .init(kind: "cardigan", color: "gray")),
        seed("GM0026081376739", shop: .eightSeconds, name: "[올데이캐시미어]캐시미어100 라운드넥 카디건-모스 올리브", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026081376739/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/08/13/GM0026081376739_0_THNAIL_ORGINL_20260903100747716.jpg",
             category: .outer, features: .init(kind: "cardigan")),
        seed("GM0026100645207", shop: .eightSeconds, name: "코듀로이 커브드 팬츠 - 블랙", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026100645207/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/10/06/GM0026100645207_0_THNAIL_ORGINL_20261106143827855.jpg",
             category: .bottom, features: .init(kind: "pants", color: "black")),
        seed("GM0026092937974", shop: .eightSeconds, name: "저지 코듀로이 와이드 팬츠 - 브라운", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026092937974/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/09/29/GM0026092937974_0_THNAIL_ORGINL_20261007110342695.jpg",
             category: .bottom, features: .init(kind: "pants", color: "brown")),
        seed("GM0026102669340", shop: .eightSeconds, name: "기모 코튼 벌룬핏 팬츠 - 브라운", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026102669340/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/10/26/GM0026102669340_0_THNAIL_ORGINL_20261117174328895.jpg",
             category: .bottom, features: .init(kind: "pants", color: "brown")),
        seed("GM0026083195669", shop: .eightSeconds, name: "[인플루언서 PICK] 코튼 피치 원턱 와이드 테이퍼드 핏 팬츠 - 블랙", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026083195669/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/08/31/GM0026083195669_1_THNAIL_ORGINL_20260916171007823.jpg",
             category: .bottom, features: .init(kind: "pants", color: "black")),
        seed("GM0026101353043", shop: .eightSeconds, name: "피그먼트 피치기모 커브드 팬츠 - 브라운", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026101353043/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/10/13/GM0026101353043_0_THNAIL_ORGINL_20261119191157310.jpg",
             category: .bottom, features: .init(kind: "pants", color: "brown")),
        seed("GM0026100747251", shop: .eightSeconds, name: "세골 코듀로이 인타록 안감 반밴딩 팬츠 - 애쉬", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026100747251/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/10/07/GM0026100747251_0_THNAIL_ORGINL_20261113163129197.jpg",
             category: .bottom, features: .init(kind: "pants", color: "gray")),
        seed("GM0026100645175", shop: .eightSeconds, name: "기모 트윌 와이드 슬랙스 - 블랙", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026100645175/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/10/06/GM0026100645175_0_THNAIL_ORGINL_20261023113543014.jpg",
             category: .bottom, features: .init(kind: "pants", color: "black")),
        seed("GM0026091825042", shop: .eightSeconds, name: "코듀로이 스트레이트 팬츠 - 아이보리", brand: "에잇세컨즈",
             url: URL(string: "https://www.ssfshop.com/8-seconds/GM0026091825042/good")!,
             image: "https://img.ssfshop.com/cmd/LB_750x1000/src/https://img.ssfshop.com/goods/8SBR/26/09/18/GM0026091825042_0_THNAIL_ORGINL_20261012170804212.jpg",
             category: .bottom, features: .init(kind: "pants")),
    ]

    private static func zara(
        _ style: String, variant: String, slug: String, name: String,
        image: String, category: ClothingCategory, _ features: Features
    ) -> Item {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.zara.com"
        url.path = "/kr/ko/\(slug.decomposedStringWithCanonicalMapping)-p\(style).html"
        url.queryItems = [URLQueryItem(name: "v1", value: variant)]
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

    static func refresh(
        _ items: [FitMatchDiscovery.Item], force: Bool = false,
        onOffer: @escaping @MainActor @Sendable (FitMatchDiscovery.Item) -> Void
    ) async {
        // Do not hold completed quotes behind another retailer's slower page.
        await withTaskGroup(of: Void.self) { group in
            for shop in Shop.allCases {
                let entries = items.filter { $0.shop == shop }
                group.addTask {
                    for item in entries {
                        guard !Task.isCancelled else { break }
                        let loaded = await refreshed(item, force: force)
                        guard !Task.isCancelled else { break }
                        await onOffer(loaded)
                    }
                }
            }
        }
    }

    struct Offer {
        let price: Int?
        let stock: FitMatchDiscovery.Stock
        var discount: FitMatchDiscovery.Discount? = nil
        var sizeInventory: [FitMatchDiscovery.SizeAvailability]? = nil
        var checkedAt: Date? { price != nil || stock != .unknown ? Date() : nil }
    }

    static func refreshOpened(_ item: FitMatchDiscovery.Item) async -> FitMatchDiscovery.Item {
        if item.shop == .musinsa {
            var loaded = await refreshed(item)
            if loaded.stock == .inStock, loaded.sizeInventory == nil, !Task.isCancelled {
                loaded.sizeInventory = await musinsaInventory(for: loaded.id)
            }
            return loaded
        }
        guard item.shop == .zara else { return await refreshed(item) }
        if let offer = await zaraOffer(for: item) {
            return applying(offer, to: item)
        }
        // Prior history may predate variant-pinned catalog links. Only an
        // explicit open can use the existing public WebKit fallback.
        guard !Task.isCancelled, let page = try? await ZARAWebViewProductPageLoader().load(url: item.url),
              page.statusCode == 200, !Task.isCancelled,
              let offer = zaraOffer(in: page.html, finalURL: page.url, for: item)
        else { return item.commerce(at: .now) }
        return applying(offer, to: item)
    }

    private static func refreshed(_ item: Item, force: Bool = false) async -> Item {
        if !force, let checked = item.checkedAt, (0..<300).contains(Date().timeIntervalSince(checked)),
           item.price != nil, item.stock != .unknown { return item }
        let offer: Offer?
        switch item.shop {
        case .uniqlo: offer = await uniqloOffer(for: item)
        case .musinsa: offer = await musinsaOffer(for: item)
        case .zara: offer = await zaraOffer(for: item)
        case .eightSeconds: offer = await eightSecondsOffer(for: item)
        }
        return applying(offer, to: item)
    }

    private static func eightSecondsOffer(for item: Item) async -> Offer? {
        guard let product = try? await EightSecondsStorefront.fetchProduct(from: item.url),
              product.id == item.id, item.shop.familyID(of: product.url) == item.familyID else { return nil }
        func stock(_ state: EightSecondsStorefront.Availability) -> Stock {
            switch state {
            case .inStock: .inStock
            case .soldOut: .soldOut
            case .unknown: .unknown
            }
        }
        let discount = FitMatchDiscovery.Discount(
            regular: product.regularPrice,
            sale: product.salePrice ?? product.conditionalPrice,
            conditional: product.salePrice == nil
        )
        return Offer(
            price: product.salePrice ?? product.regularPrice,
            stock: stock(product.availability),
            discount: discount,
            sizeInventory: verifiedInventory(product.options.map {
                SizeAvailability(id: $0.id, label: $0.size, stock: stock($0.availability))
            })
        )
    }

    private static func applying(_ offer: Offer?, to item: Item) -> Item {
        return .init(id: item.id, familyID: item.familyID, shop: item.shop, name: item.name, brand: item.brand,
                     url: item.url, imageURL: item.imageURL, category: item.category, features: item.features,
                     price: offer?.price, stock: offer?.stock ?? .unknown, checkedAt: offer?.checkedAt,
                     discount: offer?.discount, sizeInventory: offer?.sizeInventory)
    }

    private static func fetch(
        _ url: URL, accept: String, referer: String? = nil, body: Data? = nil
    ) async -> (Data, URL)? {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("FitMatch/1.0 (iPhone)", forHTTPHeaderField: "User-Agent")
        request.setValue("ko-KR,ko;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        guard let (data, response) = try? await session.data(for: request),
              let response = response as? HTTPURLResponse, response.statusCode == 200,
              let finalURL = response.url, finalURL.scheme == "https",
              finalURL.host?.lowercased() == url.host?.lowercased() else { return nil }
        return (data, finalURL)
    }

    private static func json(_ url: URL, referer: String, body: Data? = nil) async -> [String: Any]? {
        guard let (data, _) = await fetch(url, accept: "application/json", referer: referer, body: body) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func uniqloOffer(for item: Item) async -> Offer? {
        guard item.id.range(of: #"^E[0-9]{6}$"#, options: .regularExpression) != nil,
              let query = URLComponents(url: item.url, resolvingAgainstBaseURL: false)?.queryItems,
              let color = query.first(where: { $0.name == "colorDisplayCode" })?.value else { return nil }
        let length = query.first(where: { $0.name == "pldDisplayCode" })?.value ?? "000"
        // Both are official Korean storefronts. Check the same host used by
        // the pinned link so its product, color and price group stay together.
        let host = item.url.host == "store-kr.uniqlo.com" ? "store-kr.uniqlo.com" : "www.uniqlo.com"
        let root = "https://\(host)/kr/api/commerce/v5/ko/products/\(item.id)-000/price-groups/00"
        let referer = "https://\(host)/kr/ko/"
        guard let productURL = URL(string: root + "?httpFailure=true"),
              let stockURL = URL(string: root + "/stock?httpFailure=true") else { return nil }
        async let product = json(productURL, referer: referer)
        async let inventory = json(stockURL, referer: referer)
        let (productEnvelope, stockEnvelope) = await (product, inventory)
        return decodeUniqloOffer(productEnvelope, inventory: stockEnvelope, id: item.id, color: color, length: length)
    }

    static func decodeUniqloOffer(
        _ product: [String: Any]?, inventory: [String: Any]?, id: String, color: String, length: String
    ) -> Offer? {
        guard let record = product?["result"] as? [String: Any],
              record["productId"] as? String == id + "-000",
              let variants = record["l2s"] as? [[String: Any]] else { return nil }
        let selected = variants.filter { row in
            let option = row["color"] as? [String: Any]
            let pld = row["pld"] as? [String: Any]
            let size = row["size"] as? [String: Any]
            return option?["displayCode"] as? String == color
                && pld?["displayCode"] as? String == length
                && (option?["display"] as? [String: Any])?["showFlag"] as? Bool == true
                && (size?["display"] as? [String: Any])?["showFlag"] as? Bool == true
        }
        guard !selected.isEmpty else { return nil }
        let statuses = inventory?["result"] as? [String: [String: Any]]
        let rows = selected.map { variant in
            let id = variant["l2Id"] as? String
            let label = (variant["size"] as? [String: Any])?["name"] as? String
            let status = id.flatMap { statuses?[$0]?["statusCode"] as? String }
            let reported = stockStatus(status)
            let stock = reported == .inStock && boolean(variant["sales"]) == false ? Stock.unknown : reported
            let prices = variant["prices"] as? [String: Any]
            let regular = uniqloPrice(prices?["base"])
            let promo = prices?["promo"]
            let price = promo == nil || promo is NSNull ? regular : uniqloPrice(promo)
            return (stock: stock, price: price, regular: regular,
                    option: sizeAvailability(id: id, label: label, stock: stock))
        }
        // Only claim a single price if it is shared by all applicable sizes.
        let purchasable = rows.filter { $0.stock == .inStock }
        let applicable = purchasable.isEmpty ? rows : purchasable
        let price = uniformPrice(applicable.map(\.price))
        let regular = uniformPrice(applicable.map(\.regular))
        return Offer(price: price, stock: aggregateStock(rows.map(\.stock)),
                     discount: .init(regular: regular, sale: price),
                     sizeInventory: verifiedInventory(rows.map(\.option)))
    }

    private static func uniqloPrice(_ quote: Any?) -> Int? {
        guard let offer = quote as? [String: Any],
              (offer["currency"] as? [String: Any])?["code"] as? String == "KRW" else { return nil }
        return positiveAmount(offer["value"])
    }

    private static func musinsaOffer(for item: Item) async -> Offer? {
        guard item.id.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://goods-detail.musinsa.com/api2/goods/\(item.id)"),
              let envelope = await json(url, referer: "https://www.musinsa.com") else { return nil }
        return decodeMusinsaOffer(envelope, id: item.id)
    }

    private struct MusinsaSizeOption {
        let valueID: Int
        let variantID: Int
        let label: String
        let sequence: Int
    }

    private static func musinsaInventory(for id: String) async -> [SizeAvailability]? {
        guard id.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://goods-detail.musinsa.com/api2/goods/\(id)/options"),
              let options = await json(url, referer: "https://www.musinsa.com") else { return nil }
        let sizes = musinsaSizeOptions(options, productID: id)
        // The storefront queries options' value IDs. Responses are keyed by
        // the distinct variant ID. That mapping is needed to name a result.
        guard !sizes.isEmpty, sizes.count <= 50,
              let quoteBody = try? JSONEncoder().encode(["optionValueNos": sizes.map(\.valueID)]),
              let quote = await json(url.appendingPathComponent("v2/prioritized-inventories"),
                                     referer: "https://www.musinsa.com", body: quoteBody) else { return nil }
        return decodeMusinsaSizeInventory(quote, sizes: sizes, productID: id)
    }

    static func decodeMusinsaSizeInventory(
        _ quote: [String: Any], options: [String: Any], productID: String
    ) -> [FitMatchDiscovery.SizeAvailability]? {
        decodeMusinsaSizeInventory(quote, sizes: musinsaSizeOptions(options, productID: productID), productID: productID)
    }

    private static func decodeMusinsaSizeInventory(
        _ quote: [String: Any], sizes: [MusinsaSizeOption], productID: String
    ) -> [SizeAvailability]? {
        guard (quote["meta"] as? [String: Any])?["result"] as? String == "SUCCESS",
              let inventory = quote["data"] as? [[String: Any]] else { return nil }
        return verifiedInventory(sizes.map { size in
            let matches = inventory.filter { row in
                positiveAmount(row["productVariantId"]) == size.variantID
                    && positiveAmount(row["productId"]).map(String.init) == productID
            }
            let state: Stock
            if matches.count == 1, let row = matches.first, boolean(row["isRedirect"]) == false,
               let soldOut = boolean(row["outOfStock"]) {
                let country = (row["promiseFacet"] as? [String: Any])?["fulfillmentCountryCode"] as? String
                state = soldOut ? .soldOut : country == "KR" ? .inStock : .unknown
            } else { state = .unknown }
            return sizeAvailability(id: String(size.variantID), label: size.label, stock: state)
        })
    }

    private static func musinsaSizeOptions(_ envelope: [String: Any], productID: String) -> [MusinsaSizeOption] {
        guard (envelope["meta"] as? [String: Any])?["result"] as? String == "SUCCESS",
              let data = envelope["data"] as? [String: Any],
              let groups = data["basic"] as? [[String: Any]], groups.count == 1,
              let group = groups.first, group["name"] as? String == "사이즈", boolean(group["isDeleted"]) == false,
              let values = group["optionValues"] as? [[String: Any]],
              let items = data["optionItems"] as? [[String: Any]] else { return [] }

        // The catalog's Musinsa products each identify one color. With
        // several option axes we cannot assign stock to a size alone.
        return values.compactMap { value -> MusinsaSizeOption? in
            guard boolean(value["isDeleted"]) == false,
                  let id = positiveAmount(value["no"]), let label = value["name"] as? String,
                  let sequence = value["sequence"] as? Int else { return nil }
            let matches = items.filter { item in
                positiveAmount(item["goodsNo"]).map(String.init) == productID
                    && (item["optionValueNos"] as? [Int]) == [id]
                    && boolean(item["isDeleted"]) == false && boolean(item["activated"]) == true
            }
            guard matches.count == 1, let variant = matches.first.flatMap({ positiveAmount($0["no"]) }) else { return nil }
            return MusinsaSizeOption(valueID: id, variantID: variant, label: label, sequence: sequence)
        }.sorted { $0.sequence == $1.sequence ? $0.valueID < $1.valueID : $0.sequence < $1.sequence }
    }

    static func decodeMusinsaOffer(_ envelope: [String: Any], id: String) -> Offer? {
        guard let product = envelope["data"] as? [String: Any],
              let goodsNo = positiveAmount(product["goodsNo"]), String(goodsNo) == id else { return nil }
        // The listing quote gives aggregate stock. Size inventory is verified separately on detail open.
        let status = product["goodsSaleType"] as? String
        let soldOut = boolean(product["isOutOfStock"])
        let stock: Stock
        if status == "STOP_SALE" { stock = .stopped }
        else if soldOut == true { stock = .soldOut }
        else if status == "SALE", soldOut == false, boolean(product["isSalesCountry"]) == true {
            stock = .inStock
        } else { stock = .unknown }

        guard let quote = product["goodsPrice"] as? [String: Any], quote["currency"] as? String == "KRW",
              boolean(quote["isOptionSalePriceVaried"]) == false else { return Offer(price: nil, stock: stock) }
        let normal = positiveAmount(quote["normalPrice"])
        let sale = positiveAmount(quote["salePrice"])
        let unconditional = boolean(quote["couponDiscount"]) == false
            && boolean(quote["partnerDiscountOn"]) == false
            && quote["memberDiscountRate"] as? Double == 0
            && quote["extraDiscountAmount"] as? Int == 0
        let discount = boolean(quote["isSale"]) == true
            ? FitMatchDiscovery.Discount(regular: normal, sale: sale, conditional: !unconditional) : nil
        let price = unconditional && (discount != nil || normal == nil) ? sale : normal
        return Offer(price: price, stock: stock, discount: discount)
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    // These are the displayed colours in the curated catalog, not defaults
    // for arbitrary product links. A season code in productRef is not a colour.
    private static let zaraColors = [
        "04424807": "250", "08618829": "330", "00774360": "251", "04661533": "800", "03920133": "704"
    ]

    private static func zaraOffer(for item: Item) async -> Offer? {
        guard let variant = ZARAProductPageParser.variantID(from: item.url),
              let response = try? await ZARAProductDetailsLoader().loadResponse(
                sourceURL: item.url, selectedVariantID: variant),
              response.httpStatus == 200, let finalURL = URL(string: response.requestURL),
              finalURL.scheme == "https", finalURL.host == item.url.host,
              finalURL.path.hasPrefix("/kr/ko/"),
              ZARAProductPageParser.styleNumber(from: finalURL) == item.id,
              ZARAProductPageParser.variantID(from: finalURL) == variant,
              let payload = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        else { return nil }
        return decodeZaraOffer(payload, for: item)
    }

    static func decodeZaraOffer(_ payload: [String: Any], for item: FitMatchDiscovery.Item) -> Offer? {
        guard let color = zaraColors[item.id],
              let variant = ZARAProductPageParser.variantID(from: item.url),
              let analytics = payload["analyticsData"] as? [String: Any],
              let page = analytics["page"] as? [String: Any], page["shop"] as? String == "KR",
              analytics["colorCode"] as? String == color,
              let entry = positiveAmount(analytics["catentryId"]), String(entry) == variant,
              let product = payload["product"] as? [String: Any],
              let internalID = positiveAmount(product["id"]), internalID == positiveAmount(analytics["productId"]),
              let detail = product["detail"] as? [String: Any],
              let reference = detail["reference"] as? String, reference.hasPrefix(item.id + "-"),
              analytics["productRef"] as? String == reference,
              let colors = detail["colors"] as? [[String: Any]] else { return nil }
        let matches = colors.filter { $0["id"] as? String == color && positiveAmount($0["productId"]) == entry }
        guard matches.count == 1, let selected = matches.first else { return nil }
        let sizes = selected["sizes"] as? [[String: Any]] ?? []
        let states = sizes.map { stockStatus($0["availability"] as? String) }
        let stock = aggregateStock(states)
        let inventory = verifiedInventory(zip(sizes, states).map { row, state in
            sizeAvailability(id: positiveAmount(row["sku"]).map(String.init),
                             label: row["name"] as? String, stock: state)
        })
        let available = zip(sizes, states).compactMap { $1 == .inStock ? $0 : nil }
        let rows = available.isEmpty ? sizes : available
        guard page["currency"] as? String == "KRW",
              let pricing = selected["pricing"] as? [String: Any],
              let quote = pricing["price"] as? [String: Any],
              let currency = quote["currency"] as? [String: Any],
              currency["code"] as? String == "KRW", currency["exponent"] as? Int == 0,
              let price = positiveAmount(quote["value"]), price == positiveAmount(analytics["mainPrice"]),
              price == positiveAmount(selected["price"]),
              rows.allSatisfy({ positiveAmount($0["price"]) == price })
        else { return Offer(price: nil, stock: stock, sizeInventory: inventory) }
        let previous = positiveAmount(selected["oldPrice"])
        let matched = rows.allSatisfy { positiveAmount($0["oldPrice"]) == previous }
        return Offer(price: price, stock: stock,
                     discount: .init(regular: matched ? previous : nil, sale: price),
                     sizeInventory: inventory)
    }

    static func zaraOffer(in html: String, finalURL: URL, for item: FitMatchDiscovery.Item) -> Offer? {
        guard finalURL.scheme == "https", finalURL.path.hasPrefix("/kr/ko/"),
              finalURL.host == "www.zara.com" || finalURL.host == "zara.com",
              !ZARAProductPageParser.isBotChallenge(html),
              let identity = ZARAProductPageParser.identity(requestedURL: item.url, resolvedURL: finalURL, html: html),
              identity.styleNumber == item.id,
              let color = zaraColors[item.id], identity.productReference == "\(item.id)-\(color)"
                || ZARAProductPageParser.variantID(from: item.url) == identity.catentryID else { return nil }
        let offers = zaraOffers(in: html, style: identity.styleNumber, variant: identity.catentryID, color: color)
        return Offer(price: ZARAProductPageParser.selectedKRWPrice(in: html, identity: identity),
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
                    return parts.count == 3 && parts[0] == variant && parts[1] == color
                        && parts[2].allSatisfy(\.isNumber)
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
        case "IN_STOCK", "LOW_STOCK", "LOW_ON_STOCK", "INSTOCK", "LIMITEDAVAILABILITY": return .inStock
        case "STOCK_OUT", "OUT_OF_STOCK", "SOLD_OUT", "OUTOFSTOCK", "SOLDOUT": return .soldOut
        default: return .unknown
        }
    }

    private static func sizeAvailability(id: String?, label: String?, stock: Stock) -> SizeAvailability? {
        guard let id, !id.isEmpty, let label = label?.trimmingCharacters(in: .whitespacesAndNewlines),
              !label.isEmpty else { return nil }
        return SizeAvailability(id: id, label: label, stock: stock)
    }

    /// Keep an unknown status for an individual option. Ambiguous option IDs
    /// or labels would make the same status look applicable to two sizes.
    private static func verifiedInventory(_ values: [SizeAvailability?]) -> [SizeAvailability]? {
        let rows = values.compactMap { $0 }
        guard rows.count == values.count, rows.contains(where: { $0.stock != .unknown }),
              Set(rows.map(\.id)).count == rows.count,
              Set(rows.map { $0.label.lowercased() }).count == rows.count else { return nil }
        return rows
    }

    private static func aggregateStock(_ states: [Stock]) -> Stock {
        if states.contains(.inStock) { return .inStock }
        if !states.isEmpty, states.allSatisfy({ $0 == .soldOut }) { return .soldOut }
        return .unknown
    }
}
