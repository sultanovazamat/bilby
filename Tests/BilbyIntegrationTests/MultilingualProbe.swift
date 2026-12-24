@preconcurrency import AVFoundation
import BilbyCore
import Foundation
import Testing
import Translation

@testable import BilbySources
@testable import BilbyUI

/// Explicit opt-in only. The ordinary suite never fetches weights or invokes
/// a speech synthesiser. Only synthetic audio and aggregate measurements here.
@Suite("Apple Silicon replay")
struct MultilingualProbe {
    private static let mode = ProcessInfo.processInfo.environment["BILBY_AUDIO_PROBE"] ?? ""

    private actor MeasuredTranslator: Translating {
        private let translator = AppleTranslator()
        private(set) var started = 0
        private(set) var completed = 0
        private(set) var cancelled = 0

        func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
            started += 1
            do {
                let result = try await translator.translate(text, from: source, to: target)
                try Task.checkCancellation()
                completed += 1
                return result
            } catch {
                if Task.isCancelled { cancelled += 1 }
                throw error
            }
        }
    }

    struct Turn {
        let voice: String
        let reference: String
        var expectedLanguage = "en"
        var acceptedOpenings: [String] = []
        var start = 0
        var end = 0
        var output = ""
        var language: String?
        var firstSourceMS: Int?
        var firstLanguage: String?
        var wrongLanguages = 0
        var sourceWords: [Substring] = []
        var sourceErased = 0
        var sourceStableMS: Int?
        var firstMS: Int?
        var finalMS: Int?
        var translatedMS: Int?
        var visibleFinalMS: Int?
        var opening = ""
        var since: Int?
        var firstTranslationMS: Int?
        var firstDraftMS: Int?
        var draftCount = 0
        var lastWords: [Substring] = []
        var wordStarts: [Int] = []
        var erased = 0
        var gapStart: Int?
        var gaps = 0
        var blankMS = 0
        var phoneStart: Int?
        var phoneMS = 0

        // Recognition can revise a draft before the bar is free to show it.
        // Count these revisions separately from visible translation changes.
        mutating func observeSource(_ next: [Substring], language: Language?, at now: Int) {
            if firstSourceMS == nil {
                firstSourceMS = now - start
                firstLanguage = language?.code
            }
            if let language, !language.matches(Language(expectedLanguage)) { wrongLanguages += 1 }
            let shared = zip(sourceWords, next).prefix(while: ==).count
            sourceErased += sourceWords.count - shared
            if sourceWords.prefix(2) != next.prefix(2) {
                sourceStableMS = next.isEmpty ? nil : now - start
            }
            sourceWords = next
        }

        mutating func observeTranslation(_ words: [Substring], at now: Int) {
            observeOpening(words.prefix(2).joined(separator: " "), at: now)
            if words.contains(where: { $0.hasPrefix("позвон") || $0.hasPrefix("звон") }) {
                if phoneStart == nil { phoneStart = now }
            } else if let phoneStart {
                phoneMS += now - phoneStart
                self.phoneStart = nil
            }
            guard !words.isEmpty else {
                wordStarts.removeAll()
                if firstTranslationMS != nil, gapStart == nil {
                    gapStart = now
                    gaps += 1
                }
                return
            }
            if firstTranslationMS == nil { firstTranslationMS = now - start }
            if let gapStart {
                blankMS += now - gapStart
                self.gapStart = nil
            }
            let shared = zip(lastWords, words).prefix(while: ==).count
            erased += lastWords.count - shared
            // A blank invalidates every word's start time even when all
            // the same words reappear. Track later words as well as the opening.
            if shared < wordStarts.count { wordStarts.removeLast(wordStarts.count - shared) }
            wordStarts.append(contentsOf: repeatElement(now - start, count: words.count - wordStarts.count))
            lastWords = words
        }

        // The first visible translation can be a later draft or the final.
        // Endpoints without any draft have no measurable draft wait.
        var draftWaitMS: Int? {
            guard let firstDraftMS, let firstTranslationMS else { return nil }
            return firstTranslationMS - firstDraftMS
        }

        var finalWaitMS: Int? {
            guard let translatedMS, let visibleFinalMS else { return nil }
            return visibleFinalMS - translatedMS
        }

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

    @Test("a gap has a duration and does not turn into a whole sentence of word erasures")
    func gapAccounting() {
        var turn = Turn(voice: "", reference: "", start: 100)
        turn.observeTranslation([], at: 140)
        turn.observeTranslation(words("Мы собираемся позвонить"), at: 200)
        turn.observeTranslation([], at: 320)
        turn.observeTranslation([], at: 340)
        turn.observeTranslation(words("Мы собираемся отменить."), at: 400)
        #expect(turn.firstTranslationMS == 100)
        #expect(turn.phoneMS == 120)
        #expect(turn.gaps == 1 && turn.blankMS == 80)
        #expect(turn.erased == 1)
        #expect(turn.wordStarts == [300, 300, 300])
        turn.observeTranslation(words("Мы собираемся перенести запуск"), at: 500)
        #expect(turn.wordStarts == [300, 300, 400, 400])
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

    @Test("an early result can change language or lose its opening before translation")
    func sourceTiming() {
        var turn = Turn(voice: "", reference: "", start: 100)
        turn.observeSource(words("Will"), language: nil, at: 800)
        turn.observeSource(words("Will it"), language: Language("de"), at: 1220)
        turn.observeSource(words("Can it start"), language: .english, at: 1640)
        turn.observeSource(words("Can it stop?"), language: .english, at: 2060)
        #expect(turn.firstSourceMS == 700)
        #expect(turn.firstLanguage == nil)
        #expect(turn.wrongLanguages == 1)
        #expect(turn.sourceStableMS == 1540)
        #expect(turn.sourceErased == 3)
        #expect(turn.firstTranslationMS == nil && turn.erased == 0)
    }

    @Test("the wait for the bar starts at draft delivery and stops at first display")
    func draftWait() {
        var turn = Turn(voice: "", reference: "", start: 500)
        #expect(turn.draftWaitMS == nil)
        turn.firstDraftMS = 939
        #expect(turn.draftWaitMS == nil)
        turn.observeTranslation(words("Первая версия"), at: 3016)
        turn.observeTranslation(words("Другая версия"), at: 3250)
        #expect(turn.draftWaitMS == 1577)
        turn.firstDraftMS = nil
        #expect(turn.draftWaitMS == nil)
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

    private func preparedTranslator(to target: Language) async throws -> AppleTranslator {
        let translator = AppleTranslator()
        // The first availability lookup on this Mac sometimes misses an
        // installed pair. Allow one second for discovery before timing starts.
        let deadline = ContinuousClock.now + .seconds(1)
        while await LanguageAvailability().status(
            from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: target.code)) != .installed
        {
            try #require(ContinuousClock.now < deadline, "Install the English to Russian translation pair first.")
            try await Task.sleep(for: .milliseconds(200))
        }
        _ = try await translator.translate("This is a sample", from: .english, to: target)
        return translator
    }

    /// Test a possible early opening without enabling it in the app.
    /// The first three source updates grow 420 ms apart. The endpoint can
    /// still replace the entire turn, even after a longer pause.
    @MainActor
    @Test(.enabled(if: Self.mode == "opening"))
    func openingBeforeCorrection() async throws {
        let target = Language("ru")
        let translator = try await preparedTranslator(to: target)
        let cases = [
            ["Can you", "Can you send", "Can you send me the report", "Can you send me the report tomorrow?"],
            ["How far", "How far is", "How far is the next town", "How far is the next town from here?"],
            ["Are you", "Are you ready", "Are you ready to board", "Are you ready to board the train?"],
            ["Will the", "Will the station", "Will the station be open", "Will the station be open on Sunday?"],
            ["Please leave", "Please leave the", "Please leave the door", "Please leave the door unlocked."],
            ["We are", "We are going", "We are going to call", "We are going to call off the meeting."],
            ["I would", "I would like", "I would like you to stay", "I would like you to stay away from the bridge."],
            ["Do you", "Do you know", "Do you know where to change", "Do you know where to change trains?"],
            ["We should", "We should order", "We should order fifteen boxes", "We should order fifty boxes."],
            ["The meeting", "The meeting is", "The meeting is tomorrow", "The meeting is not tomorrow."],
            ["I can", "I can confirm", "I can confirm that it is", "I can confirm that it is not safe."],
            ["We need", "We need to", "We need to turn", "We need to turn down the offer."],
            ["Could you", "Could you bring", "Could you bring the red", "Could you bring the red book instead?"],
            ["The price", "The price is", "The price is fifteen", "The price is fifty dollars."],
            ["Is there", "Is there a", "Is there a direct flight", "Is there a direct flight to London?"],
            ["When will", "When will they", "When will they open", "When will they open the new school?"],
        ]
        var previews = 0
        var stable = 0
        var erased = 0
        var finalWords = 0
        let pauses = [420, 900]
        let updates = [900, 1320, 1740]
        let translationMS = 80
        let lastUpdate = try #require(updates.last)
        let previewAt = lastUpdate + translationMS + 450
        for sources in cases {
            try #require(sources.count == updates.count + 1)
            var translations: [String] = []
            for source in sources {
                translations.append(try await translator.translate(source, from: .english, to: target))
            }
            for pause in pauses {
                let model = CaptionModel()
                var engine = CaptionEngine()
                let prior = "Previous sentence for a reader who needs a little more time."
                model.apply(.live("A previous statement"), at: .zero)
                model.apply(.draft(prior), at: .zero)
                let start = Duration.seconds(3)
                func feed(_ events: [CaptionEvent], at ms: Int) {
                    for event in events { model.apply(event, at: start + .milliseconds(ms)) }
                }
                feed(engine.consume(Utterance("A previous statement", isFinal: true)), at: 0)
                feed(engine.resolve(0, translation: prior), at: 0)

                // The same virtual latency applies to every response.
                for (index, time) in updates.enumerated() {
                    feed(engine.consume(Utterance(sources[index])), at: time)
                    feed([.draft(translations[index])], at: time + translationMS)
                }
                let endpoint = lastUpdate + pause
                var trial = Turn(voice: "", reference: "")
                // Only the last two drafts can agree for 450 ms without
                // another source update. A final cancels a pending preview.
                if previewAt < endpoint {
                    model.advance(to: start + .milliseconds(previewAt))
                    let stillReading = model.pair?.translation == prior
                    try #require(stillReading, "Expected the previous line at the preview deadline")
                    let old = translations[1].split(whereSeparator: \.isWhitespace)
                    let next = translations[2].split(whereSeparator: \.isWhitespace)
                    let common = zip(old, next).prefix(while: ==).count
                    if common >= 2 {
                        let prefix = next.prefix(common).joined(separator: " ")
                        trial.observeTranslation(words(prefix), at: previewAt)
                        previews += 1
                    }
                }
                let final = Utterance(sources[3], isFinal: true)
                feed(engine.consume(final), at: endpoint)
                let held = model.pair?.translation == prior
                try #require(held, "Baseline released the preceding line before the final translation")
                let ready = endpoint + translationMS
                feed(engine.resolve(1, translation: translations[3]), at: ready)
                let finished = model.pair?.settled == true && model.pair?.translation == translations[3]
                try #require(finished, "Baseline missed the final translation")
                trial.observeTranslation(words(translations[3]), at: ready)
                if trial.firstTranslationMS == previewAt, trial.since == previewAt { stable += 1 }
                erased += trial.erased
                finalWords += trial.lastWords.count
            }
        }
        // Translation wording varies by system version. Report observed
        // counts without requiring particular words or writing them to logs.
        print(
            "opening cases=\(cases.count * pauses.count) previews=\(previews) stable=\(stable) "
                + "erased=\(erased)/\(finalWords)")
    }

    /// Isolate translation from recognition using timed partials and a
    /// synthetic 1.4 s endpoint delay. No audio or translation text is logged.
    @MainActor
    @Test(.enabled(if: Self.mode == "pause"))
    func pauseBeforeEndpoint() async throws {
        let target = Language("ru")
        let translator = try await preparedTranslator(to: target)
        for delay in [120, 240, 320, 480] {
            let input = AsyncStream<Utterance>.makeStream()
            let session = CaptionSession(translator: translator, target: target)
            let events = session.events(from: input.stream)
            let model = CaptionModel()
            let updated = "We should not deploy"
            let start = ContinuousClock.now
            let playback = Task {
                defer { input.continuation.finish() }
                input.continuation.yield(Utterance("We should"))
                try await Task.sleep(until: start + .milliseconds(delay), clock: .continuous)
                input.continuation.yield(Utterance(updated))
                try await Task.sleep(until: start + .milliseconds(delay + 1400), clock: .continuous)
                input.continuation.yield(Utterance(updated + ".", isFinal: true))
            }
            defer { playback.cancel() }
            var extensionMS: Int?
            var draftMS: Int?
            var negativeMS: Int?
            var lineMS: Int?
            var finalMS: Int?
            for await event in events {
                model.apply(event)
                let now = ms(ContinuousClock.now - start)
                if case .live(let source, _) = event, source == updated { extensionMS = now }
                if case .draft = event, let extensionMS { draftMS = now - extensionMS }
                if let extensionMS, negativeMS == nil, words(model.pair?.translation ?? "").contains("не") {
                    negativeMS = now - extensionMS
                }
                if case .line = event { lineMS = now }
                if case .translated = event, let lineMS { finalMS = now - lineMS }
            }
            try await playback.value
            print(
                "pause offsetMS=\(delay) sourceMS=\(extensionMS ?? -1) updatedDraftMS=\(draftMS ?? -1) "
                    + "negationMS=\(negativeMS ?? -1) endpointTranslationMS=\(finalMS ?? -1)")
            // A translator can phrase a negative differently. Assert delivery
            // before the endpoint and report the language-specific check separately.
            let first = try #require(extensionMS)
            let endpoint = try #require(lineMS)
            let latency = try #require(draftMS)
            #expect(first + latency < endpoint)
            #expect(finalMS != nil && model.lines.count == 1)
        }
    }

    @MainActor
    @Test(.enabled(if: ["1", "unified", "tdt", "dialogue"].contains(Self.mode)))
    func syntheticSwitches() async throws {
        let switches = Self.mode == "1"
        let dialogue = Self.mode == "dialogue"
        let release = Turn(
            voice: "Samantha", reference: "We will ship the new version on Tuesday.",
            acceptedOpenings: ["мы выпустим", "мы отправим", "мы поставим", "мы доставим", "во вторник"])
        let technical = Turn(
            voice: "Samantha", reference: "We use SQLite and PyTorch for this project.",
            acceptedOpenings: ["мы используем"])
        var turns =
            switches
            ? [
                release,
                Turn(
                    voice: "Anna", reference: "Wir liefern die neue Version am Dienstag.", expectedLanguage: "de",
                    acceptedOpenings: ["мы поставляем", "мы доставляем", "мы поставим", "мы выпускаем", "во вторник"]),
                Turn(voice: "Milena", reference: "Сегодня мы выпускаем новую версию.", expectedLanguage: "ru"),
                Turn(voice: "Anna", reference: "Ja.", expectedLanguage: "de"),
                technical,
                Turn(voice: "Milena", reference: "Давайте задеплоим новую версию на staging.", expectedLanguage: "ru"),
            ]
            : [
                release, technical,
                Turn(
                    voice: "Samantha", reference: "We are going to call off tomorrow’s launch.",
                    acceptedOpenings: ["мы собираемся", "мы отменим", "мы отменяем", "мы планируем"]),
                Turn(
                    voice: "Samantha",
                    reference: "Never deploy the new version of the billing service to production before "
                        + "the database migration has finished on all three servers.",
                    acceptedOpenings: ["никогда не"]),
            ]
        if dialogue {
            turns = [
                Turn(voice: "Daniel", reference: "The last train leaves the station in twenty minutes."),
                Turn(voice: "Samantha", reference: "Can we still get there on time?"),
                Turn(voice: "Karen", reference: "The bridge is closed for repairs today."),
                Turn(voice: "Daniel", reference: "We should take the bus instead."),
                Turn(voice: "Samantha", reference: "Please do not buy the tickets yet."),
                Turn(voice: "Karen", reference: "How much does the return journey cost?"),
                Turn(voice: "Daniel", reference: "The total is fifty dollars for both of us."),
                Turn(voice: "Samantha", reference: "I will meet you at the entrance."),
            ]
        }
        var samples = [Float](repeating: 0, count: 3200)
        for index in turns.indices {
            turns[index].start = samples.count / 16
            samples += try synthesize(turns[index])
            turns[index].end = samples.count / 16
            let gap = dialogue ? [9600, 14400, 19200][index % 3] : (switches ? 19_200 : 38_400)
            samples += [Float](repeating: 0, count: gap)
        }

        let audio = samples
        let path: RecognitionPath = Self.mode == "unified" ? .unified : .multilingual
        if path == .multilingual {
            // Count actual window lengths on the same 16 kHz samples. Some
            // speech ends just before a scheduled pass, or pauses across it.
            var window = SpeechWindow()
            var passes = window.append(audio)
            if let tail = window.finish() { passes.append(tail) }
            let inputSamples = passes.reduce(0) { $0 + $1.samples.count }
            print("TDT passes=\(passes.count) finals=\(passes.filter(\.final).count) windowSamples=\(inputSamples)")
        }
        let recognizer = path.make()
        let ready = await recognizer.warmUp { _ in }
        try #require(ready == .ready)
        for code in ["en", "de"] {
            let status = await LanguageAvailability().status(
                from: Locale.Language(identifier: code), to: Locale.Language(identifier: "ru"))
            print("pair \(code) to ru installed=\(status == .installed)")
        }
        let model = CaptionModel()
        let start = ContinuousClock.now + (switches ? .zero : .seconds(2))
        let stream = recognizer.utterances { Self.paced(audio, start: start) }
        let translator = MeasuredTranslator()
        let session = CaptionSession(translator: translator, target: Language("ru"))
        var drafts = 0
        var translated: [Int] = []
        var owners: [Line.ID: Int] = [:]
        var lines = 0
        // A speaker can start before the preceding translation finishes.
        // Attribute its pending pair to the active recognition event.
        var active: Int?
        // A held pair can change when its timer expires between events.
        // Observe the presentation model at both kinds of transition.
        func observePair() {
            let now = ms(ContinuousClock.now - start)
            guard let pair = model.pair, !pair.source.isEmpty else {
                if let active, turns[active].visibleFinalMS == nil {
                    turns[active].observeTranslation([], at: now)
                }
                return
            }
            // A pending replacement can show the preceding draft even
            // after model.live has changed. The fixtures have distinct finals.
            let index = turns.lastIndex(where: { $0.output.dropFirst() == pair.source }) ?? active
            guard let i = index, turns[i].visibleFinalMS == nil else { return }
            if turns[i].firstMS == nil { turns[i].firstMS = now - turns[i].start }
            turns[i].observeTranslation(words(pair.translation ?? ""), at: now)
            if pair.settled { turns[i].visibleFinalMS = now - turns[i].end }
        }
        model.onTimedChange = observePair
        defer { model.onTimedChange = nil }
        for await event in session.events(from: stream) {
            model.apply(event)
            let now = ms(ContinuousClock.now - start)
            if case .translated(let id, _) = event {
                translated.append(id)
                if let i = owners[id] { turns[i].translatedMS = now - turns[i].end }
            }
            if case .live(let source, let language) = event, !source.isEmpty {
                active = turns.lastIndex(where: { $0.start <= now })
                if let i = active { turns[i].observeSource(words(source), language: language, at: now) }
            }
            if case .draft = event {
                drafts += 1
                if let i = active, turns[i].firstDraftMS == nil { turns[i].firstDraftMS = now - turns[i].start }
            }
            if case .line(let line) = event,
                let i = turns.lastIndex(where: { $0.start <= ms(line.at) })
            {
                active = i
                owners[line.id] = i
                lines += 1
                turns[i].observeSource(words(line.source), language: line.sourceLanguage, at: now)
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
                    + "firstLanguage=\(turn.firstLanguage ?? "-") wrongLanguages=\(turn.wrongLanguages) "
                    + "sourceErased=\(turn.sourceErased) sourceStableMS=\(turn.sourceStableMS ?? -1) "
                    + "firstSourceMS=\(turn.firstSourceMS ?? -1) draftWaitMS=\(turn.draftWaitMS ?? -1) "
                    + "firstPairMS=\(turn.firstMS ?? -1) finalLagMS=\(turn.finalMS ?? -1) "
                    + "visibleFinalMS=\(turn.visibleFinalMS ?? -1) lastingOpeningMS=\(turn.lastingOpeningMS ?? -1) "
                    + "firstTranslationMS=\(turn.firstTranslationMS ?? -1) erased=\(turn.erased)/\(turn.lastWords.count) "
                    + "gaps=\(turn.gaps) blankMS=\(turn.blankMS) phoneMS=\(turn.phoneMS) "
                    + "firstDraftMS=\(turn.firstDraftMS ?? -1) stablePrefixMS=\(turn.since.map { $0 - turn.start } ?? -1) "
                    + "finalWaitMS=\(turn.finalWaitMS ?? -1) lastStableWordMS=\(turn.wordStarts.last ?? -1) "
                    + "stop=\(punctuation)")
        }
        let started = await translator.started
        let completed = await translator.completed
        let cancelled = await translator.cancelled
        // A completed request can still be superseded before its event
        // is emitted. Output count minus completions is not a reuse count.
        print(
            "synthetic lines=\(lines) translated=\(translated) drafts=\(drafts) started=\(started) "
                + "completed=\(completed) cancelled=\(cancelled) failed=\(started - completed - cancelled)"
        )
        #expect(lines == turns.count)
        if switches {
            #expect(turns.prefix(3).map(\.language) == ["en", "de", "ru"])
        } else {
            #expect(turns.allSatisfy { $0.language == "en" && $0.visibleFinalMS != nil })
            #expect(turns.allSatisfy { $0.firstTranslationMS != nil && ($0.finalWaitMS ?? -1) >= 0 })
            for turn in turns {
                if let source = turn.firstSourceMS, let shown = turn.firstMS { #expect(shown >= source) }
                if let draft = turn.firstDraftMS, let shown = turn.firstTranslationMS { #expect(shown >= draft) }
            }
        }
        #expect(model.lines.count == lines)
    }
}
