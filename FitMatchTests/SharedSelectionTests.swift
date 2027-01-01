import Foundation
import Testing
@testable import FitMatch

@MainActor
struct SharedSelectionTests {
    private struct Attachment: FitMatchShareAttachmentLoading {
        var primary: URL?
        var page: String?
        var standalone: String?
        var hasURLItem: Bool { primary != nil }
        var hasPlainTextItem: Bool { false }
        func loadURLItem() async -> Any? { primary }
        func loadPlainTextItem() async -> Any? { nil }
        func loadSafariItem() async -> Any? {
            if let standalone { return [NSExtensionJavaScriptPreprocessingResultsKey: ["pageURL": standalone]] }
            guard let page else { return nil }
            return [NSExtensionJavaScriptPreprocessingResultsKey: ["productURL": page]]
        }
    }

    private let base = "https://www.uniqlo.com/kr/ko/products/E487595-000/00"

    @Test func safariPropertyListWithoutURLAttachment() async {
        let ssf = "https://m.ssfshop.com/8-seconds/GM0026081879288/good"
        for value in [ssf, base, "https://www.musinsa.com/products/4096130",
                      "https://www.zara.com/kr/ko/example-p06224446.html?v1=545410220",
                      "https://andar.co.kr/product/detail.html?product_no=9500&item_code=P0000OBK00PV",
                      "https://topten10.goodwearmall.com/product/MSG1JP1006BK/detail"] {
            let url = await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: [Attachment(standalone: value)])
            #expect(url?.absoluteString == value)
        }
        for invalid in [ssf + "?tracking=secret", ssf + "#target", base + query,
                        ssf.replacingOccurrences(of: "8-seconds", with: "other"),
                        ssf.replacingOccurrences(of: "ssfshop.com", with: "ssfshop.com.example.org"),
                        "https://www.musinsa.com/orders/10",
                        "https://www.zara.com/kr/ko/test-p06224446.html?v1=123&v1=456"] {
            #expect(await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: [
                Attachment(standalone: invalid)
            ]) == nil)
        }
        let bare = Attachment(standalone: base)
        let first = Attachment(standalone: ssf)
        #expect(await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: [first, bare]) == nil)
        #expect(await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: [
            first, Attachment(page: base + query)
        ]) == nil)
        let supplied = Attachment(primary: URL(string: base + query))
        #expect(await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: [
            bare, supplied
        ])?.absoluteString == base + query)
    }
    private let query = "?colorDisplayCode=39&pldDisplayCode=000&sizeDisplayCode=005"

    @Test func pageSelectionSurvivesCanonicalURLAndSeparateProvider() async throws {
        let canonical = Attachment(primary: URL(string: base))
        let page = Attachment(page: base + query)
        for inputs in [[canonical, page], [page, canonical], [page]] {
            let selected = await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: inputs)
            #expect(selected?.absoluteString == base + query)
        }
        #expect(await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: [canonical]) == canonical.primary)
        for wrong in [base + query + "&colorDisplayCode=00", base + query + "&opaque=foo",
                      base.replacingOccurrences(of: "487595", with: "492561") + query,
                      base.replacingOccurrences(of: "www.uniqlo.com", with: "www.uniqlo.com.example.org") + query] {
            #expect(await FitMatchShareAttachmentExtractionAction.firstSupportedURL(
                from: [canonical, Attachment(page: wrong)]) == nil)
        }
    }

    @Test func coreIDIsNotColorAndOptionsSurviveResolution() throws {
        let url = try #require(URL(string: base))
        let resolver = UniqloURLResolver()
        let details = FitMatchRetailerAPIResponseCapture(requestURL: url, httpStatus: 200, body: Data(
            #"{"status":"ok","result":{"productId":"E487595-000","colors":[{"displayCode":"10"},{"displayCode":"39"}],"plds":[{"displayCode":"000"}]}}"#.utf8))
        func resolve(_ suffix: String) throws -> URL {
            try resolver.selectedURL(original: #require(URL(string: base + suffix)), final: url,
                                     productID: "E487595", priceGroup: "00", details: details)
        }
        #expect(try resolve(query + "&utm_medium=social").absoluteString == base + query)
        for bad in ["", "?colorDisplayCode=00", "?colorDisplayCode=X39", query + "&sizeDisplayCode=005",
                    "?colorDisplayCode=39&pldDisplayCode=999", "?colorDisplayCode=39&colorDisplayCode=00"] {
            #expect(throws: ProductURLParserError.self) { try resolve(bad) }
        }
    }

    @Test func distinctProductSuffixSurvivesColorAndPriceGroupResolution() throws {
        let resolver = UniqloURLResolver()
        let url = try #require(URL(string: "https://www.uniqlo.com/kr/ko/products/E491320-001/00"))
        let key = try resolver.productKey(original: url, final: url, core: "E491320")
        #expect(key == "E491320-001")
        let detailsURL = try UniqloURLResolver.productDetailsURL(productID: key, priceGroupCode: "00")
        #expect(detailsURL.path.hasSuffix("/E491320-001/price-groups/00/details"))
        let receipt = FitMatchRetailerAPIResponseCapture(requestURL: detailsURL, httpStatus: 200, body: Data(
            #"{"status":"ok","result":{"productId":"E491320-001","priceGroup":"00","colors":[{"displayCode":"55"}]}}"#.utf8))
        let selected = try resolver.selectedURL(original: url, final: url, productID: key, priceGroup: "00", details: receipt)
        #expect(selected.absoluteString == url.absoluteString + "?colorDisplayCode=55")
        let sibling = try #require(URL(string: "https://www.uniqlo.com/kr/ko/products/E491320-000/00"))
        #expect(throws: ProductURLParserError.self) {
            try resolver.productKey(original: url, final: sibling, core: "E491320")
        }
        #expect(throws: ProductURLParserError.self) {
            try resolver.selectedURL(original: url, final: url, productID: key, priceGroup: "01", details: receipt)
        }
    }

    @Test func chartMustMatchTheProductAndColorSeparately() async throws {
        let expected = "E487595-000-39"
        let matching = row(color: "39")
        for item in [matching, row(color: "00"), matching.replacingOccurrences(of: "-000", with: "-001"),
                     row(color: "").replacingOccurrences(of: "E487595-000", with: expected)] {
            let parser = UniqloSizeAPIParser(responseLoader: { url in
                let body = Data(#"{"status":"ok","result":[\#(item)]}"#.utf8)
                return FitMatchRetailerAPIResponseCapture(requestURL: url, httpStatus: 200, body: body)
            })
            if item == matching {
                let result = try await parser.parse(productIDWithColorCode: expected)
                #expect(result.sizes.count == 1)
            } else {
                await #expect(throws: FitMatchRetailerAPIResponseError.self) {
                    try await parser.parse(productIDWithColorCode: expected)
                }
            }
        }
    }

    @Test func cancelledColorChartDoesNotBecomeGenericSuccess() async throws {
        let response = Data(#"{"status":"ok","result":[\#(row(color: ""))]}"#.utf8)
        let parser = UniqloSizeAPIParser(responseLoader: { url in
            if url.absoluteString.contains("E487595-000-39") { throw URLError(.cancelled) }
            return FitMatchRetailerAPIResponseCapture(requestURL: url, httpStatus: 200, body: response)
        })
        await #expect(throws: CancellationError.self) {
            try await parser.parseWithGenericColorFallback(productID: "E487595",
                preferredProductIDWithColorCode: "E487595-000-39")
        }
    }

    private func sharedSelection(_ query: String = "", lengths: String = #"{"displayCode":"000"}"#)
        throws -> (url: URL, shared: UniqloSharedChart?) {
        let url = try #require(URL(string: base + query))
        let details = FitMatchRetailerAPIResponseCapture(requestURL: url, httpStatus: 200, body: Data("""
        {"status":"ok","result":{"productId":"E487595-000","priceGroup":"00",
         "colors":[{"displayCode":"39"},{"displayCode":"00"}],"plds":[\(lengths)],
         "sizes":[{"displayCode":"005","name":"L"}]}}
        """.utf8))
        return try UniqloURLResolver().selection(original: url, final: url,
            productID: "E487595", priceGroup: "00", details: details)
    }

    private func row(color: String, code: String = "body-width", value: String = "53") -> String {
        """
        {"productId":"E487595-000","colorCode":"\(color)","sizeChart":[{"name":"L","displayCode":"005",
         "sizeCode":"SMA005","sizeParts":[{"code":"\(code)","name":"너비","info":"CM",
         "measurements":[{"unit":"cm","value":"\(value)"}]}]}]}
        """
    }

    private func sharedParser(_ results: [String]) -> UniqloSizeAPIParser {
        UniqloSizeAPIParser(responseLoader: { url in
            let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            #expect(fields?.first(where: { $0.name == "productIdsWithColorCode" })?.value ==
                    "E487595-000,E487595-000-39,E487595-000-00")
            let data = Data(#"{"status":"ok","result":[\#(results.joined(separator: ","))]}"#.utf8)
            return FitMatchRetailerAPIResponseCapture(requestURL: url, httpStatus: 200, body: data)
        })
    }

    @Test func allColorsMustAgreeWithoutSelectingAColorOrInventingStock() async throws {
        let selection = try sharedSelection("?pldDisplayCode=000&sizeDisplayCode=005")
        let options = try #require(selection.shared)
        #expect(selection.url.absoluteString == base + "?pldDisplayCode=000&sizeDisplayCode=005")
        let parser = sharedParser([row(color: "00"), row(color: ""), row(color: "39")])
        let result = try await parser.parseSharedChart(options)
        #expect(result.sizes.count == 1)
        #expect(result.sizes.first?.measurementRecords.map(\.value) == [53])
        #expect(result.sizes.first?.availabilityStatus == nil)
        let resolved = ResolvedUniqloURL(originalURL: selection.url, resolvedURL: selection.url,
            productID: "E487595", goodsID: "487595", apiColorCode: nil, imageColorCode: nil,
            productIDWithColorCode: options.productID, html: "", sharedChart: options)
        let product = UniqloProductMetadataParser().parse(resolved: resolved).parsedProductInfo(sizes: result.sizes)
        let payload = try #require(product.fitMatchProductObservationRequest()?.payload)
        #expect(payload.variants.count == 1)
        #expect(payload.variants.first?.externalVariantID == "E487595-000/00/000")
        #expect(payload.variants.first?.colorCode == nil)
        #expect(product.productMetadata.checkedSizeName == "005")
        #expect(product.price == nil)
        #expect(try sharedSelection("?colorDisplayCode=00").shared == nil)
    }

    @Test func sharedChartRejectsMissingDuplicateDifferentOrUnverifiedOptions() async throws {
        let selection = try sharedSelection()
        #expect(selection.url.absoluteString == base)
        let options = try #require(selection.shared)
        let common = row(color: ""), black = row(color: "39"), white = row(color: "00")
        let wrongProduct = white.replacingOccurrences(of: "E487595-000", with: "E487595-001")
        for results in [[common, black], [common, black, black], [common, black, wrongProduct],
                        [common, black, row(color: "00", code: "shoulder-width")],
                        [common, black, row(color: "00", value: "52")],
                        [common, black, white.replacingOccurrences(of: "005", with: "006")],
                        [common, black, white.replacingOccurrences(of: "sizeChart", with: "bodyMeasurements")]] {
            await #expect(throws: ProductURLParserError.self) {
                try await self.sharedParser(results).parseSharedChart(options)
            }
        }
        for query in ["?colorDisplayCode=99", "?colorDisplayCode=", "?sizeDisplayCode=999", "?pldDisplayCode=123"] {
            #expect(throws: ProductURLParserError.self) { try sharedSelection(query) }
        }
        #expect(throws: ProductURLParserError.self) {
            try sharedSelection(lengths: #"{"displayCode":"000"},{"displayCode":"001"}"#)
        }
    }
}
