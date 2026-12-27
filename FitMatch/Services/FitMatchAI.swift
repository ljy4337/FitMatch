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
