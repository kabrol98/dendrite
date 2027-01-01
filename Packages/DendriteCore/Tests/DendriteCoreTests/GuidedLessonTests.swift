import Foundation
import Testing
@testable import DendriteCore

private let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum/lessons").standardized

@Suite struct GuidedLessonTests {
    typealias JSON = [String: Any]
    private let library: CardLibrary
    private let files: [Data]

    init() throws {
        library = try loadLibrary()
        files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { try Data(contentsOf: $0) }
    }

    /// The excretory system lesson with one change.
    private func edited(_ change: (inout JSON) -> Void = { _ in }) throws -> Data {
        var lesson = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "excretory_system.json"))) as? JSON)
        lesson["content_status"] = "source-checked"
        change(&lesson)
        return try JSONSerialization.data(withJSONObject: lesson)
    }

    /// Changes the first step, or the question in it.
    private func step(_ change: @escaping (inout JSON) -> Void) -> (inout JSON) -> Void {
        { lesson in
            var steps = lesson["steps"] as! [JSON]
            change(&steps[0])
            lesson["steps"] = steps
        }
    }
    private func question(_ change: @escaping (inout JSON) -> Void) -> (inout JSON) -> Void {
        step { step in
            var question = step["question"] as! JSON
            change(&question)
            step["question"] = question
        }
    }

    // MARK: Files that ship

    @Test func theRealFilesLoad() throws {
        let all = try GuidedLessons(library: library, files: files, includingUnchecked: true).lessons
        #expect(all.count == files.count && all.count >= 5)
        #expect(Set(all.flatMap(\.questions).map(\.id)).count == all.map(\.questions.count).reduce(0, +))
        for lesson in all {
            #expect(lesson.questions.allSatisfy { !$0.sources.isEmpty && $0.options.map(\.id) == $0.item.optionIDs }, "\(lesson.id)")
            #expect(lesson.nextCardIDs.allSatisfy { id in library.cards.contains { $0.id == id } }, "\(lesson.id)")
        }
    }

    /// The names in the lessons and the images in the app's asset catalog are the same set, each with a light and a dark file.
    @Test func everyPictureIsInTheApp() throws {
        let catalog = folder.appending(path: "../../ios/Dendrite/Assets.xcassets/Lessons").standardized
        let images = try FileManager.default.contentsOfDirectory(atPath: catalog.path()).filter { $0.hasSuffix(".imageset") }
        let pictures = try GuidedLessons(library: library, files: files, includingUnchecked: true).lessons.flatMap(\.steps).compactMap(\.picture)
        #expect(!pictures.isEmpty && pictures.map { $0.name + ".imageset" }.sorted() == images.sorted())
        for name in pictures.map(\.name) {
            for file in ["\(name).svg", "\(name)_dark.svg"] {
                #expect(FileManager.default.fileExists(atPath: catalog.appending(path: "\(name).imageset/\(file)").path()), "\(file)")
            }
        }
    }

    @Test func aLessonWaitingForItsBlindCheckIsLeftOut() throws {
        let waiting = try edited { $0["content_status"] = "awaiting-blind-check" }
        #expect(try GuidedLessons(library: library, files: [waiting]).lessons.isEmpty)
        #expect(try GuidedLessons(library: library, files: [waiting], includingUnchecked: true).lessons.map(\.status) == [.awaitingBlindCheck])
        let lessons = try GuidedLessons(library: library, files: [edited()])
        #expect(lessons.lesson(topicID: "excretory_system")?.status == .checked && lessons.lesson(topicID: "fluids") == nil)
        #expect(try GuidedLessons(library: library, files: []).lessons.isEmpty)
    }

    @Test func everythingInTheFileIsRead() throws {
        let lesson = try #require(GuidedLessons(library: library, files: [edited()]).lessons.first)
        #expect(lesson.id == "lesson.excretory_system" && lesson.steps.count == 5 && lesson.transfer.count == 2 && lesson.conventions.count == 1)
        #expect(lesson.steps.map(\.kind) == [.concept, .data, .concept, .workedExample, .concept])
        #expect(lesson.steps.map(\.workedExample.isEmpty) == [true, true, true, false, true])
        #expect(lesson.steps[1].question.table?.rows.count == 4 && lesson.transfer[1].scenario != nil)
        #expect(lesson.questions.map(\.item.skill) == Array(repeating: "guided_step", count: 5) + ["transfer", "transfer"])
        #expect(lesson.questions.map(\.countsTowardStrength) == Array(repeating: false, count: 5) + [true, true])
        #expect(lesson.steps.map { $0.picture?.name } == [nil, "excretory_system_nephron", nil, nil, nil])
        #expect(lesson.steps[1].picture?.afterAnswer == false && lesson.steps[1].picture?.alt.isEmpty == false)
        #expect(lesson.steps[0].question.replies["c"]?.hasPrefix("Yes.") == true)
    }

    /// The tutor may be told about answers in the two built-in lessons, as its screen says. These lessons promise to send nothing.
    @Test func theTutorIsNeverToldAboutAnswersInGuidedLessons() throws {
        let now = StudyMoment(.now, in: .current)
        func context(_ itemID: String) throws -> [ContextItem] {
            let item = try ObjectiveItem(id: itemID, skill: "transfer", format: "choice", optionIDs: ["a", "b"], keyID: "a")
            let observation = StudyObservation(
                id: "one", topicID: "gene_regulation", source: .practice, occurred: now, body: .attempt(try item.grade(.answer("b"))))
            return ContextSelector().select(
                startingAt: "gene_regulation", curriculum: Curriculum(topics: [Topic(id: "gene_regulation")], edges: []),
                history: StudyHistory([observation]), now: now)
        }
        #expect(try context("lesson.gene_regulation.two_noes").isEmpty && context("lesson.gene_expression_x.one").isEmpty)
        #expect(try context("lesson.gene_expression.turnover").count == 1 && context("lesson.operons.trp").count == 1)
    }

    // MARK: Broken files

    @Test func brokenLessonsAreRefused() throws {
        let id = "lesson.excretory_system", first = id + ".one_percent"
        func options(_ change: @escaping (inout [String: String]) -> Void, in field: String = "options") -> (inout JSON) -> Void {
            question {
                var texts = $0[field] as! [String: String]
                change(&texts)
                $0[field] = texts
            }
        }
        let cases: [(GuidedLessonError, (inout JSON) -> Void)] = [
            (.unsupportedVersion, { $0["schema_version"] = 2 }),
            (.badStatus(id), { $0["content_status"] = "draft" }),
            (.badTopic(id), { $0["topic"] = "none" }),
            (.badTopic(id), { $0["category"] = "1A" }),
            (.badID("lesson.operons"), { $0["id"] = "lesson.operons" }),
            (.badShape(id), { $0["steps"] = Array(($0["steps"] as! [JSON]).prefix(3)) }),
            (.badShape(id), { $0["transfer"] = Array(($0["transfer"] as! [JSON]).prefix(1)) }),
            (.badShape(id), { $0["summary"] = [String]() }),
            (.badShape(id), step { $0["teach"] = [String]() }),
            (.badShape(id), step { $0["kind"] = "data" }),
            (.badShape(id), step { $0["worked_example"] = ["A line."] }),
            (.badCard(id), { $0["next_cards"] = ["3b.none"] }),
            (.badCard(id), { $0["next_cards"] = ["3b.glomerulus_filter", "3b.nephron_order"] }),
            (.badCard(id), { $0["next_cards"] = ["1a.km_name"] }),
            (.badCard(id), { $0["next_cards"] = ["3b.glomerulus_filter", "3b.glomerulus_filter"] }),
            (.badID("lesson.fluids.one_percent"), question { $0["id"] = "lesson.fluids.one_percent" }),
            (.badID(id + ".two_kidneys"), question { $0["id"] = id + ".two_kidneys" }),
            (.badOptions(first), question { $0["key"] = "e" }),
            (.badOptions(first), options { $0["d"] = nil }),
            (.badOptions(first), options { $0["d"] = $0["a"]! + "." }),
            (.badReplies(first), options({ $0["d"] = nil }, in: "replies")),
            (.badReplies(first), options({ $0["d"] = "Yes. It is." }, in: "replies")),
            (.badReplies(first), options({ $0["c"] = "Not quite. It is." }, in: "replies")),
            (.badTable(first), question { $0["table"] = ["columns": ["A", "B"], "rows": [["1"]]] as JSON }),
            (.badPicture(first), step { $0["picture"] = ["name": "fluids_pipe", "alt": "A pipe.", "after_answer": false] as JSON }),
            (.badPicture(first), step { $0["picture"] = ["name": "excretory_system_pipe", "alt": " ", "after_answer": false] as JSON }),
            (.badText(first), question { $0["hint"] = " " }),
            (.badText(first), options({ $0["a"] = "Not quite. The answer is C." }, in: "replies")),
            (.badText(id), { $0["goal"] = "See https://example.org." }),
            (.badClaim(first), step { $0["claims"] = [String]() }),
            (.badClaim(first), step { $0["claims"] = [id + ".claim.none"] }),
            (.badClaim(id + ".claim.filtered"), {
                var claims = $0["claims"] as! [JSON]
                claims[0]["sources"] = [String]()
                $0["claims"] = claims
            }),
            (.badSource("os_ap_25_5"), {
                var sources = $0["sources"] as! [JSON]
                sources[0]["id"] = "os_ap_25_5"
                sources[0]["url"] = "https://example.org/a"
                $0["sources"] = sources
            }),
        ]
        _ = try GuidedLessons(library: library, files: [edited()])
        for (number, (error, change)) in cases.enumerated() {
            let file = try edited(change)
            #expect(throws: error, "case \(number)") { try GuidedLessons(library: library, files: [file]) }
        }
        let twice = try [edited(), edited()]
        #expect(throws: GuidedLessonError.badID(id)) { try GuidedLessons(library: library, files: twice) }
        // A lesson that waits for its blind check is left out, but it still has to be sound.
        let waiting = try edited { $0["content_status"] = "awaiting-blind-check"; $0["next_cards"] = ["3b.none"] }
        #expect(throws: GuidedLessonError.badCard(id)) { try GuidedLessons(library: library, files: [waiting]) }
    }

    /// "ions_in_water" has two cards.
    @Test func aTopicWithFewCardsHasToOfferThemAll() throws {
        let own = library.cards.filter { $0.topicID == "ions_in_water" }.map(\.id)
        try #require(own.count == 2 && !library.syllabus.topics.contains { $0.parentID == "ions_in_water" })
        func load(_ cards: [String]) throws -> [GuidedLesson] {
            let text = String(decoding: try edited { $0["category"] = "5A"; $0["next_cards"] = cards }, as: UTF8.self)
            return try GuidedLessons(library: library, files: [Data(text.replacingOccurrences(of: "excretory_system", with: "ions_in_water").utf8)]).lessons
        }
        #expect(try load(own).first?.nextCardIDs == own)
        for cards in [[], [own[0]], [own[0], own[0]], own + ["3b.nephron_order"]] {
            #expect(throws: GuidedLessonError.badCard("lesson.ions_in_water"), "\(cards)") { try load(cards) }
        }
    }

    @Test func supportingSitesCountOnlyTogether() throws {
        let wikipedia = ["id": "w", "title": "W", "url": "https://en.wikipedia.org/wiki/Kidney"], libre = ["id": "l", "title": "L", "url": "https://bio.libretexts.org/Kidney"]
        func file(_ cited: [String]) throws -> Data {
            try edited {
                $0["sources"] = ($0["sources"] as! [JSON]) + [wikipedia, libre]
                var claims = $0["claims"] as! [JSON]
                claims[0]["sources"] = cited
                $0["claims"] = claims
            }
        }
        let alone = try file(["w"]), together = try file(["w", "l"])
        #expect(throws: GuidedLessonError.badClaim("lesson.excretory_system.claim.filtered")) { try GuidedLessons(library: library, files: [alone]) }
        #expect(try GuidedLessons(library: library, files: [together]).lessons.first?.steps[0].question.sources.map(\.title).prefix(2) == ["W", "L"])
    }

    // MARK: Answers

    /// Every answer is stored, but only those after the steps say how well the topic is known.
    @Test func onlyTransferAnswersCountTowardTheTopic() throws {
        let lesson = try #require(GuidedLessons(library: library, files: [edited()]).lessons.first)
        func record(_ questions: [GuidedLesson.Question], _ answer: (GuidedLesson.Question) -> Submission) throws -> StudyHistory {
            StudyHistory(try questions.enumerated().map { number, question in
                StudyObservation(
                    id: "o\(number)", topicID: lesson.topicID, source: .practice, occurred: noon(1, number),
                    body: .attempt(try question.item.grade(answer(question))))
            })
        }
        func standing(_ history: StudyHistory, _ mistakes: MistakeLog = MistakeLog()) throws -> TopicStrengths.Standing {
            let strengths = TopicStrengths(
                syllabus: library.syllabus, curriculum: Curriculum(), history: history, bank: QuestionBank(BankSnapshot()),
                cards: CardSchedule(cards: RecallCards(library: library)), mistakes: mistakes)
            #expect(strengths.standings.filter(\.isCovered).map(\.id) == [lesson.topicID])
            return try #require(strengths.standings.first { $0.id == lesson.topicID })
        }
        let right = { (question: GuidedLesson.Question) in Submission.answer(question.item.keyID) }
        let wrong = { (question: GuidedLesson.Question) in Submission.answer(question.item.keyID == "a" ? "b" : "a") }
        let steps = lesson.steps.map(\.question)

        let all = try record(lesson.questions, right)
        #expect(all.entries.count == 7)
        #expect(try standing(all).questions == Tally(correct: 2, total: 2))

        // Steps alone cover the topic. Right or wrong, they leave no other mark.
        for answer in [right, wrong] {
            let only = try standing(record(steps, answer))
            #expect(only.questions == Tally() && only.missed.isEmpty && only.rightDays == 0 && only.strength == .notEnough && only.lastAnswered == nil)
        }
        #expect(try standing(record(lesson.transfer, wrong)).missed == lesson.transfer.map { .lessonStep($0.id) })
        #expect(try standing(record(lesson.questions) { .answer($0.item.keyID, assistance: .hint) }).questions == Tally())

        // Five right step answers don't make up for a mistake on an exam the day before.
        var mistakes = MistakeLog()
        let exam = LoggedExam(id: "e", name: "E", day: moment("2026-11-30T17:00:00Z").localDay)
        mistakes.save(ExamMistake(id: "m", examID: "e", section: .bioBiochem, topicID: lesson.topicID, reason: .didNotKnow, logged: noon(1)), on: exam)
        #expect(try standing(record(steps, right), mistakes).examMistakes == 1)
    }

    /// The built-in lessons keep counting as they did.
    @Test func otherLessonAnswersStillCount() {
        for (skill, counts) in [("mechanism", true), ("transfer", true), ("recall", true), ("guided_step", false)] {
            #expect(Attempt(itemID: "i", skill: skill, format: "choice", response: .skipped).countsTowardStrength == counts)
        }
    }
}
