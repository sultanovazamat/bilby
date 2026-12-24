import Testing

@testable import BilbyCore

@Suite("Batch recognition windows")
struct WindowTranscriptTests {
    @Test("repeated decimals are not evidence of a finished sentence")
    func numericBoundary() {
        var window = WindowTranscript()
        for text in ["Use version 2.7", "Use version 2.7.1"] {
            let updates = window.updates(text, final: false, at: .zero) { _ in .english }
            #expect(updates == [Utterance(text)])
        }
        let final = window.updates("Use version 2.7.1. Ready.", final: true, at: .zero) { _ in .english }
        #expect(final.map(\.text) == ["Use version 2.7.1.", "Ready."])
    }

    @Test("a revised sentence boundary cannot swallow the remainder after a confirmed prefix")
    func lateMerge() {
        var window = WindowTranscript()
        var lines: [String] = []
        for (text, final) in [
            ("We agree. The", false), ("We agree. The next", false),
            ("We agree the next step is clear.", true),
        ] {
            let events = window.updates(text, final: final, at: .zero) { _ in .english }
            lines += events.filter(\.isFinal).map(\.text)
        }
        #expect(lines == ["We agree.", "the next step is clear."])
    }

    @Test("identical sentences are separate turns, including across windows")
    func repetition() {
        var window = WindowTranscript()
        var lines: [String] = []
        for text in ["Same again. Same again.", "Same again."] {
            lines += window.updates(text, final: true, at: .zero) { _ in .english }.map(\.text)
        }
        #expect(lines == Array(repeating: "Same again.", count: 3))
    }
}
