import Foundation
import NaturalLanguage

/// Finds the language of a line among a few that the user reads. It decides only when it is sure:
/// a wrong voice is worse than the usual one.
@MainActor
final class LanguageDetector {
    private let recognizer = NLLanguageRecognizer()

    /// One of `others` (BCP 47, "de-DE"), or nil for the main language and for doubt.
    func language(of text: String, main: String, others: [String]) -> String? {
        let own = Self.code(main), others = others.filter { Self.code($0) != own }
        guard !others.isEmpty else { return nil }
        let words = Self.words(text)
        guard words.count >= 2, words.reduce(0, { $0 + $1.count }) >= 8 else { return nil }
        recognizer.reset()
        // English is what most programs print. It has to be known even when nobody asked for it, or
        // such lines would count as the next best language.
        recognizer.languageConstraints = ([own, .english] + others.map(Self.code)).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        recognizer.processString(words.joined(separator: " "))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.9 else { return nil }
        return others.first { Self.code($0) == best.key }
    }

    /// Without paths, addresses, options, numbers and names from code, which are in no language.
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).compactMap { token in
            let word = token.trimmingCharacters(in: .punctuationCharacters)
            guard !token.hasPrefix("-"), word.count >= 1, word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "\u{2019}" || $0 == "-" }) else { return nil }
            return word
        }
    }

    static func code(_ language: String) -> NLLanguage {
        let parts = language.split(separator: "-").map(String.init)
        switch parts.first ?? "" {
        case "zh", "yue": return parts.contains { ["TW", "HK", "Hant"].contains($0) } ? .traditionalChinese : .simplifiedChinese
        case "no": return .norwegian
        case let base: return NLLanguage(base)
        }
    }

    static let supported: Set<NLLanguage> = [
        .amharic, .arabic, .armenian, .bengali, .bulgarian, .burmese, .catalan, .cherokee, .croatian, .czech, .danish, .dutch, .english,
        .finnish, .french, .georgian, .german, .greek, .gujarati, .hebrew, .hindi, .hungarian, .icelandic, .indonesian, .italian, .japanese,
        .kannada, .kazakh, .khmer, .korean, .lao, .malay, .malayalam, .marathi, .mongolian, .norwegian, .oriya, .persian, .polish,
        .portuguese, .punjabi, .romanian, .russian, .simplifiedChinese, .sinhalese, .slovak, .spanish, .swedish, .tamil, .telugu, .thai,
        .tibetan, .traditionalChinese, .turkish, .ukrainian, .urdu, .vietnamese,
    ]
}
