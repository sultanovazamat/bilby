import Synchronization
import Testing

@testable import BilbyCore

@Suite("CaptionSession")
struct CaptionSessionTests {
    private actor PairRecorder: Translating {
        private(set) var pairs: [String] = []

        func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
            pairs.append(source.code + "-" + target.code)
            if text == "Nicht installiert." { throw EchoTranslator.Failed() }
            return source.code + " " + text
        }
    }

    @Test("one reading language across English, German, Russian, uncertain and unavailable turns")
    func sourceRouting() async {
        let recorder = PairRecorder()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .zero)
        let turns: [Utterance] = [
            .init("We ship today.", isFinal: true, sourceLanguage: Language("en")),
            .init("Wir liefern heute.", isFinal: true, sourceLanguage: Language("de")),
            .init("Мы выпускаем сегодня.", isFinal: true, sourceLanguage: Language("ru-RU")),
            .init("OK", isFinal: true, sourceLanguage: nil),
            .init("Nicht installiert.", isFinal: true, sourceLanguage: Language("de")),
        ]
        var events: [CaptionEvent] = []
        for await event in session.events(from: stream(turns)) { events.append(event) }
        let lines = events.compactMap { if case .line(let line) = $0 { line } else { nil } }
        #expect(lines.map(\.source) == turns.map(\.text))
        #expect(lines.map(\.sourceLanguage) == turns.map(\.sourceLanguage))
        #expect(await recorder.pairs == ["en-ru", "de-ru", "de-ru"])
        #expect(events.contains(.translated(0, "en We ship today.")))
        #expect(events.contains(.translated(1, "de Wir liefern heute.")))
        for id in 2...4 { #expect(events.contains(.unavailable(id))) }
    }

    @Test("draft identity includes the language and uncertain or same-language drafts stay original")
    func draftRouting() async {
        let recorder = PairRecorder()
        let session = CaptionSession(translator: recorder, target: Language("ru"))
        let turns: [Utterance] = [
            .init("Test audio", sourceLanguage: Language("en")),
            .init("Test audio", sourceLanguage: Language("de")),
            .init("Test audio", sourceLanguage: nil),
            .init("Всё готово", sourceLanguage: Language("ru")),
        ]
        var events: [CaptionEvent] = []
        for await event in session.events(from: stream(turns)) { events.append(event) }
        #expect(await recorder.pairs == ["en-ru", "de-ru"])
        #expect(events.contains(.draft("de Test audio", sourceLanguage: Language("de"))))
        #expect(events.contains(.live("Test audio", sourceLanguage: nil)))
        #expect(events.last == .live("Всё готово", sourceLanguage: Language("ru")))
    }

    private actor RecordingTranslator: Translating {
        private(set) var inputs: [String] = []
        let failFirst: Bool

        init(failFirst: Bool = false) { self.failFirst = failFirst }

        func translate(_ text: String, from source: Language, to language: Language) async throws -> String {
            inputs.append(text)
            if failFirst && inputs.count == 1 { throw EchoTranslator.Failed() }
            return try await EchoTranslator().translate(text, from: source, to: language)
        }
    }

    @Test("a matching endpoint can settle from the complete draft exactly once")
    func matchingEndpoint() async {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"))
        let text = "Please keep the entire ending"
        let final = Utterance(text, isFinal: true)
        var translations: [CaptionEvent] = []
        for await event in session.events(from: stream([Utterance(text), Utterance(text), final, final])) {
            if case .translated = event { translations.append(event) }
        }
        #expect(await recorder.inputs == [text, text])
        #expect(translations == [.translated(0, "[ru] " + text), .translated(1, "[ru] " + text)])
    }

    @Test("a changed, interrupted, differently encoded or failed draft cannot satisfy a final")
    func invalidatedDraft() async throws {
        let text = "The café"
        let final = Utterance(text, isFinal: true)
        for (sequence, failFirst) in [
            ([Utterance(text), Utterance(text + ".", isFinal: true)], false),
            ([Utterance(text), Utterance(text + " opens"), final], false),
            ([Utterance(text), Utterance(""), final], false),
            ([Utterance(text, sourceLanguage: Language("de")), final], false),
            ([Utterance("The cafe\u{301}"), final], false),
            ([Utterance(text), final], true),
        ] {
            let recorder = RecordingTranslator(failFirst: failFirst)
            let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .seconds(10))
            var last: CaptionEvent?
            for await event in session.events(from: stream(sequence)) { last = event }
            #expect(await recorder.inputs.count == 2)
            let expected = try #require(sequence.last?.text)
            #expect(last == .translated(0, "[ru] " + expected))
        }
    }

    @Test("a numeric continuation bypasses throttling even if its separator arrived first")
    func decimalDuringThrottle() async {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .seconds(10))
        let texts = ["Use version 3.", "Use version 3.5", "Use version 3.5.1"]
        for await _ in session.events(from: stream(texts.map { Utterance($0) })) {}
        #expect(await recorder.inputs == texts)
    }

    @Test("a correction replaces an invalidated draft even while extensions are throttled")
    func correctionDuringThrottle() async {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .seconds(10))
        let inputs = [
            Utterance("We need fifteen"), Utterance("We need fifteen seats"),
            Utterance("We need fifty seats"), Utterance("We need fifty seats"),
        ]
        var drafts: [String] = []
        for await event in session.events(from: stream(inputs)) {
            if case .draft(let text, _) = event { drafts.append(text) }
        }
        #expect(drafts == ["[ru] We need fifteen", "[ru] We need fifty seats"])
    }

    @Test("a longer number is a correction even if the previous digits are a prefix")
    func extendingANumber() async {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .seconds(10))
        for await _ in session.events(from: stream([Utterance("Order 15"), Utterance("Order 150")])) {}
        #expect(await recorder.inputs == ["Order 15", "Order 150"])
    }

    @Test("streaming pieces completing a word still respect the draft interval")
    func wordPiecesDuringThrottle() async {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .seconds(10))
        let inputs = [Utterance("The data"), Utterance("The databa"), Utterance("The database")]
        for await _ in session.events(from: stream(inputs)) {}
        #expect(await recorder.inputs == ["The data"])
    }

    @Test("a growing or single 21-word hypothesis retains its opening at the translator", arguments: [true, false])
    func intactDraft(growing: Bool) async {
        let source =
            "Never deploy the new version of the billing service to production before "
            + "the database migration has finished on all three servers"
        let words = source.split(separator: " ")
        #expect(words.count == 21)
        var inputs = growing ? (1..<words.count).map { Utterance(words.prefix($0).joined(separator: " ")) } : []
        inputs += [Utterance(source), Utterance(source + ".", isFinal: true), Utterance("All clear", isFinal: true)]
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .zero)
        var lines: [Line] = []
        var translations: [Line.ID: String] = [:]
        for await event in session.events(from: stream(inputs)) {
            if case .line(let line) = event { lines.append(line) }
            if case .translated(let id, let text) = event { translations[id] = text }
        }
        let sent = await recorder.inputs
        #expect(sent.dropLast(2).last == source)
        #expect(lines.map(\.source) == [source + ".", "All clear"])
        #expect(lines.allSatisfy { translations[$0.id] == "[ru] " + $0.source })
    }

    @Test("two sentences with identical starts each get their own draft")
    func repeatedDraft() async {
        let session = CaptionSession(translator: EchoTranslator(), target: Language("ru"))
        let inputs = [
            Utterance("Please wait"), Utterance("Please wait here.", isFinal: true), Utterance("Please wait"),
        ]
        var count = 0
        for await event in session.events(from: stream(inputs)) {
            if case .draft = event { count += 1 }
        }
        #expect(count == 2)
    }

    private actor StalledTranslator: Translating {
        private var waiting: CheckedContinuation<String, Never>?
        private let started: AsyncStream<Void>.Continuation

        init(started: AsyncStream<Void>.Continuation) { self.started = started }

        func translate(_ text: String, from source: Language, to language: Language) async throws -> String {
            await withCheckedContinuation { continuation in
                waiting = continuation
                started.yield(())
                started.finish()
            }
        }

        func release() {
            waiting?.resume(returning: "Finished after Stop")
            waiting = nil
        }
    }

    @Test("Stop cancels capture immediately even while translation ignores task cancellation")
    func stopDoesNotWaitForTranslation() async {
        let cancellation = SessionCancellation()
        let captureStopped = Mutex(false)
        cancellation.onCancel { captureStopped.withLock { $0 = true } }
        let started = AsyncStream<Void>.makeStream()
        let translator = StalledTranslator(started: started.continuation)
        let session = CaptionSession(
            translator: translator, target: Language("es"), cancellation: cancellation)
        let events = session.events(from: stream([Utterance("Private sentence.", isFinal: true)]))
        for await _ in started.stream { break }
        cancellation.cancel()
        // The translator is still suspended. Stopping capture must not need
        // its cooperation, and the event stream must already be finished.
        #expect(captureStopped.withLock { $0 })
        var received: [CaptionEvent] = []
        for await event in events { received.append(event) }
        #expect(!received.contains { if case .translated = $0 { true } else { false } })
        await translator.release()
    }

    @Test("a reusable session gets an independent cancellation handle for each stream")
    func independentDefaultCancellation() async {
        let session = CaptionSession(translator: EchoTranslator(), target: Language("es"))
        for _ in 0..<2 {
            var translations = 0
            for await event in session.events(from: stream([Utterance("One sentence.", isFinal: true)])) {
                if case .translated = event { translations += 1 }
            }
            #expect(translations == 1)
        }
    }

    private func run(
        _ utterances: [Utterance], translator: EchoTranslator = EchoTranslator()
    ) async -> [CaptionEvent] {
        let session = CaptionSession(translator: translator, target: Language("ru"))
        var events: [CaptionEvent] = []
        for await event in session.events(from: stream(utterances)) { events.append(event) }
        return events
    }

    @Test("translations arrive in the order the lines were spoken")
    func keepsOrder() async {
        let events = await run([
            Utterance("one."), Utterance("one. two."), Utterance("one. two. three."),
        ])
        let translated = events.compactMap { if case .translated(_, let text) = $0 { text } else { nil } }
        #expect(translated == ["[ru] one.", "[ru] two.", "[ru] three."])
    }

    @Test("one failed translation does not stop the next line")
    func survivesTranslationFailure() async {
        let events = await run(
            [Utterance("one."), Utterance("one. two.")],
            translator: EchoTranslator(failOn: ["one."])
        )
        let translated = events.compactMap { if case .translated(_, let text) = $0 { text } else { nil } }
        #expect(translated == ["[ru] two."])
    }

    /// Measured on a real call: words are recognised about 1.2 s before the
    /// model commits to a full stop. Waiting for it put the reader 1.6 s
    /// behind the speaker, so the unfinished sentence is translated too.
    @Test("the sentence still being spoken is translated before it ends")
    func draftsUnfinishedSpeech() async {
        let events = await run([Utterance("we should ship the beta")])
        let drafts = events.compactMap { if case .draft(let text, _) = $0 { text } else { nil } }
        #expect(drafts == ["[ru] we should ship the beta"])
    }

    @Test("a fragment too short to translate produces no draft")
    func waitsForEnoughWords() async {
        let events = await run([Utterance("we")])
        #expect(!events.contains { if case .draft = $0 { true } else { false } })
    }

    @Test("every line is shown before its translation exists")
    func showsSourceFirst() async {
        let events = await run([Utterance("one.", isFinal: true)])
        let lineIndex = events.firstIndex { if case .line = $0 { true } else { false } }
        let translatedIndex = events.firstIndex { if case .translated = $0 { true } else { false } }
        #expect(lineIndex! < translatedIndex!)
    }

    @Test("a stalled UI gets a bounded backlog and an explicit stop notification")
    func stopsWhenDisplayStopsConsuming() async {
        let notice = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let session = CaptionSession(
            translator: EchoTranslator(), target: Language("es"),
            onOverflow: {
                notice.continuation.yield(())
                notice.continuation.finish()
            })
        let events = session.events(from: stream((0..<2_000).map { Utterance("Sentence \($0).", isFinal: true) }))
        // Deliberately leave events unconsumed until the producer reports overload.
        for await _ in notice.stream { break }
        var received: [CaptionEvent] = []
        for await event in events { received.append(event) }
        #expect(received.count == 512)
        let lines = received.compactMap { if case .line(let line) = $0 { line.id } else { nil } }
        #expect(lines == Array(0..<256))
    }
}
