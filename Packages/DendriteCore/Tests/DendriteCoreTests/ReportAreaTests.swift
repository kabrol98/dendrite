import Foundation
import Testing
@testable import DendriteCore

private func report(_ id: String = "r", day: LocalDay = noon(3).localDay, imported: LocalDay? = nil, areas: [Int: (Int, Int)]) -> ExamReport {
    ExamReport(exam: LoggedExam(id: id, name: "Trial \(id)", day: day), printed: .init(name: nil, day: nil), imported: imported ?? day,
               counts: Dictionary(uniqueKeysWithValues: areas.map { (.area($0), .init(right: $1.0, total: $1.1)) }))
}
private func reports(_ all: ExamReport...) -> ExamReports { all.reduce(into: ExamReports()) { $0.save($1) } }

/// Which areas score reports point at. Every number is made up.
@Suite struct ReportAreaTests {
    private func weakest(_ reports: ExamReports, daysLater days: Int = 1) -> [Int] { ReportAreas(reports, on: noon(3).localDay.adding(days: days)).weakest.map(\.number) }

    @Test func aFewQuestionsSayLittle() {
        // 25% of 4 against 30% of 30: the longer row says more.
        let areas = ReportAreas(reports(report(areas: [1: (9, 30), 2: (1, 4), 3: (24, 36)])), on: noon(4).localDay)
        #expect(areas.weakest.map(\.number) == [1, 2] && areas.weakest[0].count == .init(right: 9, total: 30) && areas.weakest[0].exam.name == "Trial r")
        #expect(areas.rank("1D") == 0 && areas.rank("2A") == 1 && areas.rank("3A") == nil && areas.rank("10A") == nil)
        #expect(ReportAreas(reports(report(areas: [10: (2, 20), 1: (15, 20)])), on: noon(4).localDay).rank("10A") == 0, "10 isn't 1")
    }

    @Test func atMostThreeAndOnlyBelowHerAverage() {
        #expect(weakest(reports(report(areas: [1: (4, 20), 2: (5, 20), 3: (6, 20), 4: (7, 20), 5: (19, 20)]))) == [1, 2, 3])
        #expect(weakest(reports(report(areas: [1: (10, 20), 2: (10, 20)]))).isEmpty, "all the same")
        #expect(weakest(reports(report(areas: [1: (3, 20)]))).isEmpty, "nothing to compare with")
        #expect(weakest(ExamReports()).isEmpty && weakest(reports(report(areas: [1: (0, 0)]))).isEmpty)
    }

    @Test func olderReportsFade() {
        #expect([-3, 0, 21, 56, 112, 500].map(ReportAreas.weight) == [1, 1, 1, 0.5, 0, 0])
        #expect(ReportAreas.weight(days: 22) < 1 && ReportAreas.weight(days: 84) == 0.25 && ReportAreas.weight(days: 111) > 0)
        let one = reports(report(areas: [1: (4, 20), 2: (16, 20)]))
        #expect(weakest(one, daysLater: 111) == [1] && weakest(one, daysLater: 112).isEmpty)

        // A week later it went the other way, and the newer one decides.
        let day = noon(3).localDay, later = day.adding(days: 7)
        let both = reports(report("a", day: day, areas: [1: (4, 20), 2: (16, 20)]), report("b", day: later, areas: [1: (16, 20), 2: (4, 20)]))
        let areas = ReportAreas(both, on: later)
        #expect(areas.weakest.map(\.number) == [2] && areas.weakest[0].exam.name == "Trial b")
        // An area that only the older one has still counts.
        #expect(weakest(reports(report("a", day: day, areas: [3: (2, 20)]), report("b", day: later, areas: [1: (16, 20), 2: (12, 20)])), daysLater: 8).first == 3)
        // The words name the exam where it went badly, not one where it went well.
        let mixed = ReportAreas(reports(report("a", day: day, areas: [1: (0, 40), 2: (30, 40)]), report("b", day: later, areas: [1: (5, 8), 2: (30, 40)])), on: later)
        #expect(mixed.weakest.map(\.number) == [1] && mixed.weakest[0].exam.name == "Trial a" && mixed.weakest[0].count.right == 0)
    }

    @Test func aReportCountsFromTheDayAfterItsImport() {
        let day = noon(3).localDay, all = reports(report(imported: day.adding(days: 5), areas: [1: (4, 20), 2: (16, 20)]))
        #expect(ReportAreas(all, on: day.adding(days: 5), before: day.adding(days: 5)).weakest.isEmpty)
        #expect(ReportAreas(all, on: day.adding(days: 6), before: day.adding(days: 6)).weakest.map(\.number) == [1])
        #expect(ReportAreas(all, on: day.adding(days: 5)).weakest.map(\.number) == [1])
    }
}

/// What reports change in "Your week" and the check-up, on the shipped syllabus with made-up sums.
@Suite struct ReportWeekTests {
    private let cards: RecallCards, syllabus: Syllabus
    private var bank: BankSnapshot
    /// Chemistry first, then society.
    private let low = report(imported: noon(4).localDay, areas: [1: (15, 20), 4: (14, 20), 5: (5, 25), 9: (8, 20)])

    init() throws {
        syllabus = try loadLibrary().syllabus
        // No cards, so that the daily review leaves room.
        cards = try RecallCards(library: CardLibrary(syllabus: syllabus, cardFiles: []))
        bank = BankSnapshot(questions: syllabus.topics.filter { $0.parentID == nil }.flatMap { topic in (1...6).map { sum("\(topic.id).\($0)", topic: topic.id) } })
    }
    private func category(_ topicID: String) -> String { syllabus.topics.first { $0.id == topicID }!.categoryID }
    private func area(_ topicID: String) -> Int? { ReportAreas.number(category(topicID)) }
    private mutating func answer(_ topic: String, _ numbers: ClosedRange<Int>, right: Bool, _ at: StudyMoment = noon(2)) {
        let id = "s\(bank.sessions.count)"
        bank.save(PracticeSession(id: id, topicID: topic, length: .freestyle, started: at, ended: at), use: nil)
        for number in numbers { bank.uses.append(QuestionUse(sessionID: id, questionID: "\(topic).\(number)", optionID: right ? "a" : "b", used: at)) }
    }
    private func source(_ reports: ExamReports, at now: StudyMoment = noon(5)) -> WeekSource {
        let schedule = CardSchedule(cards: cards, record: FactRecord()), day = now.localDay.adding(days: 60)
        var source = WeekSource(
            now: now, syllabus: syllabus, curriculum: Curriculum(), history: StudyHistory([]), bank: QuestionBank(bank), schedule: schedule, mistakes: MistakeLog(),
            offer: schedule.offer(at: now, mcat: day, practiceExams: [], order: cards.order), order: cards.order, discussed: Discussions())
        (source.mcat, source.reports) = (day, reports)
        return source
    }
    private func strengths() -> TopicStrengths { TopicStrengths(syllabus: syllabus, curriculum: Curriculum(), history: StudyHistory([]), bank: QuestionBank(bank), cards: nil, mistakes: MistakeLog()) }
    private func topicIDs(_ planner: WeekPlanner) -> [String] { planner.topics.filter(\.isFromReport).map(\.id) }

    @Test mutating func herOwnAnswersComeFirstAndReportsGetAtMostHalf() throws {
        for topic in ["enzymes", "transcription"] { answer(topic, 1...5, right: false) }
        let without = source(ExamReports()).planner(), plain = without.plan()
        let planner = source(reports(low)).planner(), plan = planner.plan(), chosen = Set(topicIDs(planner))
        #expect(planner.topics.first?.id == "enzymes" && planner.topics.first?.isFromReport == false && topicIDs(without).isEmpty)
        #expect(chosen.count == WeekSource.reportTopics && chosen.allSatisfy { [5, 9].contains(area($0)) })
        #expect(planner.topics.filter(\.isFromReport).allSatisfy { topic in topic.stages.allSatisfy { if case .lesson = $0.activity { false } else { true } } }, "a report doesn't say what is missing")

        // Everything else stays on its day, and nothing comes in twice as often.
        let added = plan.items.filter { $0.activity.topicID.map(chosen.contains) == true }
        for (day, before) in zip(plan.days, plain.days) { #expect(Array(day.items.prefix(before.items.count)).map(\.id) == before.items.map(\.id)) }
        #expect(added.count == plain.items.count && plan.items.count == 2 * plain.items.count && added.count > 1)
        #expect(added.first?.why == "You got 5 of 25 right on Trial r in “Chemistry of living systems”, which this is part of.")
        #expect(Set(added.compactMap { area($0.activity.topicID!) }) == [5, 9], "the areas take turns")

        // Without records of her own there is only the check-up, and one suggestion beside it.
        bank.uses = []
        #expect(source(reports(low)).planner().plan().items.count == 2)
    }

    @Test mutating func aSwapKeepsToHalfToo() throws {
        for topic in ["enzymes", "transcription"] { answer(topic, 1...5, right: false) }
        var planner = source(reports(low)).planner()
        let plan = planner.plan(), chosen = Set(topicIDs(planner))
        func isFromReport(_ item: WeekItem) -> Bool { item.activity.topicID.map(chosen.contains) ?? false }
        let (own, added) = (try #require(plan.items.first { !isFromReport($0) }), try #require(plan.items.first(where: isFromReport)))
        planner.skipped = [added.id: noon(5).localDay.description]
        let swapped = try #require(planner.swapping(added.id, in: plan))
        #expect(!swapped.items.contains { $0.id == added.id } && swapped.items.count(where: isFromReport) == plan.items.count(where: isFromReport))
        planner.skipped = [own.id: noon(5).localDay.description]
        let other = planner.swapping(own.id, in: plan)
        #expect(other.map { $0.items.count(where: isFromReport) <= plan.items.count(where: isFromReport) } ?? true)
    }

    @Test mutating func aLabelStopsTheReport() throws {
        let planner = source(reports(low)).planner(), first = try #require(topicIDs(planner).first), item = try #require(planner.plan().items.first { $0.activity.topicID == first })
        func reason(_ reports: ExamReports) -> WeekReasons.Reason {
            WeekReasons(mistakes: MistakeLog(), lessonTopics: .init(syllabus), now: noon(5), areas: ReportAreas(reports, on: noon(5).localDay, before: noon(5).localDay)).reason(for: item, strengths(), goal: nil, canCheck: true)
        }
        #expect(reason(reports(low)) == .init(text: item.why, isNeeded: true))
        #expect(!reason(ExamReports()).isNeeded, "the report was deleted")
        answer(first, 1...5, right: true, noon(4))
        #expect(!topicIDs(source(reports(low)).planner()).contains(first) && !reason(reports(low)).isNeeded)
        // Each topic in both areas has a label now.
        for topic in syllabus.topics where topic.parentID == nil && [5, 9].contains(area(topic.id)) && topic.id != first { answer(topic.id, 1...5, right: true, noon(4)) }
        #expect(topicIDs(source(reports(low)).planner()).isEmpty)
    }

    @Test func todaysPlanDoesNotFollowTodaysImport() {
        let plain = source(ExamReports()).planner().plan()
        var new = low
        new.imported = noon(5).localDay
        #expect(source(reports(new)).planner().plan() == plain && source(reports(new), at: noon(6)).planner().plan() != source(ExamReports(), at: noon(6)).planner().plan())
    }

    /// The upper bound, with all topics and with only a few.
    @Test func reportsGetAtMostHalfOfTheQuestionsThereAre() throws {
        let weak: Set = [2, 5, 7], areas = ReportAreas(reports(report(areas: [2: (2, 20), 5: (2, 20), 7: (2, 20), 1: (19, 20)])), on: noon(5).localDay)
        func questions(_ topics: [String]) -> [String] {
            let bank = QuestionBank(BankSnapshot(questions: topics.map { sum("\($0).1", topic: $0) }))
            return CheckUp.questions(strengths(), syllabus, bank, at: noon(5), areas: areas).map(\.topicID)
        }
        func count(_ topics: some Sequence<String>) -> Int { topics.count { weak.contains(area($0)!) } }
        let all = syllabus.topics.filter { $0.parentID == nil }.map(\.id), inWeak = all.filter { weak.contains(area($0)!) }, others = all.filter { !weak.contains(area($0)!) }
        #expect(count(questions(all)) == 5)
        #expect(count(questions(inWeak + others.prefix(6))) == 5, "also when most topics are in weak areas")

        // Six topics in one section, four of them weak. All are asked, as without a report, but only three go first.
        let category = Dictionary(uniqueKeysWithValues: syllabus.categories.map { ($0.id, $0.section) })
        let inSection = { (topic: String) in category[self.category(topic)] == category[self.category(inWeak[0])] }
        let six = Array(inWeak.filter(inSection).prefix(4) + others.filter(inSection).prefix(2)), asked = questions(six)
        try #require(six.count == 6)
        #expect(Set(asked) == Set(six) && count(asked.prefix(5)) == 3)
    }

    @Test func theCheckUpAsksAboutWeakAreasForAtMostHalf() throws {
        let bank = QuestionBank(bank), strengths = strengths(), areas = ReportAreas(reports(low), on: noon(5).localDay)
        func questions(_ areas: ReportAreas) -> [BankQuestion] { CheckUp.questions(strengths, syllabus, bank, at: noon(5), areas: areas) }
        let plain = questions(ReportAreas()), steered = questions(areas), section = Dictionary(uniqueKeysWithValues: syllabus.categories.map { ($0.id, $0.section) })
        func sections(_ questions: [BankQuestion]) -> [String] { questions.map { section[category($0.topicID)]! } }
        func count(_ questions: [BankQuestion]) -> Int { questions.count { [5, 9].contains(area($0.topicID)) } }
        #expect(sections(plain) == sections(steered) && count(steered) > count(plain) && Set(steered.map { category($0.topicID) }).count == 10)
        // Three areas that could fill more than half.
        let many = ReportAreas(reports(report(areas: [2: (2, 20), 5: (2, 20), 7: (2, 20), 1: (19, 20)])), on: noon(5).localDay)
        let chosen = questions(many)
        #expect(chosen.count == 10 && Set(chosen.map(\.topicID)).count == 10 && Set(chosen.compactMap { area($0.topicID) }).isSuperset(of: [2, 5, 7]))

        let first = try #require(CheckUp.area(areas, strengths, bank, at: noon(5)))
        #expect(first.number == 5 && steered.contains { area($0.topicID) == 5 } && CheckUp.area(ReportAreas(), strengths, bank, at: noon(5)) == nil)
        let why = "Some topics have too few answers to tell how they’re going. It includes “Chemistry of living systems”, where you got 5 of 25 right on Trial r."
        #expect(source(reports(low)).planner().plan().items.first { $0.activity == .checkUp }?.why == why)
    }
}
