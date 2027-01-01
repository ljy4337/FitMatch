import Foundation
import Testing
@testable import FitMatch

@MainActor
struct EightSecondsStorefrontTests {
    private let id = "GM0025082219627"
    private let otherID = "GM0026020349104"

    @Test func onlyRoutesHTTPSProductURLsFromEightSeconds() throws {
        let canonical = try #require(EightSecondsStorefront.canonicalURL(productID: id))
        #expect(EightSecondsStorefront.productID(from: canonical) == id)
        let shared = try #require(URL(string: "https://m.ssfshop.com/8-seconds/\(id)/good?utag=source"))
        #expect(EightSecondsStorefront.productID(from: shared) == id)

        for location in [
            "http://www.ssfshop.com/8-seconds/\(id)/good",
            "https://www.ssfshop.com.attacker.invalid/8-seconds/\(id)/good",
            "https://www.ssfshop.com/other-brand/\(id)/good",
            "https://www.ssfshop.com/8-seconds/\(id)/list",
            "https://www.ssfshop.com/8-seconds/\(id)/good/extra"
        ] {
            let url = try #require(URL(string: location))
            #expect(EightSecondsStorefront.productID(from: url) == nil)
        }
    }

    @Test func parsesExactVariantAndKeepsDiscountConditionsAndSizeInventory() throws {
        let facts = try EightSecondsStorefront.parseProduct(productHTML(), expectedProductID: id)
        #expect(facts.id == id)
        #expect(facts.sku == "215921CY2R")
        #expect(facts.color == "남색")
        #expect(facts.imageURL?.path.contains(id) == true)
        #expect(facts.breadcrumbs == [.init(label: "팬츠", code: "SFMA44A04A04")])
        #expect(facts.regularPrice == 59900)
        #expect(facts.salePrice == nil)
        #expect(facts.conditionalPrice == 35900)
        #expect(facts.availability == .inStock)
        #expect(facts.options.map(\.id) == ["IT202508224659757", "IT202508224659758"])
        #expect(facts.options.map(\.size) == ["076", "078"])
        #expect(facts.options.map(\.availability) == [.inStock, .soldOut])
    }

    @Test func rejectsOtherProductSellerAndMismatchedOfferIdentity() throws {
        let html = productHTML()
        for changed in [
            html.replacingOccurrences(of: "8SBSS", with: "OTHER"),
            html.replacingOccurrences(of: "8 seconds", with: "Another brand"),
            html.replacingOccurrences(of: "storeSapGodNo\" value=\"215921CY2R", with: "storeSapGodNo\" value=\"215921CY2B")
        ] {
            #expect(throws: EightSecondsStorefront.Failure.unverifiedProduct) {
                try EightSecondsStorefront.parseProduct(changed, expectedProductID: id)
            }
        }
        #expect(throws: EightSecondsStorefront.Failure.unverifiedProduct) {
            try EightSecondsStorefront.parseProduct(html, expectedProductID: otherID)
        }
        let offerPointsElsewhere = productHTML(offerID: otherID)
        let facts = try EightSecondsStorefront.parseProduct(offerPointsElsewhere, expectedProductID: id)
        #expect(facts.regularPrice == nil && facts.salePrice == nil && facts.conditionalPrice == nil)
        #expect(facts.availability == .unknown)
    }

    @Test func quarantinesConflictingInventoryAndPrices() throws {
        let html = productHTML()
        let wrongPrice = html.replacingOccurrences(of: "35,900", with: "36,900")
        let wrongPriceFacts = try EightSecondsStorefront.parseProduct(wrongPrice, expectedProductID: id)
        #expect(wrongPriceFacts.conditionalPrice == nil)
        let wrongRadio = html.replacingOccurrences(of: "singleItm_" + id, with: "singleItm_" + otherID)
        let wrongRadioFacts = try EightSecondsStorefront.parseProduct(wrongRadio, expectedProductID: id)
        #expect(wrongRadioFacts.options.isEmpty)
        let preorder = html.replacingOccurrences(of: "resveSaleGodYn=\"N\"", with: "resveSaleGodYn=\"Y\"")
        let preorderFacts = try EightSecondsStorefront.parseProduct(preorder, expectedProductID: id)
        #expect(preorderFacts.availability == .unknown)
        #expect(preorderFacts.options.map(\.availability) == [.unknown, .soldOut])
    }

    @Test func freshInventoryDoesNotRewritePreviousStockOrSizeChart() throws {
        let html = productHTML()
        let chart = try EightSecondsStorefront.parseSizeChart(
            chartHTML().replacingOccurrences(of: "080", with: "078"), expectedProductID: id
        )
        func snapshot(_ source: String, at time: TimeInterval) throws -> ParsedProductInfo {
            let product = try EightSecondsStorefront.parseProduct(source, expectedProductID: id)
            return try EightSecondsParser.parsed(product: product, chart: chart, observedAt: Date(timeIntervalSince1970: time))
        }
        let previous = try snapshot(html, at: 1000)
        let sold = try snapshot(html
            .replacingOccurrences(of: "schema.org/InStock", with: "schema.org/OutOfStock")
            .replacingOccurrences(of: #"id="liIT202508224659757""#, with: #"id="liIT202508224659757" class="disabled""#)
            .replacingOccurrences(of: #"itmStatCd="SALE_PROGRS" onlineUsefulInvQty="18""#,
                                  with: #"itmStatCd="SLDOUT" onlineUsefulInvQty="0""#), at: 1400)
        let uncertain = try snapshot(html.replacingOccurrences(of: #"resveSaleGodYn="N""#, with: #"resveSaleGodYn="Y""#), at: 1800)

        #expect(previous.sizes.map(\.availabilityStatus) == ["AVAILABLE", "SOLD_OUT"])
        #expect(previous.sizes.first?.availabilityValidUntil == Date(timeIntervalSince1970: 1300))
        #expect(sold.productMetadata.isOutOfStock)
        #expect(sold.sizes.map(\.availabilityStatus) == ["SOLD_OUT", "SOLD_OUT"])
        #expect(sold.sizes.map(\.id) == previous.sizes.map(\.id))
        #expect(sold.sizes.map(\.measurementRecords) == previous.sizes.map(\.measurementRecords))
        #expect(!uncertain.productMetadata.isOutOfStock)
        #expect(uncertain.sizes.map(\.availabilityStatus) == ["UNKNOWN", "SOLD_OUT"])
        #expect(uncertain.sizes.first?.availabilityValidUntil == nil)
        #expect(uncertain.sizes.map(\.measurementRecords) == previous.sizes.map(\.measurementRecords))
    }

    @Test func matchesGarmentColumnsByLabelKeepingLeadingZerosAndRawMeaning() throws {
        let chart = try EightSecondsStorefront.parseSizeChart(chartHTML(), expectedProductID: id)
        #expect(chart.sizes.map(\.label) == ["076", "080"])
        #expect(chart.sizes.first?.measurements == [
            .init(label: "허리둘레", value: 77.5, sourceValue: "77.5"),
            .init(label: "옷길이(아웃심)", value: 102, sourceValue: "102")
        ])
        #expect(chart.sizes.last?.measurements == [
            .init(label: "옷길이(아웃심)", value: 104, sourceValue: "104")
        ])
        #expect(chart.diagramURL?.host == "img.ssfshop.com")
        #expect(chart.url.absoluteString.contains("godNo=" + id))
    }

    @Test func figureChartUsesOnlyItsOwnCentimeterHeader() throws {
        let wrapped = chartHTML()
            .replacingOccurrences(of: "<table class='tbl_info'", with: "<figure class='table'><table class='tbl_info ck-table-resized'")
            .replacingOccurrences(of: "</tbody></table>\n  </div>", with: "</tbody></table></figure>\n  </div>")
        let expected = try EightSecondsStorefront.parseSizeChart(chartHTML(), expectedProductID: id)
        let actual = try EightSecondsStorefront.parseSizeChart(wrapped, expectedProductID: id)
        #expect(actual.sizes == expected.sizes)
        for invalid in [
            wrapped.replacingOccurrences(of: "(단위: cm)", with: "(단위: inch)"),
            wrapped.replacingOccurrences(of: "(단위: cm)", with: "(단위: cm)</span><span class='chart-unit'>(단위: inch)"),
            wrapped.replacingOccurrences(of: "<figure", with: "</div><div class='chart-table'><figure"),
            wrapped.replacingOccurrences(of: "<figure", with: "<div><figure")
        ] {
            #expect(throws: EightSecondsStorefront.Failure.unverifiedSizeChart) {
                try EightSecondsStorefront.parseSizeChart(invalid, expectedProductID: id)
            }
        }
    }

    @Test func rejectsWrongProductBodyGuideAmbiguousUnitAndShiftedColumns() {
        let html = chartHTML()
        for changed in [
            html.replacingOccurrences(of: id, with: otherID),
            html.replacingOccurrences(of: "(단위: cm)", with: "(단위: inch)"),
            html.replacingOccurrences(of: "class='tbl_info'", with: "class='body-guide'"),
            html.replacingOccurrences(of: "<td>104</td>", with: ""),
            html.replacingOccurrences(of: "옷길이(아웃심)", with: "허리둘레"),
            html.replacingOccurrences(of: "<td>104</td>", with: "<td colspan='2'>104</td>")
        ] {
            #expect(throws: EightSecondsStorefront.Failure.unverifiedSizeChart) {
                try EightSecondsStorefront.parseSizeChart(changed, expectedProductID: id)
            }
        }
    }

    private func productHTML(offerID: String? = nil) -> String {
        let offer = offerID ?? id
        return """
        <form id="goodsForm">
          <input id="brndGrpId" value="8SBSS"><input id="bskGodGodNo" value="\(id)">
          <input id="godTpCd" value="GNRL_GOD"><input id="storeSapGodNo" value="215921CY2R">
          <input id="lastSalePrc" value="35900">
        </form>
        <script type="application/ld+json">
          {"@type":"BreadcrumbList","itemListElement":[
            {"name":"홈","item":"https://www.ssfshop.com/main"},
            {"name":"팬츠","item":"https://www.ssfshop.com/Pants-Trousers/list?dspCtgryNo=SFMA44A04A04"}]}
        </script>
        <script type="application/ld+json">
          {"@type":"Product","@id":"https://www.ssfshop.com/8-seconds/\(id)/good#product",
            "url":"https://www.ssfshop.com/8-seconds/\(id)/good","sku":"215921CY2R",
            "brand":{"@type":"Brand","name":"8 seconds"},"name":"워시드 코튼 와이드핏 팬츠 - 네이비","color":"남색",
            "image":["https://img.ssfshop.com/goods/\(id)_0.jpg"],
            "offers":{"@type":"Offer","url":"https://www.ssfshop.com/8-seconds/\(offer)/good",
              "price":35900,"priceCurrency":"KRW","availability":"https://schema.org/InStock"}}
        </script>
        <main><section class="detail-view"><div class="price-info"><span class="gods-price">
          <span class="cost"><del>59,900</del></span><em class="price">35,900</em>
          <dl class="tip-desc"><dt>상품할인</dt><dd>-24,000원</dd><dt>쿠폰할인</dt><dd>-0원</dd></dl>
          <p class="tip-txt">현재 가격은 즉시할인쿠폰이 포함된 금액이며 회원에 한하여 적용됩니다.</p>
        </span></div></section></main>
        <ul>
          <li id="liIT202508224659757"><input id="ra_IT202508224659757" type="radio"
              value="IT202508224659757" name="singleItm_\(id)"></li>
          <li id="liIT202508224659758" class="disabled"><input id="ra_IT202508224659758" type="radio"
              value="IT202508224659758" name="singleItm_\(id)"></li>
        </ul>
        <input name="sizeItmNo" id="sizeItmNoIT202508224659757" value="IT202508224659757"
          sizeItmStdSizeCd="S" sizeItmNm="076" itmStatCd="SALE_PROGRS" onlineUsefulInvQty="18"
          brndGrpId="8SBSS" resveSaleGodYn="N">
        <input name="sizeItmNo" id="sizeItmNoIT202508224659758" value="IT202508224659758"
          sizeItmStdSizeCd="M" sizeItmNm="078" itmStatCd="SLDOUT" onlineUsefulInvQty="-1"
          brndGrpId="8SBSS" resveSaleGodYn="N">
        """
    }

    private func chartHTML() -> String {
        """
        <table><tbody><tr><th>신체사이즈(cm)</th><td>55</td></tr></tbody></table>
        <div class="real-size-area" id="data_ruler_\(id)">
          <img id="rulerImg_\(id)" data-goods-lazy="https://img.ssfshop.com/size_gd/pants.png">
          <div class="size-chart"><div class="chart-table">
            <div class="chart-header"><span class="chart-unit">(단위: cm)</span></div>
            <table class='tbl_info' summary='Size'><tbody>
              <tr><th>사이즈</th><td>076</td><td>080</td></tr>
              <tr><th>허리둘레</th><td>77.5</td><td>-</td></tr>
              <tr><th>옷길이(아웃심)</th><td>102</td><td>104</td></tr>
            </tbody></table>
          </div></div>
        </div>
        """
    }
}
