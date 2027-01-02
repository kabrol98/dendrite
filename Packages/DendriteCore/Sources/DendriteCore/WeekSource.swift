import Foundation

/// The records that "Your week" is worked out from. Only what was recorded before today decides, so an answer never changes
/// today's plan. Nothing here is sent anywhere.
public struct WeekSource: Sendable {
    public struct Lesson: Sendable {
        let topicID: String, minutes: Int, questionIDs: [String]
        public init(topicID: String, minutes: Int, questionIDs: [String]) { (self.topicID, self.minutes, self.questionIDs) = (topicID, minutes, questionIDs) }
        public init(_ lesson: GuidedLesson) { self.init(topicID: lesson.topicID, minutes: lesson.minutes, questionIDs: lesson.questions.map(\.id)) }
    }
    public struct Exam: Hashable, Sendable {
        public let name: String, day: LocalDay
        public init(name: String, day: LocalDay) { (self.name, self.day) = (name, day) }
    }
    /// An open goal before the next practice exam.
    public struct Goal: Hashable, Sendable {
        let exam: Exam, activity: WeekActivity
        /// The questions or cards that still count towards it.
        let items: Set<String>
        public init(exam: Exam, activity: WeekActivity, items: Set<String>) { (self.exam, self.activity, self.items) = (exam, activity, items) }
    }

    public var now: StudyMoment
    public var mcat: LocalDay?
    public var exams: [Exam] = []
    public var goals: [Goal] = []
    public var lessons: [Lesson] = []
    public var skipped: [String: String] = [:]
    /// Broad topics that work on a gap can start on, and the one that is open.
    public var gaps: Set<String> = []
    public var open: WeekItem?
    /// A note of the tutor's comes back today.
    public var hasNote = false
    public var reports = ExamReports()
    /// How many topics a report can offer, more than a week has places for.
    static let reportTopics = 20
    let syllabus: Syllabus, curriculum: Curriculum, history: StudyHistory, bank: QuestionBank, schedule: CardSchedule, mistakes: MistakeLog
    /// Today's review, as shown.
    let offer: CardSchedule.Offer, order: CardOrder
    /// What `bank` and `schedule` were made with.
    let discussed: Discussions

    public init(
        now: StudyMoment, syllabus: Syllabus, curriculum: Curriculum, history: StudyHistory, bank: QuestionBank, schedule: CardSchedule,
        mistakes: MistakeLog, offer: CardSchedule.Offer, order: CardOrder, discussed: Discussions
    ) {
        (self.now, self.syllabus, self.curriculum, self.history, self.bank) = (now, syllabus, curriculum, history, bank)
        (self.schedule, self.mistakes, self.offer, self.order, self.discussed) = (schedule, mistakes, offer, order, discussed)
    }

    public func planner() -> WeekPlanner {
        var planner = WeekPlanner(today: now.localDay)
        (planner.mcat, planner.exams) = (mcat, exams.map { ($0.name, $0.day) })
        // She is told to rest then, so what is due waits for the next other day.
        let resting = planner.resting
        let strengths = TopicStrengths(syllabus: syllabus, curriculum: curriculum, history: history, bank: bank, cards: schedule, mistakes: mistakes, discussed: discussed, before: now)
        let lessonTopics = TopicStrengths.LessonTopics(syllabus), broad = lessonTopics.broad
        let standings = Dictionary(uniqueKeysWithValues: strengths.standings.map { ($0.id, $0) })
        let reviewDays = schedule.reviewDays(offer, at: now, order: order, resting: resting), reviews = bank.reviews(at: now), unused = bank.unused
        // A missed passage question is planned only with the questions due again, where its passage has its time.
        let left = Dictionary(grouping: unused + reviews.filter { $0.isDue && $0.question.passageID == nil }.map(\.question), by: \.topicID).mapValues(\.count)
        var inReview = Array(repeating: Set<String>(), count: WeekPlanner.length)
        inReview[0] = Set(offer.due + offer.new)
        for (id, day) in reviewDays where (1..<WeekPlanner.length).contains(day) { inReview[day].insert(id) }
        let attempted = Set(history.entries.compactMap { entry -> String? in if case .attempt(let attempt) = entry.observation.body { attempt.itemID } else { nil } })
        let daysAgo = daysAgo(broad)

        func stages(_ id: String, teaches: Bool, goal: Goal?) -> [WeekPlanner.Stage] {
            var stages: [WeekPlanner.Stage] = []
            if teaches, let lesson = lessons.first(where: { $0.topicID == id }), let end = lesson.questionIDs.last, !attempted.contains(end) {
                var stage = WeekPlanner.Stage(.lesson(id))
                (stage.seconds, stage.end, stage.isNew) = (lesson.minutes * 60, end, attempted.isDisjoint(with: lesson.questionIDs))
                stages.append(stage)
            }
            // For each question a session has, what it does for the goal.
            let goalQuestions = goal.map { goal in goal.activity == .practice(id) ? unused.count { $0.topicID == id && goal.items.contains($0.id) } : 0 } ?? 0
            if gaps.contains(id), standings[id]?.strength == .needsWork {
                var stage = WeekPlanner.Stage(.gap(id))
                (stage.seconds, stage.goalItems, stage.goalItemsMet) = (WeekPlanner.gapSeconds, goalQuestions, goalQuestions)
                stages.append(stage)
            }
            if let count = left[id] {
                var stage = WeekPlanner.Stage(.practice(id))
                (stage.seconds, stage.target) = (WeekPlanner.practiceSeconds, min(count, WeekPlanner.practiceQuestions))
                (stage.goalItems, stage.goalItemsMet) = (goalQuestions, goalQuestions)
                stages.append(stage)
            }
            var exercise: RecallExercise?
            if case .recall(_, let chosen) = goal?.activity { exercise = chosen }
            let cards = schedule.topicCards(id, exercise)
            if !cards.isEmpty {
                var stage = WeekPlanner.Stage(.recall(id, exercise))
                (stage.cards, stage.met) = (cards.count, cards.count { schedule.isSeen($0.id) })
                stage.held = cards.count { schedule.isHeld($0.id, at: now) }
                stage.cardSeconds = cards.reduce(0) { $0 + CardSchedule.seconds($1, isNew: !schedule.isSeen($1.id)) } / cards.count
                stage.inReview = inReview.map { review in cards.count { review.contains($0.id) } }
                if let goal, goal.activity == stage.activity {
                    let open = cards.filter { goal.items.contains($0.id) && !schedule.isHeld($0.id, at: now) }
                    (stage.goalItems, stage.goalItemsMet) = (open.count, open.count { schedule.isSeen($0.id) })
                }
                stages.append(stage)
            }
            // The goal first. The rest keep their order.
            func isForGoal(_ stage: WeekPlanner.Stage) -> Bool { stage.activity == goal?.activity || stage.goalItems > 0 }
            return stages.filter(isForGoal) + stages.filter { !isForGoal($0) }
        }
        func topic(_ id: String, _ why: String, teaches: Bool, goal: Goal?) -> WeekPlanner.Topic? {
            guard let standing = standings[id] else { return nil }
            var topic = WeekPlanner.Topic(id: id, name: standing.topic.name, why: why, stages: stages(id, teaches: teaches, goal: goal))
            topic.goal = goal.map { ($0.exam.name, $0.exam.day) }
            topic.daysAgo = daysAgo[id]
            return topic
        }

        let goalByTopic = Dictionary(goals.compactMap { goal in goal.activity.topicID.map { ($0, goal) } }) { first, _ in first }
        let areas = ReportAreas(reports, on: now.localDay, before: now.localDay)
        let reasons = WeekReasons(mistakes: mistakes, lessonTopics: lessonTopics, now: now)
        let logged = strengths.standings.compactMap { standing in reasons.logged(standing).map { (id: standing.id, moment: $0) } }.sorted { $0.moment.millisecondsSince1970 > $1.moment.millisecondsSince1970 }
        let gapsFirst = strengths.weakest.map(\.id).filter(gaps.contains)
        let weak = gapsFirst + strengths.needingCards.filter { !gapsFirst.contains($0) }
        var topics: [WeekPlanner.Topic] = [], listed = Set<String>()
        for id in weak {
            guard let standing = standings[id], listed.insert(id).inserted else { continue }
            let (why, isGap) = reasons.weak(standing)
            if let topic = topic(id, why, teaches: isGap, goal: goalByTopic[id]) { topics.append(topic) }
        }
        for (id, moment) in logged where standings[id]?.strength == .notEnough && listed.insert(id).inserted {
            if let topic = topic(id, WeekReasons.logged(moment), teaches: false, goal: goalByTopic[id]) { topics.append(topic) }
        }
        for goal in goals {
            guard let id = goal.activity.topicID, listed.insert(id).inserted, var topic = topic(id, WeekReasons.goal(goal.exam.name), teaches: false, goal: goal) else { continue }
            topic.isOnlyGoal = true
            topic.stages = topic.stages.filter { $0.activity == goal.activity }
            topics.append(topic)
        }
        // A report says where to look, not what is missing, so these start with questions and not with a lesson.
        var fromReports = 0
        for (standing, area) in areas.topics(strengths.standings, where: { !listed.contains($0.id) }) where fromReports < Self.reportTopics {
            guard var topic = topic(standing.id, WeekReasons.report(area), teaches: false, goal: nil), !topic.stages.isEmpty else { continue }
            topic.isFromReport = true
            topics.append(topic)
            fromReports += 1
        }

        (planner.topics, planner.skipped) = (topics, skipped)
        (planner.open, planner.hasNote) = (open, hasNote)
        planner.reviewSeconds = schedule.expectedSeconds(offer, reviewDays, at: now, mcat: mcat, practiceExams: exams.map(\.day), days: WeekPlanner.length, resting: resting)
        let due = reviews.byDay(WeekPlanner.length, resting: resting)
        (planner.questions, planner.passages) = (due.map(\.count), due.map(\.passages))
        // One taken today stays in today's plan, as done.
        let isRecent = bank.record.sessions.contains { $0.isCheckUp && ($0.ended == nil || !bank.report(on: $0).items.isEmpty) && (1..<WeekPlanner.daysBetweenCheckUps).contains(now.days(since: $0.started)) }
        let questions = CheckUp.questions(strengths, syllabus, bank, at: now, areas: areas).count
        planner.checkUp = isRecent || questions < CheckUp.minimum ? nil : questions
        planner.checkUpWhy = WeekReasons.checkUp(CheckUp.area(areas, strengths, bank, at: now))
        return planner
    }

    /// When she last worked on each topic in the week before today: a question, a guided lesson, or enough of its cards on one day.
    private func daysAgo(_ broad: [String: String]) -> [String: Int] {
        var found: [String: Int] = [:]
        // A quick check first, since working out a calendar day takes time.
        let start = now.millisecondsSince1970 - Int64(WeekPlanner.length + 2) * 86_400_000
        func days(_ moment: StudyMoment) -> Int? {
            guard moment.millisecondsSince1970 > start else { return nil }
            let days = now.days(since: moment)
            return (1...WeekPlanner.length).contains(days) ? days : nil
        }
        func note(_ topicID: String, _ days: Int) { if let id = broad[topicID] { found[id] = min(found[id] ?? days, days) } }
        for use in bank.record.uses where use.isSpent { if let days = days(use.used), let question = bank.question(use.questionID) { note(question.topicID, days) } }
        for entry in history.entries {
            guard case .attempt(let attempt) = entry.observation.body, GuidedLessons.holds(attempt.itemID), let days = days(entry.observation.occurred) else { continue }
            note(entry.observation.topicID, days)
        }
        var cards: [Int: [String: Set<String>]] = [:]
        for answer in schedule.answers {
            guard let days = days(answer.moment), let card = schedule.card(answer.cardID), let id = broad[card.topicID] else { continue }
            cards[days, default: [:]][id, default: []].insert(card.id)
        }
        for (days, topics) in cards { for (id, cards) in topics where cards.count >= WeekPlanner.recallCards { note(id, days) } }
        return found
    }
}

/// Why an item of the plan is there, by her records as they are now. The plan stays as it was made for the day, but its words must
/// agree with Progress and with the page that the item opens.
public struct WeekReasons: Sendable {
    public struct Reason: Hashable, Sendable {
        public let text: String
        /// False once nothing asks for it any more. Then it is there only if she wants it.
        public let isNeeded: Bool
        public init(text: String, isNeeded: Bool) { (self.text, self.isNeeded) = (text, isNeeded) }
    }

    /// A lesson she logged counts for this long.
    static let recentDays = 14
    /// For a check-up that has nothing to ask.
    public static let nothingToCheck = "Every topic with new questions has enough answers, so there is nothing to check."
    /// - Parameter area: one from a report that it asks about.
    static func checkUp(_ area: ReportAreas.Area? = nil) -> String {
        "Some topics have too few answers to tell how they’re going." + (area.map { " It includes “\($0.name)”, where you got \($0.result)." } ?? "")
    }
    static func report(_ area: ReportAreas.Area) -> String { "You got \(area.result) in “\(area.name)”, which this is part of." }
    private static let missed = "You missed "

    let mistakes: MistakeLog, lessonTopics: TopicStrengths.LessonTopics, now: StudyMoment
    /// From reports imported before today, like the plan.
    let areas: ReportAreas

    public init(mistakes: MistakeLog, lessonTopics: TopicStrengths.LessonTopics, now: StudyMoment, areas: ReportAreas = ReportAreas()) {
        (self.mistakes, self.lessonTopics, self.now, self.areas) = (mistakes, lessonTopics, now, areas)
    }

    /// `strengths` are those Progress shows, with today's answers. `goal` is the exam of the open goal that the item counts towards.
    /// `canCheck` is whether a check-up has anything to ask, and `checks` an area from a report that it includes. The reasons are tried in the order the planner goes by.
    /// It runs with every screen update, so it never goes through the history.
    public func reason(for item: WeekItem, _ strengths: TopicStrengths, goal: String?, canCheck: Bool, checks: ReportAreas.Area? = nil) -> Reason {
        let more = " It’s still here if you want more practice."
        guard let id = item.activity.topicID else { return Reason(text: canCheck ? Self.checkUp(checks) : Self.nothingToCheck, isNeeded: canCheck) }
        guard let standing = strengths.standings.first(where: { $0.id == id }) else { return Reason(text: item.why, isNeeded: true) }
        if standing.strength == .needsWork || standing.examMistakes > 0 { return Reason(text: weak(standing).why, isNeeded: true) }
        if standing.strength == .notEnough, let lesson = logged(standing) { return Reason(text: Self.logged(lesson), isNeeded: true) }
        if let goal { return Reason(text: Self.goal(goal), isNeeded: true) }
        if standing.strength == .notEnough, let area = areas.area(of: standing.topic.categoryID) { return Reason(text: Self.report(area), isNeeded: true) }
        // Hiding questions can take the label away too, and that is no improvement.
        let answered = standing.lastAnswered.map { now.days(since: $0) <= 0 } ?? false
        if answered, standing.strength != .notEnough, item.why.hasPrefix(Self.missed) { return Reason(text: "You’ve improved on this today." + more, isNeeded: false) }
        let isWorkedOn = answered || standing.lessons.last.map { now.days(since: $0) <= 0 } ?? false
        return Reason(text: (isWorkedOn ? "You’ve worked on this today." : "You don’t have to do this one now.") + more, isNeeded: false)
    }

    static func logged(_ moment: StudyMoment) -> String { "You logged this on \(moment.localDay.spoken). A few questions show what stuck." }
    static func goal(_ exam: String) -> String { "It’s one of your goals before \(exam)." }

    /// Why a weak topic is here, and whether a lesson could help. A reasoning slip on an exam calls for practice instead.
    func weak(_ standing: TopicStrengths.Standing) -> (why: String, isGap: Bool) {
        if standing.strength == .needsWork {
            // The part that decided the label, as in `Standing.share`.
            let (questions, answers) = (standing.questions, standing.answers)
            let isCapped = questions.total >= TopicStrengths.minimumAnswers || questions.total >= 3 && questions.correct == 0
            let usesQuestions = standing.cards.total == 0 || isCapped && questions.accuracy ?? 1 <= answers.accuracy ?? 1
            let tally = usesQuestions ? standing.questions : standing.answers
            let noun = usesQuestions ? "questions" : standing.questions.total == 0 ? "cards" : "questions and cards"
            return ("\(Self.missed)\(tally.total - tally.correct) of your last \(tally.total) \(noun) on this.", true)
        }
        let open = mistakes.loggedTopics.filter { $0.reason.suggestsTopicGap && lessonTopics.broad[$0.topicID] == standing.id && $0.examDay == standing.lastExam }
        let isGap = open.contains { $0.reason == .didNotKnow }, exam = mistakes.exams.first { $0.id == open.last?.examID }?.name ?? "your practice exam"
        return (isGap ? "You didn’t know this on \(exam)." : "You had a reasoning slip on this in \(exam).", isGap)
    }

    /// The latest lesson logged on a topic lately, before today.
    func logged(_ standing: TopicStrengths.Standing) -> StudyMoment? { standing.lessons.last { (1...Self.recentDays).contains(now.days(since: $0)) } }
}

extension CardSchedule {
    /// What the daily review should take on each of the next days, counting new cards and when those come back. Rough, like
    /// every time in the app, and never above the daily limit except today.
    func expectedSeconds(_ offer: Offer, _ reviewDays: [String: Int], at now: StudyMoment, mcat: LocalDay?, practiceExams: [LocalDay], days: Int, resting: Set<Int> = []) -> [Int] {
        var load = Array(repeating: 0, count: days)
        load[0] = offer.spent + offer.seconds
        for (id, day) in reviewDays where (1..<days).contains(day) { load[day] += Self.seconds(card(id), isNew: false) }
        let unmet = scheduled.filter { $0.isCore && !isSeen($0.id) }
        func average(_ isNew: Bool) -> Int { unmet.isEmpty ? 40 : max(1, unmet.reduce(0) { $0 + Self.seconds($1, isNew: isNew) } / unmet.count) }
        let (new, review) = (average(true), average(false))
        var (left, introduced, waiting) = (offer.later, [resting.contains(0) ? 0 : offer.new.count], 0)
        for day in 1..<max(1, days) {
            // A card that goes well comes back after 1 day, and then after 3 more.
            waiting += introduced[day - 1] + (day >= 4 ? introduced[day - 4] : 0)
            if resting.contains(day) { introduced.append(0); continue }
            load[day] += waiting * review
            waiting = 0
            let limit = NewCardPlan(unseen: left, today: now.localDay.adding(days: day), mcat: mcat, practiceExams: practiceExams).limit
            let count = max(0, min(limit, (Self.dailySeconds - load[day]) / new))
            load[day] = min(Self.dailySeconds, load[day] + count * new)
            left -= count
            introduced.append(count)
        }
        return load
    }

    /// The cards for a short recall session on one topic: due ones, then new ones, then those seen longest ago. One she went
    /// over today waits until tomorrow.
    /// - Parameters:
    ///   - onlyMet: nothing new, as in the last two weeks.
    ///   - goal: cards that a goal still needs, which go before all others.
    public func weekCards(
        topicID: String, _ exercise: RecallExercise?, count: Int, at now: StudyMoment, order: CardOrder?, onlyMet: Bool, goal: Set<String> = []
    ) -> [RecallCard] {
        let all = session(topicID: topicID, exercise, length: .max, at: now, order: order)
        guard onlyMet || !goal.isEmpty || all.contains(where: { isHeld($0.id, at: now) }) else { return session(topicID: topicID, exercise, length: count, at: now, order: order) }
        let cards = all.filter { (!onlyMet || isSeen($0.id)) && !isHeld($0.id, at: now) }
        return Self.apart(Array((cards.filter { goal.contains($0.id) } + cards.filter { !goal.contains($0.id) }).prefix(count)))
    }
}

extension WeekPlan {
    /// The days after today as they look now. What is planned stays, but the questions due again count today's answers.
    public func laterDays(asking reviews: [QuestionBank.Review]) -> [WeekDay] {
        let due = reviews.byDay(days.count, resting: Set(days.indices.filter { days[$0].rest != nil }))
        return zip(days, due).dropFirst().map { day, due in
            var day = day
            (day.questions, day.passages) = (due.count, due.passages)
            return day
        }
    }
}

extension [QuestionBank.Review] {
    /// On the day each comes back, or the first one after it that isn't kept free.
    func byDay(_ length: Int, resting: Set<Int>) -> [[QuestionBank.Review]] {
        let days = Dictionary(grouping: self) { review in (review.daysAway...).first { !resting.contains($0) }! }
        return (0..<length).map { days[$0] ?? [] }
    }
    /// How many passages these need, each read once.
    public var passages: Int { Set(compactMap(\.question.passageID)).count }
}

/// What she has done today, by which items of the week become done. There is no separate tick.
public struct WeekWork: Sendable {
    private var questions: [String: Set<String>] = [:]
    private var cards = Set<String>(), items = Set<String>()
    /// Answered today in the check-up that got furthest.
    private var checkUp = 0
    private var hasFinishedCheckUp = false
    private let gaps: Set<String>

    /// - Parameter gaps: topics whose work on a gap was finished today.
    public init(history: StudyHistory, bank: QuestionBank, schedule: CardSchedule?, gaps: Set<String> = [], at now: StudyMoment) {
        self.gaps = gaps
        let start = now.millisecondsSince1970 - 2 * 86_400_000
        func isToday(_ moment: StudyMoment) -> Bool { moment.millisecondsSince1970 > start && now.days(since: moment) <= 0 }
        // A hidden or withdrawn question is not a result anywhere else either.
        for use in bank.record.uses where use.optionID != nil && isToday(use.used) {
            if let question = bank.question(use.questionID) { questions[question.topicID, default: []].insert(question.id) }
        }
        for session in bank.record.sessions where session.isCheckUp && session.ended.map(isToday) ?? true {
            let answered = bank.report(on: session).items.count { isToday($0.answered) }
            checkUp = max(checkUp, answered)
            if session.ended != nil, answered > 0 { hasFinishedCheckUp = true }
        }
        for entry in history.entries { if case .attempt(let attempt) = entry.observation.body, isToday(entry.observation.occurred) { items.insert(attempt.itemID) } }
        for answer in schedule?.answers ?? [] where isToday(answer.moment) { cards.insert(answer.cardID) }
    }

    /// Different questions or cards answered today, up to the item's target.
    public func done(_ item: WeekItem, _ schedule: CardSchedule?) -> Int {
        let count = switch item.activity {
        case .lesson: item.end.map(items.contains) == true ? item.target : 0
        case .practice(let id): questions[id]?.count ?? 0
        case .recall(let id, let exercise): (schedule?.topicCards(id, exercise) ?? []).count { cards.contains($0.id) }
        case .gap(let id): gaps.contains(id) ? item.target : 0
        case .checkUp: hasFinishedCheckUp ? item.target : checkUp
        }
        return min(count, item.target)
    }

    public func isDone(_ item: WeekItem, _ schedule: CardSchedule?) -> Bool { done(item, schedule) >= item.target }
}

private extension LocalDay {
    /// For example "January 2".
    var spoken: String {
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let parts = description.split(separator: "-").compactMap { Int($0) }
        return "\(months[parts[1] - 1]) \(parts[2])"
    }
}
