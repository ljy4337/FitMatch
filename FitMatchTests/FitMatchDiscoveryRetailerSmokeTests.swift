import Foundation
import XCTest
@testable import FitMatch

@MainActor
final class FitMatchDiscoveryRetailerSmokeTests: XCTestCase {
    private func fixture(id: String) throws -> FitMatchDiscovery.Item {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FITMATCH_LIVE_DISCOVERY"] == "1",
            "Live retailer diagnostics are opt-in."
        )
        return try XCTUnwrap(FitMatchDiscoveryCatalog.initial.first { $0.id == id })
    }

    func testUniqloExactColourOffer() async throws {
        let source = try fixture(id: "E422992")
        let offer = await FitMatchDiscoveryCatalog.refreshOpened(source)
        let price = try XCTUnwrap(offer.price, "No verified current UNIQLO price.")
        XCTAssertGreaterThan(price, 0)
        XCTAssertNotEqual(offer.stock, .unknown)
        XCTAssertNotNil(offer.checkedAt)
    }

    func testMusinsaCommonPublicPrice() async throws {
        let source = try fixture(id: "996178")
        let offer = await FitMatchDiscoveryCatalog.refreshOpened(source)
        let price = try XCTUnwrap(offer.price, "No verified common MUSINSA price.")
        XCTAssertGreaterThan(price, 0)
        XCTAssertNotNil(offer.checkedAt)
    }

    func testZaraOpenedPublicPage() async throws {
        let source = try fixture(id: "08618829")
        let offer = await FitMatchDiscoveryCatalog.refreshOpened(source)
        let price = try XCTUnwrap(offer.price, "No verified KRW quote from the ordinary ZARA product page.")
        XCTAssertGreaterThanOrEqual(price, 1_000, "The observed storefront offer uses whole Korean won.")
        XCTAssertNotEqual(offer.stock, .unknown, "No exact-option availability in the public product page.")
        XCTAssertNotNil(offer.checkedAt)
    }
}
