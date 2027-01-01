import Foundation

/// The only sites a session may search or cite.
public enum SourcePolicy {
    /// Subdomains are included, both here and in the provider's search filter.
    public static let domains = ["openstax.org", "ncbi.nlm.nih.gov", "aamc.org"]

    /// The address to compare and show, or nil if it is not an https page on an allowed site.
    /// Search results can carry tracking parameters and fragments that the model leaves out, so both are removed.
    public static func canonical(_ text: String) -> URL? { canonical(text, on: domains) }

    /// What to call the page's site. The model's own title for a page is never shown, because nothing checks it.
    static func siteName(_ url: URL) -> String {
        let host = url.host() ?? ""
        let names = ["openstax.org": "OpenStax", "ncbi.nlm.nih.gov": "NCBI", "aamc.org": "AAMC"]
        return names.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? host
    }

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
    let url: String
}

/// The first response, as decoded.
public struct SessionDraft: Decodable, Sendable {
    struct Question: Decodable, Sendable {
        let subtopic, question: String
        let options: [String]
        let correct_index: Int
        let hint, explanation: String
        let sources: [WrittenSource]
    }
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

/// The third response, as decoded.
public struct SessionReview: Decodable, Sendable {
    struct Result: Decodable, Sendable {
        let id, hint, explanation: String
        let sources: [WrittenSource]
    }
    let results: [Result]
}

/// What the third pass sees, once the second has answered without the key.
public struct ReviewQuestion: Codable, Hashable, Sendable {
    public let id, question: String
    public let options: [SessionOption]
    public let answer, hint, explanation: String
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

    public let candidates: [SessionQuestion]
    public private(set) var dropped: [SessionDrop] = []

    /// Screens the draft. Options are shuffled, because models favor some positions for the right answer.
    /// A draft that repeats one of the request's existing or held prompts is dropped.
    public init(_ draft: SessionDraft, for request: SessionRequest, returned: [String], using random: inout some RandomNumberGenerator) {
        let pages = Set(returned.compactMap(SourcePolicy.canonical))
        var kept: [SessionQuestion] = []
        var seen = Set((request.existing + request.held).map(Self.wording))
        // The report shows this text, and no later pass sees it, so only our own names are used.
        let names = Dictionary(request.subtopics.map { (Self.wording($0), $0) }) { first, _ in first }
        for item in draft.questions {
            let options = item.options.compactMap(Self.clean)
            // Looked for before cleaning, which would take some links out and keep the rest.
            guard !([item.subtopic, item.question, item.hint, item.explanation] + item.options).contains(where: Self.hasAddress)
            else { dropped.append(.malformed); continue }
            guard let prompt = Self.clean(item.question), let subtopic = Self.clean(item.subtopic),
                let hint = Self.clean(item.hint), let explanation = Self.clean(item.explanation),
                options.count == Self.optionIDs.count, item.options.count == options.count,
                options.indices.contains(item.correct_index),
                !([prompt, hint, explanation] + options).contains(where: Self.dependsOnOrder)
            else { dropped.append(.malformed); continue }
            // Case can carry meaning, as in the genotypes Aa and aa.
            guard Set(options.map(Self.comparable)).count == options.count else { dropped.append(.duplicateOptions); continue }
            guard let sources = Self.match(item.sources, pages) else { dropped.append(.badSource); continue }
            guard seen.insert(Self.wording(prompt)).inserted else { dropped.append(.duplicateQuestion); continue }
            let order = options.indices.shuffled(using: &random)
            kept.append(SessionQuestion(
                id: UUID().uuidString, subtopic: names[Self.wording(subtopic)] ?? request.topic, prompt: prompt,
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

    /// The questions as the third pass sees them, with the key, hint and explanation.
    public static func reviewQuestions(_ questions: [SessionQuestion]) -> [ReviewQuestion] {
        questions.enumerated().map {
            ReviewQuestion(id: checkID($0), question: $1.prompt, options: $1.options, answer: $1.keyID, hint: $1.hint, explanation: $1.explanation)
        }
    }

    /// Keeps a question only if the third pass approved both its hint and its explanation, and cited a page it was given.
    public static func approved(
        _ questions: [SessionQuestion], by review: SessionReview, returned: [String]
    ) -> (questions: [SessionQuestion], dropped: [SessionDrop]) {
        let pages = Set(returned.compactMap(SourcePolicy.canonical))
        var (kept, dropped): ([SessionQuestion], [SessionDrop]) = ([], [])
        for (index, question) in questions.enumerated() {
            let results = review.results.filter { $0.id == checkID(index) }
            guard results.count == 1, let result = results.first else { dropped.append(.unchecked); continue }
            guard result.hint == "approved" else { dropped.append(.badHint); continue }
            guard result.explanation == "approved" else { dropped.append(.badExplanation); continue }
            guard match(result.sources, pages) != nil else { dropped.append(.badSource); continue }
            kept.append(question)
        }
        return (kept, dropped)
    }

    // MARK: Rules

    /// A link or web address in any form, such as "https://a.b", "www.a.b", "a.example/login" or "me@a.example".
    /// It also catches a missing space after a full stop, which costs one question and is not worth a finer rule.
    static func hasAddress(_ text: String) -> Bool {
        // An enzyme number, such as "EC 2.7.1.1", has the shape of an IP address.
        let text = text.replacing(/\bE\.?C\.?[\s:]*[1-7](\.\d{1,3}){1,3}(?!\d|\.\d|[\/:]\S)/, with: " ")
        return hasPlainAddress(text)
    }

    private static func hasPlainAddress(_ text: String) -> Bool {
        text.contains("://") || text.contains(/(?i)\bwww\.|\b(mailto|javascript|tel):/)
            || text.contains(/(?i)[\p{L}\p{N}_-]*\p{L}[\p{L}\p{N}_-]+\.\p{L}{2,}(?![\p{L}\p{N}])/)
            || text.contains(/(?i)[\p{L}\p{N}-]+\.\p{L}{2,}\/\S/)
            || text.contains(/(?i)[\p{L}\p{N}-]+\.(com|org|net|edu|gov|io|co|ai|info|app|me)(?![\p{L}\p{N}])/)
            || text.contains(/\b\p{L}\.[a-z]{2}(?![\p{L}\p{N}])/)
            || text.contains(/\b\d{1,3}(\.\d{1,3}){3}\b/)
    }

    /// Two prompts with the same wording repeat each other, whatever their case and punctuation.
    static func wording(_ text: String) -> String { comparable(text).lowercased() }

    /// What two texts are compared by, so that ones that look the same count as the same.
    static func comparable(_ text: String) -> String {
        StarterQuestions.unpunctuated(String(String.UnicodeScalarView(text.unicodeScalars.filter { !isInvisible($0) })))
    }

    /// Takes no space or changes the direction of the text around it. Real study text needs none of these.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isDefaultIgnorableCodePoint || scalar.value == 0x2800
            || [.format, .lineSeparator, .paragraphSeparator, .unassigned].contains(scalar.properties.generalCategory)
    }

    private static func checkID(_ index: Int) -> String { "q\(index + 1)" }

    /// The sources that match a returned page. Any other is left out, so only pages that were really found are ever shown. `nil` if none is left.
    private static func match(_ written: [WrittenSource], _ pages: Set<URL>) -> [SessionSource]? {
        var sources: [SessionSource] = []
        for source in written {
            guard let url = SourcePolicy.canonical(source.url), pages.contains(url) else { continue }
            if !sources.contains(where: { $0.url == url }) {
                sources.append(SessionSource(title: SourcePolicy.siteName(url), url: url))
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
                isInvisible($0) || $0.properties.generalCategory == .privateUse || ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t")
            })
        else { return nil }
        return text
    }

    /// Text that stops making sense once the options are shuffled.
    static func dependsOnOrder(_ text: String) -> Bool {
        StarterQuestions.namesLetter(text) ||
        text.contains(/\b([Oo]ption|[Cc]hoice|[Aa]nswer)s? \(?[A-D]\b/) || text.contains(/(?i)\b(all|none) of the above\b/)
    }

    static func collapsed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
