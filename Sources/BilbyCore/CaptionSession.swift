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
            var lastLanguage: Language?
            var lastDraftAt: ContinuousClock.Instant?
            var draftTranslation: String?

            for await utterance in utterances {
                guard !Task.isCancelled, !cancellation.isCancelled else { break }
                pulse.heard()
                let events = engine.consume(utterance)
                let draft = engine.draftable
                for event in events { continuation.yield(event) }

                // An endpoint can repeat the exact input already translated.
                // The full response belongs only to this uninterrupted draft.
                // A punctuation change or even a throttled edit invalidates it.
                if let draftTranslation, utterance.isFinal, events.count == 1,
                    case .line(let line) = events[0], line.sourceLanguage == lastLanguage,
                    line.source.utf8.elementsEqual(lastDraft.utf8)
                {
                    for event in engine.resolve(line.id, translation: draftTranslation) { continuation.yield(event) }
                }
                if utterance.isFinal || engine.nextPending != nil || draft == nil
                    || lastLanguage != utterance.sourceLanguage
                {
                    lastDraft = ""
                    lastDraftAt = nil
                    draftTranslation = nil
                } else if let draft, !draft.utf8.elementsEqual(lastDraft.utf8) {
                    draftTranslation = nil
                }
                lastLanguage = utterance.sourceLanguage

                while let line = engine.nextPending {
                    guard let source = line.sourceLanguage, !source.matches(target) else {
                        for event in engine.resolve(line.id, translation: nil) { continuation.yield(event) }
                        continue
                    }
                    pulse.translating(chars: line.source.count)
                    let translation = try? await translator.translate(line.source, from: source, to: target)
                    guard !Task.isCancelled else { break }
                    pulse.translated()
                    for event in engine.resolve(line.id, translation: translation) {
                        continuation.yield(event)
                    }
                }
                guard !Task.isCancelled else { break }

                // An extension can wait behind the previous draft. A revision
                // invalidates it, and might be the last update before a pause.
                if let source = utterance.sourceLanguage, !source.matches(target), let draft,
                    draft != lastDraft,
                    !DraftPresentation.stillApplies(lastDraft, to: draft)
                        || lastDraftAt.map({ ContinuousClock.now - $0 >= draftInterval }) ?? true
                {
                    lastDraft = draft
                    lastDraftAt = ContinuousClock.now
                    pulse.translating(chars: draft.count)
                    let text = try? await translator.translate(draft, from: source, to: target)
                    guard !Task.isCancelled else { break }
                    pulse.translated()
                    if let text {
                        draftTranslation = text
                        continuation.yield(.draft(text, sourceLanguage: source))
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
