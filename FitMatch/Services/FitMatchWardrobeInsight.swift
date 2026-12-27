#if FITMATCH_QA
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
enum FitMatchWardrobeInsight {
    private static let maxObservations = 8

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    @Generable
    fileprivate struct Choice {
        @Guide(description: "The number of one supplied observation.", .range(1...8))
        var observation: Int
    }
    #endif

    /// Send aggregate facts to the local model. Keep garment and account identity,
    /// product labels, and all text generated for the UI outside the prompt.
    struct Evidence {
        let prompt: String
        fileprivate let briefings: [String]
        func briefing(for observation: Int) -> String? {
            guard (1...briefings.count).contains(observation) else { return nil }
            return briefings[observation - 1]
        }
    }

    static func analyze(_ snapshot: PersonalSizeSnapshot) async -> String? {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *), !Task.isCancelled,
              SystemLanguageModel.default.isAvailable, let evidence = evidence(for: snapshot)
        else { return nil }

        let session = LanguageModelSession(instructions: """
            Pick the single useful measurement observation for a shopping decision.
            Prefer a marked fit risk if the selected size differs meaningfully from the wardrobe.
            Otherwise prefer a measurement that agrees with most of the wardrobe and improves on
            the closest alternative. Consider the importance weight and how many garments agree.
            The size is already selected. Return only the number of a supplied observation.
            """)
        do {
            let response = try await session.respond(
                to: Prompt(evidence.prompt),
                generating: Choice.self,
                options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 48)
            )
            guard !Task.isCancelled else { return nil }
            return evidence.briefing(for: response.content.observation)
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    static func evidence(for snapshot: PersonalSizeSnapshot) -> Evidence? {
        guard let selected = snapshot.selection else { return nil }
        let used = snapshot.used
        guard !used.isEmpty else { return nil }
        let alternative = snapshot.results.filter { $0.id != selected.id }.min { $0.ranking < $1.ranking }
        var rows = ["Garments compared: \(used.count). Rated well fitting: \(used.filter { $0.comfort == .good }.count)."]
        var briefings: [String] = []
        let ordered = selected.metrics.sorted { lhs, rhs in
            if lhs.warning != rhs.warning { return lhs.warning }
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            return lhs.code < rhs.code
        }
        for metric in ordered where briefings.count < maxObservations {
            guard metric.title != "실측 항목", metric.weight.isFinite,
                  metric.step.isFinite, metric.step > 0 else { continue }
            let deltas = differences(for: metric, sizeID: selected.id, garments: used)
            guard !deltas.isEmpty, let min = deltas.min(), let max = deltas.max() else { continue }
            let larger = deltas.filter { $0 >= 0.01 }
            let smaller = deltas.filter { $0 <= -0.01 }
            let close = deltas.filter { abs($0) <= metric.step }.count
            let alternativeDeltas: [Double]
            if let alternative,
               let other = alternative.metrics.first(where: { $0.code == metric.code && $0.basis == metric.basis }) {
                alternativeDeltas = differences(for: other, sizeID: alternative.id, garments: used)
            } else {
                alternativeDeltas = []
            }
            let alternativeClose = alternativeDeltas.filter { abs($0) <= metric.step }.count
            let alternativeFact = alternativeDeltas.isEmpty ? "" : " Alternative within step \(alternativeClose)."
            rows.append("""
                \(briefings.count + 1). \(metric.code) weight \(metric.weight), risk \(metric.warning).
                Selected minus wardrobe, cm: min \(number(min)), max \(number(max)), \
                larger \(larger.count), smaller \(smaller.count), within step \(close).\(alternativeFact)
                """)
            let length = metric.code.contains("length") || ["outseam", "inseam", "front_rise"].contains(metric.code)
            let subject = "\(metric.title)\(metric.particle)"
            func comparison(_ count: Int) -> String {
                count == used.count ? "내 옷 \(count)벌보다" : "내 옷 \(used.count)벌 중 \(count)벌보다"
            }
            let wider = metric.code.contains("width") ? "넓어요" : "커요"
            let narrower = metric.code.contains("width") ? "좁아요" : "작아요"
            if larger.count > used.count / 2 {
                let delta = range(larger)
                briefings.append("\(comparison(larger.count)) \(subject) \(delta) 더 \(length ? "길어요" : wider).")
            } else if smaller.count > used.count / 2 {
                let delta = range(smaller.map(abs))
                briefings.append("\(comparison(smaller.count)) \(subject) \(delta) 더 \(length ? "짧아요" : narrower).")
            } else if close > 0 {
                briefings.append("비교한 옷 \(used.count)벌 중 \(close)벌과 \(metric.title) 차이가 \(number(metric.step))cm 이내예요.")
            } else {
                briefings.append("비교한 옷 \(used.count)벌과 \(metric.title) 차이가 최대 \(number(Swift.max(abs(min), abs(max))))cm예요.")
            }
        }
        guard briefings.count >= 2 else { return nil }
        return Evidence(prompt: rows.joined(separator: "\n"), briefings: briefings)
    }

    private static func differences(for metric: PersonalSizeSnapshot.Metric, sizeID: UUID,
                                    garments: [PersonalSizeSnapshot.Garment]) -> [Double] {
        var deltas: [Double] = []
        for garment in garments {
            let facts = garment.measurements.filter { $0.sizeId == sizeID && $0.code == metric.code }
            guard facts.count == 1, let fact = facts.first,
                  fact.unit == "cm", fact.basis == metric.basis, fact.target == metric.target,
                  fact.weight == metric.weight, fact.owned.isFinite, fact.owned > 0,
                  fact.target.isFinite, fact.target > 0,
                  fact.mode == "CANONICAL" || fact.mode == "SOURCE_NATIVE_OVERRIDE" else { return [] }
            deltas.append(fact.target - fact.owned)
        }
        return deltas
    }

    private static func range(_ magnitudes: [Double]) -> String {
        let low = number(magnitudes.min() ?? 0)
        let high = number(magnitudes.max() ?? 0)
        return low == high ? "\(low)cm" : "\(low)~\(high)cm"
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX")))
    }
}
#endif
