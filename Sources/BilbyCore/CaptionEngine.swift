/// The caption state machine: recognition results in, screen events out.
///
/// Deliberately synchronous and free of I/O. Every decision about what the user
/// sees is made here, which is why the whole product can be tested with strings.
public struct CaptionEngine: Sendable {
    public private(set) var transcript: Transcript
    private var buffer: ClauseBuffer

    public init(policy: ClauseBuffer.Policy = ClauseBuffer.Policy(), firstLineID: Line.ID = 0) {
        transcript = Transcript(firstID: firstLineID)
        buffer = ClauseBuffer(policy: policy)
    }

    /// The oldest line still waiting to be translated.
    public var nextPending: Line? { transcript.nextPending }

    /// The sentence still being spoken, if it is worth translating yet.
    public var draftable: String? {
        // ClauseBuffer owns the only word limit. A shorter sliding window
        // here silently dropped negations before the sentence was complete.
        buffer.pending.wordCount >= 2 ? buffer.pending : nil
    }

    public mutating func consume(_ utterance: Utterance) -> [CaptionEvent] {
        var events: [CaptionEvent] = []
        for clause in buffer.consume(utterance) {
            events.append(.line(transcript.append(clause)))
        }
        // The live line is the sentence being spoken — what the buffer has not
        // closed yet. Showing the utterance itself put the whole session on
        // screen, because the recogniser reports everything said so far.
        if !utterance.isFinal || events.isEmpty {
            events.append(.live(buffer.pending, sourceLanguage: utterance.sourceLanguage))
        }
        return events
    }

    /// Retire a provisional translation even on failure.
    public mutating func resolve(_ id: Line.ID, translation: String?) -> [CaptionEvent] {
        guard transcript.resolve(id, translation: translation) else { return [] }
        guard let translation else { return [.unavailable(id)] }
        return [.translated(id, translation)]
    }
}
