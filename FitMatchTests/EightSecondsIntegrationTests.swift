import Foundation
import XCTest
@testable import FitMatch

@MainActor
final class EightSecondsIntegrationTests: XCTestCase {
    typealias Store = EightSecondsStorefront
    let id = "GM0025082219627"

    func testRoutingAndHistoryRespectProductIdentity() throws {
        let url = try XCTUnwrap(URL(string: "https://m.ssfshop.com/8-seconds/\(id)/good?utag=share#detail"))
        let wrong = try XCTUnwrap(URL(string: "https://www.ssfshop.com/other/\(id)/good"))
        XCTAssertEqual(FitMatchProductURLRouting.firstSupportedURL(in: [wrong, url]), url)
        XCTAssertEqual(ProductURLSupport.supportedProviderName(for: url.absoluteString), "에잇세컨즈")
        XCTAssertEqual(FitMatchDiscovery.Shop.eightSeconds.retainedProductURL(url), Store.canonicalURL(productID: id))
        XCTAssertNil(FitMatchDiscovery.Shop.eightSeconds.retainedProductURL(wrong))
        XCTAssertFalse(ProductURLSupport.isSupportedProductURL(wrong.absoluteString))
        XCTAssertEqual(FitMatchMetricProvider.resolve(urlString: url.absoluteString), .eightSeconds)
    }

    func testClosetEntryDoesNotAttributeManualMeasurementsToRetailer() {
        let model = AddClosetItemViewModel()
        model.selectProductSource(.eightSeconds)
        XCTAssertEqual(model.productSourceOption, .eightSeconds)
        XCTAssertEqual(model.measurementEntrySourceOptions, [.fitmatchMeasured])
        XCTAssertEqual(model.brand, "에잇세컨즈")
        model.selectProductSource(.manual)
        XCTAssertTrue(model.brand.isEmpty)
    }

    func testOptionAndChartEvidenceAreNotInterchangeable() throws {
        let product = Store.Product(
            id: id, sku: "215921CY2R", name: "테스트 팬츠", color: "남색", imageURL: nil,
            url: try XCTUnwrap(Store.canonicalURL(productID: id)),
            breadcrumbs: [.init(label: "남성", code: "SFMA42"), .init(label: "팬츠", code: "SFMA42A04")],
            regularPrice: 59900, salePrice: nil, conditionalPrice: 35900, availability: .inStock,
            options: [.init(id: "IT202508224659757", size: "076", availability: .inStock)]
        )
        let sizes: [Store.Size] = ["080", "076"].map {
            .init(label: $0, measurements: [
                .init(label: "허리둘레", value: 82, sourceValue: "82.0"),
                .init(label: "허벅지너비", value: 36, sourceValue: "36")
            ])
        }
        let url = try XCTUnwrap(Store.sizeChartURL(productID: id))
        let chart = Store.SizeChart(url: url, diagramURL: URL(string: "https://img.ssfshop.com/Size_PC_A10A03A03_kr_230523.png"), sizes: sizes)
        let info = try EightSecondsParser.parsed(product: product, chart: chart)
        XCTAssertEqual(info.price, 59900)
        XCTAssertNil(info.productMetadata.salePrice)
        let payload = try XCTUnwrap(info.fitMatchProductObservationRequest()).payload
        XCTAssertEqual(payload.variants.first?.externalVariantID, product.sku)
        let rows = try XCTUnwrap(payload.variants.first?.sizes)
        XCTAssertEqual(rows.map(\.stockStatus), ["UNKNOWN", "AVAILABLE"])
        XCTAssertTrue(rows[0].availabilityEvidence.isEmpty)
        XCTAssertEqual(rows[1].availabilityEvidence["item_id"], product.options[0].id)
        XCTAssertEqual(rows[1].measurements[0].rawValueText, "82.0")
        XCTAssertEqual(info.sizes[1].measurementRecords[0].measurementCode, .waistCircumferenceGarment)
        XCTAssertEqual(info.sizes[1].measurementRecords[1].semanticStatus, .unknownDefinition)
        XCTAssertNil(payload.retailerAPIEvidence)
        let unknown = try EightSecondsParser.parsed(product: product, chart: .init(url: url, diagramURL: nil, sizes: sizes))
        XCTAssertFalse(ParsedSizeValidator.hasUsableMeasurements(unknown.sizes, category: .bottom))
        XCTAssertEqual(unknown.sizes[0].measurementRecords.count, 2)
        XCTAssertThrowsError(try EightSecondsParser.parsed(product: product, chart: .init(url: product.url, diagramURL: nil, sizes: sizes)))
        var swapped = info
        swapped.productID = "GM0025121591698"
        XCTAssertNil(swapped.fitMatchProductObservationRequest())
    }

    func testLiveLinksBeyondDiscovery() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_LIVE_DISCOVERY"] == "1")
        let extra = [("GM0026020349104", "MEN"), ("GM0026092937973", "MEN"), ("GM0026062632572", "WOMEN")]
        for (productID, audience) in extra {
            XCTAssertFalse(FitMatchDiscoveryCatalog.initial.contains { $0.id == productID })
            let link = "https://m.ssfshop.com/8-seconds/\(productID)/good?utag=share"
            let info = try await ProductURLParserService().parse(urlString: link)
            let request = try XCTUnwrap(info.fitMatchProductObservationRequest())
            XCTAssertEqual(request.payload.source, "eight_seconds")
            XCTAssertEqual(request.payload.externalProductID, productID)
            XCTAssertEqual(request.payload.audience, audience)
            XCTAssertEqual(request.payload.canonicalURL, Store.canonicalURL(productID: productID)?.absoluteString)
            XCTAssertEqual(request.payload.structuredFacts["comparison_measurement_contract"]?.lowercased(), "single_coherent")
            XCTAssertTrue(ParsedSizeValidator.hasUsableMeasurements(info.sizes, category: info.category))
            try savePublicFixture(request)
        }
    }

    private func savePublicFixture(_ request: FitMatchProductObservationRequest) throws {
        #if FITMATCH_QA
        if let path = ProcessInfo.processInfo.environment["FITMATCH_EIGHT_SECONDS_QA_FACTS"] {
            let id = request.payload.externalProductID
            try JSONEncoder().encode(request).write(to: URL(fileURLWithPath: path).appendingPathComponent(id + ".json"), options: .atomic)
        }
        #endif
    }

    // Separate from the catalog launch check. A real listing can go out of stock
    // while the parser, option selection and feed still behave correctly.
    func testLiveSoldOutListingIsExcludedFromDiscovery() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["FITMATCH_LIVE_DISCOVERY"] == "1",
              let soldID = environment["FITMATCH_QA_SOLD_OUT_ITEM"],
              let availableID = environment["FITMATCH_QA_AVAILABLE_ITEM"] else {
            throw XCTSkip("Requires a sold-out listing and an available control from the live audit.")
        }
        let items = FitMatchDiscoveryCatalog.initial.filter { $0.shop == .eightSeconds }
        let soldSeed = try XCTUnwrap(items.first { $0.id == soldID })
        let availableSeed = try XCTUnwrap(items.first { $0.id == availableID })
        XCTAssertNotEqual(soldSeed.familyID, availableSeed.familyID)
        let sold = await FitMatchDiscoveryCatalog.refreshOpened(soldSeed)
        let available = await FitMatchDiscoveryCatalog.refreshOpened(availableSeed)
        XCTAssertEqual(sold.stock, .soldOut)
        let inventory = try XCTUnwrap(sold.sizeInventory)
        XCTAssertFalse(inventory.isEmpty)
        XCTAssertTrue(inventory.allSatisfy { $0.stock == .soldOut })
        let info = try await ProductURLParserService().parse(urlString: sold.url.absoluteString)
        let payload = try XCTUnwrap(info.fitMatchProductObservationRequest()).payload
        XCTAssertEqual(payload.externalProductID, soldID)
        let sizes = payload.variants.flatMap(\.sizes)
        XCTAssertEqual(sizes.count, inventory.count)
        XCTAssertTrue(sizes.allSatisfy { $0.stockStatus == "SOLD_OUT" })
        XCTAssertEqual(available.stock, .inStock)
        XCTAssertTrue(try XCTUnwrap(available.sizeInventory).contains { $0.stock == .inStock })
        let feed = FitMatchDiscovery.feed(items: [sold, available], signals: [])
        XCTAssertEqual(feed.taste.map(\.id), [availableID])
        XCTAssertFalse(feed.recent.contains { $0.id == soldID })
    }

    func testLiveStorefrontToObservation() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_LIVE_DISCOVERY"] == "1")
        let sampleIDs: Set<String> = [
            "GM0025082219627", "GM0026073163535", "GM0025121591698", "GM0026090910772",
        ]
        let items = FitMatchDiscoveryCatalog.initial.filter { $0.shop == .eightSeconds }
        XCTAssertTrue(sampleIDs.isSubset(of: Set(items.map(\.id))))
        XCTAssertEqual(items.count, 16)
        let audiences = ["SFMA44A04A04A01A01": "MEN", "SFMA44A04A04A01A03": "MEN",
                         "SFMA44A04A04A05": "MEN", "SFMA42A04A05": "MEN",
                         "SFMA41A04A08": "WOMEN", "SFMA41A03A02": "WOMEN"]
        var availableItemCount = 0
        for item in items {
            let opened = await FitMatchDiscoveryCatalog.refreshOpened(item)
            XCTAssertNotNil(opened.price, item.id)
            XCTAssertNotEqual(opened.stock, .unknown, item.id)
            let inventory = try XCTUnwrap(opened.sizeInventory, item.id)
            XCTAssertFalse(inventory.isEmpty, item.id)
            let info = try await ProductURLParserService().parse(urlString: item.url.absoluteString)
            let request = try XCTUnwrap(info.fitMatchProductObservationRequest())
            let payload = request.payload
            XCTAssertEqual(payload.source, "eight_seconds")
            XCTAssertEqual(payload.externalProductID, item.id)
            XCTAssertEqual(payload.structuredFacts["comparison_measurement_contract"]?.lowercased(), "single_coherent")
            XCTAssertEqual(payload.sourceCategoryCodes.count, payload.sourceCategoryPath?.components(separatedBy: " > ").count)
            let leaf = try XCTUnwrap(payload.sourceCategoryCodes.last)
            let audience = try XCTUnwrap(audiences[leaf], item.id)
            XCTAssertEqual(payload.audience, audience, item.id)
            XCTAssertEqual(info.category, item.category, item.id)
            XCTAssertEqual(info.category, leaf == "SFMA41A03A02" ? .outer : .bottom, item.id)
            XCTAssertEqual(payload.variants.count, 1)
            XCTAssertEqual(ParsedSizeValidator.validSizes(info.sizes, category: info.category).count, info.sizes.count)
            let rows = try XCTUnwrap(payload.variants.first?.sizes)
            XCTAssertTrue(rows.flatMap(\.measurements).allSatisfy { $0.parserCode == "eight_seconds" && $0.rawCode == $0.rawLabel })
            XCTAssertEqual(rows.count, info.sizes.count)
            // The chart can include sizes that no longer have a selling option.
            // Require exact option evidence for each stock claim, in both directions.
            XCTAssertEqual(Set(rows.map(\.sizeLabel)).count, rows.count, item.id)
            XCTAssertEqual(Set(rows.compactMap { $0.availabilityEvidence["item_id"] }), Set(inventory.map(\.id)), item.id)
            for row in rows {
                let context = "\(item.id) / \(row.sizeLabel)"
                guard let option = inventory.first(where: { $0.label == row.sizeLabel }) else {
                    XCTAssertEqual(row.stockStatus, "UNKNOWN", context)
                    XCTAssertTrue(row.availabilityEvidence.isEmpty, context)
                    XCTAssertNil(row.availabilityObservedAt, context)
                    continue
                }
                XCTAssertEqual(row.availabilityEvidence["item_id"], option.id, context)
                XCTAssertNotNil(row.availabilityObservedAt, context)
                XCTAssertNotNil(row.availabilityValidUntil, context)
                switch option.stock {
                case .inStock: XCTAssertEqual(row.stockStatus, "AVAILABLE", context)
                case .soldOut: XCTAssertEqual(row.stockStatus, "SOLD_OUT", context)
                case .stopped: XCTFail("Sale ended: \(context)")
                case .unknown: XCTFail("Unverified storefront inventory: \(context)")
                }
            }
            switch opened.stock {
            case .inStock:
                XCTAssertTrue(rows.contains { $0.stockStatus == "AVAILABLE" }, item.id)
                XCTAssertFalse(info.productMetadata.isOutOfStock, item.id)
                availableItemCount += 1
            case .soldOut:
                XCTAssertTrue(inventory.allSatisfy { $0.stock == .soldOut }, item.id)
                XCTAssertTrue(info.productMetadata.isOutOfStock, item.id)
                XCTAssertFalse(rows.contains { $0.stockStatus == "AVAILABLE" }, item.id)
                let feed = FitMatchDiscovery.feed(items: [opened], signals: [])
                XCTAssertTrue(feed.taste.isEmpty && feed.recent.isEmpty, item.id)
            case .stopped:
                XCTFail("Sale ended: \(item.id)")
            case .unknown:
                XCTFail("Unverified storefront offer: \(item.id)")
            }
            print("SSF observation", item.id, rows.count, rows.flatMap(\.measurements).count)
            try savePublicFixture(request)
        }
        XCTAssertGreaterThan(availableItemCount, 0, "A positive stock control is required")
    }
}
