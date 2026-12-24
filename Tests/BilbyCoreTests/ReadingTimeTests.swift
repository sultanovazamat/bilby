import Testing

@testable import BilbyCore

@Suite("Caption reading time")
struct ReadingTimeTests {
    @Test("a disappearance resets credit, even for the same translation")
    func interruption() {
        var reading = ReadingTime()
        let text = "The second train leaves the station at noon."
        let full = ReadingTime.duration(for: text)
        reading.observe(text, at: .zero)
        reading.observe(nil, at: .seconds(1))
        reading.observe(text, at: .seconds(2))
        #expect(reading.remaining(for: text, at: .milliseconds(2150)) == full - .milliseconds(150))
        reading.observe(nil, at: .seconds(3))
        #expect(reading.remaining(for: text, at: .seconds(4)) == full)
    }

    @Test("replacing an opening resets every word after it")
    func revisedOpening() {
        var reading = ReadingTime()
        let text = "Never publish the results before noon."
        reading.observe(text, at: .zero)
        reading.observe("Always publish the results before noon.", at: .seconds(2))
        #expect(reading.remaining(for: text, at: .seconds(3)) == ReadingTime.duration(for: text))
    }

    @Test("an unchanged opening keeps its age while an appended word starts at zero")
    func growingPrefix() {
        var reading = ReadingTime()
        let prefix = "After lunch"
        let text = prefix + " we will go back to the station."
        reading.observe(prefix, at: .zero)
        reading.observe(text, at: .seconds(2))
        #expect(reading.remaining(for: text, at: .seconds(2)) == .milliseconds((text.count - prefix.count) * 50))
        #expect(reading.remaining(for: text, at: .seconds(6)) == .milliseconds(900))
        #expect(ReadingTime.duration(for: String(repeating: text, count: 3)) == .seconds(3))
    }
}
