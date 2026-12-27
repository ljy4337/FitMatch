import Foundation

/// The single cross-process payload contract used by both the containing app
/// and the Share Extension.  A pending share is an ephemeral handoff, not a
/// user preference: one complete, versioned payload is atomically written to
/// the App Group container and acknowledgement is generation-aware.
enum FitMatchSharedURLHandoff {
    static let fileName = "FitMatchPendingProductURLHandoff-v1.json"
    static let timeToLive: TimeInterval = 15 * 60

    enum Destination: String, Codable, Equatable, Sendable {
        case compare
        case closetRegistration
    }

    struct Payload: Codable, Equatable, Sendable {
        let schemaVersion: Int
        let urlString: String
        let createdAt: Date
        let generation: String
        let destination: Destination

        private enum CodingKeys: String, CodingKey {
            case schemaVersion, urlString, createdAt, generation, destination
        }

        init(
            urlString: String,
            createdAt: Date,
            generation: String = UUID().uuidString,
            destination: Destination = .compare
        ) {
            self.schemaVersion = 1
            self.urlString = urlString
            self.createdAt = createdAt
            self.generation = generation
            self.destination = destination
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
            urlString = try values.decode(String.self, forKey: .urlString)
            createdAt = try values.decode(Date.self, forKey: .createdAt)
            generation = try values.decode(String.self, forKey: .generation)
            destination = try values.contains(.destination)
                ? values.decode(Destination.self, forKey: .destination)
                : .compare
        }
    }

    static func appGroupFileURL(identifier: String) -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: identifier)?
            .appendingPathComponent(fileName, isDirectory: false)
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

/// File coordination gives the containing app and Share Extension a shared
/// critical section.  The payload itself is written atomically, so a reader
/// observes either the previous complete generation or the next complete
/// generation, never a partial collection of UserDefaults keys.
struct FitMatchSharedURLHandoffStore {
    struct Handoff: Equatable, Sendable {
        let urlString: String
        let token: String
        let destination: FitMatchSharedURLHandoff.Destination
    }

    enum PendingHandoffReadOutcome: Equatable, Sendable {
        case available(Handoff)
        case none
        case expired
        case malformed
        case storageUnavailable
    }

    private enum PayloadReadOutcome {
        case payload(FitMatchSharedURLHandoff.Payload)
        case none
        case malformed
        case storageUnavailable
    }

    private let fileURL: URL
    private let now: @Sendable () -> Date
    private let fileManager: FileManager
    private let coordinator: NSFileCoordinator

    init(
        fileURL: URL,
        now: @escaping @Sendable () -> Date = Date.init,
        fileManager: FileManager = .default,
        coordinator: NSFileCoordinator = NSFileCoordinator()
    ) {
        self.fileURL = fileURL
        self.now = now
        self.fileManager = fileManager
        self.coordinator = coordinator
    }

    @discardableResult
    func save(
        _ url: URL,
        destination: FitMatchSharedURLHandoff.Destination = .compare
    ) -> Bool {
        saveHandoff(url, destination: destination) != nil
    }

    /// Return the generation written inside the coordinated save, rather than
    /// reading back a potentially newer share from another extension instance.
    func saveHandoff(
        _ url: URL,
        destination: FitMatchSharedURLHandoff.Destination = .compare
    ) -> Handoff? {
        guard FitMatchProductURLRouting.provider(for: url) != nil else {
            return nil
        }

        return (try? coordinateWrite { coordinatedURL in
            try ensureParentDirectory(for: coordinatedURL)
            let payload = FitMatchSharedURLHandoff.Payload(
                urlString: url.absoluteString,
                createdAt: now(),
                destination: destination
            )
            let data = try FitMatchSharedURLHandoff.makeEncoder().encode(payload)
            try data.write(to: coordinatedURL, options: .atomic)
            return Handoff(
                urlString: payload.urlString,
                token: payload.generation,
                destination: payload.destination
            )
        }) ?? nil
    }

    /// Explicit Share Close owns only its exact URL and saved generation.
    /// Unlike an app read, cancellation must not clean up a replacement share.
    @discardableResult
    func cancel(urlString: String, generation: String) -> Bool {
        (try? coordinateWrite { coordinatedURL in
            guard let data = try? Data(contentsOf: coordinatedURL),
                  let payload = try? FitMatchSharedURLHandoff.makeDecoder().decode(
                    FitMatchSharedURLHandoff.Payload.self, from: data
                  ),
                  payload.urlString == urlString,
                  payload.generation == generation else {
                return false
            }
            try removePayload(at: coordinatedURL)
            return true
        }) ?? false
    }

    @discardableResult
    func setDestination(
        _ destination: FitMatchSharedURLHandoff.Destination,
        for url: URL,
        generation: String
    ) -> Bool {
        (try? coordinateWrite { coordinatedURL in
            guard case .payload(let payload) = loadPayloadOrClearMalformed(at: coordinatedURL),
                  case .visible = visibility(of: payload),
                  payload.urlString == url.absoluteString,
                  payload.generation == generation else {
                return false
            }
            let updated = FitMatchSharedURLHandoff.Payload(
                urlString: payload.urlString,
                createdAt: payload.createdAt,
                generation: payload.generation,
                destination: destination
            )
            let data = try FitMatchSharedURLHandoff.makeEncoder().encode(updated)
            try data.write(to: coordinatedURL, options: .atomic)
            return true
        }) ?? false
    }

    func pendingHandoff() -> Handoff? {
        guard case .available(let handoff) = pendingHandoffOutcome() else {
            return nil
        }
        return handoff
    }

    func pendingHandoffOutcome() -> PendingHandoffReadOutcome {
        do {
            return try coordinateWrite { coordinatedURL in
                switch loadPayloadOrClearMalformed(at: coordinatedURL) {
                case .none:
                    return .none
                case .malformed:
                    return .malformed
                case .storageUnavailable:
                    return .storageUnavailable
                case .payload(let payload):
                    switch visibility(of: payload) {
                    case .visible:
                        return .available(
                            Handoff(
                                urlString: payload.urlString,
                                token: payload.generation,
                                destination: payload.destination
                            )
                        )
                    case .expired:
                        try? removePayload(at: coordinatedURL)
                        return .expired
                    case .malformed:
                        try? removePayload(at: coordinatedURL)
                        return .malformed
                    }
                }
            }
        } catch {
            return .storageUnavailable
        }
    }

    @discardableResult
    func acknowledge(
        urlString expectedURLString: String? = nil,
        generation expectedGeneration: String? = nil,
        destination expectedDestination: FitMatchSharedURLHandoff.Destination? = nil
    ) -> Bool {
        (try? coordinateWrite { coordinatedURL in
            guard case .payload(let payload) = loadPayloadOrClearMalformed(
                at: coordinatedURL
            ) else {
                return false
            }
            guard case .visible = visibility(of: payload) else {
                try removePayload(at: coordinatedURL)
                return false
            }
            if let expectedURLString, payload.urlString != expectedURLString {
                return false
            }
            if let expectedGeneration, payload.generation != expectedGeneration {
                return false
            }
            if let expectedDestination, payload.destination != expectedDestination {
                return false
            }
            try removePayload(at: coordinatedURL)
            return true
        }) ?? false
    }

    func consume() -> String? {
        guard let handoff = pendingHandoff(),
              acknowledge(
                urlString: handoff.urlString,
                generation: handoff.token
              ) else {
            return nil
        }
        return handoff.urlString
    }

    private enum PayloadVisibility {
        case visible
        case expired
        case malformed
    }

    private func visibility(of payload: FitMatchSharedURLHandoff.Payload) -> PayloadVisibility {
        guard payload.schemaVersion == 1,
              !payload.generation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = URL(string: payload.urlString),
              FitMatchProductURLRouting.provider(for: url) != nil else {
            return .malformed
        }
        let age = now().timeIntervalSince(payload.createdAt)
        guard age >= 0 else { return .malformed }
        return age <= FitMatchSharedURLHandoff.timeToLive ? .visible : .expired
    }

    private func loadPayloadOrClearMalformed(
        at coordinatedURL: URL
    ) -> PayloadReadOutcome {
        guard fileManager.fileExists(atPath: coordinatedURL.path) else {
            return .none
        }
        do {
            let data = try Data(contentsOf: coordinatedURL)
            do {
                return .payload(
                    try FitMatchSharedURLHandoff.makeDecoder().decode(
                    FitMatchSharedURLHandoff.Payload.self,
                    from: data
                    )
                )
            } catch {
                try? removePayload(at: coordinatedURL)
                return .malformed
            }
        } catch {
            // A storage failure is not corrupt payload evidence. Keep it in
            // place for retry and let the app distinguish this from malformed
            // data in its user-facing recovery state.
            return .storageUnavailable
        }
    }

    private func removePayload(at coordinatedURL: URL) throws {
        guard fileManager.fileExists(atPath: coordinatedURL.path) else { return }
        try fileManager.removeItem(at: coordinatedURL)
    }

    private func ensureParentDirectory(for coordinatedURL: URL) throws {
        try fileManager.createDirectory(
            at: coordinatedURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    private func coordinateWrite<T>(
        _ work: (URL) throws -> T
    ) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(
            writingItemAt: fileURL,
            options: .forMerging,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                result = .success(try work(coordinatedURL))
            } catch {
                result = .failure(error)
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        guard let result else {
            throw CocoaError(.fileWriteUnknown)
        }
        return try result.get()
    }
}

/// Extraction keeps the exact URL in the extension until a user chooses an
/// action. After publication, retries and Close belong to that generation.
struct FitMatchShareSelection {
    let url: URL
    private(set) var generation: String?

    init(url: URL) {
        self.url = url
    }

    mutating func publish(
        _ destination: FitMatchSharedURLHandoff.Destination,
        in store: FitMatchSharedURLHandoffStore
    ) -> Bool {
        if let generation {
            return store.setDestination(destination, for: url, generation: generation)
        }
        guard let handoff = store.saveHandoff(url, destination: destination) else {
            return false
        }
        generation = handoff.token
        return true
    }

    func cancel(in store: FitMatchSharedURLHandoffStore) {
        guard let generation else { return }
        store.cancel(urlString: url.absoluteString, generation: generation)
    }
}
