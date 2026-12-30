import DendriteCore
import Foundation
import Testing

@Suite struct FixtureTests {
    struct Graph: Decodable { let topics: [String]; let edges: [[String]] }
    struct Session: Decodable {
        struct Event: Decodable {
            let id, day, type, topic: String
            let prompt, answer, key: String?
        }
        let today, topic: String
        let events: [Event]
        let expected_context, expected_review: [String]
    }

    static func load<T: Decodable>(_ path: String) throws -> T {
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appending(path: path)))
    }

    @Test func sessionFixtureYieldsExpectedContextAndReview() throws {
        let graph: Graph = try Self.load("curriculum/sample.json")
        let session: Session = try Self.load("fixtures/session.json")
        let curriculum = Curriculum(
            topics: graph.topics.map { Topic(id: $0) },
            edges: graph.edges.map { TopicEdge(from: $0[0], predicate: $0[1], to: $0[2]) })
        let store = InMemoryStudyStore()
        try store.saveCurriculum(curriculum)
        for event in session.events {
            let at = moment("\(event.day)T17:00:00Z")
            guard event.type == "attempt" else {
                try store.append([exposure(event.id, event.topic, at)])
                continue
            }
            let prompt = try #require(event.prompt), answer = try #require(event.answer)
            let key = try #require(event.key)
            try store.saveCards([
                ReviewCard(id: prompt, topicID: event.topic, direction: .forward, skill: "code_to_name")
            ])
            let item = try ObjectiveItem(
                id: prompt, cardID: prompt, skill: "code_to_name", format: "choice",
                optionIDs: [answer, key], keyID: key)
            try store.append([Observation(
                id: event.id, topicID: event.topic, source: .practice, occurred: at,
                body: .attempt(try item.grade(.answer(answer))))])
        }

        let history = StudyHistory(store.snapshot().observations)
        let context = ContextSelector().select(
            startingAt: session.topic, curriculum: curriculum, history: history,
            now: moment("\(session.today)T17:00:00Z"))
        #expect(context.map(\.observationID) == session.expected_context)
        #expect(context.allSatisfy { $0.reason == .recentExposure(daysAgo: 1) && $0.edge?.predicate == "can_control" })
        let ready = ReviewQueue(history: history).pending.filter { $0.isReady(on: LocalDay(session.today)!) }
        #expect(ready.map(\.reasonObservationID) == session.expected_review)
    }
}

@Suite struct DayTests {
    @Test func sameInstantFallsOnDifferentLocalDays() {
        let iso = "2026-12-30T03:30:00Z"
        #expect(moment(iso).localDay.description == "2026-12-29")
        #expect(moment(iso, in: tokyo).localDay.description == "2026-12-30")
        #expect(moment(iso).instant == moment(iso, in: tokyo).instant)
    }

    @Test func daysFollowTheCalendarNotElapsedHours() {
        // The US clocks went forward on 8 March 2026, making that day 23 hours long.
        #expect(moment("2026-03-08T04:59:00Z").localDay == LocalDay("2026-03-07"))
        #expect(moment("2026-03-09T03:59:00Z").localDay == LocalDay("2026-03-08"))
        #expect(moment("2026-03-09T04:00:00Z").localDay == LocalDay("2026-03-09"))
        #expect(LocalDay("2026-12-31")!.adding(days: 1) == LocalDay("2027-01-01"))
        #expect(LocalDay("1969-12-31")!.days(since: LocalDay("1970-01-01")!) == -1)
    }

    @Test(arguments: ["2026-02-30", "2026-1-05", "", "2026-12", "x-y-z"])
    func rejectsInvalidDays(_ text: String) { #expect(LocalDay(text) == nil) }
}

@Suite struct GradingTests {
    let item = try! ObjectiveItem(
        id: "q", skill: "recall", format: "choice", optionIDs: ["yes", "no"], keyID: "yes")

    @Test func gradesAgainstTheKey() throws {
        #expect(try item.grade(.answer("yes")).response == right)
        #expect(try item.grade(.answer("no")).response == wrong)
    }

    @Test func onlyUnassistedCorrectAnswersAreSuccess() throws {
        #expect(try item.grade(.answer("yes")).response.isIndependentSuccess)
        for submission in [
            Submission.answer("yes", assistance: .hint), .answer("yes", assistance: .afterReveal),
            .answer("no"), .skip, .reveal,
        ] {
            #expect(try !item.grade(submission).response.isIndependentSuccess)
        }
    }

    @Test func rejectsMalformedItemsAndAnswers() {
        #expect(throws: GradingError.unknownOption("maybe")) { try item.grade(.answer("maybe")) }
        #expect(throws: GradingError.keyNotAnOption("c")) {
            try ObjectiveItem(id: "q", skill: "s", format: "f", optionIDs: ["a"], keyID: "c")
        }
        #expect(throws: GradingError.duplicateOptions) {
            try ObjectiveItem(id: "q", skill: "s", format: "f", optionIDs: ["a", "a"], keyID: "a")
        }
    }
}

@Suite struct HistoryTests {
    @Test func keepsEvidenceKindsDistinct() {
        let history = StudyHistory([
            exposure("1", "amino_acids", noon(1)),
            attempt("2", item: "skipped-first", .skipped, noon(1, 1)),
            attempt("3", item: "skipped-first", right, noon(1, 2)),
            attempt("4", item: "skipped-first", right, noon(1, 3)),
            attempt("5", item: "skipped-first", wrong, noon(2)),
            attempt("6", item: "helped", hinted, noon(2, 1)),
            attempt("7", item: "helped", afterReveal, noon(2, 2)),
            attempt("8", item: "shown", .revealed, noon(2, 3)),
            attempt("9", item: "shown", right, noon(2, 4)),
            Observation(
                id: "10", topicID: "amino_acids", source: .practice, occurred: noon(3),
                body: .drawingSelfGrade(itemID: "asp", grade: .matched)),
        ])
        #expect(history.entries.map(\.evidence) == [
            .exposure, .unscored, .independentAnswer, .sameDayRepeat, .delayedIndependentAnswer,
            .assistedPractice, .assistedPractice, .unscored, .sameDayRepeat, .drawingSelfGrade,
        ])
        let estimate = history.estimates["amino_acids"]
        #expect(estimate?.independent == Tally(correct: 1, total: 1))
        #expect(estimate?.delayed == Tally(correct: 0, total: 1))
        #expect(estimate?.assisted == 2)
        #expect(estimate?.unscored == 2)
        #expect(estimate?.drawingSelfGrades == 1)
        #expect(estimate?.firstDay == noon(1).localDay)
        #expect(estimate?.lastDay == noon(3).localDay)
        #expect(history.estimates["translation"] == nil)
        #expect(Tally().accuracy == nil)
    }

    @Test func delayUsesTheDayRecordedAtStudyTime() {
        // Two hours apart across New York midnight, then the same instants seen from Tokyo.
        let late = "2026-12-30T04:00:00Z", early = "2026-12-30T06:00:00Z"
        func evidence(_ zone: TimeZone) -> Evidence? {
            StudyHistory([
                attempt("1", right, moment(late, in: zone)), attempt("2", right, moment(early, in: zone)),
            ]).entries.last?.evidence
        }
        #expect(evidence(newYork) == .delayedIndependentAnswer)
        #expect(evidence(tokyo) == .sameDayRepeat)
    }

    @Test func correctionsReplaceAndRetractionsRemove() {
        var log = [attempt("1", wrong, noon(1)), attempt("2", right, noon(2))]
        #expect(StudyHistory(log).estimates["amino_acids"]?.independent == Tally(correct: 0, total: 1))

        log.append(attempt("3", right, noon(1), corrects: "1"))
        #expect(StudyHistory(log).entries.map(\.observation.id) == ["3", "2"])
        #expect(StudyHistory(log).estimates["amino_acids"]?.independent == Tally(correct: 1, total: 1))

        // Correcting a correction. With the first answer gone, "2" becomes the first answer.
        log.append(Observation(
            id: "4", topicID: "amino_acids", source: .studentLog, occurred: noon(3), body: .retraction,
            corrects: "3"))
        #expect(StudyHistory(log).entries.map(\.observation.id) == ["2"])
        #expect(StudyHistory(log).entries.first?.evidence == .independentAnswer)
    }
}

@Suite struct ContextTests {
    func select(
        _ log: [Observation], from topic: String = "translation", now: StudyMoment = noon(30),
        _ configure: (inout ContextSelector) -> Void = { _ in }
    ) -> [ContextItem] {
        var selector = ContextSelector()
        configure(&selector)
        return selector.select(
            startingAt: topic, curriculum: sampleCurriculum, history: StudyHistory(log), now: now)
    }

    @Test func ranksErrorsThenAttemptsThenExposureAndCapsAtThree() {
        let log = [
            attempt("error", item: "a", wrong, noon(1), confidence: .high),
            attempt("old", item: "b", right, noon(2)),
            attempt("new", item: "c", hinted, noon(3)),
            exposure("seen", "translation", noon(29)),
        ]
        let items = select(log) { $0.limit = 10 }
        #expect(items.map(\.observationID) == ["error", "new", "old"])
        #expect(items.map(\.reason) == [
            .unresolvedError(highConfidence: true), .priorAttempt(.assistedPractice, isCorrect: true),
            .priorAttempt(.independentAnswer, isCorrect: true),
        ])
        #expect(select(log) { $0.limit = -1 }.isEmpty)
    }

    @Test func onlyIndependentSuccessResolvesAnError() {
        let log = [attempt("miss", wrong, noon(1)), attempt("hint", hinted, noon(2))]
        #expect(select(log).map(\.observationID) == ["miss"])
        let resolved = select(log + [attempt("solo", right, noon(3))])
        #expect(resolved.map(\.reason) == [.priorAttempt(.delayedIndependentAnswer, isCorrect: true)])
    }

    @Test func returnsNothingWhenNothingQualifies() {
        #expect(select([]).isEmpty)
        #expect(select([exposure("e", "translation", noon(29))], from: "unmapped").isEmpty)
        #expect(select([
            exposure("stale", "translation", noon(15)),
            exposure("future", "translation", noon(31)),
            exposure("not a neighbour", "gene_regulation", noon(29)),
            attempt("skip", item: "a", .skipped, noon(29)),
            attempt("reveal", item: "b", .revealed, noon(29)),
        ]).isEmpty)
    }

    @Test func neighbourRulesAreConfigurable() {
        let log = [exposure("own", "translation", noon(29)), exposure("incoming", "gene_regulation", noon(28))]
        #expect(select(log).map(\.observationID) == ["own"])
        let both = select(log) { $0.followsIncomingEdges = true }
        #expect(both.map(\.observationID) == ["own", "incoming"])
        #expect(both.last?.edge == sampleCurriculum.edges[1])
        #expect(select(log) { $0.includesStartingTopic = false }.isEmpty)
    }
}

@Suite struct QueueTests {
    func queue(_ log: [Observation]) -> ReviewQueue { ReviewQueue(history: StudyHistory(log)) }
    func card(_ id: String, _ response: AttemptResponse, _ at: StudyMoment) -> Observation {
        attempt("\(id)@\(at.millisecondsSince1970)", card: id, response, at)
    }
    let deck = ["f", "r", "x", "y", "z"]

    @Test func missReturnsAfterInterveningCardsThenNextDay() {
        let today = noon(1).localDay, tomorrow = noon(2).localDay
        var log = [card("f", wrong, noon(1))]
        for (index, expected) in ["r", "x", "y"].enumerated() {
            #expect(queue(log).nextCard(on: today, from: deck) == expected)
            log.append(card(expected, right, noon(1, index + 1)))
        }
        #expect(queue(log).nextCard(on: today, from: deck) == "f")

        log.append(card("f", right, noon(1, 4)))
        #expect(queue(log).nextCard(on: today, from: deck) == "z")
        #expect(queue(log).pending.map(\.dueDay) == [tomorrow])
        #expect(queue(log).nextCard(on: tomorrow, from: deck) == "f")

        log.append(card("f", right, noon(2)))
        #expect(queue(log).pending.isEmpty)
    }

    @Test(arguments: [hinted, afterReveal, .skipped, .revealed, wrong])
    func nothingButIndependentSuccessClearsTheNextDayCheck(_ response: AttemptResponse) {
        let pending = queue([card("f", wrong, noon(1)), card("f", response, noon(2))]).pending
        #expect(pending.map(\.dueDay) == [noon(3).localDay])
        #expect(pending.first?.cardsUntilRetry == 3)
    }

    @Test func nextDayCheckUsesTheLocalDay() {
        // 23:30 in New York. One hour later it is the next day there.
        let pending = queue([card("f", wrong, moment("2026-12-30T04:30:00Z"))]).pending[0]
        #expect(!pending.isReady(on: moment("2026-12-30T04:59:00Z").localDay))
        #expect(pending.isReady(on: moment("2026-12-30T05:30:00Z").localDay))
    }

    @Test func missedReverseCardLeavesForwardCardIntact() {
        let before = queue([card("f", right, noon(1))])
        #expect(before.pending.isEmpty)
        #expect(queue([card("f", right, noon(1)), card("r", wrong, noon(1, 1))]).pending.map(\.cardID) == ["r"])
    }

    @Test func correctingAMissClearsIt() {
        let miss = attempt("1", card: "f", wrong, noon(1))
        #expect(queue([miss]).pending.count == 1)
        #expect(queue([miss, attempt("2", card: "f", right, noon(1), corrects: "1")]).pending.isEmpty)
    }

    @Test func schedulerIsReplaceable() {
        struct Weekly: ReviewScheduler {
            func plan(for history: [Review]) -> ReviewPlan? {
                ReviewPlan(dueDay: history.last!.moment.localDay.adding(days: 7))
            }
        }
        let history = StudyHistory([card("f", right, noon(1))])
        #expect(ReviewQueue(history: history, scheduler: Weekly()).pending.map(\.dueDay) == [noon(8).localDay])
        #expect(ReviewQueue(history: StudyHistory([card("f", wrong, noon(1))]),
                            scheduler: RetryScheduler(interveningCards: 1)).pending[0].cardsUntilRetry == 1)
    }
}
