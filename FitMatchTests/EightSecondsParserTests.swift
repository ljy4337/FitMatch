import Foundation
import Testing
@testable import FitMatch

@MainActor
struct EightSecondsParserTests {
    @Test func exactLongSkirtPathUsesOnlyItsOfficialRuler() throws {
        let chart = [
            ("허리둘레", 72.0), ("엉덩이둘레", 96.0),
            ("옷길이(아웃심)", 80.0), ("밑단너비", 54.0), ("허릿단폭", 4.0)
        ]
        let verified = try parsed(category: .init(label: "롱/미디", code: "SFMA41A05A01"),
                                  ruler: "pc_07_size_skirt_kr_230523.png", chart: chart)
        let rows = try #require(verified.sizes.first?.measurementRecords)
        #expect(rows.map(\.measurementCode) == [
            .waistCircumferenceGarment, .unknown, .skirtLengthWaistToHem, .hemWidthEdgeToEdge, .unknown
        ])
        #expect(verified.productMetadata.structuredFacts["comparison_measurement_contract"] == "single_coherent")

        let leafOnly = try parsed(category: .init(label: "미니", code: "SFMA41A05A02"),
                              ruler: "pc_07_size_skirt_kr_230523.png", chart: chart)
        #expect(leafOnly.sizes.first?.measurementRecords.map(\.measurementCode) == Array(repeating: .unknown, count: chart.count))
        #expect(leafOnly.productMetadata.structuredFacts["comparison_measurement_contract"] == "absent")
    }

    @Test func mixedMiniChartVerifiesOnlySharedCircumferences() throws {
        let parents = [EightSecondsStorefront.Breadcrumb(label: "여성", code: "SFMA41"),
                       .init(label: "스커트", code: "SFMA41A05")]
        let chart = [("허리둘레", 68.0), ("엉덩이둘레", 94.0), ("옷길이(아웃심)", 40.0),
                     ("허벅지너비", 31.0), ("허릿단폭", 4.0), ("밑단너비", 54.0), ("옷길이", 42.0)]
        let ruler = "pc_07_size_skirt_kr_230523.png"
        let leaf = EightSecondsStorefront.Breadcrumb(label: "미니", code: "SFMA41A05A02")
        let info = try parsed(category: leaf, ruler: ruler, chart: chart, parents: parents)
        let rows = try #require(info.sizes.first?.measurementRecords)
        #expect(rows.map(\.rawLabel) == chart.map { $0.0 })
        #expect(rows.map(\.value) == chart.map { $0.1 })
        #expect(rows.first?.measurementCode == .waistCircumferenceGarment)
        #expect(rows.dropFirst().allSatisfy { $0.measurementCode == .unknown })
        #expect(rows.prefix(2).allSatisfy { $0.methodSource == "eight_seconds" })
        #expect(rows.dropFirst(2).allSatisfy { $0.methodSource == "eight_seconds_unverified_ruler" })
        #expect(info.productMetadata.structuredFacts["comparison_measurement_contract"] == "single_coherent")
        for info in [
            try parsed(category: leaf, ruler: "unknown.png", chart: chart, parents: parents),
            try parsed(category: .init(label: "기타", code: leaf.code), ruler: ruler, chart: chart, parents: parents),
            try parsed(category: .init(label: leaf.label, code: "other"), ruler: ruler, chart: chart, parents: parents)
        ] {
            let rows = try #require(info.sizes.first?.measurementRecords)
            #expect(rows.allSatisfy { $0.methodSource == "eight_seconds_unverified_ruler" })
        }
    }

    @Test(arguments: ["pc_01_size_dress_kr_230523.png", "pc_05_size_outer_kr_240521.png",
                      "Size_PC_A10A03A05_kr_240521.png", "Size_PC_A10A05A20A03_kr_240521.png",
                      "Size_PC_A10A05A08_kr_240521.png"])
    func keepsLengthsAndCircumferencesSeparate(ruler: String) throws {
        let info = try parsed(category: .init(label: "공식 분류", code: "SFMA41A06A01"), ruler: ruler,
                              chart: [("가슴둘레", 96), ("어깨너비", 40), ("소매길이", 55), ("옷길이", 83), ("화장", 75)])
        let records = try #require(info.sizes.first?.measurementRecords)
        #expect(records.map(\.measurementCode) == [
            .chestCircumferenceGarment, .shoulderWidthSeamToSeam, .sleeveShoulderSeamToCuff, .unknown, .unknown
        ])
        #expect(info.productMetadata.structuredFacts["comparison_measurement_contract"] == "single_coherent")
    }

    @Test func recognizesMeasuredWidePantsWithoutTurningHipCircumferenceIntoWidth() throws {
        let chart = [("허리둘레", 72.0), ("엉덩이둘레", 96.0), ("옷길이(아웃심)", 105.0)]
        let info = try parsed(category: .init(label: "와이드", code: "SFMA41A04A08"),
                              ruler: "Size_PC_A10A05A14_kr_230523.png", chart: chart)
        let records = try #require(info.sizes.first?.measurementRecords)
        #expect(records.map(\.measurementCode) == [.waistCircumferenceGarment, .unknown, .pantsOutseamWaistToHem])
        #expect(info.productMetadata.structuredFacts["comparison_measurement_contract"] == "single_coherent")
    }

    private func parsed(category: EightSecondsStorefront.Breadcrumb, ruler: String,
                        chart: [(String, Double)], parents: [EightSecondsStorefront.Breadcrumb] = []) throws -> ParsedProductInfo {
        let id = "GM0026101251636"
        let url = try #require(EightSecondsStorefront.canonicalURL(productID: id))
        let chartURL = try #require(EightSecondsStorefront.sizeChartURL(productID: id))
        let diagramURL = try #require(URL(string: "https://img.ssfshop.com/size_gd/" + ruler))
        let product = EightSecondsStorefront.Product(
            id: id, sku: "000000ZZ00", name: "검사용 의류", color: nil, imageURL: nil,
            url: url, breadcrumbs: parents + [category], regularPrice: nil, salePrice: nil, conditionalPrice: nil,
            availability: .unknown, options: [.init(id: "IT202508224659757", size: "M", availability: .unknown)]
        )
        return try EightSecondsParser.parsed(
            product: product,
            chart: .init(url: chartURL, diagramURL: diagramURL, sizes: [
                .init(label: "M", measurements: chart.map { .init(label: $0.0, value: $0.1, sourceValue: String($0.1)) })
            ])
        )
    }
}
