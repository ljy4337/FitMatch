import Foundation
import Testing
@testable import FitMatch

@MainActor
struct TopTenParserTests {
    private let top = "MSG1JP1006BK"
    private let pants = "MSG4PP2305KH"

    @Test func keepsColorGoodsModelCodeSkuAndOriginalUnitsSeparate() throws {
        let fixture = fixture(id: top)
        let parsed = try parse(fixture, id: top)
        #expect(parsed.productID == top)
        #expect(parsed.productMetadata.externalVariantID == top)
        #expect(parsed.productMetadata.externalProductReference == "MSG1JP1006")
        #expect(parsed.productMetadata.checkedColorName == "블랙")
        #expect(parsed.productMetadata.categoryDepth4Code == "A01A05A04A03")
        #expect(parsed.productTargetGender == .men)
        #expect(parsed.price == 69900)
        #expect(parsed.imageURLString == "https://img.goodwearmall.com/goods/MSG1JP/MSG1JP1006BK_M.jpg")
        #expect(parsed.sizes.map(\.name) == ["M(95)", "L(100)"])
        #expect(parsed.sizes.map(\.availabilityStatus) == ["SOLD_OUT", "AVAILABLE"])
        #expect(parsed.sizes.map { $0.availabilityEvidence["sku"] } == ["MSG1JP1006BK95", "MSG1JP1006BK100"])
        #expect(parsed.sizes.allSatisfy { $0.measurementRecords.allSatisfy { $0.unit == .centimeter } })
        #expect(parsed.sizes[0].measurementRecords.map(\.rawLabel) ==
                ["가슴둘레", "어깨너비", "소매길이", "밑단둘레", "총기장"])
        #expect(parsed.sizes[0].measurementRecords.map(\.rawValueText) == ["132", "48.0", "59.5", "116", "61"])
        #expect(parsed.sizes[0].measurementRecords[0].measurementCode == .chestCircumferenceGarment)
        #expect(parsed.sizes[0].measurementRecords[1].methodSource == "topten_verified_diagram")
        #expect(parsed.sizes[0].measurementRecords[2].measurementCode == .sleeveShoulderSeamToCuff)
        #expect(parsed.sizes[0].measurementRecords[3].measurementCode == .unknown)
        #expect(parsed.sizes[0].measurementRecords[4].measurementCode == .unknown)
    }

    @Test func runtimeSizeRequiresExactSKUAndFullLabel() throws {
        let parsed = try parse(fixture(id: pants), id: pants)
        let sku = pants + "027"
        let size = try #require(TopTenParser.observedSize(in: parsed, sku: sku, label: "M(27)"))
        #expect(size.id == parsed.sizes[0].id)
        #expect(TopTenParser.observedSize(in: parsed, sku: sku, label: "M(28)") == nil)
        #expect(TopTenParser.observedSize(in: parsed, sku: "M(27)", label: "M(27)") == nil)
        #expect(TopTenParser.observedSize(in: parsed, sku: nil, label: "M(27)") == nil)
    }

    @Test func refusesToJoinDifferentNumericSizesOrDiscardTheInseamQualifier() throws {
        let parsed = try parse(fixture(id: pants), id: pants)
        #expect(parsed.sizes.map(\.name) == ["M(27)", "M(28)"])
        #expect(parsed.productMetadata.structuredFacts["topten_chart_only_sizes"] == "XL(31)")
        #expect(parsed.productMetadata.structuredFacts["topten_option_only_sizes"] == "XL(32)")
        #expect(parsed.sizes.map { $0.availabilityEvidence["sku"] } == ["MSG4PP2305KH027", "MSG4PP2305KH028"])
        let rows = parsed.sizes[0].measurementRecords
        #expect(rows[0].measurementCode == .waistCircumferenceGarment)
        #expect(rows[2].measurementCode == .pantsInseamCrotchToHem)
        #expect(rows[2].methodSource == "topten_verified_diagram")
        #expect(rows[3].rawLabel == "총기장")
        #expect(rows[4].rawLabel == "밑단둘레")
        #expect(rows[4].measurementCode == .unknown)
    }

    @Test func neverAssignsDocumentedSleeveBasisToUnknownIllustrations() throws {
        var data = fixture(id: top)
        data["acmsrImgUrl"] = "/goods/realsize/unverified.jpg"
        let parsed = try parse(data, id: top)
        #expect(parsed.sizes[0].measurementRecords[2].measurementCode == .unknown)
        #expect(parsed.sizes[0].measurementRecords[2].methodSource == "topten")
    }

    @Test func rejectsForeignBrandWrongColourAndMismatchedOption() throws {
        var data = fixture(id: top)
        var god = try #require(data["god"] as? [String: Any])
        god["brndId"] = "MK"
        data["god"] = god
        #expect(throws: TopTenStorefront.Failure.unverifiedProduct) { try parse(data, id: top) }

        let wrongColour = fixture(id: top)
        #expect(throws: TopTenStorefront.Failure.unverifiedProduct) {
            try parse(wrongColour, id: "MSG1JP1006NV")
        }

        var altered = fixture(id: top)
        var options = try #require(altered["cnsgnSingleGoditmList"] as? [[String: Any]])
        options[0]["itmNo"] = "MSG1JP1006NV95"
        altered["cnsgnSingleGoditmList"] = options
        #expect(throws: TopTenStorefront.Failure.unverifiedOptions) { try parse(altered, id: top) }

        options[0]["itmNo"] = "MSG1JP1006BK95"
        options[0]["stdSizeSectCd"] = "FEMALE_TOP"
        altered["cnsgnSingleGoditmList"] = options
        #expect(throws: TopTenStorefront.Failure.unverifiedOptions) { try parse(altered, id: top) }
    }

    @Test func missingMeasurementTableEntersManualRecoveryAndRejectsInvalidCells() throws {
        var missing = fixture(id: top)
        missing["gdSizeLktb"] = ""
        let product = try parse(missing, id: top)
        #expect(product.productID == top)
        #expect(product.sizes.isEmpty)
        #expect(product.measurementAvailability == .unavailable)
        #expect(product.recoveryAction == .enterMeasurementsManually)

        var malformed = fixture(id: top)
        malformed["gdSizeLktb"] = (try #require(malformed["gdSizeLktb"] as? String))
            .replacingOccurrences(of: ">59.5<", with: ">59.5in<")
        #expect(throws: TopTenStorefront.Failure.unverifiedSizeChart) { try parse(malformed, id: top) }
    }

    @Test func priceAndAvailabilityFollowExactOffersAndDoNotAdvertiseReservations() throws {
        var differentPrices = fixture(id: top)
        var options = try #require(differentPrices["cnsgnSingleGoditmList"] as? [[String: Any]])
        options[1]["optAmt"] = 4000
        differentPrices["cnsgnSingleGoditmList"] = options
        let product = try parse(differentPrices, id: top)
        #expect(product.price == nil)
        #expect(product.sizes[1].availabilityEvidence["topten_offer_price_krw"] == "73900")

        differentPrices["godResveQty"] = 12
        let reservation = try parse(differentPrices, id: top)
        #expect(reservation.price == nil)
        #expect(reservation.sizes[1].availabilityStatus == "UNKNOWN")
        #expect(reservation.sizes[1].availabilityValidUntil == nil)
    }

    private func parse(_ goods: [String: Any], id: String) throws -> ParsedProductInfo {
        let url = try #require(URL(string: "https://www.goodwearmall.com/product/\(id)/detail"))
        let data = try JSONSerialization.data(withJSONObject: ["goods": goods, "result": "Y"])
        return try TopTenParser.parsed(product: TopTenStorefront.parseProduct(data, from: url))
    }

    private func fixture(id: String) -> [String: Any] {
        let isPants = id == pants
        let model = String(id.dropLast(2))
        let code = String(id.suffix(2))
        let options = isPants ? [("M(27)", "027"), ("M(28)", "028"), ("XL(32)", "032")]
            : [("M(95)", "95"), ("L(100)", "100")]
        let headings = isPants ? ["M(27)", "M(28)", "XL(31)"] : options.map { $0.0 }
        let rows = isPants ? [
            ("허리둘레", ["69", "72", "80"]),
            ("엉덩이둘레", ["88.0", "92.0", "96.0"]),
            ("총기장(인심)", ["71.5", "72.5", "74.5"]),
            ("총기장", ["100", "101", "102"]),
            ("밑단둘레", ["22", "23", "24"])
        ] : [
            ("가슴둘레", ["132", "137"]),
            ("어깨너비", ["48.0", "49.0"]),
            ("소매길이", ["59.5", "61.5"]),
            ("밑단둘레", ["116", "121"]),
            ("총기장", ["61", "63"])
        ]
        let tableHead = (["사이즈"] + headings).map { "<th><span>\($0)</span></th>" }.joined()
        let tableBody = rows.map { label, values in
            "<tr><th>\(label)</th>" + values.map { "<td>\($0)</td>" }.joined() + "</tr>"
        }.joined()
        return [
            "god": [
                "godNo": id, "dsgnGrpNo": model, "godNm": isPants ? "여성) 커브드 팬츠" : "남성) 후드 MA-1 점퍼",
                "brndId": "MS", "godTpCd": "GNRL_GOD", "godAprvSectCd": "APRV_COMPT",
                "godSaleSectCd": "SALE_PROGRS", "saleTpCd": "GNRL_SALE", "dspYn": "Y",
                "recomendSexCd": isPants ? "WOMEN" : "MEN", "stdCtgryNo": isPants ? "A01A01A06A02" : "A01A05A04A03",
                "colorCd": code, "colorNm": isPants ? "카키" : "블랙", "cvrPrc": 99900
            ],
            "sysBrnd": ["brndId": "MSBR", "brndNm": "TOPTEN10"],
            "toptenBrndYn": "Y", "defaultImage": "/goods/\(model.prefix(6))/\(id)_M.jpg",
            "gdSizeLktb": "<table><thead><tr>\(tableHead)</tr></thead><tbody>\(tableBody)</tbody></table>",
            "acmsrImgUrl": "/goods/realsize/" + (isPants ? "pants.jpg" : "outer-long.jpg"),
            "godStdCtgry": ["acmsrGrpSectCd": isPants ? "ACMSR_PANTS_2" : "ACMSR_OUTER_2"],
            "dspGodPrc": ["salePrc": 69900],
            "godStockSoldoutYn": "N", "godResveQty": 0, "godResveInvQty": 0,
            "cnsgnSingleGoditmList": options.enumerated().map { index, option -> [String: Any] in
                [
                    "godNo": id, "itmNo": id + option.1, "itmStatCd": index == 1 ? "SALE_PROGRS" : "SLDOUT",
                    "optNm1": "사이즈", "optValCd1": option.1, "optValNm1": option.0,
                    "stdSizeSectCd": isPants ? "FEMALE_PANTS" : "MALE_TOP", "hasOptValCd2": "N",
                    "hasOptValCd3": "N", "optAmt": 0, "totUsefulInvQty": index == 1 ? 36 : 0
                ]
            }
        ]
    }
}
