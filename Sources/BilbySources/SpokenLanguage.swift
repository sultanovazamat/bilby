import BilbyCore
import NaturalLanguage

/// TDT v3 returns text and timings, with no language identifier. Do not
/// force every input into one of the three languages under evaluation.
enum SpokenLanguage {
    static func detect(_ text: String) -> Language? {
        let words = text.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }
        guard words.count >= 2 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
        guard let best = hypotheses.max(by: { $0.value < $1.value }),
            [.english, .german, .russian].contains(best.key), best.value >= 0.7
        else { return nil }
        return Language(best.key.rawValue)
    }
}

extension WindowTranscript {
    mutating func updates(_ text: String, final: Bool, at time: Duration) -> [Utterance] {
        updates(text, final: final, at: time, detect: SpokenLanguage.detect)
    }
}
