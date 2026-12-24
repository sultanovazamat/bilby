import BilbyCore
import Testing

@testable import BilbyUI

/// Script time is measured from synthetic speech onset. Sample the pair the
/// viewer sees after each event, including the authoritative final.
@MainActor
@Suite("Caption replay")
struct CaptionReplayTests {
    @Test("a last-word correction reaches the bar immediately during a handoff")
    func lastWordEdit() {
        var draft = DraftPresentation()
        let revised = "Отправляемся с платформы номер пять"
        draft.update(
            revised, source: "We leave from platform number five", at: .zero,
            replacing: "Отправляемся с платформы номер три")
        #expect(draft.visible == revised)
        #expect(draft.revealAt == nil)
    }

    @Test("a correction with the same surrounding words is readable in full even if its length changes")
    func anchoredEdit() {
        var draft = DraftPresentation()
        let revision = "Нам нужно двадцать пять мест"
        draft.update(
            revision, source: "We need to reserve twenty five seats", at: .zero,
            replacing: "Нам нужно пятнадцать мест")
        #expect(draft.visible == revision)
        #expect(draft.revealAt == nil)
    }

    @Test("a rephrased translation cannot inherit positions based on word count alone")
    func rewrittenDraft() {
        var draft = DraftPresentation()
        draft.update(
            "Никогда не обновляйте сервер ночью", source: "Never update the server at night", at: .zero,
            replacing: "Мы будем обновлять сервер завтра")
        #expect(draft.visible == "Никогда не")
        draft.advance(to: .milliseconds(450))
        #expect(draft.visible == "Никогда не обновляйте сервер ночью")
    }

    @Test("only a three-word ending after an agreed opening gets one extra update")
    func delayedEnding() {
        var draft = DraftPresentation()
        let source = "The last train leaves the central station"
        let text = "Последний поезд отправляется с вокзала"
        var first = DraftPresentation()
        first.update(text, source: source, at: .zero)
        first.advance(to: .milliseconds(450))
        #expect(first.visible == text)
        draft.update("Последний поезд", source: "The last train", at: .zero)
        draft.update(text, source: source, at: .zero)
        #expect(draft.visible == "Последний поезд")
        draft.advance(to: .milliseconds(899))
        #expect(draft.visible == "Последний поезд")
        var confirmed = draft
        confirmed.update(text, source: source, at: .milliseconds(899))
        #expect(confirmed.visible == text)
        draft.advance(to: .milliseconds(900))
        #expect(draft.visible == text)
    }

    @Test("the unconfirmed end of a growing clause does not displace the agreed prefix")
    func changingTail() {
        var presentation = DraftPresentation()
        presentation.update("Мы будем готовы", source: "We will be", at: .zero)
        presentation.update(
            "Мы будем готовы к началу работ", source: "We will be ready for the start", at: .milliseconds(400))
        #expect(presentation.visible == "Мы будем готовы")
        presentation.update(
            "Мы будем готовы к запуску завтра", source: "We will be ready for the launch tomorrow",
            at: .milliseconds(800))
        #expect(presentation.visible == "Мы будем готовы к")
        presentation.advance(to: .milliseconds(1250))
        #expect(presentation.visible == "Мы будем готовы к запуску завтра")
    }

    @Test("a longer revision changes a visible number immediately and never splices drafts")
    func correctedPrefix() {
        var presentation = DraftPresentation()
        presentation.update("Нужно пятнадцать мест", source: "We need fifteen seats", at: .zero)
        let correction = "Нужно пятьдесят мест на следующий рейс"
        presentation.update(correction, source: "We need fifty seats for the next flight", at: .milliseconds(410))
        #expect(presentation.visible.hasPrefix("Нужно пятьдесят"))
        #expect(correction.hasPrefix(presentation.visible))
        presentation.update(
            "Нам не нужны места на этот рейс", source: "We do not need seats for this flight", at: .milliseconds(820))
        #expect(presentation.visible.hasPrefix("Нам не нужны"))
    }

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

    @Test("a shared opening can reverse after a pause while the previous sentence is still readable")
    func lateNegation() throws {
        let model = CaptionModel()
        var engine = CaptionEngine()
        let previous = "Последний поезд отправляется через двадцать минут."
        let original = "The last train leaves in twenty minutes"
        model.apply(.live(original), at: .zero)
        model.apply(.draft(previous), at: .zero)
        model.advance(to: .seconds(1))
        for event in engine.consume(Utterance(original + ".", isFinal: true)) {
            model.apply(event, at: .seconds(3))
        }
        model.apply(.translated(0, previous), at: .seconds(3))
        let held = try #require(model.pair)
        #expect(held.settled && held.translation == previous)

        // The first sentence has earned reading credit. Even a long pause
        // after two matching openings does not confirm the next assertion.
        model.apply(.live("The bridge is open"), at: .milliseconds(3900))
        model.apply(.draft("Мост открыт"), at: .milliseconds(3980))
        model.apply(.live("The bridge is open to traffic"), at: .milliseconds(4320))
        model.apply(.draft("Мост открыт для движения"), at: .milliseconds(4400))
        model.advance(to: .milliseconds(4850))
        #expect(model.pair == held)
        let final = "The bridge is not open to traffic."
        for event in engine.consume(Utterance(final, isFinal: true)) {
            model.apply(event, at: .milliseconds(5220))
        }
        #expect(model.pair == held)
        let corrected = "Мост закрыт для движения."
        model.apply(.translated(1, corrected), at: .milliseconds(5300))
        #expect(model.pair == .init(source: final, translation: corrected, settled: true))
        #expect(model.lines.map(\.translation) == [previous, corrected])
    }
}
