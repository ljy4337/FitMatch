#if targetEnvironment(simulator)
import Foundation
import Supabase
import XCTest
@testable import FitMatch

/// Only the test host accesses the SDK keychain. No session, account ID or
/// credentials are passed to the UI runner or the launched application.
final class FitMatchReleaseUISessionTests: XCTestCase {
    @MainActor
    private func configuration() throws -> (SupabaseClient, ReleaseAuthConfiguration.Credential) {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["FITMATCH_QA_UI_SESSION"] == "1")
        let config = try ReleaseAuthConfiguration.load(full: false, env: env)
        guard Bundle.main.bundleIdentifier == "com.ljy4337.fitmatch.qa",
              let url = Bundle.main.object(forInfoDictionaryKey: "FitMatchSupabaseURL") as? String,
              url == ReleaseAuthConfiguration.base,
              let endpoint = URL(string: url),
              let user = config.users["B"] else {
            throw ReleaseAuthFailure.blocked("dedicated_qa_bundle_required")
        }
        let client = SupabaseClient(supabaseURL: endpoint, supabaseKey: config.key)
        if let existing = client.auth.currentSession, existing.user.id != user.id {
            throw ReleaseAuthFailure.blocked("unrelated_session_present")
        }
        return (client, user)
    }

    @MainActor
    func testStartSession() async throws {
        let (client, user) = try configuration()
        let session = try await client.auth.setSession(accessToken: user.access, refreshToken: user.refresh)
        guard session.user.id == user.id, try await client.auth.user().id == user.id,
              client.auth.currentSession?.user.id == user.id else {
            throw ReleaseAuthFailure.blocked("session_identity_mismatch")
        }
    }

    @MainActor
    func testEndSession() async throws {
        let (client, _) = try configuration()
        if client.auth.currentSession != nil { try await client.auth.signOut(scope: .local) }
        XCTAssertTrue(client.auth.currentSession == nil)
    }
}
#endif
