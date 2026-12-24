import Testing

@testable import BilbyCore

@Suite("Batch recognition windows")
struct WindowTranscriptTests {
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
