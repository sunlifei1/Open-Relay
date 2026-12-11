import Foundation

/// Produces the prose that should be shown for an assistant reply.
///
/// Chat replies can contain hidden blocks that are rendered as collapsible
/// sections in the chat UI — `<details type="reasoning">` and
/// `<details type="tool_calls">` — plus raw model reasoning tags such as
/// `<think>…</think>`. The voice-call transcript renders plain `Text`, so
/// those blocks must be removed there or their markup leaks into the call UI.
nonisolated enum AssistantReplyDisplay {

    private static let reasoningTags: [(open: String, close: String)] = [
        ("<|begin_of_thought|>", "<|end_of_thought|>"),
        ("◁think▷", "◁/think▷"),
        ("<thinking>", "</thinking>"),
        ("<reasoning>", "</reasoning>"),
        ("<thought>", "</thought>"),
        ("<reason>", "</reason>"),
        ("<think>", "</think>"),
    ]

    /// Strips hidden reasoning/tool blocks and returns the remaining prose.
    /// Safe to call while a reply is still streaming: an unfinished hidden
    /// block is dropped entirely, so its contents never flash on screen.
    static func visibleText(from raw: String) -> String {
        var text = DetailsBlockScanner.strip(raw)
        for tag in reasoningTags {
            text = removeBlock(text, open: tag.open, close: tag.close)
        }
        text = text.replacingOccurrences(
            of: "\n{3,}",
            with: "\n\n",
            options: .regularExpression
        )
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func removeBlock(_ text: String, open: String, close: String) -> String {
        var result = text
        while let openRange = result.range(of: open, options: .caseInsensitive) {
            if let closeRange = result.range(
                of: close,
                options: .caseInsensitive,
                range: openRange.upperBound..<result.endIndex
            ) {
                result.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
            } else {
                result.removeSubrange(openRange.lowerBound..<result.endIndex)
                break
            }
        }
        return result
    }
}
