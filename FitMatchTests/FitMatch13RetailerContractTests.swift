import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatch13RetailerContractTests {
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
