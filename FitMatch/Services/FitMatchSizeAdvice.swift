#if FITMATCH_QA
import Foundation

/// A shopping decision for this request only. Never a direct-comparison
/// authorization, a replacement for an RPC receipt or a change to the closet.
struct FitMatchSizeAdvice {
    typealias Snapshot = PersonalSizeSnapshot
    typealias Item = Snapshot.Garment
    typealias Size = Snapshot.Size
    typealias Metric = Snapshot.Metric

    struct Axis: Identifiable {
        let code, basis: String
        let weight, step: Double
        let owned, target: Double
        var id: String { code }
        var delta: Double { target - owned }
        var title: String { Metric.title(for: code) }
        var difference: String { Metric.differenceSentence(code: code, delta: delta) }
        var risk: Bool { abs(delta) > step + 1e-6 }
    }

    struct Pick: Identifiable {
        let size: Size
        let items: [Item]
        let axes: [Axis]
        var id: UUID { size.id }
        var reason: String
        var caveat: String?
        var focus: String?
        var selectedAxis: Axis? { axes.first { $0.code == focus } ?? axes.first }
        var warning: Axis? {
            axes.filter(\.risk).max { abs($0.delta) / $0.step < abs($1.delta) / $1.step }
        }
        var distance: Double {
            let weights = axes.reduce(0) { $0 + $1.weight }
            return weights > 0 ? axes.reduce(0) { $0 + abs($1.delta) * $1.weight } / weights : .infinity
        }
        var answer: String {
            guard let axis = selectedAxis else { return reason }
            return reason + " " + axis.difference
        }
    }

    struct Answer: Identifiable {
        let title: String
        let itemID: UUID?
        let pick: Pick
        var id: UUID { pick.id }
    }

    struct Question {
        let title: String
        let note: String
        let answers: [Answer]
    }

    enum Action {
        case suggest(Pick)
        case ask(Question)
        case recover(String, String)
    }

    struct Plan {
        let snapshot: Snapshot
        let fallback: Action
        /// All eligible alternatives come from exactly the current approved table.
        /// An explicit conflicting preference is never delegated to a model.
        var options: [Pick] = []
        var usedFeedback = false
        var allowsRegistration = true

        func resolve(_ answer: UUID) -> Pick? {
            guard case .ask(let question) = fallback,
                  question.answers.filter({ $0.id == answer }).count == 1 else { return nil }
            return question.answers.first { $0.id == answer }?.pick
        }

        func focused(_ code: String) -> Pick? {
            guard !options.isEmpty else { return nil }
            let values = options.compactMap { pick -> (Pick, Double)? in
                guard let axis = pick.axes.first(where: { $0.code == code }) else { return nil }
                return (pick, abs(axis.delta))
            }
            guard values.count == options.count, let best = values.map(\.1).min() else { return nil }
            let tied = values.filter { abs($0.1 - best) < 1e-6 }
            guard tied.count == 1, var pick = tied.first?.0 else { return nil }
            pick.focus = code
            return pick
        }
    }

    private static let widths = ["chest_width", "chest_circumference", "waist_width",
                                 "waist_circumference", "hip_width", "hip_circumference"]
    private static let lengths = ["back_length", "total_length", "outseam", "source_total_length",
                                  "front_length_shoulder_to_hem"]
    private static let epsilon = 1e-6

    static func emptyTitle(_ code: String) -> String {
        guard let group = FitMatchComparisonGroup(rawValue: code) else { return "옷장에 비교할 옷이 없어요" }
        return "옷장에 \(group.displayName)\(group == .onePiece ? "이" : "가") 없어요"
    }

    /// The live service has already checked owner, product, variant, labels and
    /// the allowed raw facts against the exact candidate previews.
    static func plan(_ s: Snapshot, owner: UUID, outcomes: FitMatchPurchaseOutcome? = nil) -> Plan? {
        guard s.ownerId == owner, (try? s.validate(owner: owner)) != nil else { return nil }
        let group = FitMatchComparisonGroup(rawValue: s.groupCode)?.displayName ?? "옷"
        let presentation = PersonalSizePresentation(snapshot: s)
        func recover() -> Plan {
            if s.garments.isEmpty && (s.blocked ?? []).isEmpty {
                return Plan(snapshot: s, fallback: .recover(emptyTitle(s.groupCode),
                    "평소 잘 맞는 \(group) 한 벌을 등록하면 바로 비교할 수 있어요."))
            }
            let item = s.garments.count == 1 ? s.garments.first : nil
            let label = item.map { "옷장에 ‘\($0.caption)’이 있어요." } ?? "같은 종류의 옷을 살펴봤어요."
            let measurable = item.map { garment -> [String] in
                let ids = Set(s.sizes.map(\.id))
                return Dictionary(grouping: garment.measurements, by: \.code).compactMap { code, facts in
                    guard facts.count == ids.count, Set(facts.map(\.sizeId)) == ids,
                          Set(facts.map(\.basis)).count == 1, Set(facts.map(\.mode)).count == 1,
                          facts.allSatisfy({ $0.unit == "cm" && $0.target > 0 && $0.owned > 0 &&
                              !$0.basis.isEmpty && ["CANONICAL","SOURCE_NATIVE_OVERRIDE"].contains($0.mode) }),
                          Metric.title(for: code) != "실측 항목" else { return nil }
                    return Metric.title(for: code)
                }.sorted()
            } ?? []
            let why = measurable.isEmpty ? "같은 방법으로 잰 치수가 부족해요." :
                "공통으로 확인한 \(measurable.joined(separator: "·"))만으로는 사이즈를 구분하기 어려워요."
            let title: String
            switch s.groupCode {
            case "C", "D": title = "허리와 엉덩이 치수를 확인해 주세요"
            case "A", "B", "E": title = "가슴 치수와 기장을 확인해 주세요"
            default: title = "내 옷의 치수를 확인해 주세요"
            }
            return Plan(snapshot: s, fallback: .recover(title,
                label + " " + why + " " + presentation.requirement))
        }
        func single(_ pick: Pick) -> Plan {
            Plan(snapshot: s, fallback: .suggest(pick), options: [pick])
        }

        if let (hint, item, size) = s.verifiedDenimReference {
            let diffs = [("waist_width", hint.waistDelta), ("hip_width", hint.hipDelta), ("outseam", hint.lengthDelta)]
            let why = "‘\(item.caption)’ 기준으로 " + diffs.map { Metric.differenceSentence(code: $0.0, delta: $0.1) }.joined(separator: " ")
            return single(Pick(size: size, items: [item], axes: [], reason: why,
                               caveat: "허리와 엉덩이는 상품 둘레를 반으로 나눈 예상치예요."))
        }
        if let hint = s.validatedHint, let size = s.sizes.first(where: { $0.id == hint.sizeId }) {
            return single(Pick(size: size, items: s.garments.filter { hint.itemIds.contains($0.id) }, axes: [],
                               reason: presentation.explanation, caveat: presentation.heldSizeCaution))
        }
        if s.status == .noGarments { return recover() }
        if s.status == .directionOnly {
            return directional(s) ?? Plan(snapshot: s, fallback: .recover(
                "원하는 방향으로 바뀌는 치수가 없어요",
                "작거나 컸던 옷과 비교했지만 불편했던 부분이 나아질지 확인할 수 없어요. 잘 맞는 \(group) 한 벌을 추가해 주세요."))
        }

        let items: [Item]
        if !s.used.isEmpty {
            items = s.used
        } else {
            // Missing core means a limited estimate, never a normal receipt.
            let partial = s.garments.filter { item in
                s.excluded.contains { $0.id == item.id && $0.reason == "missing_core" } &&
                    (item.comfort == .good || item.comfort == nil) && !tableFor(s, items: [item]).isEmpty
            }
            let good = partial.filter { $0.comfort == .good }
            items = good.isEmpty ? partial : good
        }
        guard !items.isEmpty else { return recover() }
        // Where the server scored every row, use only those very same axes.
        let scoredCodes = s.results.first.map { Set($0.metrics.map(\.code)) }
        let table = tableFor(s, items: items, codes: scoredCodes)
        guard !table.isEmpty else { return s.selection == nil ? recover() : nil }
        let previous = try? (outcomes ?? .init()).preference(for: s, owner: owner, candidates: table)
        // A direct report about this exact product is stronger than an
        // inferred match. Do not re-save or rewrite the server receipt.
        if let previous, previous.exact, let avoided = previous.avoid,
           let old = table.first(where: { $0.id == avoided }) {
            return afterBadPurchase(s, old: old, table: table, previous: previous)
        }
        if let previous, previous.exact, let preferred = previous.prefer,
           preferred != s.selectedSizeId, var pick = table.first(where: { $0.id == preferred }) {
            pick.reason = previous.note
            return Plan(snapshot: s, fallback: .suggest(pick), options: [pick], usedFeedback: true)
        }
        if let selected = s.selection, var row = table.first(where: { $0.id == selected.id }) {
            row.reason = presentation.explanation
            return single(row)
        }

        // Per-garment votes, never one vote per measurement or per label.
        var votes = [UUID: [Item]]()
        for item in items {
            let pairs = tableFor(s, items: [item], codes: Set(table[0].axes.map(\.code)))
            if let best = uniqueMinimum(pairs) { votes[best.id, default: []].append(item) }
        }
        func supported(_ row: Pick, by members: [Item]) -> Pick? {
            guard !members.isEmpty, var pick = tableFor(s, items: members, codes: Set(row.axes.map(\.code)))
                .first(where: { $0.id == row.id }) else { return nil }
            if members.count < items.count {
                let rated = members.allSatisfy { $0.comfort == .good } ? "잘 맞는 옷" : "내 옷"
                pick.reason = "\(rated) \(items.count)벌 중 \(members.count)벌과 가장 가까워요."
            }
            return pick
        }
        let available = table
        if items.count > 1, let majority = available.first(where: { (votes[$0.id]?.count ?? 0) * 2 > items.count }),
           let supporters = votes[majority.id], let best = supported(majority, by: supporters) {
            return single(best)
        }

        let voted = available.filter { votes[$0.id] != nil }
        if voted.count > 1 {
            let distinctFits = Set(items.compactMap(\.fit))
            let byFit = distinctFits.count > 1 && items.allSatisfy { $0.fit != nil }
            let answers = voted.compactMap { row -> Answer? in
                guard let members = votes[row.id], var pick = supported(row, by: members) else { return nil }
                if byFit, let fit = members.first?.fit, members.allSatisfy({ $0.fit == fit }),
                   items.filter({ $0.fit == fit }).count == members.count {
                    pick.reason = "내 옷 중 \(fit.title)으로 입는 \(members.count)벌과 비교했어요."
                    return Answer(title: fit.title, itemID: nil, pick: pick)
                }
                guard let item = members.first else { return nil }
                let caption = members.count == 1 ? item.caption : "\(item.caption) 외 \(members.count - 1)벌"
                pick.reason = members.count == 1 ? "‘\(item.caption)’과 비교했어요." : "선택한 옷 \(members.count)벌과 비교했어요."
                return Answer(title: caption, itemID: item.id, pick: pick)
            }
            let fits = answers.allSatisfy { $0.itemID == nil }
            let spread = table[0].axes.contains { axis in
                let values = items.compactMap { item in item.measurements.first { $0.code == axis.code }?.owned }
                return (values.max() ?? 0) - (values.min() ?? 0) > axis.step + epsilon
            }
            if answers.count > 1, byFit || spread {
                return Plan(snapshot: s, fallback: .ask(Question(
                    title: fits ? "이번엔 어떤 핏으로 입으실래요?" : "어떤 옷처럼 입으실래요?",
                    note: fits ? "핏에 따라 맞는 사이즈가 달라요. 이번 쇼핑에만 반영할게요."
                        : "내 옷마다 실제 크기가 달라요. 원하는 느낌과 가까운 옷을 골라 주세요.",
                    answers: answers)))
            }
        }
        // A close trade-off (e.g. width versus length) may be resolved by
        // the model. Never suggest a dominated size or enlarge a known risk.
        guard let lowest = available.map(\.distance).min() else { return recover() }
        let tied = available.filter { abs($0.distance - lowest) < epsilon }
        let safe = available.filter { pick in
            !pick.axes.contains(where: \.risk) &&
                pick.distance <= lowest + epsilon + (pick.axes.map(\.step).min() ?? 0) / 2 &&
                !available.contains { other in
                    other.distance + epsilon < pick.distance &&
                    zip(other.axes, pick.axes).allSatisfy { abs($0.delta) <= abs($1.delta) + epsilon }
                }
        }
        // An observation on a *different* garment may settle an otherwise
        // close call. It cannot override the closet majority or explicit fit.
        if let previous, safe.count > 1 {
            let relevant = safe.filter { $0.id != previous.avoid && (previous.prefer == nil || $0.id == previous.prefer) }
            if relevant.count == 1, var pick = relevant.first {
                pick.reason = previous.note
                return Plan(snapshot: s, fallback: .suggest(pick), options: [pick], usedFeedback: true)
            }
        }
        let candidates = safe.count > 1 ? safe : tied
        if let best = uniqueMinimum(available) {
            var plan = single(best)
            if candidates.contains(where: { $0.id == best.id }) { plan.options = candidates }
            return plan
        }
        if tied.count > 1, let first = tied.first,
           tied.allSatisfy({ pick in zip(first.axes, pick.axes).allSatisfy { $0.target == $1.target } }) {
            return Plan(snapshot: s, fallback: .recover(
                "상품 사이즈표의 치수가 같아요",
                "가까운 사이즈가 \(tied.count)개인데 비교할 수 있는 치수가 모두 같아요. 쇼핑몰에서 다른 부위의 차이를 확인해 주세요."), allowsRegistration: false)
        }
        if let question = tradeoff(tied) {
            let differentPriorities = tied[0].axes.contains { axis in
                let gaps = tied.compactMap { $0.axes.first(where: { $0.code == axis.code }) }.map { abs($0.delta) }
                return (gaps.max() ?? 0) - (gaps.min() ?? 0) > epsilon
            }
            return Plan(snapshot: s, fallback: .ask(question),
                        options: differentPriorities ? safe : [])
        }
        return recover()
    }

    private static func afterBadPurchase(_ s: Snapshot, old: Pick, table: [Pick],
                                         previous: FitMatchPurchaseOutcome.Preference) -> Plan {
        let sign = previous.comfort == .small ? 1.0 : -1.0
        let candidates = table.filter { row in
            let changes = zip(row.axes, old.axes).map { (new, bought) in
                (new.target - bought.target) * sign
            }
            return row.id != old.id && changes.allSatisfy { $0 >= -epsilon } &&
                changes.contains { $0 > epsilon } && row.warning == nil
        }
        if var pick = uniqueMinimum(candidates),
           let change = zip(pick.axes, old.axes).first(where: { abs($0.target - $1.target) > epsilon }) {
            pick.reason = previous.note + " 그때보다 " +
                Metric.differenceSentence(code: change.0.code, delta: change.0.target - change.1.target)
            pick.caveat = "불편했던 부위는 구매 전에 확인해 주세요."
            return Plan(snapshot: s, fallback: .suggest(pick), usedFeedback: true)
        }
        return Plan(snapshot: s, fallback: .recover("이번엔 다른 상품을 권해요",
            previous.note + " 불편했던 점을 해결할 만한 다른 사이즈가 뚜렷하지 않아요."), usedFeedback: true, allowsRegistration: false)
    }

    private static func uniqueMinimum(_ picks: [Pick]) -> Pick? {
        guard let best = picks.map(\.distance).min() else { return nil }
        let nearest = picks.filter { abs($0.distance - best) < epsilon }
        return nearest.count == 1 ? nearest.first : nil
    }

    private static func tradeoff(_ tied: [Pick]) -> Question? {
        guard tied.count > 1, let first = tied.first else { return nil }
        for axis in first.axes {
            let pairs = tied.compactMap { pick -> (Pick, Axis)? in
                guard let value = pick.axes.first(where: { $0.code == axis.code }) else { return nil }
                return (pick, value)
            }
            guard let low = pairs.min(by: { $0.1.target < $1.1.target }),
                  let high = pairs.max(by: { $0.1.target < $1.1.target }),
                  high.1.target - low.1.target > epsilon,
                  pairs.filter({ $0.1.target == low.1.target }).count == 1,
                  pairs.filter({ $0.1.target == high.1.target }).count == 1 else { continue }
            let length = lengths.contains(axis.code) || axis.code.contains("length")
            let options = [low, high].map { row, value in
                var pick = row
                pick.focus = axis.code
                let smaller = value.target == low.1.target
                let style = length ? (smaller ? "조금 짧게" : "조금 길게") : (smaller ? "조금 더 딱 맞게" : "조금 더 여유 있게")
                return Answer(title: style, itemID: nil, pick: pick)
            }
            return Question(title: "어떻게 입고 싶으세요?", note: "실측이 비슷해서 \(axis.title) 차이로 고를 수 있어요.", answers: options)
        }
        return nil
    }

    /// Require one comparable fact across every size and every member.
    /// No missing entry gets zero distance. Never infer a conversion.
    static func tableFor(_ s: Snapshot, items: [Item], codes: Set<String>? = nil) -> [Pick] {
        guard let first = items.first, !s.sizes.isEmpty else { return [] }
        var bySize = [UUID: [Axis]]()
        let sizeIDs = Set(s.sizes.map(\.id))
        let ordered = Set(first.measurements.map(\.code)).sorted { lhs, rhs in
            let keys = widths + lengths
            return (keys.firstIndex(of: lhs) ?? keys.count, lhs) < (keys.firstIndex(of: rhs) ?? keys.count, rhs)
        }
        for code in ordered {
            guard codes?.contains(code) != false, Metric.title(for: code) != "실측 항목",
                  let seed = first.measurements.first(where: { $0.code == code }), seed.unit == "cm",
                  !seed.basis.isEmpty, ["CANONICAL","SOURCE_NATIVE_OVERRIDE"].contains(seed.mode),
                  !code.hasPrefix("source_") || seed.mode == "SOURCE_NATIVE_OVERRIDE",
                  seed.weight.isFinite, seed.weight > 0 else { continue }
            var values = [Double](), targets = [UUID: Double]()
            for item in items {
                let rows = item.measurements.filter { $0.code == code }
                guard rows.count == sizeIDs.count, Set(rows.map(\.sizeId)) == sizeIDs,
                      let owned = rows.first?.owned, owned.isFinite, owned > 0,
                      rows.allSatisfy({ row in
                          row.owned == owned && row.target.isFinite && row.target > 0 &&
                          row.weight == seed.weight && row.basis == seed.basis && row.mode == seed.mode &&
                          row.unit == "cm" && (targets[row.sizeId] == nil || targets[row.sizeId] == row.target)
                      }) else { break }
                values.append(owned)
                if targets.isEmpty { targets = Dictionary(uniqueKeysWithValues: rows.map { ($0.sizeId, $0.target) }) }
            }
            guard values.count == items.count else { continue }
            let t = targets.values.sorted()
            let gaps = zip(t.dropFirst(), t).map { $0 - $1 }.filter { $0 > 0 }
            let step = max(2, median(gaps) ?? 2)
            guard let center = median(values) else { continue }
            for (sizeID, target) in targets {
                bySize[sizeID, default: []].append(
                    Axis(code: code, basis: seed.basis, weight: seed.weight, step: step, owned: center, target: target))
            }
        }

        guard let axes = bySize.values.first else { return [] }
        let measured = Set(axes.map(\.code))
        if let codes, measured != codes { return [] }
        let pants = ["C","D"].contains(s.groupCode)
        let hasWaist = !measured.isDisjoint(with: widths[2...3])
        let hasHip = !measured.isDisjoint(with: widths[4...5])
        let hasChest = !measured.isDisjoint(with: widths[0...1])
        guard pants ? hasWaist || hasHip : hasChest || (["F","G"].contains(s.groupCode) && hasWaist) else { return [] }
        var missing = [String]()
        if pants && !hasWaist { missing.append("허리") }
        if pants && !hasHip { missing.append("엉덩이") }
        if s.groupCode == "E", !hasWaist && !hasHip { missing.append("허리와 엉덩이") }
        if measured.isDisjoint(with: lengths) { missing.append("기장") }
        let note = missing.isEmpty ? nil : "구매 전 \(missing.joined(separator: "·"))도 확인해 주세요. 측정 기준이 같지 않거나 치수가 빠져 있어요."
        let basis = items.count == 1 ? "‘\(first.caption)’" : (items.allSatisfy { $0.comfort == .good }
            ? "잘 맞는 옷 \(items.count)벌" : "내 옷 \(items.count)벌")
        return s.sizes.compactMap { size in
            guard let axes = bySize[size.id] else { return nil }
            return Pick(size: size, items: items, axes: axes, reason: "\(basis) 기준이에요.", caveat: note)
        }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return (sorted[(values.count - 1) / 2] + sorted[values.count / 2]) / 2
    }

    /// Each answer must have a real, strictly different measurement in the
    /// requested direction. No fixed cm offset, implicit size step or body guess.
    private static func directional(_ s: Snapshot) -> Plan? {
        var answers = [Answer]()
        for comfort in [FitMatchWearComfort.small, .large] {
            let items = s.garments.filter { $0.comfort == comfort }
            let table = tableFor(s, items: items)
            guard let sample = table.first else { continue }
            for axis in sample.axes where widths.contains(axis.code) || lengths.contains(axis.code)
                || ["thigh_width","shoulder_width","sleeve_length","inseam"].contains(axis.code) {
                let values = items.compactMap { $0.measurements.first { $0.code == axis.code }?.owned }
                guard let bound = comfort == .small ? values.max() : values.min() else { continue }
                let eligible = table.compactMap { row -> (Pick, Double)? in
                    guard let candidate = row.axes.first(where: { $0.code == axis.code }) else { return nil }
                    let gain = (candidate.target - bound) * (comfort == .small ? 1 : -1)
                    return gain > epsilon ? (row, gain) : nil
                }
                guard let gap = eligible.map(\.1).min() else { continue }
                let best = eligible.filter { abs($0.1 - gap) < epsilon }.map(\.0)
                guard var pick = uniqueMinimum(best), !answers.contains(where: { $0.id == pick.id }) else { continue }
                pick.focus = axis.code
                let label = comfort == .small ? "작았던" : "컸던"
                let whereFrom = items.count == 1 ? "‘\(items[0].caption)’" : "옷 \(items.count)벌"
                pick.reason = "\(label) \(whereFrom) 기준이에요."
                let action = lengths.contains(axis.code) || axis.code.contains("length") || axis.code == "inseam"
                    ? (comfort == .small ? "더 길게" : "더 짧게")
                    : (comfort == .small ? "더 여유 있게" : "더 좁게")
                answers.append(Answer(title: "\(axis.title) \(action)", itemID: nil, pick: pick))
            }
        }
        guard let first = answers.first else { return nil }
        if answers.count == 1 {
            // Preserve the only confirmed direction. Another dimension may
            // have been uncomfortable, so don't state that the new fit is certain.
            var pick = first.pick
            if pick.caveat == nil { pick.caveat = "불편했던 부위가 다르면 핏이 달라질 수 있어요." }
            return Plan(snapshot: s, fallback: .suggest(pick))
        }
        return Plan(snapshot: s, fallback: .ask(Question(title: "어디가 불편했나요?",
            note: "부위마다 알맞은 사이즈가 달라요. 가장 바꾸고 싶은 곳을 골라 주세요.", answers: answers)))
    }
}
#endif
