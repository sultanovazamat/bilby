/// Decides when recognised speech is complete enough to translate.
///
/// You cannot translate English into Russian word by word: word order and case
/// depend on the whole clause. Cut too early and the translation is wrong; cut
/// too late and the captions lag. That trade-off is the feel of the product,
/// so it lives in one pure type that is tested against text, never audio.
public struct ClauseBuffer: Sendable {

    public struct Policy: Sendable {
        /// Cut here unless the punctuation belongs to a number.
        public var terminators: Set<Character> = [".", "!", "?", "…"]
        /// Cut here only once the clause is already long.
        public var softBreaks: Set<Character> = [",", ";", ":", "—"]
        /// Last-resort cut for speech that never pauses. Boundaries should
        /// come from the speaker stopping, not from a counter — cutting every
        /// twelve words split "it wasn't" from "really that risky" and put the
        /// opposite meaning on screen.
        public var maxWords: Int = 25

        public init() {}

        /// A trailing "3." can still grow into "3.5" on the next decode.
        /// Whitespace, a following word or an endpoint resolves the ambiguity.
        public func isTerminator(in text: Substring, at index: String.Index, isFinal: Bool) -> Bool {
            terminators.contains(text[index]) && !isNumericSeparator(in: text, at: index, isFinal: isFinal)
        }

        fileprivate func isNumericSeparator(in text: Substring, at index: String.Index, isFinal: Bool) -> Bool {
            guard text[index] == "." || text[index] == "," || text[index] == ":",
                index > text.startIndex, text[text.index(before: index)].isNumber
            else { return false }
            let next = text.index(after: index)
            return next == text.endIndex ? !isFinal : text[next].isNumber
        }
    }

    private let policy: Policy
    // Keep only the last committed piece and its offset. A cumulative
    // hypothesis can contain several minutes of already closed speech.
    private var offset = 0
    private var shown = ""
    /// The words spoken since the last clause closed. Recognised long before
    /// the model commits to a full stop, so this is what a draft translates.
    public private(set) var pending = ""

    public init(policy: Policy = Policy()) { self.policy = policy }

    /// Feeds one recognition result and returns the clauses it completed.
    public mutating func consume(_ utterance: Utterance) -> [Clause] {
        var rest = uncommitted(utterance)
        var clauses: [Clause] = []
        let limit = max(1, policy.maxWords)
        while !rest.isEmpty {
            // Look one word ahead. At exactly the limit the last word may
            // still be growing, and a full stop can still complete it.
            let words = rest.split(maxSplits: limit, whereSeparator: \.isWhitespace)
            let end = words.count > limit ? words[limit - 1].endIndex : rest.endIndex
            let window = rest[..<end]
            let cut: Substring.Index
            if let stop = window.indices.first(where: {
                policy.isTerminator(in: rest, at: $0, isFinal: utterance.isFinal)
            }) {
                cut = window.index(after: stop)
            } else if utterance.isFinal && end == rest.endIndex {
                cut = end
            } else if words.count >= limit,
                let soft = window.indices.last(where: {
                    policy.softBreaks.contains(rest[$0])
                        && !policy.isNumericSeparator(in: rest, at: $0, isFinal: utterance.isFinal)
                })
            {
                cut = window.index(after: soft)
            } else if end < rest.endIndex {
                cut = end
            } else {
                break
            }

            let piece = rest[..<cut]
            offset += shown.count
            shown = String(piece)
            rest = rest[cut...]
            let text = piece.trimmed
            if text.contains(where: { $0.isLetter || $0.isNumber }) {
                clauses.append(Clause(text: text, at: utterance.at, sourceLanguage: utterance.sourceLanguage))
            }
        }
        pending = rest.trimmed
        if utterance.isFinal { resetPrefix() }
        return clauses
    }

    private mutating func uncommitted(_ utterance: Utterance) -> Substring {
        let text = utterance.text.dropFirst(offset)
        if text.hasPrefix(shown) { return text.dropFirst(shown.count) }

        // A late final may revise a word in a sentence already shown.
        // Resume at its actual boundary, never at a guessed character
        // inside the following sentence.
        if let last = shown.last, zip(text, shown).prefix(while: ==).count * 2 >= shown.count {
            if policy.terminators.contains(last) {
                if utterance.isFinal,
                    let stop = text.indices.first(where: { policy.isTerminator(in: text, at: $0, isFinal: true) })
                {
                    return text[text.index(after: stop)...]
                }
            } else {
                // The safety cut closed a number of words. A correction
                // before it can change their length without reopening them.
                let count = shown.wordCount
                let words = text.split(maxSplits: count, whereSeparator: \.isWhitespace)
                if count > 0, words.count >= count {
                    let end = words[count - 1].endIndex
                    shown = String(text[..<end])
                    return text[end...]
                }
            }
        }
        resetPrefix()
        return utterance.text[...]
    }

    private mutating func resetPrefix() {
        offset = 0
        shown = ""
    }
}
