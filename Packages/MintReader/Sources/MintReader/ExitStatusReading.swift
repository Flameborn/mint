import Foundation

/// Tells whether the prompt that was just read already said the exit status, as Fish's "[1]" does,
/// so that it is not said twice. Prompts have other numbers in them, such as the time or a folder's
/// name; only those that were not there after a command that succeeded count.
public struct ExitStatusReading: Sendable {
    /// The prompt as it is without a failure.
    private var usual = ""

    public init() {}

    /// Call with every prompt read; `status` is that of the command before it, nil without one.
    /// Returns what to say, or nil when there is nothing to add.
    public mutating func message(status: Int?, prompt: String) -> String? {
        guard let status, status != 0 else {
            // The first prompt, or one after a success. One after an empty line may repeat a failure.
            if status == 0 || usual.isEmpty { usual = prompt }
            return nil
        }
        return Self.count(status, prompt) > Self.count(status, usual) ? nil : "Exit status \(status)"
    }

    private static func count(_ status: Int, _ prompt: String) -> Int {
        let words = prompt.split { !($0.isLetter || $0.isNumber) }
        // Fish shows the signal's name instead of 130.
        let signal = status > 128 ? signals[status - 128] : nil
        return words.count { $0 == "\(status)" || (signal != nil && ($0 == signal! || $0 == "SIG" + signal!)) }
    }

    private static let signals = [1: "HUP", 2: "INT", 3: "QUIT", 4: "ILL", 5: "TRAP", 6: "ABRT", 8: "FPE", 9: "KILL", 10: "BUS",
                                  11: "SEGV", 13: "PIPE", 14: "ALRM", 15: "TERM", 17: "STOP", 18: "TSTP"]
}
