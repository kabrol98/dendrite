import Foundation

/// A note the app makes itself. It is worked out from the saved records each time, so it can't drift from them, and it changes no
/// label, count or plan. What she confirmed or wrote is in `MixUpNotebook`. What she removed or reworded is in `NotebookChoices`.
public struct NoticedNote: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// An idea she missed more than once. Only a guess at what she thinks until she says yes.
        case maybe(ideaID: String)
        /// Cards she missed again and again, the most missed first.
        case forgotten(cards: [String])
        /// A topic to work on, by its label, a practice exam or the videos.
        case topic(TopicStrengths.Standing)
        /// A low area on a score report. It covers many topics, so it says nothing about any one of them.
        case area(ReportAreas.Area)
        /// How she took the latest exam she logged.
        case exam(MistakeReason, LoggedExam)
    }
    public enum State: Hashable, Sendable { case noticed, working, sortedOut(StudyMoment) }

    public let id: String
    public let kind: Kind
    public let state: State
    /// A broad topic. `nil` for an area and for how she takes exams.
    public let topicID: String?
    /// Misses or questions behind it.
    public let count: Int
    /// The questions and cards behind a guess.
    public internal(set) var itemIDs: [String] = []
    /// The first and the last answer behind it.
    public internal(set) var first, last: StudyMoment?

    public static func ideaNote(_ ideaID: String) -> String { "idea:\(ideaID)" }
    public static func topicNote(_ topicID: String) -> String { "topic:\(topicID)" }
    static func cardsNote(_ topicID: String) -> String { "cards:\(topicID)" }
    static func areaNote(_ number: Int) -> String { "area:\(number)" }
    static func examNote(_ reason: MistakeReason) -> String { "exam:\(reason.rawValue)" }
}

/// What the notes are worked out from.
public struct NoticedRecord {
    /// Different questions or cards on one idea that she last got wrong, before the app guesses at a mix-up. One says little, because
    /// no wrong choice is marked with the mix-up it shows.
    public static let missesForMaybe = 2
    /// Days on which she missed the same card.
    public static let missesForForgotten = 3
    /// Later days in a row on which she recalled it, which sort it out.
    public static let rightsToSortOut = 2
    /// Misses with the same reason on one exam.
    public static let missesForExam = 2
    /// Misses on a topic after she removed its note, which bring it back.
    static let missesToReturn = 2
    /// How long something recalled again stays listed.
    public static let daysListed = 14

    let bank: QuestionBank, cards: CardSchedule?, history: StudyHistory, discussed: Discussions, strengths: TopicStrengths
    let mistakes: MistakeLog, reports: ExamReports, syllabus: Syllabus
    /// Question or card to idea, where it is known.
    let idea: (String) -> String?
    /// When she last finished a topic's guided lesson.
    let lessons: [String: StudyMoment]
    let now: StudyMoment

    public init(
        bank: QuestionBank, cards: CardSchedule?, history: StudyHistory, discussed: Discussions, strengths: TopicStrengths, mistakes: MistakeLog, reports: ExamReports,
        syllabus: Syllabus, idea: @escaping (String) -> String?, lessons: [String: StudyMoment], now: StudyMoment
    ) {
        (self.bank, self.cards, self.history, self.discussed, self.strengths, self.mistakes) = (bank, cards, history, discussed, strengths, mistakes)
        (self.reports, self.syllabus, self.idea, self.lessons, self.now) = (reports, syllabus, idea, lessons, now)
    }

    /// An answer without help, the first to that question or card on its day.
    private struct Answer {
        let itemID, topicID: String, isCard, isRight: Bool, at: StudyMoment
        var time: Int64 { at.millisecondsSince1970 }
    }

    /// The latest lesson on a topic, taken here or logged.
    public func lastLesson(on topicID: String) -> StudyMoment? {
        ([lessons[topicID]] + [strengths.standings.first { $0.id == topicID }?.lessons.last]).compactMap { $0 }.max { $0.millisecondsSince1970 < $1.millisecondsSince1970 }
    }

    /// Each kind in the order that is most useful. `removed` is when she removed a note: only what is recorded later can bring it back.
    public func notes(beside notebook: MixUpNotebook, removed: [String: StudyMoment] = [:]) -> [NoticedNote] {
        let since = removed.mapValues(\.millisecondsSince1970), answers = answers()
        return maybes(answers, notebook, since) + forgotten(answers.filter(\.isCard), since) + topics(answers, since) + areas(removed) + exams(since)
    }

    // MARK: Her answers

    /// Oldest first. Hidden and withdrawn questions and hidden cards are left out.
    private func answers() -> [Answer] {
        let broad = TopicStrengths.LessonTopics(syllabus).broad
        var found: [Answer] = bank.record.uses.compactMap { use in
            guard !bank.hadHelp(use), let question = bank.question(use.questionID), let result = bank.result(of: use), result == .right || result == .wrong else { return nil }
            return Answer(itemID: use.questionID, topicID: question.topicID, isCard: false, isRight: result == .right, at: use.used)
        }
        var last: [String: StudyMoment] = [:]
        /// After the first time on a day its answer has been seen.
        func add(_ cardID: String, _ topicID: String, _ isRight: Bool?, _ at: StudyMoment) {
            let isFirst = last[cardID].map { TopicStrengths.isLaterDay(at, than: $0) } ?? true
            last[cardID] = at
            guard isFirst, let isRight, !discussed.holds(cardID, at: at) else { return }
            found.append(Answer(itemID: cardID, topicID: broad[topicID] ?? topicID, isCard: true, isRight: isRight, at: at))
        }
        for review in cards?.record.reviews ?? [] {
            guard let cards, let card = cards.card(review.cardID), !cards.has(.flagged, card.id) else { continue }
            switch review.response {
            case .typed(_, let isRight): add(card.id, card.topicID, isRight, review.moment)
            case .shown: add(card.id, card.topicID, false, review.moment)
            case .rated, .claimed: add(card.id, card.topicID, nil, review.moment)
            }
        }
        for entry in history.entries {
            guard case .attempt(let attempt) = entry.observation.body, let cardID = attempt.cardID, attempt.response != .skipped else { continue }
            add(cardID, entry.observation.topicID, entry.evidence == .assistedPractice ? nil : attempt.response.isIndependentSuccess, entry.observation.occurred)
        }
        return found.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }

    // MARK: Each kind

    /// The ideas with the most misses first. One that she already noted isn't guessed at again while that note is open.
    private func maybes(_ answers: [Answer], _ notebook: MixUpNotebook, _ since: [String: Int64]) -> [NoticedNote] {
        var byIdea: [String: [Answer]] = [:]
        for answer in answers { if let id = idea(answer.itemID) { byIdea[id, default: []].append(answer) } }
        return byIdea.compactMap { ideaID, answers -> NoticedNote? in
            let noted = notebook.entries.filter { $0.point.ideaID == ideaID }, id = NoticedNote.ideaNote(ideaID)
            guard !noted.contains(where: { $0.state == .open }) else { return nil }
            // What she answered before that note was settled is part of it.
            let start = max(since[id] ?? .min, noted.map { ($0.sortedOut ?? $0.opened).millisecondsSince1970 }.max() ?? .min)
            let answers = answers.filter { $0.time > start }
            // She got the last one right, so nothing points at a mix-up now.
            guard let latest = answers.last, !latest.isRight else { return nil }
            let missed = Dictionary(answers.map { ($0.itemID, $0) }) { $1 }.values.filter { !$0.isRight }.sorted { ($0.time, $0.itemID) < ($1.time, $1.itemID) }
            guard missed.count >= Self.missesForMaybe else { return nil }
            return NoticedNote(id: id, kind: .maybe(ideaID: ideaID), state: .noticed, topicID: latest.topicID, count: missed.count, itemIDs: missed.map(\.itemID), first: missed.first?.at, last: latest.at)
        }
        .sorted { (-$0.count, -($0.last?.millisecondsSince1970 ?? 0), $0.id) < (-$1.count, -($1.last?.millisecondsSince1970 ?? 0), $1.id) }
    }

    /// One note for each topic, so that a bad week doesn't fill the page.
    private func forgotten(_ answers: [Answer], _ since: [String: Int64]) -> [NoticedNote] {
        struct Card { var id: String; var misses = 0, streak = 0; var noticed, sortedOut, last: StudyMoment? }
        var cards: [String: [Card]] = [:]
        for (cardID, answers) in Dictionary(grouping: answers, by: \.itemID) {
            let topicID = answers[0].topicID
            var card = Card(id: cardID)
            for answer in answers where answer.time > since[NoticedNote.cardsNote(topicID)] ?? .min {
                card.last = answer.at
                card.streak = answer.isRight ? card.streak + 1 : 0
                if !answer.isRight {
                    card.misses += 1
                    card.sortedOut = nil
                    if card.misses >= Self.missesForForgotten, card.noticed == nil { card.noticed = answer.at }
                } else if card.streak >= Self.rightsToSortOut {
                    if card.noticed != nil { card.sortedOut = answer.at }
                    (card.misses, card.noticed) = (0, nil)
                }
            }
            if card.noticed != nil || card.sortedOut.map({ now.days(since: $0) <= Self.daysListed }) == true { cards[topicID, default: []].append(card) }
        }
        return cards.map { topicID, cards in
            let open = cards.filter { $0.noticed != nil }.sorted { (-$0.misses, $0.id) < (-$1.misses, $1.id) }, shown = open.isEmpty ? cards.sorted { $0.id < $1.id } : open
            func latest(_ moments: [StudyMoment?]) -> StudyMoment? { moments.compactMap { $0 }.max { $0.millisecondsSince1970 < $1.millisecondsSince1970 } }
            let state: NoticedNote.State = open.isEmpty ? .sortedOut(latest(shown.map(\.sortedOut))!) : open.contains { $0.streak > 0 } ? .working : .noticed
            return NoticedNote(
                id: NoticedNote.cardsNote(topicID), kind: .forgotten(cards: shown.map(\.id)), state: state, topicID: topicID, count: open.map(\.misses).reduce(0, +),
                itemIDs: shown.map(\.id), first: open.compactMap(\.noticed).min { $0.millisecondsSince1970 < $1.millisecondsSince1970 }, last: latest(shown.map(\.last)))
        }
        .sorted { (-$0.count, $0.id) < (-$1.count, $1.id) }
    }

    /// As in `toWorkOn`. A lesson taken after a miss that still stands means she is on it.
    private func topics(_ answers: [Answer], _ since: [String: Int64]) -> [NoticedNote] {
        var misses: [String: StudyMoment] = [:]
        for answer in answers where !answer.isRight { misses[answer.itemID] = answer.at }
        for entry in history.entries { if case .attempt(let attempt) = entry.observation.body, attempt.cardID == nil, attempt.response.isError { misses[attempt.itemID] = entry.observation.occurred } }
        let broad = TopicStrengths.LessonTopics(syllabus).broad, logged = mistakes.loggedTopics.filter(\.reason.suggestsTopicGap)
        return strengths.toWorkOn.compactMap { standing in
            guard standing.strength == .needsWork || standing.examMistakes > 0 || standing.rewatch != nil else { return nil }
            let id = NoticedNote.topicNote(standing.id), moments = standing.missed.compactMap { misses[$0.id] }.sorted { $0.millisecondsSince1970 < $1.millisecondsSince1970 }
            if let start = since[id], moments.count(where: { $0.millisecondsSince1970 > start }) < Self.missesToReturn,
               !logged.contains(where: { broad[$0.topicID] == standing.id && $0.logged.millisecondsSince1970 > start }) { return nil }
            let isOnIt = lastLesson(on: standing.id).map { lesson in moments.first.map { $0.millisecondsSince1970 < lesson.millisecondsSince1970 } ?? false } ?? false
            return NoticedNote(id: id, kind: .topic(standing), state: isOnIt ? .working : .noticed, topicID: standing.id, count: standing.missed.count + standing.examMistakes, first: moments.first, last: moments.last)
        }
    }

    /// Only while there is a topic in it to find out about.
    private func areas(_ removed: [String: StudyMoment]) -> [NoticedNote] {
        ReportAreas(reports, on: now.localDay).weakest.compactMap { area in
            let id = NoticedNote.areaNote(area.number), reports = reports.reports.filter { $0.counts[.area(area.number)] != nil }
            if let day = removed[id]?.localDay, !reports.contains(where: { $0.imported > day }) { return nil }
            guard !CheckUp.questions(in: area.number, strengths, bank, at: now).isEmpty else { return nil }
            let imported = reports.first { $0.id == area.exam.id }?.imported
            let isOnIt = bank.record.uses.contains { use in
                guard use.optionID != nil, let imported, use.used.localDay >= imported, let question = bank.question(use.questionID) else { return false }
                return syllabus.topics.first { $0.id == question.topicID }.flatMap { ReportAreas.number($0.categoryID) } == area.number
            }
            return NoticedNote(id: id, kind: .area(area), state: isOnIt ? .working : .noticed, topicID: nil, count: area.count.total - area.count.right)
        }
    }

    /// From the latest exam with a log, since an older one says little about how she takes them now.
    private func exams(_ since: [String: Int64]) -> [NoticedNote] {
        guard let exam = mistakes.exams.filter({ exam in mistakes.mistakes.contains { $0.examID == exam.id } }).enumerated().max(by: { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) })?.element else { return [] }
        return [MistakeReason.ranOutOfTime, .misread].compactMap { reason in
            let id = NoticedNote.examNote(reason), logged = mistakes.mistakes(in: exam.id).filter { $0.reason == reason }
            guard logged.count(where: { $0.logged.millisecondsSince1970 > since[id] ?? .min }) >= Self.missesForExam else { return nil }
            let isOnIt = bank.record.passageSessions.values.contains { $0.localDay > exam.day }
            return NoticedNote(id: id, kind: .exam(reason, exam), state: isOnIt ? .working : .noticed, topicID: nil, count: logged.count)
        }
    }
}

/// What she decided about the notes the app makes: those she removed, and her own words for them. A version without it keeps her
/// mix-ups, which are saved apart.
public struct NotebookChoices: Codable, Hashable, Sendable {
    /// Raise it when an older app could misread what is saved.
    public static let currentVersion = 1

    /// The one suggestion of a day. `noteID` is `nil` if there is none, or once she said not today.
    private struct Offer: Codable, Hashable { let at: StudyMoment; let noteID: String? }

    public private(set) var version = currentVersion
    /// By the note's ID. Only what is recorded after that can bring it back.
    public private(set) var removed: [String: StudyMoment] = [:]
    public private(set) var wordings: [String: String] = [:]
    private var offer: Offer?

    public init() {}

    public var isSound: Bool { version == Self.currentVersion }

    public mutating func remove(_ noteID: String, at now: StudyMoment) { (removed[noteID], wordings[noteID]) = (now, nil) }
    public mutating func putBack(_ noteID: String, removed old: StudyMoment?, wording: String?) { (removed[noteID], wordings[noteID]) = (old, wording) }
    public mutating func reword(_ noteID: String, _ sentence: String) { wordings[noteID] = MixUpNotebook.clean(sentence) ?? wordings[noteID] }

    /// The clock was ahead when she removed it. Waiting for that day could take months.
    public mutating func correct(at now: StudyMoment) { for (id, at) in removed where now.days(since: at) < 0 { removed[id] = now } }

    /// Whether today's is settled.
    public func isChosen(at now: StudyMoment) -> Bool { offer.map { now.days(since: $0.at) == 0 } ?? false }
    public mutating func choose(_ noteID: String?, at now: StudyMoment) { offer = Offer(at: now, noteID: noteID) }
    /// Also on an earlier day.
    public var lastSuggested: String? { offer?.noteID }
    public func today(at now: StudyMoment) -> String? { isChosen(at: now) ? offer?.noteID : nil }
}

extension StudyIdea {
    /// "Thinks any alcohol can be oxidized" as she is told it: "You may think any alcohol can be oxidized." Once she says yes it is
    /// "You think…".
    public func sentence(isConfirmed: Bool) -> String {
        var words = mixUp.split(separator: " ").map(String.init)
        guard let first = words.first else { return mixUp }
        words[0] = Self.plain(first.prefix(1).lowercased() + first.dropFirst())
        // "Counts the bonds and forgets the lone pairs": only verbs about her.
        for index in words.indices.dropFirst() where ["and", "or", "so"].contains(words[index - 1]) && Self.verbs.contains(words[index]) { words[index] = Self.plain(words[index]) }
        return (isConfirmed ? "You " : "You may ") + words.joined(separator: " ") + "."
    }
    private static let verbs: Set<String> = ["ignores", "forgets", "misses", "counts", "takes", "splits", "thinks", "calls"]
    /// "matches" to "match".
    private static func plain(_ verb: String) -> String {
        if verb.hasSuffix("ies") { return verb.dropLast(3) + "y" }
        return String(verb.dropLast(["xes", "ches", "shes", "sses", "oes"].contains(where: verb.hasSuffix) ? 2 : 1))
    }
}
