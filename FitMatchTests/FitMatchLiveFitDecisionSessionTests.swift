#if targetEnvironment(simulator)
import CryptoKit
import Foundation
import Supabase
import XCTest
@testable import FitMatch

/// Host-only support for an authorized Release-QA UI test. The application and
/// UI runner get no account material. Login uses the existing SDK keychain,
/// then verifies the current authenticated user against development Auth.
@MainActor
final class FitMatchLiveFitDecisionSessionTests: XCTestCase {
    private struct Manifest: Codable {
        let request: UUID
        let product: UUID
        let variant: UUID
        let owner: UUID
        let productName: String
        let color: String?
        let title: String
        let summary: String
        let source: String
        let primary: String?
        let alternative: String?
        let previewOptions: [String]
        let reasonLines: [String]
        let riskLines: [String]
        let uncertaintyLines: [String]
        let alternativeLines: [String]
        let missingEvidenceLine: String?
        let guidance: String?
        let holdEvidenceLines: [String]
        let firstGarmentLabel: String?
        let firstGarmentMeasure: String?
        let measurements: [String: [String]]
        let originalMeasurements: [String: [String]]
        let ownerRecordIDs: [UUID]
        let digest: String
        var observerRecordIDs: [UUID]? = nil
    }

    private struct Target: Decodable {
        struct Product: Decodable { let id: UUID }
        struct Variant: Decodable {
            let id: UUID
            let sourceVariantKey: String?
        }

        let product: Product
        let variants: [Variant]
    }

    func testStartDedicatedSession() async throws {
        let client = try configuredClient()
        _ = try await beginSession(client, label: "B")
    }

    func testEndDedicatedSession() async throws {
        let client = try configuredClient()
        let configuration = try ReleaseAuthConfiguration.load(full: false, env: sessionVariables())
        guard let expected = configuration.users["B"]?.id else {
            throw ReleaseAuthFailure.blocked("dedicated_owner_required")
        }
        if let current = client.auth.currentSession {
            guard current.user.id == expected else { throw ReleaseAuthFailure.blocked("unrelated_sdk_session_present") }
            try await client.auth.signOut(scope: .local)
        }
        XCTAssertNil(client.auth.currentSession)
    }

    func testStartOwnerAndReadBaseline() async throws {
        let client = try configuredClient()
        let user = try await beginSession(client, label: "B")
        let request = try requiredUUID("FITMATCH_REAL_UI_REQUEST")
        let product = try requiredUUID("FITMATCH_REAL_UI_PRODUCT")
        let variant = try requiredUUID("FITMATCH_REAL_UI_VARIANT")
        try await verifyExactUniqloTarget(client, user: user, product: product, variant: variant)
        let rows = try await history(client, user: user)
        guard let record = rows.first(where: { $0.id == request }),
              record.productId == product, record.variantId == variant,
              record.origin == .ai, record.state == .ready, record.decision != nil,
              Set(record.sizes.map(\.label)).count == record.sizes.count, record.sizes.count >= 2 else {
            throw ReleaseAuthFailure.blocked("exact_saved_ai_record_required")
        }
        try captureManifest(for: record, rows: rows)
    }

    /// Read an already saved decision. This stage must not run analysis,
    /// create a closet item or generate a second history entry.
    func testReadSavedVerdictForDedicatedAccount() async throws {
        let client = try configuredClient()
        guard let verdict = environment("FITMATCH_REVIEW_VERDICT"),
              ["hold", "insufficientEvidence", "recommend", "tryOn", "conditional"].contains(verdict) else {
            throw XCTSkip("Choose a saved verdict from the dedicated QA account.")
        }
        let owner = try await beginSession(client, label: "B")
        let rows = try await history(client, user: owner)
        guard let record = rows.first(where: {
            $0.origin == .ai && $0.state == .ready && $0.decision?.verdict.rawValue == verdict
        }) else {
            throw ReleaseAuthFailure.blocked("saved_verdict_required")
        }
        try captureManifest(for: record, rows: rows)
    }

    private func captureManifest(
        for record: FitMatchFitDecisionResult, rows: [FitMatchFitDecisionResult]
    ) throws {
        guard Set(record.sizes.map(\.label)).count == record.sizes.count, !record.sizes.isEmpty else {
            throw ReleaseAuthFailure.failed("ambiguous_saved_measurement_rows")
        }
        let presentation = FitMatchFitDecisionPresentation(record)
        let holds = record.decision?.verdict == .hold
        let selectedFacts = Dictionary(uniqueKeysWithValues: record.sizes.map { size in
            let measurementLabels = size.measurements.map { metric in
                "\(metric.target.cm) \(metric.unit)"
            }
            let evidence = size.measurements.flatMap { metric in
                presentation.selectedFacts(for: metric, in: size.id).map { fact in
                    let signed = fact.delta > 0 ? "+\(fact.delta.cm)" : fact.delta.cm
                    return "차이 \(signed) \(metric.unit)"
                }
            }
            return (size.label, Array(Set(measurementLabels + evidence)).sorted())
        })
        let originals = Dictionary(uniqueKeysWithValues: record.sizes.map { size in
            let labels = (size.originalMeasurements ?? []).compactMap { item -> String? in
                guard let value = item.value, value > 0 else { return nil }
                return value.cm + (item.unit.map { " " + $0 } ?? "")
            }
            return (size.label, Array(Set(labels)).sorted())
        })
        let firstGarment = record.garments.first
        let garmentLabel = firstGarment.map { garment in
            let label = [garment.name, garment.size].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return label.isEmpty ? "내 옷" : label
        }
        let manifest = Manifest(
            request: record.id, product: record.productId, variant: record.variantId, owner: record.ownerId,
            productName: record.productName, color: record.color, title: presentation.title,
            summary: presentation.summary, source: presentation.source, primary: presentation.primary?.label,
            alternative: presentation.alternative?.label, previewOptions: record.sizes.map(\.label),
            reasonLines: presentation.reasons.map { presentation.sentence($0, includeSize: holds) },
            riskLines: presentation.risks.map { presentation.sentence($0, includeSize: holds) },
            uncertaintyLines: presentation.uncertainties,
            alternativeLines: (presentation.alternativeBenefits + presentation.alternativeCosts).map {
                presentation.sentence($0)
            },
            missingEvidenceLine: presentation.missingEvidence.isEmpty ? nil
                : "추가로 확인할 정보 · \(presentation.missingEvidence.joined(separator: ", "))",
            guidance: presentation.guidance,
            holdEvidenceLines: presentation.holdFacts.map { presentation.sentence($0, includeSize: true) },
            firstGarmentLabel: garmentLabel,
            firstGarmentMeasure: firstGarment?.measurements?.first.map { "\($0.value.cm) \($0.unit)" },
            measurements: selectedFacts, originalMeasurements: originals,
            ownerRecordIDs: rows.map(\.id).sorted(), digest: try digest(record)
        )
        try write(manifest)
    }

    func testOwnerSnapshotUnchanged() async throws {
        let expected = try read()
        let client = try configuredClient()
        try await verifyUser(client, owner: expected.owner)
        try await verifyOwnerSnapshot(client, expected: expected)
    }

    func testStartOwnerAgainAndVerifySnapshot() async throws {
        let expected = try read()
        let client = try configuredClient()
        let owner = try await beginSession(client, label: "B")
        guard owner == expected.owner else { throw ReleaseAuthFailure.blocked("wrong_relogin_owner") }
        try await verifyOwnerSnapshot(client, expected: expected)
    }

    func testStartOtherAccountAndVerifyServerIsolation() async throws {
        var expected = try read()
        let client = try configuredClient()
        let observer = try await beginSession(client, label: "A")
        guard observer != expected.owner else { throw ReleaseAuthFailure.blocked("distinct_qa_accounts_required") }
        let actual = try await history(client, user: observer)
        let protected = Set(expected.ownerRecordIDs)
        guard Set(actual.map(\.id)).isDisjoint(with: protected) else {
            throw ReleaseAuthFailure.failed("cross_account_history_visibility")
        }
        expected.observerRecordIDs = actual.map(\.id)
        try write(expected)
    }

    private func verifyOwnerSnapshot(_ client: SupabaseClient, expected: Manifest) async throws {
        let rows = try await history(client, user: expected.owner)
        guard rows.map(\.id).sorted() == expected.ownerRecordIDs,
              let record = rows.first(where: { $0.id == expected.request }),
              record.productId == expected.product, record.variantId == expected.variant,
              try digest(record) == expected.digest else {
            throw ReleaseAuthFailure.failed("saved_result_or_history_count_changed")
        }
    }

    private func verifyExactUniqloTarget(
        _ client: SupabaseClient, user: UUID, product: UUID, variant: UUID
    ) async throws {
        do {
            let data = try await client.rpc("fitmatch_vnext_get_product_runtime", params: [
                "p_source_code": "uniqlo", "p_source_product_key": "E492561",
            ]).execute().data
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let target = try decoder.decode(Target.self, from: data)
            let variants = target.variants.filter { $0.sourceVariantKey == "19" }
            guard client.auth.currentSession?.user.id == user, target.product.id == product,
                  variants.count == 1, variants.first?.id == variant else {
                throw ReleaseAuthFailure.blocked("resolve_exact_E492561_color_19")
            }
        } catch {
            throw ReleaseAuthFailure.blocked("resolve_exact_E492561_color_19")
        }
    }

    private func configuredClient() throws -> SupabaseClient {
        try XCTSkipUnless(environment("FITMATCH_REAL_UI") == "1")
        guard Bundle.main.bundleIdentifier == "com.ljy4337.fitmatch.qa",
              let endpoint = Bundle.main.object(forInfoDictionaryKey: "FitMatchSupabaseURL") as? String,
              endpoint == ReleaseAuthConfiguration.base,
              let url = URL(string: endpoint),
              let key = Bundle.main.object(forInfoDictionaryKey: "FitMatchSupabasePublishableKey") as? String,
              key.hasPrefix("sb_publishable_") else {
            throw ReleaseAuthFailure.blocked("development_release_bundle_required")
        }
        #if DEBUG
        throw ReleaseAuthFailure.blocked("release_qa_configuration_required")
        #else
        return SupabaseClient(supabaseURL: url, supabaseKey: key)
        #endif
    }

    private func beginSession(_ client: SupabaseClient, label: String) async throws -> UUID {
        let env = try sessionVariables()
        let config = try ReleaseAuthConfiguration.load(full: false, env: env)
        guard let user = config.users[label], label == "A" || label == "B",
              let bundled = Bundle.main.object(forInfoDictionaryKey: "FitMatchSupabasePublishableKey") as? String,
              config.key == bundled else {
            throw ReleaseAuthFailure.blocked("credential_project_mismatch")
        }
        if let current = client.auth.currentSession, current.user.id != user.id {
            throw ReleaseAuthFailure.blocked("unrelated_sdk_session_present")
        }
        do {
            let session = try await client.auth.setSession(accessToken: user.access, refreshToken: user.refresh)
            guard session.user.id == user.id else {
                throw ReleaseAuthFailure.blocked("unexpected_sdk_session_user")
            }
        } catch {
            throw ReleaseAuthFailure.blocked("normal_qa_sdk_login_failed")
        }
        try await verifyUser(client, owner: user.id)
        return user.id
    }

    private func verifyUser(_ client: SupabaseClient, owner: UUID) async throws {
        do {
            let user = try await client.auth.user()
            guard user.id == owner, !user.isAnonymous, client.auth.currentSession?.user.id == owner else {
                throw ReleaseAuthFailure.blocked("authenticated_qa_owner_required")
            }
        } catch {
            throw ReleaseAuthFailure.blocked("authenticated_qa_owner_required")
        }
    }

    private func history(_ client: SupabaseClient, user: UUID) async throws -> [FitMatchFitDecisionResult] {
        var history: [FitMatchFitDecisionResult] = []
        // The RPC returns at most 40 owned snapshots. The QA corpus spans
        // more than four pages. Do not truncate or silently accept a replay.
        var seen = Set<UUID>()
        while true {
            try Task.checkCancellation()
            let offset = history.count
            let data: Data
            do {
                data = try await client.rpc("fitmatch_fit_history_v2", params: ["p_offset": offset]).execute().data
            } catch {
                throw ReleaseAuthFailure.blocked("development_history_rpc_not_available")
            }
            let page: [FitMatchFitDecisionResult]
            do {
                page = try JSONDecoder().decode([FitMatchFitDecisionResult].self, from: data)
            } catch {
                throw ReleaseAuthFailure.failed("saved_history_cannot_decode")
            }
            guard client.auth.currentSession?.user.id == user else {
                throw ReleaseAuthFailure.blocked("authenticated_qa_owner_required")
            }
            guard page.count <= 40 else { throw ReleaseAuthFailure.failed("unexpected_history_page_size") }
            for row in page {
                guard row.ownerId == user else { throw ReleaseAuthFailure.failed("foreign_history_row_visible") }
                try row.validate(owner: user)
                guard seen.insert(row.id).inserted else {
                    throw ReleaseAuthFailure.failed("duplicate_saved_analysis_id")
                }
            }
            history += page
            if page.count < 40 { return history }
        }
    }

    private func environment(_ key: String) -> String? {
        let env = ProcessInfo.processInfo.environment
        return env[key] ?? env["TEST_RUNNER_" + key]
    }

    private func requiredUUID(_ key: String) throws -> UUID {
        guard let value = environment(key).flatMap(UUID.init(uuidString:)) else {
            throw ReleaseAuthFailure.blocked("exact_qa_identifier_input_required")
        }
        return value
    }

    private func protectedPath(_ key: String) throws -> URL {
        guard let raw = environment(key), ["/private/tmp/fit-real.", "/private/tmp/fit-hard."].contains(where: raw.hasPrefix),
              !raw.split(separator: "/").contains("..") else {
            throw ReleaseAuthFailure.blocked("protected_temp_path_required")
        }
        return URL(fileURLWithPath: raw)
    }

    private func sessionVariables() throws -> [String: String] {
        let path = try protectedPath("FITMATCH_REAL_UI_SESSION_FILE")
        let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
        guard (attributes[.type] as? FileAttributeType) == .typeRegular,
              let mode = attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0 else {
            throw ReleaseAuthFailure.blocked("private_regular_session_file_required")
        }
        let source = try String(contentsOf: path, encoding: .utf8)
        var values: [String: String] = [:]
        let allowed = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+_./:=-"
        for line in source.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            let assignment = text.hasPrefix("export ") ? String(text.dropFirst(7)) : text
            let parts = assignment.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].hasPrefix("FITMATCH_QA_DB_") else {
                throw ReleaseAuthFailure.blocked("invalid_session_file_layout")
            }
            let key = String(parts[0])
            var value = String(parts[1])
            if value.hasPrefix("'"), value.hasSuffix("'") { value = String(value.dropFirst().dropLast()) }
            guard !value.isEmpty, value.allSatisfy({ allowed.contains($0) }), values[key] == nil else {
                throw ReleaseAuthFailure.blocked("invalid_session_file_layout")
            }
            values[key] = value
        }
        values["FITMATCH_QA_AUTH_RUN_ID"] = UUID().uuidString
        values["FITMATCH_QA_AUTH_OUTPUT"] = try protectedPath("FITMATCH_REAL_UI_MANIFEST").path
        return values
    }

    private func read() throws -> Manifest {
        do {
            return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: protectedPath("FITMATCH_REAL_UI_MANIFEST")))
        } catch {
            throw ReleaseAuthFailure.blocked("verified_saved_baseline_required")
        }
    }

    private func write(_ value: Manifest) throws {
        let url = try protectedPath("FITMATCH_REAL_UI_MANIFEST")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func digest(_ record: FitMatchFitDecisionResult) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(record)).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
