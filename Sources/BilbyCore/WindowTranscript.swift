/// A batch recogniser can punctuate every intermediate decoding as if
/// speech had ended there. Only trust an interior boundary repeated on
/// the next decode, or the final decode of the acoustic window.
public struct WindowTranscript: Sendable {
    private var previous: [String] = []
    private var closedWords = 0

    public init() {}

    public mutating func updates(
        _ text: String, final: Bool, at time: Duration, detect: (String) -> Language?
    ) -> [Utterance] {
        // The final decode may merge two sentences. Advancing by sentence
        // count in that case drops all the words after the removed stop.
        let words = text.split(maxSplits: closedWords, whereSeparator: \.isWhitespace)
        let remainder = words.count > closedWords ? String(words[closedWords]) : ""
        var buffer = ClauseBuffer()
        let parts = buffer.consume(Utterance(remainder, isFinal: true)).map(\.text)
        let agreed = zip(previous, parts).prefix(while: ==).count
        let end = final ? parts.count : min(agreed, max(0, parts.count - 1))
        var updates: [Utterance] = []
        for part in parts.prefix(end) {
            updates.append(Utterance(part, isFinal: true, at: time, sourceLanguage: detect(part)))
            closedWords += part.wordCount
        }
        if final {
            if updates.isEmpty { updates.append(Utterance("", isFinal: true, at: time, sourceLanguage: nil)) }
            self = WindowTranscript()
        } else {
            previous = Array(parts.dropFirst(end))
            if var draft = previous.first {
                if let last = draft.last, ClauseBuffer.Policy().terminators.contains(last) { draft.removeLast() }
                updates.append(Utterance(draft, at: time, sourceLanguage: detect(draft)))
            } else {
                updates.append(Utterance("", at: time, sourceLanguage: nil))
            }
        }
        return updates
    }
}
