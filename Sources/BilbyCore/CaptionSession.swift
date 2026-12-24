/// Drives a `CaptionEngine` over a live stream of recognition results.
///
/// Clauses are translated strictly one at a time. Concurrent translation would
/// finish out of order and force lines to be reshuffled on screen, which the
/// transcript forbids — so sequential is not a simplification, it is the design.
public struct CaptionSession: Sendable {
    private let translator: any Translating
    private let target: Language
    private let policy: ClauseBuffer.Policy
    /// How often the unfinished sentence may be retranslated. Translation
    /// costs 0.07 s, so this is about not thrashing, not about cost.
    private let draftInterval: Duration
    private let onOverflow: @Sendable () -> Void
    private let cancellation: SessionCancellation?
    private let firstLineID: Line.ID

    public init(
        translator: any Translating,
        target: Language,
        policy: ClauseBuffer.Policy = ClauseBuffer.Policy(),
        draftInterval: Duration = .milliseconds(400),
        firstLineID: Line.ID = 0,
        onOverflow: @escaping @Sendable () -> Void = {},
        cancellation: SessionCancellation? = nil
    ) {
        self.translator = translator
        self.target = target
        self.policy = policy
        self.draftInterval = draftInterval
        self.firstLineID = firstLineID
        self.onOverflow = onOverflow
        self.cancellation = cancellation
    }

    public func events(from utterances: AsyncStream<Utterance>) -> AsyncStream<CaptionEvent> {
        let cancellation = cancellation ?? SessionCancellation()
        let continuation = BoundedStream<CaptionEvent>(limit: 512, onOverflow: onOverflow)
        // Audio arriving is not progress. This is what did.
        let pulse = Pulse()
        let task = Task {
            // Owned by this task alone, so no lock and no actor are needed.
            var engine = CaptionEngine(policy: policy, firstLineID: firstLineID)

            var lastDraft = ""
            var lastDraftAt: ContinuousClock.Instant?

            for await utterance in utterances {
                guard !Task.isCancelled, !cancellation.isCancelled else { break }
                pulse.heard()
                let events = engine.consume(utterance)
                if utterance.isFinal || engine.nextPending != nil || engine.draftable == nil {
                    lastDraft = ""
                    lastDraftAt = nil
                }
                for event in events { continuation.yield(event) }

                while let line = engine.nextPending {
                    pulse.translating(chars: line.source.count)
                    let translation = try? await translator.translate(line.source, to: target)
                    guard !Task.isCancelled else { break }
                    pulse.translated()
                    for event in engine.resolve(line.id, translation: translation) {
                        continuation.yield(event)
                    }
                }
                guard !Task.isCancelled else { break }

                // The words are recognised about 1.2 s before the model
                // decides the sentence ended. Translating them now is what
                // takes the reader's wait from 1.6 s down to under half.
                if let draft = engine.draftable,
                    draft != lastDraft,
                    lastDraftAt.map({ ContinuousClock.now - $0 >= draftInterval }) ?? true
                {
                    lastDraft = draft
                    lastDraftAt = ContinuousClock.now
                    pulse.translating(chars: draft.count)
                    let text = try? await translator.translate(draft, to: target)
                    guard !Task.isCancelled else { break }
                    pulse.translated()
                    if let text {
                        continuation.yield(.draft(text))
                    } else {
                        lastDraft = ""
                        continuation.yield(.unavailable(nil))
                    }
                }
            }
            continuation.finish()
        }
        // The bar freezing in place is the one failure the user sees and
        // the log used to say nothing about.
        let watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if let line = pulse.report(stage: "captions") { Log.write(line) }
            }
        }
        continuation.onTermination { _ in
            task.cancel()
            watchdog.cancel()
            cancellation.cancel()
        }
        cancellation.onCancel {
            task.cancel()
            watchdog.cancel()
            continuation.finish()
        }
        return continuation.stream
    }
}
