import Foundation

/// Reuses arithmetic only. Every final comparison still validates its fresh
/// begin snapshot before consulting this cache. No permit or ownership is cached.
final class VNextAuthorizedScoreCache {
    #if targetEnvironment(simulator) && arch(x86_64)
    // Teardown has no main-actor work. Avoid the crashing Intel simulator
    // back-deployment thunk when the comparison sheet releases its model.
    nonisolated deinit {}
    #endif

    private struct Entry {
        let measurements: [VNextAuthorizedMeasurementDTO]
        let minimum: Int
        let result: MeasurementComparisonResult
    }
    private var entries: [Entry] = []
    private let engine = MeasurementComparisonEngine()
    private(set) var computationCount = 0

    func compare(_ measurements: [VNextAuthorizedMeasurementDTO], minimum: Int)
        -> MeasurementComparisonResult? {
        if let entry = entries.first(where: {
            $0.minimum == minimum && $0.measurements == measurements
        }) {
            return entry.result
        }
        guard let result = engine.compareAuthorizedEvidence(
            measurements, minimumComparableCount: minimum
        ) else { return nil }
        computationCount += 1
        if entries.count >= 512 { entries.removeFirst() }
        entries.append(Entry(measurements: measurements, minimum: minimum, result: result))
        return result
    }
}
