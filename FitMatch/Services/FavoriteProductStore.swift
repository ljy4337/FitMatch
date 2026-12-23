import Combine
import Foundation

@MainActor
final class FavoriteProductStore: ObservableObject {
    static let shared = FavoriteProductStore()
    private static let didChange = Notification.Name("FitMatch.favoriteProductURLs.changed")
    private static let key = "FitMatch.favoriteProductURLs"
    private let defaults: UserDefaults
    @Published private(set) var urls: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        urls = Self.read(from: defaults)
        // Account cleanup also writes through a store bound to the same defaults.
        NotificationCenter.default.publisher(for: Self.didChange, object: defaults)
            .map { _ in Self.read(from: defaults) }
            .filter { [weak self] in self?.urls != $0 }
            .assign(to: &$urls)
    }

    private static func read(from defaults: UserDefaults) -> Set<String> {
        Set((defaults.stringArray(forKey: key) ?? []).compactMap { normalizedURLString($0) })
    }

    func favoriteURLs() -> Set<String> {
        Self.read(from: defaults)
    }

    func isFavorite(_ urlString: String?) -> Bool {
        guard let normalizedURL = Self.normalizedURLString(urlString) else {
            return false
        }

        return urls.contains(normalizedURL)
    }

    func toggle(_ urlString: String?) -> Bool {
        guard let normalizedURL = Self.normalizedURLString(urlString) else {
            return false
        }

        var favorites = favoriteURLs()
        let added = favorites.insert(normalizedURL).inserted
        if !added {
            favorites.remove(normalizedURL)
        }
        defaults.set(Array(favorites), forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: defaults)
        return added
    }

    /// Account deletion removes local, user-owned preference state. Favorites
    /// are intentionally presentation-only, but must never survive into the
    /// next authenticated account on the same device.
    func removeAll() {
        defaults.removeObject(forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: defaults)
    }

    nonisolated static func normalizedURLString(_ urlString: String?) -> String? {
        guard let value = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }

        return value
    }
}
