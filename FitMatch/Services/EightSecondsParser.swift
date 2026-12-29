import Foundation

/// SSF product number, colour-specific SKU and option number are separate
/// identities. Only measurements in the garment chart enter the observation.
@MainActor
enum EightSecondsParser {
    private typealias Store = EightSecondsStorefront
    nonisolated static let source = "eight_seconds"
    nonisolated static let name = "에잇세컨즈"

    static func parse(from url: URL, onProgress: (ProductAnalysisPhase) -> Void) async throws -> ParsedProductInfo {
        let product = try await Store.fetchProduct(from: url)
        let observedAt = Date()
        try Task.checkCancellation()
        onProgress(.loadingSizeChart)
        let chart = try await Store.fetchSizeChart(for: product)
        try Task.checkCancellation()
        return try parsed(product: product, chart: chart, observedAt: observedAt)
    }

    static func parsed(
        product: EightSecondsStorefront.Product, chart: EightSecondsStorefront.SizeChart,
        observedAt: Date = Date()
    ) throws -> ParsedProductInfo {
        guard product.url == Store.canonicalURL(productID: product.id), !product.sku.isEmpty,
              chart.url == Store.sizeChartURL(productID: product.id),
              !chart.sizes.isEmpty, chart.sizes.contains(where: { !$0.measurements.isEmpty }),
              Set(chart.sizes.map { ParsedProductSizeNormalizer.normalizedSizeKey(for: $0.label) }).count == chart.sizes.count,
              Set(product.options.map(\.size)).count == product.options.count
        else { throw Store.Failure.unverifiedSizeChart }

        let labels = product.breadcrumbs.map(\.label)
        let path = labels.joined(separator: " > ")
        let pants = labels.contains("팬츠")
        let cardigan = labels.last == "카디건"
        var metadata = ProductMetadata()
        metadata.styleNo = product.sku
        metadata.externalVariantID = product.sku
        metadata.checkedColorName = product.color
        metadata.normalPrice = product.regularPrice
        metadata.salePrice = product.salePrice
        metadata.isSale = product.salePrice != nil
        metadata.finalPrice = product.salePrice ?? product.regularPrice
        metadata.currencyCode = "KRW"
        metadata.isOutOfStock = product.availability == .soldOut
        if product.availability != .unknown {
            metadata.stockStatusRawValue = metadata.isOutOfStock
                ? ProductStockStatus.outOfStock.rawValue : ProductStockStatus.inStock.rawValue
        }
        if labels.contains("남성") { metadata.genderCodes.append("MEN") }
        if labels.contains("여성") { metadata.genderCodes.append("WOMEN") }
        metadata.sourceCategoryPath = path
        // The outlet adds a fifth entry. Keep the complete path and code
        // sequence for replay while projecting the last four in legacy fields.
        let depths = Array(product.breadcrumbs.suffix(4))
        func depth(_ index: Int) -> Store.Breadcrumb? { depths.indices.contains(index) ? depths[index] : nil }
        metadata.sourceCategoryDepth1 = depth(0)?.label
        metadata.sourceCategoryDepth2 = depth(1)?.label
        metadata.sourceCategoryDepth3 = depth(2)?.label
        metadata.sourceCategoryDepth4 = depth(3)?.label
        metadata.categoryDepth1Code = depth(0)?.code
        metadata.categoryDepth2Code = depth(1)?.code
        metadata.categoryDepth3Code = depth(2)?.code
        metadata.categoryDepth4Code = depth(3)?.code
        metadata.structuredFacts["ssf_category_codes"] = product.breadcrumbs.map(\.code).joined(separator: "|")
        metadata.structuredFacts["ssf_real_size_url"] = chart.url.absoluteString
        metadata.structuredFacts["ssf_ruler_url"] = chart.diagramURL?.absoluteString
        metadata.structuredFacts["ssf_conditional_price_krw"] = product.conditionalPrice.map(String.init)

        let ruler = chart.diagramURL?.lastPathComponent
        // SSF uses one mini chart for skirts and skorts. Its circumference
        // rows have the same definition, but the lengths and hems do not.
        let miniChart = path == "여성 > 스커트 > 미니"
            && metadata.structuredFacts["ssf_category_codes"] == "SFMA41|SFMA41A05|SFMA41A05A02"
            && chart.diagramURL?.absoluteString == "https://img.ssfshop.com/size_gd/pc_07_size_skirt_kr_230523.png"
        let sizes = chart.sizes.map { size -> ParsedProductSize in
            let option = product.options.first { $0.size == size.label }
            let available = option?.availability ?? .unknown
            let records = size.measurements.map {
                record($0, ruler: ruler, categoryID: product.breadcrumbs.last?.code, miniChart: miniChart)
            }
            var display = GarmentMeasurements(shoulder: 0, chest: 0, totalLength: 0, sleeveLength: 0)
            for record in records {
                switch record.measurementCode {
                case .shoulderWidthSeamToSeam: display.shoulder = record.value
                case .sleeveShoulderSeamToCuff: display.sleeveLength = record.value
                case .pantsOutseamWaistToHem, .skirtLengthWaistToHem: display.totalLength = record.value
                case .riseCrotchToWaistFront: display.rise = record.value
                case .hemWidthEdgeToEdge: display.hem = record.value
                default: break // Never store circumferences as flat widths.
                }
            }
            return ParsedProductSize(
                id: ParsedProductSize.stableID(for: size.label), name: size.label,
                measurements: display, measurementRecords: records,
                availabilityStatus: available == .unknown ? "UNKNOWN" : (available == .inStock ? "AVAILABLE" : "SOLD_OUT"),
                availabilityObservedAt: available == .unknown ? nil : observedAt,
                availabilityValidUntil: available == .unknown ? nil : observedAt.addingTimeInterval(300),
                availabilityEvidence: option.map { ["source": source, "item_id": $0.id] } ?? [:]
            )
        }
        return ParsedProductInfo(
            sourceURL: product.url, sourceType: .officialStore, sourceName: name, brandName: name,
            productName: product.name, category: pants ? .bottom : (cardigan ? .outer : .other),
            detailCategory: cardigan ? .cardigan : (labels.last == "데님" ? .denim : (labels.last == "롱팬츠" ? .longPants : .other)),
            sizes: sizes, productID: product.id, imageURLString: product.imageURL?.absoluteString,
            price: metadata.finalPrice, canonicalURLString: product.url.absoluteString,
            sourceCategoryPath: path.isEmpty ? nil : path, sourceCategoryDepth1: metadata.sourceCategoryDepth1,
            sourceCategoryDepth2: metadata.sourceCategoryDepth2, sourceCategoryDepth3: metadata.sourceCategoryDepth3,
            sourceCategoryDepth4: metadata.sourceCategoryDepth4,
            productTargetGender: UserGender.productTarget(from: metadata.genderCodes), productMetadata: metadata
        ).normalizedSizes().recordingParserProvenance(parserCode: source, parserVersion: "1")
    }

    private static func record(
        _ row: Store.Measurement, ruler: String?, categoryID: String?, miniChart: Bool
    ) -> ParsedMeasurement {
        let projection: (MeasurementCode, MeasurementDisplayKind)
        let parser: String
        switch ruler {
        case "Size_PC_A10A03A03_kr_230523.png", "Size_PC_A10A03A10_kr_230523.png",
             "Size_PC_A10A05A04_kr_230523.png", "Size_PC_A10A05A14_kr_230523.png":
            parser = source
            projection = switch row.label {
            case "허리둘레": (.waistCircumferenceGarment, .waist)
            case "엉덩이둘레": (.unknown, .hip)
            case "앞 밑위길이": (.riseCrotchToWaistFront, .rise)
            case "옷길이(아웃심)": (.pantsOutseamWaistToHem, .totalLength)
            case "밑단너비": (.hemWidthEdgeToEdge, .hem)
            default: (.unknown, .unknown)
            }
        case "pc_07_size_skirt_kr_230523.png" where categoryID == "SFMA41A05A01"
            || (miniChart && (row.label == "허리둘레" || row.label == "엉덩이둘레")):
            parser = source
            projection = switch row.label {
            case "허리둘레": (.waistCircumferenceGarment, .waist)
            case "엉덩이둘레": (.unknown, .hip)
            case "옷길이(아웃심)": (.skirtLengthWaistToHem, .totalLength)
            case "밑단너비": (.hemWidthEdgeToEdge, .hem)
            default: (.unknown, .unknown)
            }
        case "pc_03_size_knit_kr_230523.png", "pc_01_size_dress_kr_230523.png",
             "pc_05_size_outer_kr_240521.png", "Size_PC_A10A03A05_kr_240521.png",
             "Size_PC_A10A05A20A03_kr_240521.png", "Size_PC_A10A05A08_kr_240521.png":
            parser = source
            projection = switch row.label {
            case "가슴둘레": (.chestCircumferenceGarment, .chest)
            case "소매길이": (.sleeveShoulderSeamToCuff, .sleeveLength)
            case "어깨너비": (.shoulderWidthSeamToSeam, .shoulder)
            default: (.unknown, .unknown)
            }
        default:
            parser = "eight_seconds_unverified_ruler"
            projection = (.unknown, .unknown)
        }
        return ParsedMeasurement(
            value: row.value, measurementCode: projection.0, displayKind: projection.1, methodSource: parser,
            methodProfile: "eight_seconds:realSize:\(ruler ?? "unknown")", inputSource: .importedSizeChart,
            mappingVersion: "eight_seconds_real_size_v1", rawCode: row.label, rawLabel: row.label,
            rawValueText: row.sourceValue, evidenceLevel: .officialText,
            semanticStatus: projection.0 == .unknown ? .unknownDefinition : .mapped
        )
    }
}
