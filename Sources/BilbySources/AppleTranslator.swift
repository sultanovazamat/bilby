import BilbyCore
import Foundation
@preconcurrency import Translation

/// Keep Apple's non-Sendable sessions on one actor. A reading language
/// can stay fixed while consecutive speakers need different source models.
public actor AppleTranslator: Translating {
    private struct Pair: Hashable {
        let source: Language
        let target: Language
    }

    enum Failure: Error { case unavailable }

    private var sessions: [Pair: TranslationSession] = [:]
    private let installed: @Sendable (Language, Language) async -> Bool

    public init() {
        installed = { source, target in
            let status = await LanguageAvailability().status(
                from: Locale.Language(identifier: source.code), to: Locale.Language(identifier: target.code))
            return status == .installed
        }
    }

    init(installed: @escaping @Sendable (Language, Language) async -> Bool) {
        self.installed = installed
    }

    public func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
        let pair = Pair(source: source, target: target)
        let session: TranslationSession
        if let cached = sessions[pair] {
            session = cached
        } else {
            // A supported pair still needs a download. Only setup may start one.
            guard await installed(source, target) else { throw Failure.unavailable }
            try Task.checkCancellation()
            session = TranslationSession(
                installedSource: Locale.Language(identifier: source.code),
                target: Locale.Language(identifier: target.code))
            sessions[pair] = session
        }
        do {
            return try await session.translate(text).targetText
        } catch {
            Log.failure("translate", error: error)
            sessions[pair] = nil
            throw error
        }
    }
}
