import Foundation

extension Notification.Name {
    static let fitMatchSizeAIConsentDidChange = Self("FitMatch.sizeAIConsentDidChange")
}

/// A new disclosure requires a fresh choice for each account. Server revocation
/// retries on the next comparison if connectivity is lost.
@MainActor
enum FitMatchSizeAIConsent {
    static let disclosure = "공식 상품 정보와 사이즈별 실측, 내 옷의 비교 치수와 착용감, 선호를 OpenAI로 보내요. 계정 정보, 상품 링크, 사진, 메모는 보내지 않아요."

    private static func key(_ owner: UUID) -> String { "fitmatch.sizeAIConsent.v2.\(owner.uuidString)" }
    private static func grantKey(_ owner: UUID) -> String { key(owner) + ".grant" }
    private static func revocationKey(_ owner: UUID) -> String { key(owner) + ".revocationPending" }

    static func choice(for owner: UUID, defaults: UserDefaults = .standard) -> Bool? {
        defaults.object(forKey: key(owner)) as? Bool
    }

    static func grantID(for owner: UUID, defaults: UserDefaults = .standard) -> UUID? {
        guard choice(for: owner, defaults: defaults) == true else { return nil }
        return defaults.string(forKey: grantKey(owner)).flatMap(UUID.init(uuidString:))
    }

    static func saveGrant(_ grant: UUID, for owner: UUID, defaults: UserDefaults = .standard) {
        defaults.set(grant.uuidString, forKey: grantKey(owner))
        defaults.set(true, forKey: key(owner))
    }

    static func decline(for owner: UUID, defaults: UserDefaults = .standard) {
        let wasAllowed = choice(for: owner, defaults: defaults) == true
        defaults.removeObject(forKey: grantKey(owner))
        defaults.set(false, forKey: key(owner))
        if wasAllowed {
            defaults.set(true, forKey: revocationKey(owner))
            NotificationCenter.default.post(name: .fitMatchSizeAIConsentDidChange, object: owner)
        }
    }

    static func acknowledgeServerRevocation(
        _ grant: UUID, for owner: UUID, defaults: UserDefaults = .standard
    ) {
        guard grantID(for: owner, defaults: defaults) == grant else { return }
        defaults.removeObject(forKey: grantKey(owner))
        defaults.set(false, forKey: key(owner))
        defaults.removeObject(forKey: revocationKey(owner))
    }

    static func flushRevocation(for owner: UUID, defaults: UserDefaults = .standard) async throws {
        guard defaults.bool(forKey: revocationKey(owner)) else { return }
        try await FitMatchFitDecisionService.revoke(owner: owner)
        defaults.removeObject(forKey: revocationKey(owner))
    }

    static func clear(for owner: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(owner))
        defaults.removeObject(forKey: grantKey(owner))
        defaults.removeObject(forKey: revocationKey(owner))
        defaults.removeObject(forKey: "fitmatch.sizeAIConsent.v1.\(owner.uuidString)")
    }
}
