import Foundation
import Supabase

/// The server freezes the decision. The app verifies it and never selects an
/// item, re-ranks the result or rehydrates an old decision from today's closet.
nonisolated struct PersonalSizeSnapshot: Decodable, Identifiable {
    enum Status: String, Decodable {
        case recommended, reference, dispersed, tie
        case mixedFit = "mixed_fit", noGarments = "no_garments", missingCore = "missing_core"
        case directionOnly = "direction_only", unratedSingle = "unrated_single"
        case largeDifference = "large_difference"

        var offersSize: Bool { self == .recommended || self == .reference }
    }

    struct Garment: Decodable, Identifiable {
        let id: UUID
        let name: String?
        let size: String?
        let fit: FitMatchWearFit?
        let comfort: FitMatchWearComfort?
        let measurements: [Evidence]
    }

    struct Evidence: Decodable {
        let sizeId: UUID
        let code, basis, unit, mode: String
        let owned, target, weight: Double
    }

    struct Metric: Decodable, Identifiable {
        let code, basis: String
        let center, target, delta, weight, step, lo, hi: Double
        let points: Int
        let warning: Bool
        var id: String { code }
    }

    struct Result: Decodable, Identifiable {
        let sizeId: UUID
        let label: String
        let score, ranking: Int
        let distance: Double
        let wardrobeDistance: Double?
        let balanceDistance: Double?
        let metrics: [Metric]
        var id: UUID { sizeId }
    }

    struct Size: Decodable, Identifiable {
        let id: UUID
        let label: String
    }

    struct Exclusion: Decodable, Identifiable {
        let id: UUID
        let reason: String
    }

    /// One descriptive match per garment, using the same axes for every row.
    /// These IDs never initiate or authorize a direct comparison.
    struct Match: Decodable, Identifiable {
        let id, sizeId: UUID
        let distance: Double
    }
    let matches: [Match]?
    var supporting: [Match] {
        (matches ?? []).filter { usedIds.contains($0.id) && $0.sizeId == selectedSizeId }
    }
    var citedGarments: [Garment] {
        let cited = Set((matches ?? []).map(\.id))
        return garments.filter { usedIds.contains($0.id) || cited.contains($0.id) }
    }

    struct Sensitivity: Decodable {
        struct Win: Decodable { let sizeId: UUID; let wins: Int }
        let method: String
        let trials: Int
        let wins: [Win]
        let options: [UUID]
    }

    // Historical snapshots predate the whole-wardrobe decision.
    enum DecisionMethod: String, Decodable { case wardrobe = "wardrobe-distance-v1" }
    struct Balance: Decodable {
        let method: String
        let nearbyCount: Int
    }
    let balance: Balance?
    let decisionMethod: DecisionMethod?
    #if FITMATCH_QA
    let singleReference: String?

    var hasReferenceEvidence: Bool {
        guard used.allSatisfy({ $0.comfort == nil }) else { return false }
        if singleReference == nil { return used.count >= 2 }
        guard singleReference == "single-measurements-v1", status == .reference,
              decisionMethod == nil, sensitivity == nil, balance == nil,
              used.count == 1, sizes.count >= 2, results.count == sizes.count,
              matches?.count == 1, supporting.count == 1, let pick = selection
        else { return false }

        // Mirror the server's core requirement only to reject incomplete receipts.
        // The winner, units, modes and identities still come from the approved preview.
        let codes = Set(pick.metrics.map(\.code))
        let waist = !codes.isDisjoint(with: ["waist_width", "waist_circumference"])
        let hip = !codes.isDisjoint(with: ["hip_width", "hip_circumference"])
        switch groupCode {
        case "C", "D":
            guard waist, hip, !codes.isDisjoint(with: ["total_length","outseam","source_total_length"])
            else { return false }
        case "A", "B", "E":
            guard !codes.isDisjoint(with: ["chest_width","chest_circumference"]),
                  !codes.isDisjoint(with: ["back_length","total_length","front_length_shoulder_to_hem","source_total_length"]),
                  groupCode != "E" || waist || hip else { return false }
        default: return false
        }
        let widths = ["chest_width","chest_circumference","waist_width","waist_circumference",
                      "hip_width","hip_circumference"]
        return pick.metrics.allSatisfy { metric in
            abs(metric.delta) <= 2 * metric.step && (!widths.contains(metric.code) || !metric.warning)
        }
    }
    #else
    var hasReferenceEvidence: Bool { used.count >= 2 && used.allSatisfy { $0.comfort == nil } }
    #endif
    let sensitivity: Sensitivity?
    let requestedGroup: String?
    let ownerId, requestId, productId, variantId: UUID
    let productName: String
    let color: String?
    let policy, groupCode, createdAt: String
    let status: Status
    let sizes: [Size]
    let garments: [Garment]
    let usedIds: [UUID]
    struct ExcludedMetric: Decodable { let code, reason: String }
    struct Blocked: Decodable { let reason: String? }
    let excludedMetrics: [ExcludedMetric]?
    let blocked: [Blocked]?
    let excluded: [Exclusion]
    let selectedSizeId: UUID?
    let results: [Result]

    var id: UUID { requestId }
    var selection: Result? {
        guard status.offersSize, let selectedSizeId else { return nil }
        return results.first { $0.id == selectedSizeId }
    }
    var used: [Garment] { garments.filter { usedIds.contains($0.id) } }

    @MainActor private func validateMatch(_ match: Match) throws {
        guard let item = garments.first(where: { $0.id == match.id }),
              usedIds.contains(item.id) || (item.comfort == .good && item.fit != nil &&
                excluded.contains { $0.id == match.id && $0.reason == "other_fit" }),
              results.contains(where: { $0.id == match.sizeId })
        else { throw PersonalSizeService.Failure.invalid }
        var selectedScore = 0
        var others: [(Int, Double)] = []
        for row in results {
            var points = 0.0, difference = 0.0, weights = 0.0
            for metric in row.metrics {
                let facts = item.measurements.filter { $0.sizeId == row.id && $0.code == metric.code }
                guard facts.count == 1, let fact = facts.first,
                      fact.basis == metric.basis, fact.unit == "cm", fact.target == metric.target,
                      fact.weight == metric.weight, fact.owned > 0,
                      ["CANONICAL", "SOURCE_NATIVE_OVERRIDE"].contains(fact.mode)
                else { throw PersonalSizeService.Failure.invalid }
                let gap = abs(fact.target - fact.owned)
                #if FITMATCH_QA
                // With one observation the verified server delta is exactly that item's gap.
                // Re-subtracting e.g. 40 - 39.3 in binary can turn 96.5 into 96.499999.
                let scoreGap: Double
                if singleReference != nil {
                    guard abs(gap - abs(metric.delta)) < 1e-9 else { throw PersonalSizeService.Failure.invalid }
                    scoreGap = abs(metric.delta)
                } else {
                    scoreGap = gap
                }
                #else
                let scoreGap = gap
                #endif
                points += Double(MeasurementComparisonEngine.itemScore(absoluteDifference: scoreGap)) * fact.weight
                difference += gap * fact.weight
                weights += fact.weight
            }
            guard weights.isFinite, weights > 0 else { throw PersonalSizeService.Failure.invalid }
            let score = Int((points / weights + 1e-9).rounded())
            if row.id == match.sizeId {
                guard abs(match.distance - difference / weights) < 1e-6 else { throw PersonalSizeService.Failure.invalid }
                selectedScore = score
            } else {
                others.append((score, difference / weights))
            }
        }
        guard others.allSatisfy({ $0.0 < selectedScore || ($0.0 == selectedScore && $0.1 > match.distance + 1e-9) })
        else { throw PersonalSizeService.Failure.invalid }
    }

    @MainActor func validate(owner: UUID) throws {
        let sizeIDs = Set(sizes.map(\.id))
        let usedSet = Set(usedIds)
        let excludedSet = Set(excluded.map(\.id))
        guard policy == "personal-size-v1", ownerId == owner,
              FitMatchComparisonGroup(rawValue: groupCode) != nil,
              sizeIDs.count == sizes.count, !sizes.isEmpty,
              sizes.allSatisfy({ !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              usedSet.count == usedIds.count, excludedSet.count == excluded.count,
              usedSet.isDisjoint(with: excludedSet),
              usedSet.union(excludedSet) == Set(garments.map(\.id)),
              Set(garments.map(\.id)).count == garments.count,
              status.offersSize == (selectedSizeId != nil)
        else { throw PersonalSizeService.Failure.invalid }
        if let requestedGroup, requestedGroup != groupCode { throw PersonalSizeService.Failure.invalid }
        if decisionMethod == .wardrobe {
            guard sensitivity == nil, status == .dispersed || status.offersSize, !results.isEmpty,
                  results.allSatisfy({ $0.wardrobeDistance != nil }) else { throw PersonalSizeService.Failure.invalid }
        } else if results.contains(where: { $0.wardrobeDistance != nil }) {
            throw PersonalSizeService.Failure.invalid
        }
        if let check = sensitivity {
            let choices = Set(check.options)
            let winners = Set(check.wins.map(\.sizeId))
            guard check.method == "omit-one-v1",
                  check.trials == 0 || (check.trials == used.count && (3...24).contains(check.trials)),
                  winners.count == check.wins.count, winners.isSubset(of: sizeIDs),
                  check.wins.allSatisfy({ $0.wins > 0 && $0.wins <= check.trials }),
                  check.wins.reduce(0, { $0 + $1.wins }) <= check.trials
            else { throw PersonalSizeService.Failure.invalid }
            if !choices.isEmpty {
                guard status == .dispersed, choices.count == 2, check.options.count == 2,
                      winners == choices, check.wins.reduce(0, { $0 + $1.wins }) == check.trials,
                      Set(results.filter({ $0.ranking <= 2 }).map(\.id)) == choices,
                      let i = sizes.firstIndex(where: { $0.id == check.options[0] }),
                      sizes.indices.contains(i+1), sizes[i+1].id == check.options[1]
                else { throw PersonalSizeService.Failure.invalid }
            }
        }
        #if FITMATCH_QA
        if singleReference != nil && status != .reference { throw PersonalSizeService.Failure.invalid }
        #endif
        if status.offersSize {
            guard selection?.ranking == 1, results.filter({ $0.ranking == 1 }).count == 1,
                  !used.isEmpty, Set(used.map(\.fit)).count == 1,
                  status == .recommended ? used.allSatisfy({ $0.comfort == .good }) :
                    hasReferenceEvidence
            else { throw PersonalSizeService.Failure.invalid }
        }
        if decisionMethod == .wardrobe, let pick = selection {
            guard used.count >= 3, results.count >= 2, let error = pick.wardrobeDistance,
                  results.allSatisfy({ row in
                      guard row.id != pick.id else { return true }
                      guard let other = row.wardrobeDistance else { return false }
                      return error < other && (pick.score > row.score ||
                          pick.score == row.score && pick.distance < row.distance)
                  })
            else { throw PersonalSizeService.Failure.invalid }
        }
        if let matches {
            guard Set(matches.map(\.id)).count == matches.count,
                  !results.isEmpty || matches.isEmpty else { throw PersonalSizeService.Failure.invalid }
            for match in matches { try validateMatch(match) }
        }
        guard !results.isEmpty else {
            if balance != nil || status.offersSize || status == .tie || status == .largeDifference {
                throw PersonalSizeService.Failure.invalid
            }
            return
        }
        guard results.count == sizes.count, Set(results.map(\.id)) == sizeIDs, !used.isEmpty
        else { throw PersonalSizeService.Failure.invalid }
        if let balance {
            guard balance.method == "wardrobe-balance-v1", decisionMethod == nil, sensitivity == nil,
                  status.offersSize, used.count >= 2, results.count > 1,
                  let chosen = selection, let best = chosen.balanceDistance,
                  results.allSatisfy({ row in
                      guard let value = row.balanceDistance, value.isFinite else { return false }
                      return row.id == chosen.id || (value * 1e6).rounded() > (best * 1e6).rounded()
                  }) else { throw PersonalSizeService.Failure.invalid }
        } else if results.contains(where: { $0.balanceDistance != nil }) {
            throw PersonalSizeService.Failure.invalid
        }
        var common: [String: String]?
        for row in results {
            guard sizes.contains(where: { $0.id == row.id && $0.label == row.label }),
                  !row.metrics.isEmpty, Set(row.metrics.map(\.code)).count == row.metrics.count
            else { throw PersonalSizeService.Failure.invalid }
            let axes = Dictionary(uniqueKeysWithValues: row.metrics.map { ($0.code, $0.basis) })
            if let common, axes != common { throw PersonalSizeService.Failure.invalid }
            common = axes
            var nearby = usedSet
            var checkedWidth = false
            var sum = 0.0, weights = 0.0, distance = 0.0, allDifferences = 0.0
            for m in row.metrics {
                guard m.target > 0, m.center > 0, m.weight > 0, m.step > 0, !m.basis.isEmpty,
                      abs(m.target - m.center - m.delta) < 0.000001,
                      m.warning == (abs(m.delta) > m.step),
                      m.points == MeasurementComparisonEngine.itemScore(absoluteDifference: abs(m.delta))
                else { throw PersonalSizeService.Failure.invalid }
                var observations: [Double] = []
                for garment in used {
                    let matches = garment.measurements.filter { $0.sizeId == row.id && $0.code == m.code }
                    guard matches.count == 1, let fact = matches.first, fact.unit == "cm",
                          ["CANONICAL", "SOURCE_NATIVE_OVERRIDE"].contains(fact.mode),
                          fact.basis == m.basis, fact.weight == m.weight,
                          fact.target == m.target, fact.owned > 0
                    else { throw PersonalSizeService.Failure.invalid }
                    observations.append(fact.owned)
                }
                if decisionMethod == .wardrobe || balance != nil {
                    allDifferences += observations.reduce(0.0) { $0 + abs($1 - m.target) * m.weight }
                    if row.id == selectedSizeId {
                        let width = ["chest_width","chest_circumference","waist_width","waist_circumference",
                                     "hip_width","hip_circumference"].contains(m.code)
                        if width {
                            checkedWidth = true
                            for (item, value) in zip(used, observations) where abs(value - m.target) > m.step + 1e-9 {
                                nearby.remove(item.id)
                            }
                        }
                        guard m.target >= m.lo - m.step - 1e-9, m.target <= m.hi + m.step + 1e-9,
                              !width || (!m.warning && 2 * observations.filter({ abs($0 - m.target) <= m.step + 1e-9 }).count >= observations.count)
                        else { throw PersonalSizeService.Failure.invalid }
                    }
                }
                observations.sort()
                let mid = observations.count / 2
                let median = (observations[mid] + observations[(observations.count - 1) / 2]) / 2
                guard abs(median - m.center) < 0.000001, m.lo == observations.first, m.hi == observations.last
                else { throw PersonalSizeService.Failure.invalid }
                sum += Double(m.points) * m.weight
                weights += m.weight
                distance += abs(m.delta) * m.weight
            }
            if let balance, row.id == selectedSizeId {
                guard checkedWidth, nearby.count >= 2, nearby.count * 2 >= usedSet.count,
                      balance.nearbyCount == nearby.count else { throw PersonalSizeService.Failure.invalid }
            }
            if let reported = row.wardrobeDistance ?? row.balanceDistance {
                guard abs(allDifferences / weights / Double(used.count) - reported) < 0.000001
                else { throw PersonalSizeService.Failure.invalid }
            }
            guard weights.isFinite, (sum / weights + 1e-9).rounded() == Double(row.score),
                  abs(distance / weights - row.distance) < 0.000001 else { throw PersonalSizeService.Failure.invalid }
        }
    }
}

enum PersonalSizeService {
    enum Failure: Error { case invalid, signedOut }

    nonisolated struct Request: Encodable, Sendable {
        let p_request_id, p_product_id, p_variant_id: UUID
        let p_requested_group: String?
    }

    static func decode<T: Decodable>(_ type: T.Type, data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }

    static func recommend(plan: FitMatchServerReferenceSelectionPlan, requestedGroup: String?,
                          request: UUID, owner: UUID) async throws -> PersonalSizeSnapshot {
        guard let variant = plan.targetVariantID, let group = plan.targetComparisonGroupCode,
              let variants = plan.target.runtime.vnext?.variants.filter({ $0.id == variant }),
              variants.count == 1, let runtime = variants.first else { throw Failure.invalid }
        let params = Request(p_request_id: request, p_product_id: plan.target.productID,
                             p_variant_id: variant, p_requested_group: requestedGroup)
        #if FITMATCH_QA
        let data = try await fetch("fitmatch_personal_size_v2", owner: owner, params: params)
        #else
        let data = try await fetch("fitmatch_personal_size_v1", owner: owner, params: params)
        #endif
        let snapshot = try decode(PersonalSizeSnapshot.self, data: data)
        try snapshot.validate(owner: owner)
        guard snapshot.requestId == request, snapshot.productId == plan.target.productID,
              snapshot.variantId == variant, snapshot.groupCode == group,
              snapshot.sizes.count == runtime.sizes.count,
              snapshot.sizes.allSatisfy({ size in
                  runtime.sizes.contains { $0.id == size.id && $0.sizeLabel == size.label }
              }),
              Set(snapshot.garments.map(\.id)).isSubset(of: Set(plan.candidates.filter(\.isSelectable).map(\.closetItemID)))
        else { throw Failure.invalid }
        // Only a fresh run is bound to this session's approved preview. History
        // must remain readable when the closet or the retailer's table changes.
        for garment in snapshot.citedGarments {
            guard let preview = plan.candidates.first(where: { $0.closetItemID == garment.id })?.comparisonPreview,
                  preview.allowed, preview.referenceClosetItemID == garment.id,
                  preview.targetProductID == snapshot.productId, preview.targetVariantID == variant
            else { throw Failure.invalid }
            for fact in garment.measurements {
                guard preview.authorizedCandidateProductSizeIDs.contains(fact.sizeId),
                      let row = preview.candidates.first(where: { $0.productSizeID == fact.sizeId }),
                      row.authorization.allowed,
                      !row.authorization.excludedMeasurementCodes.contains(fact.code),
                      row.comparisonMeasurements.contains(where: {
                          $0.measurementCode == fact.code && $0.basisCode == fact.basis
                              && $0.unitCode.lowercased() == fact.unit && $0.weight == fact.weight
                              && $0.referenceValue == fact.owned && $0.targetValue == fact.target
                      }) else { throw Failure.invalid }
            }
        }
        return snapshot
    }

    static func history(owner: UUID, offset: Int) async throws -> [PersonalSizeSnapshot] {
        #if FITMATCH_QA
        let data = try await fetch("fitmatch_personal_size_history_v2", owner: owner, params: ["p_offset": offset])
        #else
        let data = try await fetch("fitmatch_personal_size_history_v1", owner: owner, params: ["p_offset": offset])
        #endif
        let page = try decode([PersonalSizeSnapshot].self, data: data)
        for record in page {
            try record.validate(owner: owner)
            guard record.status.offersSize else { throw Failure.invalid }
        }
        return page
    }

    private static func fetch<T: Encodable & Sendable>(_ name: String, owner: UUID, params: T) async throws -> Data {
        guard let client = FitMatchSupabaseClientProvider.shared,
              try await client.auth.session.user.id == owner else { throw Failure.signedOut }
        try Task.checkCancellation()
        let response = try await client.rpc(name, params: params).execute()
        try Task.checkCancellation()
        guard client.auth.currentUser?.id == owner else { throw Failure.signedOut }
        return response.data
    }
}
