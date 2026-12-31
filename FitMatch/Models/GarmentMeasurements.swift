import Foundation

struct GarmentMeasurements: Codable, Equatable, Hashable {
    var shoulder: Double
    var chest: Double
    var totalLength: Double
    var sleeveLength: Double
    var upperAbdomen: Double = 0
    var upperWaist: Double = 0
    var waist: Double = 0
    var hip: Double = 0
    var thigh: Double = 0
    var rise: Double = 0
    var hem: Double = 0
    var footLength: Double = 0
    var underBust: Double = 0
    // Optional for pre-1.3 snapshots. Not a new manual entry field.
    var upperArmWidth: Double?

    var isEmpty: Bool {
        shoulder == 0 && chest == 0 && totalLength == 0 && sleeveLength == 0
            && upperAbdomen == 0 && upperWaist == 0 && waist == 0 && hip == 0 && thigh == 0
            && rise == 0 && hem == 0 && footLength == 0 && underBust == 0 && (upperArmWidth ?? 0) == 0
    }

    func distance(to other: GarmentMeasurements) -> Double {
        abs(shoulder - other.shoulder)
            + abs(chest - other.chest)
            + abs(totalLength - other.totalLength)
            + abs(sleeveLength - other.sleeveLength)
            + abs(upperAbdomen - other.upperAbdomen)
            + abs(upperWaist - other.upperWaist)
            + abs(waist - other.waist)
            + abs(hip - other.hip)
            + abs(thigh - other.thigh)
            + abs(rise - other.rise)
            + abs(hem - other.hem)
            + abs(footLength - other.footLength)
            + abs(underBust - other.underBust)
    }

    func value(for kind: MeasurementKind) -> Double {
        switch kind {
        case .shoulder: return shoulder
        case .chest: return chest
        case .totalLength: return totalLength
        case .sleeveLength: return sleeveLength
        case .upperAbdomen: return upperAbdomen
        case .upperWaist: return upperWaist
        case .waist: return waist
        case .hip: return hip
        case .thigh: return thigh
        case .rise: return rise
        case .hem: return hem
        case .footLength: return footLength
        case .underBust: return underBust
        case .upperArmWidth: return upperArmWidth ?? 0
        }
    }
}

enum MeasurementKind: String, CaseIterable, Identifiable, Codable, Hashable {
    case shoulder
    case chest
    case totalLength
    case sleeveLength
    case upperAbdomen
    case upperWaist
    case waist
    case hip
    case thigh
    case rise
    case hem
    case footLength
    case underBust
    case upperArmWidth

    var id: String { title }

    var title: String {
        switch self {
        case .shoulder: return "어깨너비"
        case .chest: return "가슴단면"
        case .totalLength: return "총장"
        case .sleeveLength: return "소매길이"
        case .upperAbdomen: return "복부단면"
        case .upperWaist: return "상의 허리단면"
        case .waist: return "허리단면"
        case .hip: return "엉덩이단면"
        case .thigh: return "허벅지단면"
        case .rise: return "밑위"
        case .hem: return "밑단단면"
        case .footLength: return "발길이"
        case .underBust: return "밑가슴단면"
        case .upperArmWidth: return "팔 너비"
        }
    }

    var placeholder: String {
        switch self {
        case .shoulder: return "48"
        case .chest: return "56"
        case .totalLength: return "70"
        case .sleeveLength: return "62"
        case .upperAbdomen: return "52"
        case .upperWaist: return "50"
        case .waist: return "39"
        case .hip: return "52"
        case .thigh: return "31"
        case .rise: return "29"
        case .hem: return "22"
        case .footLength: return "27"
        case .underBust: return "38"
        case .upperArmWidth: return ""
        }
    }
}

extension ClothingCategory {
    var measurementKinds: [MeasurementKind] {
        switch serviceGroup {
        case .top:
            return [.totalLength, .shoulder, .chest, .sleeveLength]
        case .outer:
            return [.totalLength, .shoulder, .chest, .sleeveLength, .hem]
        case .bottom:
            return [.totalLength, .waist, .hip, .thigh, .rise, .hem]
        case .dress:
            return [.shoulder, .chest, .totalLength, .sleeveLength, .waist, .hip]
        case .underwear:
            return [.chest, .totalLength, .waist, .hip]
        case .shoes:
            return [.footLength]
        case .accessory:
            return []
        case .other:
            return [.totalLength, .chest, .waist]
        case .pants, .shirt, .knit:
            return serviceGroup.measurementKinds
        }
    }

    func measurementKinds(detailCategory: ClosetDetailCategory, gender: UserGender) -> [MeasurementKind] {
        guard serviceGroup == .underwear else {
            return measurementKinds
        }

        switch detailCategory {
        case .underwear:
            // Generic provider buckets can contain undershirts as well as
            // lower-body underwear. Keep both structural axes available; the
            // imported measurement records decide which values are present.
            return [.chest, .totalLength, .waist, .hip]
        case .menBriefs, .menTrunks:
            return [.waist, .hip]
        case .menUndershirt:
            return [.chest, .totalLength]
        case .womenBra:
            return [.underBust, .chest]
        case .womenPanty:
            return [.waist, .hip]
        case .womenCamisole:
            return [.underBust, .chest, .totalLength]
        case .womenSlip:
            return [.underBust, .chest, .waist, .hip, .totalLength]
        case .socks:
            return [.footLength]
        default:
            switch gender {
            case .men:
                return [.waist, .hip]
            case .women:
                return [.underBust, .chest, .waist, .hip]
            case .kids, .baby, .unisex, .unknown:
                return [.waist, .hip]
            }
        }
    }

    func alternativeSizeSummaryKinds(
        detailCategory: ClosetDetailCategory,
        gender: UserGender
    ) -> [MeasurementKind] {
        switch serviceGroup {
        case .top:
            return [.shoulder, .chest, .totalLength, .sleeveLength]
        case .outer:
            return [.shoulder, .chest, .totalLength, .sleeveLength]
        case .bottom:
            return [.waist, .hip, .thigh, .totalLength]
        case .dress:
            return [.chest, .waist, .hip, .totalLength]
        case .underwear:
            return Array(
                measurementKinds(detailCategory: detailCategory, gender: gender)
                    .prefix(4)
            )
        case .shoes:
            return [.footLength]
        case .accessory:
            return []
        case .other:
            return Array(measurementKinds.prefix(4))
        case .pants, .shirt, .knit:
            return serviceGroup.alternativeSizeSummaryKinds(
                detailCategory: detailCategory,
                gender: gender
            )
        }
    }
}
