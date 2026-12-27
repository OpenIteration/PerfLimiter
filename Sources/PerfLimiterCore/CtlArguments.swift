// CtlArguments.swift: what `plctl` accepts after a command that changes something. It is checked
// before anything is done, so that a mistyped value never switches limits on with other levels.
import Foundation

public enum CtlArguments {
    private struct Rule {
        var numbers: Set<String> = [], switches: Set<String> = []
        var words = 0, fanFlag = false
    }
    private static let extras: Set<String> = ["--fans", "--gpu-memory", "--no-fans", "--no-gpu-memory"]
    private static let rules: [String: Rule] = [
        "set": Rule(numbers: ["--cpu", "--gpu", "--gpu-ref", "--minutes", "--lpm-at"],
                    switches: ["--link", "--unlink", "--automatic", "--no-lpm", "--no-duty", "--duty"], fanFlag: true),
        "prefs": Rule(numbers: ["--cpu", "--gpu"], switches: ["--unlink"]),
        "fan": Rule(numbers: ["--minutes"], words: 1),
        "gpu-memory": Rule(numbers: ["--minutes"], words: 1),
        "performance": Rule(numbers: ["--minutes"], switches: extras, words: 1),
        "overclock": Rule(numbers: ["--minutes"], switches: extras, words: 1),
    ]

    /// `args` begins with the command. nil when everything after it can be read; commands that take
    /// no arguments of their own are not checked.
    public static func problem(_ args: [String]) -> String? {
        // `off` has always worked with anything typed after it, and must. Only a preview that was mistyped
        // stops: it was meant to change nothing.
        if args.first == "off", !previewsOff(args), let a = args.dropFirst().first(where: looksLikePreview) {
            return "plctl off does not know \"\(a)\". Did you mean --preview?"
        }
        guard let command = args.first, let rule = rules[command] else { return nil }
        var i = 1, words = 0
        while i < args.count {
            let a = args[i]
            i += 1
            if rule.switches.contains(a) { continue }
            if rule.numbers.contains(a) {
                guard i < args.count, Int(args[i]) != nil else { return "\(a) needs a whole number." }
                i += 1
            } else if a == "--fan", rule.fanFlag {
                guard i < args.count, isFanSpeed(args[i]) else { return "--fan needs a speed in RPM, a list such as 3000,2400, or auto." }
                i += 1
            } else {
                words += 1
                if a.hasPrefix("--") || words > rule.words { return "plctl \(command) does not know \"\(a)\"." }
            }
        }
        return nil
    }

    private static func looksLikePreview(_ a: String) -> Bool {
        let word = a.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "-–—"))
        return word.hasPrefix("pr") || word.hasPrefix("dry")
    }

    /// `plctl off --preview`: say what would go back, and change nothing.
    public static func previewsOff(_ args: [String]) -> Bool { args.first == "off" && args.dropFirst().contains("--preview") }

    private static func isFanSpeed(_ text: String) -> Bool {
        text == "auto" || text.split(separator: ",", omittingEmptySubsequences: false).allSatisfy { Int($0.trimmingCharacters(in: .whitespaces)) != nil }
    }

    /// The authorization a new request asks for: what was typed; otherwise 60 minutes, or what is
    /// left of an earlier longer one, so that a later command does not cut it short.
    public static func minutes(asked: Int?, leaseSeconds: Double?) -> Int {
        if let asked { return asked }
        guard let left = leaseSeconds, left > 3600 else { return 60 }
        return Int((left / 60).rounded(.up))
    }
}
