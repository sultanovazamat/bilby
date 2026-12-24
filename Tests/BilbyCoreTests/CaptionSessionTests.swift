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

    @Test("the last extension before a pause reaches translation without another recognition event")
    func extensionBeforeSilence() async {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"))
        let input = AsyncStream<Utterance>.makeStream()
        let events = session.events(from: input.stream)
        let latest = "We should not deploy"
        let endpoint = Utterance(latest, isFinal: true)
        // A missing trailing draft must fail the test rather than hang the suite.
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            input.continuation.finish()
        }
        defer { timeout.cancel() }
        for text in ["We should", "We should not", latest] { input.continuation.yield(Utterance(text)) }
        var drafts: [String] = []
        var settled: [String] = []
        for await event in events {
            if case .draft(let text, _) = event {
                drafts.append(text)
                if text == "[ru] " + latest {
                    input.continuation.yield(endpoint)
                    input.continuation.finish()
                }
            }
            if case .translated(_, let text) = event { settled.append(text) }
        }
        #expect(drafts == ["[ru] We should", "[ru] " + latest])
        #expect(settled == ["[ru] " + latest])
        #expect(await recorder.inputs == ["We should", latest])
    }

    @Test("a burst of partials followed by an endpoint cancels the sleeping draft")
    func endpointDuringThrottle() async {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .seconds(10))
        let words = "We should not deploy before the migration has completed".split(separator: " ")
        let updates = (2...words.count).map { Utterance(words.prefix($0).joined(separator: " ")) }
        let final = words.joined(separator: " ") + "."
        let inputs = updates + [Utterance(final, isFinal: true)]
        var drafts = 0
        for await event in session.events(from: stream(inputs)) {
            if case .draft = event { drafts += 1 }
        }
        #expect(drafts == 1)
        #expect(await recorder.inputs == ["We should", final])
    }

    @Test("a slow decoder delivering two results close together does not trigger a draft between regular passes")
    func decoderJitter() async throws {
        let recorder = RecordingTranslator()
        let session = CaptionSession(translator: recorder, target: Language("ru"), draftInterval: .milliseconds(200))
        let input = AsyncStream<Utterance>.makeStream()
        defer { input.continuation.finish() }
        let events = session.events(from: input.stream)
        input.continuation.yield(Utterance("Please wait", at: .zero))
        input.continuation.yield(Utterance("Please wait here", at: .milliseconds(220)))
        for await event in events {
            if case .live("Please wait here", _) = event {
                try await Task.sleep(for: .milliseconds(275))
                input.continuation.yield(Utterance("Please wait here today.", isFinal: true, at: .milliseconds(440)))
                input.continuation.finish()
            }
        }
        #expect(await recorder.inputs == ["Please wait", "Please wait here today."])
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
        private let stallOn: Int
        private let failAfterRelease: Bool
        private(set) var inputs: [String] = []
        private(set) var overlapped = false

        init(started: AsyncStream<Void>.Continuation, stallOn: Int = 1, failAfterRelease: Bool = false) {
            self.started = started
            self.stallOn = stallOn
            self.failAfterRelease = failAfterRelease
        }

        func translate(_ text: String, from source: Language, to language: Language) async throws -> String {
            if waiting != nil { overlapped = true }
            inputs.append(text)
            guard inputs.count == stallOn else { return source.code + " " + text }
            let result = await withCheckedContinuation { continuation in
                waiting = continuation
                started.yield(())
                started.finish()
            }
            if failAfterRelease { throw EchoTranslator.Failed() }
            return result
        }

        func release() {
            waiting?.resume(returning: "Finished after Stop")
            waiting = nil
        }
    }

    @Test("Stop and restart do not adopt a delayed response from the previous stream")
    func stopDuringDelayedDraft() async {
        let started = AsyncStream<Void>.makeStream()
        let translator = StalledTranslator(started: started.continuation, stallOn: 2)
        let input = AsyncStream<Utterance>.makeStream()
        let cancellation = SessionCancellation()
        let session = CaptionSession(
            translator: translator, target: Language("ru"), draftInterval: .milliseconds(100),
            cancellation: cancellation)
        let events = session.events(from: input.stream)
        input.continuation.yield(Utterance("We should"))
        input.continuation.yield(Utterance("We should wait"))
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            Issue.record("The delayed request failed to start or Stop waited for translation")
            started.continuation.finish()
            await translator.release()
        }
        defer { timeout.cancel() }
        for await _ in started.stream { break }
        cancellation.cancel()
        input.continuation.finish()
        var drafts: [String] = []
        for await event in events {
            if case .draft(let text, _) = event { drafts.append(text) }
        }
        #expect(drafts == ["en We should"])
        let fresh = CaptionSession(translator: translator, target: Language("ru"))
        await translator.release()
        let next = stream([Utterance("We should wait", isFinal: true)])
        var received: [CaptionEvent] = []
        for await event in fresh.events(from: next) { received.append(event) }
        #expect(received.count == 2)
        #expect(received.last == .translated(0, "en We should wait"))
    }

    @Test(
        "a newer source appears during a delayed request even if the translator ignores cancellation",
        arguments: [
            (Utterance("We should not deploy", isFinal: true), false),
            (Utterance("We should not deploy", isFinal: true), true),
            (Utterance("We should not deploy.", isFinal: true), false),
            (Utterance("We cannot proceed"), false),
            (Utterance("We should not deploy", sourceLanguage: Language("de")), false),
        ])
    func supersedeDuringRequest(next: Utterance, fail: Bool) async {
        let started = AsyncStream<Void>.makeStream()
        let translator = StalledTranslator(started: started.continuation, stallOn: 2, failAfterRelease: fail)
        let input = AsyncStream<Utterance>.makeStream()
        let session = CaptionSession(translator: translator, target: Language("ru"), draftInterval: .milliseconds(100))
        let events = session.events(from: input.stream)
        let extensionText = "We should not deploy"
        input.continuation.yield(Utterance("We should"))
        input.continuation.yield(Utterance(extensionText))
        let sender = Task {
            for await _ in started.stream {
                input.continuation.yield(next)
                input.continuation.finish()
            }
        }
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            Issue.record("Source was blocked on a stale translation")
            input.continuation.finish()
            await translator.release()
        }
        defer {
            timeout.cancel()
            sender.cancel()
        }
        var received: [CaptionEvent] = []
        for await event in events {
            received.append(event)
            switch event {
            case .line: await translator.release()
            case .live(let text, let language)
            where text == next.text && language == next.sourceLanguage && !next.isFinal:
                await translator.release()
            default: break
            }
        }
        #expect(await !translator.overlapped)
        #expect(!received.contains(.draft("Finished after Stop")))
        #expect(!received.contains(.unavailable(nil)))
        if next.isFinal && next.text == extensionText && !fail {
            #expect(await translator.inputs == ["We should", extensionText])
            #expect(received.last == .translated(0, "Finished after Stop"))
        } else {
            #expect(await translator.inputs == ["We should", extensionText, next.text])
            let language = next.sourceLanguage ?? .english
            let result = language.code + " " + next.text
            #expect(received.last == (next.isFinal ? .translated(0, result) : .draft(result, sourceLanguage: language)))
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
