/// Time for a final caption after crediting only the uninterrupted,
/// word-for-word prefix of the translation that was already on the bar.
public struct ReadingTime: Sendable {
    private var current: String?
    private var words: [Substring] = []
    private var since: [Duration] = []

    public init() {}

    public mutating func observe(_ translation: String?, at now: Duration) {
        guard translation != current else { return }
        current = translation
        let next = (translation ?? "").split(whereSeparator: \.isWhitespace)
        let shared = zip(words, next).prefix(while: ==).count
        since.removeLast(since.count - shared)
        since.append(contentsOf: repeatElement(now, count: next.count - shared))
        words = next
    }

    public static func duration(for text: String, credit: Duration = .zero) -> Duration {
        max(.milliseconds(900), min(.seconds(3), .milliseconds(text.count * 50) - credit))
    }

    public func remaining(for text: String, at now: Duration) -> Duration {
        guard !words.isEmpty else { return Self.duration(for: text) }
        let final = text.split(whereSeparator: \.isWhitespace)
        var credit = Duration.zero
        for (i, word) in final.enumerated() {
            guard i < words.count, words[i] == word else { break }
            // A prefix can only earn its own reading time. A late change
            // to a number or a negation leaves the entire suffix unread.
            let length = text.distance(from: text.startIndex, to: word.endIndex)
            credit = max(credit, min(now - since[i], .milliseconds(length * 50)))
        }
        return Self.duration(for: text, credit: credit)
    }
}
