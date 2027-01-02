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
        let key, itemID, topicID: String, isCard, isRight: Bool, at: StudyMoment
        var time: Int64 { at.millisecondsSince1970 }
    }

    public var standings: [TopicStrengths.Standing] { strengths.standings }

    /// The latest lesson on a topic, taken here or logged.
    public func lastLesson(on topicID: String) -> StudyMoment? {
        ([lessons[topicID]] + [strengths.standings.first { $0.id == topicID }?.lessons.last]).compactMap { $0 }.max { $0.millisecondsSince1970 < $1.millisecondsSince1970 }
    }

    /// Each kind in the order that is most useful. What a dismissal covers can't bring its note back.
    public func notes(beside notebook: MixUpNotebook, removed: [String: NotebookChoices.Dismissal] = [:]) -> [NoticedNote] {
        let covered = removed.compactMapValues(\.covers), answers = answers()
        let notes = maybes(answers, notebook, covered) + forgotten(answers.filter(\.isCard), covered) + topics(answers, covered) + areas(covered) + exams(covered)
        return notes.filter { removed[$0.id].map { $0.covers != nil } ?? true }
    }

    // MARK: What a dismissal covers

    /// Everything recorded so far that could bring a note back, by names that no clock changes. It leaves out what can't: a topic's
    /// right answers, and cards she never missed. Hidden questions are in it, since she can bring one back.
    public func evidence(for noteID: String) -> Set<String> {
        guard let colon = noteID.firstIndex(of: ":") else { return [] }
        let name = String(noteID[noteID.index(after: colon)...]), kind = noteID[..<colon]
        let broad = TopicStrengths.LessonTopics(syllabus).broad
        func isOn(_ topicID: String?) -> Bool { topicID.map { (broad[$0] ?? $0) == name } ?? true }
        let reviews = cards?.record.reviews ?? []
        let attempts = history.entries.compactMap { entry -> (key: String, cardID: String?, topicID: String, isError: Bool)? in
            guard case .attempt(let attempt) = entry.observation.body else { return nil }
            return (Self.key(entry.observation), attempt.cardID, entry.observation.topicID, !attempt.response.isIndependentSuccess)
        }
        func isMiss(_ review: FactReview) -> Bool { switch review.response { case .typed(_, let isRight): !isRight; case .shown: true; case .rated, .claimed: false } }
        switch kind {
        case "idea":
            return Set(
                bank.record.uses.filter { $0.optionID != nil && idea($0.questionID) == name }.map(Self.key) + reviews.filter { idea($0.cardID) == name }.map(Self.key)
                    + attempts.filter { $0.cardID.flatMap(idea) == name }.map(\.key))
        case "cards":
            let missed = Set(reviews.filter(isMiss).map(\.cardID) + attempts.filter(\.isError).compactMap(\.cardID))
            return Set(
                reviews.filter { missed.contains($0.cardID) && isOn(cards?.card($0.cardID)?.topicID) }.map(Self.key)
                    + attempts.filter { $0.cardID.map(missed.contains) == true && isOn($0.topicID) }.map(\.key))
        case "topic":
            return Set(
                bank.record.uses.filter { use in use.optionID != nil && bank.question(use.questionID).map { isOn($0.topicID) && $0.content.keyID != use.optionID } ?? true }.map(Self.key)
                    + reviews.filter { isMiss($0) && isOn(cards?.card($0.cardID)?.topicID) }.map(Self.key) + attempts.filter { $0.isError && isOn($0.topicID) }.map(\.key)
                    + mistakes.mistakes.filter { $0.topicID != nil && isOn($0.topicID) }.map { Self.key($0.id, $0.reason) })
        case "area": return Set(reports.reports.compactMap { report in Int(name).flatMap { Self.key(report, $0) } })
        case "exam": return Set(mistakes.mistakes.filter { $0.reason.rawValue == name }.map { Self.key($0.id, $0.reason) })
        default: return []
        }
    }

    private static func key(_ use: QuestionUse) -> String { "q.\(use.sessionID).\(use.questionID)" }
    private static func key(_ review: FactReview) -> String { "c.\(review.id)" }
    private static func key(_ observation: StudyObservation) -> String { "o.\(observation.id)" }
    private static func key(_ mistakeID: String, _ reason: MistakeReason) -> String { "m.\(mistakeID).\(reason.rawValue)" }
    /// With its counts, so that importing the same report again is nothing new.
    private static func key(_ report: ExamReport, _ area: Int) -> String? { report.counts[.area(area)].map { "r.\(report.id).\($0.right).\($0.total)" } }

    // MARK: Her answers

    /// Oldest first. Hidden and withdrawn questions and hidden cards are left out.
    private func answers() -> [Answer] {
        let broad = TopicStrengths.LessonTopics(syllabus).broad
        var found: [Answer] = bank.record.uses.compactMap { use in
            guard !bank.hadHelp(use), let question = bank.question(use.questionID), let result = bank.result(of: use), result == .right || result == .wrong else { return nil }
            return Answer(key: Self.key(use), itemID: use.questionID, topicID: question.topicID, isCard: false, isRight: result == .right, at: use.used)
        }
        var last: [String: StudyMoment] = [:]
        /// After the first time on a day its answer has been seen.
        func add(_ key: String, _ cardID: String, _ topicID: String, _ isRight: Bool?, _ at: StudyMoment) {
            let isFirst = last[cardID].map { TopicStrengths.isLaterDay(at, than: $0) } ?? true
            last[cardID] = at
            guard isFirst, let isRight, !discussed.holds(cardID, at: at) else { return }
            found.append(Answer(key: key, itemID: cardID, topicID: broad[topicID] ?? topicID, isCard: true, isRight: isRight, at: at))
        }
        for review in cards?.record.reviews ?? [] {
            guard let cards, let card = cards.card(review.cardID), !cards.has(.flagged, card.id) else { continue }
            switch review.response {
            case .typed(_, let isRight): add(Self.key(review), card.id, card.topicID, isRight, review.moment)
            case .shown: add(Self.key(review), card.id, card.topicID, false, review.moment)
            case .rated, .claimed: add(Self.key(review), card.id, card.topicID, nil, review.moment)
            }
        }
        for entry in history.entries {
            guard case .attempt(let attempt) = entry.observation.body, let cardID = attempt.cardID, attempt.response != .skipped else { continue }
            add(Self.key(entry.observation), cardID, entry.observation.topicID, entry.evidence == .assistedPractice ? nil : attempt.response.isIndependentSuccess, entry.observation.occurred)
        }
        return found.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }

    // MARK: Each kind

    /// The ideas with the most misses first. One that she already noted isn't guessed at again while that note is open.
    private func maybes(_ answers: [Answer], _ notebook: MixUpNotebook, _ covered: [String: Set<String>]) -> [NoticedNote] {
        var byIdea: [String: [Answer]] = [:]
        for answer in answers { if let id = idea(answer.itemID) { byIdea[id, default: []].append(answer) } }
        return byIdea.compactMap { ideaID, answers -> NoticedNote? in
            let noted = notebook.entries.filter { $0.point.ideaID == ideaID }, id = NoticedNote.ideaNote(ideaID)
            guard !noted.contains(where: { $0.state == .open }) else { return nil }
            // What she answered before that note was settled is part of it.
            let start = noted.map { ($0.sortedOut ?? $0.opened).millisecondsSince1970 }.max() ?? .min
            let answers = answers.filter { $0.time > start && covered[id]?.contains($0.key) != true }
            // She got the last one right, so nothing points at a mix-up now.
            guard let latest = answers.last, !latest.isRight else { return nil }
            let missed = Dictionary(answers.map { ($0.itemID, $0) }) { $1 }.values.filter { !$0.isRight }.sorted { ($0.time, $0.itemID) < ($1.time, $1.itemID) }
            guard missed.count >= Self.missesForMaybe else { return nil }
            return NoticedNote(id: id, kind: .maybe(ideaID: ideaID), state: .noticed, topicID: latest.topicID, count: missed.count, itemIDs: missed.map(\.itemID), first: missed.first?.at, last: latest.at)
        }
        .sorted { (-$0.count, -($0.last?.millisecondsSince1970 ?? 0), $0.id) < (-$1.count, -($1.last?.millisecondsSince1970 ?? 0), $1.id) }
    }

    /// One note for each topic, so that a bad week doesn't fill the page. One she marked "I know this already" is left out.
    private func forgotten(_ answers: [Answer], _ covered: [String: Set<String>]) -> [NoticedNote] {
        struct Card { var id: String; var misses = 0, streak = 0; var noticed, sortedOut, last: StudyMoment? }
        var cards: [String: [Card]] = [:]
        for (cardID, answers) in Dictionary(grouping: answers, by: \.itemID) where self.cards?.has(.known, cardID) != true {
            let topicID = answers[0].topicID
            var card = Card(id: cardID)
            for answer in answers where covered[NoticedNote.cardsNote(topicID)]?.contains(answer.key) != true {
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

    /// As in `toWorkOn`, also once she dismissed the video while there is something to practice. A lesson taken after a miss that still stands means she is on it.
    private func topics(_ answers: [Answer], _ covered: [String: Set<String>]) -> [NoticedNote] {
        var misses: [String: (key: String, at: StudyMoment)] = [:]
        for answer in answers where !answer.isRight { misses[answer.itemID] = (answer.key, answer.at) }
        for entry in history.entries { if case .attempt(let attempt) = entry.observation.body, attempt.cardID == nil, attempt.response.isError { misses[attempt.itemID] = (Self.key(entry.observation), entry.observation.occurred) } }
        let broad = TopicStrengths.LessonTopics(syllabus).broad, logged = mistakes.mistakes.filter(\.reason.suggestsTopicGap)
        return strengths.toWorkOn.compactMap { standing in
            guard standing.strength == .needsWork || standing.examMistakes > 0 || standing.rewatch != nil || standing.hasMore else { return nil }
            let id = NoticedNote.topicNote(standing.id), missed = standing.missed.compactMap { misses[$0.id] }
            let moments = missed.map(\.at).sorted { $0.millisecondsSince1970 < $1.millisecondsSince1970 }
            if let covered = covered[id], missed.count(where: { !covered.contains($0.key) }) < Self.missesToReturn,
               !logged.contains(where: { $0.topicID.map { broad[$0] } == standing.id && !covered.contains(Self.key($0.id, $0.reason)) }) { return nil }
            let isOnIt = lastLesson(on: standing.id).map { lesson in moments.first.map { $0.millisecondsSince1970 < lesson.millisecondsSince1970 } ?? false } ?? false
            return NoticedNote(id: id, kind: .topic(standing), state: isOnIt ? .working : .noticed, topicID: standing.id, count: standing.missed.count + standing.examMistakes, first: moments.first, last: moments.last)
        }
    }

    /// Only while there is a topic in it to find out about.
    private func areas(_ covered: [String: Set<String>]) -> [NoticedNote] {
        ReportAreas(reports, on: now.localDay).weakest.compactMap { area in
            let id = NoticedNote.areaNote(area.number), reports = reports.reports.filter { $0.counts[.area(area.number)] != nil }
            if let covered = covered[id], !reports.contains(where: { Self.key($0, area.number).map { !covered.contains($0) } ?? false }) { return nil }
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
    private func exams(_ covered: [String: Set<String>]) -> [NoticedNote] {
        guard let exam = mistakes.exams.filter({ exam in mistakes.mistakes.contains { $0.examID == exam.id } }).enumerated().max(by: { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) })?.element else { return [] }
        return [MistakeReason.ranOutOfTime, .misread].compactMap { reason in
            let id = NoticedNote.examNote(reason), logged = mistakes.mistakes(in: exam.id).filter { $0.reason == reason }
            guard logged.count(where: { covered[id]?.contains(Self.key($0.id, $0.reason)) != true }) >= Self.missesForExam else { return nil }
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
    private struct Offer: Codable, Hashable { let at: StudyMoment; let noteID: String?; var cards: [String]? }

    /// What she removed. Only what it doesn't cover can bring the note back. It holds no day, so a clock that was wrong changes nothing.
    public struct Dismissal: Codable, Hashable, Sendable {
        /// `NoticedRecord.evidence`. `nil` until that is known, and then the note stays away.
        public internal(set) var covers: Set<String>?
    }

    public private(set) var version = currentVersion
    /// By the note's ID.
    public private(set) var removed: [String: Dismissal] = [:]
    public private(set) var wordings: [String: String] = [:]
    private var offer: Offer?
    /// The questions and cards in `MixUpNotebook.deletedItemIDs` whose idea is dismissed here too. An earlier version deletes a note without that.
    private var taken: Set<String> = []

    public init() {}

    public var isSound: Bool { version == Self.currentVersion }

    /// `itemID` is the question or card of a note of hers that she deleted with it.
    public mutating func remove(_ noteID: String, covers: Set<String>?, itemID: String? = nil) {
        (removed[noteID], wordings[noteID]) = (Dismissal(covers: covers), nil)
        if let itemID { taken.insert(itemID) }
    }
    public mutating func putBack(_ noteID: String, removed old: Dismissal?, wording: String?) { (removed[noteID], wordings[noteID]) = (old, wording) }
    public mutating func reword(_ noteID: String, _ sentence: String) { wordings[noteID] = MixUpNotebook.clean(sentence) ?? wordings[noteID] }

    /// Whether `settle` has anything to do.
    public func isSettled(_ deleted: Set<String>, idea: (String) -> String?) -> Bool {
        removed.values.allSatisfy { $0.covers != nil } && taken.isSubset(of: deleted) && !deleted.subtracting(taken).contains { idea($0) != nil }
    }
    /// Fills in what a dismissal covers, and dismisses the guess about each note deleted elsewhere. Nobody knows when that was, so it
    /// covers every answer so far. One whose idea isn't known waits until it is.
    public mutating func settle(_ deleted: Set<String>, with record: NoticedRecord) {
        taken.formIntersection(deleted)
        for itemID in deleted.subtracting(taken) { if let idea = record.idea(itemID) { remove(NoticedNote.ideaNote(idea), covers: nil, itemID: itemID) } }
        for (id, dismissal) in removed where dismissal.covers == nil { removed[id] = Dismissal(covers: record.evidence(for: id)) }
    }

    /// Whether today's is settled.
    public func isChosen(at now: StudyMoment) -> Bool { offer.map { now.days(since: $0.at) == 0 } ?? false }
    /// `cards` are the ones to recall, so that recalling them doesn't make room for others that day.
    public mutating func choose(_ noteID: String?, cards: [String] = [], at now: StudyMoment) { offer = Offer(at: now, noteID: noteID, cards: cards.isEmpty ? nil : cards) }
    public func cards(at now: StudyMoment) -> [String] { isChosen(at: now) ? offer?.cards ?? [] : [] }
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
