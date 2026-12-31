import Foundation

/// A presentation of one validated recommendation. Changing the column never
/// changes the original decision, creates a comparison, or chooses a garment.
struct FitMatchSizeGuide {
    typealias Pick = FitMatchSizeAdvice.Pick
    typealias Axis = FitMatchSizeAdvice.Axis
    typealias Garment = PersonalSizeSnapshot.Garment
    let snapshot: PersonalSizeSnapshot
    let choice: Pick
    let table: [Pick]
    let codes: [String]
    let measurements: [UUID: [String: Double]]
    let usedFeedback: Bool
    let isAI: Bool
    let hold: Bool
    let tryOn: Bool

    init?(_ result: PersonalSizeSnapshot, decision: FitMatchShoppingDecision) {
        guard decision.belongs(to: result), let choice = decision.pick, !choice.axes.isEmpty,
              !choice.items.isEmpty else { return nil }
        let codes = Set(choice.axes.map(\.code))
        guard codes.count == choice.axes.count,
              Set(choice.items.map(\.id)).count == choice.items.count else { return nil }
        let table = FitMatchSizeAdvice.tableFor(result, items: choice.items, codes: codes)
        guard table.count == result.sizes.count, let selected = table.first(where: { $0.id == choice.id }),
              selected.axes.allSatisfy({ axis in
                  choice.axes.contains { $0.code == axis.code && $0.basis == axis.basis &&
                      $0.target == axis.target && $0.owned == axis.owned }
              }) else { return nil }
        // tableFor has verified one common unit, basis, mode, weight and
        // target per axis across every garment and every size.
        var values: [UUID: [String: Double]] = [:]
        for item in choice.items {
            let rows = item.measurements.filter { $0.sizeId == choice.id && codes.contains($0.code) }
            guard rows.count == codes.count, Set(rows.map(\.code)) == codes else { return nil }
            values[item.id] = Dictionary(uniqueKeysWithValues: rows.map { ($0.code, $0.owned) })
        }
        let priority = ["C", "D"].contains(result.groupCode)
            ? ["waist_width", "waist_circumference", "hip_width", "hip_circumference"]
            : ["chest_width", "chest_circumference", "shoulder_width"]
        let order = priority + ["total_length", "source_total_length", "back_length",
                                "front_length_shoulder_to_hem", "outseam"]
        self.snapshot = result
        self.choice = choice
        self.table = table
        self.measurements = values
        self.codes = order.filter(codes.contains) + choice.axes.map(\.code).filter { !order.contains($0) }
        usedFeedback = decision.plan.usedFeedback
        isAI = decision.origin == .openAI
        hold = decision.hold
        tryOn = decision.tryOn
    }

    var hasGoodFit: Bool { choice.items.allSatisfy { $0.comfort == .good } }
    var recommends: Bool {
        if isAI { return !hold }
        return hasGoodFit && snapshot.status != .largeDifference && choice.warning == nil && choice.caveat == nil
    }

    func axes(_ row: Pick) -> [Axis] {
        codes.compactMap { key in row.axes.first { $0.code == key } }
    }

    func heading(for row: Pick, stock: FitMatchDiscovery.Stock) -> String {
        let size = row.size.label
        if hold && row.id == choice.id { return "이번에는 구매를 보류하세요" }
        if stock == .soldOut { return "\(size) 사이즈는 품절이에요" }
        if stock == .stopped { return "\(size) 사이즈는 판매가 중지됐어요" }
        guard row.id == choice.id else { return "\(size) 사이즈를 보고 있어요" }
        if isAI { return "\(size) 사이즈를 추천해요" }
        if snapshot.status == .largeDifference { return "이 상품은 구매를 보류하세요" }
        let validated = PersonalSizePresentation(snapshot: snapshot)
        if validated.selection?.id == row.id, row.caveat == nil, !usedFeedback {
            return validated.purchaseTitle
        }
        if recommends { return "\(size) 사이즈를 추천해요" }
        if row.caveat != nil { return "\(size) 사이즈가 후보예요" }
        return "실측 기준, \(size)부터 입어 보세요"
    }

    func purchaseCheck(for row: Pick, kind: String, stock: FitMatchDiscovery.Stock) -> String? {
        if hold, row.id == choice.id, let focus = choice.selectedAxis {
            if abs(focus.delta) < 0.000001 {
                return "\(row.size.label)의 \(focus.title)\(focus.topic) 내 옷 기준과 같아요. 비교한 실측만으로는 구매할 사이즈를 정하기 어려워요."
            }
            let direction = Self.direction(focus.code, focus.delta > 0)
            return "확인한 \(row.size.label)의 \(focus.title)\(focus.topic) 내 옷 기준보다 \(abs(focus.delta).cm)cm \(direction). 이 치수만으로 구매를 결정하기 어려워요."
        }
        guard let risk = row.warning else { return nil }
        let count = row.items.count
        let basis = count == 1 ? "내 \(kind) 한 벌" : "내 \(kind) \(count)벌의 중앙값"
        let direction = Self.direction(risk.code, risk.delta > 0)
        let comparison = "\(risk.title)\(risk.topic) \(risk.target.cm)cm로 \(basis)보다 \(abs(risk.delta).cm)cm \(direction)."
        guard stock != .soldOut, stock != .stopped, snapshot.status != .largeDifference else {
            return comparison
        }
        if risk.code == "shoulder_width", row.id == snapshot.selection?.id,
           let caution = snapshot.shoulderCaution { return caution }
        if risk.code == "shoulder_width", risk.delta < 0 {
            let shoulders = measurements.values.compactMap { $0[risk.code] }
            if count > 1, shoulders.count == count, let smallest = shoulders.min(), risk.target < smallest {
                return "어깨너비가 \(risk.target.cm)cm예요. 내 \(kind) \(count)벌 중 가장 좁은 옷보다도 \((smallest - risk.target).cm)cm 좁아요."
            }
        }
        return comparison
    }

    private static func particle(_ value: String) -> String {
        guard let last = value.uppercased().last else { return " 사이즈는" }
        if ["M", "L"].contains(last) { return "은" }
        return last == "S" ? "는" : " 사이즈는"
    }

    private struct Gap {
        let distance: Double
        let above: Bool
        let description: String
    }

    private func gap(for axis: Axis) -> Gap? {
        let values = measurements.values.compactMap { $0[axis.code] }
        guard let lo = values.min(), let hi = values.max() else { return nil }
        let above = axis.target > hi
        let distance = max(0, lo - axis.target, axis.target - hi)
        guard distance > 0.000001 else {
            return Gap(distance: 0, above: false, description: lo == hi ? "같아요" : "비슷해요")
        }
        let far = max(abs(axis.target - lo), abs(axis.target - hi))
        let amount = (far - distance < 0.000001 ? distance.cm : "\(distance.cm)~\(far.cm)") + "cm"
        return Gap(distance: distance, above: above, description: amount + " " + Self.direction(axis.code, above))
    }

    private static func direction(_ code: String, _ above: Bool) -> String {
        if code.contains("length") || code.contains("seam") || code.contains("rise") {
            return above ? "길어요" : "짧아요"
        }
        if code.hasSuffix("_width") { return above ? "넓어요" : "좁아요" }
        return above ? "커요" : "작아요"
    }

    private func highlights(_ row: Pick) -> [Axis] {
        let all = axes(row)
        guard let width = all.first else { return [] }
        let focused = choice.warning == nil
            ? all.first { $0.code == choice.focus && $0.code != width.code } : nil
        let other = focused ?? all.dropFirst().first { $0.code.contains("length") || $0.code == "outseam" }
            ?? all.dropFirst().first
        return [width, other].compactMap { $0 }
    }

    func insight(for row: Pick, kind: String) -> String {
        let relevant = highlights(row)
        let count = choice.items.count
        let basis = hasGoodFit ? "잘 맞는 \(kind)" : "내 \(kind)"
        guard let first = relevant.first, let difference = gap(for: first) else { return row.answer }
        let opening: String
        if let second = relevant.dropFirst().first, let change = gap(for: second),
           count > 1, difference.distance == 0, change.distance == 0,
           choice.warning != nil {
            return "\(first.title)·\(second.title)\(second.topic) 내 \(kind) \(count)벌의 실측 범위에 들어요."
        }
        if count == 2, hasGoodFit, difference.distance == 0, first.target == first.owned,
           Set(measurements.values.compactMap({ $0[first.code] })).count == 2 {
            opening = "\(first.title)\(first.topic) 잘 맞는 \(kind) 두 벌의 중간이에요."
        } else {
            let subject = difference.distance > 0 ? "보다" : "과"
            opening = "\(basis) \(count)벌\(subject) \(first.title)\(first.subject) \(difference.description)."
        }
        guard relevant.count > 1, let second = relevant.last, let change = gap(for: second) else { return opening }
        let comparison = count == 2 && change.distance > 0 ? "두 벌보다 " : ""
        return "\(opening) \(second.title)\(second.topic) \(comparison)\(change.description)."
    }

    var summary: String? {
        guard recommends else { return nil }
        let all = highlights(choice)
        guard let axis = all.first(where: { (gap(for: $0)?.distance ?? 0) > 0 }) ?? all.first,
              let delta = gap(for: axis) else { return nil }
        return "\(choice.size.label) 사이즈 · \(axis.title) \(delta.description)"
    }

    /// A try-on candidate requires an adjacent verified size that gains
    /// room or closeness on one axis at the expense of another.
    func tryOnTradeoff(excluding unavailable: Set<UUID>) -> String? {
        guard tryOn, !unavailable.contains(choice.id),
              let index = table.firstIndex(where: { $0.id == choice.id }) else { return nil }
        let adjacent = [index - 1, index + 1].filter { table.indices.contains($0) }
            .map { table[$0] }
            .filter { !unavailable.contains($0.id) }
        let ordered = axes(choice)
        for other in adjacent {
            let differences = ordered.compactMap { axis -> (axis: Axis, other: Axis, delta: Double)? in
                guard let base = other.axes.first(where: { $0.code == axis.code }),
                      abs(axis.target - base.target) > 0.000001 else { return nil }
                return (axis, base, axis.target - base.target)
            }
            let improvements = differences.filter { abs($0.axis.delta) < abs($0.other.delta) }
            guard let gain = improvements.first(where: { $0.axis.code == choice.focus }) ?? improvements.first,
                  let cost = differences.first(where: { abs($0.axis.delta) > abs($0.other.delta) }) else { continue }
            let first = Self.direction(gain.axis.code, gain.delta > 0)
            let second = Self.direction(cost.axis.code, cost.delta > 0)
            return "\(other.size.label)보다 \(gain.axis.title)\(gain.axis.subject) \(abs(gain.delta).cm)cm \(first). \(cost.axis.title)\(cost.axis.topic) \(abs(cost.delta).cm)cm \(second)."
        }
        return nil
    }

    var tryOnAction: String {
        if snapshot.groupCode == "B", codes.contains("shoulder_width") {
            return "평소처럼 이너를 입고 옷을 여민 뒤, 팔을 앞으로 뻗어 어깨가 당기는지 확인해 보세요. 입어보기 어렵다면 구매를 미루세요."
        }
        if ["C", "D"].contains(snapshot.groupCode) {
            return "앉았다 일어나며 허리나 엉덩이가 조이는지 확인해 보세요. 입어보기 어렵다면 구매를 미루세요."
        }
        return "평소처럼 움직여 보고 가장 차이가 큰 부위가 조이거나 뜨는지 확인해 보세요. 입어보기 어렵다면 구매를 미루세요."
    }

    func tradeoff(for row: Pick, excluding unavailable: Set<UUID>) -> String? {
        guard !hold else { return nil }
        let current = row.id == choice.id
        guard !unavailable.contains(row.id), let index = table.firstIndex(where: { $0.id == choice.id }) else { return nil }
        let other: Pick
        if current {
            let candidates = [index + 1, index - 1]
                .filter { table.indices.contains($0) }
                .map { table[$0] }
                .filter { !unavailable.contains($0.id) }
            if let risk = choice.warning {
                // Surface a local trade-off when another size reduces the shown warning.
                // This never promotes that size or changes the original decision.
                let improvements = candidates.compactMap { candidate -> (Pick, Double)? in
                    guard let axis = candidate.axes.first(where: { $0.code == risk.code }),
                          abs(axis.delta) < abs(risk.delta) - 0.000001 else { return nil }
                    return (candidate, abs(axis.delta))
                }
                guard let smallestGap = improvements.map(\.1).min() else { return nil }
                let nearest = improvements.filter { abs($0.1 - smallestGap) < 0.000001 }
                guard nearest.count == 1, let next = nearest.first else { return nil }
                other = next.0
            } else {
                guard let next = candidates.first else { return nil }
                other = next
            }
        } else { other = row }
        var shownAxes = highlights(other)
        if let warning = choice.warning,
           let affected = other.axes.first(where: { $0.code == warning.code }) {
            shownAxes.removeAll { $0.code == affected.code }
            shownAxes.insert(affected, at: 0)
        }
        let changed = shownAxes.compactMap { axis -> (Axis, Double)? in
            guard let start = choice.axes.first(where: { $0.code == axis.code }),
                  abs(axis.target - start.target) > 0.000001 else { return nil }
            return (axis, axis.target - start.target)
        }
        guard let (first, delta) = changed.first else { return nil }
        let intro: String
        let otherLabel = other.size.label
        if current, let warning = choice.warning {
            if warning.code == "shoulder_width", warning.delta < 0, delta > 0 {
                intro = "어깨에 여유가 필요하면 \(otherLabel) 사이즈를 입어 보세요. "
            } else {
                intro = "\(warning.title) 차이를 줄이려면 \(otherLabel)도 살펴보세요. "
            }
        } else if current, recommends, first.code == codes.first, first.code.hasSuffix("_width"), delta > 0 {
            intro = "넉넉하게 입으려면 \(otherLabel)도 보세요. "
        } else {
            intro = "\(otherLabel)\(Self.particle(otherLabel)) "
        }
        let differences = changed.enumerated().map { index, change in
            let (axis, value) = change
            let particle = index == 0 ? axis.subject : axis.topic
            return "\(axis.title)\(particle) \(abs(value).cm)cm \(Self.direction(axis.code, value > 0))"
        }
        let detail: String
        if current, choice.warning != nil, changed.count > 1 {
            let extras = changed.dropFirst().map { axis, value in
                "\(axis.title) \(value > 0 ? "+" : "−")\(abs(value).cm)cm"
            }
            detail = differences[0] + ". " + extras.joined(separator: " · ")
        } else {
            detail = differences.joined(separator: ". ") + "."
        }
        return intro + choice.size.label + "보다 " + detail
    }
}

extension String {
    var guideHasFinalConsonant: Bool {
        guard let last = unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return false }
        return (last.value - 0xAC00) % 28 != 0
    }
}

private extension FitMatchSizeAdvice.Axis {
    var topic: String { title.guideHasFinalConsonant ? "은" : "는" }
    var subject: String { title.guideHasFinalConsonant ? "이" : "가" }
}
