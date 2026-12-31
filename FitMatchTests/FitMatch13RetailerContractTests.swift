import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatch13RetailerContractTests {
    @Test func topTenAdultLinkKeepsTheColorKeyAndRejectsOtherMallBrands() throws {
        let id = "MSG1JP1006BK"
        for path in ["/product/", "/m/product/"] {
            let url = try #require(URL(string: "https://www.goodwearmall.com\(path)\(id)/detail?utm_source=share"))
            #expect(FitMatchProductURLRouting.topTenProductID(url) == id)
            #expect(FitMatchDiscovery.Shop.topTen.retainedProductURL(url)?.absoluteString
                == "https://topten10.goodwearmall.com/product/MSG1JP1006BK/detail")
            #expect(ProductURLSupport.supportedProviderName(for: url.absoluteString) == "탑텐")
        }
        for link in ["https://www.goodwearmall.com/product/PHG4PT2008OTM/detail",
                     "https://topten10.goodwearmall.com/product/MKG4WC3302NVP/detail",
                     "https://topten10.goodwearmall.com.example.com/product/MSG1JP1006BK/detail",
                     "https://www.goodwearmall.com/product/MSG1JP1006BK/detail?godNo=MSG1JP1006WH",
                     "https://www.goodwearmall.com/product/MSG1JP1006BK/detail?itmNo=other"] {
            #expect(!ProductURLSupport.isSupportedProductURL(link))
        }
        let form = AddClosetItemViewModel()
        form.selectProductSource(.topTen)
        #expect(form.productSourceOption == .topTen && form.resolvedSourceName == "탑텐")
    }

    @Test func andarLinksPreserveOfferIdentityAndRejectConflicts() throws {
        let url = try #require(URL(string: "https://m.andar.co.kr/product/레깅스/9500/category/5642/display/1/?item_code=P0000OBK00PV"))
        #expect(FitMatchProductURLRouting.andarProductID(url) == "9500")
        #expect(FitMatchProductURLRouting.andarItemCode(url) == "P0000OBK00PV")
        #expect(FitMatchProductURLRouting.firstSupportedURL(in: [url]) == url)
        #expect(FitMatchProductLinkInput.entryOutcome(for: "안다르 공유 " + url.absoluteString) == .begin(url))
        let detail = "https://andar.co.kr/product/detail.html?product_no=9500"
        #expect(ProductURLSupport.supportedProviderName(for: detail) == "안다르")
        for invalid in [
            "https://andar.co.kr.example.com/product/test/9500/",
            "https://andar.co.kr/product/test/9500/?product_no=123",
            "https://andar.co.kr/product/test%2F9500/123/",
            "https://andar.co.kr/product/detail.html?product_no=0",
            detail + "&item_code=P0000OBK00PV&item_code=P0000OBK00RC",
            detail + "&item_code=", detail + "&item_code=p0000OBK00PV",
            detail + "&product_no=9500"
        ] {
            #expect(!ProductURLSupport.isSupportedProductURL(invalid))
        }
    }

    @Test func andarClosetRetainsItsSourceAndRequiresAnExactLinkForResolution() {
        let form = AddClosetItemViewModel()
        form.selectProductSource(.andar)
        #expect(form.productSourceOption == .andar)
        #expect(form.resolvedSourceName == "안다르" && form.brand == "안다르")
        #expect(form.measurementEntrySourceOptions == [.fitmatchMeasured])
        form.selectProductSource(.manual)
        #expect(form.brand.isEmpty)
        let product = Product(name: "레깅스", category: .bottom, productCode: "9500",
            sourceURLString: "https://andar.co.kr/product/detail.html?product_no=9500&item_code=P0000OBK00PV",
            sourceType: .officialStore, sourceName: AndarParser.name, source: .catalog)
        product.markClassificationAuthority(.serverUnavailable, sourceIdentity: "product_metadata")
        #expect(product.fitMatchClosetReferenceRequest()?.source == AndarParser.source)
        #expect(product.fitMatchDatabaseResolutionRequest() == nil)
        #expect(product.fitMatchProductObservationRequest() == nil)
        product.sourceURLString = "https://andar.co.kr/product/detail.html?product_no=8492"
        #expect(product.fitMatchClosetReferenceRequest() == nil)
    }

    @Test func restoredSSFProductCanResolveOnlyTheExactLinkedReference() {
        let product = Product(name: "카디건", category: .outer,
            productCode: "GM0026073163535",
            sourceURLString: "https://www.ssfshop.com/8-seconds/GM0026073163535/good",
            sourceType: .officialStore, sourceName: EightSecondsParser.name, source: .catalog)
        product.markClassificationAuthority(.serverUnavailable, sourceIdentity: "product_metadata")
        let request = product.fitMatchClosetReferenceRequest()
        #expect(request?.source == EightSecondsParser.source)
        #expect(request?.externalProductID == "GM0026073163535")
        #expect(product.fitMatchDatabaseResolutionRequest() == nil)
        #expect(product.fitMatchProductObservationRequest() == nil)
        product.sourceURLString = "https://www.ssfshop.com/8-seconds/GM0026090910772/good"
        #expect(product.fitMatchClosetReferenceRequest() == nil)
        product.sourceURLString = nil
        #expect(product.fitMatchClosetReferenceRequest() == nil)
    }

    @Test func authorizedUpperArmWidthIsDistinctFromSleeveLength() throws {
        func metric(_ code: String, _ basis: String, unit: String = "cm") -> VNextAuthorizedMeasurementDTO {
            .init(measurementCode: code, referenceValue: 20, targetValue: 22,
                difference: 2, absoluteDifference: 2, unitCode: unit, basisCode: basis,
                weight: 1, requirementMode: "OPTIONAL", priority: 100)
        }
        let engine = MeasurementComparisonEngine()
        let arm = metric("upper_arm_width", "upper_arm_edge_to_edge")
        let sleeve = metric("sleeve_length", "shoulder_to_cuff")
        let result = try #require(engine.compareAuthorizedEvidence([arm, sleeve], minimumComparableCount: 2))
        #expect(Set(result.comparedKinds) == [.upperArmWidth, .sleeveLength])
        #expect(result.score == 90)
        #expect(FitMatchCanonicalMeasurementCode.projection(for: arm.measurementCode,
            basisCode: arm.basisCode)?.localCode == .upperArmWidthEdgeToEdge)
        #expect(FitMatchCanonicalMeasurementCode.canonicalCode(for: .upperArmWidthEdgeToEdge) == arm.measurementCode)
        for rejected in [metric("upper_arm_width", "upper_arm_circumference"),
                         metric("upper_arm_width_edge_to_edge", "upper_arm_circumference"),
                         metric("upper_arm_width", "upper_arm_edge_to_edge", unit: "in"),
                         metric("unknown_arm_width", "upper_arm_edge_to_edge")] {
            #expect(engine.compareAuthorizedEvidence([rejected], minimumComparableCount: 1) == nil)
        }
    }

    @Test func pre13MeasurementsStayReadableWithoutInventingAnArmWidth() throws {
        let data = Data(#"{"shoulder":40,"chest":52,"totalLength":67,"sleeveLength":55,"upperAbdomen":0,"upperWaist":0,"waist":0,"hip":0,"thigh":0,"rise":0,"hem":0,"footLength":0,"underBust":0}"#.utf8)
        let legacy = try JSONDecoder().decode(GarmentMeasurements.self, from: data)
        #expect(legacy.upperArmWidth == nil)
        #expect(legacy.sleeveLength == 55)
        #expect(!ClothingCategory.top.measurementKinds.contains(.upperArmWidth))
        #expect(!ClothingCategory.outer.measurementKinds.contains(.upperArmWidth))
    }
}
