import Foundation
import SwiftSoup

/// Reads the Korean Andar product detail page, its official SKU offers,
/// and the garment charts embedded in that same page.
nonisolated enum AndarStorefront {
    enum Failure: Error, Equatable {
        case invalidURL
        case responseUnavailable
        case unverifiedProduct
        case unverifiedSizeChart
        case unitEvidenceRequired
        case unverifiedSelection
    }

    enum Availability: String, Sendable {
        case available = "AVAILABLE"
        case soldOut = "SOLD_OUT"
        case unknown = "UNKNOWN"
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

    struct Chart: Sendable, Equatable {
        let length: String?
        let color: String?
        let diagramURL: URL?
        let sizes: [Size]
        var unitEvidenceURL: URL? = nil

        var label: String? {
            guard let length, let color else { return length }
            return length + " - " + color
        }
    }

    struct Option: Sendable, Equatable {
        let itemCode: String
        let sku: String
        let size: String
        let originalSize: String
        let length: String?
        let color: String
        let originalColor: String
        let styleCode: String
        let price: Int?
        let availability: Availability
    }

    struct Product: Sendable {
        let id: String
        let groupID: String
        let name: String
        let url: URL
        let imageURL: URL?
        let selectedItemCode: String?
        let sizeGuideAudience: String?
        let categoryAudience: String?
        let categoryListing: String?
        let audienceEvidence: String?
        let bundleCount: Int?
        let options: [Option]
        let charts: [Chart]
    }

    private struct ProductGroup: Decodable {
        let type: String
        let id: String?
        let productGroupID: String?
        let name: String?
        let variesBy: [String]?
        let hasVariant: [Variant]?
        let sku: String?
        let brand: Variant.Brand?
        let offers: Variant.Offer?

        private enum CodingKeys: String, CodingKey {
            case type = "@type", id = "@id"
            case productGroupID, name, variesBy, hasVariant, sku, brand, offers
        }
    }

    private struct Variant: Decodable {
        struct Property: Decodable {
            let name: String
            let value: String
        }

        struct Offer: Decodable {
            let url: String
            let priceCurrency: String?
            let price: Int?
            let availability: String?
        }

        struct Brand: Decodable {
            let name: String
        }

        let sku: String
        let size: String
        let color: String
        let brand: Brand
        let additionalProperty: [Property]?
        let offers: Offer
    }

    private struct PurchaseOption: Decodable {
        let is_display: String?
        let is_selling: String?
        let is_auto_soldout: String?
        let is_reserve_stat: String?
        let stock_number: Int?
        let option_price: Int?
        let option_value_orginal: [String]?
    }

    private static let hookTypes = ["후크형", "노후크형"]

    static func chartAxisKey(_ value: String) -> String {
        hookTypes.contains(value) ? "andar_type" : "andar_length"
    }
    private static let padTypes = ["볼륨업", "퍼포먼스"]
    private static let knownLengths = ["숏", "롱", "스탠다드", "8.2부", "9부"]
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func fetchProduct(from url: URL) async throws -> String {
        guard let id = FitMatchProductURLRouting.andarProductID(url),
              var components = URLComponents(string: "https://andar.co.kr/product/detail.html") else {
            throw Failure.invalidURL
        }
        // Request the product group even for an item link. The item page
        // publishes only the selected SKU and omits the related sizes.
        components.queryItems = [URLQueryItem(name: "product_no", value: id)]
        guard let requestURL = components.url else { throw Failure.invalidURL }
        let request = URLRequest(url: requestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              let finalURL = response.url,
              FitMatchProductURLRouting.andarProductID(finalURL) == id,
              FitMatchProductURLRouting.andarItemCode(finalURL) == nil,
              let html = String(data: data, encoding: .utf8), !html.isEmpty else {
            throw Failure.responseUnavailable
        }
        return html
    }

    static let chartUnitReference = URL(string: "https://andar.co.kr/product/detail.html?product_no=9060")!
    private static let chartUnitStyles: Set<String> = [
        "AMPBT-37BLK", "AMPBT-37BLU", "AMPBT-37CRM", "AMPBT-37DGY", "AMPBT-37GRY"
    ]

    static func parseProduct(_ html: String, from url: URL, unitReferenceHTML: String? = nil) throws -> Product {
        guard let id = FitMatchProductURLRouting.andarProductID(url) else { throw Failure.invalidURL }
        let selectedItemCode = FitMatchProductURLRouting.andarItemCode(url)
        let bundle: BundleOptions?
        if html.contains("var set_product_data = '") {
            guard selectedItemCode == nil else { throw Failure.unverifiedSelection }
            bundle = try repeatedGarment(in: html, id: id)
        } else {
            bundle = nil
        }
        let document = try SwiftSoup.parse(html)
        let groups = try document.select("script[type=application/ld+json]").array().compactMap { script in
            try? JSONDecoder().decode(ProductGroup.self, from: Data(script.data().utf8))
        }.filter { $0.type == "ProductGroup" || $0.type == "Product" }
        let expectedGroupID = "cafe24_andar01_1_" + id
        guard groups.count == 1, let group = groups.first,
              let canonical = group.id.flatMap({ URL(string: $0) }),
              FitMatchProductURLRouting.andarProductID(canonical) == id,
              FitMatchProductURLRouting.andarItemCode(canonical) == nil,
              let name = group.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw Failure.unverifiedProduct
        }
        let charts: [Chart]
        let options: [Option]
        if let bundle {
            guard group.type == "Product", group.sku == expectedGroupID, group.brand?.name == "안다르",
                  group.offers?.url == group.id, name == bundle.name else { throw Failure.unverifiedProduct }
            charts = try parseCharts(document, productURL: canonical, productName: bundle.garment, isPack: true)
            options = bundle.options
        } else {
            guard group.type == "ProductGroup", group.productGroupID == expectedGroupID,
                  let variants = group.hasVariant, !variants.isEmpty,
                  let variation = group.variesBy,
                  [["size", "color"], ["size", "기장", "color"],
                   ["타입", "size", "color"], ["size", "color", "브라패드 타입"]].contains(variation) else {
                throw Failure.unverifiedProduct
            }
            charts = try parseCharts(document, productURL: canonical, productName: name,
                                     unitReferenceHTML: unitReferenceHTML)
            let validLengths = Set(charts.compactMap(\.length))
            let mapper: [String: String]? = scriptValue("option_value_mapper", in: html)
            let stock: [String: PurchaseOption]? = scriptValue("option_stock_data", in: html)
            options = try variants.map { variant in
                try parseOption(variant, id: id, groupID: expectedGroupID, variation: variation,
                                validLengths: validLengths, mapper: mapper, stock: stock)
            }
        }
        if charts.contains(where: { $0.unitEvidenceURL != nil }) {
            guard Set(options.map(\.styleCode)) == chartUnitStyles else {
                throw Failure.unverifiedSizeChart
            }
        }
        guard Set(options.map(\.itemCode)).count == options.count else { throw Failure.unverifiedProduct }
        let styleGroups = Dictionary(grouping: options, by: \.styleCode)
        for options in styleGroups.values {
            guard Set(options.map(\.size)).count * (bundle?.count ?? 1) == options.count,
                  Set(options.map(\.originalColor)).count == 1,
                  Set(options.map(\.length)).count == 1 else { throw Failure.unverifiedProduct }
        }
        if let selectedItemCode, !options.contains(where: { $0.itemCode == selectedItemCode }) {
            throw Failure.unverifiedSelection
        }
        var canonicalComponents = URLComponents(url: canonical, resolvingAgainstBaseURL: false)
        if let selectedItemCode {
            // A detail.html URL carries the product identity in the query.
            var fields = canonicalComponents?.queryItems?.filter { $0.name == "product_no" } ?? []
            fields.append(URLQueryItem(name: "item_code", value: selectedItemCode))
            canonicalComponents?.queryItems = fields
        }
        guard let canonicalURL = canonicalComponents?.url,
              FitMatchProductURLRouting.andarProductID(canonicalURL) == id,
              FitMatchProductURLRouting.andarItemCode(canonicalURL) == selectedItemCode else {
            throw Failure.unverifiedProduct
        }
        // The first Open Graph image is Andar's site thumbnail. Only keep a
        // distinct product photograph for the item shown in the Closet.
        let photos = try document.select("meta[property=og:image]").array().compactMap { meta -> URL? in
            guard let photo = Self.imageURL(try meta.attr("content"), relativeTo: canonicalURL),
                  photo.path.hasPrefix("/web/product/") else { return nil }
            return photo
        }
        let imageURL = Set(photos).count == 1 ? photos.first : nil
        let audienceLabels = try document.select("tr:has(th)").array().compactMap { row -> String? in
            guard try row.children().first()?.text() == "국가별사이즈표" else { return nil }
            return try row.children().last()?.text()
        }
        let distinctAudienceLabels = Set(audienceLabels)
        let audience = distinctAudienceLabels.count == 1 ? distinctAudienceLabels.first : nil
        let categoryLabels = try document.select(".xans-product-headcategory.displaynone a[href]").array()
            .compactMap { link -> String? in
                let label = try link.text()
                guard label == "우먼즈" || label == "맨즈",
                      let resource = URL(string: try link.attr("href"), relativeTo: canonicalURL)?.absoluteURL,
                      resource.scheme == "https", resource.host == canonicalURL.host,
                      resource.user == nil, resource.password == nil, resource.port == nil,
                      resource.path.range(of: "^/category/" + label + #"/[0-9]+/?$"#,
                                          options: .regularExpression) != nil else { return nil }
                return label
            }
        // The request strips caller-supplied cate_no. Only independently
        // verified listing cards for the same parent ID may supplement it.
        let listings = AndarCategories.pages.filter { page in
            Int(id).map(page.products.contains) == true
        }
        let corroboration = verifiedAudience(id: id, options: options, repeatedCount: bundle?.count)
        let distinctCategoryLabels = Set(
            categoryLabels + listings.map(\.audience) + (corroboration.map { [$0.label] } ?? [])
        )
        let categoryAudience = distinctCategoryLabels.count == 1 ? distinctCategoryLabels.first : nil
        let hasConflictingEvidence = distinctAudienceLabels.count > 1 || distinctCategoryLabels.count > 1
            || (categoryAudience != nil && audience != nil && categoryAudience != audience)
        return Product(id: id, groupID: expectedGroupID, name: name, url: canonicalURL,
                       imageURL: imageURL, selectedItemCode: selectedItemCode,
                       sizeGuideAudience: hasConflictingEvidence ? nil : audience,
                       categoryAudience: hasConflictingEvidence ? nil : categoryAudience,
                       categoryListing: hasConflictingEvidence ? nil : listings.map {
                           "\($0.category)/\($0.page)"
                       }.joined(separator: ","),
                       audienceEvidence: hasConflictingEvidence ? nil : corroboration?.basis,
                       bundleCount: bundle?.count, options: options, charts: charts)
    }

    // 9973 was classified at the official mobile breadcrumb "블프 - 맨즈 - 하의 - 조거팬츠"
    // for product path .../9973/%7B. 14744 had "블프 - 언더웨어 ~70% 특가 - 우먼즈"
    // at https://andar.co.kr/product/detail.html?cate_no=5741&display_group=1&product_no=14744.
    // The current records must still supply the same official style identities.
    private static func verifiedAudience(id: String, options: [Option], repeatedCount: Int?)
        -> (label: String, basis: String)? {
        if let repeatedCount {
            guard (id == "18866" && repeatedCount == 4) || (id == "18973" && repeatedCount == 2) else {
                return nil
            }
            // 16698 and 18859 appear in the first page of the official
            // women's bra category (4726). Both closures in these same-garment
            // packs have the complete set of manufacturer style identities.
            let colors = ["BBL", "BEG", "BLK", "BLU", "BRW", "DBG", "GRN", "LBG", "LBL",
                          "LGN", "LGY", "LPK", "LPP", "NAV", "PNK", "WHT", "YLW"]
            let hooks = Set(options.filter { $0.length == "후크형" }.map(\.styleCode))
            let closed = Set(options.filter { $0.length == "노후크형" }.map(\.styleCode))
            guard options.allSatisfy({ $0.length == "후크형" || $0.length == "노후크형" }),
                  hooks == Set(colors.map { "ANFIB-04" + $0 }),
                  closed == Set(colors.map { "ANPIB-01" + $0 }) else { return nil }
            return ("우먼즈", "same_garment_styles:16698,18859:4726/1")
        }

        let styles = Set(options.map(\.styleCode))
        if id == "9973", styles == ["MMFJT-28BLK", "MMFJT-28BLU", "MMFJT-28LBG", "MMFJT-28MGY"] {
            return ("맨즈", "official_category_snapshot:9973:5080")
        }
        if id == "14744", styles == ["AOPIB-03BLK", "AOPIB-03DBG", "AOPIB-03LBG"] {
            return ("우먼즈", "official_category_snapshot:14744:5741")
        }
        return nil
    }

    private struct BundleInfo: Decodable {
        let product_no: Int
        let product_name: String
        let set_product_type: String
    }

    private struct BundleSlot: Decodable {
        let product_name: String
        let product_code: String
        let quantity: Int
        let item_type: String
        let option_value_mapper: String
        let option_stock_data: String
    }

    private struct BundleOptions {
        let name: String
        let garment: String
        let count: Int
        let options: [Option]
    }

    // Cafe24 publishes one Product for the entire pack. Keep that ID. A
    // shared chart is valid only when every slot has identical garment options.
    private static func repeatedGarment(in html: String, id: String) throws -> BundleOptions {
        guard let info: BundleInfo = scriptValue("set_product_data", in: html),
              String(info.product_no) == id, info.set_product_type == "C",
              let prefix = info.product_name.range(of: #"^\[(1&1|1\+1|[2-9] SET)\] "#, options: .regularExpression),
              let slots: [String: BundleSlot] = scriptValue("set_option_data", in: html),
              slots.count >= 2, Set(slots.values.map(\.product_code)).count == slots.count
        else { throw Failure.unverifiedProduct }
        let count = slots.count
        // In the winter leggings pack, only the slot titles carry the promotion.
        let titles = Set(slots.values.map(\.product_name))
        let matchesParent = ["", "[NEW컬러] "].contains { tag in
            titles == Set((1...count).map { tag + info.product_name + " 선택 \($0))" })
        }
        let pair = info.product_name.hasPrefix("[1&1] ") || info.product_name.hasPrefix("[1+1] ")
        guard matchesParent, info.product_name.hasPrefix("[\(count) SET] ") || (count == 2 && pair) else {
            throw Failure.unverifiedProduct
        }
        let garment = String(info.product_name[prefix.upperBound...])
        guard !garment.isEmpty else { throw Failure.unverifiedProduct }

        var axes: Set<String>?
        var options = [Option]()
        for slot in slots.values {
            guard slot.quantity == 1, slot.item_type == "setproduct",
                  let values = try? JSONDecoder().decode([String: String].self, from: Data(slot.option_value_mapper.utf8)),
                  !values.isEmpty, axes == nil || axes == Set(values.keys),
                  let stock = try? JSONDecoder().decode([String: PurchaseOption].self, from: Data(slot.option_stock_data.utf8))
            else { throw Failure.unverifiedProduct }
            axes = Set(values.keys)
            for (key, code) in values {
                let original = key.components(separatedBy: "#$%")
                var fields = original
                let pad = fields.count == 3 && padTypes.contains(fields[2]) ? fields.removeLast() : nil
                let hook = fields.count == 3 && hookTypes.contains(fields[0]) ? fields.removeFirst() : nil
                guard code.hasPrefix(slot.product_code),
                      code.range(of: #"^P[A-Z0-9]{11}$"#, options: .regularExpression) != nil,
                      stock[code]?.option_value_orginal == original, fields.count == 2 || fields.count == 3,
                      let size = chartSize(fields[0]), let label = fields.last,
                      let style = label.range(of: #"^\[[A-Z0-9-]+\] "#, options: .regularExpression),
                      style.upperBound < label.endIndex else { throw Failure.unverifiedSelection }
                let length = fields.count == 3 ? fields[1] : hook
                var color = String(label[style.upperBound...])
                if fields.count == 3 {
                    guard knownLengths.contains(fields[1]) else { throw Failure.unverifiedSelection }
                    if let printed = knownLengths.first(where: { color.hasPrefix($0 + " ") }) {
                        guard printed == fields[1] else { throw Failure.unverifiedSelection }
                        color = String(color.dropFirst(printed.count + 1))
                        guard !color.isEmpty else { throw Failure.unverifiedSelection }
                    }
                }
                let styleKey = String(label[style].dropFirst().dropLast(2)) + (pad.map { ":" + $0 } ?? "")
                // A slot has a purchase code, but no independent price or stock quote.
                options.append(Option(itemCode: code, sku: code, size: size, originalSize: fields[0],
                                      length: length, color: color, originalColor: label,
                                      styleCode: styleKey,
                                      price: nil, availability: .unknown))
            }
        }
        return BundleOptions(name: info.product_name, garment: garment, count: count, options: options)
    }

    private static func parseOption(
        _ variant: Variant, id: String, groupID: String, variation: [String], validLengths: Set<String>,
        mapper: [String: String]?, stock: [String: PurchaseOption]?
    ) throws -> Option {
        guard variant.brand.name == "안다르", let url = URL(string: variant.offers.url),
              FitMatchProductURLRouting.andarProductID(url) == id,
              let itemCode = FitMatchProductURLRouting.andarItemCode(url),
              variant.sku == groupID + "_" + itemCode,
              let size = chartSize(variant.size),
              let styleMatch = variant.color.range(of: #"^\[[A-Z0-9-]+\]\s+"#, options: .regularExpression),
              let endOfCode = variant.color.firstIndex(of: "]") else {
            throw Failure.unverifiedProduct
        }
        let colorLabel = String(variant.color[styleMatch.upperBound...])
        let printedLength = knownLengths.first { colorLabel.hasPrefix($0 + " ") }
        let lengths = variant.additionalProperty?.filter { $0.name == "기장" }.map(\.value) ?? []
        let length: String?
        var accessory: String?
        if variation.contains("타입") {
            guard let properties = variant.additionalProperty, properties.count == 1,
                  let property = properties.first, property.name == "타입",
                  hookTypes.contains(property.value + "형") else { throw Failure.unverifiedSelection }
            length = property.value + "형"
        } else if variation.contains("브라패드 타입") {
            guard let properties = variant.additionalProperty, properties.count == 1,
                  let property = properties.first, property.name == "브라패드 타입",
                  padTypes.contains(property.value) else { throw Failure.unverifiedSelection }
            length = nil
            accessory = property.value
        } else if variation.contains("기장") {
            guard lengths.count == 1, let declared = lengths.first,
                  validLengths.contains(declared),
                  printedLength == nil || printedLength == declared else { throw Failure.unverifiedSelection }
            length = declared
        } else {
            guard lengths.isEmpty else { throw Failure.unverifiedSelection }
            length = printedLength
        }
        guard length.map(validLengths.contains) ?? validLengths.isEmpty else {
            throw Failure.unverifiedSelection
        }
        let color = length.flatMap { label in printedLength == label
            ? String(colorLabel.dropFirst(label.count + 1)) : nil
        } ?? colorLabel
        guard !color.isEmpty else { throw Failure.unverifiedProduct }
        let optionValues: [String]
        if variation.contains("타입"), let length {
            optionValues = [String(length.dropLast()), variant.size, variant.color]
        } else if let accessory {
            optionValues = [variant.size, variant.color, accessory]
        } else if variation.contains("기장"), let length {
            optionValues = [variant.size, length, variant.color]
        } else {
            optionValues = [variant.size, variant.color]
        }
        let entry = stock?[itemCode]
        let verifiesPurchaseOption = mapper?[optionValues.joined(separator: "#$%")] == itemCode
            && entry?.option_value_orginal == optionValues
        let price = variant.offers.price.flatMap { amount in
            verifiesPurchaseOption && variant.offers.priceCurrency == "KRW"
                && amount > 0 && entry?.option_price == amount ? amount : nil
        }
        let availability: Availability
        if verifiesPurchaseOption, entry?.is_display == "T", entry?.is_reserve_stat == "N" {
            switch variant.offers.availability {
            case "https://schema.org/InStock" where entry?.is_selling == "T"
                && entry?.is_auto_soldout == "F" && entry?.stock_number != 0:
                availability = .available
            case "https://schema.org/OutOfStock" where entry?.is_auto_soldout == "T"
                || entry?.is_selling == "F" || entry?.stock_number == 0:
                availability = .soldOut
            default:
                availability = .unknown
            }
        } else {
            availability = .unknown
        }
        return Option(itemCode: itemCode, sku: variant.sku, size: size, originalSize: variant.size,
                      length: length, color: color, originalColor: variant.color,
                      styleCode: String(variant.color[variant.color.index(after: variant.color.startIndex)..<endOfCode])
                        + (accessory.map { ":" + $0 } ?? ""),
                      price: price, availability: availability)
    }

    private static func chartSize(_ label: String) -> String? {
        let value = label.trimmingCharacters(in: .whitespacesAndNewlines)
        // Retailer offers append body-size descriptors such as M (28~30).
        // The garment chart uses the exact leading size token.
        let size = value.replacingOccurrences(of: #"\s+\([^()]+\)$"#, with: "", options: .regularExpression)
        guard SizeTokenNormalizer.isValid(size) else { return nil }
        return size
    }

    private static func parseCharts(
        _ document: Document, productURL: URL, productName: String, isPack: Bool = false,
        unitReferenceHTML: String? = nil
    ) throws -> [Chart] {
        let tables = try document.select("#prdDetail ul.size_plex, #prdDetail ul.accordion_table").array()
        let charts: [Chart] = try tables.compactMap { table in
            let rows = table.children().array()
            guard let header = rows.first, header.tagName() == "li",
                  let headerLabel = try header.children().first()?.text() else { return nil }
            let needsUnitEvidence = headerLabel == "Size"
                && !isPack && FitMatchProductURLRouting.andarProductID(productURL) == "8794"
            guard headerLabel == "Size/cm" || needsUnitEvidence else { return nil }
            let sizes = try header.children().array().dropFirst().map { tag in
                let label = try tag.text()
                guard tag.tagName() == "span", SizeTokenNormalizer.isValid(label) else {
                    throw Failure.unverifiedSizeChart
                }
                return label
            }
            guard !sizes.isEmpty, rows.count > 1,
                  Set(sizes.map(SizeTokenNormalizer.normalizedKey(for:))).count == sizes.count else {
                throw Failure.unverifiedSizeChart
            }
            let body: [[Measurement]] = try rows.dropFirst().map { row in
                let cells = row.children().array()
                guard row.tagName() == "li", let title = cells.first, title.tagName() == "strong",
                      cells.count == sizes.count + 1 else { throw Failure.unverifiedSizeChart }
                let label = try title.text()
                guard !label.isEmpty else { throw Failure.unverifiedSizeChart }
                return try cells.dropFirst().map { cell in
                    let source = try cell.text()
                    guard cell.tagName() == "span",
                          source.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
                          let value = Double(source), value.isFinite, value > 0 else {
                        throw Failure.unverifiedSizeChart
                    }
                    return Measurement(label: label, value: value, sourceValue: source)
                }
            }
            let title = try precedingChartTitle(table)
            let white = isPack && knownLengths.contains { title == productName + " (" + $0 + ") - 화이트" }
            let lengthTitle = white ? title.map { String($0.dropLast(" - 화이트".count)) } : title
            let length = (knownLengths + hookTypes).first {
                lengthTitle == productName + " (" + $0 + ")" || lengthTitle == productName + " - " + $0
            }
            guard lengthTitle == nil || lengthTitle == productName || length != nil else {
                throw Failure.unverifiedSizeChart
            }
            let panel = table.hasClass("size_plex") ? table.parent() : table.parent()?.parent()
            let imageNodes = try panel?.select("img[src]").array() ?? []
            let diagram = imageNodes.count == 1
                ? try imageURL(imageNodes[0].attr("src"), relativeTo: productURL) : nil
            let unitEvidence: URL?
            if needsUnitEvidence {
                guard diagram?.path == "/web/andar/img/detail/product/ampbt37/250826/images/size_info.jpg" else {
                    throw Failure.unverifiedSizeChart
                }
                guard let unitReferenceHTML else { throw Failure.unitEvidenceRequired }
                let expectedRows = [sizes] + body.compactMap { row in
                    row.first.map { [$0.label] + row.map(\.sourceValue) }
                }
                guard try confirmsChartUnit(unitReferenceHTML, productName: productName, rows: expectedRows) else {
                    throw Failure.unverifiedSizeChart
                }
                unitEvidence = chartUnitReference
            } else {
                unitEvidence = nil
            }
            return Chart(length: length, color: white ? "화이트" : nil, diagramURL: diagram,
                         sizes: sizes.enumerated().map { index, size in
                             Size(label: size, measurements: body.map { $0[index] })
                         }, unitEvidenceURL: unitEvidence)
        }
        guard !charts.isEmpty, Set(charts.map(\.label)).count == charts.count,
              charts.count == 1 || charts.allSatisfy({ $0.length != nil }) else {
            throw Failure.unverifiedSizeChart
        }
        return charts
    }

    // The 9060 set publishes the exact Y-back component chart with an
    // explicit cm header. It is used only to confirm the unit of our own rows.
    private static func confirmsChartUnit(
        _ html: String, productName: String, rows: [[String]]
    ) throws -> Bool {
        let document = try SwiftSoup.parse(html)
        let groups = try document.select("script[type=application/ld+json]").array().compactMap { script in
            try? JSONDecoder().decode(ProductGroup.self, from: Data(script.data().utf8))
        }.filter { $0.type == "Product" || $0.type == "ProductGroup" }
        guard groups.count == 1, let group = groups.first, group.type == "Product",
              group.sku == "cafe24_andar01_1_9060", group.brand?.name == "안다르",
              group.offers?.url == group.id,
              let canonical = group.id.flatMap(URL.init(string:)),
              FitMatchProductURLRouting.andarProductID(canonical) == "9060",
              let choices: [String: BundleSlot] = scriptValue("set_option_data", in: html),
              let component = choices["15658"], component.quantity == 1, component.item_type == "setproduct",
              let mapper = try? JSONDecoder().decode([String: String].self, from: Data(component.option_value_mapper.utf8)),
              !mapper.isEmpty, mapper.values.allSatisfy({ $0.hasPrefix(component.product_code) }) else { return false }
        let colors = mapper.keys.compactMap { key -> String? in
            let fields = key.components(separatedBy: "#$%")
            guard fields.count == 2,
                  let code = fields[1].range(of: #"^\[AMPBT-37[A-Z]{3}\] "#, options: .regularExpression) else {
                return nil
            }
            return String(fields[1][code].dropFirst().dropLast(2))
        }
        guard colors.count == mapper.count, Set(colors) == chartUnitStyles else { return false }
        let charts = try document.select("#prdDetail ul.size_plex").array().filter {
            try precedingChartTitle($0) == productName
        }
        guard charts.count == 1, let chart = charts.first else { return false }
        let cells = try chart.children().array().map { row in
            try row.children().array().map { try $0.text() }
        }
        guard cells.first?.first == "Size/cm" else { return false }
        return [Array(cells[0].dropFirst())] + Array(cells.dropFirst()) == rows
    }

    private static func precedingChartTitle(_ table: Element) throws -> String? {
        if table.hasClass("size_plex"),
           let previous = try table.previousElementSibling(), previous.hasClass("sizeName") {
            return try previous.text()
        }
        if table.hasClass("accordion_table"),
           let previous = try table.parent()?.previousElementSibling(), previous.hasClass("sizeName") {
            return try previous.text()
        }
        return nil
    }

    private static func imageURL(_ path: String, relativeTo url: URL) -> URL? {
        guard let image = URL(string: path, relativeTo: url)?.absoluteURL, image.scheme == "https",
              image.user == nil, image.password == nil, image.port == nil,
              ["andar.co.kr", "www.andar.co.kr", "m.andar.co.kr", "cdn.andar-publish.com", "cafe24img.poxo.com"]
                .contains(image.host ?? "") else { return nil }
        return image
    }

    private static func scriptValue<T: Decodable>(_ name: String, in html: String) -> T? {
        // Large option assignments exceed ICU's repetition stack. Match only the
        // declaration and decode the quoted JSON without evaluating JavaScript.
        let declaration = #"\bvar\s+"# + name + #"\s*=\s*'"#
        guard let start = html.range(of: declaration, options: .regularExpression)?.upperBound,
              let end = html.range(of: #"'\s*;"#, options: .regularExpression,
                                   range: start..<html.endIndex)?.lowerBound,
              let encoded = try? JSONDecoder().decode(
                String.self, from: Data(("\"" + html[start..<end] + "\"").utf8)
              ) else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(encoded.utf8))
    }
}
