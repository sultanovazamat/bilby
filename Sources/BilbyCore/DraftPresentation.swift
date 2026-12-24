/// Delay up to three new trailing words on longer hypotheses. Agreement is only
/// evidence for display. Nothing here commits a word to the transcript.
public struct DraftPresentation: Sendable {
    public private(set) var visible = ""
    public private(set) var revealAt: Duration?
    private var previous = ""

    public init() {}

    /// The translator and the bar must agree on what invalidates a draft.
    /// Unified can extend an incomplete word every 160 ms. Keep those
    /// extensions throttled, except when they change a numeric value.
    /// For example, "15 seats" extends "15", but "150" replaces it.
    public static func stillApplies(_ source: String, to update: String) -> Bool {
        guard update.hasPrefix(source) else { return false }
        guard source.last?.isNumber == true, let next = update.dropFirst(source.count).first else { return true }
        return next.isWhitespace
    }

    public mutating func update(_ translation: String, source: String, at now: Duration) {
        let words = translation.split(whereSeparator: \.isWhitespace)
        let old = previous.split(whereSeparator: \.isWhitespace)
        let common = zip(old, words).prefix(while: ==).count
        // A replacement for the held word gets through immediately. Holding
        // that slot again would also penalise the correction.
        let corrected = visible != previous && old.count == words.count && common == words.count - 1
        previous = translation
        // Show an opening immediately. Expose every previously visible
        // position, even if its value has changed. Only the newest hypothesis
        // supplies text, so a correction can never inherit a stale word.
        let reveal = max(2, common, visible.wordCount, words.count - 3)
        if source.wordCount >= 5, reveal < words.count, !corrected {
            visible = translation[..<words[reveal].startIndex].trimmed
            revealAt = now + .milliseconds(450)
        } else {
            visible = translation
            revealAt = nil
        }
    }

    // New speech overtook the draft before it could be confirmed. Keep
    // the visible prefix while the translator catches up.
    public mutating func supersede() { revealAt = nil }

    public mutating func advance(to now: Duration) {
        guard let revealAt, now >= revealAt else { return }
        visible = previous
        self.revealAt = nil
    }
}
