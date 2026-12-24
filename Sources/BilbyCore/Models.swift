import Foundation

/// A source or reading language, in BCP-47 form.
public struct Language: Hashable, Sendable {
    public let code: String
    public init(_ code: String) { self.code = code }

    public static let english = Language("en")

    /// Recognition can return a region while the reading menu uses bare codes.
    public func matches(_ other: Language) -> Bool {
        Locale.Language(identifier: code).languageCode == Locale.Language(identifier: other.code).languageCode
    }
}

/// One recognition result from the transcriber.
///
/// `text` is the whole utterance so far, not a delta: each update replaces the
/// previous one. While `isFinal` is false the wording may still change.
public struct Utterance: Equatable, Sendable {
    public let text: String
    public let isFinal: Bool
    public let at: Duration
    /// Unified is English. Multilingual callers pass nil for uncertain speech.
    public let sourceLanguage: Language?

    public init(
        _ text: String, isFinal: Bool = false, at: Duration = .zero, sourceLanguage: Language? = .english
    ) {
        self.text = text
        self.isFinal = isFinal
        self.at = at
        self.sourceLanguage = sourceLanguage
    }
}

/// Speech that is complete enough to translate.
public struct Clause: Equatable, Sendable {
    public let text: String
    public let at: Duration
    public let sourceLanguage: Language?

    init(text: String, at: Duration, sourceLanguage: Language? = .english) {
        self.text = text
        self.at = at
        self.sourceLanguage = sourceLanguage
    }
}

/// One caption line on screen. Once translated it is never rewritten.
public struct Line: Equatable, Sendable, Identifiable {
    public let id: Int
    public let source: String
    public let translation: String?
    public let at: Duration
    public let sourceLanguage: Language?
}

extension Line {
    /// A copy carrying its translation, for presentation. `Transcript` still
    /// refuses to translate the same line twice — this only renders it.
    public func translated(_ text: String) -> Line {
        Line(id: id, source: source, translation: text, at: at, sourceLanguage: sourceLanguage)
    }
}

/// Everything the caption bar draws.
public enum CaptionEvent: Equatable, Sendable {
    /// Live source text for the top line, updating word by word.
    case live(String, sourceLanguage: Language? = .english)
    /// A committed line. Its translation is still missing.
    case line(Line)
    /// The translation for a line that was already shown.
    case translated(Line.ID, String)
    /// Settle a line with the original only, or withdraw a failed draft.
    case unavailable(Line.ID?)
    /// A provisional translation of the sentence still being spoken. Unlike a
    /// line it may change, and it exists because waiting for the model to
    /// commit to a full stop costs 1.2 s — measured.
    case draft(String, sourceLanguage: Language = .english)
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var wordCount: Int { split(whereSeparator: \.isWhitespace).count }
}

/// How far the speech recogniser is from being able to caption.
public enum Readiness: Equatable, Sendable {
    case idle
    /// Fetching the model, 0…1. Happens once per machine.
    case downloading(Double)
    /// Loading the model onto this Mac's Neural Engine, which reports
    /// nothing while it happens. The fraction is an estimate from the last
    /// load on this Mac, or nil when there has not been one.
    case preparing(Double?)
    case ready
    /// One sentence a person can act on. The full error is in the log.
    case failed(String)

    public var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    /// Ready or failed: a warm-up that has finished one way or the other.
    public var isSettled: Bool { self == .ready || isFailure }
}

/// What a probe of the system-audio permission found.
public enum AudioAccess: Equatable, Sendable {
    /// Not probed yet. The page shows neither a grant nor a refusal.
    case unknown
    case granted
    case refused
    /// No app has played audio yet, so there was nothing to probe and macOS
    /// has not been asked. Not a refusal.
    case nothingToProbe
}

/// What registering as a login item came to.
public enum LoginItemOutcome: Equatable, Sendable {
    case done
    /// Registered, but macOS wants the user to approve it in Login Items.
    case needsApproval
    case failed
}
