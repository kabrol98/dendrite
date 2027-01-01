import Foundation

extension Syllabus {
    /// A topic that fits what was typed, and how well.
    public struct Match: Sendable {
        /// From best to worst.
        public enum Strength: Int, Comparable, Sendable {
            /// The topic's name, or another way to say it.
            case name, otherName
            /// Every word is one of the name's, or of the name and one of its other names.
            case wordsOfName, wordsOfOtherName
            /// Every word starts one of those.
            case startsName, startsOtherName
            /// A course, such as "orgo".
            case course
            /// "Peptide" is in "polypeptide", but "bone" is also in "backbone".
            case insideName
            /// Some words are only in the broader topic or the category.
            case around
            /// The words are from different things a broad topic covers, such as "glycolysis gluconeogenesis".
            case covered
            /// With a small typo. Tried only when nothing else fits.
            case typo

            public static func < (one: Self, other: Self) -> Bool { one.rawValue < other.rawValue }
        }
        public let topic: Entry
        public let strength: Strength
    }

    /// Topics that fit the text, the best first. Case, accents, apostrophes, punctuation, plurals and small words such as "the"
    /// don't matter: "Ohm’s law" is "ohms law". The other names come from curriculum/search_words.json.
    ///
    /// `broadOnly` puts the broad topic in place of a narrower one, for screens that list only those.
    ///
    /// `ownNamesOnly` leaves out the looser matches: courses, typos, and topics that need the words of the broader topic or the category.
    public func matches(_ text: String, broadOnly: Bool = false, ownNamesOnly: Bool = false) -> [Match] {
        let index = searchIndex.value
        let found = index.find(text, broadOnly: broadOnly, ownNamesOnly: ownNamesOnly)
        guard broadOnly else { return found.map { Match(topic: topics[$0.topic], strength: $0.strength) } }
        var seen: Set<Int> = []
        return found.compactMap { seen.insert(index.broad[$0.topic]).inserted ? Match(topic: topics[index.broad[$0.topic]], strength: $0.strength) : nil }
    }

    /// The first search builds an index, which takes several times as long as a search. Call this ahead, off the main thread.
    public func prepareSearch() { _ = searchIndex.value }

    public func search(_ text: String, broadOnly: Bool = false, ownNamesOnly: Bool = false) -> [Entry] {
        matches(text, broadOnly: broadOnly, ownNamesOnly: ownNamesOnly).map(\.topic)
    }
}

/// What a student might type instead of a topic's name, from curriculum/search_words.json. Used only to find a topic, never shown.
struct SearchWords: Decodable, Sendable {
    let schemaVersion: Int
    /// By discipline, such as "orgo" for OC.
    let courses: [String: [String]]
    /// By topic.
    let topics: [String: [String]]

    static let none = SearchWords(schemaVersion: 1, courses: [:], topics: [:])
}

/// Builds the index on the first search or ahead of it, so that loading the syllabus stays fast.
final class LazySearchIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var build: (() -> SearchIndex)?
    private var built: SearchIndex?

    init(_ build: @escaping @Sendable () -> SearchIndex) { self.build = build }

    var value: SearchIndex {
        lock.withLock {
            if let built { return built }
            let index = build!()
            (built, build) = (index, nil)
            return index
        }
    }
}

/// Every word of every name once, by number, with the topics that have it. A typed word is looked up among the words, and then
/// only the topics with a match are read.
struct SearchIndex: Sendable {
    typealias Strength = Syllabus.Match.Strength
    typealias Found = (topic: Int, strength: Strength)

    private struct Topic {
        let name: [Int]
        let others: [[Int]]
        /// The broader topic and the category.
        let around: [Int]
        /// For a broad topic: all its names, those of the topics under it, its category, exam section and courses. Otherwise empty.
        var covered: [Int] = []
        let isBroad: Bool
    }

    /// How a typed word fits one of the words.
    struct Fit: OptionSet {
        let rawValue: UInt8
        static let whole = Fit(rawValue: 1), start = Fit(rawValue: 2), inside = Fit(rawValue: 4)
    }

    private var words: [SearchWord] = []
    private var numbers: [String: Int] = [:]
    /// The topics that have each word anywhere.
    private var having: [Set<Int>] = []
    private var byForm: [String: [Int]] = [:]
    /// The words in alphabetical order, so that those with the same start are together.
    private var sorted: [Int] = []
    /// The words in topics' names and around them, where the middle of a word counts too.
    private var inNames: [Int] = []
    private var topics: [Topic] = []
    /// Topics by a whole name, written as one word: "x-ray", "x ray" and "xray" are the same.
    private var named: [String: [Found]] = [:]
    private var courses: [String: [Int]] = [:]
    /// The broad topic of each topic.
    private(set) var broad: [Int] = []

    init(_ entries: [Syllabus.Entry], _ categories: [Syllabus.Category], sections: [String: String], _ searchWords: SearchWords) {
        let position = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })
        let categories = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        for (at, entry) in entries.enumerated() {
            // The loader has checked that parents end.
            var top = at
            while let parent = entries[top].parentID.flatMap({ position[$0] }) { top = parent }
            broad.append(top)

            let category = categories[entry.categoryID]?.name ?? "", others = searchWords.topics[entry.id] ?? []
            topics.append(Topic(
                name: number(entry.name), others: others.map { number($0) },
                around: number("\(entry.parentID.flatMap { position[$0] }.map { entries[$0].name } ?? "") \(category)"), isBroad: entry.parentID == nil))
            named[joined(topics[at].name), default: []].append((at, .name))
            for other in Set(topics[at].others.map(joined)) { named[other, default: []].append((at, .otherName)) }
        }
        for (at, entry) in entries.enumerated() {
            topics[broad[at]].covered += topics[at].name + topics[at].others.joined()
            guard entry.parentID == nil, let category = categories[entry.categoryID] else { continue }
            topics[at].covered += number("\(category.name) \(sections[category.section] ?? "")")
            for course in entry.disciplines.flatMap({ searchWords.courses[$0] ?? [] }) { topics[at].covered += number(course) }
        }
        for (discipline, names) in searchWords.courses {
            let taught = entries.indices.filter { entries[$0].disciplines.contains(discipline) }
            for name in names { courses[joined(number(name)), default: []] += taught }
        }
        having = Array(repeating: [], count: words.count)
        for (at, topic) in topics.enumerated() {
            for word in topic.name + topic.others.joined() + topic.around + topic.covered { having[word].insert(at) }
        }
        byForm = Dictionary(grouping: words.indices) { words[$0].form }
        sorted = words.indices.sorted { words[$0].letters.lexicographicallyPrecedes(words[$1].letters) }
        inNames = Set(topics.flatMap { $0.name + $0.around }).sorted()
    }

    private mutating func number(_ text: String) -> [Int] {
        SearchWord.split(text).map { word in
            if let known = numbers[word] { return known }
            words.append(SearchWord(word))
            numbers[word] = words.count - 1
            return words.count - 1
        }
    }

    private func joined(_ name: [Int]) -> String { name.map { words[$0].form }.joined() }

    func find(_ text: String, broadOnly: Bool, ownNamesOnly: Bool) -> [Found] {
        let typed = SearchWord.split(text).map(SearchWord.init)
        guard !typed.isEmpty else { return [] }
        let whole = typed.map(\.form).joined(), fits = typed.map(fits)
        var best: [Int: Strength] = [:]
        for at in candidates(fits) { best[at] = strength(topics[at], fits, broadOnly: broadOnly, ownNamesOnly: ownNamesOnly) }
        if !ownNamesOnly { for at in courses[whole] ?? [] { best[at] = min(.course, best[at] ?? .course) } }
        for (at, strength) in named[whole] ?? [] { best[at] = min(strength, best[at] ?? strength) }
        guard best.isEmpty, !ownNamesOnly else { return inOrder(best, fits) }

        let alone = typed.count == 1
        let close = zip(typed, fits).map { typed, fits in
            var fits = fits
            for (word, known) in words.enumerated() {
                // A lone short word has to be a name by itself: "paris" is not the "parts" of a cell.
                guard let typo = typed.typo(in: known, alone: alone), !alone || known.letters.count > 6 || named[known.form] != nil else { continue }
                fits[word] = typo
            }
            return fits
        }
        for at in candidates(close) { best[at] = strength(topics[at], close, broadOnly: false, ownNamesOnly: true) }
        return inOrder(best, close).map { ($0.topic, .typo) }
    }

    /// The words that a typed word fits.
    private func fits(_ typed: SearchWord) -> [Int: Fit] {
        var fits: [Int: Fit] = [:]
        if typed.stem.count > 2 { for word in inNames where words[word].contains(typed.stem) { fits[word] = .inside } }
        // The first word that doesn't come before the typed one. Those that start with it follow.
        var (low, high) = (0, sorted.count)
        while low < high {
            let middle = (low + high) / 2
            if words[sorted[middle]].letters.lexicographicallyPrecedes(typed.stem) { low = middle + 1 } else { high = middle }
        }
        while low < sorted.count, words[sorted[low]].letters.starts(with: typed.stem) {
            fits[sorted[low], default: []].formUnion([.start, .inside])
            low += 1
        }
        for word in byForm[typed.form] ?? [] { fits[word] = [.whole, .start, .inside] }
        return fits
    }

    /// Topics that have a fitting word for every typed one.
    private func candidates(_ fits: [[Int: Fit]]) -> Set<Int> {
        let having = fits.map { fits in fits.keys.reduce(into: Set<Int>()) { $0.formUnion(having[$1]) } }
        return having.dropFirst().reduce(having[0]) { $0.intersection($1) }
    }

    /// Among equally strong matches, the shorter name is the closer one, and then the broader topic.
    private func inOrder(_ best: [Int: Strength], _ fits: [[Int: Fit]]) -> [Found] {
        best.map { (topic: $0, strength: $1, key: [$1.rawValue, rest(topics[$0], fits, $1), topics[$0].isBroad ? 0 : 1, $0]) }
            .sorted { $0.key.lexicographicallyPrecedes($1.key) }.map { ($0.topic, $0.strength) }
    }

    private func strength(_ topic: Topic, _ fits: [[Int: Fit]], broadOnly: Bool, ownNamesOnly: Bool) -> Strength? {
        if Self.all(fits, .whole, in: topic.name) { return .wordsOfName }
        if topic.others.contains(where: { Self.all(fits, .whole, in: $0, and: topic.name) }) { return .wordsOfOtherName }
        if Self.all(fits, .start, in: topic.name) { return .startsName }
        if topic.others.contains(where: { Self.all(fits, .start, in: $0, and: topic.name) }) { return .startsOtherName }
        if Self.all(fits, .inside, in: topic.name) { return .insideName }
        if !ownNamesOnly, Self.all(fits, .inside, in: topic.name, and: topic.around) { return .around }
        if broadOnly, Self.all(fits, .start, in: topic.covered) { return .covered }
        return nil
    }

    /// Whether every typed word fits one of a name's words, or one of the `extra` ones.
    private static func all(_ fits: [[Int: Fit]], _ fit: Fit, in name: [Int], and extra: [Int] = []) -> Bool {
        typed: for fits in fits {
            for word in name { if let found = fits[word], found.contains(fit) { continue typed } }
            for word in extra { if let found = fits[word], found.contains(fit) { continue typed } }
            return false
        }
        return true
    }

    /// The words left over in the closest name.
    private func rest(_ topic: Topic, _ fits: [[Int: Fit]], _ strength: Strength) -> Int {
        let names: [[Int]] = switch strength {
        case .wordsOfName, .startsName: [topic.name]
        case .wordsOfOtherName: topic.others.filter { Self.all(fits, .whole, in: $0, and: topic.name) }
        case .startsOtherName: topic.others.filter { Self.all(fits, .start, in: $0, and: topic.name) }
        default: []
        }
        return max(0, (names.map(\.count).min() ?? 0) - fits.count)
    }
}

/// One word, in the forms that searching compares.
struct SearchWord: Sendable {
    /// As written, without accents and capitals. Letters are bytes, since comparing those is fast.
    let letters: [UInt8]
    /// The same for every number of a word: "ovum" and "ova", "artery" and "arteries".
    let form: String
    /// What a typed word has to start: "artery" also starts "arterial".
    let stem: [UInt8]

    init(_ word: String) {
        letters = Array(word.utf8)
        form = Self.form(word)
        // A shortened short word would start too much: "cars" is not the start of "carbs".
        let single = Self.singular(word)
        stem = Array((single.count < 5 ? word : single.hasSuffix("y") ? String(single.dropLast()) : single).utf8)
    }

    private static let fillers: Set<String> = [
        "a", "an", "and", "are", "by", "does", "for", "how", "in", "is", "of", "on", "the", "to", "versus", "vs", "what", "with",
    ]
    private static let greek = ["α": "alpha", "β": "beta", "γ": "gamma", "δ": "delta", "λ": "lambda", "π": "pi", "σ": "sigma"]
    private static let apostrophes: Set<Character> = ["'", "’", "‘", "`", "´", "ʼ"]

    /// The words of a text, without small ones unless there is nothing else. "Vitamin A" keeps its last letter.
    static func split(_ text: String) -> [String] {
        // The mapping makes "FADH₂" the same as "FADH2".
        var text = String(text.map { apostrophes.contains($0) ? "'" : $0 }).precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        for (letter, name) in greek where text.contains(letter) { text = text.replacing(letter, with: " \(name) ") }
        let words = text.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.compactMap { part -> String? in
            // "Hess's" is "Hess", and "5'" is "5".
            let word = (part.hasSuffix("'s") ? part.dropLast(2) : part).filter { $0 != "'" }
            return word.isEmpty ? nil : String(word)
        }
        let telling = words.enumerated().filter { !fillers.contains($1) || ($1 == "a" && $0 > 0 && $0 == words.count - 1) }.map(\.element)
        return telling.isEmpty ? words : telling
    }

    private static let irregular = ["lenses": "lens", "gases": "gas", "biases": "bias", "axes": "axis", "women": "woman", "men": "man", "children": "child"]
    private static let singularsInS: Set<String> = ["lens", "bias", "gas", "physics"]

    static func singular(_ word: String) -> String {
        if let single = irregular[word] { return single }
        guard word.count > 3, word.hasSuffix("s"), !["ss", "us", "is"].contains(where: word.hasSuffix), !singularsInS.contains(word) else { return word }
        if word.count > 4, word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        let drops = word.count > 5 && ["xes", "ches", "shes", "sses", "uses"].contains(where: word.hasSuffix) ? 2 : 1
        return String(word.dropLast(drops))
    }

    private static func form(_ word: String) -> String {
        let single = singular(word)
        guard single.count > 5 || ["ova", "ovum"].contains(single) else { return single }
        // Latin and Greek endings: bacterium and bacteria, mitochondrion and mitochondria, nucleus and nuclei.
        for (endings, mark) in [(["um", "on", "a"], "+a"), (["us", "i"], "+i")] {
            if let ending = endings.first(where: single.hasSuffix) { return single.dropLast(ending.count) + mark }
        }
        return single
    }

    func contains(_ part: [UInt8]) -> Bool {
        guard part.count <= letters.count else { return false }
        for start in 0...letters.count - part.count where letters[start] == part[0] {
            if letters[start..<start + part.count].elementsEqual(part) { return true }
        }
        return false
    }

    /// One letter more, less, different or swapped, in words of five letters or more. Short words need the right first letter,
    /// or "cells" would be "bells". The word can be unfinished from six letters on. Beside other words, a typed word can also
    /// be one short: "amno acids".
    func typo(in word: SearchWord, alone: Bool) -> SearchIndex.Fit? {
        let other = word.letters
        guard letters.count > (alone ? 4 : 3), other.count > 4, other.count + 2 > stem.count else { return nil }
        guard letters.count > 6 || letters[0] == other[0] || (letters[0] == other[1] && letters[1] == other[0]) else { return nil }
        // With one letter wrong, the first two still have one in common. This rules out most words quickly.
        guard letters[0] == other[0] || letters[1] == other[1] || letters[0] == other[1] || letters[1] == other[0] else { return nil }
        guard !letters.contains(where: Self.isDigit), !other.contains(where: Self.isDigit) else { return nil }
        if Self.isOneEdit(letters[...], other[...]) || (stem.count > 4 && Self.isOneEdit(stem[...], other[...])) { return [.whole, .start] }
        guard letters.count > 5, other.count > letters.count else { return nil }
        return (letters.count - 1...letters.count + 1).contains { Self.isOneEdit(letters[...], other.prefix($0)) } ? .start : nil
    }

    private static func isDigit(_ letter: UInt8) -> Bool { (48...57).contains(letter) }

    static func isOneEdit(_ one: ArraySlice<UInt8>, _ other: ArraySlice<UInt8>) -> Bool {
        guard abs(one.count - other.count) < 2 else { return false }
        let (short, long) = one.count <= other.count ? (Array(one), Array(other)) : (Array(other), Array(one))
        let first = zip(short, long).prefix { $0 == $1 }.count
        if short.count < long.count { return short[first...].elementsEqual(long[(first + 1)...]) }
        guard first < short.count else { return true }
        if short[(first + 1)...].elementsEqual(long[(first + 1)...]) { return true }
        return first + 1 < short.count && short[first] == long[first + 1] && short[first + 1] == long[first]
            && short[(first + 2)...].elementsEqual(long[(first + 2)...])
    }
}
