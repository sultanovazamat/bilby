import BilbyCore
import Foundation

/// Parakeet reports the whole recognition window on every update, so this
/// closes each sentence once it has been handed
/// over, and the core sees one sentence at a time instead of an ever-growing
/// monologue.
///
/// Without it the clause buffer prefix-compares the entire meeting several
/// times a second, and a reworded early word makes it decide the text is new
/// and replay every sentence since the meeting began.
final class RunningTranscript: @unchecked Sendable {
    private static let policy = ClauseBuffer.Policy()

    struct Observation {
        let finished: String?
        let remainder: Substring
        let stop: String.Index?

        var tail: String { remainder.trimmingCharacters(in: .whitespaces) }
    }

    private let lock = NSLock()
    /// The part of the transcript already passed on, up to and including the
    /// last sentence the recogniser finished.
    private var closed = ""
    private var latest = ""
    private var changedAt = ContinuousClock.now

    /// The next observation drops everything through its last stop. End
    /// that prefix explicitly so even a verbatim repetition starts fresh.
    func updates(_ whole: String, at time: Duration) -> [Utterance] {
        let observation = observe(whole, pause: nil)
        guard let stop = observation.stop else {
            let tail = observation.tail
            return tail.isEmpty ? [] : [Utterance(tail, at: time)]
        }
        let tail = observation.remainder
        let closed = tail[...stop].trimmingCharacters(in: .whitespaces)
        var events = [Utterance(closed, isFinal: true, at: time)]
        let open = tail[tail.index(after: stop)...].trimmingCharacters(in: .whitespaces)
        if !open.isEmpty { events.append(Utterance(open, at: time)) }
        return events
    }

    var isAtBoundary: Bool {
        lock.lock()
        defer { lock.unlock() }
        return rest(of: latest).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Drains a recognition window exactly once, including short fragments.
    /// The result may be empty: its final utterance still tells ClauseBuffer
    /// to forget its prefix before a fresh recognizer starts from nothing.
    func finish(_ whole: String? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let whole { latest = whole }
        let tail = rest(of: latest).trimmingCharacters(in: .whitespacesAndNewlines)
        closed = latest
        return tail
    }

    /// Hands over whatever has not been passed on and closes it, because the
    /// speaker has stopped. Calling it again hands over nothing: a pause that
    /// lasts does not make the same sentence twice.
    ///
    /// Fewer than `fewest` words are left where they are, for the sentence
    /// they belong to. Closing them anyway and not passing them on lost
    /// "Good morning, everyone", "so far" and "positive" from one short
    /// meeting.
    func close(fewest: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let remainder = rest(of: latest).trimmingCharacters(in: .whitespaces)
        // A stop deferred after a digit is conclusive at a speech endpoint,
        // including in short answers such as "Gate 3.".
        guard remainder.last == "." || remainder.split(whereSeparator: \.isWhitespace).count >= fewest else {
            return nil
        }
        closed = latest
        return remainder
    }

    /// Forgets the session, because the recogniser behind it was replaced
    /// and its transcript starts again from nothing.
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        closed = ""
        latest = ""
        changedAt = ContinuousClock.now
    }

    /// Reports what is new, and — when `pause` is given — the thought that a
    /// silence has just ended. Engines that emit punctuation pass `nil`:
    /// their full stops are a better boundary than any timing guess.
    func observe(_ whole: String, pause: Duration?) -> Observation {
        lock.lock()
        defer { lock.unlock() }

        var finished: String?
        if whole != latest {
            if let pause {
                let previous = rest(of: latest)
                // Four words: shorter fragments are rarely a whole thought, and
                // a stray "yeah" on its own line reads as noise.
                if ContinuousClock.now - changedAt >= pause,
                    previous.split(whereSeparator: \.isWhitespace).count >= 4
                {
                    finished = String(previous)
                    closed = latest
                }
            }
            latest = whole
            changedAt = ContinuousClock.now
        }

        let remainder = rest(of: whole)
        // Everything up to the last finished sentence is the core's business
        // now, not ours.
        let stop = remainder.indices.last { Self.policy.isTerminator(in: remainder, at: $0, isFinal: false) }
        if let end = stop {
            closed = String(whole[..<remainder.index(after: end)])
        }
        return Observation(finished: finished, remainder: remainder, stop: stop)
    }

    /// What has not been passed on yet. A transcript that no longer starts
    /// with what was closed has been reworded behind our back, and dropping a
    /// fixed number of characters from it would cut mid-word.
    private func rest(of whole: String) -> Substring {
        guard whole.hasPrefix(closed) else {
            closed = ""
            return whole[...]
        }
        return whole.dropFirst(closed.count)
    }
}

/// Bound the dependency's token/text caches even during uninterrupted speech.
/// Prefer a sentence or silence boundary; the hard deadline also covers a
/// recognizer that never punctuates or has stopped producing words.
enum RecognitionWindow {
    static func shouldReset(elapsed: TimeInterval, atBoundary: Bool) -> Bool {
        elapsed >= 180 || (elapsed >= 120 && atBoundary)
    }
}
