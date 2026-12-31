import Foundation

@MainActor
enum AndarParser {
    nonisolated static let source = "andar"
    nonisolated static let name = "안다르"
    nonisolated static let sharedChartVariant = "__shared_chart__"
    private static let chartProfile = "andar_product_size_cm_v1"
    private typealias Store = AndarStorefront

    // The retailer uses 소매기장 for neck-to-cuff raglan measurements too.
    // Only verified shoulder-seam diagrams can use the server's sleeve alias.
    private static let shoulderSeamDiagrams: Set<String> = [
        "/web/andar/img/detail/product/aofhz19_apfhz11_apfjt04_32/261014_2/images/size_info2.jpg",
        "/web/andar/img/detail/product/multi_link/261005/images/size_info5.jpg",
        "/web/andar/img/detail/product/ampjk09/251010/images/size_info2.jpg"
    ]

    static func parse(from url: URL, onProgress: (ProductAnalysisPhase) -> Void) async throws -> ParsedProductInfo {
        let html = try await Store.fetchProduct(from: url)
        let observedAt = Date()
        try Task.checkCancellation()
        onProgress(.loadingSizeChart)
        let product: Store.Product
        do {
            product = try Store.parseProduct(html, from: url)
        } catch Store.Failure.unitEvidenceRequired {
            let reference = try await Store.fetchProduct(from: Store.chartUnitReference)
            try Task.checkCancellation()
            product = try Store.parseProduct(html, from: url, unitReferenceHTML: reference)
        }
        try Task.checkCancellation()
        return try parsed(product: product, observedAt: observedAt)
    }

    static func parsed(product: AndarStorefront.Product, observedAt: Date = Date()) throws -> ParsedProductInfo {
        let selection: Store.Option? = if let selectedItemCode = product.selectedItemCode {
            product.options.first { $0.itemCode == selectedItemCode }
        } else {
            nil
        }
        if product.selectedItemCode != nil, selection == nil { throw Store.Failure.unverifiedSelection }
        let options = selection.map { selected in
            product.options.filter { $0.styleCode == selected.styleCode }
        } ?? product.options
        let charts = selection.map { selected in
            product.charts.filter { $0.length == selected.length }
        } ?? product.charts

        // Every official size must have an offer for this chart. A pack can
        // have a separate chart for white and offer 2XL in fewer colours.
        let styles = Dictionary(grouping: options, by: \.styleCode)
        guard !styles.isEmpty, !charts.isEmpty else { throw Store.Failure.unverifiedSizeChart }
        for chart in charts {
            let colors = Set(charts.filter { $0.length == chart.length }.compactMap(\.color))
            let matched = styles.values.filter { style in
                guard let option = style.first, option.length == chart.length else { return false }
                let specific = colors.contains(option.color) ? option.color : nil
                return specific == chart.color
            }
            let labels = Set(chart.sizes.map(\.label))
            guard !matched.isEmpty, Set(matched.flatMap { $0.map(\.size) }) == labels,
                  matched.allSatisfy({ style in
                      let offered = Set(style.map(\.size))
                      if !colors.isEmpty && chart.color == nil {
                          return offered == labels.subtracting(["2XL"]) || offered == labels
                      }
                      return offered == labels
                  }) else { throw Store.Failure.unverifiedSizeChart }
        }
        guard Set(charts.map(\.length)) == Set(options.map(\.length)) else {
            throw Store.Failure.unverifiedSizeChart
        }

        var metadata = ProductMetadata()
        metadata.styleNo = selection?.styleCode
        metadata.externalVariantID = selection?.styleCode ?? sharedChartVariant
        metadata.externalProductReference = product.groupID
        metadata.variantSelectionMethod = selection == nil ? "official_shared_chart" : "official_item_code"
        metadata.checkedColorName = selection?.color
        metadata.checkedSizeName = selection?.size
        metadata.currencyCode = selection?.price == nil ? nil : "KRW"
        metadata.finalPrice = selection?.price
        if let selected = selection, selected.availability != .unknown {
            let soldOut = selected.availability == .soldOut
            metadata.isOutOfStock = soldOut
            metadata.stockStatusRawValue = soldOut
                ? ProductStockStatus.outOfStock.rawValue : ProductStockStatus.inStock.rawValue
        }
        metadata.structuredFacts["andar_size_guide_audience"] = product.sizeGuideAudience
        metadata.structuredFacts["andar_category_audience"] = product.categoryAudience
        metadata.structuredFacts["andar_audience_evidence"] = product.audienceEvidence
        if let listing = product.categoryListing, !listing.isEmpty {
            metadata.structuredFacts["andar_category_listing"] = listing
        }
        if let count = product.bundleCount {
            metadata.structuredFacts["andar_repeated_garment_count"] = String(count)
        }
        if let audience = product.sizeGuideAudience ?? product.categoryAudience {
            if audience == "우먼즈" { metadata.genderCodes = ["WOMEN"] }
            if audience == "맨즈" { metadata.genderCodes = ["MEN"] }
        }
        metadata.structuredFacts["andar_chart_profile"] = chartProfile
        if let selection {
            metadata.structuredFacts["andar_item_code"] = selection.itemCode
            metadata.structuredFacts["andar_original_color"] = selection.originalColor
            if let axis = selection.length { metadata.structuredFacts[Store.chartAxisKey(axis)] = axis }
        }
        let unitEvidence = Set(charts.compactMap(\.unitEvidenceURL))
        if unitEvidence.count == 1 {
            metadata.structuredFacts["andar_chart_unit_reference"] = unitEvidence.first?.absoluteString
        }
        let diagrams = Set(charts.map(\.diagramURL))
        if diagrams.count == 1, let diagram = diagrams.first.flatMap({ $0 }) {
            metadata.structuredFacts["andar_diagram_url"] = diagram.absoluteString
        }

        let sizes = charts.flatMap { chart in
            chart.sizes.map { size in
                let option = selection == nil ? nil : options.first { $0.size == size.label }
                return parsedSize(size, chart: chart, option: option,
                                  includeLengthInLabel: selection == nil, observedAt: observedAt)
            }
        }
        guard Set(sizes.map { ParsedProductSizeNormalizer.normalizedSizeKey(for: $0.name) }).count == sizes.count
        else { throw Store.Failure.unverifiedSizeChart }

        return ParsedProductInfo(
            sourceURL: product.url, sourceType: .officialStore, sourceName: name, brandName: name,
            productName: product.name, category: .other, detailCategory: .other,
            sizes: sizes, productID: product.id, imageURLString: product.imageURL?.absoluteString,
            price: metadata.finalPrice, canonicalURLString: product.url.absoluteString,
            productTargetGender: UserGender.productTarget(from: metadata.genderCodes),
            productMetadata: metadata
        ).normalizedSizes().recordingParserProvenance(parserCode: source, parserVersion: "1")
    }

    // The same Korean label describes different band constructions. Retain
    // source identity by verifying the diagram, chart rows and closure axis.
    private static func braBandCode(for row: Store.Measurement, in chart: Store.Chart) -> MeasurementCode? {
        guard let diagram = chart.diagramURL, let labels = chart.sizes.first?.measurements.map(\.label) else {
            return nil
        }
        let path = diagram.path.precomposedStringWithCanonicalMapping
        let allDayBraDiagrams: Set<String> = [
            "/assets/images/브라(앞중심길이O,가슴너비x)_1787648753140.jpg",
            "/assets/images/브라(앞중심길이O,가슴너비x)_1768468665242.jpg"
        ]
        if diagram.host == "cdn.andar-publish.com", allDayBraDiagrams.contains(path) {
            if chart.length == "후크형", row.label == "밑단둘레 (후크제외)",
               labels == ["앞중심길이", row.label, "어깨끈 너비"] {
                return .andarBraBandHookExcluded
            }
            if chart.length == "노후크형", row.label == "밑단둘레",
               labels == ["앞중심길이", row.label, "어깨끈 너비"] {
                return .andarBraBandClosed
            }
        }

        guard chart.length == nil, row.label == "밑단둘레" else { return nil }
        let coverfitPath = "/web/andar/img/detail/product/aopib01/images/250908/size_info.jpg"
        if (diagram.host == "cafe24img.poxo.com" && path == "/andar01" + coverfitPath)
            || (isAndarPageHost(diagram.host) && path == coverfitPath) {
            return labels == ["앞중심길이", row.label, "어깨끈 너비"] ? .andarBraBandCoverfit : nil
        }
        if isAndarPageHost(diagram.host), path == "/web/andar/img/detail/product/aopib03/250527/images/size_info.jpg" {
            return labels == [row.label, "앞중심 높이", "어깨끈 너비", "어깨끈 길이", "후크 너비"]
                ? .andarBraBandOffshoulder : nil
        }
        return nil
    }

    private static func isAndarPageHost(_ host: String?) -> Bool {
        host == "andar.co.kr" || host == "www.andar.co.kr" || host == "m.andar.co.kr"
    }

    private static func parsedSize(
        _ size: Store.Size, chart: Store.Chart, option: Store.Option?,
        includeLengthInLabel: Bool, observedAt: Date
    ) -> ParsedProductSize {
        let label = includeLengthInLabel
            ? chart.label.map { size.label + " (" + $0 + ")" } ?? size.label
            : size.label
        let availability = option?.availability ?? .unknown
        let records = size.measurements.map { row in
            // Only the retailer's explicit garment circumferences get a
            // local method code. Other rows remain available as raw facts.
            let bandCode = braBandCode(for: row, in: chart)
            let projection: (MeasurementCode, MeasurementDisplayKind) = switch row.label {
            case "가슴둘레": (.chestCircumferenceGarment, .chest)
            case "허리둘레": (.waistCircumferenceGarment, .waist)
            default: bandCode.map { ($0, .hem) } ?? (.unknown, .unknown)
            }
            let verifiedSleeve = row.label == "소매기장"
                && chart.diagramURL.map { shoulderSeamDiagrams.contains($0.path) } == true
            return ParsedMeasurement(
                value: row.value, measurementCode: projection.0, displayKind: projection.1,
                methodSource: bandCode?.rawValue ?? (verifiedSleeve ? "andar_shoulder_seam" : source),
                methodProfile: chartProfile, inputSource: .importedSizeChart,
                mappingVersion: chartProfile, rawCode: row.label, rawLabel: row.label,
                rawValueText: row.sourceValue, evidenceLevel: .officialText,
                semanticStatus: projection.0 == .unknown ? .unknownDefinition : .mapped
            )
        }
        var evidence = ["source": source, "andar_chart_size": size.label]
        if let axis = chart.length { evidence[Store.chartAxisKey(axis)] = axis }
        evidence["andar_chart_color"] = chart.color
        if let option {
            evidence["item_code"] = option.itemCode
            evidence["sku"] = option.sku
            evidence["andar_purchase_size"] = option.originalSize
        }
        return ParsedProductSize(
            id: ParsedProductSize.stableID(for: label), name: label,
            measurements: GarmentMeasurements(shoulder: 0, chest: 0, totalLength: 0, sleeveLength: 0),
            measurementRecords: records,
            availabilityStatus: availability.rawValue,
            availabilityObservedAt: availability == .unknown ? nil : observedAt,
            availabilityValidUntil: availability == .unknown ? nil : observedAt.addingTimeInterval(300),
            availabilityEvidence: evidence
        )
    }
}
