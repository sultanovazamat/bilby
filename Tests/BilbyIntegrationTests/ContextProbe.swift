import BilbyCore
import BilbySources
import Foundation
import NaturalLanguage
import Testing
import Translation

@Suite("Subtitle translation context")
struct ContextProbe {
    static let mode = ProcessInfo.processInfo.environment["BILBY_CONTEXT_PROBE"]
    private static let marker = "#7319#"

    private static func separated(_ output: String) -> String? {
        let parts = output.components(separatedBy: marker).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return parts[1]
    }

    @Test func scoringRequiresDistinctSensesAndPreservedDetails() {
        #expect(ContextExample.pairs.count == 24)
        #expect(ContextExample.controls.count == 16)
        for pair in ContextExample.pairs {
            #expect(pair.count == 2)
            #expect(pair[0].current == pair[1].current)
            #expect(pair[0].previous != pair[1].previous)
            #expect(!pair[0].matches(""))
        }
        let port = ContextExample.pairs[4]
        #expect(port[0].matches("Мне нравится порт."))
        #expect(!port[0].matches("Мне нравится портвейн."))
        #expect(!port[1].matches("Порт и портвейн."))
        #expect(ContextExample.controls[9].matches("Нет, нужно 50 билетов."))
        #expect(!ContextExample.controls[9].matches("Не 15, а 50 билетов."))
        #expect(!ContextExample.controls[9].matches("Нужно 150 билетов."))
        #expect(!ContextExample.controls[10].matches("Немедленно установите обновление."))
        #expect(ContextExample.controls[10].matches("Не устанавливайте обновление."))
    }

    @Test func translationBoundaryMustBeUnique() {
        #expect(Self.separated("Было.\n#7319#\n Сейчас. ") == "Сейчас.")
        for output in ["Было. Сейчас.", "A #7319# B #7319# C", "A #7319# ", "#7319# B"] {
            #expect(Self.separated(output) == nil)
        }
    }

    @Test func glossaryAbstainsOnWeakConflictingOrRepeatedCues() {
        func rewrite(_ text: String, margin: Double = 0.25) -> String? {
            ContextGlossary.rewrite(previous: "river", current: text) { input, topic in
                if input == "river" { return topic.hasPrefix("Fishing") ? 0.5 : 0.5 + margin }
                return input.contains("cash") && topic.hasPrefix("Money") ? 0.25 : 0.5
            }
        }
        #expect(rewrite("At the BANK?") == "At the riverbank?")
        #expect(rewrite("bank", margin: 0.01) == nil)
        #expect(rewrite("a bank with cash") == nil)
        #expect(rewrite("bank or bank") == nil)
        #expect(rewrite("bank and bat") == nil)
        #expect(rewrite("banking my_bank") == nil)
    }

    @Test func timingUsesNearestRankAndIncludesSlowWorkFromPreviousDrafts() {
        for pass in 0..<ContextRun.passes {
            let count = ContextRun.examples.count
            let order = ContextRun.order.dropFirst(pass * count).prefix(count)
            #expect(order.sorted() == Array(ContextRun.examples.indices))
        }
        #expect(ContextRun.percentile((1...20).map(Double.init), 0.95) == 19)
        let lag = ContextRun.backlog([590, 410, 350, 100])
        #expect(lag.peak == 200)
        #expect(lag.end == 0)
    }

    func elapsed(_ start: ContinuousClock.Instant) -> Double {
        let time = (ContinuousClock.now - start).components
        return Double(time.seconds) * 1000 + Double(time.attoseconds) / 1e15
    }

    private enum Arm: String, CaseIterable { case current, joined, glossary }

    func requireInstalled(_ availability: LanguageAvailability) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while await availability.status(
            from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "ru")) != .installed
        {
            try #require(ContinuousClock.now < deadline, "Install the English to Russian translation pair first.")
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    #if compiler(>=6.3)
    @Test(.enabled(if: Self.mode == "strategy"))
    func appleStrategies() async throws {
        guard #available(macOS 26.4, *) else {
            Issue.record("Translation strategy selection requires macOS 26.4.")
            return
        }
        try await requireInstalled(LanguageAvailability())
        try await requireInstalled(LanguageAvailability(preferredStrategy: .lowLatency))
        let source = Locale.Language(identifier: "en")
        let target = Locale.Language(identifier: "ru")
        let standard = TranslationSession(installedSource: source, target: target)
        let fast = TranslationSession(installedSource: source, target: target, preferredStrategy: .lowLatency)
        print("context defaultRequestsHighFidelity=\(standard.preferredStrategy == .highFidelity)")
        var runs = [[ContextRun.Sample](), [ContextRun.Sample]()]
        for session in [standard, fast] {
            _ = try await session.translate("This is a sample.")
        }
        for (step, index) in ContextRun.order.enumerated() {
            let input = ContextRun.examples[index].current
            for variant in step.isMultiple(of: 2) ? [0, 1] : [1, 0] {
                let session = variant == 0 ? standard : fast
                let start = ContinuousClock.now
                let text = try await session.translate(input).targetText
                let ms = elapsed(start)
                runs[variant].append(.init(index: index, text: text, ms: ms, firstWordMS: ms, failed: text.isEmpty))
            }
        }
        ContextRun(samples: runs[0]).report("default")
        ContextRun(samples: runs[1]).report("lowLatency")
        print("context strategyDifferences=\(zip(runs[0],runs[1]).count { $0.text != $1.text })")
    }

    #endif

    @Test(.enabled(if: Self.mode == "apple"))
    func appleTranslation() async throws {
        let translator = AppleTranslator()
        func translate(_ input: String) async throws -> String {
            try await translator.translate(input, from: .english, to: Language("ru"))
        }
        try await requireInstalled(LanguageAvailability())
        let start = ContinuousClock.now
        _ = try await translate("This is a sample.")
        let translationMS = elapsed(start)
        let loading = ContinuousClock.now
        let embedding = try #require(NLEmbedding.sentenceEmbedding(for: .english))
        _ = embedding.distance(between: "A warm up.", and: "This is a sample.")
        print("context firstAppleMS=\(Int(translationMS)) firstEmbeddingMS=\(Int(elapsed(loading)))")

        var runs: [Arm: [ContextRun.Sample]] = [:]
        let arms = Arm.allCases
        for (step, index) in ContextRun.order.enumerated() {
            let example = ContextRun.examples[index]
            for offset in arms.indices {
                let arm = arms[(step + offset) % arms.count]
                let began = ContinuousClock.now
                var changed = false
                let text: String
                switch arm {
                case .current:
                    text = try await translate(example.current)
                case .joined:
                    let combined = example.previous + "\n" + Self.marker + "\n" + example.current
                    if !example.previous.contains(Self.marker), !example.current.contains(Self.marker),
                        let result = Self.separated(try await translate(combined))
                    {
                        text = result
                        changed = true
                    } else {
                        text = try await translate(example.current)
                    }
                case .glossary:
                    let revision = ContextGlossary.rewrite(previous: example.previous, current: example.current) {
                        embedding.distance(between: $0, and: $1)
                    }
                    changed = revision != nil
                    text = try await translate(revision ?? example.current)
                }
                let ms = elapsed(began)
                runs[arm, default: []].append(
                    .init(index: index, text: text, ms: ms, firstWordMS: ms, failed: text.isEmpty, changed: changed))
            }
        }
        for arm in arms {
            let samples = try #require(runs[arm])
            #expect(samples.map(\.index) == ContextRun.order)
            ContextRun(samples: samples).report(arm.rawValue)
        }
    }
}
