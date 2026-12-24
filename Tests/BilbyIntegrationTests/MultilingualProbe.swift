@preconcurrency import AVFoundation
import BilbyCore
import BilbySources
import BilbyUI
import Foundation
import Testing
import Translation

/// Explicit opt-in only. The ordinary suite never fetches weights or invokes
/// a speech synthesiser. Only synthetic audio and aggregate measurements here.
@Suite("Apple Silicon replay")
struct MultilingualProbe {
    private struct Turn {
        let voice: String
        let reference: String
        var acceptedOpenings: [String] = []
        var start = 0
        var end = 0
        var output = ""
        var language: String?
        var firstMS: Int?
        var finalMS: Int?
        var visibleFinalMS: Int?
        var opening = ""
        var since: Int?

        // A disappearance or replacement restarts the clock, including
        // between the last draft and the authoritative translation.
        mutating func observeOpening(_ prefix: String, at now: Int) {
            guard prefix != opening else { return }
            opening = prefix
            since = prefix.isEmpty ? nil : now
        }

        var lastingOpeningMS: Int? {
            guard let since, visibleFinalMS != nil, acceptedOpenings.contains(opening) else { return nil }
            return since - start
        }
    }

    @Test("a translated opening must survive until the final pair")
    func lastingOpening() {
        var turn = Turn(voice: "", reference: "", acceptedOpenings: ["мы используем"], start: 500)
        turn.observeOpening("мы используем", at: 700)
        turn.observeOpening("", at: 750)
        turn.observeOpening("мы используем", at: 800)
        turn.observeOpening("мы используем", at: 850)
        #expect(turn.lastingOpeningMS == nil)
        turn.visibleFinalMS = 100
        #expect(turn.lastingOpeningMS == 300)
        turn.observeOpening("они используют", at: 900)
        #expect(turn.lastingOpeningMS == nil)
    }

    private func synthesize(_ turn: Turn) throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let speech = Process()
        speech.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        speech.arguments = [
            "-v", turn.voice, "-r", "160", "-o", url.path, "--file-format=WAVE",
            "--data-format=LEI16@16000", turn.reference,
        ]
        try speech.run()
        speech.waitUntilExit()
        try #require(speech.terminationStatus == 0)
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        let first = try #require(samples.firstIndex { abs($0) > 0.005 })
        let last = try #require(samples.lastIndex { abs($0) > 0.005 })
        return Array(samples[first...last])
    }

    private static func paced(_ samples: [Float], start: ContinuousClock.Instant) -> AsyncStream<AVAudioPCMBuffer> {
        AsyncStream(bufferingPolicy: .bufferingOldest(100)) { sink in
            let delivery = Task.detached {
                defer { sink.finish() }
                guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1) else { return }
                for index in stride(from: 0, to: samples.count, by: 320) {
                    let part = samples[index..<min(index + 320, samples.count)]
                    do {
                        try await Task.sleep(until: start + .seconds(Double(part.endIndex) / 16000), clock: .continuous)
                    } catch { return }
                    guard
                        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(part.count)),
                        let channel = buffer.floatChannelData?[0]
                    else { return }
                    buffer.frameLength = buffer.frameCapacity
                    part.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: part.count) }
                    if case .dropped = sink.yield(buffer) {
                        Issue.record("Audio replay overflow")
                        return
                    }
                }
            }
            sink.onTermination = { _ in delivery.cancel() }
        }
    }

    private func words(_ text: String) -> [Substring] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }
    }

    private func errors(_ turn: Turn) -> Int {
        let reference = words(turn.reference)
        var row = Array(0...reference.count)
        for token in words(turn.output) {
            var next = [row[0] + 1]
            for (i, word) in reference.enumerated() {
                next.append(min(row[i + 1] + 1, next[i] + 1, row[i] + (word == token ? 0 : 1)))
            }
            row = next
        }
        return row[reference.count]
    }

    private func ms(_ time: Duration) -> Int {
        Int(time.components.seconds) * 1000 + Int(time.components.attoseconds / 1_000_000_000_000_000)
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BILBY_AUDIO_PROBE"] == "1"))
    func syntheticSwitches() async throws {
        var turns = [
            Turn(
                voice: "Samantha", reference: "We will ship the new version on Tuesday.",
                acceptedOpenings: ["мы выпустим", "мы отправим", "мы поставим", "мы доставим", "во вторник"]),
            Turn(
                voice: "Anna", reference: "Wir liefern die neue Version am Dienstag.",
                acceptedOpenings: ["мы поставляем", "мы доставляем", "мы поставим", "мы выпускаем", "во вторник"]),
            Turn(voice: "Milena", reference: "Сегодня мы выпускаем новую версию."),
            Turn(voice: "Anna", reference: "Ja."),
            Turn(
                voice: "Samantha", reference: "We use SQLite and PyTorch for this project.",
                acceptedOpenings: ["мы используем"]),
            Turn(voice: "Milena", reference: "Давайте задеплоим новую версию на staging."),
        ]
        var samples = [Float](repeating: 0, count: 3200)
        for index in turns.indices {
            turns[index].start = samples.count / 16
            samples += try synthesize(turns[index])
            turns[index].end = samples.count / 16
            samples += [Float](repeating: 0, count: 19_200)
        }

        let audio = samples
        let recognizer = RecognitionPath.multilingual.make()
        let ready = await recognizer.warmUp { _ in }
        try #require(ready == .ready)
        for code in ["en", "de"] {
            let status = await LanguageAvailability().status(
                from: Locale.Language(identifier: code), to: Locale.Language(identifier: "ru"))
            print("pair \(code) to ru installed=\(status == .installed)")
        }
        let model = CaptionModel()
        let start = ContinuousClock.now
        let stream = recognizer.utterances { Self.paced(audio, start: start) }
        let session = CaptionSession(translator: AppleTranslator(), target: Language("ru"))
        var translated: [Int] = []
        var lines = 0
        // A held pair can change when its timer expires between events.
        // Observe the presentation model at both kinds of transition.
        func observePair() {
            guard let pair = model.pair, !pair.source.isEmpty else { return }
            let now = ms(ContinuousClock.now - start)
            let index =
                pair.source == model.live
                ? turns.lastIndex(where: { $0.start <= now })
                : turns.lastIndex(where: { $0.output.dropFirst() == pair.source })
            guard let i = index else { return }
            if turns[i].firstMS == nil { turns[i].firstMS = now - turns[i].start }
            let opening = words(pair.translation ?? "").prefix(2).joined(separator: " ")
            turns[i].observeOpening(opening, at: now)
            if pair.settled, turns[i].visibleFinalMS == nil { turns[i].visibleFinalMS = now - turns[i].end }
        }
        model.onTimedChange = observePair
        defer { model.onTimedChange = nil }
        for await event in session.events(from: stream) {
            model.apply(event)
            let now = ms(ContinuousClock.now - start)
            if case .translated(let id, _) = event { translated.append(id) }
            if case .line(let line) = event,
                let i = turns.lastIndex(where: { $0.start <= ms(line.at) })
            {
                lines += 1
                turns[i].output += " " + line.source
                turns[i].language = line.sourceLanguage?.code
                turns[i].finalMS = now - turns[i].end
            }
            observePair()
        }
        try await Task.sleep(for: .seconds(3))
        for (i, turn) in turns.enumerated() {
            let punctuation = turn.output.last?.isPunctuation == true
            print(
                "turn \(i + 1) language=\(turn.language ?? "-") errors=\(errors(turn))/\(words(turn.reference).count) "
                    + "firstPairMS=\(turn.firstMS ?? -1) finalLagMS=\(turn.finalMS ?? -1) "
                    + "visibleFinalMS=\(turn.visibleFinalMS ?? -1) lastingOpeningMS=\(turn.lastingOpeningMS ?? -1) "
                    + "stop=\(punctuation)")
        }
        print("synthetic lines=\(lines) translated=\(translated)")
        #expect(lines == turns.count)
        #expect(turns.prefix(3).map(\.language) == ["en", "de", "ru"])
        #expect(model.lines.count == lines)
    }
}
