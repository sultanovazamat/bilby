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
        guard let last = source.last else { return true }
        if last.isNumber { return update.dropFirst(source.count).first?.isWhitespace ?? true }
        // The separator and next digit may arrive in separate decodes.
        if last == "." || last == "," || last == ":" {
            return !(source.dropLast().last?.isNumber == true && update.dropFirst(source.count).first?.isNumber == true)
        }
        return true
    }

    public mutating func update(_ translation: String, source: String, at now: Duration, replacing: String? = nil) {
        let words = translation.split(whereSeparator: \.isWhitespace)
        let old = (replacing ?? previous).split(whereSeparator: \.isWhitespace)
        let common = zip(old, words).prefix(while: ==).count
        // A correction can change the word count ("fifteen" to "twenty
        // five"). Keep the surrounding words together. A wholesale
        // rephrasing gets no credit for the width of the preceding draft.
        let correctedMiddle =
            replacing != nil && common > 0 && common < min(old.count, words.count) && old.last == words.last
        let correctedEnd =
            (visible != previous || replacing != nil) && old.count == words.count && common == words.count - 1
        previous = translation
        // Show an opening immediately. Expose every previously visible
        // position, even if its value has changed. Only the newest hypothesis
        // supplies text, so a correction can never inherit a stale word.
        let reveal = max(2, common, visible.wordCount, words.count - 3)
        if source.wordCount >= 5, reveal < words.count, !correctedMiddle, !correctedEnd {
            visible = translation[..<words[reveal].startIndex].trimmed
            // One extra update only when there is an agreed opening to
            // read and all three trailing words are still speculative.
            let withheld = words.count - reveal
            revealAt = now + .milliseconds(withheld == 3 && common >= 2 ? 900 : 450)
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
