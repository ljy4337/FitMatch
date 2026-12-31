import Foundation

/// Shopping affinity is independent of the measurement comparison contract.
enum FitMatchDiscovery {
    enum Shop: String, CaseIterable, Identifiable, Codable, Sendable {
        case zara, musinsa, uniqlo
        case eightSeconds = "eight_seconds"
        case andar
        case topTen = "topten"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .zara: "ZARA"
            case .musinsa: "무신사"
            case .uniqlo: "유니클로"
            case .eightSeconds: "에잇세컨즈"
            case .andar: "안다르"
            case .topTen: "탑텐"
            }
        }

        static func retailer(for url: URL) -> Self? {
            guard url.scheme == "https", url.user == nil, url.password == nil,
                  let host = url.host(percentEncoded: false)?.lowercased() else { return nil }
            if FitMatchProductURLRouting.eightSecondsProductID(url) != nil { return .eightSeconds }
            if FitMatchProductURLRouting.topTenProductID(url) != nil { return .topTen }
            if FitMatchProductURLRouting.andarProductID(url) != nil { return .andar }
            return switch host {
            case "zara.com", "www.zara.com": .zara
            case "musinsa.com", "www.musinsa.com": .musinsa
            case "uniqlo.com", "www.uniqlo.com", "store-kr.uniqlo.com": .uniqlo
            default: nil
            }
        }

        /// Prefer a product link with only the retailer's selection parameters,
        /// keeping attribution and account query data out of recent history.
        func retainedProductURL(_ url: URL) -> URL? {
            guard Self.retailer(for: url) == self,
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            if self == .topTen, let id = FitMatchProductURLRouting.topTenProductID(url) {
                return URL(string: "https://topten10.goodwearmall.com/product/\(id)/detail")
            }
            if self == .andar, let id = FitMatchProductURLRouting.andarProductID(url) {
                var canonical = URLComponents(string: "https://andar.co.kr/product/detail.html")
                canonical?.queryItems = [URLQueryItem(name: "product_no", value: id)]
                if let itemCode = FitMatchProductURLRouting.andarItemCode(url) {
                    canonical?.queryItems?.append(URLQueryItem(name: "item_code", value: itemCode))
                }
                return canonical?.url
            }
            let allowed: Set<String> = switch self {
            case .zara: ["v1"]
            case .uniqlo: ["colorDisplayCode", "pldDisplayCode"]
            case .musinsa, .eightSeconds, .andar, .topTen: []
            }
            let selection = components.queryItems?.filter {
                allowed.contains($0.name) && $0.value?.range(of: #"^\d{1,12}$"#, options: .regularExpression) != nil
            }
            components.queryItems = selection?.isEmpty == false ? selection : nil
            components.fragment = nil
            if self == .eightSeconds, let id = FitMatchProductURLRouting.eightSecondsProductID(url) {
                return EightSecondsStorefront.canonicalURL(productID: id)
            }
            if self == .musinsa, let id = MusinsaURLResolver().extractProductID(from: url) {
                return URL(string: "https://www.musinsa.com/products/\(id)")
            }
            return components.url
        }

        func familyID(of url: URL) -> String? {
            guard Self.retailer(for: url) == self else { return nil }
            let code: String?
            switch self {
            case .eightSeconds: code = FitMatchProductURLRouting.eightSecondsProductID(url)
            case .topTen: code = FitMatchProductURLRouting.topTenProductID(url)
            case .andar: code = FitMatchProductURLRouting.andarProductID(url)
            case .zara: code = ZARAProductPageParser.styleNumber(from: url)
            case .musinsa: code = MusinsaURLResolver().extractProductID(from: url)
            case .uniqlo: code = UniqloURLResolver().extractProductID(from: url.absoluteString)
            }
            return code.map { "\(rawValue):\($0)" }
        }
    }

    enum Stock: String, Codable, Sendable {
        case inStock, soldOut, stopped, unknown

        var title: String {
            switch self {
            case .inStock: "재고 있음"
            case .soldOut: "품절"
            case .stopped: "판매 중지"
            case .unknown: "재고 확인 필요"
            }
        }
    }

    struct Features: Codable, Hashable, Sendable {
        var kind: String? = nil
        var fit: String? = nil
        var style: String? = nil
        var color: String? = nil
        var fabric: String? = nil

        /// Recognize explicit descriptions of shopping attributes. These hints
        /// never set category or measurement identity on a retailer product.
        static func observed(name: String, detail: ClosetDetailCategory, colorName: String? = nil) -> Self {
            let text = name.lowercased()
            let colorText = colorName?.lowercased() ?? text
            func tag(in text: String, from values: [(String, [String])]) -> String? {
                values.first { option in option.1.contains { text.contains($0) } }?.0
            }
            let detailKind: String?
            switch detail {
            case .shirt: detailKind = "shirt"
            case .shortSleeve, .longSleeve: detailKind = "tee"
            case .sweatshirt: detailKind = "sweatshirt"
            case .hoodie: detailKind = "hoodie"
            case .knitTop, .cardigan: detailKind = "knit"
            case .denim: detailKind = "denim"
            case .slacks, .longPants, .shorts: detailKind = "pants"
            case .blazer: detailKind = "blazer"
            case .jacket, .jumper, .blouson: detailKind = "jacket"
            case .coat, .trenchCoat: detailKind = "coat"
            case .skirt: detailKind = "skirt"
            case .onePiece: detailKind = "dress"
            default: detailKind = nil
            }
            let describedKind = tag(in: text, from: [
                ("sweatshirt", ["스웨트셔츠", "스웨트 셔츠", "맨투맨", "sweatshirt"]),
                ("tee", ["티셔츠", "티 셔츠", "반팔 티", "t-shirt", "tee"]),
                ("shirt", ["옥스포드", "옥스퍼드", "포플린 셔츠", "버튼다운", "oxford", "button-down"]),
                ("knit", ["니트", "가디건", "카디건", "knit"]),
                ("denim", ["데님", "denim", "진즈", "jeans"])
            ])
            return Self(
                kind: describedKind ?? detailKind,
                fit: tag(in: text, from: [
                    ("relaxed", ["릴렉스", "릴랙스", "오버사이즈", "오버핏", "루즈핏", "relax", "oversize", "loose fit", "와이드"]),
                    ("regular", ["레귤러", "스탠다드 핏", "regular fit", "standard fit"]),
                    ("slim", ["슬림", "피티드", "slim fit", "fitted"])
                ]),
                style: tag(in: text, from: [
                    ("classic", ["옥스포드", "옥스퍼드", "버튼다운", "oxford", "classic", "클래식"]),
                    ("minimal", ["베이직", "무지", "미니멀", "basic", "minimal"]),
                    ("sport", ["트레이닝", "스포츠", "러닝", "sport"]),
                    ("street", ["스트리트", "street"])
                ]),
                color: tag(in: colorText, from: [
                    ("navy", ["네이비", "navy"]), ("blue", ["블루", "blue", "인디고"]),
                    ("black", ["블랙", "black", "검정"]), ("white", ["화이트", "white", "아이보리", "흰색"]),
                    ("gray", ["그레이", "gray", "grey", "차콜", "charcoal", "회색"]),
                    ("beige", ["베이지", "beige"]), ("brown", ["브라운", "brown", "갈색"]),
                    ("green", ["그린", "green", "올리브"]), ("pink", ["핑크", "pink"]),
                    ("red", ["레드", "red", "빨강"])
                ]),
                fabric: tag(in: text, from: [
                    ("cotton", ["코튼", "cotton", "수피마", "supima"]),
                    ("linen", ["린넨", "리넨", "linen"]), ("wool", ["울 ", "울블렌드", "울 블렌드", "wool"]),
                    ("denim", ["데님", "denim"]), ("polyester", ["폴리에스터", "polyester"])
                ])
            )
        }

        func fillingUnknown(from other: Self) -> Self {
            Self(kind: kind ?? other.kind, fit: fit ?? other.fit, style: style ?? other.style,
                 color: color ?? other.color, fabric: fabric ?? other.fabric)
        }
    }

    struct Discount: Codable, Hashable, Sendable {
        let regular: Int
        let sale: Int
        let conditional: Bool

        init?(regular: Int?, sale: Int?, conditional: Bool = false) {
            guard let regular, let sale, sale > 0, regular > sale else { return nil }
            self.regular = regular
            self.sale = sale
            self.conditional = conditional
        }
    }

    struct SizeAvailability: Identifiable, Codable, Hashable, Sendable {
        let id: String
        let label: String
        let stock: Stock
    }

    struct Item: Identifiable, Hashable, Codable {
        let id: String
        let familyID: String
        let shop: Shop
        let name: String
        let brand: String
        let url: URL
        let imageURL: String?
        let category: ClothingCategory
        var features: Features
        var price: Int?
        var stock: Stock
        var checkedAt: Date?
        // Price is the unconditional KRW amount for ranking. A conditional
        // reduction is display-only and must never lower the user's price band.
        var discount: Discount? = nil
        // Availability for the exact retailer option selected in this card's URL.
        var sizeInventory: [SizeAvailability]? = nil

        func commerce(at now: Date) -> Self {
            guard let checkedAt, (0...900).contains(now.timeIntervalSince(checkedAt)) else {
                var copy = self
                copy.price = nil
                copy.discount = nil
                copy.stock = .unknown
                copy.sizeInventory = nil
                copy.checkedAt = nil
                return copy
            }
            return self
        }

        func withoutCommerce() -> Self {
            commerce(at: .distantFuture)
        }
    }

    enum SignalKind: String, CaseIterable {
        case view, comparison, owned

        var share: Double {
            switch self {
            case .view: 0.50
            case .comparison: 0.32
            case .owned: 0.18
            }
        }

        func weight(age: TimeInterval) -> Double? {
            guard age >= 0 else { return nil }
            let days = age / 86_400
            switch self {
            case .view: return days <= 14 ? pow(0.5, days / 2) : nil
            case .comparison: return days <= 60 ? pow(0.5, days / 21) : nil
            case .owned: return 1
            }
        }

        var reason: String {
            switch self {
            case .view: "최근 관심사에 맞는"
            case .comparison: "비교 기록과 비슷한"
            case .owned: "평소 선택과 비슷한"
            }
        }
    }

    struct Signal {
        let id: String
        let familyID: String?
        let name: String
        let features: Features
        let kind: SignalKind
        let at: Date
    }

    struct Pick: Identifiable, Equatable {
        let item: Item
        let reason: String?
        var id: String { item.id }
    }

    struct Feed {
        let anchorName: String?
        let recent: [Pick]
        let taste: [Pick]
        let highlights: String?
        let hasSignals: Bool
    }

    private struct Evidence {
        let score: Double
        let description: String?
        let sameKind: Bool
    }

    private struct WeightedSignal {
        let signal: Signal
        let weight: Double
    }

    private struct Ranked {
        let pick: Pick
        let score: Double
    }

    private static let attributes: [(KeyPath<Features, String?>, Double, [String: String])] = [
        (\.fit, 0.22, ["relaxed": "릴렉스 핏", "regular": "레귤러 핏", "slim": "슬림 핏"]),
        (\.color, 0.15, ["blue": "블루 계열", "navy": "네이비", "white": "밝은 색감",
                        "black": "블랙", "gray": "그레이", "beige": "베이지", "brown": "브라운",
                        "green": "그린", "pink": "핑크", "red": "레드"]),
        (\.style, 0.23, ["minimal": "베이직 스타일", "classic": "클래식 스타일",
                        "sport": "스포츠 스타일", "street": "스트리트 스타일"]),
        (\.fabric, 0.10, ["cotton": "코튼 소재", "linen": "리넨 소재", "wool": "울 소재",
                         "denim": "데님 소재", "polyester": "폴리에스터"])
    ]

    static func feed(items: [Item], signals: [Signal], shop: Shop? = nil, now: Date = .now) -> Feed {
        var grouped: [SignalKind: [WeightedSignal]] = [:]
        for kind in SignalKind.allCases {
            var seen = Set<String>()
            grouped[kind] = signals.filter { $0.kind == kind }.sorted {
                $0.at == $1.at ? $0.id < $1.id : $0.at > $1.at
            }.compactMap { signal in
                guard let weight = kind.weight(age: now.timeIntervalSince(signal.at)),
                      seen.insert(signal.familyID ?? signal.id).inserted else { return nil }
                return WeightedSignal(signal: signal, weight: weight)
            }
        }
        let excluded = Set(grouped.values.flatMap { $0.compactMap { $0.signal.familyID } })
        let eligible = items.map { $0.commerce(at: now) }.filter {
            $0.stock != .soldOut && $0.stock != .stopped && !excluded.contains($0.familyID) && (shop == nil || shop == $0.shop)
        }
        let recentAnchor = grouped[.view]?.first?.signal
        var near: [Ranked] = []
        if let recentAnchor {
            near = eligible.compactMap { item in
                let evidence = matches(recentAnchor.features, item.features)
                guard evidence.sameKind, evidence.score >= 0.52, let description = evidence.description else { return nil }
                return Ranked(pick: Pick(item: item, reason: "비슷한 \(description)"), score: evidence.score)
            }
        }
        var used = Set<String>()
        var shops: [Shop: Int] = [:]
        let recent = select(near, used: &used, shops: &shops, limit: 2)
        let remaining = eligible.filter { !used.contains($0.familyID) }.map { item in
            rank(item, against: grouped)
        }
        let taste = select(remaining, used: &used, shops: &shops)
        return Feed(anchorName: recent.isEmpty ? nil : recentAnchor?.name, recent: recent, taste: taste,
                    highlights: highlights(grouped), hasSignals: !recent.isEmpty || remaining.contains { $0.score > 0 })
    }

    private static func matches(_ source: Features, _ candidate: Features) -> Evidence {
        let sameKind = source.kind != nil && source.kind == candidate.kind
        var score = sameKind ? 0.30 : 0
        var reason: String?
        for (attribute, weight, labels) in attributes {
            guard let value = source[keyPath: attribute], !value.isEmpty,
                  value == candidate[keyPath: attribute] else { continue }
            score += weight
            reason = reason ?? labels[value]
        }
        return Evidence(score: score, description: reason, sameKind: sameKind)
    }

    private static func rank(_ item: Item, against buckets: [SignalKind: [WeightedSignal]]) -> Ranked {
        var total = 0.0
        var weighted = 0.0
        var strongest = 0.0
        var reason: String?
        for kind in SignalKind.allCases {
            let rows = buckets[kind] ?? []
            let weight = rows.reduce(0.0) { $0 + $1.weight }
            guard weight > 0 else { continue }
            let scored = rows.map { row in (matches(row.signal.features, item.features), row.weight) }
            let effective = kind.share * min(1, weight)
            let component = effective * scored.reduce(0.0) { $0 + $1.0.score * $1.1 } / weight
            total += effective
            weighted += component
            if component > strongest, let best = scored.max(by: { $0.0.score * $0.1 < $1.0.score * $1.1 }),
               let label = best.0.description {
                strongest = component
                reason = "\(kind.reason) \(label)"
            }
        }
        return Ranked(pick: Pick(item: item, reason: reason), score: total == 0 ? 0 : weighted / total)
    }

    private static func select(
        _ rows: [Ranked], used: inout Set<String>, shops: inout [Shop: Int], limit: Int = .max
    ) -> [Pick] {
        var remaining = rows.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.pick.item.stock != $1.pick.item.stock { return $0.pick.item.stock == .inStock }
            if $0.pick.item.checkedAt != $1.pick.item.checkedAt {
                return ($0.pick.item.checkedAt ?? .distantPast) > ($1.pick.item.checkedAt ?? .distantPast)
            }
            return $0.pick.item.id < $1.pick.item.id
        }
        var selected: [Pick] = []
        while !remaining.isEmpty && selected.count < limit {
            guard let best = remaining.indices.max(by: { left, right in
                let leftRank = remaining[left]
                let rightRank = remaining[right]
                let a = leftRank.score - Double(min(2, shops[leftRank.pick.item.shop, default: 0])) * 0.025
                let b = rightRank.score - Double(min(2, shops[rightRank.pick.item.shop, default: 0])) * 0.025
                return a == b ? left > right : a < b
            }) else { break }
            let pick = remaining.remove(at: best).pick
            guard used.insert(pick.item.familyID).inserted else { continue }
            shops[pick.item.shop, default: 0] += 1
            selected.append(pick)
        }
        return selected
    }

    private static func highlights(_ buckets: [SignalKind: [WeightedSignal]]) -> String? {
        let signals = (buckets[.comparison] ?? []) + (buckets[.owned] ?? [])
        let priority = [2, 0, 3, 1]
        let result = priority.compactMap { index -> String? in
            let (attribute, _, labels) = attributes[index]
            var seen = Set<String>()
            let known = signals.compactMap { row -> String? in
                guard let value = row.signal.features[keyPath: attribute],
                      seen.insert(row.signal.familyID ?? row.signal.id).inserted else { return nil }
                return value
            }
            let top = Dictionary(grouping: known, by: { $0 })
                .sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }
                .first
            guard let top, top.value.count >= 2, Double(top.value.count) >= Double(known.count) * 0.6 else { return nil }
            return labels[top.key]
        }.prefix(2)
        return result.isEmpty ? nil : result.joined(separator: " · ")
    }

    static func interests(closet: [UserFit], history: [RecommendationHistory]) -> [Signal] {
        let owned = closet.filter(\.isActiveClosetItem).map { item in
            let url = (item.sourceProduct?.sourceURLString).flatMap(URL.init(string:))
            let name = item.sourceProduct?.name ?? item.productName
            return Signal(id: item.id.uuidString, familyID: url.flatMap { Shop.retailer(for: $0)?.familyID(of: $0) },
                          name: name, features: .observed(name: name, detail: item.detailCategory,
                                                         colorName: item.sourceProduct?.checkedColorName),
                          kind: .owned, at: item.createdAt)
        }
        let compared = history.map { record in
            let url = (record.productURLStringSnapshot ?? record.product.sourceURLString).flatMap(URL.init(string:))
            let name = record.productNameSnapshot ?? record.product.name
            return Signal(id: record.id.uuidString, familyID: url.flatMap { Shop.retailer(for: $0)?.familyID(of: $0) },
                          name: name, features: .observed(name: name, detail: record.productDetailCategory,
                                                         colorName: record.selectedColorNameSnapshot),
                          kind: .comparison, at: record.createdAt)
        }
        return owned + compared
    }
}
