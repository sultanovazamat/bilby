@preconcurrency import AVFoundation
import BilbyCore
@preconcurrency import CoreML
import FluidAudio
import Foundation

/// A batch model on growing, bounded windows. This is an opt-in prototype.
/// The pinned SlidingWindowAsrManager logs volatile speech in debug builds,
/// so only its lower-level, stateless TDT decoder is used here.
struct MultilingualTranscriber: AudioTranscribing {
    private let onAudio: (@Sendable (Int) -> Void)?
    private let onOverflow: @Sendable () -> Void
    private let cancellation: SessionCancellation?

    init(
        onAudio: (@Sendable (Int) -> Void)? = nil,
        onOverflow: @escaping @Sendable () -> Void = {},
        cancellation: SessionCancellation? = nil
    ) {
        self.onAudio = onAudio
        self.onOverflow = onOverflow
        self.cancellation = cancellation
    }

    private static let resident = ResidentModel<AsrManager>(
        reset: { await $0.reset() }, load: { try await load { _ in } })

    private static func load(_ progress: @escaping @Sendable (Readiness) -> Void) async throws -> AsrManager {
        let directory = try await PinnedSpeechModel.multilingual.prepare { fraction in
            progress(fraction < 1 ? .downloading(fraction) : .preparing(nil))
        }
        // AsrModels.load(from:) can fetch missing files from ModelHub.
        // Construct from the exact verified components to stay offline.
        let config = AsrModels.defaultConfiguration()
        let cpu = MLModelConfiguration()
        cpu.computeUnits = .cpuOnly
        func component(_ name: String, _ configuration: MLModelConfiguration) async throws -> MLModel {
            try Task.checkCancellation()
            return try await MLModel.load(
                contentsOf: directory.appendingPathComponent(name + ".mlmodelc"), configuration: configuration)
        }
        let data = try Data(contentsOf: directory.appendingPathComponent("parakeet_vocab.json"))
        let vocabulary = try JSONDecoder().decode([Int: String].self, from: data)
        guard vocabulary.count == 8192 else { throw SpeechModelError.integrity }
        let models = try await AsrModels(
            encoder: component("Encoder_v2", config), preprocessor: component("Preprocessor", cpu),
            decoder: component("Decoder", config), joint: component("JointDecisionv3", config),
            configuration: config, vocabulary: vocabulary, version: .v3)
        let manager = AsrManager(models: models)
        // Pay for the first Core ML prediction before opening the audio tap.
        var state = try TdtDecoderState()
        _ = try await manager.transcribe([Float](repeating: 0, count: 16_000), decoderState: &state)
        return manager
    }

    func warmUp(progress: @escaping @Sendable (Readiness) -> Void) async -> Readiness {
        progress(.preparing(nil))
        do {
            try await Self.resident.warm(loading: { try await Self.load(progress) })
            progress(.ready)
            return .ready
        } catch {
            Log.failure("multilingual: warm", error: error)
            let failed = Readiness.failed(UnifiedTranscriber.explain(error))
            progress(failed)
            return failed
        }
    }

    func utterances(
        from source: @escaping @Sendable () -> AsyncStream<AVAudioPCMBuffer>
    ) -> AsyncStream<Utterance> {
        let cancellation = cancellation ?? SessionCancellation()
        let sink = BoundedStream<Utterance>(limit: 128, onOverflow: onOverflow)
        let task = Task {
            defer { sink.finish() }
            guard !cancellation.isCancelled else { return }
            let manager: AsrManager
            do {
                manager = try await Self.resident.borrow()
            } catch {
                Log.failure("multilingual: load", error: error)
                return
            }
            var window = SpeechWindow()
            var transcript = WindowTranscript()
            let converter = AudioConverter()

            func decode(_ input: SpeechWindow.Update) async throws {
                try Task.checkCancellation()
                // Each prediction covers the full window again. Carrying the
                // decoder state across calls would count that speech twice.
                var state = try TdtDecoderState()
                var audio = input.samples
                if audio.count < 4800 { audio += [Float](repeating: 0, count: 4800 - audio.count) }
                let result = try await manager.transcribe(audio, decoderState: &state)
                try Task.checkCancellation()
                for update in transcript.updates(result.text, final: input.final, at: input.at) {
                    sink.yield(update)
                }
            }

            do {
                try Task.checkCancellation()
                for await buffer in source() {
                    try Task.checkCancellation()
                    onAudio?(Int(buffer.frameLength))
                    for input in window.append(try converter.resampleBuffer(buffer)) { try await decode(input) }
                }
                if let tail = window.finish() { try await decode(tail) }
            } catch {
                if !Task.isCancelled { Log.failure("multilingual: audio", error: error) }
            }
            await Self.resident.giveBack(manager)
        }
        sink.onTermination { termination in
            task.cancel()
            if case .cancelled = termination { cancellation.cancel() }
        }
        cancellation.onCancel {
            task.cancel()
            sink.finish()
        }
        return sink.stream
    }
}
