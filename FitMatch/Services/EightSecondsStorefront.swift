import Foundation
import SwiftSoup

/// Facts from the exact 8 seconds product page and its public garment-size tab.
nonisolated enum EightSecondsStorefront {
    enum Availability: String, Sendable {
        case inStock, soldOut, unknown
    }

    struct Breadcrumb: Sendable, Equatable {
        let label: String
        let code: String
    }

    struct Option: Sendable, Equatable {
        let id: String
        let size: String
        let availability: Availability
    }

    struct Product: Sendable {
        let id: String
        let sku: String
        let name: String
        let color: String?
        let imageURL: URL?
        let url: URL
        let breadcrumbs: [Breadcrumb]
        let regularPrice: Int?
        let salePrice: Int?
        let conditionalPrice: Int?
        let availability: Availability
        let options: [Option]
    }

    struct Measurement: Sendable, Equatable {
        let label: String
        let value: Double
        let sourceValue: String
    }

    struct Size: Sendable, Equatable {
        let label: String
        let measurements: [Measurement]
    }

    struct SizeChart: Sendable {
        let url: URL
        let diagramURL: URL?
        let sizes: [Size]
    }

    enum Failure: Error, Equatable {
        case invalidURL
        case responseUnavailable
        case unverifiedProduct
        case unverifiedSizeChart
    }

    static func productID(from url: URL) -> String? {
        FitMatchProductURLRouting.eightSecondsProductID(url)
    }

    static func canonicalURL(productID: String) -> URL? {
        guard validProductID(productID) else { return nil }
        return URL(string: "https://www.ssfshop.com/8-seconds/\(productID)/good")
    }

    static func fetchProduct(from url: URL) async throws -> Product {
        guard let id = productID(from: url), let requestURL = canonicalURL(productID: id) else {
            throw Failure.invalidURL
        }
        let (html, finalURL) = try await page(requestURL)
        guard productID(from: finalURL) == id else { throw Failure.unverifiedProduct }
        return try parseProduct(html, expectedProductID: id)
    }

    static func sizeChartURL(productID: String) -> URL? {
        guard validProductID(productID),
              var components = URLComponents(string: "https://www.ssfshop.com/public/goods/detail/realSize") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "godNo", value: productID),
            URLQueryItem(name: "godTpCd", value: "GNRL_GOD"),
            URLQueryItem(name: "partmalSectCd", value: "MCOM")
        ]
        return components.url
    }

    static func fetchSizeChart(for product: Product) async throws -> SizeChart {
        guard let requestURL = sizeChartURL(productID: product.id) else { throw Failure.invalidURL }
        let (html, finalURL) = try await page(requestURL)
        guard finalURL.path == requestURL.path,
              URLComponents(url: finalURL, resolvingAgainstBaseURL: false)?.queryItems ==
                URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems else {
            throw Failure.unverifiedSizeChart
        }
        return try parseSizeChart(html, expectedProductID: product.id)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private static func page(_ url: URL) async throws -> (String, URL) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("FitMatch/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              let finalURL = response.url, isStorefrontURL(finalURL),
              let html = String(data: data, encoding: .utf8), !html.isEmpty else {
            throw Failure.responseUnavailable
        }
        return (html, finalURL)
    }

    private static func isStorefrontURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil
            && ["www.ssfshop.com", "m.ssfshop.com"].contains(url.host ?? "")
    }

    private static func validProductID(_ id: String) -> Bool {
        id.range(of: #"^GM[0-9]{13}$"#, options: .regularExpression) != nil
    }

    static func parseProduct(_ html: String, expectedProductID id: String) throws -> Product {
        guard let url = canonicalURL(productID: id) else { throw Failure.invalidURL }
        let document = try SwiftSoup.parse(html)
        let structured = try document.select("script[type=application/ld+json]").array().compactMap { script in
            try? JSONSerialization.jsonObject(with: Data(script.data().utf8)) as? [String: Any]
        }
        let products = structured.filter { $0["@type"] as? String == "Product" }
        guard products.count == 1, let data = products.first,
              let identity = data["@id"] as? String, let source = URL(string: identity),
              productID(from: source) == id,
              let canonical = data["url"] as? String, let publishedURL = URL(string: canonical),
              productID(from: publishedURL) == id,
              let brand = data["brand"] as? [String: Any], brand["name"] as? String == "8 seconds",
              try document.select("#goodsForm #brndGrpId").first()?.attr("value") == "8SBSS",
              try document.select("#goodsForm #bskGodGodNo").first()?.attr("value") == id,
              try document.select("#goodsForm #godTpCd").first()?.attr("value") == "GNRL_GOD",
              let sku = data["sku"] as? String, !sku.isEmpty,
              try document.select("#goodsForm #storeSapGodNo").first()?.attr("value") == sku,
              let name = data["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure.unverifiedProduct
        }

        let offer = data["offers"] as? [String: Any]
        let verifiedOffer: [String: Any]? = if let offer, offer["@type"] as? String == "Offer",
            offer["priceCurrency"] as? String == "KRW",
            let link = offer["url"] as? String, let offerURL = URL(string: link), productID(from: offerURL) == id {
            offer
        } else {
            nil
        }
        let options = try parseOptions(document, productID: id)
        let availability = availability(for: verifiedOffer?["availability"] as? String, options: options)
        let prices = try parsePrices(document, offer: verifiedOffer)
        let imageURL = (data["image"] as? [String])?.compactMap { URL(string: $0) }
            .first { $0.scheme == "https" && $0.host == "img.ssfshop.com" && $0.path.contains("/\(id)_") }

        return Product(
            id: id, sku: sku, name: name, color: data["color"] as? String, imageURL: imageURL, url: url,
            breadcrumbs: breadcrumbs(from: structured), regularPrice: prices.regular,
            salePrice: prices.sale, conditionalPrice: prices.conditional,
            availability: availability, options: options
        )
    }

    private static func breadcrumbs(from structured: [[String: Any]]) -> [Breadcrumb] {
        let values = structured.first { $0["@type"] as? String == "BreadcrumbList" }
        let entries = values?["itemListElement"] as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let label = entry["name"] as? String, !label.isEmpty,
                  let location = entry["item"] as? String, let url = URL(string: location), isStorefrontURL(url),
                  let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first(where: { $0.name == "dspCtgryNo" })?.value, !code.isEmpty else { return nil }
            return Breadcrumb(label: label, code: code)
        }
    }

    private static func parseOptions(_ document: Document, productID: String) throws -> [Option] {
        let elements = try document.select("input[name=sizeItmNo]").array()
        let options: [Option] = try elements.compactMap { input in
            let id = try input.attr("value")
            let size = try input.attr("sizeItmNm")
            guard id.range(of: #"^IT[0-9]+$"#, options: .regularExpression) != nil, !size.isEmpty,
                  try input.attr("id") == "sizeItmNo" + id,
                  try input.attr("brndGrpId") == "8SBSS",
                  let radio = try document.select("#ra_" + id).first(),
                  try radio.attr("name") == "singleItm_" + productID,
                  try radio.attr("value") == id,
                  let row = radio.parent(), try row.attr("id") == "li" + id else { return nil }

            let inventory = Int(try input.attr("onlineUsefulInvQty"))
            let state: Availability = switch (try input.attr("itmStatCd"), inventory) {
            case ("SALE_PROGRS", let count?) where count > 0 && !row.hasClass("disabled"):
                try input.attr("resveSaleGodYn") == "N" ? .inStock : .unknown
            case ("SLDOUT", let count?) where count <= 0 && row.hasClass("disabled"):
                .soldOut
            default:
                .unknown
            }
            return Option(id: id, size: size, availability: state)
        }
        guard options.count == elements.count, Set(options.map(\.id)).count == options.count,
              Set(options.map(\.size)).count == options.count else { return [] }
        return options
    }

    private static func availability(for source: String?, options: [Option]) -> Availability {
        switch source {
        case "https://schema.org/InStock":
            return options.isEmpty || options.contains(where: { $0.availability == .inStock }) ? .inStock : .unknown
        case "https://schema.org/OutOfStock":
            return options.contains(where: { $0.availability == .inStock }) ? .unknown : .soldOut
        default:
            return .unknown
        }
    }

    private static func parsePrices(_ document: Document, offer: [String: Any]?) throws
        -> (regular: Int?, sale: Int?, conditional: Int?) {
        guard let current = offer?["price"] as? Int, current > 0,
              let card = try document.select("main .detail-view .price-info .gods-price").first(),
              let visible = try card.select("em.price").first()?.text(), won(visible) == current,
              try document.select("#goodsForm #lastSalePrc").first()?.attr("value") == String(current) else {
            return (nil, nil, nil)
        }
        let originalText = try card.select("span.cost del").first()?.text()
        let previous = originalText.flatMap(won)
        let terms = try card.select(".tip-txt").text()
        let couponLabel = try card.select(".tip-desc dt").array().first { try $0.text() == "쿠폰할인" }
        let couponText = try couponLabel?.nextElementSibling()?.text()
        let isConditional = terms.contains("회원에 한하여") || terms.contains("즉시할인쿠폰")
            || (couponText.flatMap(won) ?? 0) > 0
        if isConditional {
            return (previous.flatMap { $0 > current ? $0 : nil }, nil, current)
        }
        if let previous, previous > current {
            return (previous, current, nil)
        }
        return (current, nil, nil)
    }

    private static func won(_ text: String) -> Int? {
        let number = text.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "원- "))
        guard number.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil else { return nil }
        return Int(number)
    }

    static func parseSizeChart(_ html: String, expectedProductID id: String) throws -> SizeChart {
        guard let url = sizeChartURL(productID: id) else { throw Failure.invalidURL }
        let document = try SwiftSoup.parseBodyFragment(html)
        let chartRoots = try document.select(".real-size-area").array()
        guard chartRoots.count == 1, let root = chartRoots.first,
              try root.attr("id") == "data_ruler_" + id else { throw Failure.unverifiedSizeChart }
        let tables = try root.select(".size-chart .chart-table table.tbl_info").array()
        guard tables.count == 1, let table = tables.first, let parent = table.parent() else {
            throw Failure.unverifiedSizeChart
        }
        // SSF also publishes the same chart inside a rich-text figure. The
        // unit belongs to this chart's header, never to another chart on the page.
        let container = parent.tagName() == "figure" && parent.hasClass("table") ? parent.parent() : parent
        guard let container, container.hasClass("chart-table"),
              try container.select(".chart-unit").size() == 1,
              try container.select(".chart-header > .chart-unit").text() == "(단위: cm)" else {
            throw Failure.unverifiedSizeChart
        }

        let rows = try table.select("tbody > tr").array()
        guard let header = rows.first, try header.select("th").text() == "사이즈" else {
            throw Failure.unverifiedSizeChart
        }
        guard try table.select("td[colspan], td[rowspan], th[colspan], th[rowspan]").isEmpty() else {
            throw Failure.unverifiedSizeChart
        }
        let labels = try header.select("td").array().map { try $0.text() }
        guard !labels.isEmpty, labels.allSatisfy({ !$0.isEmpty }), Set(labels).count == labels.count else {
            throw Failure.unverifiedSizeChart
        }

        var measurements = Array(repeating: [Measurement](), count: labels.count)
        var seen = Set<String>()
        for row in rows.dropFirst() {
            let label = try row.select("th").text()
            let values = try row.select("td").array().map { try $0.text() }
            guard !label.isEmpty, seen.insert(label).inserted, values.count == labels.count else {
                throw Failure.unverifiedSizeChart
            }
            for (index, value) in values.enumerated() {
                if value.isEmpty || value == "-" { continue }
                guard let number = Double(value), number.isFinite, number >= 0 else {
                    throw Failure.unverifiedSizeChart
                }
                if number > 0 {
                    measurements[index].append(Measurement(label: label, value: number, sourceValue: value))
                }
            }
        }

        let sizes = zip(labels, measurements).map { Size(label: $0, measurements: $1) }
        guard sizes.contains(where: { !$0.measurements.isEmpty }) else { throw Failure.unverifiedSizeChart }
        let diagram = try root.select("#rulerImg_" + id).first()?.attr("data-goods-lazy")
        let diagramURL = diagram.flatMap { URL(string: $0) }
        return SizeChart(url: url, diagramURL: diagramURL?.host == "img.ssfshop.com" && diagramURL?.scheme == "https"
            ? diagramURL : nil, sizes: sizes)
    }
}
