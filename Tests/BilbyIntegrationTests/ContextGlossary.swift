import Foundation

/// Test-only English sense selection before Apple Translation. Prototypes and
/// thresholds are fixed across all examples. No Russian labels enter the rewrite.
enum ContextGlossary {
    typealias Distance = (String, String) -> Double
    private typealias Sense = (topic: String, replacement: String)
    private static let entries: [String: (Sense, Sense)] = [
        "bank": (
            ("Fishing along the edge of a stream.", "riverbank"),
            ("Money and financial services.", "financial institution")
        ),
        "crane": (
            ("Wildlife in the wetlands.", "crane bird"),
            ("Heavy machinery on a building project.", "construction crane")
        ),
        "bat": (("A nocturnal flying mammal.", "flying bat"), ("Athletes on a baseball team.", "baseball bat")),
        "server": (
            ("Food and service in a dining room.", "waiter"),
            ("Computer infrastructure and networking.", "computer server")
        ),
        "driver": (
            ("Travel by road in a vehicle.", "vehicle driver"), ("Software for computer hardware.", "device driver")
        ),
        "bug": (("A problem in a computer program.", "software bug"), ("Small insects in the garden.", "insect")),
        "branch": (
            ("Banking and financial services.", "local office"), ("Developers merging source code.", "code branch")
        ),
        "thread": (
            ("A tailor making clothes.", "sewing thread"), ("People posting messages online.", "discussion thread")
        ),
        "terminal": (
            ("Passengers at the airport.", "airport terminal"),
            ("Electrical cables and connections.", "battery terminal")
        ),
        "python": (
            ("Software development and coding.", "Python programming language"),
            ("Snakes and other animals.", "python snake")
        ),
        "java": (
            ("Software development and coding.", "Java programming language"),
            ("Geography of southeast Asia.", "the island of Java")
        ),
        "rust": (
            ("Software development and coding.", "Rust programming language"),
            ("Oxidation of a metal surface.", "rust corrosion")
        ),
    ]

    static func rewrite(previous: String, current: String, distance: Distance) -> String? {
        let words = current.split { !$0.isLetter && !$0.isNumber && $0 != "_" }
        let candidates = words.filter { entries[$0.lowercased()] != nil }
        guard candidates.count == 1, let word = candidates.first,
            let (a, b) = entries[word.lowercased()], !previous.isEmpty
        else { return nil }
        let left = distance(previous, a.topic)
        let right = distance(previous, b.topic)
        guard min(left, right) <= 1.0, abs(left - right) >= 0.08 else { return nil }
        let (choice, other) = left < right ? (a, b) : (b, a)
        // Abstain if the current subtitle itself points to the opposite sense.
        guard distance(current, choice.topic) <= distance(current, other.topic) + 0.08 else { return nil }
        return current.replacingCharacters(in: word.startIndex..<word.endIndex, with: choice.replacement)
    }
}
