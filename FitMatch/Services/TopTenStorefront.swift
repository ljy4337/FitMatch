import Foundation
import SwiftSoup

/// Reads the Korean retailer's public product response for one colour-specific
/// goods number. Related colour cards and model measurements have no size identity here.
nonisolated enum TopTenStorefront {
    enum Failure: Error, Equatable {
        case invalidURL
        case responseUnavailable
        case unverifiedProduct
        case unverifiedOptions
        case unverifiedSizeChart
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

    struct Option: Sendable, Equatable {
        let id: String
        let code: String
        let label: String
        let sizeSection: String
        let availability: Availability
        let price: Int?
    }

    struct Size: Sendable, Equatable {
        let option: Option
        let measurements: [Measurement]
    }

    struct Product: Sendable {
        let id: String
        let modelID: String
        let url: URL
        let name: String
        let brandCode: String
        let brandName: String
        let colourCode: String
        let colourName: String
        let categoryCode: String
        let rulerGroup: String?
        let audience: String
        let regularPrice: Int?
        let price: Int?
        let availability: Availability
        let imageURL: URL?
        let rulerURL: URL?
        let sizes: [Size]
        let chartOnlyLabels: [String]
        let optionOnlyLabels: [String]
    }

    private struct Response: Decodable {
        let result: String
        let goods: Goods?
    }

    private struct Goods: Decodable {
        struct Core: Decodable {
            let godNo: String
            let dsgnGrpNo: String
            let godNm: String
            let brndId: String
            let godTpCd: String
            let godAprvSectCd: String
            let godSaleSectCd: String
            let saleTpCd: String
            let dspYn: String
            let recomendSexCd: String
            let stdCtgryNo: String
            let colorCd: String
            let colorNm: String
            let cvrPrc: Double?
        }

        struct Brand: Decodable {
            let brndId: String
            let brndNm: String
        }

        struct Category: Decodable {
            let acmsrGrpSectCd: String?
        }

        struct Price: Decodable {
            let salePrc: Double?
        }

        struct Item: Decodable {
            let godNo: String
            let itmNo: String
            let itmStatCd: String
            let optNm1: String
            let optValCd1: String
            let optValNm1: String
            let stdSizeSectCd: String
            let hasOptValCd2: String
            let hasOptValCd3: String
            let totUsefulInvQty: Int?
            let optAmt: Int?
        }

        let god: Core
        let sysBrnd: Brand
        let topTenBrandFlag: String

        let gdSizeLktb: String?
        let defaultImage: String?
        let acmsrImgUrl: String?
        let godStdCtgry: Category?
        let dspGodPrc: Price?
        let cnsgnSingleGoditmList: [Item]
        let godStockSoldoutYn: String?
        let godResveQty: Int?
        let godResveInvQty: Int?

        private enum CodingKeys: String, CodingKey {
            case god, sysBrnd, gdSizeLktb, defaultImage, acmsrImgUrl, godStdCtgry, dspGodPrc
            case cnsgnSingleGoditmList, godStockSoldoutYn, godResveQty, godResveInvQty
            case topTenBrandFlag = "toptenBrndYn"
        }
    }

    private static let host = "topten10.goodwearmall.com"
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func fetchProduct(from url: URL) async throws -> Data {
        guard let id = FitMatchProductURLRouting.topTenProductID(url) else { throw Failure.invalidURL }
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = host
        endpoint.path = "/product/api/view.json"
        endpoint.queryItems = [URLQueryItem(name: "godNo", value: id)]
        guard let requestURL = endpoint.url else { throw Failure.invalidURL }
        var request = URLRequest(url: requestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse,
              response.statusCode == 200, response.url == requestURL else { throw Failure.responseUnavailable }
        return data
    }

    static func parseProduct(_ data: Data, from url: URL) throws -> Product {
        guard let id = FitMatchProductURLRouting.topTenProductID(url),
              let canonical = URL(string: "https://\(host)/product/\(id)/detail")
        else { throw Failure.invalidURL }
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.result == "Y", let goods = response.goods else { throw Failure.unverifiedProduct }
        let god = goods.god
        guard god.godNo == id,
              god.dsgnGrpNo + god.colorCd == id,
              goods.topTenBrandFlag == "Y", god.brndId == "MS",
              goods.sysBrnd.brndId == "MSBR", goods.sysBrnd.brndNm == "TOPTEN10",
              god.godTpCd == "GNRL_GOD", god.godAprvSectCd == "APRV_COMPT", god.dspYn == "Y",
              god.stdCtgryNo.hasPrefix("A01"),
              ["MEN", "WOMEN", "ADULT_UNISEX"].contains(god.recomendSexCd),
              !god.godNm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !god.colorNm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Failure.unverifiedProduct }

        let basePrice = wholeWon(goods.dspGodPrc?.salePrc)
        let regular = god.saleTpCd == "GNRL_SALE" && goods.godResveQty == 0 && goods.godResveInvQty == 0
        let options = try goods.cnsgnSingleGoditmList.map { item in
            try parseOption(item, goods: goods, basePrice: basePrice, regular: regular)
        }
        guard Set(options.map(\.label)).count == options.count,
              Set(options.map(\.id)).count == options.count else { throw Failure.unverifiedOptions }
        let chart = try parseChart(goods.gdSizeLktb)
        let optionsByLabel = Dictionary(uniqueKeysWithValues: options.map { ($0.label, $0) })
        let sizes = chart.compactMap { entry in
            optionsByLabel[entry.label].map { Size(option: $0, measurements: entry.measurements) }
        }
        let chartLabels = Set(chart.map(\.label))
        let optionPrices = Set(options.map(\.price))
        let productPrice = optionPrices.count == 1 ? optionPrices.first.flatMap { $0 } : nil
        let productAvailability: Availability
        if options.contains(where: { $0.availability == .available }) {
            productAvailability = .available
        } else if !options.isEmpty && options.allSatisfy({ $0.availability == .soldOut }) {
            productAvailability = .soldOut
        } else {
            productAvailability = .unknown
        }

        let imagePath = goods.defaultImage
        let imageURL = imagePath.flatMap { path in
            path.split(separator: "/").last?.hasPrefix(id + "_") == true ? cdnURL(path, prefix: "/goods/") : nil
        }
        return Product(
            id: id, modelID: god.dsgnGrpNo, url: canonical, name: god.godNm,
            brandCode: god.brndId, brandName: goods.sysBrnd.brndNm, colourCode: god.colorCd, colourName: god.colorNm,
            categoryCode: god.stdCtgryNo, rulerGroup: goods.godStdCtgry?.acmsrGrpSectCd, audience: god.recomendSexCd,
            regularPrice: wholeWon(god.cvrPrc), price: productPrice, availability: productAvailability,
            imageURL: imageURL, rulerURL: goods.acmsrImgUrl.flatMap { cdnURL($0, prefix: "/goods/realsize/") },
            sizes: sizes,
            chartOnlyLabels: chart.map(\.label).filter { optionsByLabel[$0] == nil },
            optionOnlyLabels: options.map(\.label).filter { !chartLabels.contains($0) }
        )
    }

    private static func parseOption(
        _ item: Goods.Item, goods: Goods, basePrice: Int?, regular: Bool
    ) throws -> Option {
        let god = goods.god
        let label = item.optValNm1.trimmingCharacters(in: .whitespacesAndNewlines)
        let section = item.stdSizeSectCd
        let expectedSectionPrefix = switch god.recomendSexCd {
        case "MEN": "MALE_"
        case "WOMEN": "FEMALE_"
        default: "CMNUSE_"
        }
        guard item.godNo == god.godNo, item.optNm1 == "사이즈",
              item.hasOptValCd2 == "N", item.hasOptValCd3 == "N",
              !item.optValCd1.isEmpty, !label.isEmpty,
              item.itmNo == god.godNo + item.optValCd1,
              section.hasPrefix(expectedSectionPrefix)
        else { throw Failure.unverifiedOptions }
        let availability: Availability
        if item.itmStatCd == "SLDOUT", item.totUsefulInvQty == 0 {
            availability = .soldOut
        } else if regular, god.godSaleSectCd == "SALE_PROGRS", goods.godStockSoldoutYn == "N",
                  item.itmStatCd == "SALE_PROGRS", let stock = item.totUsefulInvQty, stock > 0 {
            availability = .available
        } else {
            availability = .unknown
        }
        let price: Int?
        if regular, let basePrice, let adjustment = item.optAmt {
            let total = basePrice.addingReportingOverflow(adjustment)
            price = !total.overflow && total.partialValue > 0 ? total.partialValue : nil
        } else {
            price = nil
        }
        return Option(id: item.itmNo, code: item.optValCd1, label: label,
                      sizeSection: section, availability: availability, price: price)
    }

    private static func parseChart(_ html: String?) throws -> [(label: String, measurements: [Measurement])] {
        guard let html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let document = try SwiftSoup.parseBodyFragment(html)
        let tables = try document.select("table")
        guard tables.count == 1, let table = tables.first(), try table.select("thead > tr").count == 1,
              let heading = try table.select("thead > tr").first()
        else { throw Failure.unverifiedSizeChart }
        let columns = try heading.children().array().map { try $0.text() }
        let labels = Array(columns.dropFirst())
        guard columns.first == "사이즈", !labels.isEmpty, labels.allSatisfy({ !$0.isEmpty }),
              Set(labels).count == labels.count else { throw Failure.unverifiedSizeChart }
        let rows = try table.select("tbody > tr").array()
        guard !rows.isEmpty else { throw Failure.unverifiedSizeChart }
        var measurements = Array(repeating: [Measurement](), count: labels.count)
        var rowLabels = Set<String>()
        for row in rows {
            let cells = row.children().array()
            guard cells.count == columns.count, cells.first?.tagName() == "th",
                  cells.dropFirst().allSatisfy({ $0.tagName() == "td" })
            else { throw Failure.unverifiedSizeChart }
            let rowLabel = try cells[0].text()
            guard !rowLabel.isEmpty, rowLabels.insert(rowLabel).inserted else { throw Failure.unverifiedSizeChart }
            for index in labels.indices {
                let sourceValue = try cells[index + 1].text()
                guard sourceValue.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
                      let value = Double(sourceValue), value.isFinite
                else { throw Failure.unverifiedSizeChart }
                measurements[index].append(Measurement(label: rowLabel, value: value, sourceValue: sourceValue))
            }
        }
        return zip(labels, measurements).map { (label: $0.0, measurements: $0.1) }
    }

    private static func cdnURL(_ path: String, prefix: String) -> URL? {
        guard path.hasPrefix(prefix),
              path.range(of: #"^/[A-Za-z0-9_/-]+\.(jpg|jpeg|png|webp)$"#, options: .regularExpression) != nil
        else { return nil }
        return URL(string: "https://img.goodwearmall.com" + path)
    }

    private static func wholeWon(_ amount: Double?) -> Int? {
        guard let amount, amount > 0 else { return nil }
        return Int(exactly: amount)
    }
}
