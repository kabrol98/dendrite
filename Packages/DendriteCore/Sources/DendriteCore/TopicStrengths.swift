import Foundation

/// How a topic is going, from answers given without help. docs/learning.md has the rules in words.
public enum TopicStrength: Hashable, Sendable, CaseIterable {
    case needsWork, gettingThere
    /// At least 80% right on one day, with nothing left to check it on another.
    case rightSoFar
    case strong, notEnough
}

/// Every broad syllabus topic's standing. All of it is derived from the stored records, so hiding a question, undoing,
/// correcting a key, relaunching or restoring needs no special handling.
public struct TopicStrengths: Sendable {
    /// Different questions and cards needed before a topic gets a label.
    public static let minimumAnswers = 5
    /// How many of the latest questions count, and separately how many of the latest cards.
    public static let latest = 10
    /// Studying past midnight is still one day. Answers on two days are at least this far apart, and an exam's day lasts
    /// this long into the next.
    static let hoursBetweenDays = 6

    /// Something that can be answered again.
    public enum Item: Hashable, Sendable {
        case question(String), lessonStep(String), factCard(String), structureCard(String)

        var isCard: Bool {
            switch self {
            case .question, .lessonStep: false
            case .factCard, .structureCard: true
            }
        }

        /// As its answers are stored.
        public var id: String {
            switch self { case .question(let id), .lessonStep(let id), .factCard(let id), .structureCard(let id): id }
        }
    }

    /// A reason to go back to the topic's video.
    public struct Rewatch: Hashable, Sendable {
        /// Days with a miss that still stands.
        public let days: Int
        /// The last lesson logged on this topic.
        public let lesson: StudyObservation?
    }

    public struct Standing: Hashable, Sendable, Identifiable {
        public let topic: Syllabus.Entry
        public var id: String { topic.id }
        /// Any lesson logged or anything practiced, right or wrong. Says nothing about how well it is known.
        public internal(set) var isCovered = false
        /// By the latest answer to each of the questions and cards that count.
        public internal(set) var questions = Tally()
        public internal(set) var cards = Tally()
        /// Different days with a right answer to one of the counted questions and cards that are right now.
        public internal(set) var rightDays = 0
        public internal(set) var lastAnswered: StudyMoment?
        /// Counted questions and cards whose latest answer was wrong, the latest last.
        public internal(set) var missed: [Item] = []
        /// The student's own latest ratings: how many were "Got it". Never part of the label.
        public internal(set) var rated = Tally()
        /// Questions missed on practice exams and not made up for since, and how many exams they were on.
        public internal(set) var examMistakes = 0
        public internal(set) var exams = 0
        /// Why, without repeats, in the order of `MistakeReason`.
        public internal(set) var examReasons: [MistakeReason] = []
        /// The latest exam with one. Only a lesson after its day makes up for it.
        public internal(set) var lastExam: LocalDay?
        public internal(set) var rewatch: Rewatch?
        /// When each lesson on it was logged, oldest first.
        public internal(set) var lessons: [StudyMoment] = []
        /// There would be a `rewatch` if the student had not dismissed it.
        public internal(set) var isRewatchDismissed = false
        /// A question not yet settled, or a typed card in the reviews. Without one there is nothing to check the topic on.
        public internal(set) var hasMore = true

        /// Questions and cards together.
        public var answers: Tally { Tally(correct: questions.correct + cards.correct, total: questions.total + cards.total) }
        /// The share right that decides the label. Cards cannot raise it above that of enough questions, or of three all missed.
        public var share: Double? {
            let isCapped = questions.total >= TopicStrengths.minimumAnswers || questions.total >= 3 && questions.correct == 0
            return answers.accuracy.map { isCapped ? min($0, questions.accuracy ?? $0) : $0 }
        }
        var isWeak: Bool { share.map { $0 < 0.6 } ?? false }
        public var isMostlyRight: Bool { share.map { $0 >= 0.8 } ?? false }

        public var strength: TopicStrength {
            if answers.total < TopicStrengths.minimumAnswers { return .notEnough }
            if isWeak { return .needsWork }
            guard isMostlyRight else { return .gettingThere }
            return rightDays >= 2 ? .strong : hasMore ? .gettingThere : .rightSoFar
        }

        public var needsAttention: Bool { strength == .needsWork || rewatch != nil || isRewatchDismissed || examMistakes > 0 }
    }

    /// In syllabus order.
    public let standings: [Standing]
    /// Study session questions in every topic, by the latest answer without help to each.
    public let sessionQuestions: Tally

    /// Topics to work on. "Needs work" comes first, then more practice exams with a mistake, then a lower share right, then syllabus order.
    public var toWorkOn: [Standing] {
        func rank(_ item: (offset: Int, element: Standing)) -> (Int, Int, Int, Double, Int) {
            let standing = item.element
            return (standing.strength == .needsWork ? 0 : 1, -standing.exams, -standing.examMistakes, standing.share ?? 1, item.offset)
        }
        return standings.enumerated().filter(\.element.needsAttention).sorted { rank($0) < rank($1) }.map(\.element)
    }

    /// Topics that need work, by the share right, lowest first. Then as in `toWorkOn`. The order in which to work on gaps.
    public var weakest: [Standing] {
        toWorkOn.filter { $0.strength == .needsWork }.enumerated().sorted { ($0.element.share ?? 1, $0.offset) < ($1.element.share ?? 1, $1.offset) }.map(\.element)
    }

    /// Broad topics whose new cards come first: those labeled "Needs work", and those with an exam mistake not made up for, in
    /// the order of `toWorkOn`. A topic without enough answers is not one of them unless an exam showed a gap.
    public var needingCards: [String] { toWorkOn.filter { $0.strength == .needsWork || $0.examMistakes > 0 }.map(\.id) }

    /// `curriculum` names the topics lessons were logged under. `cards` is `nil` when their answers cannot be read.
    /// `dismissed` is the day the student last dismissed a broad topic's rewatch suggestion. An answer on the day its item was
    /// `discussed` doesn't count, because she had just seen it. With `today`, only what was recorded on earlier days counts, so
    /// the result stays the same all day.
    public init(
        syllabus: Syllabus, curriculum: Curriculum, history: StudyHistory, bank: QuestionBank, cards: CardSchedule?, mistakes: MistakeLog,
        dismissed: [String: LocalDay] = [:], discussed: Discussions = Discussions(), before today: StudyMoment? = nil
    ) {
        func isIncluded(_ moment: StudyMoment) -> Bool { today.map { $0.days(since: moment) >= 1 } ?? true }
        let lessonTopics = LessonTopics(syllabus), broad = lessonTopics.broad
        var records: [String: Record] = [:]
        func note(_ topicID: String, _ change: (inout Record) -> Void) {
            guard let id = broad[topicID] else { return }
            change(&records[id, default: Record()])
        }

        let studied = Dictionary(curriculum.topics.map { ($0.id, $0) }) { first, _ in first }

        var last: [Item: StudyMoment] = [:]
        /// The first time an item comes up on a day. After that its answer has been seen. A card must also have rested for hours,
        /// so a retry just past midnight does not count. A question answered right never comes back, so its first answer must count.
        func isFresh(_ item: Item, _ moment: StudyMoment) -> Bool {
            defer { last[item] = moment }
            return last[item].map { item.isCard ? Self.isLaterDay(moment, than: $0) : moment.days(since: $0) >= 1 } ?? true
                && !discussed.holds(item.id, isCard: item.isCard, at: moment)
        }

        for entry in history.entries where isIncluded(entry.observation.occurred) {
            let observation = entry.observation
            switch observation.body {
            case .exposure:
                guard let id = lessonTopics.broadTopic(of: studied[observation.topicID] ?? Topic(id: observation.topicID)) else { continue }
                note(id) { $0.lessons.append(observation) }
            case .drawingSelfGrade(let itemID, let grade): note(observation.topicID) { $0.rated[itemID] = grade == .matched }
            case .retraction: break
            case .attempt(let attempt):
                let item = attempt.cardID.map(Item.structureCard) ?? .lessonStep(attempt.itemID)
                var counts = attempt.countsTowardStrength && (entry.evidence == .independentAnswer || entry.evidence == .delayedIndependentAnswer)
                if item.isCard, attempt.response != .skipped {
                    // Showing the answer is not recalling it.
                    counts = isFresh(item, observation.occurred) && entry.evidence != .assistedPractice
                } else if counts {
                    counts = !discussed.holds(item.id, isCard: false, at: observation.occurred)
                }
                note(observation.topicID) {
                    $0.isPracticed = true
                    guard counts else { return }
                    $0.given.append(Answer(
                        item: item, isRight: attempt.response.isIndependentSuccess, moment: observation.occurred, day: observation.occurred))
                }
            }
        }

        let started = Dictionary(bank.record.sessions.map { ($0.id, $0.started) }) { first, _ in first }
            .merging(bank.record.passageSessions) { first, _ in first }
        for use in bank.record.uses {
            guard use.isSpent, isIncluded(use.used), let question = bank.question(use.questionID) else { continue }
            let item = Item.question(question.id), isFresh = isFresh(item, use.used)
            // One sitting is one day, unless it was picked up again on a later one.
            let day = started[use.sessionID].map { Self.isLaterDay(use.used, than: $0) ? use.used : $0 } ?? use.used
            note(question.topicID) {
                $0.isPracticed = true
                guard isFresh, !use.wasHinted, let optionID = use.optionID else { return }
                $0.given.append(Answer(item: item, isRight: optionID == question.content.keyID, moment: use.used, day: day))
            }
        }

        for review in cards?.record.reviews ?? [] {
            guard isIncluded(review.moment), let cards, let card = cards.card(review.cardID), !cards.has(.flagged, card.id) else { continue }
            let isScheduled = cards.isScheduled(card)
            let item = Item.factCard(card.id), isFresh = isFresh(item, review.moment)
            /// A shown answer was not recalled.
            var isRight: Bool? {
                switch review.response { case .typed(_, let isRight): isRight; case .shown: false; case .rated, .claimed: nil }
            }
            note(card.topicID) {
                $0.isPracticed = true
                if isFresh, let isRight { $0.given.append(Answer(item: item, isRight: isRight, moment: review.moment, day: review.moment, isScheduled: isScheduled)) }
                switch review.response {
                case .typed, .shown: $0.rated[card.id] = nil
                case .rated(let grade): $0.rated[card.id] = grade == .matched
                case .claimed: $0.rated[card.id] = true
                }
            }
        }

        for mistake in mistakes.loggedTopics where mistake.reason.suggestsTopicGap && isIncluded(mistake.logged) { note(mistake.topicID) { $0.examMistakes.append(mistake) } }

        // Every structure card keeps coming back.
        let typedCards = cards?.scheduled.filter(\.isTyped).map(\.topicID) ?? []
        let open = Set(bank.unsettledTopics.union(typedCards).union([AminoAcidDeck.topicID, FunctionalGroupDeck.topicID]).compactMap { broad[$0] })
        standings = syllabus.topics.filter { $0.parentID == nil }.map { topic in
            var standing = Standing(topic: topic)
            standing.hasMore = open.contains(topic.id)
            records[topic.id]?.fill(&standing, dismissed: dismissed[topic.id])
            return standing
        }
        sessionQuestions = records.values.reduce(into: Tally()) { tally, record in
            for answer in record.latest { if case .question = answer.item { tally.total += 1; tally.correct += answer.isRight ? 1 : 0 } }
        }
    }

    private struct Answer {
        let item: Item
        let isRight: Bool
        let moment: StudyMoment
        /// What decides its day. In a session that is the start, until a later day.
        let day: StudyMoment
        /// `false` for a card that is no longer in the reviews. It can still have made up for an exam mistake.
        var isScheduled = true

        /// An exam has no time, so its day lasts until six the next morning.
        func isAfter(_ exam: LocalDay) -> Bool {
            guard let zone = TimeZone(identifier: day.timeZoneID) else { return day.localDay > exam }
            return LocalDay(containing: day.instant - Double(TopicStrengths.hoursBetweenDays) * 3600, in: zone) > exam
        }
    }

    private struct Record {
        var isPracticed = false
        /// Only those that count, in the order given within each source.
        var given: [Answer] = []
        /// Those that count now.
        var answers: [Answer] { given.filter(\.isScheduled) }
        var lessons: [StudyObservation] = []
        var rated: [String: Bool] = [:]
        var examMistakes: [MistakeLog.LoggedTopic] = []

        /// The latest answer to each question and card, oldest first.
        var latest: [Answer] {
            Dictionary(answers.enumerated().map { ($1.item, (index: $0, answer: $1)) }) { $1 }.values
                .sorted { ($0.answer.moment.millisecondsSince1970, $0.index) < ($1.answer.moment.millisecondsSince1970, $1.index) }
                .map(\.answer)
        }

        func fill(_ standing: inout Standing, dismissed: LocalDay?) {
            let latest = latest
            let counted = [false, true].map { isCard in latest.filter { $0.item.isCard == isCard }.suffix(TopicStrengths.latest) }
            func tally(_ answers: some Collection<Answer>) -> Tally { Tally(correct: answers.count { $0.isRight }, total: answers.count) }
            (standing.questions, standing.cards) = (tally(counted[0]), tally(counted[1]))
            standing.isCovered = isPracticed || !lessons.isEmpty || !rated.isEmpty
            standing.lastAnswered = latest.last?.moment
            standing.lessons = lessons.map(\.occurred).sorted { $0.millisecondsSince1970 < $1.millisecondsSince1970 }
            let right = Set(counted.joined().filter(\.isRight).map(\.item)), missed = Set(counted.joined().map(\.item)).subtracting(right)
            standing.missed = latest.map(\.item).filter(missed.contains)
            standing.rightDays = days(answers.filter { $0.isRight && right.contains($0.item) }).count
            standing.rated = Tally(correct: rated.values.count { $0 }, total: rated.count)
            let open = examMistakes.filter { !isMadeUp($0.examDay) }
            (standing.examMistakes, standing.exams) = (open.count, Set(open.map(\.examID)).count)
            standing.examReasons = MistakeReason.allCases.filter { reason in open.contains { $0.reason == reason } }
            standing.lastExam = open.map(\.examDay).max()
            if standing.answers.total == 0 || standing.isWeak { (standing.rewatch, standing.isRewatchDismissed) = rewatch(latest, open, dismissed) }
        }

        /// By a lesson after the exam's day, right answers on two days after it, or enough answers since that were mostly right.
        private func isMadeUp(_ exam: LocalDay) -> Bool {
            if lessons.contains(where: { $0.occurred.localDay > exam }) { return true }
            let since = given.filter { $0.isAfter(exam) }.sorted { $0.moment.millisecondsSince1970 < $1.moment.millisecondsSince1970 }
            if days(since.filter(\.isRight)).count >= 2 { return true }
            // Checked after each answer, so a later miss does not bring the mistake back.
            var last: [Item: Bool] = [:]
            return since.contains { answer in
                last[answer.item] = answer.isRight
                return last.count >= TopicStrengths.minimumAnswers && Double(last.values.count { $0 }) / Double(last.count) >= 0.8
            }
        }

        /// Misses count until the same item is answered right, and only from the day after the last lesson. An exam is one day,
        /// however many evenings it took to log.
        private func rewatch(_ latest: [Answer], _ exams: [MistakeLog.LoggedTopic], _ dismissed: LocalDay?) -> (Rewatch?, isDismissed: Bool) {
            let stillMissed = Set(latest.filter { !$0.isRight }.map(\.item)), lesson = lessons.last
            let misses = answers.filter { answer in
                !answer.isRight && stillMissed.contains(answer.item) && lesson.map { answer.day.days(since: $0.occurred) >= 1 } ?? true
            }
            let exams = exams.filter { mistake in lesson.map { mistake.examDay > $0.occurred.localDay } ?? true }
            let examDays = Set(exams.map(\.examDay))
            guard Set(misses.map(\.item)).count + exams.count >= 2 else { return (nil, false) }
            // A miss on the exam's own day, or that night, is no extra day.
            let days = days(misses.filter { miss in !examDays.contains { $0 == miss.day.localDay || miss.day.localDay == $0.adding(days: 1) && !miss.isAfter($0) } })
            guard days.count + examDays.count >= 2 else { return (nil, false) }
            if let dismissed, !misses.contains(where: { $0.isAfter(dismissed) }), !examDays.contains(where: { $0 > dismissed }) { return (nil, true) }
            return (Rewatch(days: days.count + examDays.count, lesson: lesson), false)
        }

        /// Different calendar days, leaving out one that starts within hours of the last.
        private func days(_ answers: [Answer]) -> [LocalDay] {
            var (days, start) = ([LocalDay](), StudyMoment?.none)
            for day in answers.map(\.day).sorted(by: { $0.millisecondsSince1970 < $1.millisecondsSince1970 }) {
                if let start, !TopicStrengths.isLaterDay(day, than: start) { continue }
                days.append(day.localDay)
                start = day
            }
            return days
        }
    }

    static func isLaterDay(_ day: StudyMoment, than start: StudyMoment) -> Bool {
        day.days(since: start) >= 1 && day.millisecondsSince1970 - start.millisecondsSince1970 >= Int64(hoursBetweenDays) * 3_600_000
    }

    /// Which broad syllabus topic a logged lesson counts for.
    public struct LessonTopics: Sendable {
        /// Every topic's broad topic, which is the one directly under a category.
        let broad: [String: String]
        private let byName: [String: String]

        public init(_ syllabus: Syllabus) {
            let parents = Dictionary(uniqueKeysWithValues: syllabus.topics.map { ($0.id, $0.parentID) })
            broad = Dictionary(uniqueKeysWithValues: syllabus.topics.map { topic in
                var id = topic.id
                while let parent = parents[id] ?? nil { id = parent }
                return (topic.id, id)
            })
            // The ID is often the shorter name, such as "enzymes" for "How enzymes work".
            let names = syllabus.topics.map { (Self.plain($0.name), $0.id) }, short = syllabus.topics.map { (Self.plain($0.id.replacing("_", with: " ")), $0.id) }
            byName = Dictionary(names + short) { first, _ in first }
        }

        /// A topic the student made up is matched by its name, or else by one it had before.
        public func broadTopic(of topic: Topic) -> String? {
            broad[topic.id] ?? topic.aliases.lazy.compactMap { byName[Self.plain($0)] }.first.flatMap { broad[$0] }
        }

        private static func plain(_ name: String) -> String {
            SessionScreen.collapsed(name).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
    }
}
