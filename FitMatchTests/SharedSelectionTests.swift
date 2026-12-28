import Foundation
import Testing
@testable import FitMatch

@MainActor
struct SharedSelectionTests {
    private struct Attachment: FitMatchShareAttachmentLoading {
        var primary: URL?
        var page: String?
        var hasURLItem: Bool { primary != nil }
        var hasPlainTextItem: Bool { false }
        func loadURLItem() async -> Any? { primary }
        func loadPlainTextItem() async -> Any? { nil }
        func loadSafariItem() async -> Any? {
            guard let page else { return nil }
            return [NSExtensionJavaScriptPreprocessingResultsKey: ["productURL": page]]
        }
    }

    private let base = "https://www.uniqlo.com/kr/ko/products/E487595-000/00"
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
}
