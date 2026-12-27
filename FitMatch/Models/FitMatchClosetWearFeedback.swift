import Foundation

nonisolated enum FitMatchWearComfort: String, CaseIterable, Codable, Sendable {
    case small, good, large

    var title: String {
        switch self {
        case .small: "작아요"
        case .good: "잘 맞아요"
        case .large: "커요"
        }
    }
}

nonisolated enum FitMatchWearFit: String, CaseIterable, Codable, Sendable {
    case slim, regular, over
    case semiOver = "semi_over"

    static var allCases: [Self] { [.slim, .regular, .semiOver, .over] }

    var title: String {
        switch self {
        case .slim: "슬림핏"
        case .regular: "정핏"
        case .semiOver: "세미오버핏"
        case .over: "오버핏"
        }
    }
}

nonisolated struct FitMatchClosetWearFeedback: Equatable, Sendable {
    var comfort: FitMatchWearComfort?
    var fit: FitMatchWearFit?

    func changes(from previous: Self = .init()) -> FitMatchClosetWearFeedbackUpdate {
        .init(
            comfort: comfort,
            fit: fit,
            changesComfort: comfort != previous.comfort,
            changesFit: fit != previous.fit
        )
    }
}

/// JSON null clears a field. Omission leaves that field unchanged.
nonisolated struct FitMatchClosetWearFeedbackUpdate: Encodable, Equatable, Sendable {
    let comfort: FitMatchWearComfort?
    let fit: FitMatchWearFit?
    let changesComfort: Bool
    let changesFit: Bool

    static let unchanged = Self(comfort: nil, fit: nil, changesComfort: false, changesFit: false)
    var isEmpty: Bool { !changesComfort && !changesFit }

    func matches(_ feedback: FitMatchClosetWearFeedback) -> Bool {
        (!changesComfort || comfort == feedback.comfort) && (!changesFit || fit == feedback.fit)
    }

    enum CodingKeys: String, CodingKey {
        case comfort = "wear_comfort"
        case fit = "wear_fit"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if changesComfort { try container.encode(comfort, forKey: .comfort) }
        if changesFit { try container.encode(fit, forKey: .fit) }
    }
}
