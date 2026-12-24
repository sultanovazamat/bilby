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

    // Xcode 26.0–26.3 ship an SDK without the strategy overloads.
    // Always use the same strategy for discovery and session creation.
    enum Strategy: Sendable {
        case standard, lowLatency

        var availability: LanguageAvailability {
            #if compiler(>=6.3)
            if #available(macOS 26.4, *), self == .lowLatency {
                return LanguageAvailability(preferredStrategy: .lowLatency)
            }
            #endif
            return LanguageAvailability()
        }

        func makeSession(from source: Language, to target: Language) -> TranslationSession {
            let from = Locale.Language(identifier: source.code)
            let to = Locale.Language(identifier: target.code)
            #if compiler(>=6.3)
            if #available(macOS 26.4, *), self == .lowLatency {
                return TranslationSession(installedSource: from, target: to, preferredStrategy: .lowLatency)
            }
            #endif
            return TranslationSession(installedSource: from, target: to)
        }
    }

    private var sessions: [Pair: (strategy: Strategy, session: TranslationSession)] = [:]
    private let installed: @Sendable (Language, Language, Strategy) async -> Bool

    public init() {
        installed = { source, target, strategy in
            let status = await strategy.availability.status(
                from: Locale.Language(identifier: source.code), to: Locale.Language(identifier: target.code))
            return status == .installed
        }
    }

    init(installed: @escaping @Sendable (Language, Language, Strategy) async -> Bool) {
        self.installed = installed
    }

    func strategy(from source: Language, to target: Language) async throws -> Strategy {
        // Only this pair has a measured replay. Setup may have installed
        // the system model without the low-latency assets.
        try Task.checkCancellation()
        if let cached = sessions[Pair(source: source, target: target)] { return cached.strategy }
        #if compiler(>=6.3)
        if #available(macOS 26.4, *), source == .english, target == Language("ru"),
            await installed(source, target, .lowLatency)
        {
            return .lowLatency
        }
        try Task.checkCancellation()
        #endif
        guard await installed(source, target, .standard) else { throw Failure.unavailable }
        return .standard
    }

    func withInstalledStrategy(
        from source: Language, to target: Language, operation: (Strategy) async throws -> String
    ) async throws -> String {
        let choice = try await strategy(from: source, to: target)
        try Task.checkCancellation()
        do {
            return try await operation(choice)
        } catch TranslationError.notInstalled where choice == .lowLatency {
            // An installed check can succeed just before a session reports
            // missing assets. Try the system route once while the draft is current.
            try Task.checkCancellation()
            guard await installed(source, target, .standard) else { throw Failure.unavailable }
            try Task.checkCancellation()
            return try await operation(.standard)
        }
    }

    public func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
        let pair = Pair(source: source, target: target)
        return try await withInstalledStrategy(from: source, to: target) { choice in
            let session: TranslationSession
            if let cached = sessions[pair], cached.strategy == choice {
                session = cached.session
            } else {
                session = choice.makeSession(from: source, to: target)
                sessions[pair] = (choice, session)
            }
            do {
                return try await session.translate(text).targetText
            } catch {
                Log.failure("translate", error: error)
                if sessions[pair]?.session === session { sessions[pair] = nil }
                throw error
            }
        }
    }
}
