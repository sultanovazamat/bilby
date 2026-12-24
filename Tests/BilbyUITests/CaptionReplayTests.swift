import BilbyCore
import Testing

@testable import BilbyUI

/// Script time is measured from synthetic speech onset. Sample the pair the
/// viewer sees after each event, including the authoritative final.
@MainActor
@Suite("Caption replay")
struct CaptionReplayTests {
    private struct Sample {
        let ms: Int
        let text: String
        var words: [Substring] { text.split(whereSeparator: \.isWhitespace) }
    }

    private func replay(_ script: [(Int, String, String)]) throws -> [Sample] {
        var engine = CaptionEngine()
        let model = CaptionModel()
        var samples: [Sample] = []
        for (ms, source, translation) in script {
            let final = source.hasSuffix(".")
            let time = Duration.milliseconds(ms)
            for event in engine.consume(Utterance(source, isFinal: final)) { model.apply(event, at: time) }
            if let line = engine.nextPending {
                for event in engine.resolve(line.id, translation: translation) { model.apply(event, at: time) }
            } else {
                model.apply(.draft(translation), at: time)
            }
            let pair = try #require(model.pair)
            #expect(pair.source == source)
            samples.append(Sample(ms: ms, text: try #require(pair.translation)))
        }
        return samples
    }

    private func erased(_ samples: [Sample]) -> Int {
        zip(samples, samples.dropFirst()).reduce(0) { total, pair in
            let (before, after) = pair
            return total + before.words.count - zip(before.words, after.words).prefix(while: ==).count
        }
    }

    @Test("a changing verb does not cost the reader the start of the translation")
    func phrasalVerb() throws {
        let samples = try replay([
            (200, "We are going to call", "Мы собираемся позвонить"),
            (600, "We are going to call off", "Мы собираемся отменить"),
            (1000, "We are going to call off tomorrow’s launch.", "Мы собираемся отменить завтрашний запуск."),
        ])
        let final = try #require(samples.last)
        let stable = samples.indices.first { index in
            samples[index...].allSatisfy { $0.words.starts(with: final.words.prefix(2)) }
        }
        let wrong = samples.filter { $0.words.contains("позвонить") }.count
        print(
            "Synthetic verb replay: first \(samples[0].ms) ms, stable \(stable.map { samples[$0].ms } ?? -1) ms, "
                + "wrong \(wrong), erased \(erased(samples))/\(final.words.count)")
        #expect(wrong == 0)
        #expect(erased(samples) == 0)
        #expect(stable == 0)
        #expect(samples[0].text == "Мы собираемся")
        #expect(samples[1].text == "Мы собираемся отменить")
        #expect(final.text == "Мы собираемся отменить завтрашний запуск.")
    }

    @Test("an intentional correction must reach the screen, even after two matching drafts")
    func correction() throws {
        let samples = try replay([
            (200, "Fifteen people", "Пятнадцать человек"),
            (600, "Fifteen people here", "Пятнадцать человек здесь"),
            (1000, "Fifteen, sorry, fifty people here.", "Пятьдесят человек здесь."),
        ])
        #expect(samples[0].text == "Пятнадцать человек")
        #expect(samples.last?.text == "Пятьдесят человек здесь.")
        #expect(erased(samples) == 3)
    }
}
