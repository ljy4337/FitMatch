import Foundation

extension Product {
    /// A restored SSF, Andar or TopTen Closet item has server variant/size UUIDs but no retailer
    /// variant key. Resolve the product by its verified URL and product key only.
    /// The coordinator checks the exact server variant and size on read-back.
    /// This request cannot supply a missing retailer observation.
    func fitMatchClosetReferenceRequest() -> FitMatchProductResolutionRequest? {
        guard let facts = fitMatchParsedRetailerFacts() else { return nil }
        guard facts.productMetadata.externalVariantID == nil,
              facts.sourceName == EightSecondsParser.name || facts.sourceName == AndarParser.name
                || facts.sourceName == TopTenParser.name else {
            return facts.fitMatchDatabaseResolutionRequest()
        }
        guard let key = facts.productID,
              !facts.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let source: String
        if facts.sourceName == TopTenParser.name {
            guard FitMatchProductURLRouting.topTenProductID(facts.sourceURL) == key else { return nil }
            source = TopTenParser.source
        } else if facts.sourceName == AndarParser.name {
            guard FitMatchProductURLRouting.andarProductID(facts.sourceURL) == key else { return nil }
            source = AndarParser.source
        } else {
            guard FitMatchProductURLRouting.eightSecondsProductID(facts.sourceURL) == key else { return nil }
            source = EightSecondsParser.source
        }
        return FitMatchProductResolutionRequest(source: source,
            externalProductID: key, productName: facts.productName, sourceCategoryPath: facts.sourceCategoryPath,
            audience: FitMatchCanonicalAudience.code(from: facts.productMetadata.genderCodes),
            sourceCategoryCodes: nil)
    }

    /// Recreates the retailer-fact envelope needed by the existing v4 runtime
    /// from a sourced SwiftData product. It deliberately carries stored facts
    /// only; no local canonical classification is promoted as retailer truth.
    func fitMatchDatabaseResolutionRequest() -> FitMatchProductResolutionRequest? {
        fitMatchParsedRetailerFacts()?.fitMatchDatabaseResolutionRequest()
    }

    func fitMatchProductObservationRequest(
        observedAt: Date = Date()
    ) -> FitMatchProductObservationRequest? {
        fitMatchParsedRetailerFacts()?.fitMatchProductObservationRequest(observedAt: observedAt)
    }

    /// Reuses only persisted retailer facts for a History recompare when the
    /// immutable History projection did not retain a browser URL.  The server
    /// still resolves current authority; this never derives a URL or local
    /// classification from historical meaning.
    func fitMatchStoredRetailerFactsForRecompare() -> ParsedProductInfo? {
        fitMatchParsedRetailerFacts()
    }

    private func fitMatchParsedRetailerFacts() -> ParsedProductInfo? {
        // A restored comparison contains approved comparison evidence, not
        // the retailer's original variant/size/measurement observation.
        // Require a fresh link import instead of submitting that projection
        // as retailer facts (including a fabricated default variant).
        guard canonicalSourceIdentity?.hasPrefix("fitmatch_vnext_history") != true else {
            return nil
        }
        guard let externalProductID = productCode?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !externalProductID.isEmpty else { return nil }

        // A hydrated History projection can retain the stable retailer code
        // while an older local label is no longer the canonical Korean
        // presentation string.  Reuse that stored source fact only to route
        // the existing server resolver; it does not derive any classification
        // or browser URL from the historical Product.
        let resolutionSourceName: String
        switch sourcePlatformCode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "uniqlo":
            resolutionSourceName = "유니클로 공식몰"
        case "musinsa":
            resolutionSourceName = "무신사"
        case "topten":
            resolutionSourceName = TopTenParser.name
        case "andar":
            resolutionSourceName = AndarParser.name
        case "eight_seconds":
            resolutionSourceName = "에잇세컨즈"
        case "zara":
            resolutionSourceName = "ZARA 공식몰"
        default:
            resolutionSourceName = sourceName
        }

        let sourceURL = sourceURLString.flatMap(URL.init(string:))
            ?? URL(string: "https://fitmatch.invalid/products/\(externalProductID)")!
        let parsedSizes = sizes.map { size in
            ParsedProductSize(
                id: size.id,
                name: size.name,
                measurements: size.measurements,
                measurementRecords: size.measurementRecords.map { record in
                    ParsedMeasurement(
                        value: record.value,
                        unit: MeasurementUnit(rawValue: record.unitRawValue) ?? .centimeter,
                        unitRawValue: record.unitRawValue,
                        measurementCode: record.measurementCode,
                        displayKind: record.displayKind ?? .unknown,
                        methodSource: record.methodSource,
                        methodProfile: record.methodProfile,
                        inputSource: MeasurementInputSource(rawValue: record.inputSourceRawValue)
                            ?? .importedSizeChart,
                        standardVersion: record.standardVersion,
                        mappingVersion: record.mappingVersion,
                        rawCode: record.rawCode,
                        rawLabel: record.rawLabel,
                        rawInfo: record.rawInfo,
                        rawValueText: record.rawValueText,
                        evidenceLevel: MeasurementEvidenceLevel(
                            rawValue: record.evidenceLevelRawValue
                        ) ?? .unknown,
                        semanticStatus: record.semanticStatus,
                        canonicalMeasurementCode: record.measurementCodeRawValue
                    )
                }
            )
        }
        let persistedRetailerFacts = FitMatchStoredRetailerFacts.decode(labelNames)
        var storedStructuredFacts = persistedRetailerFacts.structuredFacts
        if !persistedRetailerFacts.hasVersionedPayload,
           resolutionSourceName.localizedCaseInsensitiveContains("zara")
            || resolutionSourceName.localizedCaseInsensitiveContains("자라") {
            let zaraFacts = [
                "section": categoryDepth1Code,
                "family": categoryDepth2Name,
                "subfamily": categoryDepth3Name
            ]
            for (key, rawValue) in zaraFacts {
                guard let value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty else { continue }
                storedStructuredFacts[key] = value
            }
        }
        let metadata = ProductMetadata(
            styleNo: styleNo,
            externalVariantID: persistedRetailerFacts.externalVariantID,
            externalProductReference: nil,
            variantSelectionMethod: nil,
            variantSelectionConfidence: nil,
            categoryMappingPolicyVersion: nil,
            englishName: englishName,
            brandCode: brandCode,
            brandEnglishName: brandEnglishName,
            brandLogoImageURLString: brandLogoImageURLString,
            brandNationName: brandNationName,
            sourceCategoryPath: sourceCategoryPath,
            sourceCategoryDepth1: sourceCategoryDepth1,
            sourceCategoryDepth2: sourceCategoryDepth2,
            sourceCategoryDepth3: sourceCategoryDepth3,
            sourceCategoryDepth4: sourceCategoryDepth4,
            baseCategoryFullPath: baseCategoryFullPath,
            categoryDepth1Code: categoryDepth1Code,
            categoryDepth1Name: categoryDepth1Name,
            categoryDepth2Code: categoryDepth2Code,
            categoryDepth2Name: categoryDepth2Name,
            categoryDepth3Code: categoryDepth3Code,
            categoryDepth3Name: categoryDepth3Name,
            categoryDepth4Code: categoryDepth4Code,
            categoryDepth4Name: categoryDepth4Name,
            structuredFacts: storedStructuredFacts,
            sizeType: sizeType,
            genderCodes: genderCodes.split(separator: ",").map(String.init),
            labelNames: persistedRetailerFacts.labelNames,
            imageURLStrings: imageURLStrings.split(whereSeparator: \.isNewline).map(String.init),
            normalPrice: normalPrice,
            salePrice: salePrice,
            finalPrice: finalPrice,
            currencyCode: currencyCode,
            discountRate: discountRate,
            isSale: isSale,
            isOutOfStock: isOutOfStock,
            stockStatusRawValue: stockStatusRawValue,
            isRestock: isRestock,
            isSoonOutOfStock: isSoonOutOfStock,
            isLimitedQuantity: isLimitedQuantity,
            reviewCount: reviewCount,
            reviewSatisfactionScore: reviewSatisfactionScore,
            seasonYear: seasonYear,
            season: season,
            checkedColorName: checkedColorName,
            checkedSizeName: checkedSizeName
        )
        let storedDetailCategory: ClosetDetailCategory
        if let normalizedProductTypeCode {
            storedDetailCategory = ClosetDetailCategory.fromTaxonomyCode(
                normalizedProductTypeCode
            )
        } else {
            storedDetailCategory = .other
        }
        return ParsedProductInfo(
            sourceURL: sourceURL,
            sourceType: sourceType,
            sourceName: resolutionSourceName,
            brandName: brand?.name ?? resolutionSourceName,
            productName: name,
            category: category,
            detailCategory: storedDetailCategory,
            sizes: parsedSizes,
            productID: externalProductID,
            imageURLString: imageURLString,
            price: finalPrice ?? salePrice ?? normalPrice,
            canonicalURLString: sourceURLString,
            sourceCategoryPath: sourceCategoryPath,
            sourceCategoryDepth1: sourceCategoryDepth1,
            sourceCategoryDepth2: sourceCategoryDepth2,
            sourceCategoryDepth3: sourceCategoryDepth3,
            sourceCategoryDepth4: sourceCategoryDepth4,
            productTargetGender: productTargetGender,
            productMetadata: metadata,
            measurementAvailability: sizes.isEmpty ? .unavailable : .actualMeasurements,
            parserProvenance: ProductParserProvenance(
                parserCode: "swiftdata_replay",
                parserVersion: "ios-server-authority-v1",
                fieldSources: [
                    "product_id": "stored_retailer_fact",
                    "product_name": "stored_retailer_fact",
                    "source_category_path": "stored_retailer_fact",
                    "source_category_codes": "stored_retailer_fact",
                    "sizes": "stored_retailer_fact"
                ]
            )
        )
    }
}
