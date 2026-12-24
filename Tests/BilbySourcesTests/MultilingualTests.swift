import AVFoundation
import BilbyCore
import Testing
import Translation

@testable import BilbySources

@Suite("Local multilingual captions")
struct MultilingualTests {
    @Test("ordinary launch and multilingual warm-up select exactly one recognizer")
    func selection() {
        #expect(RecognitionPath(arguments: ["Bilby"]).make() is UnifiedTranscriber)
        #expect(RecognitionPath(arguments: ["Bilby", "--multilingual"]).make() is MultilingualTranscriber)
    }

    @Test("a stopped prototype never starts the supplied audio source")
    func cancelled() async {
        let cancellation = SessionCancellation()
        cancellation.cancel()
        let recognizer = MultilingualTranscriber(cancellation: cancellation)
        let events = recognizer.utterances {
            Issue.record("capture started after cancellation")
            return AsyncStream { $0.finish() }
        }
        for await _ in events { Issue.record("received speech after cancellation") }
    }

    @Test("language is estimated from the speaker's sentence, not a product name or a short reply")
    func detectLanguage() {
        for (source, code) in [
            ("We use SQLite to store the database.", "en"),
            ("Das neue Release läuft mit SQLite.", "de"),
            ("Сегодня мы выпускаем новую версию.", "ru"),
            ("Давайте задеплоим новую версию на staging.", "ru"),
        ] {
            #expect(SpokenLanguage.detect(source) == Language(code))
        }
        for source in ["Ja", "OK", "PyTorch", "SQLite 3", "Да", ""] {
            #expect(SpokenLanguage.detect(source) == nil)
        }
    }

    @Test("provisional batch punctuation does not commit an incomplete sentence")
    func revisedWindow() {
        var window = WindowTranscript()
        var engine = CaptionEngine()
        for text in ["We will call.", "We will call off the launch."] {
            for update in window.updates(text, final: false, at: .seconds(1)) { _ = engine.consume(update) }
            #expect(engine.transcript.lines.isEmpty)
        }
        #expect(engine.draftable == "We will call off the launch")
        let whole = "We will call off the launch. Heute kommt die neue Version. Это новая версия."
        for update in window.updates(whole, final: true, at: .seconds(4)) { _ = engine.consume(update) }
        #expect(engine.transcript.lines.map { $0.sourceLanguage?.code } == ["en", "de", "ru"])
        #expect(engine.transcript.lines.map(\.source).joined(separator: " ") == whole)
    }

    @Test("silence does not start inference, one pause closes one window and continuous sound is bounded")
    func audioWindows() {
        var window = SpeechWindow()
        let silence = [Float](repeating: 0, count: 320)
        let voice = [Float](repeating: 0.1, count: 320)
        for _ in 0..<100 { #expect(window.append(silence).isEmpty) }
        let updates = (0..<50).flatMap { _ in window.append(voice) }
        #expect(updates.count == 1)
        #expect(updates.first?.final == false)
        let ended = (0..<80).flatMap { _ in window.append(silence) }
        #expect(ended.count == 1)
        #expect(ended.first?.final == true)
        #expect(window.finish() == nil)
        let continuous = (0..<620).flatMap { _ in window.append(voice) }
        #expect(continuous.filter(\.final).count == 1)
        #expect(continuous.allSatisfy { $0.samples.count <= 12 * 16_000 })
        #expect(window.finish()?.final == true)
    }

    @Test("a fresh turn gets an early first pass and an update before its tentative word expires")
    func earlyWindows() {
        var window = SpeechWindow()
        let voice = [Float](repeating: 0.1, count: 16_000 * 2)
        let silence = [Float](repeating: 0, count: 8000)
        for start in [Duration.zero, .milliseconds(2500)] {
            let drafts = window.append(voice)
            #expect(drafts.first.map { $0.at - start <= .milliseconds(800) } == true)
            #expect(drafts.count >= 3)
            for (a, b) in zip(drafts, drafts.dropFirst()) {
                let interval = b.at - a.at
                #expect(interval >= .milliseconds(400) && interval < .milliseconds(450))
            }
            let final = window.append(silence)
            #expect(final.count == 1)
            #expect(final.first?.final == true)
        }
    }

    @Test("the first few passes stay bounded and long speech returns to one decode per second")
    func decodeSchedule() {
        var window = SpeechWindow()
        let voice = [Float](repeating: 0.1, count: 12 * 16_000)
        let updates = window.append(voice)
        let drafts = updates.filter { !$0.final }
        #expect(drafts.count == 15)
        let later = [2460, 2880] + Array(stride(from: 3300, through: 11_300, by: 1000))
        #expect(drafts.dropFirst(4).map { $0.samples.count } == later.map { $0 * 16 })
        #expect(updates.last?.final == true)
        #expect(window.finish() == nil)
    }

    @Test("a 760 ms answer takes only its final pass, even across unaligned buffers")
    func shortAnswer() {
        var window = SpeechWindow()
        let voice = [Float](repeating: 0.1, count: 760 * 16)
        let audio = voice + [Float](repeating: 0, count: 500 * 16)
        let updates = stride(from: 0, to: audio.count, by: 251).flatMap { start in
            window.append(Array(audio[start..<min(start + 251, audio.count)]))
        }
        #expect(updates.count == 1)
        #expect(updates.first?.final == true)
        #expect(updates.first?.samples.count == audio.count)
        #expect(window.finish() == nil)
    }

    @Test("a pause across the first deadline waits for speech and never adds a catch-up pass")
    func quietAcrossFirstPass() {
        var window = SpeechWindow()
        let voice = [Float](repeating: 0.1, count: 320)
        let silence = [Float](repeating: 0, count: 320)
        for _ in 0..<30 { #expect(window.append(voice).isEmpty) }
        for _ in 0..<20 { #expect(window.append(silence).isEmpty) }
        let resumed = window.append(voice)
        #expect(resumed.count == 1)
        #expect(resumed.first?.samples.count == 51 * 320)
        #expect(resumed.first?.final == false)
        for _ in 0..<19 { #expect(window.append(voice).isEmpty) }
        let rest = (0..<25).flatMap { _ in window.append(silence) }
        #expect(rest.count == 1)
        #expect(rest.first?.final == true)
        #expect(window.finish() == nil)
    }

    @Test("a brief hesitation stays inside the window, a half-second pause closes it")
    func pauseBoundary() {
        var window = SpeechWindow()
        let voice = [Float](repeating: 0.1, count: 3200)
        let silence = [Float](repeating: 0, count: 8000)
        _ = window.append(voice)
        let hesitation = window.append(Array(silence.prefix(6400)))
        #expect(hesitation.isEmpty)
        _ = window.append(voice)
        let closed = window.append(silence)
        #expect(closed.count == 1)
        #expect(closed.last?.final == true)
        #expect(closed.last?.at == .milliseconds(800))
    }

    private struct FakeRecognizer: AudioTranscribing {
        func utterances(from source: @escaping @Sendable () -> AsyncStream<AVAudioPCMBuffer>) -> AsyncStream<Utterance>
        {
            AsyncStream { sink in
                var window = WindowTranscript()
                for text in ["We are ready to begin.", "Wir können jetzt anfangen.", "Мы готовы начинать."] {
                    for update in window.updates(text, final: true, at: .zero) { sink.yield(update) }
                }
                sink.finish()
            }
        }
    }

    @Test("only the measured English to Russian pair can prefer the installed low latency model")
    func translationStrategy() async throws {
        let translator = AppleTranslator(installed: { _, _, _ in true })
        let ru = Language("ru")
        let chosen = try await translator.strategy(from: .english, to: ru)
        #if compiler(>=6.3)
        if #available(macOS 26.4, *) {
            #expect(chosen == .lowLatency)
        } else {
            #expect(chosen == .standard)
        }
        #else
        #expect(chosen == .standard)
        #endif
        for (source, target) in [(Language("de"), ru), (.english, Language("de")), (Language("en-US"), ru)] {
            let other = try await translator.strategy(from: source, to: target)
            #expect(other == .standard)
        }
    }

    @Test("a missing fast model preserves the installed system translation path")
    func translationFallback() async throws {
        let translator = AppleTranslator(installed: { _, _, strategy in strategy == .standard })
        let chosen = try await translator.strategy(from: .english, to: Language("ru"))
        #expect(chosen == .standard)
    }

    #if compiler(>=6.3)
    @Test("an installed fast pair can disappear between discovery and translation")
    func missingAfterDiscovery() async throws {
        guard #available(macOS 26.4, *) else { return }
        let translator = AppleTranslator { _, _, _ in true }
        let result = try await translator.withInstalledStrategy(from: .english, to: Language("ru")) { strategy in
            if strategy == .lowLatency { throw TranslationError.notInstalled }
            return "standard"
        }
        #expect(result == "standard")

        let unavailable = AppleTranslator { _, _, strategy in strategy == .lowLatency }
        await #expect(throws: AppleTranslator.Failure.self) {
            try await unavailable.withInstalledStrategy(from: .english, to: Language("ru")) { strategy in
                #expect(strategy == .lowLatency)
                throw TranslationError.notInstalled
            }
        }
        await #expect(throws: TranslationError.self) {
            try await translator.withInstalledStrategy(from: .english, to: Language("ru")) { strategy in
                #expect(strategy == .lowLatency)
                throw TranslationError.internalError
            }
        }
    }

    @Test("stopping during the fast model check prevents a fallback lookup")
    func stopDuringModelCheck() async {
        guard #available(macOS 26.4, *) else { return }
        let translator = AppleTranslator { _, _, strategy in
            #expect(strategy == .lowLatency)
            withUnsafeCurrentTask { $0?.cancel() }
            return false
        }
        let lookup = Task { try await translator.strategy(from: .english, to: Language("ru")) }
        await #expect(throws: CancellationError.self) { try await lookup.value }
    }

    @Test("a cancellation during fallback discovery cannot start a second translation")
    func stopBeforeRetry() async {
        guard #available(macOS 26.4, *) else { return }
        let translator = AppleTranslator { _, _, strategy in
            if strategy == .standard { withUnsafeCurrentTask { $0?.cancel() } }
            return true
        }
        let request = Task {
            try await translator.withInstalledStrategy(from: .english, to: Language("ru")) { strategy in
                #expect(strategy == .lowLatency)
                throw TranslationError.notInstalled
            }
        }
        await #expect(throws: CancellationError.self) { try await request.value }
    }
    #endif

    @Test("a missing pair never opens an Apple session and the stream keeps all originals")
    func missingPair() async {
        let recognizer: any AudioTranscribing = FakeRecognizer()
        let translator = AppleTranslator(installed: { _, _, _ in false })
        let session = CaptionSession(translator: translator, target: Language("ru"))
        let inputs = recognizer.utterances { AsyncStream { $0.finish() } }
        var originals: [Line] = []
        var settled: [Line.ID] = []
        for await event in session.events(from: inputs) {
            switch event {
            case .line(let line): originals.append(line)
            case .unavailable(let id?): settled.append(id)
            case .translated, .draft: Issue.record("unexpected translation")
            default: break
            }
        }
        #expect(originals.map { $0.sourceLanguage?.code } == ["en", "de", "ru"])
        #expect(settled == [0, 1, 2])
    }
}
