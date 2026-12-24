import BilbyCore
import Testing

@testable import BilbyUI

@Suite("Caption model")
@MainActor
struct CaptionModelTests {
    @Test("an exposed number at the end of a long draft is corrected as soon as its replacement arrives")
    func numericHandoff() {
        let model = CaptionModel()
        model.apply(.live("We need to reserve fifteen seats"), at: .zero)
        model.apply(.draft("Нам нужно забронировать пятнадцать мест"), at: .zero)
        model.advance(to: .milliseconds(900))
        #expect(model.pair?.translation == "Нам нужно забронировать пятнадцать мест")
        model.apply(.live("We need to reserve fifty seats"), at: .seconds(1))
        model.apply(.draft("Нам нужно забронировать пятьдесят мест"), at: .milliseconds(1100))
        #expect(model.pair?.translation == "Нам нужно забронировать пятьдесят мест")
    }

    @Test("only a ready final can use reading time earned by the preceding draft")
    func readingCredit() {
        var engine = CaptionEngine()
        let model = CaptionModel()
        let translated = "The train will leave the station in twenty minutes"
        for event in engine.consume(Utterance("Der Zug fährt in zwanzig Minuten")) { model.apply(event, at: .zero) }
        model.apply(.draft(translated), at: .zero)
        model.advance(to: .milliseconds(900))
        #expect(model.pair?.translation == translated)
        for event in engine.consume(Utterance("Der Zug fährt in zwanzig Minuten.", isFinal: true)) {
            model.apply(event, at: .seconds(3))
        }
        model.apply(.translated(0, translated + "."), at: .seconds(3))
        model.apply(.live("Next turn"), at: .milliseconds(3400))
        model.apply(.draft("Next draft"), at: .milliseconds(3450))
        for event in engine.consume(Utterance("Next turn.", isFinal: true)) {
            model.apply(event, at: .milliseconds(3500))
        }
        model.apply(.translated(1, "Next final"), at: .milliseconds(3600))
        model.advance(to: .milliseconds(3899))
        #expect(model.pair?.translation == translated + ".")
        model.advance(to: .milliseconds(3900))
        #expect(model.pair?.translation == "Next final")
        #expect(model.pair?.settled == true)
        model.apply(.live("Third turn"), at: .seconds(4))
        model.apply(.draft("Third draft"), at: .milliseconds(4100))
        let originalEnd = Duration.seconds(3) + .milliseconds(50 * (translated.count + 1))
        model.advance(to: originalEnd)
        #expect(model.pair?.translation == "Next final")
        model.advance(to: originalEnd + .milliseconds(900))
        #expect(model.pair?.translation == "Third draft")
    }

    @Test("an early draft cannot displace a finished pair even when the opening was already readable")
    func noEarlyGuess() {
        var engine = CaptionEngine()
        let model = CaptionModel()
        let text = "The train is ready to leave the station."
        model.apply(.live("Ready now"), at: .zero)
        model.apply(.draft(text), at: .zero)
        for event in engine.consume(Utterance("Ready now.", isFinal: true)) { model.apply(event, at: .seconds(2)) }
        model.apply(.translated(0, text), at: .seconds(2))
        model.apply(.live("A new question"), at: .milliseconds(2900))
        model.apply(.draft("First guess"), at: .seconds(3))
        #expect(model.pair?.translation == text)
        for event in engine.consume(Utterance("A new question?", isFinal: true)) {
            model.apply(event, at: .milliseconds(3200))
        }
        model.apply(.translated(1, "Last word"), at: .milliseconds(3300))
        #expect(model.pair?.translation == "Last word")
        #expect(model.lines.map(\.translation) == [text, "Last word"])
    }

    @Test("a draft hidden by the previous final cannot earn reading time for the next speaker")
    func hiddenTranslation() {
        let model = CaptionModel()
        var engine = CaptionEngine()
        let text = "This sentence takes longer than one second to read."
        for event in engine.consume(Utterance("One.", isFinal: true)) { model.apply(event, at: .zero) }
        model.apply(.translated(0, text), at: .zero)
        model.apply(.live("Second speaker"), at: .milliseconds(10))
        model.apply(.draft(text), at: .milliseconds(20))
        for event in engine.consume(Utterance("Second speaker.", isFinal: true)) {
            model.apply(event, at: .seconds(2))
        }
        model.apply(.translated(1, text), at: .seconds(2))
        let firstEnd = ReadingTime.duration(for: text)
        model.advance(to: firstEnd)
        for event in engine.consume(Utterance("Third.", isFinal: true)) { model.apply(event, at: firstEnd) }
        model.apply(.translated(2, "Third"), at: firstEnd)
        model.advance(to: firstEnd + .seconds(1))
        #expect(model.pair?.source == "Second speaker.")
        model.advance(to: firstEnd + firstEnd)
        #expect(model.pair?.source == "Third.")
    }

    @Test("a changed suffix gets time for every new character after the unchanged prefix")
    func revisedReadingTime() {
        var engine = CaptionEngine()
        let model = CaptionModel()
        let prefix = "The new price is"
        let corrected = prefix + " fifty dollars per ticket."
        model.apply(.live("Die Preise ändern sich"), at: .zero)
        model.apply(.draft(prefix + " fifteen dollars per ticket."), at: .zero)
        for event in engine.consume(Utterance("Die Preise ändern sich.", isFinal: true)) {
            model.apply(event, at: .seconds(3))
        }
        model.apply(.translated(0, corrected), at: .seconds(3))
        for event in engine.consume(Utterance("New words.", isFinal: true)) {
            model.apply(event, at: .milliseconds(3100))
        }
        model.apply(.translated(1, "Another final"), at: .milliseconds(3200))
        let deadline = Duration.seconds(3) + .milliseconds(50 * (corrected.count - prefix.count))
        model.advance(to: deadline - .milliseconds(1))
        #expect(model.pair?.translation == corrected)
        model.advance(to: deadline)
        #expect(model.pair?.translation == "Another final")
    }

    @Test("a correction can start at the first word of a live turn")
    func firstWordCorrection() {
        let model = CaptionModel()
        model.apply(.live("Fifteen tickets"), at: .zero)
        model.apply(.draft("Пятнадцать билетов"), at: .zero)
        let before = model.pair
        model.apply(.live("Fifty tickets"), at: .milliseconds(300))
        #expect(model.pair == before)
        model.apply(.draft("Пятьдесят билетов"), at: .milliseconds(380))
        #expect(model.pair == .init(source: "Fifty tickets", translation: "Пятьдесят билетов", settled: false))
        model.apply(.live(""), at: .milliseconds(450))
        #expect(model.pair == nil)
    }

    @Test("only the words that supplied a translation determine whether it is still valid")
    func translatingPrefix() {
        let model = CaptionModel()
        model.apply(.live("Order 15"), at: .zero)
        model.apply(.draft("Закажите 15"), at: .zero)
        model.apply(.live("Order 15 seats"), at: .milliseconds(50))
        model.apply(.live("Order 15 tickets"), at: .milliseconds(100))
        #expect(model.pair?.translation == "Закажите 15")
        model.apply(.live("Order 150"), at: .milliseconds(160))
        #expect(model.pair?.source == "Order 15 tickets")
        model.apply(.live("Different opening"), at: .milliseconds(165))
        #expect(model.pair == .init(source: "Different opening", translation: nil, settled: false))
    }

    @Test("the bar replaces a draft atomically when the final contains more words")
    func finalHandoff() throws {
        let model = CaptionModel()
        var engine = CaptionEngine()
        for event in engine.consume(Utterance("We will ship")) { model.apply(event, at: .zero) }
        model.apply(.draft("Мы выпустим"), at: .zero)
        let before = try #require(model.pair)
        for event in engine.consume(Utterance("We will ship tomorrow.", isFinal: true)) {
            model.apply(event, at: .milliseconds(600))
        }
        #expect(model.latest?.source == "We will ship tomorrow.")
        #expect(model.latest?.translation == nil)
        model.advance(to: .milliseconds(684))
        #expect(model.pair == before)
        model.apply(.translated(0, "Мы выпустим завтра."), at: .milliseconds(685))
        #expect(
            model.pair == .init(source: "We will ship tomorrow.", translation: "Мы выпустим завтра.", settled: true))
        model.advance(to: .seconds(1))
        #expect(model.pair?.settled == true)
    }

    @Test("a revision keeps the prior pair together, then shows both corrected rows at once")
    func revisedPair() {
        let model = CaptionModel()
        model.apply(.live("We need fifteen"), at: .zero)
        model.apply(.draft("Нужно пятнадцать"), at: .zero)
        let before = model.pair
        model.apply(.live("We need fifty"), at: .milliseconds(400))
        #expect(model.pair == before)
        model.apply(.draft("Нужно пятьдесят"), at: .milliseconds(480))
        #expect(model.pair == .init(source: "We need fifty", translation: "Нужно пятьдесят", settled: false))
        model.apply(.live("We need thirty"), at: .milliseconds(900))
        model.apply(.unavailable(nil), at: .milliseconds(950))
        #expect(model.pair == .init(source: "We need thirty", translation: nil, settled: false))
    }

    @Test("neither a stalled translation nor another source can extend a handoff")
    func handoffDeadline() {
        let model = CaptionModel()
        model.apply(.live("We need fifteen"), at: .zero)
        model.apply(.draft("Нужно пятнадцать"), at: .zero)
        model.apply(.live("We need fifty"), at: .milliseconds(200))
        model.apply(.live("We need fifty today"), at: .milliseconds(270))
        model.advance(to: .milliseconds(449))
        #expect(model.pair?.source == "We need fifteen")
        model.advance(to: .milliseconds(450))
        #expect(model.pair == .init(source: "We need fifty today", translation: nil, settled: false))
        model.apply(.draft("Сегодня нужно пятьдесят"), at: .milliseconds(480))
        model.apply(.live("We need more"), at: .milliseconds(520))
        model.apply(.live("We need more", sourceLanguage: nil), at: .milliseconds(525))
        #expect(model.pair?.translation == nil)
        model.clear()
        model.advance(to: .seconds(1))
        #expect(model.pair == nil)
    }

    @Test("a slower local translation can take 210 ms without dropping the translated row")
    func delayedDraft() {
        let model = CaptionModel()
        model.apply(.live("We use a library"), at: .zero)
        model.apply(.draft("Мы используем библиотеку"), at: .zero)
        let first = model.pair
        model.apply(.live("We use two libraries"), at: .milliseconds(420))
        model.advance(to: .milliseconds(629))
        #expect(model.pair == first)
        model.apply(.draft("Мы используем две библиотеки"), at: .milliseconds(630))
        #expect(model.pair?.translation == "Мы используем две библиотеки")
        model.apply(.live("We use three libraries"), at: .milliseconds(840))
        model.clear(keepingHistory: true)
        model.advance(to: .seconds(2))
        #expect(model.pair == nil)
    }

    @Test("changing the language withdraws a draft even when the source text agrees")
    func languageChange() {
        let model = CaptionModel()
        model.apply(.live("Test audio"))
        model.apply(.draft("Проверить звук"))
        model.apply(.live("Test audio", sourceLanguage: nil))
        model.apply(.draft("Late", sourceLanguage: Language("en")))
        #expect(model.pair?.translation == nil)
        model.apply(.live("Test audio", sourceLanguage: Language("de")))
        model.apply(.draft("Тестовый звук", sourceLanguage: Language("de")))
        #expect(model.pair?.translation == "Тестовый звук")
        model.apply(.unavailable(nil))
        #expect(model.pair?.translation == nil)
    }

    @Test("a throttled update invalidates the previous tail before its timer fires")
    func staleTail() {
        let model = CaptionModel()
        model.apply(.live("We are going to call"), at: .zero)
        model.apply(.draft("Мы собираемся позвонить"), at: .zero)
        model.apply(.live("We are going to call off"), at: .milliseconds(300))
        model.advance(to: .milliseconds(500))
        #expect(model.draft == "Мы собираемся")
        model.apply(.unavailable(nil), at: .milliseconds(510))
        #expect(model.pair?.translation == nil)
    }

    @Test("a long final gives way to a short answer at the bounded deadline")
    func longThenShort() {
        let model = CaptionModel()
        var engine = CaptionEngine()
        let text =
            "Never deploy the new version of the billing service to production before "
            + "the database migration has finished on all three servers"
        for event in engine.consume(Utterance(text, isFinal: true)) { model.apply(event, at: .zero) }
        model.apply(
            .translated(0, "Никогда не выпускайте обновление до завершения миграции на всех серверах."),
            at: .zero)
        model.apply(.live("All clear"), at: .milliseconds(200))
        model.apply(.draft("Всё готово"), at: .milliseconds(250))
        model.advance(to: .milliseconds(2999))
        #expect(model.pair?.source == text)
        #expect(model.pair?.translation?.hasPrefix("Никогда") == true)
        model.advance(to: .milliseconds(3000))
        #expect(model.pair == .init(source: "All clear", translation: "Всё готово", settled: false))
    }

    @Test("a delayed result from a previous stream cannot change retained history or the new bar")
    func lateResult() {
        let model = CaptionModel()
        var first = CaptionEngine()
        for event in first.consume(Utterance("Old.", isFinal: true)) { model.apply(event) }
        model.clear(keepingHistory: true)
        var second = CaptionEngine(firstLineID: 1)
        for event in second.consume(Utterance("New.", isFinal: true)) { model.apply(event) }
        model.apply(.translated(0, "Late"))
        model.apply(.translated(1, "Now"))
        #expect(model.lines.map(\.translation) == [nil, "Now"])
        #expect(model.pair?.translation == "Now")
    }

    @Test("a failed translation cannot leave the previous draft under a correction")
    func failureAndRestart() throws {
        var engine = CaptionEngine()
        let model = CaptionModel()
        for event in engine.consume(Utterance("We need fifteen")) { model.apply(event) }
        model.apply(.draft("Нужно пятнадцать"))
        for event in engine.consume(Utterance("We need fifty", isFinal: true)) { model.apply(event) }
        let id = try #require(model.latest?.id)
        for event in engine.resolve(id, translation: nil) { model.apply(event) }
        #expect(model.pair?.source == "We need fifty")
        #expect(model.pair?.translation == nil)
        #expect(model.live.isEmpty)
        model.clear(keepingHistory: true)
        #expect(model.pair == nil)
        model.apply(.live("Next"))
        #expect(model.pair?.source == "Next")
    }

    @Test("a finished pair stays readable even if the next draft arrives immediately")
    func pairSwitchesTogether() throws {
        let model = CaptionModel()
        var engine = CaptionEngine()
        for event in engine.consume(Utterance("We need to talk about the runway. And")) { model.apply(event) }
        #expect(model.pair?.source == "We need to talk about the runway.")
        #expect(model.pair?.translation == nil)

        let line = try #require(model.latest)
        for event in engine.resolve(line.id, translation: "Нам нужно поговорить о запасе денег.") { model.apply(event) }
        #expect(
            model.pair
                == CaptionModel.Pair(
                    source: "We need to talk about the runway.", translation: "Нам нужно поговорить о запасе денег.",
                    settled: true))

        model.apply(.live("And then we should"))
        #expect(model.pair?.source == "We need to talk about the runway.")

        model.apply(.draft("А потом нам следует"))
        #expect(model.pair?.source == "We need to talk about the runway.")
        model.advance(to: .seconds(4))
        #expect(
            model.pair
                == CaptionModel.Pair(source: "And then we should", translation: "А потом нам следует", settled: false))
    }

    @Test("one update can settle several lines, with bounded catch-up and no mismatched pairs")
    func burst() {
        var engine = CaptionEngine()
        let model = CaptionModel()
        for event in engine.consume(Utterance("One. Two. Three. Four more")) { model.apply(event, at: .zero) }
        for text in ["Один.", "Два.", "Три."] {
            guard let id = engine.nextPending?.id else {
                Issue.record("missing line")
                return
            }
            for event in engine.resolve(id, translation: text) { model.apply(event, at: .zero) }
        }
        model.apply(.draft("Ещё четыре"), at: .milliseconds(100))
        #expect(model.lines.map(\.translation) == ["Один.", "Два.", "Три."])
        model.advance(to: .milliseconds(899))
        #expect(model.pair == .init(source: "One.", translation: "Один.", settled: true))
        model.advance(to: .milliseconds(900))
        #expect(model.pair == .init(source: "Two.", translation: "Два.", settled: true))
        model.advance(to: .milliseconds(1800))
        #expect(model.pair == .init(source: "Three.", translation: "Три.", settled: true))
        model.advance(to: .milliseconds(2700))
        #expect(model.pair == .init(source: "Four more", translation: "Ещё четыре", settled: false))
    }

    @Test("a longer burst catches up to the latest final without a growing backlog")
    func prolongedBurst() {
        let model = CaptionModel()
        var engine = CaptionEngine()
        for index in 0..<8 {
            for event in engine.consume(Utterance("Line \(index)", isFinal: true)) { model.apply(event, at: .zero) }
            for event in engine.resolve(index, translation: nil) { model.apply(event, at: .zero) }
        }
        model.advance(to: .milliseconds(900))
        model.advance(to: .milliseconds(1800))
        #expect(model.pair?.source == "Line 7")
        #expect(model.lines.count == 8)
    }

    @Test("a pause releases the last word, but clearing the session cancels that release")
    func pause() {
        let model = CaptionModel()
        model.apply(.live("We are going to call"), at: .zero)
        model.apply(.draft("Мы собираемся позвонить"), at: .zero)
        model.advance(to: .milliseconds(449))
        #expect(model.draft == "Мы собираемся")
        model.advance(to: .milliseconds(450))
        #expect(model.draft == "Мы собираемся позвонить")
        model.apply(.live("Another longer sentence starts now"), at: .milliseconds(500))
        model.apply(.draft("Начинается другое предложение"), at: .milliseconds(500))
        model.clear()
        model.apply(.live("Hi"), at: .milliseconds(510))
        model.advance(to: .seconds(2))
        #expect(model.pair == .init(source: "Hi", translation: nil, settled: false))
    }

    @Test("a draft follows its sentence when the sentence closes")
    func draftCarriesOver() throws {
        let model = CaptionModel()
        var engine = CaptionEngine()
        for event in engine.consume(Utterance("Let us begin now")) { model.apply(event) }
        model.apply(.draft("Давайте начнём"))
        for event in engine.consume(Utterance("Let us begin now. So")) { model.apply(event) }
        #expect(
            model.pair == CaptionModel.Pair(source: "Let us begin now.", translation: "Давайте начнём", settled: false))

        let line = try #require(model.latest)
        for event in engine.resolve(line.id, translation: "Давайте начнём.") { model.apply(event) }
        #expect(
            model.pair == CaptionModel.Pair(source: "Let us begin now.", translation: "Давайте начнём.", settled: true))
    }

    @Test("the first words show alone, before any translation exists")
    func firstWords() {
        let model = CaptionModel()
        model.apply(.live("Good morning everyone"))
        #expect(model.pair == CaptionModel.Pair(source: "Good morning everyone", translation: nil, settled: false))
    }

    @Test("history keeps the last five hundred sentences")
    func historyIsCapped() {
        let model = CaptionModel()
        var engine = CaptionEngine()
        for index in 0..<505 {
            for event in engine.consume(Utterance("Sentence \(index).", isFinal: true)) { model.apply(event) }
        }
        #expect(model.lines.count == CaptionModel.historyLimit)
        #expect(model.lines.first?.source == "Sentence 5.")
        #expect(model.lines.last?.source == "Sentence 504.")
    }

    @Test("a switch mid-session keeps the sentences already shown")
    func switchKeepsHistory() {
        let model = CaptionModel()
        var engine = CaptionEngine()
        for event in engine.consume(Utterance("First sentence. Second")) { model.apply(event) }
        model.apply(.draft("Второе"))
        model.clear(keepingHistory: true)
        #expect(model.lines.map(\.source) == ["First sentence."])
        #expect(model.live.isEmpty)
        #expect(model.draft.isEmpty)
        model.clear()
        #expect(model.lines.isEmpty)
    }

    @Test("the status line clears when words arrive and when the session ends")
    func statusClears() {
        let model = CaptionModel()
        model.status = "Getting ready…"
        model.apply(.live(""))
        #expect(model.status == "Getting ready…")
        model.apply(.live("Hello"))
        #expect(model.status == nil)
        model.status = "Listening to Zoom…"
        model.clear()
        #expect(model.status == nil)
    }
}
