/// Delay one new trailing word on longer hypotheses. Agreement is only
/// evidence for display. Nothing here commits a word to the transcript.
public struct DraftPresentation: Sendable {
    public private(set) var visible = ""
    public private(set) var revealAt: Duration?
    private var previous = ""

    public init() {}

    public mutating func update(_ translation: String, source: String, at now: Duration) {
        let words = translation.split(whereSeparator: \.isWhitespace)
        let old = previous.split(whereSeparator: \.isWhitespace)
        let common = zip(old, words).prefix(while: ==).count
        // A replacement for the held word gets through immediately. Holding
        // that slot again would also penalise the correction.
        let corrected = visible != previous && old.count == words.count && common == words.count - 1
        previous = translation
        if source.wordCount >= 5, words.count >= 3, common < words.count, !corrected, let last = words.last {
            visible = translation[..<last.startIndex].trimmed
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
