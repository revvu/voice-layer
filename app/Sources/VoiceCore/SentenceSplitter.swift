import NaturalLanguage

/// Splits a reply that arrives in pieces into whole sentences as soon as each one is complete,
/// so the voice can start on the first sentence while the model writes the rest.
/// A sentence is complete when NLTokenizer (unit .sentence) finds a later sentence begun after it,
/// or when the stream ends; "Dr. Smith" and "3.5" stay inside their sentence because the tokenizer,
/// not a full stop, decides.
public struct SentenceSplitter {
    private var buffer = ""

    public init() {}

    /// Adds a piece and returns the sentences it completed, in order.
    public mutating func append(_ piece: String) -> [String] {
        buffer += piece
        let ranges = sentenceRanges(buffer)
        // Every sentence but the last is complete: a later one has begun.
        guard ranges.count > 1 else { return [] }
        let done = ranges.dropLast()
        let out = done.map { clean(buffer[$0]) }.filter { !$0.isEmpty }
        buffer = String(buffer[ranges.last!.lowerBound...])
        return out
    }

    /// The stream ended: whatever is left is the last sentence.
    public mutating func finish() -> [String] {
        let rest = clean(Substring(buffer))
        buffer = ""
        return rest.isEmpty ? [] : [rest]
    }

    private func sentenceRanges(_ text: String) -> [Range<String.Index>] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
    }

    private func clean(_ s: Substring) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
