import Foundation

public enum DictationTextNormalizer {
    public static func normalize(_ rawText: String) -> String {
        var text = rawText
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "([\\(\\[\\{])\\s+", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "\\s+([\\)\\]\\}])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let first = text.first else { return text }
        text.replaceSubrange(text.startIndex...text.startIndex, with: String(first).uppercased())
        return text
    }

    /// Un testo mentre si parla: il punto in coda e' provvisorio, comparirebbe e sparirebbe a ogni secondo.
    public static func parziale(_ rawText: String) -> String {
        let text = normalize(rawText)
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }
}

