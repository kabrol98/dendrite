import Foundation

/// One small thing to do in "Your week". The raw value is saved with the plan, so never change one.
public enum WeekActivity: Hashable, Sendable, Codable, RawRepresentable {
    /// The guided lesson on a broad topic.
    case lesson(String)
    /// A study session on one.
    case practice(String)
    /// Its cards, or only those of one exercise.
    case recall(String, RecallExercise?)
    /// Work on what she missed on a weak topic, then new questions.
    case gap(String)
    case checkUp

    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch (parts.first, parts.count) {
        case ("lesson", 2): self = .lesson(parts[1])
        case ("practice", 2): self = .practice(parts[1])
        case ("gap", 2): self = .gap(parts[1])
        case ("recall", 2): self = .recall(parts[1], nil)
        case ("recall", 3):
            guard let exercise = RecallExercise(rawValue: parts[2]) else { return nil }
            self = .recall(parts[1], exercise)
        case ("checkup", 1): self = .checkUp
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .lesson(let id): "lesson:\(id)"
        case .practice(let id): "practice:\(id)"
        case .gap(let id): "gap:\(id)"
        case .recall(let id, let exercise): "recall:\(id)" + (exercise.map { ":" + $0.rawValue } ?? "")
        case .checkUp: "checkup"
        }
    }

    public var topicID: String? {
        switch self { case .lesson(let id), .practice(let id), .recall(let id, _), .gap(let id): id; case .checkUp: nil }
    }
}

public struct WeekItem: Codable, Hashable, Identifiable, Sendable {
    public let activity: WeekActivity
    /// The topic's name. Empty for the check-up.
    public let topic: String
    /// Why it was planned, in one line. `WeekReasons` has the words to show, which follow the answers since.
    public let why: String
    /// The practice exam it is a goal for.
    public let goal: String?
    /// Time it adds to the daily review. 0 when its cards are part of that.
    public let seconds: Int
    /// How many different questions or cards make it done.
    public let target: Int
    /// A lesson's last question. Answering it finishes the lesson.
    public let end: String?

    /// An activity is in the plan at most once.
    public var id: String { activity.rawValue }
    public var isInReview: Bool { seconds == 0 }

    public init(activity: WeekActivity, topic: String, why: String, goal: String?, seconds: Int, target: Int, end: String?) {
        (self.activity, self.topic, self.why, self.goal, self.seconds, self.target, self.end) = (activity, topic, why, goal, seconds, target, end)
    }
}

/// Why nothing is planned on a day.
public enum WeekRest: String, Codable, Sendable { case exam, dayAfterExam, mcat, afterMCAT }

public struct WeekDay: Codable, Hashable, Identifiable, Sendable {
    /// `yyyy-MM-dd`
    public let id: String
    public let rest: WeekRest?
    /// The practice exam behind `rest`.
    public let exam: String?
    /// What the daily review and the questions that are due again are expected to take.
    public let reviewSeconds: Int
    public internal(set) var questions: Int
    /// How many passages have to be read again for those questions. `nil` in a plan from before there were any.
    public var passages: Int?
    /// Otherwise they are there only if she has time. Nothing that takes time is planned beside them then.
    public var questionsFit: Bool { fits(questions, passages: passages ?? 0) }
    /// For a number of due questions that changed since the plan was made.
    public func fits(_ questions: Int, passages: Int = 0) -> Bool { reviewSeconds + WeekPlanner.seconds(questions: questions, passages: passages) <= CardSchedule.dailySeconds }
    public internal(set) var items: [WeekItem]
    /// Today only: work on a gap for which there is no room, there if she has time. It isn't counted in `seconds`.
    public internal(set) var extra: WeekItem?
    /// Today only: time for one question on something she mixed up before. `nil` without one, and in a plan from before there were any.
    public internal(set) var note: Int?
    public var day: LocalDay? { LocalDay(id) }
    fileprivate var isSound: Bool {
        // Far above anything real, and small enough to add up.
        let time = 0...86_400, count = 0...100_000
        return time.contains(reviewSeconds) && count.contains(questions) && count.contains(passages ?? 0) && time.contains(note ?? 0) && (rest == nil || note == nil)
            && items.count <= (rest == nil ? WeekPlanner.itemsPerDay : 0) && (rest == nil || extra == nil)
            && (items + [extra].compactMap { $0 }).allSatisfy { time.contains($0.seconds) && (1...1_000).contains($0.target) }
    }
    public var seconds: Int { reviewSeconds + WeekPlanner.seconds(questions: questions, passages: passages ?? 0) + items.reduce(0) { $0 + $1.seconds } + (note ?? 0) }
}

/// The next 7 days, today first.
public struct WeekPlan: Codable, Hashable, Sendable {
    public internal(set) var days: [WeekDay]
    public var items: [WeekItem] { days.flatMap(\.items) }
    /// Whether the numbers can be used. One from a damaged backup can be read and still hold anything, and adding those up could crash.
    public var isSound: Bool {
        guard days.count == WeekPlanner.length, let first = days[0].day, Set(items.map(\.id)).count == items.count else { return false }
        return days.enumerated().allSatisfy { index, day in
            day.id == first.adding(days: index).description && day.isSound && (index == 0 || day.extra == nil && day.note == nil)
        }
    }
    public mutating func removeLater(_ id: String) { for index in days.indices.dropFirst() { days[index].items.removeAll { $0.id == id } } }
    public mutating func remove(_ id: String) {
        for index in days.indices {
            days[index].items.removeAll { $0.id == id }
            if days[index].extra?.id == id { days[index].extra = nil }
        }
    }
}

/// Places what there is to do on the next 7 days. Plain rules, in docs/learning.md in words. `WeekSource` fills it in from the records.
public struct WeekPlanner: Sendable {
    public static let length = 7, itemsPerDay = 2
    /// One topic comes up again after this many days at the earliest, or after one day if it is a goal.
    static let daysBetween = 2
    /// How long something she skipped or swapped stays away. Also how often a check-up is suggested at most.
    static let daysSkipped = 14, daysBetweenCheckUps = 7
    /// A question is a minute, as in study sessions.
    public static let questionSeconds = 60
    /// Reading one of about 280 words again, with its table or chart. Once for all its questions that day.
    public static let passageSeconds = 180
    public static func seconds(questions: Int, passages: Int) -> Int { questions * questionSeconds + passages * passageSeconds }
    /// Work on a gap: the mix-up, the fix and 3 new questions with the tutor. Alone it takes less.
    public static let gapSeconds = 900
    static let practiceSeconds = 300, practiceQuestions = 3, recallCards = 5, mostRecallCards = 10

    /// One thing to do on a topic.
    public struct Stage: Hashable, Sendable {
        public var activity: WeekActivity
        public var seconds = 0
        public var target = 1
        /// A lesson she has not started, which is left out in the last two weeks.
        public var isNew = false
        public var end: String?
        /// For recall: cards on the topic, those met before, and the usual time for one.
        public var cards = 0, met = 0, cardSeconds = 30
        /// How many of them each day's review is expected to hold.
        public var inReview: [Int] = []
        /// How many of its questions or cards are still open in the topic's goal, and how many of those she has met.
        public var goalItems = 0, goalItemsMet = 0
        /// Cards she went over today, which wait until tomorrow.
        public var held = 0
        public init(_ activity: WeekActivity) { self.activity = activity }
    }

    public struct Topic: Hashable, Sendable {
        public var id, name, why: String
        /// The most useful first.
        public var stages: [Stage]
        /// The practice exam it is a goal for, until its day.
        public var goal: (name: String, day: LocalDay)?
        /// Not on the list for any other reason.
        public var isOnlyGoal = false
        /// Here only because a score report points at its area. It takes what the others leave, and at most as many places as they have.
        public var isFromReport = false
        /// Days since she last worked on it, not counting today.
        public var daysAgo: Int?
        public init(id: String, name: String, why: String, stages: [Stage]) { (self.id, self.name, self.why, self.stages) = (id, name, why, stages) }

        public static func == (a: Topic, b: Topic) -> Bool { a.key == b.key }
        public func hash(into hasher: inout Hasher) { hasher.combine(key) }
        private struct Key: Hashable { let text: [String?]; let stages: [Stage]; let day: LocalDay?; let isOnlyGoal, isFromReport: Bool; let daysAgo: Int? }
        private var key: Key { Key(text: [id, name, why, goal?.name], stages: stages, day: goal?.day, isOnlyGoal: isOnlyGoal, isFromReport: isFromReport, daysAgo: daysAgo) }
    }

    public var today: LocalDay
    /// `nil` when it is not set. A day that has passed counts as not set.
    public var mcat: LocalDay?
    public var exams: [(name: String, day: LocalDay)] = []
    /// By importance.
    public var topics: [Topic] = []
    /// Expected seconds of daily review, questions due again, and passages to read again for those, on each day.
    public var reviewSeconds: [Int] = [], questions: [Int] = [], passages: [Int] = []
    /// How many questions a check-up would have, or `nil` when none should be suggested.
    public var checkUp: Int?
    var checkUpWhy = WeekReasons.checkUp()
    /// What she skipped or swapped, and the day.
    public var skipped: [String: String] = [:]
    /// Work on a gap that she started and didn't finish. It comes first today, and no other starts beside it.
    public var open: WeekItem?
    /// A note of the tutor's comes back today, as one question.
    public var hasNote = false

    public init(today: LocalDay) { self.today = today }

    public func isSkipped(_ activity: WeekActivity) -> Bool {
        guard let day = skipped[activity.rawValue].flatMap(LocalDay.init) else { return false }
        // Either way, in case the clock was wrong.
        return abs(today.days(since: day)) < Self.daysAway(activity)
    }
    /// Work on a gap comes back tomorrow: it is the most useful thing there is for a weak topic.
    private static func daysAway(_ activity: WeekActivity) -> Int {
        switch activity { case .gap: 1; case .checkUp: daysBetweenCheckUps; case .lesson, .practice, .recall: daysSkipped }
    }

    // MARK: Days

    private func rest(_ day: LocalDay) -> (WeekRest, String?)? {
        if let mcat, mcat >= today {
            if day == mcat { return (.mcat, nil) }
            if day > mcat { return (.afterMCAT, nil) }
        }
        if let exam = exams.first(where: { $0.day == day }) { return (.exam, exam.name) }
        return exams.first { $0.day.adding(days: 1) == day }.map { (.dayAfterExam, $0.name) }
    }

    /// Days from today on which nothing is planned.
    var resting: Set<Int> { Set((0..<Self.length).filter { rest(today.adding(days: $0)) != nil }) }

    /// The last two weeks, when the daily review has no new cards either.
    private func isFinal(_ day: LocalDay) -> Bool { mcat.map { $0 >= today && $0.days(since: day) <= NewCardPlan.finalDays } ?? false }

    private func emptyDay(_ index: Int) -> WeekDay {
        let day = today.adding(days: index), rest = rest(day)
        func value(_ list: [Int]) -> Int { rest == nil && list.indices.contains(index) ? list[index] : 0 }
        return WeekDay(id: day.description, rest: rest?.0, exam: rest?.1, reviewSeconds: value(reviewSeconds), questions: value(questions), passages: value(passages), items: [])
    }

    // MARK: Choosing

    public func plan() -> WeekPlan {
        var days = (0..<Self.length).map(emptyDay)
        var used = Set<WeekActivity>()
        // Topics worked on lately and those already placed wait for the others.
        var turns = topics.map { $0.daysAgo.map { $0 < Self.length } == true ? 1 : 0 }, last = topics.map { $0.daysAgo.map { -$0 } }
        if let open, days[0].rest == nil {
            if open.seconds <= left(days[0]) { days[0].items.append(open) } else { days[0].extra = open }
            used.insert(open.activity)
            if let topic = topics.firstIndex(where: { $0.id == open.activity.topicID }) { (turns[topic], last[topic]) = (turns[topic] + 1, 0) }
        }
        // One minute, and only where the day has it left.
        if hasNote, days[0].rest == nil, Self.questionSeconds <= left(days[0]) { days[0].note = Self.questionSeconds }
        func place(_ topic: Int, on index: Int, asGoal: Bool) -> Bool {
            guard days[index].items.count < Self.itemsPerDay, let item = item(topics[topic], on: index, in: days[index], except: used, asGoal: asGoal),
                  last[topic].map({ index - $0 >= Self.gap(item) }) ?? true else { return false }
            days[index].items.append(item)
            used.insert(item.activity)
            (turns[topic], last[topic]) = (turns[topic] + 1, index)
            return true
        }
        func order(fromReports: Bool) -> [Int] { topics.indices.filter { topics[$0].isFromReport == fromReports }.sorted { (turns[$0], $0) < (turns[$1], $1) } }
        for index in days.indices where days[index].rest == nil {
            let order = order(fromReports: false)
            for topic in order { _ = place(topic, on: index, asGoal: true) }
            if !used.contains(.checkUp), days[index].items.count < Self.itemsPerDay, let item = checkUpItem(on: index, in: days[index]) {
                days[index].items.append(item)
                used.insert(.checkUp)
            }
            for topic in order { _ = place(topic, on: index, asGoal: false) }
            if index == 0, days[0].extra == nil { days[0].extra = extra(order, in: days[0]) }
        }
        // Only now, so that a report never takes a place from her own answers, mistakes and goals.
        var free = days.reduce(0) { $0 + $1.items.count }
        // Work on a gap that waits for time today comes before these too.
        for index in days.indices where days[index].rest == nil && !(index == 0 && days[0].extra != nil) {
            for topic in order(fromReports: true) where free > 0 { if place(topic, on: index, asGoal: false) { free -= 1 } }
        }
        return WeekPlan(days: days)
    }

    /// Work on a gap for a day without room for it, unless something else that takes time did fit.
    private func extra(_ order: [Int], in day: WeekDay) -> WeekItem? {
        guard open == nil, Self.gapSeconds > left(day), day.items.allSatisfy(\.isInReview) else { return nil }
        return order.lazy.compactMap { index in
            let topic = topics[index]
            return topic.stages.first { $0.activity == .gap(topic.id) && !isSkipped($0.activity) }.map { item($0, topic, $0.seconds, $0.target, on: today) }
        }.first
    }

    private func item(_ stage: Stage, _ topic: Topic, _ seconds: Int, _ target: Int, on day: LocalDay) -> WeekItem {
        WeekItem(activity: stage.activity, topic: topic.name, why: topic.why, goal: advancesGoal(stage, topic, on: day) ? topic.goal?.name : nil, seconds: seconds, target: target, end: stage.end)
    }

    /// Whether an activity brings the topic's goal closer that day, not just the topic.
    private func advancesGoal(_ stage: Stage, _ topic: Topic, on day: LocalDay) -> Bool {
        guard let goal = topic.goal, day < goal.day else { return false }
        return (isFinal(day) ? stage.goalItemsMet : stage.goalItems) > 0
    }
    /// Days since the topic came up before.
    private static func gap(_ item: WeekItem) -> Int { item.goal == nil ? daysBetween : 1 }
    private func left(_ day: WeekDay) -> Int { max(0, CardSchedule.dailySeconds - day.seconds) }

    private func checkUpItem(on index: Int, in day: WeekDay) -> WeekItem? {
        guard let checkUp, !isSkipped(.checkUp), !isFinal(today.adding(days: index)), checkUp * Self.questionSeconds <= left(day) else { return nil }
        return WeekItem(
            activity: .checkUp, topic: "", why: checkUpWhy, goal: nil,
            seconds: checkUp * Self.questionSeconds, target: checkUp, end: nil)
    }

    /// The topic's first stage that fits what is left of the day. `asGoal` leaves out those that don't bring its goal closer.
    private func item(_ topic: Topic, on index: Int, in day: WeekDay, except used: Set<WeekActivity>, asGoal: Bool = false) -> WeekItem? {
        let date = today.adding(days: index)
        let hasLesson = day.items.contains { if case .lesson = $0.activity { true } else { false } }
        // One at a time, and not beside one that is open.
        let hasGap = index == 0 && open != nil || day.items.contains { if case .gap = $0.activity { true } else { false } }
        for stage in topic.stages where !used.contains(stage.activity) && !isSkipped(stage.activity) {
            let isGoal = advancesGoal(stage, topic, on: date)
            guard isGoal || !asGoal && !topic.isOnlyGoal else { continue }
            var (seconds, target) = (stage.seconds, stage.target)
            switch stage.activity {
            case .lesson: if hasLesson || stage.isNew && isFinal(date) { continue }
            case .recall:
                let cards = (isFinal(date) ? stage.met : stage.cards) - (index == 0 ? stage.held : 0), free = min(cards, stage.inReview.indices.contains(index) ? stage.inReview[index] : 0)
                guard cards > 0 else { continue }
                target = min(cards, max(Self.recallCards, min(free, Self.mostRecallCards)))
                seconds = max(0, target - free) * stage.cardSeconds
            case .gap: if hasGap { continue }
            case .practice, .checkUp: break
            }
            guard seconds <= left(day) else { continue }
            return item(stage, topic, seconds, target, on: date)
        }
        return nil
    }

    // MARK: Changing it

    /// Whether a report may put something in this item's place: for one of its own, or while the others stay at least as many.
    private func leavesRoomForReports(_ old: WeekItem, in plan: WeekPlan) -> Bool {
        let fromReports = Set(topics.filter(\.isFromReport).map(\.id))
        func isFromReport(_ item: WeekItem) -> Bool { item.activity.topicID.map(fromReports.contains) ?? false }
        let count = plan.items.count(where: isFromReport)
        return isFromReport(old) || count + 1 <= plan.items.count - count - 1
    }

    /// Puts something else in an item's place, from what isn't in the plan or else from a later day. Nothing else moves. Another
    /// topic goes first, and a topic keeps its distance from its other days as in `plan`. `nil` when nothing fits.
    public func swapping(_ id: String, in plan: WeekPlan) -> WeekPlan? {
        if let day = plan.days.first, day.extra?.id == id {
            let order = topics.indices.filter { .gap(topics[$0].id) != day.extra?.activity }
            guard let new = extra(order, in: day) else { return nil }
            var changed = plan
            changed.remove(id)
            changed.days[0].extra = new
            return changed
        }
        guard let index = plan.days.firstIndex(where: { $0.items.contains { $0.id == id } }), let place = plan.days[index].items.firstIndex(where: { $0.id == id }) else { return nil }
        let old = plan.days[index].items[place], later = Set(plan.days[(index + 1)...].flatMap(\.items).map(\.activity))
        var day = plan.days[index]
        day.items.remove(at: place)
        let taken = Set(day.items.compactMap(\.activity.topicID)), others = Set(plan.items.map(\.activity)).subtracting(later)
        let canUseReports = leavesRoomForReports(old, in: plan)
        let free = topics.filter { !taken.contains($0.id) && (canUseReports || !$0.isFromReport) }
        func keepsDistance(_ item: WeekItem, _ topic: Topic) -> Bool {
            let gap = Self.gap(item)
            guard topic.daysAgo.map({ index + $0 >= gap }) ?? true else { return false }
            return plan.days.enumerated().allSatisfy { other, day in
                day.items.allSatisfy { $0.activity.topicID != topic.id || $0.id == old.id || $0.id == item.id || (other < index ? index - other >= gap : other - index >= Self.gap($0)) }
            }
        }
        func find(_ used: Set<WeekActivity>) -> WeekItem? {
            for isSame in [false, true] {
                for topic in free where (topic.id == old.activity.topicID) == isSame {
                    if let item = item(topic, on: index, in: day, except: used), keepsDistance(item, topic) { return item }
                }
            }
            return nil
        }
        guard let new = find(others.union(later)) ?? find(others) else { return nil }
        var changed = plan
        changed.remove(new.id)
        changed.days[index].items[place] = new
        return changed
    }
}
