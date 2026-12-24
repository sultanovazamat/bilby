import Foundation

/// One bounded growing 16 kHz mono window. There is no overlap between
/// finals. Each draft re-decodes from the start of the same window.
struct SpeechWindow {
    struct Update {
        let samples: [Float]
        let at: Duration
        let final: Bool
    }

    private static let rate = 16_000
    private static let frameSize = 320
    // Spend extra decodes on the start of a turn, when each prediction
    // is short. Keep the old per-second budget for long audio.
    private static let firstPass = 39 * frameSize
    private static let earlyStep = 21 * frameSize
    private var frame: [Float] = []
    private var samples: [Float] = []
    private var quiet = 0
    private var elapsed = 0
    private var nextDraft = firstPass

    mutating func append(_ audio: [Float]) -> [Update] {
        var outputs: [Update] = []
        var rest = audio[...]
        while !rest.isEmpty {
            let count = min(Self.frameSize - frame.count, rest.count)
            frame.append(contentsOf: rest.prefix(count))
            rest = rest.dropFirst(count)
            if frame.count == Self.frameSize, let update = consumeFrame() { outputs.append(update) }
        }
        return outputs
    }

    private mutating func consumeFrame() -> Update? {
        defer { frame.removeAll(keepingCapacity: true) }
        elapsed += frame.count
        // A simple energy gate for the prototype. Keep the frame that
        // triggered it and wait 500 ms of quiet before closing a turn.
        let voiced = frame.reduce(Float.zero) { $0 + $1 * $1 } > Float(frame.count) * 0.000_004
        guard voiced || !samples.isEmpty else { return nil }
        quiet = voiced ? 0 : quiet + frame.count
        samples.append(contentsOf: frame)
        let final =
            quiet >= Self.rate / 2 || samples.count >= 12 * Self.rate
            || (samples.count >= 10 * Self.rate && quiet >= 1920)
        if final { return emit(final: true) }
        if samples.count >= nextDraft, quiet == 0 { return emit(final: false) }
        return nil
    }

    mutating func finish() -> Update? {
        if !frame.isEmpty, let update = consumeFrame(), update.final { return update }
        return samples.isEmpty ? nil : emit(final: true)
    }

    private mutating func emit(final: Bool) -> Update {
        let at = Duration.seconds(Double(elapsed - quiet) / Double(Self.rate))
        let update = Update(samples: samples, at: at, final: final)
        if final {
            samples = []
            quiet = 0
            nextDraft = Self.firstPass
        } else {
            nextDraft = samples.count + (samples.count < 3 * Self.rate ? Self.earlyStep : Self.rate)
        }
        return update
    }
}
