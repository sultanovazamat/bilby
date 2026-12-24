import BilbyCore
import BilbySources
import BilbyUI
import Foundation
import Testing
@preconcurrency import Translation

#if compiler(>=6.3)
extension ContextProbe {
    private actor ReplayTranslator: Translating {
        private enum Engine {
            case standard(TranslationSession)
            case bilby(AppleTranslator)
        }
        private let engine: Engine
        private(set) var responses: [String: String] = [:]

        init(fast: Bool) {
            let en = Locale.Language(identifier: "en")
            let ru = Locale.Language(identifier: "ru")
            engine = fast ? .bilby(AppleTranslator()) : .standard(TranslationSession(installedSource: en, target: ru))
        }

        func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
            let result: String
            switch engine {
            case .standard(let session):
                result = try await session.translate(text).targetText
            case .bilby(let translator):
                result = try await translator.translate(text, from: source, to: target)
            }
            responses[text] = result
            return result
        }
    }

    /// Start each turn with a free bar so a previous reading slot cannot
    /// hide the timing difference. The translators stay warm across turns.
    @MainActor
    private func replay(_ updates: [String], every interval: Int, translator: ReplayTranslator) async throws
        -> MultilingualProbe.Turn
    {
        let input = AsyncStream<Utterance>.makeStream()
        let session = CaptionSession(
            translator: translator, target: Language("ru"),
            draftInterval: Self.mode == "matched" ? .zero : .milliseconds(400))
        let events = session.events(from: input.stream)
        let model = CaptionModel()
        var turn = MultilingualProbe.Turn(voice: "", reference: "")
        let start = ContinuousClock.now
        let playback = Task {
            defer { input.continuation.finish() }
            for (index, text) in updates.enumerated() {
                let at = Duration.milliseconds(index * interval)
                try await Task.sleep(until: start + at, clock: .continuous)
                input.continuation.yield(Utterance(text, isFinal: index == updates.count - 1, at: at))
            }
        }
        defer {
            playback.cancel()
            model.onTimedChange = nil
            model.clear()
        }
        func observe() {
            let text = model.pair?.translation ?? ""
            turn.observeTranslation(text.lowercased().split { !$0.isLetter && !$0.isNumber }, at: Int(elapsed(start)))
        }
        model.onTimedChange = observe
        for await event in events {
            if case .unavailable = event { Issue.record("Translation unavailable during replay.") }
            if case .draft = event { turn.draftCount += 1 }
            model.apply(event)
            observe()
        }
        try await playback.value
        try #require(model.lines.count == 1 && model.pair?.settled == true)
        try #require(model.pair?.source == updates.last && model.pair?.translation != nil)
        return turn
    }

    @MainActor
    @Test(.enabled(if: Self.mode == "replay" || Self.mode == "matched"))
    func strategyReplay() async throws {
        guard #available(macOS 26.4, *) else {
            Issue.record("Translation strategy selection requires macOS 26.4.")
            return
        }
        try await requireInstalled(LanguageAvailability())
        try await requireInstalled(LanguageAvailability(preferredStrategy: .lowLatency))
        let translators = [ReplayTranslator(fast: false), ReplayTranslator(fast: true)]
        for translator in translators {
            _ = try await translator.translate("This is a sample.", from: .english, to: Language("ru"))
        }
        let sequences = [
            [
                "Never deploy the new version", "Never deploy the new version of the billing service",
                "Never deploy the new version of the billing service to production before the database migration",
                "Never deploy the new version of the billing service to production before the database migration has finished on all three servers.",
            ],
            [
                "We are going", "We are going to call", "We are going to call off",
                "We are going to call off tomorrow’s launch.",
            ],
            [
                "I ordered fifteen", "I ordered fifteen seats", "I ordered fifty seats",
                "I ordered fifty seats for Friday.",
            ],
            [
                "The total is 15", "The total is 150", "The total is 150 dollars",
                "The total is 150 dollars before tax.",
            ],
            [
                "They said we could", "They said we could not", "They said we could not leave",
                "They said we could not leave until midnight.",
            ],
            [
                "The new build", "The new build uses SQLite", "The new build uses SQLite and PyTorch",
                "The new build uses SQLite and PyTorch for local search.",
            ],
            [
                "She asked whether", "She asked whether we had", "She asked whether we had already booked",
                "She asked whether we had already booked the return train to Paris.",
            ],
            [
                "In the next episode", "In the next episode of The Long Road",
                "In the next episode of The Long Road we visit",
                "In the next episode of The Long Road we visit a village in the mountains.",
            ],
            [
                "If you had told me", "If you had told me about the delay",
                "If you had told me about the delay yesterday",
                "If you had told me about the delay yesterday, I would have stayed at home.",
            ],
            [
                "Do you mind", "Do you mind picking", "Do you mind picking us up",
                "Do you mind picking us up at the airport instead?",
            ],
        ]
        for interval in Self.mode == "matched" ? [400] : [380, 400, 420] {
            var runs = [[MultilingualProbe.Turn](), [MultilingualProbe.Turn]()]
            for (index, sequence) in sequences.enumerated() {
                for variant in index.isMultiple(of: 2) ? [0, 1] : [1, 0] {
                    runs[variant].append(try await replay(sequence, every: interval, translator: translators[variant]))
                }
            }
            for (variant, turns) in runs.enumerated() {
                let first = turns.compactMap(\.firstTranslationMS)
                let stable = turns.compactMap(\.since)
                if Self.mode == "matched" {
                    try #require(turns.allSatisfy { $0.draftCount == 3 })
                }
                try #require(first.count == sequences.count && stable.count == sequences.count)
                let erased = turns.reduce(0) { $0 + $1.erased }
                let words = turns.reduce(0) { $0 + $1.lastWords.count }
                print(
                    "context replay interval=\(interval) fast=\(variant) firstMS=\(first) stableMS=\(stable) erased=\(erased)/\(words)"
                        + " draftCounts=\(turns.map(\.draftCount)) erasedCounts=\(turns.map(\.erased))")
            }
        }
        let standard = await translators[0].responses
        let fast = await translators[1].responses
        let common = Set(standard.keys).intersection(fast.keys).subtracting(["This is a sample."])
        print("context replay common=\(common.count) differing=\(common.count { standard[$0] != fast[$0] })")
        // CaptionSession can coalesce different updates at the throttle boundary.
        // Compare every input directly too, including a separate set of long turns.
        let checks =
            sequences.flatMap { $0 } + [
                "I wouldn't have brought this up if I didn't think it would make a difference.",
                "None of the other passengers remembered seeing her get off at the station.",
                "We will be back in fifteen minutes, sorry, make that fifty minutes.",
                "Don't sign off on the release until all the integration tests have passed.",
                "We ran out of time before we could find out what went wrong with the server.",
                "No one who arrives after the doors close will be allowed into the theatre.",
                "There are fewer than 12 seats available on the 17:45 train to London.",
                "My sister said she would pick him up as soon as she got out of work.",
                "If the station is closed, would you mind dropping me off at the next intersection?",
                "We should have turned left when the road split just after the second bridge.",
                "Before you go, could you please remind me how to spell your last name?",
                "I'd rather stay at home tonight than drive all the way back into town.",
                "You could cut the tension in the room with a knife when he walked in.",
                "It has been raining on and off since we left the airport this morning.",
                "A year ago, the idea of making that trip alone would have terrified me.",
                "The data from the second experiment rules out at least two of the proposed explanations.",
                "An increase from 3.5 percent to 4.2 percent would put us over the limit.",
                "The airport shuttle runs every twenty minutes except on weekends and public holidays.",
                "Version 2.1.3 fixes a problem that only affects people who use two displays.",
                "She was so absorbed in the conversation that she didn't hear the phone ring.",
                "When was the last time you managed to get through a movie without falling asleep?",
                "It doesn't matter how long it takes as long as everyone gets home safely.",
                "The package was addressed to Dr. Green, who hasn't lived here for three years.",
                "Open the folder named Project Notes and move the last three files to the desktop.",
            ]
        var differences = 0
        var longMS = [[Double](), [Double]()]
        for (index, input) in checks.enumerated() {
            var results: [String] = []
            for variant in index.isMultiple(of: 2) ? [0, 1] : [1, 0] {
                let start = ContinuousClock.now
                results.append(try await translators[variant].translate(input, from: .english, to: Language("ru")))
                if index >= checks.count - 24 { longMS[variant].append(elapsed(start)) }
            }
            if results[0] != results[1] { differences += 1 }
        }
        print("context replay direct=\(checks.count) differing=\(differences)")
        print("context longP95MS=\(longMS.map { ContextRun.percentile($0, 0.95) })")
    }
}
#endif
