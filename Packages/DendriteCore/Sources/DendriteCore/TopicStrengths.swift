import Foundation

/// How a topic is going, from answers given without help. docs/learning.md has the rules in words.
public enum TopicStrength: Hashable, Sendable, CaseIterable {
    case needsWork, gettingThere, strong, notEnough
}

/// Every broad syllabus topic's standing. All of it is derived from the stored records, so hiding a question, undoing,
/// correcting a key, relaunching or restoring needs no special handling.
public struct TopicStrengths: Sendable {
    /// Different questions and cards needed before a topic gets a label.
    public static let minimumAnswers = 5
    /// How many of the latest questions count, and separately how many of the latest cards.
    public static let latest = 10
    /// Studying past midnight is still one day. Answers on two days are at least this far apart.
    static let hoursBetweenDays = 6

    /// Something that can be answered again.
    public enum Item: Hashable, Sendable {
        case question(String), lessonStep(String), factCard(String), aminoAcidCard(String)

        var isCard: Bool {
            switch self {
            case .question, .lessonStep: false
            case .factCard, .aminoAcidCard: true
            }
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
        /// Different days with a right answer.
        public internal(set) var rightDays = 0
        public internal(set) var lastAnswered: StudyMoment?
        /// Counted questions and cards whose latest answer was wrong, the latest last.
        public internal(set) var missed: [Item] = []
        /// The student's own latest ratings: how many were "Got it". Never part of the label.
        public internal(set) var rated = Tally()
        /// Questions missed on practice exams and not made up for since, and how many exams they were on.
        public internal(set) var examMistakes = 0
        public internal(set) var exams = 0
        public internal(set) var rewatch: Rewatch?

        /// Questions and cards together.
        public var answers: Tally { Tally(correct: questions.correct + cards.correct, total: questions.total + cards.total) }
        /// Under 60% right.
        var isWeak: Bool { answers.correct * 5 < answers.total * 3 }
        /// At least 80% right.
        public var isMostlyRight: Bool { answers.total > 0 && answers.correct * 5 >= answers.total * 4 }

        public var strength: TopicStrength {
            if answers.total < TopicStrengths.minimumAnswers { return .notEnough }
            if isWeak { return .needsWork }
            return isMostlyRight && rightDays >= 2 ? .strong : .gettingThere
        }

        public var needsAttention: Bool { strength == .needsWork || rewatch != nil || examMistakes > 0 }
    }

    /// In syllabus order.
    public let standings: [Standing]
    /// Study session questions in every topic, by the latest answer without help to each.
    public let sessionQuestions: Tally

    /// Topics to work on. "Needs work" comes first, then more practice exams with a mistake, then a lower share right, then syllabus order.
    public var toWorkOn: [Standing] {
        func rank(_ item: (offset: Int, element: Standing)) -> (Int, Int, Int, Double, Int) {
            let standing = item.element
            return (standing.strength == .needsWork ? 0 : 1, -standing.exams, -standing.examMistakes, standing.answers.accuracy ?? 1, item.offset)
        }
        return standings.enumerated().filter(\.element.needsAttention).sorted { rank($0) < rank($1) }.map(\.element)
    }

    /// `curriculum` names the topics lessons were logged under. `facts` is `nil` when there are no fact cards.
    public init(
        syllabus: Syllabus, curriculum: Curriculum, history: StudyHistory, bank: QuestionBank, facts: FactSchedule?, mistakes: MistakeLog
    ) {
        let broad = Self.broadTopics(syllabus)
        var records: [String: Record] = [:]
        func note(_ topicID: String, _ change: (inout Record) -> Void) {
            guard let id = broad[topicID] else { return }
            change(&records[id, default: Record()])
        }

        // Lessons are logged under the student's own topics, so a new one is matched by its name. The ID is often
        // the shorter one, such as "enzymes" for "How enzymes work".
        let byName = Dictionary(
            syllabus.topics.map { (Self.plain($0.name), $0.id) } + syllabus.topics.map { (Self.plain($0.id.replacing("_", with: " ")), $0.id) }
        ) { first, _ in first }
        let names = Dictionary(curriculum.topics.map { ($0.id, $0.aliases) }) { first, _ in first }
        func lessonTopic(_ id: String) -> String? {
            broad[id] != nil ? id : names[id]?.lazy.compactMap { byName[Self.plain($0)] }.first
        }

        for entry in history.entries {
            let observation = entry.observation
            switch observation.body {
            case .exposure:
                guard let id = lessonTopic(observation.topicID) else { continue }
                note(id) { $0.lessons.append(observation) }
            case .drawingSelfGrade(let itemID, let grade): note(observation.topicID) { $0.rated[itemID] = grade == .matched }
            case .retraction: break
            case .attempt(let attempt):
                let counts = entry.evidence == .independentAnswer || entry.evidence == .delayedIndependentAnswer
                note(observation.topicID) {
                    $0.isPracticed = true
                    guard counts else { return }
                    $0.answers.append(Answer(
                        item: attempt.cardID.map(Item.aminoAcidCard) ?? .lessonStep(attempt.itemID),
                        isRight: attempt.response.isIndependentSuccess, moment: observation.occurred, day: observation.occurred))
                }
            }
        }

        let started = Dictionary(bank.record.sessions.map { ($0.id, $0.started) }) { first, _ in first }
        var last: [Item: StudyMoment] = [:]
        /// The first time an item comes up on a day. After that its answer has been seen.
        func isFresh(_ item: Item, _ moment: StudyMoment) -> Bool {
            defer { last[item] = moment }
            return last[item].map { moment.days(since: $0) >= 1 } ?? true
        }
        for use in bank.record.uses {
            guard use.isSpent, let question = bank.question(use.questionID) else { continue }
            let item = Item.question(question.id), isFresh = isFresh(item, use.used)
            note(question.topicID) {
                $0.isPracticed = true
                guard isFresh, !use.wasHinted, let optionID = use.optionID else { return }
                $0.answers.append(Answer(
                    item: item, isRight: optionID == question.content.keyID, moment: use.used, day: started[use.sessionID] ?? use.used))
            }
        }

        for review in facts?.record.reviews ?? [] {
            guard let facts, let card = facts.card(review.cardID), !facts.has(.flagged, card.id) else { continue }
            let item = Item.factCard(card.id), isFresh = isFresh(item, review.moment)
            note(card.topicID) {
                $0.isPracticed = true
                switch review.response {
                case .typed(_, let isRight):
                    $0.rated[card.id] = nil
                    if isFresh { $0.answers.append(Answer(item: item, isRight: isRight, moment: review.moment, day: review.moment)) }
                case .rated(let grade): $0.rated[card.id] = grade == .matched
                case .claimed: $0.rated[card.id] = true
                case .shown: $0.rated[card.id] = nil
                }
            }
        }

        for mistake in mistakes.loggedTopics where mistake.reason.suggestsTopicGap { note(mistake.topicID) { $0.examMistakes.append(mistake) } }

        standings = syllabus.topics.filter { $0.parentID == nil }.map { records[$0.id]?.standing(of: $0) ?? Standing(topic: $0) }
        sessionQuestions = records.values.reduce(into: Tally()) { tally, record in
            for answer in record.latest { if case .question = answer.item { tally.total += 1; tally.correct += answer.isRight ? 1 : 0 } }
        }
    }

    private struct Answer {
        let item: Item
        let isRight: Bool
        let moment: StudyMoment
        /// What decides its day. For a session that is its start, so one sitting is never two days.
        let day: StudyMoment
    }

    private struct Record {
        var isPracticed = false
        /// Only those that count, in the order given within each source.
        var answers: [Answer] = []
        var lessons: [StudyObservation] = []
        var rated: [String: Bool] = [:]
        var examMistakes: [MistakeLog.LoggedTopic] = []

        /// The latest answer to each question and card, oldest first.
        var latest: [Answer] {
            Dictionary(answers.enumerated().map { ($1.item, (index: $0, answer: $1)) }) { $1 }.values
                .sorted { ($0.answer.moment.millisecondsSince1970, $0.index) < ($1.answer.moment.millisecondsSince1970, $1.index) }
                .map(\.answer)
        }

        func standing(of topic: Syllabus.Entry) -> Standing {
            var standing = Standing(topic: topic)
            let latest = latest, right = answers.filter(\.isRight)
            let counted = [false, true].map { isCard in latest.filter { $0.item.isCard == isCard }.suffix(TopicStrengths.latest) }
            func tally(_ answers: some Collection<Answer>) -> Tally { Tally(correct: answers.count { $0.isRight }, total: answers.count) }
            (standing.questions, standing.cards) = (tally(counted[0]), tally(counted[1]))
            standing.isCovered = isPracticed || !lessons.isEmpty || !rated.isEmpty
            standing.rightDays = days(right).count
            standing.lastAnswered = latest.last?.moment
            let kept = Set(counted.joined().map(\.item))
            standing.missed = latest.filter { !$0.isRight && kept.contains($0.item) }.map(\.item)
            standing.rated = Tally(correct: rated.values.count { $0 }, total: rated.count)
            // Right answers on two days after the exam make up for its mistakes.
            let open = examMistakes.filter { mistake in days(right.filter { $0.day.localDay > mistake.examDay }).count < 2 }
            (standing.examMistakes, standing.exams) = (open.count, Set(open.map(\.examID)).count)
            if standing.answers.total == 0 || standing.isWeak { standing.rewatch = rewatch(latest, open) }
            return standing
        }

        /// Misses count until the same item is answered right, and only from the day after the last lesson. An exam is one day,
        /// however many evenings it took to log.
        private func rewatch(_ latest: [Answer], _ exams: [MistakeLog.LoggedTopic]) -> Rewatch? {
            let stillMissed = Set(latest.filter { !$0.isRight }.map(\.item)), lesson = lessons.last
            let misses = answers.filter { answer in
                !answer.isRight && stillMissed.contains(answer.item) && lesson.map { answer.day.days(since: $0.occurred) >= 1 } ?? true
            }
            let examDays = exams.map(\.examDay).filter { day in lesson.map { day > $0.occurred.localDay } ?? true }
            let days = Set(days(misses) + examDays).count
            return days >= 2 ? Rewatch(days: days, lesson: lesson) : nil
        }

        /// Different calendar days, leaving out one that starts within hours of the last.
        private func days(_ answers: [Answer]) -> [LocalDay] {
            var (days, start) = ([LocalDay](), StudyMoment?.none)
            for day in answers.map(\.day).sorted(by: { $0.millisecondsSince1970 < $1.millisecondsSince1970 }) {
                if let start {
                    let hours = (day.millisecondsSince1970 - start.millisecondsSince1970) / 3_600_000
                    guard day.days(since: start) >= 1, hours >= TopicStrengths.hoursBetweenDays else { continue }
                }
                days.append(day.localDay)
                start = day
            }
            return days
        }
    }

    /// Every topic's broad topic, which is the one directly under a category.
    private static func broadTopics(_ syllabus: Syllabus) -> [String: String] {
        let parents = Dictionary(uniqueKeysWithValues: syllabus.topics.map { ($0.id, $0.parentID) })
        return Dictionary(uniqueKeysWithValues: syllabus.topics.map { topic in
            var id = topic.id
            while let parent = parents[id] ?? nil { id = parent }
            return (topic.id, id)
        })
    }

    private static func plain(_ name: String) -> String {
        SessionScreen.collapsed(name).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
