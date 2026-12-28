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
        for item in items {
            let opened = await FitMatchDiscoveryCatalog.refreshOpened(item)
            XCTAssertNotNil(opened.price, item.id)
            XCTAssertNotEqual(opened.stock, .unknown, item.id)
            XCTAssertFalse(try XCTUnwrap(opened.sizeInventory).isEmpty)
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
            XCTAssertTrue(rows.contains { $0.stockStatus == "AVAILABLE" })
            print("SSF observation", item.id, rows.count, rows.flatMap(\.measurements).count)
            try savePublicFixture(request)
        }
    }
}
