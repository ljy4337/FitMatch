import Foundation

enum MeasurementResolver {
    struct SourceDisplayRow: Identifiable {
        let id: String
        let title: String
        let value: Double
        let valueText: String
        let isCanonical: Bool
    }

    struct GarmentSnapshot {
        private let measurements: GarmentMeasurements
        private let recordsByDisplayKind: [MeasurementDisplayKind?: [GarmentMeasurementRecord]]

        fileprivate init(
            measurements: GarmentMeasurements,
            records: [GarmentMeasurementRecord]
        ) {
            self.measurements = measurements
            self.recordsByDisplayKind = Dictionary(grouping: records, by: \.displayKind)
        }

        func title(for kind: MeasurementKind) -> String {
            MeasurementResolver.title(
                for: kind,
                measurementCodes: records(for: kind)
                    .filter(\.isComparable)
                    .map(\.measurementCode)
            )
        }

        func value(
            for kind: MeasurementKind,
            requiredCode: MeasurementCode? = nil
        ) -> Double? {
            let kindRecords = records(for: kind)
            let mapped = kindRecords.filter {
                $0.isComparable && (requiredCode == nil || $0.measurementCode == requiredCode)
            }
            if requiredCode != nil {
                return mapped.count == 1 ? mapped[0].value : nil
            }
            if mapped.count == 1 { return mapped[0].value }
            if !kindRecords.isEmpty { return nil }
            let legacy = measurements.value(for: kind)
            return legacy.isFinite && legacy > 0 ? legacy : nil
        }

        private func records(for kind: MeasurementKind) -> [GarmentMeasurementRecord] {
            recordsByDisplayKind[MeasurementResolver.displayKind(for: kind)] ?? []
        }
    }

    static func snapshot(
        measurements: GarmentMeasurements,
        records: [GarmentMeasurementRecord]
    ) -> GarmentSnapshot {
        GarmentSnapshot(measurements: measurements, records: records)
    }

    static func sourceDisplayRows(
        records: [GarmentMeasurementRecord],
        includeAllRecords: Bool = false
    ) -> [SourceDisplayRow] {
        let eligibleRecords = includeAllRecords ? records : records.filter {
            $0.inputSourceRawValue == MeasurementInputSource.importedSizeChart.rawValue
                || $0.inputSourceRawValue == MeasurementInputSource.transcribedSizeChart.rawValue
        }
        // Canonical snapshots are a separate projection, not extra retailer
        // measurements. Preserve legacy canonical-only presentation when no
        // source facts exist, but never display both as retailer originals.
        let sourceRecords = eligibleRecords.filter { $0.methodSource != "fitmatch_vnext_snapshot" }
        let displayRecords = sourceRecords.isEmpty ? eligibleRecords : sourceRecords
        return displayRecords
            .filter { shouldShowSourceValue($0.value, methodSource: $0.methodSource) }
            .map {
                SourceDisplayRow(
                    id: $0.id.uuidString,
                    title: sourceDisplayTitle(
                        rawLabel: $0.rawLabel,
                        rawCode: $0.rawCode,
                        methodSource: $0.methodSource,
                        fallbackCode: $0.measurementCodeRawValue
                    ),
                    value: $0.value,
                    valueText: sourceValueText(
                        rawValueText: $0.rawValueText,
                        value: $0.value,
                        rawUnit: $0.unitRawValue,
                        methodSource: $0.methodSource
                    ),
                    isCanonical: $0.isComparable
                )
            }
    }

    /// Raw retailer facts are displayed independently from canonical
    /// projections.  This overload is used by linked-product registration,
    /// before a record is persisted as a Closet snapshot.
    static func sourceDisplayRows(
        records: [ParsedMeasurement]
    ) -> [SourceDisplayRow] {
        records.enumerated().filter {
            shouldShowSourceValue($0.element.value, methodSource: $0.element.methodSource)
        }.map { index, record in
            let rawCode = record.rawCode?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let identity = rawCode?.isEmpty == false
                ? rawCode!
                : record.measurementCode.rawValue
            return SourceDisplayRow(
                id: "parsed-\(index)-\(identity)",
                title: sourceDisplayTitle(
                    rawLabel: record.rawLabel,
                    rawCode: rawCode,
                    methodSource: record.methodSource,
                    fallbackCode: record.measurementCode.rawValue
                ),
                value: record.value,
                valueText: sourceValueText(
                    rawValueText: record.rawValueText,
                    value: record.value,
                    rawUnit: record.unitRawValue ?? record.unit.rawValue,
                    methodSource: record.methodSource
                ),
                isCanonical: record.value.isFinite && record.value > 0
                    && record.measurementCode != .unknown
                    && record.measurementCode != .legacyUnknown
                    && record.semanticStatus == .mapped
            )
        }
    }

    private static func sourceDisplayTitle(
        rawLabel: String,
        rawCode: String?,
        methodSource: String,
        fallbackCode: String
    ) -> String {
        let rawLabel = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let isProviderMachineCode = rawLabel == rawCode
            || rawLabel.hasPrefix("musinsa.")
            || rawLabel.hasPrefix("uniqlo.")
            || rawLabel.hasPrefix("zara.")
        if !rawLabel.isEmpty, !isProviderMachineCode {
            return rawLabel
        }
        if let rawCode,
           let providerTitle = providerDisplayTitle(
               rawCode: rawCode,
               methodSource: methodSource
           ) {
            return providerTitle
        }
        if !rawLabel.isEmpty { return rawLabel }
        if let rawCode, !rawCode.isEmpty { return rawCode }
        if !fallbackCode.isEmpty { return fallbackCode }
        return "실측"
    }

    private static func providerDisplayTitle(
        rawCode: String,
        methodSource: String
    ) -> String? {
        guard methodSource.localizedCaseInsensitiveContains("zara") else {
            return nil
        }
        return ZARAMeasurementPresentation.title(for: rawCode)
    }

    private static func shouldShowSourceValue(_ value: Double, methodSource: String) -> Bool {
        value.isFinite && (value > 0 || (methodSource == "musinsa" && value == 0))
    }

    private static func sourceValueText(
        rawValueText: String?,
        value: Double,
        rawUnit: String?,
        methodSource: String
    ) -> String {
        if methodSource == "musinsa" && value == 0 { return "-" }
        let raw = rawValueText?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = rawUnit?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let raw, !raw.isEmpty {
            let lower = raw.lowercased()
            if lower.contains("cm") || lower.contains("mm") || lower.contains("inch") || lower.contains("인치") {
                return raw
            }
            return unit.isEmpty ? raw : "\(raw) \(unit)"
        }
        let numeric = value.isFinite ? String(value) : "값 확인 필요"
        return unit.isEmpty ? numeric : "\(numeric) \(unit)"
    }

    private static func displayOrder(_ kind: MeasurementDisplayKind?) -> Int {
        MeasurementDisplayKind.allCases.firstIndex(of: kind ?? .unknown) ?? Int.max
    }

    static func title(
        for kind: MeasurementKind,
        records: [GarmentMeasurementRecord]
    ) -> String {
        title(
            for: kind,
            measurementCodes: records
                .filter { $0.displayKind == displayKind(for: kind) && $0.isComparable }
                .map(\.measurementCode)
        )
    }

    static func title(
        for kind: MeasurementKind,
        records: [ParsedMeasurement]
    ) -> String {
        title(
            for: kind,
            measurementCodes: records
                .filter {
                    $0.displayKind == displayKind(for: kind)
                        && $0.semanticStatus == .mapped
                        && $0.measurementCode != .unknown
                        && $0.measurementCode != .legacyUnknown
                }
                .map(\.measurementCode)
        )
    }

    static func value(
        for kind: MeasurementKind,
        measurements: GarmentMeasurements,
        records: [GarmentMeasurementRecord],
        requiredCode: MeasurementCode? = nil
    ) -> Double? {
        snapshot(measurements: measurements, records: records)
            .value(for: kind, requiredCode: requiredCode)
    }

    static func value(
        for kind: MeasurementKind,
        measurements: GarmentMeasurements,
        records: [ParsedMeasurement]
    ) -> Double? {
        let kindRecords = records.filter { $0.displayKind == displayKind(for: kind) }
        let mapped = kindRecords.filter {
            $0.value.isFinite && $0.value > 0
                && $0.measurementCode != .unknown
                && $0.measurementCode != .legacyUnknown
                && $0.semanticStatus == .mapped
        }
        if mapped.count == 1 { return mapped[0].value }
        if !kindRecords.isEmpty { return nil }
        let legacy = measurements.value(for: kind)
        return legacy.isFinite && legacy > 0 ? legacy : nil
    }

    static func displayKind(for kind: MeasurementKind) -> MeasurementDisplayKind {
        switch kind {
        case .shoulder: .shoulder
        case .chest: .chest
        case .totalLength: .totalLength
        case .sleeveLength: .sleeveLength
        case .upperAbdomen: .upperAbdomen
        case .upperWaist: .upperWaist
        case .waist: .waist
        case .hip: .hip
        case .thigh: .thigh
        case .rise: .rise
        case .hem: .hem
        case .footLength: .footLength
        case .underBust: .underBust
        case .upperArmWidth: .upperArmWidth
        }
    }

    private static func title(
        for kind: MeasurementKind,
        measurementCodes: [MeasurementCode]
    ) -> String {
        guard Set(measurementCodes).count == 1, let code = measurementCodes.first else {
            return kind.title
        }
        switch code {
        case .chestCircumferenceGarment:
            return "가슴둘레"
        case .waistCircumferenceGarment:
            return "허리둘레"
        case .sleeveCenterBackToCuff:
            return "화장"
        default:
            return kind.title
        }
    }
}

/// Retailer presentation labels stay outside canonical MeasurementCode
/// vocabulary.  They make official ZARA codes readable without granting a
/// mapping or comparison eligibility.
enum ZARAMeasurementPresentation {
    static func title(for rawCode: String) -> String? {
        switch rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "zone-name-chest": return "가슴 둘레"
        case "zone-name-front-length": return "앞면 길이"
        case "zone-name-sleeve-length": return "소매 길이"
        case "zone-name-back-width": return "등 너비"
        case "zone-name-arm-width": return "팔 너비"
        default: return nil
        }
    }
}
