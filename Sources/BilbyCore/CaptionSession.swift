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
        let worker = Worker(session: self, output: continuation, cancellation: cancellation, pulse: pulse)
        let task = Task { await worker.run(utterances) }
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

    // One worker per stream. The timer and incoming recognition events
    // share isolation, so a late response cannot race a newer source row.
    private actor Worker {
        private struct Draft {
            let text: String
            let language: Language
            let started: ContinuousClock.Instant
            var translation: String?
        }

        private struct Deferred {
            let text: String
            let task: Task<Void, Never>
            var started = false
        }

        private let session: CaptionSession
        private let output: BoundedStream<CaptionEvent>
        private let cancellation: SessionCancellation
        private let pulse: Pulse
        private var last: Draft?
        private var deferred: Deferred?

        init(
            session: CaptionSession, output: BoundedStream<CaptionEvent>, cancellation: SessionCancellation,
            pulse: Pulse
        ) {
            self.session = session
            self.output = output
            self.cancellation = cancellation
            self.pulse = pulse
        }

        func run(_ utterances: AsyncStream<Utterance>) async {
            defer {
                deferred?.task.cancel()
                deferred = nil
                output.finish()
            }
            var engine = CaptionEngine(policy: session.policy, firstLineID: session.firstLineID)
            var previousAudioTime: Duration?
            for await utterance in utterances {
                guard !Task.isCancelled, !cancellation.isCancelled else { break }
                pulse.heard()
                let events = engine.consume(utterance)
                let draft = engine.draftable
                let boundary =
                    utterance.isFinal || engine.nextPending != nil || draft == nil
                    || last?.language != utterance.sourceLanguage
                for event in events { output.yield(event) }

                let endpoint = utterance.isFinal && events.count == 1 ? engine.nextPending : nil
                if let deferred {
                    // Identical partials must not keep postponing the same request.
                    if !boundary, let draft, draft.utf8.elementsEqual(deferred.text.utf8) { continue }
                    await retire(deferred, endpoint: endpoint)
                    guard !Task.isCancelled, !cancellation.isCancelled else { break }
                }

                if let endpoint, let last, let translation = last.translation, matches(endpoint, last.text) {
                    for event in engine.resolve(endpoint.id, translation: translation) { output.yield(event) }
                }
                if boundary {
                    last = nil
                    previousAudioTime = nil
                } else if let draft, let text = last?.text, !draft.utf8.elementsEqual(text.utf8) {
                    // Even an edit inside the throttle invalidates endpoint reuse.
                    last?.translation = nil
                }

                while let line = engine.nextPending {
                    guard let source = line.sourceLanguage, !source.matches(session.target) else {
                        for event in engine.resolve(line.id, translation: nil) { output.yield(event) }
                        continue
                    }
                    let translation = await translate(line.source, from: source)
                    guard !Task.isCancelled else { break }
                    for event in engine.resolve(line.id, translation: translation) { output.yield(event) }
                }
                guard !Task.isCancelled, !cancellation.isCancelled else { break }
                guard let language = utterance.sourceLanguage, !language.matches(session.target),
                    let draft, draft != last?.text
                else { continue }
                let audioGap = utterance.at - (previousAudioTime ?? utterance.at)
                previousAudioTime = utterance.at

                // Keep the leading throttle during speech. If recognition goes
                // quiet, a single timer delivers the most recent skipped extension.
                if let last, DraftPresentation.stillApplies(last.text, to: draft),
                    ContinuousClock.now - last.started < session.draftInterval
                {
                    // Early TDT passes advance 420 ms each. Variable decoding
                    // time can bunch those passes together. Allow another
                    // interval for the next pass before inferring a pause.
                    let interval = session.draftInterval
                    let quiet = audioGap >= interval ? interval * 2 : interval
                    let task = Task {
                        do { try await Task.sleep(for: quiet) } catch { return }
                        guard !Task.isCancelled, !cancellation.isCancelled else { return }
                        deferred?.started = true
                        await translateDraft(draft, from: language, delayed: true)
                        deferred = nil
                    }
                    deferred = Deferred(text: draft, task: task)
                } else {
                    await translateDraft(draft, from: language, delayed: false)
                }
            }
        }

        // Yield the new source first. Then join the old call before starting
        // another translation, even if the translator ignores cancellation.
        private func retire(_ request: Deferred, endpoint: Line?) async {
            deferred = nil
            if !request.started || !matches(endpoint, request.text) { request.task.cancel() }
            await withTaskCancellationHandler {
                await request.task.value
            } onCancel: {
                request.task.cancel()
            }
        }

        private func matches(_ endpoint: Line?, _ text: String) -> Bool {
            guard let endpoint, endpoint.sourceLanguage == last?.language else { return false }
            return endpoint.source.utf8.elementsEqual(text.utf8)
        }

        private func translate(_ text: String, from language: Language) async -> String? {
            pulse.translating(chars: text.count)
            defer { pulse.translated() }
            return try? await session.translator.translate(text, from: language, to: session.target)
        }

        private func translateDraft(_ text: String, from language: Language, delayed: Bool) async {
            let started = ContinuousClock.now
            let result = await translate(text, from: language)
            guard !Task.isCancelled, !cancellation.isCancelled else { return }
            if let result {
                last = Draft(text: text, language: language, started: started, translation: result)
            } else {
                last = nil
            }
            // The endpoint took ownership while translation was in flight.
            if delayed && deferred == nil { return }
            if let result {
                output.yield(.draft(result, sourceLanguage: language))
            } else {
                output.yield(.unavailable(nil))
            }
        }
    }
}
