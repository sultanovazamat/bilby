import BilbyCore
import Foundation
import Observation

/// What the caption bar and the history panel show. The engine's events are
/// the only way in.
@MainActor
@Observable
public final class CaptionModel {
    /// What the bar shows: one sentence and, when there is one, its
    /// translation. Both lines always belong to the same sentence, so the
    /// reader is never shown a translation of something other than the line
    /// above it.
    public struct Pair: Equatable, Sendable {
        public let source: String
        public let translation: String?
        /// False while the translation may still change.
        public let settled: Bool

        public init(source: String, translation: String?, settled: Bool) {
            self.source = source
            self.translation = translation
            self.settled = settled
        }
    }

    /// Enough for a two-hour meeting; more than anyone scrolls back through.
    public static let historyLimit = 500

    /// Source text, updating word by word. Sub-second.
    public private(set) var live = ""
    public private(set) var liveLanguage: Language?
    /// Committed lines, oldest first. A line is never rewritten.
    public private(set) var lines: [Line] = []
    /// Provisional translation of the sentence being spoken. This one may
    /// change — it is shown differently so the reader knows.
    public var draft: String { presentation.visible }
    private var presentation = DraftPresentation()
    private var draftSource = ""
    public private(set) var provisional: String?
    public var status: String?
    public var type = CaptionType(scale: 1)

    private var currentID: Line.ID?
    private var settledThrough: Line.ID?
    private var handoff: (pair: Pair, until: Duration, lineID: Line.ID?)?
    private var held: Pair?
    private var holdUntil: Duration?
    private var nextFinalAt: Duration?
    private var waiting: [Pair] = []
    @ObservationIgnored private var reading = ReadingTime()
    @ObservationIgnored private let start = ContinuousClock.now
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored public var onTimedChange: (() -> Void)?

    public init() {}

    public func clear(keepingHistory: Bool = false) {
        timer?.cancel()
        timer = nil
        currentID = nil
        settledThrough = keepingHistory ? latest?.id : nil
        handoff = nil
        reading = ReadingTime()
        held = nil
        waiting.removeAll()
        holdUntil = nil
        nextFinalAt = nil
        live = ""
        liveLanguage = nil
        if !keepingHistory { lines = [] }
        clearDraft()
        provisional = nil
        status = nil
    }

    public var latest: Line? { lines.last }

    public var pair: Pair? {
        if let held {
            // A ready final can start early. Keep its regular place in the
            // queue so this never brings an unstable draft forward as well.
            if nextFinalAt == nil, let next = waiting.first { return next }
            return held
        }
        if let handoff { return handoff.pair }
        if !live.isEmpty, !draft.isEmpty || currentID == nil || currentID == settledThrough {
            return Pair(source: live, translation: draft.isEmpty ? nil : draft, settled: false)
        }
        if let latest, latest.id == currentID {
            return Pair(
                source: latest.source, translation: latest.translation ?? provisional,
                settled: latest.id == settledThrough)
        }
        return nil
    }

    public func apply(_ event: CaptionEvent) {
        apply(event, at: ContinuousClock.now - start)
        schedule()
    }

    /// Deterministic replay uses the supplied timeline without a wall-clock timer.
    public func apply(_ event: CaptionEvent, at now: Duration) {
        advance(to: now)
        defer { observeDraft(at: now) }
        switch event {
        case .live(let text, let language):
            let basis = draftSource.isEmpty ? live : draftSource
            if liveLanguage != language || !DraftPresentation.stillApplies(basis, to: text) {
                if handoff?.lineID == nil {
                    keepPair(for: text, language: language, at: now)
                }
                clearDraft()
            } else if text != live {
                presentation.supersede()
            }
            live = text
            liveLanguage = language
            if !text.isEmpty { status = nil }
        case .line(let line):
            status = nil
            keepPair(for: line.source, language: line.sourceLanguage, at: now, lineID: line.id)
            lines.append(line)
            if lines.count > Self.historyLimit { lines.removeFirst(lines.count - Self.historyLimit) }
            currentID = line.id
            let body = line.source.trimmingCharacters(in: .punctuationCharacters)
            provisional =
                !draft.isEmpty && line.sourceLanguage == liveLanguage
                    && (line.source == draftSource || body == draftSource) ? draft : nil
            if provisional != nil { handoff = nil }
            live = ""
            liveLanguage = nil
            clearDraft()
        case .translated(let id, let text):
            settle(id, translation: text, at: now)
        case .unavailable(let id):
            if let id {
                settle(id, translation: nil, at: now)
            } else {
                handoff = nil
                clearDraft()
            }
        case .draft(let text, let language):
            guard !live.isEmpty, liveLanguage == language else { return }
            // A same-turn correction may still have visible context
            // even though the invalidated draft was cleared.
            let replacing = handoff?.lineID == nil ? handoff?.pair.translation : nil
            handoff = nil
            draftSource = live
            presentation.update(text, source: live, at: now, replacing: replacing)
        }
    }

    // The active utterance ends at .line or an empty .live. Even its first
    // word can change. Never attach the old translation to a revised number.
    private func keepPair(for text: String, language: Language?, at now: Duration, lineID: Line.ID? = nil) {
        guard !text.isEmpty, !live.isEmpty, let language, language == liveLanguage,
            !draft.isEmpty || lineID != nil, let previous = pair, !previous.settled, previous.translation != nil
        else {
            handoff = nil
            return
        }
        // Bound stale content even when a slow revision is overtaken by its final.
        handoff = (previous, handoff?.until ?? now + .milliseconds(250), lineID)
    }

    private func clearDraft() {
        presentation = DraftPresentation()
        draftSource = ""
    }

    private func settle(_ id: Line.ID, translation: String?, at now: Duration) {
        guard currentID != nil, id > (settledThrough ?? -1), let index = lines.lastIndex(where: { $0.id == id }),
            lines[index].translation == nil
        else { return }
        if handoff?.lineID == id { handoff = nil }
        settledThrough = id
        if let translation { lines[index] = lines[index].translated(translation) }
        if id == currentID { provisional = nil }
        let pair = Pair(source: lines[index].source, translation: translation, settled: true)
        // Preserve a three-sentence burst. Beyond that, keep the next
        // sentence and the newest one. History retains every final.
        if held == nil {
            hold(pair, at: now, creditDraft: id == currentID)
        } else {
            if waiting.count == 2 { waiting.removeLast() }
            waiting.append(pair)
            if waiting.count == 2, let holdUntil {
                self.holdUntil = min(holdUntil, now + .milliseconds(900))
            }
        }
    }

    private func hold(_ pair: Pair, at now: Duration, creditDraft: Bool = false) {
        held = pair
        let duration = waiting.isEmpty ? ReadingTime.duration(for: pair.translation ?? pair.source) : .milliseconds(900)
        holdUntil = now + duration
        if creditDraft, let translation = pair.translation {
            nextFinalAt = now + reading.remaining(for: translation, at: now)
        } else {
            nextFinalAt = holdUntil
        }
    }

    private func observeDraft(at now: Duration) {
        let shown = pair
        reading.observe(shown?.settled == false ? shown?.translation : nil, at: now)
    }

    func advance(to now: Duration) {
        defer { observeDraft(at: now) }
        presentation.advance(to: now)
        if let handoff, now >= handoff.until { self.handoff = nil }
        if let nextFinalAt, now >= nextFinalAt { self.nextFinalAt = nil }
        if let holdUntil, now >= holdUntil {
            held = nil
            self.holdUntil = nil
            nextFinalAt = nil
            if !waiting.isEmpty {
                hold(waiting.removeFirst(), at: now)
            }
        }
    }

    private func schedule() {
        timer?.cancel()
        let early = waiting.isEmpty ? nil : nextFinalAt
        guard let deadline = [holdUntil, early, presentation.revealAt, handoff?.until].compactMap({ $0 }).min() else {
            return
        }
        let instant = start + deadline
        timer = Task { [weak self] in
            do { try await Task.sleep(until: instant, clock: .continuous) } catch { return }
            guard let self, !Task.isCancelled else { return }
            advance(to: ContinuousClock.now - start)
            onTimedChange?()
            schedule()
        }
    }
}
