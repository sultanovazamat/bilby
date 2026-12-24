import Foundation

/// Only the synthetic test harness holds raw responses. All printed fields
/// describe scores, timing or indices in the fixed fixture.
struct ContextRun {
    static let examples = ContextExample.pairs.flatMap { $0 } + ContextExample.controls
    static let passes = 4
    static let order = (0..<passes).flatMap { pass in
        examples.indices.map { (17 * $0 + 11 * pass) % examples.count }
    }

    struct Sample: Decodable {
        let index: Int
        let text: String
        let ms: Double
        let firstWordMS: Double
        let failed: Bool
        var changed = false
    }

    let samples: [Sample]

    static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        values.sorted()[Int(ceil(Double(values.count) * fraction)) - 1]
    }

    /// Replay measured service times on one worker. The lag is the wait
    /// imposed on the next draft if none of the preceding work can be cancelled.
    static func backlog(_ times: [Double]) -> (peak: Double, end: Double) {
        var lag = 0.0
        var peak = 0.0
        for ms in times {
            lag = max(0, lag + ms - 400)
            peak = max(peak, lag)
        }
        return (peak, lag)
    }

    func report(_ name: String) {
        let ms = samples.map(\.ms)
        let first = samples.map(\.firstWordMS)
        let lag = Self.backlog(ms)
        func rounded(_ value: Double) -> String { String(format: "%.1f", value) }
        func summary(_ values: [Double]) -> String {
            [0.5, 0.95].map { rounded(Self.percentile(values, $0)) }.joined(separator: "/")
        }
        print(
            "context \(name) n=\(ms.count) changed=\(samples.filter(\.changed).count) failed=\(samples.filter(\.failed).count)"
                + " firstWordP50P95MS=\(summary(first)) fullP50P95MS=\(summary(ms))"
                + " over400=\(ms.filter { $0 > 400 }.count) lagPeakEndMS=\(rounded(lag.peak))/\(rounded(lag.end))"
        )
        let split = ContextExample.pairs.count * 2
        for pass in 0..<Self.passes {
            let chunk = samples.dropFirst(pass * Self.examples.count).prefix(Self.examples.count)
            let hits = chunk.sorted { $0.index < $1.index }.map {
                !$0.failed && Self.examples[$0.index].matches($0.text)
            }
            let sides = hits.prefix(split)
            let controls = hits.dropFirst(split)
            let pairs = ContextExample.pairs.indices.count { hits[$0 * 2] && hits[$0 * 2 + 1] }
            print(
                "context \(name) pass=\(pass + 1) pairs=\(pairs) sides=\(sides.count(where: { $0 }))"
                    + " controls=\(controls.count(where: { $0 })) missedControls=\(controls.indices.filter { !hits[$0] }.map { $0 - split })"
                    + " sidesMask=\(sides.map { $0 ? "1" : "0" }.joined())"
            )
        }
    }
}
