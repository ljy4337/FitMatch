import Foundation

enum FitMatchFitHistoryGrouping {
    /// Group only a verified, unique association. A corrupt or ambiguous link
    /// leaves the original comparisons visible in their respective records.
    static func directToAnalysis(_ results: [FitMatchFitDecisionResult]) -> [UUID: UUID] {
        var owners: [UUID: Set<UUID>] = [:]
        for result in results {
            for direct in result.directRecordIds ?? [] where direct != result.id {
                owners[direct, default: []].insert(result.id)
            }
        }
        return owners.compactMapValues { matches in
            matches.count == 1 ? matches.first : nil
        }
    }
}
