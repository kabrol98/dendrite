import Foundation

/// One small thing to do in "Your week". The raw value is saved with the plan, so never change one.
public enum WeekActivity: Hashable, Sendable, Codable, RawRepresentable {
    /// The guided lesson on a broad topic.
    case lesson(String)
    /// A study session on one.
    case practice(String)
    /// Its cards, or only those of one exercise.
    case recall(String, RecallExercise?)
    case checkUp

    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch (parts.first, parts.count) {
        case ("lesson", 2): self = .lesson(parts[1])
        case ("practice", 2): self = .practice(parts[1])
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
        case .recall(let id, let exercise): "recall:\(id)" + (exercise.map { ":" + $0.rawValue } ?? "")
        case .checkUp: "checkup"
        }
    }

    public var topicID: String? {
        switch self { case .lesson(let id), .practice(let id), .recall(let id, _): id; case .checkUp: nil }
    }
}

/// The text is saved with the plan, so it reads the same all day.
public struct WeekItem: Codable, Hashable, Identifiable, Sendable {
    public let activity: WeekActivity
    /// The topic's name. Empty for the check-up.
    public let topic: String
    /// Why it is there, in one line.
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
    public let reviewSeconds, questions: Int
    /// Otherwise they are there only if she has time. Nothing that takes time is planned beside them then.
    public var questionsFit: Bool { fits(questions) }
    /// For a number of due questions that changed since the plan was made.
    public func fits(_ questions: Int) -> Bool { reviewSeconds + questions * WeekPlanner.questionSeconds <= CardSchedule.dailySeconds }
    public internal(set) var items: [WeekItem]
    public var day: LocalDay? { LocalDay(id) }
    public var seconds: Int { reviewSeconds + questions * WeekPlanner.questionSeconds + items.reduce(0) { $0 + $1.seconds } }
}

/// The next 7 days, today first.
public struct WeekPlan: Codable, Hashable, Sendable {
    public internal(set) var days: [WeekDay]
    public var items: [WeekItem] { days.flatMap(\.items) }
    public mutating func remove(_ id: String) { for index in days.indices { days[index].items.removeAll { $0.id == id } } }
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
        /// Days since she last worked on it, not counting today.
        public var daysAgo: Int?
        public init(id: String, name: String, why: String, stages: [Stage]) { (self.id, self.name, self.why, self.stages) = (id, name, why, stages) }

        public static func == (a: Topic, b: Topic) -> Bool { a.key == b.key }
        public func hash(into hasher: inout Hasher) { hasher.combine(key) }
        private struct Key: Hashable { let text: [String?]; let stages: [Stage]; let day: LocalDay?; let isOnlyGoal: Bool; let daysAgo: Int? }
        private var key: Key { Key(text: [id, name, why, goal?.name], stages: stages, day: goal?.day, isOnlyGoal: isOnlyGoal, daysAgo: daysAgo) }
    }

    public var today: LocalDay
    /// `nil` when it is not set. A day that has passed counts as not set.
    public var mcat: LocalDay?
    public var exams: [(name: String, day: LocalDay)] = []
    /// By importance.
    public var topics: [Topic] = []
    /// Expected seconds of daily review, and questions due again, on each day.
    public var reviewSeconds: [Int] = [], questions: [Int] = []
    /// How many questions a check-up would have, or `nil` when none should be suggested.
    public var checkUp: Int?
    /// What she skipped or swapped, and the day.
    public var skipped: [String: String] = [:]

    public init(today: LocalDay) { self.today = today }

    public func isSkipped(_ activity: WeekActivity) -> Bool {
        guard let day = skipped[activity.rawValue].flatMap(LocalDay.init) else { return false }
        // Either way, in case the clock was wrong.
        return abs(today.days(since: day)) < (activity == .checkUp ? Self.daysBetweenCheckUps : Self.daysSkipped)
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

    /// The last two weeks, when the daily review has no new cards either.
    private func isFinal(_ day: LocalDay) -> Bool { mcat.map { $0 >= today && $0.days(since: day) <= NewCardPlan.finalDays } ?? false }

    private func emptyDay(_ index: Int) -> WeekDay {
        let day = today.adding(days: index), rest = rest(day)
        func value(_ list: [Int]) -> Int { rest == nil && list.indices.contains(index) ? list[index] : 0 }
        return WeekDay(id: day.description, rest: rest?.0, exam: rest?.1, reviewSeconds: value(reviewSeconds), questions: value(questions), items: [])
    }

    // MARK: Choosing

    public func plan() -> WeekPlan {
        var days = (0..<Self.length).map(emptyDay)
        var used = Set<WeekActivity>()
        // Topics worked on lately and those already placed wait for the others.
        var turns = topics.map { $0.daysAgo.map { $0 < Self.length } == true ? 1 : 0 }, last = topics.map { $0.daysAgo.map { -$0 } }
        for index in days.indices where days[index].rest == nil {
            func place(_ topic: Int, asGoal: Bool) {
                guard days[index].items.count < Self.itemsPerDay, let item = item(topics[topic], on: index, in: days[index], except: used, asGoal: asGoal),
                      last[topic].map({ index - $0 >= Self.gap(item) }) ?? true else { return }
                days[index].items.append(item)
                used.insert(item.activity)
                (turns[topic], last[topic]) = (turns[topic] + 1, index)
            }
            let order = topics.indices.sorted { (turns[$0], $0) < (turns[$1], $1) }
            for topic in order { place(topic, asGoal: true) }
            if !used.contains(.checkUp), days[index].items.count < Self.itemsPerDay, let item = checkUpItem(on: index, in: days[index]) {
                days[index].items.append(item)
                used.insert(.checkUp)
            }
            for topic in order { place(topic, asGoal: false) }
        }
        return WeekPlan(days: days)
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
            activity: .checkUp, topic: "", why: "Some topics have too few answers to tell how they’re going.", goal: nil,
            seconds: checkUp * Self.questionSeconds, target: checkUp, end: nil)
    }

    /// The topic's first stage that fits what is left of the day. `asGoal` leaves out those that don't bring its goal closer.
    private func item(_ topic: Topic, on index: Int, in day: WeekDay, except used: Set<WeekActivity>, asGoal: Bool = false) -> WeekItem? {
        let date = today.adding(days: index)
        let hasLesson = day.items.contains { if case .lesson = $0.activity { true } else { false } }
        for stage in topic.stages where !used.contains(stage.activity) && !isSkipped(stage.activity) {
            let isGoal = advancesGoal(stage, topic, on: date)
            guard isGoal || !asGoal && !topic.isOnlyGoal else { continue }
            var (seconds, target) = (stage.seconds, stage.target)
            switch stage.activity {
            case .lesson: if hasLesson || stage.isNew && isFinal(date) { continue }
            case .recall:
                let cards = isFinal(date) ? stage.met : stage.cards, free = min(cards, stage.inReview.indices.contains(index) ? stage.inReview[index] : 0)
                guard cards > 0 else { continue }
                target = min(cards, max(Self.recallCards, min(free, Self.mostRecallCards)))
                seconds = max(0, target - free) * stage.cardSeconds
            case .practice, .checkUp: break
            }
            guard seconds <= left(day) else { continue }
            return WeekItem(activity: stage.activity, topic: topic.name, why: topic.why, goal: isGoal ? topic.goal?.name : nil, seconds: seconds, target: target, end: stage.end)
        }
        return nil
    }

    // MARK: Changing it

    /// Puts something else in an item's place, from what isn't in the plan or else from a later day. Nothing else moves. Another
    /// topic goes first, and a topic keeps its distance from its other days as in `plan`. `nil` when nothing fits.
    public func swapping(_ id: String, in plan: WeekPlan) -> WeekPlan? {
        guard let index = plan.days.firstIndex(where: { $0.items.contains { $0.id == id } }), let place = plan.days[index].items.firstIndex(where: { $0.id == id }) else { return nil }
        let old = plan.days[index].items[place], later = Set(plan.days[(index + 1)...].flatMap(\.items).map(\.activity))
        var day = plan.days[index]
        day.items.remove(at: place)
        let taken = Set(day.items.compactMap(\.activity.topicID)), others = Set(plan.items.map(\.activity)).subtracting(later)
        let free = topics.filter { !taken.contains($0.id) }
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
