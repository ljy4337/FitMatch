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
        XCTAssertTrue(try XCTUnwrap(offer.sizeInventory).contains { $0.stock == .inStock })
    }

    func testMusinsaCommonPublicPrice() async throws {
        let source = try fixture(id: "996178")
        let offer = await FitMatchDiscoveryCatalog.refreshOpened(source)
        let price = try XCTUnwrap(offer.price, "No verified common MUSINSA price.")
        XCTAssertGreaterThan(price, 0)
        XCTAssertNotNil(offer.checkedAt)
        XCTAssertTrue(try XCTUnwrap(offer.sizeInventory).contains { $0.stock == .inStock })
    }

    func testZaraOpenedPublicPage() async throws {
        let source = try fixture(id: "08618829")
        let offer = await FitMatchDiscoveryCatalog.refreshOpened(source)
        let price = try XCTUnwrap(offer.price, "No verified KRW quote from the ordinary ZARA product page.")
        XCTAssertGreaterThanOrEqual(price, 1_000, "The observed storefront offer uses whole Korean won.")
        XCTAssertNotEqual(offer.stock, .unknown, "No exact-option availability in the public product page.")
        XCTAssertNotNil(offer.checkedAt)
        XCTAssertFalse(try XCTUnwrap(offer.sizeInventory).isEmpty)
    }

    #if FITMATCH_QA
    func testCatalogOffersMatchVisibleCards() async throws {
        _ = try fixture(id: "00774360")
        let model = FitMatchDiscoveryModel()
        _ = model.sharedInput(owner: nil, closet: [], history: [])
        let home = Task { @MainActor in await model.refreshOffers() }
        await Task.yield()
        home.cancel()
        await model.refreshOffers()
        await home.value
        XCTAssertFalse(model.isLoading)
        let feed = model.feed(owner: nil, closet: [], history: [], shop: nil)
        let visible = (feed.taste + feed.recent).map(\.item)
        for item in model.items {
            print("Retailer check", item.id, item.price ?? -1, item.discount?.regular ?? -1,
                  item.discount?.sale ?? -1, item.stock.rawValue)
            XCTAssertNotNil(item.price, item.id)
            XCTAssertNotEqual(item.stock, .unknown, item.id)
            if item.stock == .soldOut || item.stock == .stopped {
                XCTAssertFalse(visible.contains { $0.id == item.id })
            } else {
                XCTAssertTrue(visible.contains(item), item.id)
            }
        }
    }

    func testOfferArrivingAfterCachedProfileRemainsVisible() async throws {
        let source = try fixture(id: "E482514")
        let model = FitMatchDiscoveryModel()
        let snapshot = model.sharedInput(owner: nil, closet: [], history: []).snapshot
        await model.refreshOpened(source) { true }
        let receipt = model.detailItem(source)
        let timestamp = try XCTUnwrap(receipt.checkedAt)
        XCTAssertGreaterThan(timestamp, snapshot.profile.generatedAt)
        XCTAssertNotNil(receipt.price)
        XCTAssertNotEqual(receipt.stock, .unknown)
        let feed = model.feed(owner: nil, closet: [], history: [], shop: .uniqlo)
        let card = try XCTUnwrap(feed.taste.first { $0.item.id == source.id }?.item)
        XCTAssertEqual(card.price, receipt.price)
        XCTAssertEqual(card.stock, receipt.stock)
    }
    #endif
}
