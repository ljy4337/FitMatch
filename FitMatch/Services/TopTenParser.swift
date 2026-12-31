import Foundation

@MainActor
enum TopTenParser {
    nonisolated static let source = "topten"
    nonisolated static let name = "탑텐"
    private static let verifiedDiagramSource = "topten_verified_diagram"
    private static let parserVersion = "1"
    private static let chartProfile = "topten_gd_size_lktb_cm_v1"
    private typealias Store = TopTenStorefront

    private static let topRulers: Set<String> = [
        "/goods/realsize/long-shirt.jpg",
        "/goods/realsize/long-sweater.jpg",
        "/goods/realsize/long-t-shirt.jpg",
        "/goods/realsize/outer-long.jpg",
        "/goods/realsize/jaket.jpg"
    ]
    private static let pantsRuler = "/goods/realsize/pants.jpg"

    static func parse(from url: URL, onProgress: (ProductAnalysisPhase) -> Void) async throws -> ParsedProductInfo {
        let response = try await Store.fetchProduct(from: url)
        let observedAt = Date()
        try Task.checkCancellation()
        onProgress(.loadingSizeChart)
        let product = try Store.parseProduct(response, from: url)
        try Task.checkCancellation()
        return try parsed(product: product, observedAt: observedAt)
    }

    static func parsed(product: TopTenStorefront.Product, observedAt: Date = Date()) throws -> ParsedProductInfo {
        let sizes = product.sizes.map { parsedSize($0, ruler: product.rulerURL?.path, observedAt: observedAt) }
        let keys = sizes.map { ParsedProductSizeNormalizer.normalizedSizeKey(for: $0.name) }
        guard !keys.contains(""), Set(keys).count == sizes.count else { throw Store.Failure.unverifiedSizeChart }

        var metadata = ProductMetadata()
        metadata.styleNo = product.modelID
        metadata.externalProductReference = product.modelID
        metadata.externalVariantID = product.id
        metadata.variantSelectionMethod = "official_color_goods_number"
        metadata.brandCode = product.brandCode
        metadata.brandEnglishName = product.brandName
        metadata.checkedColorName = product.colourName
        metadata.categoryDepth4Code = product.categoryCode
        metadata.genderCodes = [product.audience == "ADULT_UNISEX" ? "UNISEX" : product.audience]
        metadata.normalPrice = product.regularPrice
        metadata.finalPrice = product.price
        metadata.currencyCode = product.price == nil ? nil : "KRW"
        if let price = product.price, let regular = product.regularPrice, price < regular {
            metadata.salePrice = price
            metadata.isSale = true
        }
        if product.availability != .unknown {
            metadata.isOutOfStock = product.availability == .soldOut
            metadata.stockStatusRawValue = metadata.isOutOfStock
                ? ProductStockStatus.outOfStock.rawValue : ProductStockStatus.inStock.rawValue
        }

        metadata.structuredFacts = [
            "topten_goods_number": product.id,
            "topten_model_number": product.modelID,
            "topten_color_code": product.colourCode,
            "topten_category_code": product.categoryCode,
            "topten_recommended_audience": product.audience,
            "topten_chart_profile": chartProfile
        ]
        metadata.structuredFacts["topten_diagram_url"] = product.rulerURL?.absoluteString
        metadata.structuredFacts["topten_measurement_group"] = product.rulerGroup
        if !product.chartOnlyLabels.isEmpty {
            metadata.structuredFacts["topten_chart_only_sizes"] = product.chartOnlyLabels.joined(separator: "|")
        }
        if !product.optionOnlyLabels.isEmpty {
            metadata.structuredFacts["topten_option_only_sizes"] = product.optionOnlyLabels.joined(separator: "|")
        }
        let structure = RetailerProductStructureFact.explicitCompositeRetailerName(product.name, source: source)
        if let structure {
            metadata.structuredFacts.merge(structure.structuredFacts) { current, _ in current }
        }
        let contract = RetailerComparisonMeasurementContractFact.retailerSizeTable(
            sizes: sizes, productStructure: structure?.structure
        )
        metadata.structuredFacts.merge(contract.structuredFacts) { current, _ in current }
        let hasMeasurements = sizes.contains { size in size.measurementRecords.contains { $0.value > 0 } }
        return ParsedProductInfo(
            sourceURL: product.url, sourceType: .officialStore, sourceName: name, brandName: name,
            productName: product.name, category: .other, detailCategory: .other,
            sizes: sizes, productID: product.id, imageURLString: product.imageURL?.absoluteString,
            price: product.price, canonicalURLString: product.url.absoluteString,
            productTargetGender: UserGender.productTarget(from: metadata.genderCodes), productMetadata: metadata,
            measurementAvailability: hasMeasurements ? .actualMeasurements : .unavailable,
            recoveryAction: hasMeasurements ? nil : .enterMeasurementsManually
        ).recordingParserProvenance(parserCode: source, parserVersion: parserVersion)
    }

    // vNext returns the option SKU as source_size_key. A display label
    // alone is not evidence for joining a size to the retailer's raw row.
    static func observedSize(in product: ParsedProductInfo, sku: String?, label: String) -> ParsedProductSize? {
        guard product.sourceName == name, let id = product.productID,
              product.productMetadata.externalVariantID == id,
              let sku, sku.hasPrefix(id), sku.count > id.count else { return nil }
        let matches = product.sizes.filter { $0.availabilityEvidence["sku"] == sku }
        guard matches.count == 1, let size = matches.first,
              size.availabilityEvidence["size_identity"] == sku,
              size.availabilityEvidence["topten_option_label"] == label,
              size.name == label else { return nil }
        return size
    }

    private static func parsedSize(_ size: Store.Size, ruler: String?, observedAt: Date) -> ParsedProductSize {
        let option = size.option
        var evidence = [
            "source": source, "sku": option.id, "size_identity": option.id,
            "topten_option_code": option.code, "topten_option_label": option.label,
            "topten_size_section": option.sizeSection
        ]
        evidence["topten_offer_price_krw"] = option.price.map(String.init)
        return ParsedProductSize(
            id: ParsedProductSize.stableID(for: option.label), name: option.label,
            measurements: GarmentMeasurements(shoulder: 0, chest: 0, totalLength: 0, sleeveLength: 0),
            measurementRecords: size.measurements.map { measurement($0, ruler: ruler) },
            availabilityStatus: option.availability.rawValue,
            availabilityObservedAt: option.availability == .unknown ? nil : observedAt,
            availabilityValidUntil: option.availability == .unknown ? nil : observedAt.addingTimeInterval(300),
            availabilityEvidence: evidence
        )
    }

    private static func measurement(_ row: Store.Measurement, ruler: String?) -> ParsedMeasurement {
        let projection: (MeasurementCode, MeasurementDisplayKind, usedDiagram: Bool)
        switch (ruler, row.label) {
        case (_, "가슴둘레"):
            projection = (.chestCircumferenceGarment, .chest, false)
        case (_, "허리둘레") where ruler == pantsRuler:
            projection = (.waistCircumferenceGarment, .waist, false)
        case (_, "엉덩이둘레") where ruler == pantsRuler:
            projection = (.unknown, .hip, false)
        case (_, "어깨너비") where ruler.map(topRulers.contains) == true:
            projection = (.shoulderWidthSeamToSeam, .shoulder, true)
        case (_, "소매길이") where ruler.map(topRulers.contains) == true:
            projection = (.sleeveShoulderSeamToCuff, .sleeveLength, true)
        case (_, "총기장(인심)") where ruler == pantsRuler:
            projection = (.pantsInseamCrotchToHem, .totalLength, true)
        default:
            // Some charts say 밑단둘레 while the illustration says 밑단너비.
            // Keep the original measurement and leave the interpretation open.
            projection = (.unknown, .unknown, false)
        }
        return ParsedMeasurement(
            value: row.value, measurementCode: projection.0, displayKind: projection.1,
            methodSource: projection.usedDiagram ? verifiedDiagramSource : source,
            methodProfile: chartProfile + (ruler.map { ":" + $0 } ?? ""),
            inputSource: .importedSizeChart, mappingVersion: chartProfile, rawCode: row.label, rawLabel: row.label,
            rawValueText: row.sourceValue, evidenceLevel: .officialText,
            semanticStatus: projection.0 == .unknown ? .unknownDefinition : .mapped
        )
    }
}
