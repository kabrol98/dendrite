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
            try store.append([StudyObservation(
                id: event.id, topicID: event.topic, source: .practice, occurred: at,
                body: .attempt(try item.grade(.answer(answer))))])
        }

        let history = StudyHistory(store.snapshot().observations)
        let context = ContextSelector().select(
            startingAt: session.topic, curriculum: curriculum, history: history,
            now: moment("\(session.today)T17:00:00Z"))
        #expect(context.map(\.observationID) == session.expected_context)
        #expect(context.allSatisfy { $0.reason == .recentExposure(daysAgo: 1) && $0.edge?.predicate == "can_control" })
        let ready = ReviewQueue(history: history).pending.filter { $0.isReady(at: moment("\(session.today)T17:00:00Z")) }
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

    /// Two moments in one zone use the days they were given. Working the days out again gives the same, also when clocks change.
    @Test(arguments: ["America/New_York", "Australia/Lord_Howe", "Asia/Kathmandu", "GMT"]) func daysInOneZoneMatchTheCalendar(_ id: String) throws {
        let zone = try #require(TimeZone(identifier: id)), start = try Date("2026-01-01T00:00:00Z", strategy: .iso8601)
        let moments = (0..<400).map { StudyMoment(start + Double($0) * 79_000, in: zone) }
        for (a, b) in zip(moments, moments.dropFirst(3) + moments.prefix(3)) {
            #expect(b.days(since: a) == LocalDay(containing: b.instant, in: zone).days(since: LocalDay(containing: a.instant, in: zone)))
        }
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

@Suite struct TypedGradingTests {
    let item = try! TypedItem(
        id: "aa.asp", cardID: "f", skill: "recall", format: "typed",
        acceptedAnswers: ["Aspartic acid", "aspartate"])

    @Test(arguments: ["Aspartic acid", "ASPARTATE", "  aspartate \n"])
    func matchesAnyAcceptedAnswerIgnoringCaseAndSurroundingSpaces(_ text: String) {
        let attempt = item.grade(.answer(text))
        #expect(attempt.response == .answered(optionID: text, isCorrect: true, assistance: .none))
        #expect(attempt.cardID == "f")
    }

    @Test(arguments: ["asparagine", "asparticacid", ""])
    func recordsANonMatchAsWrong(_ text: String) {
        let attempt = item.grade(.answer(text, assistance: .hint), confidence: .high)
        #expect(attempt.response == .answered(optionID: text, isCorrect: false, assistance: .hint))
        #expect(attempt.confidence == .high)
    }

    @Test func keepsSkipsAndRevealsApart() {
        #expect(item.grade(.skip).response == .skipped)
        #expect(item.grade(.reveal).response == .revealed)
    }

    @Test(arguments: [[], ["D", " "]]) func rejectsMissingAnswers(_ answers: [String]) {
        #expect(throws: GradingError.missingAcceptedAnswer) {
            try TypedItem(id: "q", skill: "s", format: "f", acceptedAnswers: answers)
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
            StudyObservation(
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

    @Test(arguments: [london, kolkata]) func changingTimeZoneIsNotADelay(_ zone: TimeZone) {
        // 20:00 in New York, then two minutes later with the clock on another zone's next day.
        let miss = attempt("1", wrong, moment("2026-12-02T01:00:00Z"))
        func evidence(_ at: StudyMoment) -> Evidence? {
            StudyHistory([miss, attempt("2", right, at)]).entries.last?.evidence
        }
        #expect(evidence(moment("2026-12-02T01:02:00Z", in: zone)) == .sameDayRepeat)
        #expect(evidence(moment("2026-12-03T01:02:00Z", in: zone)) == .delayedIndependentAnswer)
        // An unknown zone leaves only the stored days to compare.
        let unknown = StudyMoment(
            millisecondsSince1970: miss.occurred.millisecondsSince1970 + 120_000, timeZoneID: "Nowhere/Else",
            localDay: LocalDay("2026-12-02")!)
        #expect(evidence(unknown) == .delayedIndependentAnswer)
    }

    @Test func evidenceFollowsTheLogNotTheClock() {
        // The second answer was logged after the clock was corrected.
        let history = StudyHistory([
            attempt("ahead", right, noon(20)), attempt("today", right, noon(1)), attempt("next", right, noon(2)),
        ])
        #expect(history.entries.map(\.observation.id) == ["today", "next", "ahead"])
        #expect(history.entries.map(\.evidence) == [.sameDayRepeat, .delayedIndependentAnswer, .independentAnswer])
        #expect(history.reviews.isEmpty)
    }

    @Test func backdatedEntriesSortByOccurredTime() {
        let history = StudyHistory([
            exposure("logged first", "translation", noon(3)), exposure("backdated", "translation", noon(1)),
        ])
        #expect(history.entries.map(\.observation.id) == ["backdated", "logged first"])
    }

    @Test func aWrongAnswerWithAHintIsAnError() {
        let response = AttemptResponse.answered(optionID: "no", isCorrect: false, assistance: .hint)
        #expect(response.isError)
        #expect(StudyHistory([attempt("1", response, noon(1))]).entries.map(\.evidence) == [.assistedPractice])
    }

    @Test func correctionsReplaceAndRetractionsRemove() {
        var log = [attempt("1", wrong, noon(1)), attempt("2", right, noon(2))]
        #expect(StudyHistory(log).estimates["amino_acids"]?.independent == Tally(correct: 0, total: 1))

        log.append(attempt("3", right, noon(1), corrects: "1"))
        #expect(StudyHistory(log).entries.map(\.observation.id) == ["3", "2"])
        #expect(StudyHistory(log).estimates["amino_acids"]?.independent == Tally(correct: 1, total: 1))

        // Correcting a correction. With the first answer gone, "2" becomes the first answer.
        log.append(StudyObservation(
            id: "4", topicID: "amino_acids", source: .studentLog, occurred: noon(3), body: .retraction,
            corrects: "3"))
        #expect(StudyHistory(log).entries.map(\.observation.id) == ["2"])
        #expect(StudyHistory(log).entries.first?.evidence == .independentAnswer)
    }
}

@Suite struct ContextTests {
    func select(
        _ log: [StudyObservation], from topic: String = "translation", now: StudyMoment = noon(30),
        _ configure: (inout ContextSelector) -> Void = { _ in }
    ) -> [ContextItem] {
        var selector = ContextSelector()
        configure(&selector)
        return selector.select(
            startingAt: topic, curriculum: sampleCurriculum, history: StudyHistory(log), now: now)
    }

    @Test func ranksErrorsThenAttemptsThenExposureAndCapsAtThree() {
        let log = [
            attempt("old error", item: "a", wrong, noon(1), confidence: .high),
            attempt("older", item: "b", right, noon(27)),
            attempt("newer", item: "c", hinted, noon(28)),
            exposure("seen", "translation", noon(29)),
        ]
        let items = select(log) { $0.limit = 10 }
        #expect(items.map(\.observationID) == ["old error", "newer", "seen"])
        #expect(items.map(\.reason) == [
            .unresolvedError(highConfidence: true), .priorAttempt(.assistedPractice, isCorrect: true),
            .recentExposure(daysAgo: 1),
        ])
        #expect(select(log) { $0.limit = 2 }.map(\.observationID) == ["old error", "seen"])
        #expect(select(log) { $0.limit = 1 }.map(\.observationID) == ["old error"])
        #expect(select(log) { $0.limit = -1 }.isEmpty)
    }

    @Test func resolvedAttemptsShareTheExposureWindow() {
        #expect(select([attempt("edge", right, noon(16))]).map(\.observationID) == ["edge"])
        #expect(select([attempt("stale", right, noon(15))]).isEmpty)
    }

    @Test func oldSuccessesDoNotHideYesterdaysLessons() {
        // The README's first useful outcome.
        let june = (1...3).map {
            attempt("june\($0)", topic: "transcription", item: "q\($0)", right, moment("2026-06-0\($0)T17:00:00Z"))
        }
        let lessons = [
            exposure("transcription", "transcription", noon(29)),
            exposure("translation", "translation", noon(29, 30)),
        ]
        let items = select(june + lessons, from: "gene_regulation")
        #expect(items.map(\.observationID) == ["translation", "transcription"])
        #expect(items.allSatisfy { $0.reason == .recentExposure(daysAgo: 1) })
    }

    @Test func aDeckPassDoesNotHideTheLesson() {
        func pass(missing missed: Set<Int>) -> [String] {
            let deck = (0..<40).map {
                attempt("card\($0)", item: "aa\($0)", missed.contains($0) ? wrong : right, noon(30, $0))
            }
            return select([exposure("lesson", "translation", noon(29))] + deck, now: noon(30, 50))
                .map(\.observationID)
        }
        #expect(pass(missing: []) == ["card39", "lesson"])
        #expect(pass(missing: [3, 11, 19, 27]) == ["card27", "card19", "lesson"])
    }

    @Test func onlyIndependentSuccessResolvesAnError() {
        let log = [attempt("miss", wrong, noon(1)), attempt("hint", hinted, noon(2))]
        #expect(select(log).map(\.observationID) == ["miss"])
        let resolved = select(log + [attempt("solo", right, noon(3))], now: noon(4))
        #expect(resolved.map(\.reason) == [.priorAttempt(.delayedIndependentAnswer, isCorrect: true)])
    }

    @Test func errorsResolveInLogOrderAfterAClockChange() {
        let ahead = moment("2027-03-01T17:00:00Z")
        // Successes and misses logged with the clock ahead, before and after real ones.
        #expect(select([attempt("1", right, ahead), attempt("2", wrong, noon(29))]).map(\.reason)
            == [.unresolvedError(highConfidence: false)])
        #expect(select([attempt("1", wrong, ahead), attempt("2", right, noon(29))]).map(\.observationID) == ["2"])
        #expect(select([attempt("1", wrong, noon(28)), attempt("2", right, ahead)]).isEmpty)
        #expect(select([attempt("1", wrong, ahead)]).map(\.observationID) == ["1"])
    }

    @Test func exposureRecencyUsesTheOccurredTime() {
        let items = select([
            exposure("recent", "translation", noon(29)), exposure("backdated", "translation", noon(20)),
        ])
        #expect(items.map(\.observationID) == ["recent"])
    }

    @Test(arguments: ["America/New_York", "Nowhere/Else"])
    func travelWestNeverPutsAnExposureInTheFuture(_ zoneID: String) {
        // Studied on the 30th in Tokyo. An hour later it is still the 29th in New York.
        let studied = moment("2026-12-30T01:00:00Z", in: tokyo)
        let now = StudyMoment(
            millisecondsSince1970: studied.millisecondsSince1970 + 3_600_000, timeZoneID: zoneID,
            localDay: LocalDay("2026-12-29")!)
        #expect(select([exposure("e", "translation", studied)], now: now).map(\.reason)
            == [.recentExposure(daysAgo: 0)])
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
    func queue(_ log: [StudyObservation]) -> ReviewQueue { ReviewQueue(history: StudyHistory(log)) }
    func card(_ id: String, _ response: AttemptResponse, _ at: StudyMoment) -> StudyObservation {
        attempt("\(id)@\(at.millisecondsSince1970)", card: id, response, at)
    }
    let deck = ["f", "r", "x", "y", "z"]

    @Test func missReturnsAfterInterveningCardsThenNextDay() {
        let today = noon(1, 30), tomorrow = noon(2)
        var log = [card("f", wrong, noon(1))]
        for (index, expected) in ["r", "x", "y"].enumerated() {
            #expect(queue(log).nextCard(at: today, from: deck) == expected)
            log.append(card(expected, right, noon(1, index + 1)))
        }
        #expect(queue(log).nextCard(at: today, from: deck) == "f")

        log.append(card("f", right, noon(1, 4)))
        #expect(queue(log).nextCard(at: today, from: deck) == "z")
        #expect(queue(log).pending.map(\.cardID) == ["r", "x", "y", "f"])
        #expect(queue(log).pending.map(\.dueDay) == Array(repeating: tomorrow.localDay, count: 4))
        #expect(queue(log).pending.map(\.followsMiss) == [false, false, false, true])
        #expect(queue(log).nextCard(at: tomorrow, from: ["f"]) == "f")

        log.append(card("f", right, noon(2)))
        #expect(queue(log).pending.last?.dueDay == noon(5).localDay)
        #expect(queue(log).pending.last?.followsMiss == false)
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
        #expect(!pending.isReady(at: moment("2026-12-30T04:59:00Z")))
        #expect(pending.isReady(at: moment("2026-12-30T05:30:00Z")))
    }

    @Test func missedReverseCardLeavesForwardCardIntact() {
        let before = queue([card("f", right, noon(1))]).pending
        let after = queue([card("f", right, noon(1)), card("r", wrong, noon(1, 1))]).pending
        #expect(before.map(\.followsMiss) == [false])
        #expect(after.map(\.cardID) == ["f", "r"])
        #expect(after.map(\.followsMiss) == [false, true])
        #expect(after[0] == before[0])
    }

    @Test func correctingAMissClearsIt() {
        let miss = attempt("1", card: "f", wrong, noon(1))
        #expect(queue([miss]).pending.map(\.followsMiss) == [true])
        let corrected = queue([miss, attempt("2", card: "f", right, noon(1), corrects: "1")]).pending
        #expect(corrected.map(\.followsMiss) == [false])
        #expect(corrected.map(\.cardsUntilRetry) == [nil])
        #expect(corrected.map(\.reasonObservationID) == ["2"])
    }

    @Test func clockChangesDoNotBreakScheduling() {
        // The miss is logged with the clock months ahead, the rest after it is corrected.
        let ahead = moment("2027-03-01T17:00:00Z")
        var log = [card("f", wrong, ahead)]
        #expect(queue(log).pending[0].isReady(at: noon(1)))
        log += ["r", "x", "y"].enumerated().map { card($1, right, noon(1, $0)) }
        #expect(queue(log).pending.map(\.cardsUntilRetry) == [0, nil, nil, nil])

        log.append(card("f", right, noon(1, 4)))
        #expect(queue(log).pending.last?.dueDay == noon(2).localDay)
        #expect(queue(log).pending.last?.cardsUntilRetry == nil)
        #expect(queue(log).pending.last?.isReady(at: noon(1, 5)) == false)
        log.append(card("f", right, noon(2)))
        #expect(queue(log).pending.last?.followsMiss == false)

        // A success dated in the future does not hide a later miss.
        #expect(queue([card("f", right, ahead), card("f", wrong, noon(1))]).pending.map(\.followsMiss) == [true])
    }

    @Test func aCorrectionKeepsItsPlaceAmongReviews() {
        let log = [
            attempt("1", card: "f", .skipped, noon(1)), attempt("2", card: "f", right, noon(1, 1)),
            attempt("3", card: "f", wrong, noon(1, 2), corrects: "1"),
        ]
        #expect(StudyHistory(log).reviews.map(\.observationID) == ["3", "2"])
        #expect(queue(log).pending.map(\.cardsUntilRetry) == [nil])
    }

    @Test(arguments: [london, kolkata]) func changingTimeZoneDoesNotClearOrOpenTheCheck(_ zone: TimeZone) {
        let log = [
            card("f", wrong, moment("2026-12-02T01:00:00Z")),
            card("f", right, moment("2026-12-02T01:02:00Z", in: zone)),
        ]
        #expect(queue(log).pending.count == 1)
        #expect(queue(log).nextCard(at: moment("2026-12-02T01:03:00Z", in: zone), from: ["f"]) == nil)
        let tomorrow = moment("2026-12-03T01:00:00Z", in: zone)
        #expect(queue(log).nextCard(at: tomorrow, from: ["f"]) == "f")
        let passed = queue(log + [card("f", right, tomorrow)]).pending
        #expect(passed.map(\.followsMiss) == [false])
        #expect(passed.map(\.dueDay) == [tomorrow.localDay.adding(days: 3)])
    }

    @Test func daysUntilDueAgreesWithBeingReady() {
        // Answered late in the evening in New York, then opened in Tokyo, where it is already the next day.
        let pending = queue([card("f", right, moment("2026-12-02T01:00:00Z"))]).pending[0]
        for (now, days) in [
            (moment("2026-12-02T01:30:00Z"), 1), (moment("2026-12-02T01:30:00Z", in: tokyo), 1),
            (moment("2026-12-02T16:00:00Z", in: tokyo), 0), (noon(5), 0), (moment("2026-11-20T17:00:00Z"), 0),
        ] {
            #expect(pending.daysUntilDue(at: now) == days)
            #expect(pending.isReady(at: now) == (days == 0))
        }
        #expect(pending.intervalDays == 1 && pending.daysWaited(at: moment("2026-11-20T17:00:00Z")) < 0)
    }

    @Test func extraPracticeDoesNotRestartTheWait() {
        let log = [card("f", right, noon(1)), card("f", right, noon(2)), card("f", right, noon(3))]
        let pending = queue(log).pending[0]
        #expect(pending.intervalDays == 3 && pending.daysWaited(at: noon(4)) == 2 && pending.daysUntilDue(at: noon(4)) == 1)
    }

    @Test func pendingIsLeastRecentlyReviewedFirst() {
        let log = [card("f", wrong, noon(1)), card("x", wrong, noon(1, 1)), card("r", wrong, noon(1, 2)),
                   card("f", wrong, noon(1, 3))]
        #expect(queue(log).pending.map(\.cardID) == ["x", "r", "f"])
        #expect(queue(log).nextCard(at: noon(2), from: deck) == "x")
    }

    @Test func nextCardStaysWithinTheRequestedCards() {
        let log = [card("f", wrong, noon(1)), card("r", wrong, noon(1, 1)), card("x", right, noon(1, 2))]
        #expect(queue(log).nextCard(at: noon(2), from: ["x", "r", "y"]) == "r")
        #expect(queue(log).nextCard(at: noon(2), from: ["x", "y"]) == "x")
        #expect(queue(log).nextCard(at: noon(2), from: ["y"]) == "y")
        #expect(queue(log).nextCard(at: noon(1, 3), from: ["x"]) == nil)
    }

    @Test func schedulerIsReplaceable() {
        struct Weekly: ReviewScheduler {
            func plan(for history: [Review]) -> ReviewPlan? {
                ReviewPlan(anchor: history.last!.moment, dueAfterDays: 7)
            }
        }
        let history = StudyHistory([card("f", right, noon(1))])
        #expect(ReviewQueue(history: history, scheduler: Weekly()).pending.map(\.dueDay) == [noon(8).localDay])
        #expect(ReviewQueue(history: StudyHistory([card("f", wrong, noon(1))]),
                            scheduler: IntervalScheduler(interveningCards: 1)).pending[0].cardsUntilRetry == 1)
    }
}

@Suite struct IntervalTests {
    let start = noon(1)

    /// Noon in New York `days` after 1 December 2026, across month ends and clock changes.
    func day(_ days: Int, _ minute: Int = 0) -> StudyMoment {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let date = calendar.date(byAdding: .day, value: days, to: start.instant)!
        return StudyMoment(date.addingTimeInterval(Double(minute) * 60), in: newYork)
    }
    func card(_ id: String, _ response: AttemptResponse, _ at: StudyMoment) -> StudyObservation {
        attempt("\(id)@\(at.millisecondsSince1970)", card: id, response, at)
    }
    func queue(_ log: [StudyObservation]) -> ReviewQueue { ReviewQueue(history: StudyHistory(log)) }
    /// Days after 1 December that the only card in the log is due.
    func due(_ log: [StudyObservation]) -> Int? { queue(log).pending.first?.dueDay.days(since: start.localDay) }
    func successes(_ days: Int...) -> [StudyObservation] { days.map { card("f", right, day($0)) } }

    @Test func successesWhenDueWalkTheIntervalsThenRepeatTheLast() {
        var log: [StudyObservation] = [], today = 0
        for interval in [1, 3, 7, 14, 30, 30, 30, 30] {
            log.append(card("f", right, day(today)))
            let review = queue(log).pending[0]
            #expect(!review.followsMiss)
            #expect(review.reasonObservationID == log.last?.id)
            #expect(!review.isReady(at: day(today + interval - 1)))
            #expect(review.isReady(at: day(today + interval)))
            today += interval
            #expect(due(log) == today)
        }
    }

    @Test func anEarlySuccessChangesNothing() {
        let log = successes(0, 1)  // Next due on day 4.
        #expect(due(log) == 4)
        #expect(due(log + successes(1, 2, 3)) == 4)
        #expect(due(log + successes(2, 4)) == 11)
        #expect(due(successes(0, 0)) == 1)
    }

    @Test func aLateSuccessCountsFromTheDayItWasGiven() {
        #expect(due(successes(0, 1, 20)) == 27)
        #expect(due(successes(0, 60)) == 63)
    }

    @Test(arguments: [wrong, hinted, afterReveal, .skipped, .revealed])
    func aMissRestartsTheSpacing(_ response: AttemptResponse) {
        // Missed when due on day 11, and missed early on day 9.
        for missDay in [11, 9] {
            var log = successes(0, 1, 4) + [card("f", response, day(missDay))]
            let review = queue(log).pending[0]
            #expect(review.followsMiss)
            #expect(review.reasonObservationID == log.last?.id)
            #expect(review.cardsUntilRetry == 3)
            #expect(due(log) == missDay + 1)
            log.append(card("f", right, day(missDay, 5)))  // The same-day retry.
            #expect(queue(log).pending[0].followsMiss)
            #expect(due(log) == missDay + 1)
            var today = missDay + 1
            for interval in [3, 7, 14, 30] {
                log.append(card("f", right, day(today)))
                today += interval
                #expect(due(log) == today)
                #expect(!queue(log).pending[0].followsMiss)
                #expect(queue(log).pending[0].reasonObservationID == log.last?.id)
            }
        }
    }

    @Test func readyRetriesComeBeforeADueBacklog() {
        let backlog = (0..<10).map { "b\($0)" }
        let deck = backlog + ["new"]
        var log = backlog.enumerated().map { card($1, right, day(0, $0)) }
        log.append(card("b0", wrong, day(1)))
        for (index, expected) in ["b1", "b2", "b3", "b0", "b4"].enumerated() {
            let now = day(1, index + 1)
            #expect(queue(log).nextCard(at: now, from: deck) == expected)
            log.append(card(expected, right, now))
        }
        #expect(queue(log).nextCard(at: day(1, 9), from: ["new", "b9"]) == "b9")
    }

    @Test func aMissFromAnEarlierDayKeepsItsPlaceAmongDueReviews() {
        let log = [card("a", right, day(0)), card("m", wrong, day(0, 1))]
            + ["x", "y", "z"].enumerated().map { card($1, right, day(0, $0 + 2)) }
        #expect(queue(log).nextCard(at: day(0, 9), from: ["a", "m"]) == "m")
        #expect(queue(log).nextCard(at: day(1), from: ["a", "m"]) == "a")
    }

    @Test func directionsAreScheduledSeparately() {
        let log = [
            card("f", right, day(0)), card("r", right, day(0, 1)),
            card("f", right, day(1)), card("r", wrong, day(1, 1)),
        ]
        let pending = queue(log).pending
        #expect(pending.map(\.cardID) == ["f", "r"])
        #expect(pending.map(\.dueDay) == [day(4).localDay, day(2).localDay])
        #expect(pending.map(\.followsMiss) == [false, true])
    }

    @Test func theWholeAminoAcidDeckReturnsTheNextDay() throws {
        struct Deck: Decodable {
            struct Card: Decodable { let id: String }
            let cards: [Card]
        }
        let deck: Deck = try FixtureTests.load("curriculum/amino_acids.json")
        let ids = deck.cards.map(\.id)
        #expect(ids.count == 40)
        var log: [StudyObservation] = []
        for today in [0, 1] {
            var seen: [String] = []
            while seen.count <= ids.count, let next = queue(log).nextCard(at: day(today, seen.count), from: ids) {
                log.append(card(next, right, day(today, seen.count)))
                seen.append(next)
            }
            #expect(seen == ids)
        }
        #expect(queue(log).nextCard(at: day(3), from: ids) == nil)
    }

    @Test func correctionsAndDeletionsRecomputeTheSchedule() throws {
        let log = successes(0, 1, 4)
        #expect(due(log) == 11)
        // Correcting the middle answer to a miss leaves day 4 as the passed next-day check.
        let correction = attempt("fix", card: "f", wrong, day(1), corrects: log[1].id)
        #expect(due(log + [correction]) == 7)
        let retraction = StudyObservation(
            id: "gone", topicID: "amino_acids", source: .practice, occurred: day(4), body: .retraction,
            corrects: log[2].id)
        #expect(due(log + [retraction]) == 4)

        let store = InMemoryStudyStore()
        try store.saveCurriculum(sampleCurriculum)
        try store.saveCards(sampleCards)
        try store.append(log)
        try store.deleteObservation(id: log[1].id)
        #expect(due(store.snapshot().observations) == 7)
        for id in [log[0].id, log[2].id] { try store.deleteObservation(id: id) }
        #expect(queue(store.snapshot().observations).nextCard(at: day(4), from: ["f"]) == "f")
        #expect(queue(store.snapshot().observations).pending.isEmpty)
    }

    @Test func aClockSetAheadCannotStrandARoutineReview() {
        // First success logged three months ahead, then the clock is corrected.
        var log = successes(90)
        #expect(queue(log).nextCard(at: day(0), from: ["f"]) == "f")
        log += successes(0)
        #expect(due(log) == 1)
        #expect(!queue(log).pending[0].isReady(at: day(0, 1)))
        #expect(due(log + successes(1)) == 4)

        // The same midway. The answer after the correction restarts the count, not the interval.
        log = successes(0, 1, 4, 90)
        #expect(queue(log).pending[0].isReady(at: day(11)))
        #expect(due(log + successes(11)) == 25)
        #expect(due(log + successes(11, 25)) == 55)
    }

    @Test(arguments: [london, kolkata, tokyo]) func travelAloneIsNotADay(_ zone: TimeZone) {
        // 20:00 in New York is already the next local day in each zone.
        let first = card("f", right, moment("2026-12-02T01:00:00Z"))
        let landed = moment("2026-12-02T01:02:00Z", in: zone)
        #expect(landed.localDay.days(since: first.occurred.localDay) == 1)
        #expect(!queue([first]).pending[0].isReady(at: landed))

        let log = [first, card("f", right, landed)]
        #expect(!queue(log).pending[0].isReady(at: moment("2026-12-02T01:03:00Z", in: zone)))
        let tomorrow = moment("2026-12-03T01:00:00Z", in: zone)
        #expect(queue(log).pending[0].isReady(at: tomorrow))
        let passed = queue(log + [card("f", right, tomorrow)]).pending[0]
        #expect(passed.dueDay == tomorrow.localDay.adding(days: 3))
        #expect(!passed.isReady(at: moment("2026-12-05T01:00:00Z", in: zone)))
        #expect(passed.isReady(at: moment("2026-12-06T01:00:00Z", in: zone)))
    }

    @Test func intervalsAreConfigurable() {
        func due(_ intervals: [Int], _ log: [StudyObservation]) -> LocalDay? {
            ReviewQueue(history: StudyHistory(log), scheduler: IntervalScheduler(intervalDays: intervals))
                .pending.first?.dueDay
        }
        #expect(due([2, 5], successes(0)) == day(2).localDay)
        #expect(due([2, 5], successes(0, 2, 7)) == day(12).localDay)
        #expect(due([2, 5], [card("f", wrong, day(0))]) == day(2).localDay)
        // Unusable values fall back to one day.
        #expect(due([], successes(0, 1)) == day(2).localDay)
        #expect(due([0, -4], successes(0, 1)) == day(2).localDay)
    }
}

/// Self-ratings follow the typed cards' intervals, in a queue of their own.
@Suite struct SelfRatingTests {
    func rating(_ item: String, _ grade: SelfGrade, _ at: StudyMoment, corrects: String? = nil) -> StudyObservation {
        StudyObservation(
            id: "\(item)@\(at.millisecondsSince1970)\(corrects ?? "")", topicID: "amino_acids", source: .practice,
            occurred: at, body: .drawingSelfGrade(itemID: item, grade: grade), corrects: corrects)
    }
    func queue(_ log: [StudyObservation]) -> ReviewQueue {
        ReviewQueue(reviews: StudyHistory(log).selfRatings.map(\.review))
    }
    let deck = ["a", "b", "c", "d", "e"]

    @Test func storedValuesNeverChange() {
        #expect(SelfGrade.allCases.map(\.rawValue) == ["missed", "partial", "matched"])
    }

    @Test func gotItWhenDueWalksTheTypedIntervals() {
        var log: [StudyObservation] = [], at = noon(1)
        for interval in [1, 3, 7, 14, 30, 30] {
            log.append(rating("a", .matched, at))
            let review = queue(log).pending[0]
            #expect(review.intervalDays == interval && review.daysUntilDue(at: at) == interval && !review.followsMiss)
            // Rated again early, nothing moves.
            let early = queue(log + [rating("a", .matched, StudyMoment(at.instant + 60, in: newYork))]).pending[0]
            #expect(early.dueDay == review.dueDay && early.intervalDays == interval)
            at = StudyMoment(at.instant + Double(interval) * 86_400, in: newYork)
        }
    }

    @Test(arguments: [SelfGrade.partial, .missed]) func anythingElseReturnsTomorrowAndStartsOver(_ grade: SelfGrade) {
        // Due on the 12th, and rated both when due and early.
        for day in [12, 7] {
            var log = [rating("a", .matched, noon(1)), rating("a", .matched, noon(2)), rating("a", .matched, noon(5)), rating("a", grade, noon(day))]
            let review = queue(log).pending[0]
            #expect(review.followsMiss && review.dueDay == noon(day + 1).localDay && review.reasonObservationID == log.last?.id)
            #expect(review.cardsUntilRetry == (grade == .missed ? 3 : nil))
            #expect(review.isOffered(at: noon(day, 1)) == (grade == .missed))
            log.append(rating("a", .matched, noon(day + 1)))
            #expect(queue(log).pending[0].dueDay == noon(day + 4).localDay)
        }
    }

    @Test func aMissReturnsAfterThreeOthersAndAgainTomorrow() {
        var log = [rating("a", .missed, noon(1))]
        for (index, expected) in ["b", "c", "d"].enumerated() {
            #expect(queue(log).nextCard(at: noon(1, 9), from: deck) == expected)
            log.append(rating(expected, .partial, noon(1, index + 1)))
        }
        #expect(queue(log).nextCard(at: noon(1, 9), from: deck) == "a", "before the one never drawn")
        log.append(rating("a", .matched, noon(1, 5)))
        #expect(queue(log).nextCard(at: noon(1, 9), from: deck) == "e")
        #expect(queue(log).offeredCardIDs(at: noon(1, 9), from: deck) == ["e"])
        #expect(Set(queue(log).offeredCardIDs(at: noon(2), from: deck)) == Set(deck))
    }

    @Test func ratingsAndTypedCardsDoNotMix() {
        let typed = [attempt("1", card: "f", wrong, noon(1))]
        let ratings = [rating("a", .missed, noon(1, 1))] + ["b", "c", "d"].map { rating($0, .matched, noon(1, 2)) }
        let mixed = StudyHistory(typed + ratings)
        #expect(ReviewQueue(history: mixed).pending == ReviewQueue(history: StudyHistory(typed)).pending)
        #expect(queue(typed + ratings).pending == queue(ratings).pending)
        #expect(mixed.estimates["amino_acids"]?.independent == Tally(correct: 0, total: 1))
    }

    @Test func correctionsApply() {
        let miss = rating("a", .missed, noon(1))
        #expect(queue([miss, rating("a", .matched, noon(1), corrects: miss.id)]).pending.map(\.followsMiss) == [false])
    }
}
