#if FITMATCH_QA && targetEnvironment(simulator)
import XCTest
@testable import FitMatch

/// Observe the exact page that the retail parser used so unpinned links need only one WebKit load.
private actor AuditPage: ZARAProductPageLoading {
    var captured: ZARAProductPage?
    func load(url: URL) async throws -> ZARAProductPage {
        let page = try await ZARAWebViewProductPageLoader().load(url: url)
        captured = page
        return page
    }
}

/// Read-only retailer probe. No persistence calls. Only explicit QA inputs are accepted.
@MainActor
final class Retailer400AuditTests: XCTestCase {
    struct Input: Decodable {
        let key: String
        let url: String
        let retailer: String
    }

    /// Optional, offline replay of anonymized QA decisions against the matching
    /// runtime and storefront observations. No credentials or network calls.
    func testObservedPurchaseDecisions() async throws {
        guard let file = ProcessInfo.processInfo.environment["FITMATCH_QA_DECISION_REPLAY"] else {
            throw XCTSkip("Requires an explicit anonymized QA replay file")
        }
        struct Replay: Decodable {
            let decision: Data
            let preview: VNextEligibleCandidateSizesDTO?
            let runtime: VNextProductRuntimeDTO
            let owner: UUID
            let label: String?
            let item: String
            let inventory: [FitMatchDiscovery.SizeAvailability]?
            let checkedAt: TimeInterval
            let expected: FitMatchDiscovery.Stock
        }

        let rows = try JSONDecoder().decode([Replay].self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        XCTAssertFalse(rows.isEmpty)
        for (index, row) in rows.enumerated() {
            let snapshot = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: row.decision)
            try snapshot.validate(owner: row.owner)
            if let preview = row.preview {
                try PersonalSizeService.validatePreviews(snapshot, source: row.runtime.product?.sourceCode) { _ in preview }
                if snapshot.sourcePolicy != nil, !snapshot.citedGarments.isEmpty {
                    XCTAssertThrowsError(try PersonalSizeService.validatePreviews(snapshot, source: "other") { _ in preview })
                    let json = try XCTUnwrap(String(data: row.decision, encoding: .utf8))
                    let bad = json.replacingOccurrences(of: "eight_seconds:realSize:", with: "different:realSize:")
                    let broken = try PersonalSizeService.decode(PersonalSizeSnapshot.self, data: Data(bad.utf8))
                    XCTAssertThrowsError(try PersonalSizeService.validatePreviews(broken, source: snapshot.source) { _ in preview })
                }
            }
            let presentation = PersonalSizePresentation(snapshot: snapshot)
            XCTAssertEqual(presentation.selection?.label, row.label, "Replay \(index)")
            #if FITMATCH_QA
            if let hint = snapshot.widthHint {
                XCTAssertEqual(snapshot.validatedHint?.sizeId, hint.sizeId, "Replay \(index)")
                let label = try XCTUnwrap(snapshot.sizes.first { $0.id == hint.sizeId }?.label)
                XCTAssertTrue(presentation.title.hasSuffix("기준 " + label))
                XCTAssertNil(presentation.selection)
            }
            if snapshot.source == "eight_seconds", snapshot.status == .largeDifference, let best = snapshot.results.first(where: { $0.ranking == 1 }) {
                XCTAssertTrue(presentation.title.contains(best.label))
                XCTAssertFalse(presentation.purchaseTitle.contains("추천"))
            }
            #endif
            var at = Date(timeIntervalSince1970: row.checkedAt)
            var quote = PersonalSizeStock.confirmed(for: snapshot, runtime: row.runtime)
            if quote == nil, row.runtime.product?.sourceCode == "musinsa" {
                quote = await PersonalSizeStock.musinsa(for: snapshot, runtime: row.runtime) { item in
                    XCTAssertEqual(item, row.item)
                    return row.inventory
                }
                at = .now
            }
            let status = quote?.status(for: snapshot, at: at) ?? .unknown
            XCTAssertEqual(status, row.expected, "Replay \(index)")
            if let quote { XCTAssertEqual(quote.status(for: snapshot, at: quote.expires), .unknown) }
            if row.label == nil {
                XCTAssertNil(quote)
                XCTAssertNil(presentation.stockNotice(for: status))
            } else if status == .soldOut {
                XCTAssertTrue(presentation.stockNotice(for: status)?.contains("품절") == true)
                XCTAssertFalse(presentation.purchaseTitle(for: status).contains("추천"))
            }
        }
    }

    func testIndependentSamples() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FITMATCH_RETAILER_SAMPLE_DIR"] else {
            throw XCTSkip("Explicit public sample input required")
        }
        let path = URL(fileURLWithPath: dir, isDirectory: true)
        let names = (ProcessInfo.processInfo.environment["FITMATCH_RETAILER_NAMES"] ?? "musinsa,zara,eightseconds,uniqlo").split(separator: ",").map(String.init)
        let start = Int(ProcessInfo.processInfo.environment["FITMATCH_RETAILER_START"] ?? "") ?? 0
        let limit = Int(ProcessInfo.processInfo.environment["FITMATCH_RETAILER_LIMIT"] ?? "") ?? 100
        var tasks: [Task<Void, Error>] = []
        for name in names {
            let inputs = try JSONDecoder().decode([Input].self, from: Data(contentsOf: path.appendingPathComponent(name + ".json")))
            XCTAssertEqual(Set(inputs.map(\.key)).count, inputs.count)
            XCTAssertEqual(inputs.count, 100)
            let lanes = name == "zara" ? 3 : 1
            for lane in 0..<lanes {
            let task = Task { @MainActor in
                try await Task.sleep(for: .milliseconds(lane * 1850))
                for (n, row) in inputs.enumerated().dropFirst(start).prefix(limit) {
                    guard n % lanes == lane else { continue }
                    try Task.checkCancellation()
                    guard !FileManager.default.fileExists(atPath: path.appendingPathComponent("stop-"+name).path) else { break }
                    let prefix = path.appendingPathComponent(name + "-" + String(n))
                    let result = prefix.appendingPathExtension("json")
                    if FileManager.default.fileExists(atPath: result.path) { continue }
                    let link = try XCTUnwrap(URL(string: row.url))
                    let shop = try XCTUnwrap(FitMatchDiscovery.Shop(rawValue: name == "eightseconds" ? "eight_seconds" : name))
                    guard row.retailer == name, link.scheme == "https", link.password == nil, link.user == nil,
                          ["www.musinsa.com","www.zara.com","www.uniqlo.com","store-kr.uniqlo.com","www.ssfshop.com","m.ssfshop.com"].contains(link.host)
                    else { throw URLError(.badURL) }
                    let startTime = Date()
                    var data: [String: Any] = ["key":row.key, "start": startTime.timeIntervalSince1970,
                                               "retailer":name, "supported":ProductURLSupport.isSupportedProductURL(row.url)]
                    let capture = AuditPage()
                    let unpinned = shop == .zara && ZARAProductPageParser.variantID(from: link) == nil
                    let service = unpinned ? ProductURLParserService(zaraParser: ZARAParser(
                        pageLoader: ZARAProductPageLoader(), sizeGuideLoader: ZARASizeGuideLoader(),
                        fallbackPageLoader: capture, productDetailsLoader: ZARAProductDetailsLoader()
                    )) : ProductURLParserService()
                    var info: ParsedProductInfo?
                    do {
                        info = try await service.parse(urlString: row.url)
                        data["parse"] = "ok"
                    } catch let e as ProductURLParserPartialError {
                        data["parse"] = "partial"
                        info = e.productInfo
                    } catch {
                        data["parse"] = "failed"
                        data["error"] = String(describing: type(of: error))
                        data["errorCode"] = (error as NSError).code
                    }
                    data["parseSeconds"] = Date().timeIntervalSince(startTime)
                    if let p = info {
                        data["name"] = p.productName
                        data["sourcePath"] = p.sourceCategoryPath
                        data["availability"] = p.measurementAvailability.rawValue
                        data["sizes"] = p.sizes.count
                        data["raw"] = p.sizes.reduce(0) { $0 + $1.measurementRecords.count }
                        data["positive"] = p.sizes.reduce(0) { $0 + $1.measurementRecords.filter { $0.value.isFinite && $0.value > 0 }.count }
                        data["chartStock"] = p.sizes.map { [$0.name, $0.availabilityStatus ?? "UNKNOWN"] }
                        data["parserPrice"] = p.productMetadata.currencyCode?.uppercased() == "KRW" ? p.productMetadata.finalPrice : nil
                        if let request = p.fitMatchProductObservationRequest() {
                            data["externalID"] = request.payload.externalProductID
                            data["source"] = request.payload.source
                            data["sentMeasurements"] = request.payload.variants.flatMap(\.sizes).reduce(0) { $0 + $1.measurements.count }
                            try JSONEncoder().encode(request).write(to: prefix.appendingPathExtension("payload"), options: .atomic)
                        }
                    }
                    let family = shop.familyID(of: link)
                    data["family"] = family
                    if family == shop.rawValue + ":" + row.key {
                        // Same identity as a catalog item. No default price, stock or substitute variant.
                        let item = FitMatchDiscovery.Item(id: row.key, familyID: family!, shop: shop,
                            name: "", brand: "", url: link, imageURL: nil, category: info?.category ?? .bottom,
                            features: .init(), price: nil, stock: .unknown, checkedAt: nil)
                        var offer = item
                        if unpinned, let page = await capture.captured, page.statusCode == 200 {
                            data["offerMethod"] = "same-page"
                            offer = await FitMatchDiscoveryCatalog.refreshZaraPage(page, for: item)
                        } else if unpinned && info == nil {
                            data["offerMethod"] = "no-page"
                        } else {
                            data["offerMethod"] = "refreshOpened"
                            offer = await FitMatchDiscoveryCatalog.refreshOpened(item)
                        }
                        data["stock"] = offer.stock.rawValue
                        data["price"] = offer.price
                        data["regular"] = offer.discount?.regular
                        data["sale"] = offer.discount?.sale
                        data["conditional"] = offer.discount?.conditional
                        data["inventory"] = offer.sizeInventory?.map { [$0.id, $0.label, $0.stock.rawValue] }
                    }
                    data["seconds"] = Date().timeIntervalSince(startTime)
                    try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]).write(to: result, options: .atomic)
                    try await Task.sleep(for: .milliseconds(700))
                }
            }
            tasks.append(task)
            }
        }
        for task in tasks { try await task.value }
        let result = path.appendingPathComponent("catalog.json")
        guard !FileManager.default.fileExists(atPath: result.path) else { return }
        var catalog = [[String: Any]]()
        await FitMatchDiscoveryCatalog.refresh(FitMatchDiscoveryCatalog.initial, force: true) { offer in
            var value: [String: Any] = ["id": offer.id, "name": offer.name, "url": offer.url.absoluteString,
                                        "shop": offer.shop.rawValue, "stock": offer.stock.rawValue]
            value["price"] = offer.price
            value["regular"] = offer.discount?.regular
            value["sale"] = offer.discount?.sale
            value["conditional"] = offer.discount?.conditional
            value["inventory"] = offer.sizeInventory?.map { [$0.id, $0.label, $0.stock.rawValue] }
            catalog.append(value)
        }
        XCTAssertEqual(catalog.count, FitMatchDiscoveryCatalog.initial.count)
        try JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys]).write(to: result, options: .atomic)
    }
}
#endif
