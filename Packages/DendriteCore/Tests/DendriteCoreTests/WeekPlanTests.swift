import Foundation
import Testing
@testable import DendriteCore

private let today = LocalDay("2030-04-10")!

private func topic(_ id: String, daysAgo: Int? = nil, goal: (String, Int)? = nil, lesson: Bool = true, isStarted: Bool = false, inReview: [Int] = [], cards: Int = 12, met: Int = 6, gap: Bool = false) -> WeekPlanner.Topic {
    var teach = WeekPlanner.Stage(.lesson(id)), ask = WeekPlanner.Stage(.practice(id)), recall = WeekPlanner.Stage(.recall(id, nil))
    (teach.seconds, teach.end, teach.isNew) = (480, "lesson.\(id).end", !isStarted)
    (ask.seconds, ask.target) = (300, 3)
    var work = WeekPlanner.Stage(.gap(id))
    work.seconds = WeekPlanner.gapSeconds
    if goal != nil { (ask.goalItems, ask.goalItemsMet, work.goalItems, work.goalItemsMet) = (3, 3, 3, 3) }
    (recall.cards, recall.met, recall.inReview, recall.cardSeconds) = (cards, met, inReview, 30)
    var topic = WeekPlanner.Topic(id: id, name: id.capitalized, why: "Why \(id).", stages: (lesson ? [teach] : []) + (gap ? [work] : []) + [ask, recall])
    topic.goal = goal.map { ($0.0, today.adding(days: $0.1)) }
    topic.daysAgo = daysAgo
    return topic
}

private func planner(_ topics: [WeekPlanner.Topic], review: Int = 600, mcat: Int? = 60, exams: [Int] = []) -> WeekPlanner {
    var planner = WeekPlanner(today: today)
    planner.topics = topics
    planner.reviewSeconds = Array(repeating: review, count: 7)
    planner.questions = Array(repeating: 0, count: 7)
    planner.mcat = mcat.map { today.adding(days: $0) }
    planner.exams = exams.map { ("Trial \($0)", today.adding(days: $0)) }
    return planner
}

private func ids(_ plan: WeekPlan) -> [[String]] { plan.days.map { $0.items.map(\.id) } }

@Suite struct WeekPlannerTests {
    /// What holds for every plan, whatever is in it.
    private func check(_ plan: WeekPlan, _ planner: WeekPlanner, _ note: Comment = "") {
        for topic in planner.topics {
            var last = topic.daysAgo.map { -$0 }
            for (index, day) in plan.days.enumerated() {
                guard let item = day.items.first(where: { $0.activity.topicID == topic.id }) else { continue }
                #expect(last.map { index - $0 >= (item.goal == nil ? 2 : 1) } ?? true, note)
                #expect(item.goal == nil || [.practice(topic.id), .gap(topic.id)].contains(item.activity), note)
                last = index
            }
        }
        #expect(plan.days.map(\.id) == (0..<7).map { planner.today.adding(days: $0).description }, note)
        #expect(Set(plan.items.map(\.id)).count == plan.items.count, note)
        for (index, day) in plan.days.enumerated() {
            let date = planner.today.adding(days: index), added = day.items.reduce(0) { $0 + $1.seconds }
            let gaps = day.items.count { if case .gap = $0.activity { true } else { false } }
            #expect(gaps <= 1 && (day.extra == nil || index == 0 && gaps == 0 && day.rest == nil && day.seconds + day.extra!.seconds > 1_800), note)
            #expect(day.extra.map { !planner.isSkipped($0.activity) } ?? true, note)
            #expect(day.items.count <= 2 && (added == 0 || day.seconds <= 1_800), note)
            #expect(Set(day.items.compactMap(\.activity.topicID)).count == day.items.count { $0.activity.topicID != nil }, note)
            #expect(day.items.allSatisfy { !planner.isSkipped($0.activity) && !$0.why.isEmpty && $0.target > 0 }, note)
            let isRest = planner.exams.contains { (0...1).contains(date.days(since: $0.day)) } || planner.mcat.map { $0 >= planner.today && date >= $0 } == true
            #expect((day.rest != nil) == isRest && (!isRest || day.items.isEmpty && day.seconds == 0), note)
        }
    }

    /// A note takes one minute of the day's time, never more than there is, and never on a day of rest.
    @Test func aNoteComingBackFitsInTheDay() throws {
        for review in [0, 600, 1_690, 1_740, 1_741, 1_800, 2_400] {
            for exams in [[], [0], [-1]] {
                var planner = planner([topic("a", gap: true), topic("b")], review: review, exams: exams)
                let without = planner.plan()
                planner.hasNote = true
                let plan = planner.plan(), fits = review <= 1_740 && exams.isEmpty
                check(plan, planner)
                #expect(plan.days[0].note == (fits ? 60 : nil) && plan.days.dropFirst().allSatisfy { $0.note == nil } && plan.isSound, "\(review) \(exams)")
                #expect(without.days[0].note == nil && plan.days.allSatisfy { $0.items.count <= 2 })
                if !fits { #expect(plan == without) }
                #expect(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)) == plan)
            }
        }
    }

    @Test func everyPlanKeepsTheLimitsWhateverIsInIt() {
        var random: UInt64 = 7
        func roll(_ count: Int) -> Int {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(random >> 33) % count
        }
        for round in 0..<400 {
            var topics = (0..<roll(12)).map { index in
                topic("t\(index)", daysAgo: roll(3) == 0 ? 1 + roll(6) : nil, goal: roll(5) == 0 ? ("Trial", roll(14)) : nil, lesson: roll(2) == 0, isStarted: roll(3) == 0,
                      inReview: (0..<7).map { _ in roll(9) }, cards: roll(15), met: roll(4), gap: roll(2) == 0)
            }
            // A topic from a report has no label, so there is no gap to work on.
            for index in topics.indices where index % 3 == 1 && round % 2 == 0 {
                (topics[index].goal, topics[index].isFromReport) = (nil, true)
                topics[index].stages.removeAll { $0.seconds == WeekPlanner.gapSeconds }
            }
            var planner = planner(topics, mcat: roll(3) == 0 ? nil : roll(40) - 5, exams: (0..<roll(3)).map { _ in roll(9) - 1 })
            planner.reviewSeconds = (0..<7).map { _ in roll(2_200) }
            planner.questions = (0..<7).map { _ in roll(6) }
            planner.checkUp = roll(2) == 0 ? 10 : nil
            for topic in topics where roll(4) == 0 { planner.skipped["practice:\(topic.id)"] = today.adding(days: -roll(20)).description }
            if roll(5) == 0 { planner.open = WeekItem(activity: .gap("t0"), topic: "T0", why: "Step 1.", goal: nil, seconds: 60 * (1 + roll(15)), target: 1, end: nil) }
            for topic in topics where topic.id != "t0" && roll(6) == 0 { planner.skipped["gap:\(topic.id)"] = today.description }
            let plan = planner.plan(), before = planner.skipped
            check(plan, planner, "round \(round)")
            // At most half comes from reports, and nothing else moves for them.
            let reported = Set(topics.filter(\.isFromReport).map(\.id)), isFromReport = { (item: WeekItem) in item.activity.topicID.map(reported.contains) ?? false }
            #expect(2 * plan.items.count(where: isFromReport) <= plan.items.count, "round \(round)")
            var others = planner
            others.topics.removeAll(where: \.isFromReport)
            #expect(others.plan().days.map(\.items) == plan.days.map { $0.items.filter { !isFromReport($0) } }, "round \(round)")
            #expect(planner.plan() == plan, "the same records always give the same plan")
            if let item = plan.items.first {
                planner.skipped[item.id] = today.description
                if let swapped = planner.swapping(item.id, in: plan) { check(swapped, planner, "swap in round \(round)") }
            }
            if let extra = plan.days[0].extra, planner.open == nil {
                #expect(plan.days[0].items.allSatisfy { $0.isInReview }, "something else did fit in round \(round)")
                planner.skipped = before
                planner.skipped[extra.id] = today.description
                if let swapped = planner.swapping(extra.id, in: plan) { check(swapped, planner, "extra in round \(round)"); #expect(swapped.days[0].extra?.id != extra.id) }
            }
        }
    }

    @Test func noHistoryGivesAnEmptyWeekOrOnlyACheckUp() {
        var planner = planner([])
        #expect(planner.plan().items.isEmpty)
        planner.checkUp = 10
        #expect(ids(planner.plan()) == [["checkup"], [], [], [], [], [], []], "once a week")
        planner.skipped = ["checkup": today.adding(days: -6).description]
        #expect(planner.plan().items.isEmpty)
        planner.skipped = ["checkup": today.adding(days: -7).description]
        #expect(planner.plan().items.count == 1)
    }

    @Test func topicsTakeTurnsAndRestADay() {
        #expect(ids(planner([topic("a")]).plan()) == [["lesson:a"], [], ["practice:a"], [], ["recall:a"], [], []])
        // Two lessons never fall on one day.
        let three = ids(planner([topic("a"), topic("b"), topic("c")]).plan())
        #expect(three[0] == ["lesson:a", "practice:b"] && three[1] == ["lesson:c"])
        // Worked on yesterday, so the others go first.
        #expect(ids(planner([topic("a", daysAgo: 1), topic("b")]).plan())[0] == ["lesson:b"])
        #expect(ids(planner([topic("a", daysAgo: 2), topic("b"), topic("c")]).plan())[0] == ["lesson:b", "practice:c"])
    }

    /// A missed week leaves nothing behind: the plan is only ever made from the records and today.
    @Test func aMissedWeekDoesNotPileUp() {
        var later = planner([topic("a"), topic("b")])
        let before = ids(later.plan())
        later.today = today.adding(days: 9)
        #expect(ids(later.plan()) == before)
    }

    @Test func aFullReviewLeavesRoomOnlyForItsOwnCards() {
        let full = planner([topic("a"), topic("b", inReview: [6, 0, 3])], review: 1_800).plan()
        #expect(ids(full)[0] == ["recall:b"] && full.days[0].items[0].isInReview && full.days[0].items[0].target == 6)
        #expect(full.days[2].items.isEmpty, "only three of five cards are in that review")
        // 24 minutes leaves room for five minutes of questions, but not for a lesson.
        #expect(ids(planner([topic("a")], review: 1_440).plan())[0] == ["practice:a"])
        // Questions due again take a minute each.
        var busy = planner([topic("a")], review: 900)
        busy.questions[0] = 8
        #expect(ids(busy.plan())[0] == ["practice:a"])
    }

    // MARK: Work on a gap

    @Test func workOnAGapTakesItsPlaceAndItsTime() throws {
        // Questions and recall on the same topic come later in the week.
        let week = planner([topic("a", lesson: false, gap: true)], review: 900).plan()
        #expect(ids(week) == [["gap:a"], [], ["practice:a"], [], ["recall:a"], [], []] && week.days[0].seconds == 1_800 && week.days[0].extra == nil)
        // One a day, however much room there is.
        let two = planner([topic("a", lesson: false, gap: true), topic("b", lesson: false, gap: true)], review: 0).plan()
        #expect(ids(two)[0] == ["gap:a", "practice:b"])
        // One minute too many: a shorter thing fits, so nothing is left for later.
        let short = planner([topic("a", lesson: false, gap: true)], review: 960).plan()
        #expect(ids(short)[0] == ["practice:a"] && short.days[0].extra == nil && ids(short)[2].isEmpty == false)
        #expect(planner([topic("a", lesson: false, gap: true)], exams: [0]).plan().days[0].items.isEmpty)
    }

    @Test func withoutRoomItIsThereIfSheHasTime() throws {
        var full = planner([topic("a", gap: true), topic("b", gap: true)], review: 1_790)
        let plan = full.plan()
        #expect(plan.days[0].items.isEmpty && plan.days[0].extra?.id == "gap:a" && plan.days.dropFirst().allSatisfy { $0.extra == nil })
        #expect(plan.days[0].seconds == 1_790 && plan.items.isEmpty)
        // Recall that the review holds anyway doesn't count as something extra.
        #expect(planner([topic("a", inReview: [5], gap: true)], review: 1_790).plan().days[0].extra?.id == "gap:a")
        #expect(planner([topic("a", gap: true)], review: 1_790, exams: [0]).plan().days[0].extra == nil)
        #expect(planner([topic("a", gap: true)], review: 1_790, exams: [-1]).plan().days[0].extra == nil)
        // A swap brings the next topic's, and a skip lasts until tomorrow.
        full.skipped["gap:a"] = today.description
        let swapped = try #require(full.swapping("gap:a", in: plan))
        #expect(swapped.days[0].extra?.id == "gap:b" && full.plan().days[0].extra?.id == "gap:b")
        full.skipped["gap:b"] = today.description
        #expect(full.swapping("gap:b", in: swapped) == nil && full.plan().days[0].extra == nil)
        full.today = today.adding(days: 1)
        #expect(full.plan().days[0].extra?.id == "gap:a")
        // The topic she worked on yesterday waits behind the other.
        #expect(planner([topic("a", daysAgo: 1, gap: true), topic("b", gap: true)], review: 1_790).plan().days[0].extra?.id == "gap:b")
        let data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(WeekPlan.self, from: data) == plan)
    }

    @Test func openWorkComesFirstAndNoOtherStartsBesideIt() {
        var source = planner([topic("b", gap: true), topic("a", gap: true)], review: 900)
        source.open = WeekItem(activity: .gap("a"), topic: "A", why: "Step 2.", goal: nil, seconds: 600, target: 1, end: nil)
        let plan = source.plan()
        #expect(ids(plan)[0] == ["gap:a", "practice:b"] && ids(plan)[1].allSatisfy { !$0.hasSuffix(":a") })
        source.reviewSeconds[0] = 1_500
        let full = source.plan()
        #expect(full.days[0].extra?.id == "gap:a" && full.days[0].items.allSatisfy { $0.id == "practice:b" })
        source.exams = [("Trial", today)]
        #expect(source.plan().days[0].items.isEmpty && source.plan().days[0].extra == nil)
    }

    @Test func workOnAGapCountsTowardAGoalOnlyWithItsQuestions() {
        var goal = topic("g", goal: ("Trial 5", 5), lesson: false, gap: true)
        #expect(planner([goal], exams: [5]).plan().days[0].items.first?.goal == "Trial 5")
        #expect(planner([goal], review: 1_800, exams: [5]).plan().days[0].extra?.goal == "Trial 5")
        (goal.stages[0].goalItems, goal.stages[0].goalItemsMet) = (0, 0)
        #expect(planner([goal], review: 1_800, exams: [5]).plan().days[0].extra?.goal == nil)
        #expect(ids(planner([goal], exams: [5]).plan())[0] == ["practice:g"], "what counts toward it goes first")
    }

    // MARK: Exams

    @Test func nothingIsPlannedOnExamDaysOrTheDayAfter() {
        let topics = (0..<8).map { topic("t\($0)") }
        let tomorrow = planner(topics, exams: [1]).plan()
        #expect(tomorrow.days.map(\.rest) == [nil, .exam, .dayAfterExam, nil, nil, nil, nil] && tomorrow.days[1].exam == "Trial 1" && tomorrow.days[2].exam == "Trial 1")
        #expect(!tomorrow.days[0].items.isEmpty && tomorrow.days[1].items.isEmpty && tomorrow.days[2].items.isEmpty && !tomorrow.days[3].items.isEmpty)
        #expect(planner(topics, exams: [0]).plan().days.map(\.rest).prefix(3) == [.exam, .dayAfterExam, nil])
        #expect(planner(topics, exams: [-1]).plan().days.map(\.rest).prefix(2) == [.dayAfterExam, nil])
        // An exam the day after another is an exam day.
        #expect(planner(topics, exams: [0, 1]).plan().days.map(\.rest).prefix(4) == [.exam, .exam, .dayAfterExam, nil])
    }

    @Test func theLastTwoWeeksHaveNothingNew() {
        let final = planner([topic("a"), topic("b", lesson: true, isStarted: true), topic("c", met: 0)], mcat: 14).plan()
        #expect(!final.items.contains { $0.id == "lesson:a" || $0.id == "recall:c" } && final.items.contains { $0.id == "lesson:b" } && final.items.contains { $0.id == "practice:a" })
        #expect(planner([topic("a")], mcat: 15).plan().days[0].items.map(\.id) == ["lesson:a"])
        var checkUp = planner([], mcat: 14)
        checkUp.checkUp = 10
        #expect(checkUp.plan().items.isEmpty)
    }

    @Test func nothingIsPlannedFromMCATDayOn() {
        let topics = (0..<6).map { topic("t\($0)") }, plan = planner(topics, mcat: 2).plan()
        #expect(plan.days.map(\.rest) == [nil, nil, .mcat, .afterMCAT, .afterMCAT, .afterMCAT, .afterMCAT])
        #expect(planner(topics, mcat: 0).plan().items.isEmpty)
        // One that has passed, or none, changes nothing.
        #expect(planner(topics, mcat: -1).plan() == planner(topics, mcat: nil).plan() && !planner(topics, mcat: nil).plan().items.isEmpty)
    }

    @Test func goalsGoFirstUntilTheExam() {
        var goal = topic("g", goal: ("Trial 3", 3))
        goal.stages.removeFirst()
        let plan = planner([topic("a"), goal], exams: [3]).plan()
        #expect(plan.days[0].items.map(\.id) == ["practice:g", "lesson:a"] && plan.days[0].items.map(\.goal) == ["Trial 3", nil])
        #expect(!plan.days[1].items.contains { $0.id == "recall:g" } && plan.items.allSatisfy { $0.goal == nil || $0.id == "practice:g" }, "recall does nothing for a goal about questions")
        goal.daysAgo = 1
        #expect(ids(planner([topic("a"), goal], exams: [3]).plan())[0].first == "practice:g", "a goal can come up on two days in a row")
        // A topic that is only a goal goes once the exam has come.
        goal.isOnlyGoal = true
        goal.goal = ("Trial 1", today.adding(days: 1))
        #expect(!planner([goal], exams: [1]).plan().days[1...].contains { !$0.items.isEmpty })
    }

    // MARK: Skip and swap

    @Test func aSkippedItemStaysAwayForTwoWeeks() {
        var skipped = planner([topic("a")])
        for (days, isAway) in [(0, true), (13, true), (14, false), (-3, true)] {
            skipped.skipped = ["lesson:a": today.adding(days: -days).description]
            #expect(skipped.plan().items.contains { $0.id == "lesson:a" } != isAway, "\(days)")
        }
        skipped.skipped = ["lesson:a": "not a day"]
        #expect(skipped.plan().items.contains { $0.id == "lesson:a" })
    }

    @Test func aSwapTakesSomethingElseAndMovesNothing() throws {
        var source = planner([topic("a"), topic("b"), topic("c"), topic("d")], review: 600)
        let plan = source.plan(), old = plan.days[0].items[0]
        source.skipped[old.id] = today.description
        let new = try #require(source.swapping(old.id, in: plan))
        #expect(new.days[0].items.count == plan.days[0].items.count && new.days[0].items[0].id != old.id && new.days[0].items.dropFirst() == plan.days[0].items.dropFirst())
        #expect(!new.items.contains { $0.id == old.id })
        // With one topic, what was planned for later comes forward.
        source = planner([topic("a")])
        source.skipped["lesson:a"] = today.description
        let one = planner([topic("a")]).plan()
        #expect(ids(try #require(source.swapping("lesson:a", in: one))) == [["practice:a"], [], [], [], ["recall:a"], [], []])
        #expect(source.swapping("lesson:gone", in: one) == nil)
        // Swapping again and again runs out instead of going round.
        var left: WeekPlan? = one
        for _ in 0..<10 {
            guard let item = left?.days[0].items.first, let plan = left else { break }
            source.skipped[item.id] = today.description
            left = source.swapping(item.id, in: plan)
        }
        #expect(left == nil)
    }

    /// "a" comes up on day 2, so a swap on day 1 or 3 can't bring it in, and neither can one the day after she worked on it.
    @Test func aSwapKeepsTopicsApart() throws {
        let source = planner([topic("a"), topic("b")]), plan = source.plan()
        #expect(ids(plan) == [["lesson:a", "practice:b"], [], ["practice:a", "lesson:b"], [], ["recall:a", "recall:b"], [], []])
        var recent = planner([topic("b"), topic("a", daysAgo: 1)])
        let day = recent.plan()
        #expect(ids(day)[0] == ["lesson:b"])
        recent.skipped = Dictionary(uniqueKeysWithValues: ["lesson:b", "practice:b", "recall:b"].map { ($0, today.description) })
        #expect(recent.swapping("lesson:b", in: day) == nil)
    }

    @Test func questionsThatDoNotFitAreOptional() {
        var busy = planner([topic("a")], review: 1_500)
        busy.questions = [5, 6, 0, 0, 0, 0, 0]
        let days = busy.plan().days
        #expect(days.map(\.questionsFit).prefix(3) == [true, false, true] && days[1].items.allSatisfy(\.isInReview))
    }

    @Test func aPassageToReadAgainTakesItsTime() throws {
        var busy = planner([], review: 1_320)
        busy.questions = [5, 5, 5, 0, 0, 0, 0]
        busy.passages = [0, 1, 2, 0, 0, 0, 0]
        let days = busy.plan().days
        #expect(days.prefix(3).map(\.seconds) == [1_620, 1_800, 1_980] && days.prefix(3).map(\.questionsFit) == [true, true, false])
        #expect(days[0].fits(5, passages: 1) && !days[0].fits(5, passages: 2))
        // A plan saved before there were passages.
        let old = try JSONDecoder().decode(WeekDay.self, from: Data(#"{"id":"2030-04-10","reviewSeconds":600,"questions":2,"items":[]}"#.utf8))
        #expect(old.passages == nil && old.seconds == 720 && old.questionsFit)
    }

    /// A damaged backup can hold any number, and adding those up could crash.
    @Test func aPlanWithImpossibleNumbersIsNotSound() throws {
        var full = planner([topic("a", gap: true), topic("b")], review: 1_790)
        full.questions = [3, 0, 0, 0, 0, 0, 0]
        for plan in [full.plan(), planner([topic("a"), topic("b")], exams: [2]).plan(), planner([]).plan()] { #expect(plan.isSound) }
        typealias JSON = [String: Any]
        func isSound(_ change: (inout [JSON]) -> Void) throws -> Bool {
            let plan = planner([topic("a"), topic("b")]).plan()
            var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? JSON), days = try #require(fields["days"] as? [JSON])
            change(&days)
            fields["days"] = days
            return try JSONDecoder().decode(WeekPlan.self, from: JSONSerialization.data(withJSONObject: fields)).isSound
        }
        func items(_ day: JSON) -> [JSON] { day["items"] as? [JSON] ?? [] }
        #expect(try isSound { _ in })
        for (key, value) in [("questions", Int.max), ("questions", -1), ("reviewSeconds", Int.max), ("reviewSeconds", -1), ("passages", Int.max), ("passages", Int.min)] {
            #expect(try !isSound { $0[3][key] = value }, "\(key) \(value)")
        }
        for (key, value) in [("seconds", Int.max), ("seconds", -1), ("target", 0), ("target", Int.max)] {
            #expect(try !isSound { days in
                var changed = items(days[0])
                changed[0][key] = value
                days[0]["items"] = changed
            }, "\(key) \(value)")
            #expect(try !isSound { days in
                var extra = items(days[0])[0]
                extra[key] = value
                days[0]["extra"] = extra
            }, "\(key) \(value) in the extra one")
        }
        #expect(try !isSound { $0.removeAll() } && !isSound { $0.removeLast() } && !isSound { $0.append($0[6]) } && !isSound { $0.swapAt(1, 2) })
        #expect(try !isSound { $0[0]["id"] = "someday" } && !isSound { $0[6]["id"] = "2030-02-31" })
        #expect(try !isSound { $0[1]["items"] = items($0[0]) }, "the same thing twice")
        #expect(try !isSound { days in
            var third = items(days[0])[0]
            third["activity"] = "practice:c"
            days[0]["items"] = items(days[0]) + [third, third]
        }, "too many on one day")
        #expect(try !isSound { $0[2]["extra"] = items($0[0])[0] }, "only today has an extra one")
        #expect(try !isSound { $0[0]["rest"] = "exam" }, "nothing is planned on a day off")
    }

    @Test func activitiesAndPlansSurviveSaving() throws {
        for activity in [WeekActivity.lesson("a_b"), .practice("a"), .gap("a"), .recall("a", nil), .recall("a", .name), .checkUp] { #expect(WeekActivity(rawValue: activity.rawValue) == activity) }
        #expect(WeekActivity(rawValue: "recall:a:other") == nil && WeekActivity(rawValue: "") == nil)
        let plan = planner([topic("a", goal: ("Trial", 5)), topic("b")], exams: [5]).plan(), data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(WeekPlan.self, from: data) == plan && String(decoding: data, as: UTF8.self).contains(#""activity":"lesson:a""#))
    }
}

/// From records to a plan, on "enzymes" with the narrower "kinetics", and "cells".
@Suite struct WeekSourceTests {
    private typealias Evidence = TopicStrengthTests.Evidence
    private static let lesson = WeekSource.Lesson(topicID: "enzymes", minutes: 8, questionIDs: ["lesson.enzymes.1", "lesson.enzymes.2"])

    private func source(_ evidence: Evidence, at now: StudyMoment, exams: [WeekSource.Exam] = [], mcat: String? = "2027-03-01", discussed: Discussions = Discussions()) throws -> WeekSource {
        var bank = evidence.bank
        bank.questions = evidence.questions
        let cards = (1...30).map { ["id": "t\($0)", "topic": "kinetics", "kind": "typed", "prompt": "P\($0)?", "answer": "yes", "accepted_answers": ["yes"], "explanation": "E", "sources": ["s"], "core": evidence.cardsAreCore] as [String: Any] }
        let file = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "T", "url": "https://example.org/a"]], "cards": cards, "drawings_needed": [],
        ] as [String: Any])
        let library = try CardLibrary(syllabus: syllabusJSON(), cardFiles: [file]), history = StudyHistory(evidence.observations)
        let schedule = CardSchedule(cards: RecallCards(library: library), record: evidence.facts, history: history, discussed: discussed), order = schedule.cards.order
        let day = mcat.flatMap(LocalDay.init)
        var source = WeekSource(
            now: now, syllabus: library.syllabus, curriculum: evidence.curriculum, history: history, bank: QuestionBank(bank, discussed: discussed), schedule: schedule, mistakes: evidence.mistakes,
            offer: schedule.offer(at: now, mcat: day, practiceExams: exams.map(\.day), order: order), order: order, discussed: discussed)
        (source.mcat, source.exams, source.lessons) = (day, exams, [Self.lesson])
        return source
    }
    private func ids(_ range: ClosedRange<Int>) -> [String] { range.map { "q\($0)" } }

    /// She rests on the exam day and the day after, as the page says. What waited since then fills the next morning, so nothing else is promised for it.
    @Test func whatIsLeftOnRestDaysCountsOnTheNextDay() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...20))
        for card in 1...30 { evidence.card("t\(card)", .typed("yes", isRight: true), noon(1, card)) }
        let exam = WeekSource.Exam(name: "Trial", day: noon(3).localDay)
        let actual = try source(evidence, at: noon(5), exams: [exam]).planner().plan().days[0]
        #expect(actual.reviewSeconds == 600 && actual.questions == 20 && actual.items.allSatisfy(\.isInReview))
        for today in 3...4 {
            let plan = try source(evidence, at: noon(today), exams: [exam]).planner().plan(), index = 5 - today
            #expect(plan.days[..<index].allSatisfy { $0.rest != nil && $0.seconds == 0 })
            #expect(plan.days[index] == actual, "as seen \(index) days before")
            #expect(plan.days[(index + 1)...].allSatisfy { $0.questions == 0 }, "each counts once")
        }
        // Due on a day she rests, seen from before the exam.
        evidence.session(noon(2), wrong: ids(21...23))
        let before = try source(evidence, at: noon(2), exams: [exam]).planner()
        #expect(before.questions == [20, 0, 0, 3, 0, 0, 0])
    }

    /// More than a day's worth waits for the days after, and no card is counted twice.
    @Test func cardsLeftOnRestDaysKeepTheDailyLimit() throws {
        var evidence = Evidence()
        for card in 1...30 { evidence.card("t\(card)", .typed("yes", isRight: true), noon(1, card)) }
        let source = try source(evidence, at: noon(3)), all = source.schedule.reviewDays(source.offer, at: noon(3))
        #expect(all.count == 30 && all.values.allSatisfy { $0 == 0 })
        let rested = source.schedule.reviewDays(source.offer, at: noon(3), resting: [0, 1])
        #expect(rested.count == 30 && rested.values.allSatisfy { $0 == 2 })
    }

    @Test func aWeakTopicSaysWhatWasMissed() throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: ids(1...2), wrong: ids(3...5))
        let topics = try source(evidence, at: noon(3)).planner().topics
        #expect(topics.map(\.id) == ["enzymes"] && topics[0].why == "You missed 3 of your last 5 questions on this." && topics[0].daysAgo == 2)
        #expect(topics[0].stages.map(\.activity) == [.lesson("enzymes"), .practice("enzymes"), .recall("enzymes", nil)])
        #expect(topics[0].stages[0].isNew && topics[0].stages[0].seconds == 480 && topics[0].stages[0].end == "lesson.enzymes.2")
    }

    /// The morning's item, in words that fit the answers since.
    private func reason(_ morning: Evidence, then evidence: Evidence, at now: StudyMoment, goal: String? = nil) throws -> WeekReasons.Reason {
        let plan = try source(morning, at: noon(3)).planner().plan(), item = try #require(plan.items.first { $0.activity.topicID == "enzymes" })
        return try reason(item, evidence, at: now, goal: goal)
    }
    private func reason(_ item: WeekItem, _ evidence: Evidence, at now: StudyMoment, goal: String? = nil) throws -> WeekReasons.Reason {
        let source = try source(evidence, at: now)
        let strengths = try evidence.strengths()
        return WeekReasons(mistakes: source.mistakes, lessonTopics: .init(source.syllabus), now: now)
            .reason(for: item, strengths, goal: goal, canCheck: CheckUp.canAsk(strengths, source.bank, at: now))
    }
    private static let more = " It’s still here if you want more practice."

    @Test func theReasonFollowsTodaysAnswers() throws {
        var morning = Evidence()
        morning.session(noon(1), right: ids(1...3), wrong: ids(4...7))
        var evidence = morning
        #expect(try reason(morning, then: evidence, at: noon(3)) == .init(text: "You missed 4 of your last 7 questions on this.", isNeeded: true))
        evidence.session(noon(3, 1), right: ["q4"])
        #expect(try reason(morning, then: evidence, at: noon(3, 2)).text == "You missed 3 of your last 7 questions on this.")
        evidence.session(noon(3, 3), right: ["q5"])
        #expect(try reason(morning, then: evidence, at: noon(3, 4)) == .init(text: "You’ve improved on this today." + Self.more, isNeeded: false))
        // An open goal still asks for it.
        #expect(try reason(morning, then: evidence, at: noon(3, 4), goal: "Trial") == .init(text: "It’s one of your goals before Trial.", isNeeded: true))
    }

    /// Hiding questions is not improving.
    @Test func aTopicWithoutEnoughAnswersLeftHasNotImproved() throws {
        var morning = Evidence()
        morning.session(noon(1), wrong: ids(1...5))
        var evidence = morning
        evidence.questions.removeAll { $0.id == "q1" }
        #expect(try reason(morning, then: evidence, at: noon(3)) == .init(text: "You don’t have to do this one now." + Self.more, isNeeded: false))
    }

    @Test func anExamReasonGoesOnceItIsMadeUpFor() throws {
        var morning = Evidence()
        morning.mistake("kinetics", exam: 1, logged: noon(1, 30))
        var evidence = morning
        #expect(try reason(morning, then: evidence, at: noon(3)) == .init(text: "You didn’t know this on E.", isNeeded: true))
        evidence.observations = [exposure("l", "kinetics", noon(3, 1))]
        #expect(try reason(morning, then: evidence, at: noon(3, 2)) == .init(text: "You’ve worked on this today." + Self.more, isNeeded: false))
        // New misses are a reason of their own.
        evidence.observations = []
        evidence.session(noon(3, 1), wrong: ids(1...5))
        #expect(try reason(morning, then: evidence, at: noon(3, 2)) == .init(text: "You missed 5 of your last 5 questions on this.", isNeeded: true))
    }

    @Test func aLoggedLessonIsAReasonUntilThereAreEnoughAnswers() throws {
        var morning = Evidence()
        morning.observations = [exposure("l", "kinetics", noon(1))]
        var evidence = morning
        evidence.session(noon(3, 1), right: ids(1...2))
        #expect(try reason(morning, then: evidence, at: noon(3, 2)) == .init(text: "You logged this on December 1. A few questions show what stuck.", isNeeded: true))
        evidence.session(noon(3, 3), right: ids(3...5))
        #expect(try reason(morning, then: evidence, at: noon(3, 4)) == .init(text: "You’ve worked on this today." + Self.more, isNeeded: false))
    }

    @Test func aGoalIsAReasonOnlyWhileItIsOpen() throws {
        let item = WeekItem(activity: .practice("enzymes"), topic: "", why: "It’s one of your goals before Trial.", goal: "Trial", seconds: 300, target: 3, end: nil)
        #expect(try reason(item, Evidence(), at: noon(3), goal: "Trial") == .init(text: item.why, isNeeded: true))
        #expect(try reason(item, Evidence(), at: noon(3)) == .init(text: "You don’t have to do this one now." + Self.more, isNeeded: false))
    }

    @Test func aCheckUpIsNeededWhileATopicHasTooFewAnswers() throws {
        var evidence = Evidence()
        let item = WeekItem(activity: .checkUp, topic: "", why: "Old.", goal: nil, seconds: 600, target: 5, end: nil)
        #expect(try reason(item, evidence, at: noon(3)) == .init(text: "Some topics have too few answers to tell how they’re going.", isNeeded: true))
        let topics = try evidence.strengths().standings.map(\.id)
        evidence.questions = topics.flatMap { topic in (1...5).map { sum("\(topic)\($0)", topic: topic) } }
        evidence.session(noon(1), right: evidence.questions.map(\.id))
        #expect(try reason(item, evidence, at: noon(3)) == .init(text: WeekReasons.nothingToCheck, isNeeded: false))
    }

    @Test func nothingSavedMeansNothingPlanned() throws {
        let planner = try source(Evidence(), at: noon(3)).planner()
        #expect(planner.topics.isEmpty && planner.checkUp == nil && planner.plan().items.isEmpty)
    }

    @Test func aStrongTopicIsLeftAlone() throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: ids(1...5))
        evidence.session(noon(2), right: ids(6...9))
        evidence.observations = [exposure("l", "enzymes", noon(2))]
        #expect(try source(evidence, at: noon(3)).planner().topics.isEmpty)
    }

    /// Today's answers, lessons and mistakes wait until tomorrow.
    @Test func todaysRecordsDoNotMoveTodaysPlan() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        let morning = try source(evidence, at: noon(3)).planner()
        evidence.session(noon(3, 1), right: ids(6...20))
        evidence.observations = [exposure("l", "cells", noon(3, 2))]
        evidence.mistake("cells", exam: 2, logged: noon(3, 3))
        let noonToday = try source(evidence, at: noon(3, 5)).planner()
        #expect(noonToday.topics.map(\.id) == ["enzymes"] && noonToday.topics[0].why == morning.topics[0].why && noonToday.topics[0].daysAgo == 2)
        #expect(try source(evidence, at: noon(4)).planner().topics.map(\.id) == ["cells"])
    }

    @Test func examMistakesCountByTheirReason() throws {
        for (reason, why, first) in [
            (MistakeReason.didNotKnow, "You didn’t know this on E.", WeekActivity.lesson("enzymes")), (.reasoningSlip, "You had a reasoning slip on this in E.", .practice("enzymes")),
        ] {
            var evidence = Evidence()
            evidence.mistake("kinetics", exam: 1, reason, logged: noon(1, 30))
            let topics = try source(evidence, at: noon(3)).planner().topics
            #expect(topics.map(\.why) == [why] && topics[0].stages[0].activity == first)
        }
        for reason in [MistakeReason.misread, .ranOutOfTime] {
            var evidence = Evidence()
            evidence.mistake("kinetics", exam: 1, reason, logged: noon(1, 30))
            #expect(try source(evidence, at: noon(3)).planner().topics.isEmpty)
        }
    }

    @Test func aLoggedLessonIsPracticedForTwoWeeks() throws {
        var evidence = Evidence()
        evidence.observations = [exposure("l", "kinetics", noon(1))]
        let topics = try source(evidence, at: noon(3)).planner().topics
        #expect(topics.map(\.why) == ["You logged this on December 1. A few questions show what stuck."] && topics[0].stages.map(\.activity) == [.practice("enzymes"), .recall("enzymes", nil)])
        #expect(try source(evidence, at: noon(15)).planner().topics.count == 1)
        #expect(try source(evidence, at: noon(16)).planner().topics.isEmpty)
    }

    @Test func aFinishedLessonIsNotPlannedAgain() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        evidence.observations = [attempt("o1", topic: "enzymes", item: "lesson.enzymes.1", right, noon(1))]
        #expect(try source(evidence, at: noon(3)).planner().topics[0].stages[0].isNew == false)
        evidence.observations.append(attempt("o2", topic: "enzymes", item: "lesson.enzymes.2", wrong, noon(2)))
        let topic = try source(evidence, at: noon(3)).planner().topics[0]
        #expect(topic.stages.map(\.activity) == [.practice("enzymes"), .recall("enzymes", nil)] && topic.daysAgo == 1)
    }

    @Test func aGoalJoinsItsTopicInsteadOfComingTwice() throws {
        let exam = WeekSource.Exam(name: "Trial", day: noon(9).localDay)
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        var both = try source(evidence, at: noon(3), exams: [exam])
        both.goals = [.init(exam: exam, activity: .practice("enzymes"), items: ["q5", "q6"]), .init(exam: exam, activity: .practice("cells"), items: ["q7"])]
        let topics = both.planner().topics
        #expect(topics.map(\.id) == ["enzymes", "cells"] && topics.map(\.isOnlyGoal) == [false, true] && topics.allSatisfy { $0.goal?.name == "Trial" })
        #expect(topics[0].stages.map(\.activity) == [.practice("enzymes"), .lesson("enzymes"), .recall("enzymes", nil)])
        #expect(topics[1].why == "It’s one of your goals before Trial." && topics[1].stages.map(\.activity) == [.practice("cells")])
        #expect(topics[0].stages.map(\.goalItems) == [1, 0, 0], "q5 was answered before, so only q6 is new")
        #expect(topics[1].stages.map(\.goalItems) == [0], "q7 is on another topic")
        both.goals = [.init(exam: exam, activity: .recall("enzymes", nil), items: ["t30", "other"])]
        let recall = try #require(both.planner().topics[0].stages.first)
        #expect(recall.activity == .recall("enzymes", nil) && recall.goalItems == 1 && recall.goalItemsMet == 0)
        #expect(both.schedule.weekCards(topicID: "enzymes", nil, count: 5, at: noon(3), order: nil, onlyMet: false, goal: ["t30"]).first?.id == "t30")
    }

    @Test func workOnAGapNeedsATopicThatNeedsWorkAndSomethingToGoOver() throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: ids(1...2), wrong: ids(3...5))
        var source = try source(evidence, at: noon(3))
        #expect(!source.planner().topics[0].stages.contains { $0.activity == .gap("enzymes") }, "nothing to go over")
        source.gaps = ["enzymes", "cells"]
        #expect(source.planner().topics.map(\.id) == ["enzymes"])
        #expect(source.planner().topics[0].stages.map(\.activity) == [.lesson("enzymes"), .gap("enzymes"), .practice("enzymes"), .recall("enzymes", nil)])
        let exam = WeekSource.Exam(name: "Trial", day: noon(9).localDay)
        source.goals = [.init(exam: exam, activity: .practice("enzymes"), items: ["q5", "q6"])]
        #expect(source.planner().topics[0].stages.prefix(2).map(\.activity) == [.gap("enzymes"), .practice("enzymes")])
        // Only missed questions are left in the goal, and the session asks new ones.
        source.goals = [.init(exam: exam, activity: .practice("enzymes"), items: ["q5"])]
        #expect(source.planner().topics[0].stages.first { $0.activity == .gap("enzymes") }?.goalItems == 0)
    }

    /// Yesterday's misses are due today, until she goes over them.
    @Test func whatSheWentOverTodayIsNotDueOrPlanned() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        for card in 1...4 { evidence.card("t\(card)", .shown, noon(1, 10 + card)) }
        let before = try source(evidence, at: noon(3))
        #expect(before.planner().questions[0] == 5 && before.planner().topics[0].stages.last?.held == 0)
        var discussed = Discussions()
        discussed.add(["q1", "q2", "t1", "t2"], at: noon(3))
        let after = try source(evidence, at: noon(3, 5), discussed: discussed), planner = after.planner()
        #expect(planner.questions.prefix(2) == [3, 2] && after.bank.reviews(at: noon(3, 5)).filter(\.isHeld).map(\.question.id).sorted() == ["q1", "q2"])
        #expect(planner.topics[0].stages.last?.held == 2 && planner.reviewSeconds[0] < before.planner().reviewSeconds[0])
        let cards = after.schedule.weekCards(topicID: "enzymes", nil, count: 50, at: noon(3, 5), order: nil, onlyMet: false).map(\.id)
        #expect(cards.count == 28 && !cards.contains("t1") && !cards.contains("t2"))
        #expect(try source(evidence, at: noon(4), discussed: discussed).planner().questions[0] == 5)
        // An answer given right after seeing it says nothing, for the plan's reasons either.
        evidence.session(noon(3, 10), right: ["q1", "q2"])
        #expect(try source(evidence, at: noon(4), discussed: discussed).planner().topics[0].why == "You missed 5 of your last 5 questions on this.")
    }

    /// Passage questions are in the bank as `BankSnapshot.including` adds them.
    @Test func passagesAndTimedSectionsCountAsPracticeButAreNeverPlanned() throws {
        func sums(_ passage: String) -> [String] { (1...5).map { "bb.p.\(passage).q\($0)" } }
        var evidence = Evidence()
        evidence.questions = (1...2).map { sum("q\($0)", topic: "enzymes") } + (sums("one") + sums("two")).map { sum($0, topic: "enzymes") }
        evidence.session(noon(2), wrong: Array(sums("one").prefix(3)) + Array(sums("two").prefix(2)))
        var planner = try source(evidence, at: noon(3)).planner()
        #expect(planner.topics.map(\.id) == ["enzymes"] && planner.topics[0].why == "You missed 5 of your last 5 questions on this." && planner.topics[0].daysAgo == 1)
        #expect(planner.questions == [5, 0, 0, 0, 0, 0, 0] && planner.passages == [2, 0, 0, 0, 0, 0, 0])
        #expect(planner.plan().days[0].seconds >= 5 * 60 + 2 * 180)
        // The practice planned beside them has only the two single questions.
        func practice(_ planner: WeekPlanner) -> WeekPlanner.Stage? { planner.topics.first?.stages.first { $0.activity == .practice("enzymes") } }
        #expect(practice(planner)?.target == 2)
        #expect(try source(evidence, at: noon(2, 30)).planner().passages.prefix(2) == [0, 2], "tomorrow")
        let today = try source(evidence, at: noon(2, 30)), item = WeekItem(activity: .practice("enzymes"), topic: "", why: "", goal: nil, seconds: 300, target: 3, end: nil)
        #expect(WeekWork(history: today.history, bank: today.bank, schedule: today.schedule, at: today.now).isDone(item, today.schedule), "they count as study that day")
        // One she went over today is neither due nor read today.
        var discussed = Discussions()
        discussed.add(Array(sums("two").prefix(2)), at: noon(3))
        #expect(try source(evidence, at: noon(3, 5), discussed: discussed).planner().passages.prefix(2) == [1, 1])
        // Both single questions were in a timed section: held while it is open, and not new afterwards.
        evidence.bank.timedQuestionIDs = ["q1", "q2"]
        planner = try source(evidence, at: noon(3)).planner()
        #expect(practice(planner) == nil && planner.questions[0] == 5)
        evidence.bank.heldQuestionIDs = ["q1", "q2"]
        #expect(try practice(source(evidence, at: noon(3)).planner()) == nil)
    }

    @Test func workOnAGapIsDoneOnlyForTheTopicThatWasFinished() throws {
        let source = try source(Evidence(), at: noon(3))
        func item(_ id: String) -> WeekItem { WeekItem(activity: .gap(id), topic: id, why: "", goal: nil, seconds: 900, target: 1, end: nil) }
        let work = WeekWork(history: source.history, bank: source.bank, schedule: source.schedule, gaps: ["cells"], at: noon(3))
        #expect(work.isDone(item("cells"), source.schedule) && !work.isDone(item("enzymes"), source.schedule))
    }

    /// The same moment on another day of the calendar, and back.
    @Test func travelFollowsTheLocalDay() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        // 10 in the evening on December 3 in New York is noon on December 4 in Tokyo.
        let home = moment("2026-12-04T03:00:00Z"), away = moment("2026-12-04T03:00:00Z", in: tokyo), exam = WeekSource.Exam(name: "Trial", day: LocalDay("2026-12-05")!)
        let (a, b) = (try source(evidence, at: home, exams: [exam]).planner().plan(), try source(evidence, at: away, exams: [exam]).planner().plan())
        #expect(a.days[0].id == "2026-12-03" && b.days[0].id == "2026-12-04")
        #expect(a.days.first { $0.rest == .exam }?.id == "2026-12-05" && b.days.first { $0.rest == .exam }?.id == "2026-12-05")
        #expect(a.days.count == 7 && b.days.count == 7 && !a.days[0].items.isEmpty)
    }

    @Test func itemsBecomeDoneFromTheRecords() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        let morning = try source(evidence, at: noon(3)), planner = morning.planner(), plan = planner.plan()
        let lesson = try #require(plan.items.first { $0.activity == .lesson("enzymes") }), practice = try #require(plan.items.first { $0.activity == .practice("enzymes") })
        let recall = try #require(plan.items.first { $0.activity == .recall("enzymes", nil) })
        func done(_ item: WeekItem, at now: StudyMoment) throws -> Int {
            let source = try source(evidence, at: now)
            return WeekWork(history: source.history, bank: source.bank, schedule: source.schedule, at: now).done(item, source.schedule)
        }
        #expect(try done(practice, at: noon(1, 30)) == 3 && done(practice, at: noon(3)) == 0, "only on the day itself")
        evidence.session(noon(3, 1), right: ["q6"], wrong: ["q7"])
        #expect(try done(practice, at: noon(3, 2)) == 2)
        evidence.session(noon(3, 3), right: ["q7", "q8"])
        #expect(try done(practice, at: noon(3, 4)) == 3 && done(lesson, at: noon(3, 4)) == 0 && done(recall, at: noon(3, 4)) == 0)
        evidence.observations.append(attempt("o", topic: "enzymes", item: "lesson.enzymes.2", wrong, noon(3, 5)))
        #expect(try done(lesson, at: noon(3, 6)) == 1 && done(lesson, at: noon(4)) == 0)
        for card in 1...5 { evidence.card("t\(card)", .shown, noon(3, 10 + card)) }
        #expect(try done(recall, at: noon(3, 20)) == recall.target)
    }

    @Test func hiddenAnswersAndAnEmptyCheckUpDoNotCount() throws {
        var planner = WeekPlanner(today: noon(3).localDay)
        planner.checkUp = 10
        planner.reviewSeconds = Array(repeating: 0, count: 7)
        let item = try #require(planner.plan().items.first), schedule = try source(Evidence(), at: noon(3)).schedule
        var record = BankSnapshot(questions: (1...4).map { sum("q\($0)", topic: "enzymes") })
        func done() -> Int { WeekWork(history: StudyHistory([]), bank: QuestionBank(record), schedule: schedule, at: noon(3, 30)).done(item, schedule) }
        func use(_ session: String, _ question: String, _ option: String?) -> QuestionUse { QuestionUse(sessionID: session, questionID: question, optionID: option, used: noon(3, 1)) }
        let empty = PracticeSession(id: "empty", topicID: PracticeSession.checkUp, length: .freestyle, started: noon(3), ended: noon(3, 2))
        record.save(empty, use: use("empty", "q1", nil))
        record.save(PracticeSession(id: "other", topicID: "enzymes", length: .five, started: noon(3, 3)), use: use("other", "q2", "a"))
        #expect(done() == 0, "one answer elsewhere doesn't finish it")
        let open = PracticeSession(id: "open", topicID: PracticeSession.checkUp, length: .freestyle, started: noon(3, 4))
        record.save(open, use: use("open", "q3", "a"))
        #expect(done() == 1)
        record.flags["q3"] = noon(3, 5)
        #expect(done() == 0, "hidden")
        record.flags = [:]
        record.sessions[2].ended = noon(3, 6)
        #expect(done() == 10)
    }

    @Test func recallNeverBringsNewCardsInTheLastTwoWeeks() throws {
        var evidence = Evidence()
        for card in 1...3 { evidence.card("t\(card)", .typed("yes", isRight: true), noon(1, card)) }
        let schedule = try source(evidence, at: noon(3)).schedule
        #expect(schedule.weekCards(topicID: "enzymes", nil, count: 5, at: noon(3), order: nil, onlyMet: false).count == 5)
        #expect(Set(schedule.weekCards(topicID: "enzymes", nil, count: 5, at: noon(3), order: nil, onlyMet: true).map(\.id)) == ["t1", "t2", "t3"])
    }
}

/// On the syllabus that ships, with made-up sums.
@Suite struct CheckUpTests {
    private func strengths(_ syllabus: Syllabus, _ bank: QuestionBank) -> TopicStrengths {
        TopicStrengths(syllabus: syllabus, curriculum: Curriculum(), history: StudyHistory([]), bank: bank, cards: nil, mistakes: MistakeLog())
    }
    private func answer(_ bank: inout BankSnapshot, _ topic: String, _ numbers: ClosedRange<Int>, right: Bool, _ at: StudyMoment, in id: String) {
        bank.save(PracticeSession(id: id, topicID: topic, length: .freestyle, started: at, ended: at), use: nil)
        for number in numbers { bank.uses.append(QuestionUse(sessionID: id, questionID: "\(topic).\(number)", optionID: right ? "a" : "b", used: at)) }
    }

    @Test func noTopicTwiceAndEverySectionGetsATurn() throws {
        let syllabus = try loadCards().library!.syllabus, topics = syllabus.topics.filter { $0.parentID == nil }.map(\.id)
        var record = BankSnapshot(questions: topics.flatMap { topic in (1...6).map { sum("\(topic).\($0)", topic: topic) } })
        func questions() -> [BankQuestion] { let bank = QuestionBank(record); return CheckUp.questions(strengths(syllabus, bank), syllabus, bank, at: noon(20)) }
        let first = questions(), section = Dictionary(uniqueKeysWithValues: syllabus.categories.map { ($0.id, $0.section) })
        let category = Dictionary(uniqueKeysWithValues: syllabus.topics.map { ($0.id, $0.categoryID) })
        #expect(first.count == 10 && Set(first.map(\.topicID)).count == 10 && Set(first.map { category[$0.topicID]! }).count == 10)
        #expect(Dictionary(grouping: first) { section[category[$0.topicID]!]! }.values.map(\.count).sorted() == [3, 3, 4])

        // Labeled topics stay out. One that needs a single answer comes first, with a question not used yet.
        let (near, labeled) = (first[3].topicID, first[0].topicID)
        answer(&record, near, 1...4, right: false, noon(1), in: "near")
        answer(&record, labeled, 1...5, right: true, noon(1), in: "labeled")
        let second = questions()
        #expect(!second.contains { $0.topicID == labeled } && second.contains { $0.id == "\(near).5" } && Set(second.map(\.topicID)).count == 10)

        // With nothing new left, one that is due again will do.
        for (index, topic) in topics.enumerated() where topic != labeled { record.flags["\(topic).6"] = noon(1); record.flags["\(topic).5"] = noon(1); if index > 200 { break } }
        #expect(questions().first { $0.topicID == near }?.id == "\(near).1")
    }

    @Test func heldQuestionsAreNeverAsked() throws {
        let syllabus = try loadCards().library!.syllabus, now = noon(20)
        var record = BankSnapshot(questions: ["enzymes", "transcription"].flatMap { topic in (1...2).map { sum("\(topic).\($0)", topic: topic) } })
        func asked(_ reserved: Set<String> = []) -> Set<String> {
            let bank = QuestionBank(record)
            return Set(CheckUp.questions(strengths(syllabus, bank), syllabus, bank, at: now, leavingOut: reserved).map(\.id))
        }
        #expect(asked() == ["enzymes.1", "transcription.1"] && asked(["enzymes.1"]) == ["enzymes.2", "transcription.1"])
        record.heldQuestionIDs = ["enzymes.1", "transcription.1", "transcription.2"]
        #expect(asked() == ["enzymes.2"] && asked(["enzymes.2"]).isEmpty)
        // Ordinary sessions leave them out too.
        let bank = QuestionBank(record), session = PracticeSession(id: "s", topicID: "enzymes", length: .five, started: now)
        #expect(bank.standing("enzymes", at: now).unused == 1 && bank.standing("transcription", at: now) == .init() && bank.unused.map(\.id) == ["enzymes.2"])
        guard case .question(let question) = bank.next(in: session, at: now) else { Issue.record("nothing to ask"); return }
        #expect(question.id == "enzymes.2")
        // A missed one that is held doesn't come back meanwhile.
        answer(&record, "enzymes", 1...1, right: false, noon(1), in: "missed")
        #expect(QuestionBank(record).reviews(at: now).isEmpty)
        record.heldQuestionIDs = []
        #expect(QuestionBank(record).reviews(at: now).map(\.question.id) == ["enzymes.1"])
    }

    @Test func passagesAndTimedSectionsAreLeftOut() throws {
        let syllabus = try loadCards().library!.syllabus, passage = "bb.p.sums.q1"
        var record = BankSnapshot(questions: [passage, "e1", "e2"].map { sum($0, topic: "enzymes") })
        func asked() -> [String] { let bank = QuestionBank(record); return CheckUp.questions(strengths(syllabus, bank), syllabus, bank, at: noon(20)).map(\.id) }
        #expect(asked() == ["e1"])
        record.timedQuestionIDs = ["e1"]
        #expect(asked() == ["e2"], "she may have read it without answering")
        record.timedQuestionIDs = ["e1", "e2"]
        #expect(asked().isEmpty, "never the passage's as a new one")
        record.save(PracticeSession(id: "s", topicID: "enzymes", length: .five, started: noon(1), ended: noon(1)), use: QuestionUse(sessionID: "s", questionID: passage, optionID: "b", used: noon(1)))
        #expect(QuestionBank(record).reviews(at: noon(20)).map(\.isDue) == [true] && asked().isEmpty, "nor once it is due")
    }

    @Test func itAsksExactlyItsQuestionsAndEnds() {
        var record = BankSnapshot(questions: (1...6).map { sum("q\($0)", topic: "t\($0)") })
        let checkUp = PracticeSession(id: "c", topicID: PracticeSession.checkUp, length: .freestyle, started: noon(1))
        for number in 1...3 { record.save(checkUp, use: QuestionUse(sessionID: "c", questionID: "q\(number)", used: noon(1))) }
        var asked: [String] = []
        for minute in 1...10 {
            guard case .question(let question) = QuestionBank(record).next(in: checkUp, at: noon(1, minute)) else { break }
            asked.append(question.id)
            record.save(checkUp, use: QuestionUse(sessionID: "c", questionID: question.id, optionID: "a", used: noon(1, minute)))
        }
        #expect(asked == ["q1", "q2", "q3"] && QuestionBank(record).next(in: checkUp, at: noon(1, 30)) == .nothingLeft)
        #expect(checkUp.isCheckUp && checkUp.coversAllTopics && QuestionBank(record).used { _ in true } == ["q1", "q2", "q3"])
    }

    @Test func oneAnswerNeverDecidesATopic() throws {
        let syllabus = try loadCards().library!.syllabus
        var record = BankSnapshot(questions: ["enzymes", "transcription"].flatMap { topic in (1...6).map { sum("\(topic).\($0)", topic: topic) } })
        answer(&record, "enzymes", 1...4, right: false, noon(1), in: "before")
        record.save(PracticeSession(id: "c", topicID: PracticeSession.checkUp, length: .freestyle, started: noon(5), ended: noon(5, 5)), use: nil)
        record.uses += ["enzymes.5", "transcription.1"].map { QuestionUse(sessionID: "c", questionID: $0, optionID: "b", used: noon(5)) }
        let bank = QuestionBank(record), results = CheckUp.results(bank.report(on: record.sessions[1]), strengths(syllabus, bank))
        #expect(results.map(\.id) == ["enzymes", "transcription"] && results.map(\.verdict) == [.needsWork, .notEnough] && results.map(\.missing) == [0, 4])
    }
}

@Suite struct WeekSpeedTests {
    /// 20,000 answers on the shipped cards and syllabus: half questions, half cards. The app does this off the main thread.
    @Test func aFullRecordIsQuickToPlan() throws {
        let cards = try loadCards(), syllabus = cards.library!.syllabus, topics = syllabus.topics.filter { $0.parentID == nil }.map(\.id), typed = cards.all.filter { $0.fact?.typedItem != nil }
        var bank = BankSnapshot(questions: topics.flatMap { topic in (1...10).map { sum("\(topic).\($0)", topic: topic) } }), facts = FactRecord()
        for index in 0..<10_000 {
            let at = StudyMoment(noon(1).instant + Double(index) * 250, in: newYork), id = "s\(index / 10)"
            if index % 10 == 0 { bank.sessions.append(PracticeSession(id: id, topicID: topics[0], length: .freestyle, started: at, ended: at)) }
            bank.uses.append(QuestionUse(sessionID: id, questionID: bank.questions[index % bank.questions.count].id, optionID: index % 3 == 0 ? "a" : "b", used: at))
            facts.reviews.append(FactReview(id: "f\(index)", cardID: typed[index % typed.count].id, response: .typed("x", isRight: index % 4 != 0), moment: at))
        }
        let now = StudyMoment(noon(1).instant + 30 * 86_400, in: newYork), schedule = CardSchedule(cards: cards, record: facts), full = QuestionBank(bank)
        let offer = schedule.offer(at: now, mcat: now.localDay.adding(days: 60), practiceExams: [], order: cards.order)
        let source = WeekSource(
            now: now, syllabus: syllabus, curriculum: Curriculum(), history: StudyHistory([]), bank: full, schedule: schedule, mistakes: MistakeLog(), offer: offer, order: cards.order, discussed: Discussions())
        var (plan, item): (WeekPlan?, WeekItem?)
        let planning = ContinuousClock().measure { plan = source.planner().plan() }
        item = plan?.items.first
        let drawing = ContinuousClock().measure { _ = WeekWork(history: source.history, bank: full, schedule: schedule, at: now).isDone(item!, schedule) }
        print("WEEK PLAN TOOK \(planning), WHAT IS DONE \(drawing)")
        // Debug builds are several times slower than the app, and other work shares the machine.
        #expect(plan?.items.isEmpty == false && planning < .seconds(5) && drawing < .seconds(1))
    }
}
