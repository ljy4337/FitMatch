import Foundation
import Supabase

/// Both actions use the signed-in session. Provider credentials stay on the server.
enum FitMatchAI {
    struct Row: Encodable, Hashable {
        let label: String
        let value: Double
    }

    struct Request: Encodable, Hashable {
        let action: String
        let rows: [Row]
    }

    struct Reply: Decodable {
        let action: String
        let indices: [Int]
    }

    enum Failure: Error { case invalid, signedOut }

    static func comparison(_ rows: [UsedMeasurementCalculationSnapshot], decision: SizeComparisonDecision) -> Request? {
        guard decision.comparedCount == rows.count, rows.count >= 2,
              decision.overallScore != nil || decision.scopedScore != nil else { return nil }
        return Request(action: "compare", rows: rows.map { row in
            let label: String
            switch row.measurementCode {
            case .chestCircumferenceGarment: label = "가슴둘레"
            case .waistCircumferenceGarment: label = "허리둘레"
            default: label = row.kind.title
            }
            return Row(label: label, value: row.signedDifference)
        })
    }

    static func validated(_ reply: Reply, for request: Request) throws -> [Int] {
        let count = request.action == "recommend" ? 3 : 2
        guard ["recommend", "compare"].contains(request.action),
              reply.action == request.action, reply.indices.count == count,
              Set(reply.indices).count == count,
              reply.indices.allSatisfy(request.rows.indices.contains) else { throw Failure.invalid }
        return reply.indices
    }

    private static func select(_ request: Request) async throws -> ([Int], UUID?) {
        #if FITMATCH_QA
        guard let owner = FitMatchAIDiagnostics.shared.owner, FitMatchAIDiagnostics.available else { throw Failure.signedOut }
        do {
            let result = try await FitMatchAIDiagnostics.shared.call(.compare, owner: owner, rows: request.rows)
            guard result.event.verifiedAI else { throw Failure.invalid }
            return (result.indices, result.event.id)
        }
        #else
        guard let client = FitMatchSupabaseClientProvider.shared else { throw Failure.signedOut }
        let user = try await client.auth.session.user.id
        let response: Reply = try await client.functions.invoke(
            "fitmatch-advice", options: FunctionInvokeOptions(body: request))
        try Task.checkCancellation()
        guard client.auth.currentUser?.id == user else { throw Failure.signedOut }
        return (try validated(response, for: request), nil)
        #endif
    }

    static func highlights(_ request: Request) async throws -> (lines: [String], receipt: UUID?) {
        let (indices, receipt) = try await select(request)
        return (render(indices, request), receipt)
    }

    static func render(_ indices: [Int], _ request: Request) -> [String] {
        indices.map { index in
            let row = request.rows[index]
            let delta = row.value
            if abs(delta) < 0.05 { return "\(row.label) 차이는 0.1cm 미만이에요." }
            let amount = String(format: "%.1f", abs(delta))
            let length = ["총장", "소매길이", "밑위"].contains(row.label)
            let direction = length ? (delta > 0 ? "길어요" : "짧아요") : (delta > 0 ? "커요" : "작아요")
            return "\(row.label) · 내 옷보다 \(amount)cm \(direction)"
        }
    }
}

extension FitMatchAI {
    static func publicRows(name: String, category: String?) -> [FitMatchAI.Row] {
        func clean(_ text: String, path: Bool) -> String {
            let pattern = path ? #"[^가-힣a-zA-Z0-9 ·.,()\[\]_&+%~,/>-]"# : #"[^가-힣a-zA-Z0-9 ·.,()\[\]_&+%~,/-]"#
            return text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let title = clean(name, path: false), path = clean(category ?? "", path: true)
        guard (1...80).contains(title.count), path.count <= 160 else { return [] }
        return [.init(label: title, value: 0), .init(label: path, value: 0)]
    }

    struct GarmentContext {
        let kind: String
        let focus: [String]
        let lens: String?
        private static let lenses: [String: [String]] = [
            "layering": ["chest_width"], "shoulders": ["shoulder_width"],
            "length": ["back_length", "total_length", "inseam"], "waist": ["waist_width"],
            "movement": ["hip_width", "thigh_width"], "sleeves": ["sleeve_length", "sleeve_center_back_length"]
        ]
        private static let kinds = [
            "B": ["down_jacket","padded_jacket","bomber_jacket","coverall_jacket","blazer","denim_jacket","coat","jacket"],
            "A": ["hoodie","sweatshirt","shirt","knit","t_shirt"],
            "C": ["jeans","trousers","shorts"], "D": ["skirt"], "E": ["dress"]
        ]
        init?(kind: String, focus: [String], lens: String? = nil) {
            if let lens {
                guard let first = focus.first, Self.lenses[lens]?.contains(first) == true,
                      lens != "layering" || Self.kinds["B"]?.contains(kind) == true || kind == "hoodie"
                else { return nil }
            }
            self.lens = lens
            guard focus.count <= 3, Set(focus).count == focus.count,
                  kind == "unknown" ? focus.isEmpty : Self.kinds.values.contains(where: { $0.contains(kind) }),
                  focus.allSatisfy({ ["chest_width","shoulder_width","back_length","total_length",
                    "sleeve_length","sleeve_center_back_length","waist_width","hip_width","thigh_width",
                    "inseam","front_rise"].contains($0) }) else { return nil }
            self.kind = kind
            self.focus = focus
        }

        func applies(to group: String) -> Bool {
            Self.kinds[group]?.contains(kind) == true
        }

        // Only cite the server's validated numbers. Never change the winner,
        // assign a closet item or turn an ambiguous group into a confirmed one.
        func highlight(_ snapshot: PersonalSizeSnapshot) -> String? {
            guard Self.kinds[snapshot.groupCode]?.contains(kind) == true else { return nil }
            guard let result = snapshot.briefing(focus: focus) else { return nil }
            guard let lens, let first = focus.first, snapshot.selection?.metrics.contains(where: { $0.code == first }) == true
            else { return result }
            let opening: String
            switch lens {
            case "layering": opening = "겹쳐 입을 때 여유를 보려고 품부터 비교했어요."
            case "shoulders": opening = "어깨선을 가늠하려고 어깨너비부터 비교했어요."
            case "length": opening = "밑단 위치를 가늠하려고 길이부터 비교했어요."
            case "waist": opening = "허리에서 얼마나 여유가 있을지 먼저 살펴봤어요."
            case "movement": opening = "앉거나 걸을 때 필요한 여유를 살펴봤어요."
            case "sleeves": opening = "소매 끝이 어디까지 올지 길이를 비교했어요."
            default: return nil
            }
            return opening + " " + result
        }
    }

    #if !FITMATCH_QA
    private struct GarmentReply: Decodable {
        let action, subtype: String
        let focus: [String]
        let lens: String?
    }

    @MainActor
    static func garmentContext(rows: [Row], owner: UUID) async throws -> GarmentContext {
        guard rows.count == 2, rows.allSatisfy({ $0.value == 0 }),
              let client = FitMatchSupabaseClientProvider.shared,
              let user = client.auth.currentUser, user.id == owner, !user.isAnonymous
        else { throw Failure.signedOut }
        let request = Request(action: "garment_context", rows: rows)
        let reply: GarmentReply = try await client.functions.invoke(
            "fitmatch-advice", options: FunctionInvokeOptions(body: request))
        try Task.checkCancellation()
        guard client.auth.currentUser?.id == owner, reply.action == request.action,
              let context = GarmentContext(kind: reply.subtype, focus: reply.focus, lens: reply.lens)
        else { throw Failure.invalid }
        return context
    }
    #endif
}
