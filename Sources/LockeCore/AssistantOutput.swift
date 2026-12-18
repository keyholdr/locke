import Foundation

/// Interpret routing metadata before any text reaches a view or becomes a source.
enum AssistantOutput {
    static func readable(_ output: String, streaming: Bool = false) -> String {
        var text = output
        if streaming, let start = text.lastIndex(of: "["), !text[start...].contains("]") {
            // Wait for the whole token. A partial instruction must never flicker on screen.
            text.removeSubrange(start...)
        }
        if streaming && text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix("[THREAD") {
            return ""
        }
        let cleaned = text.replacingOccurrences(
            of: #"(?i)\[ *(?:settled|resolved|open|reopened|thread(?:\s+|:\s*)[^\]\n]*) *\]"#,
            with: "", options: .regularExpression
        )
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func requestsSettlement(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return ["[SETTLED]", "[RESOLVED]"].contains { normalized.hasPrefix($0) || normalized.hasSuffix($0) }
    }
}
