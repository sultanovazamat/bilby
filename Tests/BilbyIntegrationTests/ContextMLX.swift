import Foundation
import Testing

extension ContextProbe {
    private struct Request: Encodable {
        let examples = ContextRun.examples.map { [$0.previous, $0.current] }
        let order = ContextRun.order
    }

    private struct Measurements: Decodable {
        let loadMS: Double
        let warmupMS: Double
        let warmupWordMS: Double
        let peakMLX: Int
        let peakRSS: Int
        let runs: [String: [ContextRun.Sample]]
    }

    /// Explicit local setup only. No downloads, app dependency or caption log.
    @Test(.enabled(if: Self.mode == "mlx"))
    func localModel() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let lab = tests.deletingLastPathComponent().appending(path: ".build/context-lab")
        let worker = Process()
        let input = Pipe()
        let output = Pipe()
        worker.standardInput = input
        worker.standardOutput = output
        worker.executableURL = lab.appending(path: "venv/bin/python")
        worker.arguments = [tests.appending(path: "Benchmarks/context_mlx.py").path, lab.appending(path: "qwen").path]
        worker.environment = [
            "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "TRANSFORMERS_OFFLINE": "1",
            "TOKENIZERS_PARALLELISM": "false", "PYTHONNOUSERSITE": "1",
        ]
        let data = try JSONEncoder().encode(Request())
        try worker.run()
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        worker.waitUntilExit()
        try #require(worker.terminationStatus == 0, "Check local MLX environment and weights.")
        let measurements = try JSONDecoder().decode(Measurements.self, from: result)
        print(
            "context mlx loadMS=\(Int(measurements.loadMS)) warmupMS=\(Int(measurements.warmupMS))"
                + " warmupWordMS=\(Int(measurements.warmupWordMS)) peakMLXBytes=\(measurements.peakMLX)"
                + " peakRSSBytes=\(measurements.peakRSS)"
        )
        for variant in ["previous", "empty", "unrelated"] {
            let samples = try #require(measurements.runs[variant])
            try #require(samples.map(\.index) == ContextRun.order)
            let invalid = samples.count { $0.firstWordMS <= 0 || $0.firstWordMS > $0.ms }
            #expect(invalid == 0)
            ContextRun(samples: samples).report("mlx-\(variant)")
        }
    }
}
