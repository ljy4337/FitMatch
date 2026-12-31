import Foundation
import Testing
@testable import FitMatch

@MainActor
struct AndarParserTests {
    @Test func unselectedLinkRetainsBothOfficialLengthsWithoutChoosingColorOrStock() throws {
        let product = try parse()
        #expect(product.productID == "9500")
        #expect(product.productMetadata.externalVariantID == AndarParser.sharedChartVariant)
        #expect(product.productMetadata.checkedColorName == nil)
        #expect(product.price == nil)
        #expect(product.sizes.map(\.name) == ["S (숏)", "M (숏)", "S (롱)", "M (롱)"])
        #expect(Set(product.sizes.map(\.id)).count == 4)
        #expect(product.sizes.allSatisfy { $0.availabilityStatus == "UNKNOWN" && $0.availabilityObservedAt == nil })
        #expect(product.sizes.map { $0.measurementRecords[0].value } == [94, 95, 99, 100])
        #expect(product.sizes[3].measurementRecords.map(\.rawLabel) == ["총기장", "허리둘레", "밴드높이"])
        #expect(product.sizes[3].measurementRecords.map(\.rawValueText) == ["100", "63", "5.0"])
        #expect(product.productMetadata.genderCodes == ["WOMEN"])
        #expect(product.productMetadata.structuredFacts["andar_diagram_url"] ==
                "https://andar.co.kr/web/andar/img/detail/product/test/size_info.jpg")
    }

    @Test func selectedOfferPreservesExactColorLengthSKUPriceAndInventory() throws {
        let product = try parse(itemCode: "P0000OBK00RC")
        #expect(product.sourceURL.absoluteString.hasSuffix("item_code=P0000OBK00RC"))
        #expect(product.productMetadata.externalVariantID == "AMFPT-04BLK")
        #expect(product.productMetadata.checkedColorName == "블랙")
        #expect(product.productMetadata.checkedSizeName == "M")
        #expect(product.price == 59000)
        #expect(product.sizes.map(\.name) == ["S", "M"])
        #expect(product.sizes.map(\.availabilityStatus) == ["AVAILABLE", "SOLD_OUT"])
        #expect(product.sizes.map { $0.availabilityEvidence["item_code"] } == ["P0000OBK00PK", "P0000OBK00RC"])
        #expect(product.sizes[1].availabilityEvidence["sku"] == "cafe24_andar01_1_9500_P0000OBK00RC")
        #expect(product.sizes[1].availabilityEvidence["andar_length"] == "롱")
    }

    @Test func selectedOfferKeepsProductNumberWhenCanonicalURLUsesDetailQuery() throws {
        let html = try fixture().replacingOccurrences(
            of: #""@id":"https://andar.co.kr/product/wide-leggings/9500/""#,
            with: #""@id":"https://andar.co.kr/product/detail.html?product_no=9500""#)
        let product = try parse(itemCode: "P0000OBK00PV", html: html)
        #expect(product.sourceURL.absoluteString ==
                "https://andar.co.kr/product/detail.html?product_no=9500&item_code=P0000OBK00PV")
        #expect(product.fitMatchDatabaseResolutionRequest()?.externalProductID == "9500")
    }

    @Test func recognizesRetailerLengthInsideTheColorLabelForTwoAxisOptions() throws {
        let product = try parse(html: fixture(separateLengthAxis: false, accordion: true))
        #expect(product.sizes.map(\.name) == ["S (숏)", "M (숏)", "S (롱)", "M (롱)"])
        #expect(product.sizes.map { $0.measurementRecords[0].value } == [94, 95, 99, 100])
    }

    @Test func rejectsUnknownSelectedCodeAndForeignProductOffers() throws {
        #expect(throws: AndarStorefront.Failure.unverifiedSelection) {
            try parse(itemCode: "P0000OBK00XX")
        }
        let foreignOffer = try fixture().replacingOccurrences(of: "/9500/?item_code=", with: "/9999/?item_code=")
        #expect(throws: AndarStorefront.Failure.unverifiedProduct) {
            try parse(html: foreignOffer)
        }
    }

    @Test func conflictingPurchasePriceAndReserveStatusStayUnverified() throws {
        let html = try fixture().replacingOccurrences(of: #"\"option_price\":59000"#, with: #"\"option_price\":61000"#)
            .replacingOccurrences(of: #"\"is_reserve_stat\":\"N\""#, with: #"\"is_reserve_stat\":\"Y\""#)
        let product = try parse(itemCode: "P0000OBK00PV", html: html)
        #expect(product.price == nil)
        #expect(product.sizes.map(\.availabilityStatus) == ["UNKNOWN", "UNKNOWN"])
        #expect(product.productMetadata.stockStatusRawValue == nil)
    }

    @Test func incompleteChartAndSizeAxisMismatchDoNotFabricateMeasurements() throws {
        let missingValue = try fixture().replacingOccurrences(of: "<span>95</span>", with: "<span>—</span>")
        #expect(throws: AndarStorefront.Failure.unverifiedSizeChart) {
            try parse(html: missingValue)
        }

        let mismatchedSize = try fixture().replacingOccurrences(of: "<span>M</span>", with: "<span>L</span>")
        #expect(throws: AndarStorefront.Failure.unverifiedSizeChart) {
            try parse(html: mismatchedSize)
        }
    }

    @Test func onlyVerifiedShoulderSeamCanClaimSleeveLength() throws {
        let html = try fixture().replacingOccurrences(of: "밴드높이", with: "소매기장")
        for (diagram, provider) in [
            ("/iv/product/size/top/zip-raglan.jpg", "andar"),
            ("/web/andar/img/detail/product/test/unknown.jpg", "andar"),
            ("/web/andar/img/detail/product/ampjk09/251010/images/size_info2.jpg", "andar_shoulder_seam")
        ] {
            let adapted = html.replacingOccurrences(of: "/web/andar/img/detail/product/test/size_info.jpg", with: diagram)
            let product = try parse(html: adapted)
            let request = try #require(product.fitMatchProductObservationRequest())
            let measurements = try #require(request.payload.variants.first?.sizes.first?.measurements)
            #expect(measurements.first { $0.rawLabel == "소매기장" }?.parserCode == provider)
            #expect(measurements.first { $0.rawLabel == "허리둘레" }?.parserCode == "andar")
        }
    }

    @Test func separateLeggingLengthsAndProductImageSurviveImport() throws {
        let html = try fixture(separateLengthAxis: false)
            .replacingOccurrences(of: "숏", with: "8.2부")
            .replacingOccurrences(of: "롱", with: "9부")
        let tags = """
            <meta property="og:image" content="/common/main/andar_thum.jpg">
            <meta property="og:image" content="/web/product/big/leggings.jpg">
            """
        let product = try parse(html: tags + html)
        #expect(product.sizes.map(\.name) == ["S (8.2부)", "M (8.2부)", "S (9부)", "M (9부)"])
        #expect(product.imageURLString == "https://andar.co.kr/web/product/big/leggings.jpg")
    }

    @Test func repeatPackKeepsOneParentAndTheCompleteCommonChart() throws {
        let html = try pack(large: true)
        let product = try parse(html: html)
        #expect(product.productID == "9500")
        #expect(product.productName == "[1&1] 에어쿨링 세미 와이드 레깅스")
        #expect(product.productMetadata.structuredFacts["andar_repeated_garment_count"] == "2")
        #expect(product.productMetadata.externalVariantID == AndarParser.sharedChartVariant)
        #expect(product.price == nil)
        #expect(product.sizes.map(\.name) == ["S (숏)", "M (숏)", "S (롱)", "M (롱)"])
        #expect(product.sizes.allSatisfy { $0.availabilityStatus == "UNKNOWN" && $0.measurementRecords.count == 3 })
        #expect(throws: AndarStorefront.Failure.unverifiedSelection) {
            try parse(itemCode: "P0000001000A", html: html)
        }
    }

    @Test func repeatedTopIsOneFamilyAndMixedSetsRemainBlocked() {
        let single = "[3 SET] NEW 올데이핏 피치탑 (패드 일체형)"
        #expect(!ParsedClosetClassification.isExplicitCompositeGarmentSet(single))
        #expect(!ParsedClosetClassification.isExplicitCompositeGarmentSet("[3 SET] 브라 탑 패드"))
        #expect(!ParsedClosetClassification.isExplicitCompositeGarmentSet("[3 SET] tank top padded"))
        #expect(ParsedClosetClassification.isExplicitCompositeGarmentSet("[3 SET] 피치탑 (패드 일체형) + 레깅스"))
        #expect(ParsedClosetClassification.isExplicitCompositeGarmentSet("[2 SET] 탑 + 티셔츠"))
        var metadata = ProductMetadata()
        metadata.structuredFacts["product_structure"] = "SET"
        let product = Product(name: single, category: .top, metadata: metadata)
        #expect(FitMatchClosetClassificationEditPolicy.isExplicitSet(product))
    }

    @Test func repeatPackRequiresTheSameGarmentAndOptionsInEverySlot() throws {
        for html in try [pack(mixed: true), pack(missingSize: true), pack(prefix: "[3 SET]"), pack(prefix: "[상의+하의]")] {
            #expect(throws: AndarStorefront.Failure.unverifiedProduct) {
                try parse(html: html)
            }
        }
        let invalidUnit = try pack().replacingOccurrences(of: "Size/cm", with: "Size")
        #expect(throws: AndarStorefront.Failure.unverifiedSizeChart) {
            try parse(html: invalidUnit)
        }
    }

    @Test func distinguishesHookTypesFromLengthAndKeepsBothCharts() throws {
        let product = try parse(html: pack(prefix: "[1+1]", hook: true))
        #expect(product.sizes.map(\.name) == ["S (후크형)", "M (후크형)", "S (노후크형)", "M (노후크형)"])
        #expect(product.sizes.map { $0.measurementRecords[0].value } == [94, 95, 99, 100])
        #expect(product.sizes.last?.availabilityEvidence["andar_type"] == "노후크형")
        #expect(product.sizes.last?.availabilityEvidence["andar_length"] == nil)
    }

    @Test func braBandEvidenceKeepsClosureMeasurementsSeparate() throws {
        let url = "https://cdn.andar-publish.com/assets/images/브라(앞중심길이O,가슴너비x)_1787648753140.jpg"
        let html = try pack(prefix: "[1+1]", hook: true)
            .replacingOccurrences(of: "에어쿨링 세미 와이드 레깅스", with: "올데이핏 브라")
            .replacingOccurrences(of: "/web/andar/img/detail/product/test/size_info.jpg", with: url)
            .replacingOccurrences(of: "총기장", with: "앞중심길이")
            .replacingOccurrences(of: "허리둘레", with: "밑단둘레")
            .replacingOccurrences(of: "밴드높이", with: "어깨끈 너비")
        let hookHeader = "올데이핏 브라 - 후크형"
        let hookSection = try #require(html.range(of: hookHeader))
        let hookBand = try #require(html.range(of: "<strong>밑단둘레</strong>", range: hookSection.upperBound..<html.endIndex))
        let verified = html.replacingCharacters(in: hookBand, with: "<strong>밑단둘레<br>(후크제외)</strong>")
        let product = try parse(html: verified)
        let request = try #require(product.fitMatchProductObservationRequest())
        let sizes = try #require(request.payload.variants.first?.sizes)
        let bandRows = sizes.compactMap { size in
            size.measurements.first { $0.rawLabel.hasPrefix("밑단둘레") }
        }
        #expect(bandRows.map(\.parserCode) == ["andar_bra_band_hook_excluded", "andar_bra_band_hook_excluded",
                                                "andar_bra_band_closed", "andar_bra_band_closed"])
        #expect(bandRows.map(\.rawLabel) == ["밑단둘레 (후크제외)", "밑단둘레 (후크제외)", "밑단둘레", "밑단둘레"])
        let unverified = try parse(html: verified.replacingOccurrences(of: url, with: "https://andar.co.kr/unknown.jpg"))
        #expect(unverified.sizes.flatMap(\.measurementRecords).allSatisfy { $0.methodSource == "andar" })
        #expect(unverified.productMetadata.structuredFacts["comparison_measurement_contract"] == "absent")
    }

    @Test func packSeparatesColorSpecificMeasurementsWithoutSelectingAnOffer() throws {
        let html = try pack(separateWhite: true)
        let product = try parse(html: html)
        #expect(product.sizes.map(\.name) == ["S (숏)", "M (숏)", "S (롱)", "M (롱)",
                                            "S (숏 - 화이트)", "M (숏 - 화이트)"])
        #expect(product.sizes.last?.measurementRecords.first?.value == 96)
        #expect(product.sizes.last?.availabilityEvidence["andar_chart_color"] == "화이트")
        #expect(product.sizes[1].availabilityEvidence["andar_chart_color"] == nil)
        #expect(throws: AndarStorefront.Failure.unverifiedSizeChart) {
            try parse(html: html.replacingOccurrences(of: " 화이트", with: " 화이트머스크"))
        }
    }

    @Test func verifiedCategoryNeverOverridesConflictingAudienceFacts() throws {
        let original = try fixture()
        let conflict = try parse(html: original.replacingOccurrences(of: "우먼즈", with: "맨즈"))
        #expect(conflict.productMetadata.genderCodes.isEmpty)
        #expect(conflict.productMetadata.structuredFacts["andar_category_listing"] == nil)
        let listing = try parse(html: original.replacingOccurrences(of: "국가별사이즈표", with: "기타"))
        #expect(listing.productMetadata.genderCodes == ["WOMEN"])
        #expect(listing.productMetadata.structuredFacts["andar_category_listing"] != nil)
    }

    @Test func audienceSnapshotRequiresExactStylesAndRejectsConflict() throws {
        let styles = ["MMFJT-28BLK", "MMFJT-28BLU", "MMFJT-28LBG", "MMFJT-28MGY"]
        let url = try #require(URL(string: "https://andar.co.kr/product/detail.html?product_no=9973"))
        let html = try identityFixture(id: "9973", styles: styles)
        let product = try AndarStorefront.parseProduct(html, from: url)
        #expect(product.categoryAudience == "맨즈")
        #expect(product.audienceEvidence == "official_category_snapshot:9973:5080")
        let wrongStyle = html.replacingOccurrences(of: "MMFJT-28MGY", with: "MMFJT-99MGY")
        #expect(try AndarStorefront.parseProduct(wrongStyle, from: url).categoryAudience == nil)
        let conflict = html + "<table><tr><th>국가별사이즈표</th><td>우먼즈</td></tr></table>"
        let unverified = try AndarStorefront.parseProduct(conflict, from: url)
        #expect(unverified.categoryAudience == nil)
        #expect(unverified.sizeGuideAudience == nil)
        #expect(unverified.audienceEvidence == nil)
    }

    @Test func unmarkedChartRequiresMatchingOfficialComponentTable() throws {
        let id = "8794"
        let styles = ["AMPBT-37BLK", "AMPBT-37BLU", "AMPBT-37CRM", "AMPBT-37DGY", "AMPBT-37GRY"]
        let url = try #require(URL(string: "https://andar.co.kr/product/detail.html?product_no=" + id))
        let html = try identityFixture(id: id, styles: styles)
            .replacingOccurrences(of: "Size/cm", with: "Size")
        #expect(throws: AndarStorefront.Failure.unitEvidenceRequired) {
            try AndarStorefront.parseProduct(html, from: url)
        }
        let component = "P000000A"
        let mapper = Dictionary(uniqueKeysWithValues: styles.enumerated().map { index, style in
            ("S#$%[\(style)] 색상", component + String(format: "%04d", index))
        })
        let slot: [String: Any] = [
            "product_name": "브라탑 선택", "product_code": component, "quantity": 1,
            "item_type": "setproduct", "option_value_mapper": try json(mapper), "option_stock_data": "{}"
        ]
        let encoded = try json(json(["15658": slot]), fragmentsAllowed: true)
        let ref = "https://andar.co.kr/product/certified-set/9060/"
        let referenceChart = """
            <script type="application/ld+json">
            {"@type":"Product","@id":"\(ref)","sku":"cafe24_andar01_1_9060","brand":{"name":"안다르"},"offers":{"url":"\(ref)"}}
            </script>
            <script>var set_option_data = '\(encoded.dropFirst().dropLast())';</script>
            <div id="prdDetail"><p class="sizeName">브라탑</p>
              <ul class="size_plex">
                <li><strong>Size/cm</strong><span>S</span></li>
                <li><strong>가슴둘레</strong><span>65</span></li>
              </ul>
            </div>
            """
        let product = try AndarStorefront.parseProduct(html, from: url, unitReferenceHTML: referenceChart)
        #expect(product.charts.first?.unitEvidenceURL == AndarStorefront.chartUnitReference)
        #expect(product.charts[0].sizes[0].measurements[0].value == 65)
        #expect(throws: AndarStorefront.Failure.unverifiedSizeChart) {
            try AndarStorefront.parseProduct(
                html, from: url,
                unitReferenceHTML: referenceChart.replacingOccurrences(of: ">65<", with: ">66<")
            )
        }
    }

    private func identityFixture(id: String, styles: [String]) throws -> String {
        let base = "https://andar.co.kr/product/certified-item/" + id + "/"
        let group = "cafe24_andar01_1_" + id
        let variants: [[String: Any]] = styles.enumerated().map { index, style in
            let code = "P000TEST0" + String(format: "%03d", index)
            return [
                "@type": "Product", "sku": group + "_" + code, "size": "S", "color": "[\(style)] 색상",
                "brand": ["name": "안다르"], "offers": ["url": base + "?item_code=" + code]
            ]
        }
        let payload: [String: Any] = [
            "@type": "ProductGroup", "@id": base, "productGroupID": group, "name": "브라탑",
            "variesBy": ["size", "color"], "hasVariant": variants
        ]
        return """
            <script type="application/ld+json">\(try json(payload))</script>
            <div id="prdDetail">
              <img src="/web/andar/img/detail/product/ampbt37/250826/images/size_info.jpg">
              <ul class="size_plex">
                <li><strong>Size/cm</strong><span>S</span></li>
                <li><strong>가슴둘레</strong><span>65</span></li>
              </ul>
            </div>
            """
    }

    private func pack(prefix: String = "[1&1]", mixed: Bool = false, missingSize: Bool = false,
                      large: Bool = false, hook: Bool = false, separateWhite: Bool = false) throws -> String {
        let base = "https://andar.co.kr/product/wide-leggings/9500/"
        let name = prefix + " 에어쿨링 세미 와이드 레깅스"
        let metadata: [String: Any] = [
            "@type": "Product", "@id": base, "name": name, "sku": "cafe24_andar01_1_9500",
            "brand": ["name": "안다르"], "offers": ["url": base]
        ]
        func assignment(_ key: String, _ object: Any) throws -> String {
            let encoded = try json(json(object), fragmentsAllowed: true)
            return "var \(key) = '\(encoded.dropFirst().dropLast())';"
        }
        let info: [String: Any] = ["product_no": 9500, "product_name": name, "set_product_type": "C"]
        var slots = [String: [String: Any]]()
        for n in 1...2 {
            let code = "P000000\(n)"
            var mapper = [String: String]()
            var stock = [String: [String: [String]]]()
            let suffixes = ["000A", "000B", "000C", "000D"] + (separateWhite ? ["000E", "000F"] : [])
            for (i, suffix) in suffixes.enumerated() {
                if n == 2 && i == 3 && missingSize { continue }
                let size = i.isMultiple(of: 2) ? "S" : "M"
                let color = i < 2 ? "[AMFPT-05BLK] 블랙" : "[AMFPT-04BLK] 블랙"
                var fields = hook ? [i < 2 ? "후크형" : "노후크형", size, color]
                    : [size, i < 2 ? "숏" : "롱", color]
                if i >= 4 { fields = [size, "숏", "[AMFPT-05WHT] 숏 화이트"] }
                mapper[fields.joined(separator: "#$%")] = code + suffix
                stock[code + suffix] = ["option_value_orginal": fields]
            }
            slots[String(n)] = [
                "product_name": n == 2 && mixed ? "다른 의류" : name + " 선택 \(n))",
                "product_code": code, "quantity": 1, "item_type": "setproduct",
                "option_value_mapper": try json(mapper), "option_stock_data": try json(stock),
                "description": large ? String(repeating: "a", count: 300_000) : ""
            ]
        }
        let single = try fixture()
        let start = try #require(single.range(of: #"<div id="prdDetail">"#)?.lowerBound)
        var charts = String(single[start...])
            .replacingOccurrences(of: "(숏)", with: hook ? "- 후크형" : "- 숏")
            .replacingOccurrences(of: "(롱)", with: hook ? "- 노후크형" : "- 롱")
        if separateWhite {
            let end = try #require(charts.range(of: "</div>")?.upperBound)
            let white = String(charts[..<end].dropFirst(#"<div id="prdDetail">"#.count))
                .replacingOccurrences(of: "- 숏", with: "(숏) - 화이트")
                .replacingOccurrences(of: ">95<", with: ">96<")
            charts = String(charts.dropLast("</div>".count)) + white + "</div>"
        }
        return """
            <script type="application/ld+json">\(try json(metadata))</script>
            <script>
            \(try assignment("set_product_data", info))
            \(try assignment("set_option_data", slots))
            </script>
            \(charts)
            """
    }

    private func parse(itemCode: String? = nil, html: String? = nil) throws -> ParsedProductInfo {
        let query = itemCode.map { "&item_code=" + $0 } ?? ""
        let url = try #require(URL(string: "https://andar.co.kr/product/detail.html?product_no=9500" + query))
        let product = try AndarStorefront.parseProduct(html ?? fixture(), from: url)
        return try AndarParser.parsed(product: product)
    }

    private func fixture(separateLengthAxis: Bool = true, accordion: Bool = false) throws -> String {
        let base = "https://andar.co.kr/product/wide-leggings/9500/"
        let groupID = "cafe24_andar01_1_9500"
        let facts = [
            ("P0000OBK00OD", "S (55)", "숏", "[AMFPT-05BLK] 숏 블랙", false),
            ("P0000OBK00PV", "M (55반~66)", "숏", "[AMFPT-05BLK] 숏 블랙", false),
            ("P0000OBK00PK", "S (55)", "롱", "[AMFPT-04BLK] 롱 블랙", false),
            ("P0000OBK00RC", "M (55반~66)", "롱", "[AMFPT-04BLK] 롱 블랙", true)
        ]
        var optionMap: [String: String] = [:]
        var purchaseOptions: [String: [String: Any]] = [:]
        var offers: [[String: Any]] = []
        for (code, size, length, color, soldOut) in facts {
            let purchaseValues = separateLengthAxis ? [size, length, color] : [size, color]
            optionMap[purchaseValues.joined(separator: "#$%")] = code
            purchaseOptions[code] = [
                "option_value_orginal": purchaseValues, "option_price": 59000,
                "is_display": "T", "is_selling": "T", "is_reserve_stat": "N",
                "is_auto_soldout": soldOut ? "T" : "F", "stock_number": soldOut ? 0 : 7
            ]
            var offer: [String: Any] = [
                "@type": "Product", "sku": groupID + "_" + code, "size": size, "color": color,
                "brand": ["name": "안다르"],
                "offers": [
                    "url": base + "?item_code=" + code, "price": 59000, "priceCurrency": "KRW",
                    "availability": "https://schema.org/" + (soldOut ? "OutOfStock" : "InStock")
                ]
            ]
            if separateLengthAxis {
                offer["additionalProperty"] = [["name": "기장", "value": length]]
            }
            offers.append(offer)
        }
        let metadata: [String: Any] = [
            "@type": "ProductGroup", "@id": base, "productGroupID": groupID, "name": "에어쿨링 세미 와이드 레깅스",
            "variesBy": separateLengthAxis ? ["size", "기장", "color"] : ["size", "color"],
            "hasVariant": offers
        ]

        func chart(_ length: String, small: Int, medium: Int) -> String {
            let css = accordion ? "accordion_table" : "size_plex"
            let rows = """
                <ul class="\(css)">
                  <li><strong>Size/cm</strong><span>S</span><span>M</span></li>
                  <li><strong>총기장</strong><span>\(small)</span><span>\(medium)</span></li>
                  <li><strong>허리둘레</strong><span>59</span><span>63</span></li>
                  <li><strong>밴드높이</strong><span>5.0</span><span>5.0</span></li>
                </ul>
                """
            let title = """
                <img src="/web/andar/img/detail/product/test/size_info.jpg">
                <p class="sizeName">에어쿨링 세미 와이드 레깅스 (\(length))</p>
                """
            return accordion ? "<div>\(title)<div>\(rows)</div></div>" : "<div>\(title)\(rows)</div>"
        }

        let groupText = try json(metadata)
        let optionText = try json(json(optionMap), fragmentsAllowed: true)
        let stockText = try json(json(purchaseOptions), fragmentsAllowed: true)
        return """
            <script type="application/ld+json">\(groupText)</script>
            <script>
            var option_value_mapper = '\(optionText.dropFirst().dropLast())';
            var option_stock_data = '\(stockText.dropFirst().dropLast())';
            </script>
            <table><tr><th>국가별사이즈표</th><td>우먼즈</td></tr></table>
            <div id="prdDetail">\(chart("숏", small: 94, medium: 95))\(chart("롱", small: 99, medium: 100))</div>
            """
    }

    private func json(_ value: Any, fragmentsAllowed: Bool = false) throws -> String {
        let options: JSONSerialization.WritingOptions = fragmentsAllowed
            ? [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try JSONSerialization.data(withJSONObject: value, options: options), as: UTF8.self)
    }
}
