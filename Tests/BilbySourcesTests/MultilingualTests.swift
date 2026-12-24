import AVFoundation
import BilbyCore
import Testing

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

    @Test("a missing pair never opens an Apple session and the stream keeps all originals")
    func missingPair() async {
        let recognizer: any AudioTranscribing = FakeRecognizer()
        let translator = AppleTranslator(installed: { _, _ in false })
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
