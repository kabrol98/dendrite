import Foundation

/// The only sites a session may search or cite.
public enum SourcePolicy {
    /// Subdomains are included, both here and in the provider's search filter.
    public static let domains = ["openstax.org", "ncbi.nlm.nih.gov", "libretexts.org", "aamc.org"]

    /// The address to compare and show, or nil if it is not an https page on an allowed site.
    /// Search results can carry tracking parameters and fragments that the model leaves out, so both are removed.
    public static func canonical(_ text: String) -> URL? { canonical(text, on: domains) }

    static func canonical(_ text: String, on domains: [String]) -> URL? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(),
            domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
            parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443
        else { return nil }
        parts.scheme = "https"
        parts.host = host
        parts.port = nil
        parts.fragment = nil
        let query = (parts.percentEncodedQueryItems ?? []).filter { !$0.name.lowercased().hasPrefix("utm_") }
        parts.percentEncodedQueryItems = query.isEmpty ? nil : query
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        // A home page supports no particular claim.
        guard !parts.percentEncodedPath.isEmpty || !query.isEmpty else { return nil }
        return parts.url
    }
}

/// A source as the model wrote it. Untrusted until matched with a URL the provider returned.
public struct WrittenSource: Decodable, Sendable {
    let title: String
    let url: String
}

/// The first response, as decoded.
public struct SessionDraft: Decodable, Sendable {
    struct Primer: Decodable, Sendable {
        let text: String
        let sources: [WrittenSource]
    }
    struct Question: Decodable, Sendable {
        let subtopic, question: String
        let options: [String]
        let correct_index: Int
        let hint, explanation: String
        let sources: [WrittenSource]
    }
    let primer: Primer
    let questions: [Question]
}

/// The second response, as decoded.
public struct SessionCheck: Decodable, Sendable {
    struct Result: Decodable, Sendable {
        let id, answer, issue: String
        let sources: [WrittenSource]
    }
    let results: [Result]
}

/// What the second pass sees. It has no key, hint, explanation or drafted source.
public struct CheckQuestion: Codable, Hashable, Sendable {
    public let id: String
    public let question: String
    public let options: [SessionOption]
}

/// Decides locally what is kept. `returned` is always the list of URLs from the provider's own search records.
public struct SessionScreen: Sendable {
    public static let optionIDs = ["a", "b", "c", "d"]

    public let primer: SessionPrimer?
    public let candidates: [SessionQuestion]
    public private(set) var dropped: [SessionDrop] = []

    /// Screens the draft. Options are shuffled, because models favor some positions for the right answer.
    public init(_ draft: SessionDraft, returned: [String], using random: inout some RandomNumberGenerator) {
        let pages = Set(returned.compactMap(SourcePolicy.canonical))
        if let text = Self.clean(draft.primer.text), let sources = Self.match(draft.primer.sources, pages) {
            primer = SessionPrimer(text: text, sources: sources)
        } else {
            primer = nil
        }
        var kept: [SessionQuestion] = []
        var seen: Set<String> = []
        for item in draft.questions {
            let options = item.options.compactMap(Self.clean)
            guard let prompt = Self.clean(item.question), let subtopic = Self.clean(item.subtopic),
                let hint = Self.clean(item.hint), let explanation = Self.clean(item.explanation),
                options.count == Self.optionIDs.count, item.options.count == options.count,
                options.indices.contains(item.correct_index),
                !([prompt, hint, explanation] + options).contains(where: Self.dependsOnOrder)
            else { dropped.append(.malformed); continue }
            // Case can carry meaning, as in the genotypes Aa and aa.
            guard Set(options.map(Self.collapsed)).count == options.count else { dropped.append(.duplicateOptions); continue }
            guard let sources = Self.match(item.sources, pages) else { dropped.append(.badSource); continue }
            guard seen.insert(Self.collapsed(prompt).lowercased()).inserted else { dropped.append(.duplicateQuestion); continue }
            let order = options.indices.shuffled(using: &random)
            kept.append(SessionQuestion(
                id: UUID().uuidString, subtopic: subtopic, prompt: prompt,
                options: zip(Self.optionIDs, order).map { SessionOption(id: $0, text: options[$1]) },
                keyID: Self.optionIDs[order.firstIndex(of: item.correct_index)!],
                hint: hint, explanation: explanation, sources: sources))
        }
        candidates = kept
    }

    public var checkQuestions: [CheckQuestion] {
        candidates.enumerated().map { CheckQuestion(id: Self.checkID($0), question: $1.prompt, options: $1.options) }
    }

    /// Keeps a question only if the second pass chose the same answer, raised nothing and cited a page it was given.
    public func confirmed(by check: SessionCheck, returned: [String]) -> (questions: [SessionQuestion], dropped: [SessionDrop]) {
        let pages = Set(returned.compactMap(SourcePolicy.canonical))
        var kept: [SessionQuestion] = []
        var dropped = dropped
        for (index, question) in candidates.enumerated() {
            let results = check.results.filter { $0.id == Self.checkID(index) }
            guard results.count == 1, let result = results.first else { dropped.append(.unchecked); continue }
            guard result.issue == "none" else { dropped.append(.flagged); continue }
            guard result.answer == question.keyID else { dropped.append(.wrongKey); continue }
            guard let sources = Self.match(result.sources, pages) else { dropped.append(.badSource); continue }
            let known = Set(question.sources.map(\.url))
            kept.append(SessionQuestion(
                id: question.id, subtopic: question.subtopic, prompt: question.prompt, options: question.options,
                keyID: question.keyID, hint: question.hint, explanation: question.explanation,
                sources: question.sources + sources.filter { !known.contains($0.url) }))
        }
        return (kept, dropped)
    }

    // MARK: Rules

    private static func checkID(_ index: Int) -> String { "q\(index + 1)" }

    /// Every source must match a returned page. One bad source rejects the lot.
    private static func match(_ written: [WrittenSource], _ pages: Set<URL>) -> [SessionSource]? {
        var sources: [SessionSource] = []
        for source in written {
            guard let url = SourcePolicy.canonical(source.url), pages.contains(url) else { return nil }
            if !sources.contains(where: { $0.url == url }) {
                sources.append(SessionSource(title: clean(source.title) ?? url.host()!, url: url))
            }
        }
        return sources.isEmpty ? nil : sources
    }

    /// Removes inline citation marks, which duplicate `sources`. Returns nil for blank, oversized or unsafe text,
    /// including any leftover link, because a link in the text would bypass the source check.
    static func clean(_ text: String) -> String? {
        var text = text.replacing(/\u{E200}[^\u{E201}]*\u{E201}/, with: "")
        text = text.replacing(/\ ?\(?\[[^\]]*\]\(https?:[^)\s]*\)\)?/, with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4_000, !text.contains("://"), !text.lowercased().contains("www."),
            !text.unicodeScalars.contains(where: {
                $0.properties.generalCategory == .privateUse || ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t")
            })
        else { return nil }
        return text
    }

    /// Text that stops making sense once the options are shuffled.
    static func dependsOnOrder(_ text: String) -> Bool {
        text.contains(/\b([Oo]ption|[Cc]hoice|[Aa]nswer)s? \(?[A-D]\b/) || text.contains(/(?i)\b(all|none) of the above\b/)
    }

    static func collapsed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
