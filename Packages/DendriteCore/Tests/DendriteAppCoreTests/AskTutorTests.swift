import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import DendriteAppCore

/// Asking the tutor about an answered question, and what a finished lesson leads to. Real database files, made-up sums.
@MainActor final class AskTutorTests {
    let clock = StudyClock()
    let service = FakeTutor()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Opens the same file again, as a relaunch does.
    private func study(_ name: String = "study", _ starter: StarterBank? = try? .demo()) throws -> StudyModel {
        try StudyModel(store: SQLiteStudyStore(path: folder.appending(path: name).path(percentEncoded: false)),
                       deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
    }

    private func practice(_ study: StudyModel) -> PracticeModel { PracticeModel(study: study, uptime: { [clock] in clock.uptime }) }

    @discardableResult
    private func answer(_ model: PracticeModel, right: Bool = true) throws -> AnsweredQuestion {
        let content = try #require(model.question).content
        model.answer(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
        return try #require(model.answered(content.id))
    }

    private func ask(_ chat: QuestionChat, _ text: String) async {
        chat.draft = text
        chat.send()
        await chat.task?.value
    }

    // MARK: Asking about a question

    @Test func aQuestionCannotReachTheTutorBeforeItIsAnswered() throws {
        let model = practice(try study())
        model.start("enzymes", .fifteen)
        let question = try #require(model.question), id = question.id
        #expect(model.answered(id) == nil)
        model.showHint()
        #expect(model.current?.wasHinted == true && model.answered(id) == nil, "a hint is not an answer")
        var use = try #require(model.current)
        use.optionID = "z"
        #expect(AnsweredQuestion(question, use, topic: "") == nil)

        try answer(model)
        model.next()
        #expect(model.answered(try #require(model.current).questionID) == nil && model.answered(id) != nil)
    }

    /// The same question on a later day. The old answer must not open the tutor.
    @Test func aQuestionBackForReviewMustBeAnsweredAgain() async throws {
        let study = try study()
        let model = practice(study)
        model.start("transcription", .fifteen)
        let first = try answer(model, right: false)
        await ask(QuestionChat(first, study: study, service: service), "Why?")
        model.finish()
        model.closeReport()
        clock.advance(days: 1)
        model.start("transcription", .fifteen)
        #expect(model.current?.questionID == first.content.id && !model.isNew && model.answered(first.content.id) == nil)
        let second = try answer(model)
        #expect(second.conversationID != first.conversationID)
        #expect(QuestionChat(second, study: study, service: service).messages.isEmpty)
    }

    @Test func theTutorGetsTheQuestionAndTheAnswerOnlyWhenSheSends() async throws {
        let study = try study()
        study.logLesson("Translation")
        let model = practice(study)
        model.start("enzymes", .fifteen)
        model.showHint()
        let answered = try answer(model, right: false), content = answered.content
        let chat = QuestionChat(answered, study: study, service: service)
        chat.send()
        #expect(service.prompts.isEmpty && chat.messages.isEmpty, "opening it sends nothing")

        await ask(chat, "Why not mine?")
        let prompt = try #require(service.prompts.first)
        #expect(service.prompts.count == 1 && prompt.turns == [.init(isStudent: true, text: "Why not mine?")])
        let key = try #require(content.options.first { $0.id == content.keyID }), chosen = try #require(content.options.first { $0.id == answered.optionID })
        for text in [content.prompt, content.explanation, "Correct answer: \(key.id)) \(key.text)",
                     "The student answered: \(chosen.id)) \(chosen.text) (incorrect, after opening a hint)"] + content.options.map({ "\n\($0.id)) \($0.text)\n" }) {
            #expect(prompt.instructions.contains(text), "missing: \(text)")
        }
        // The text under the field lists what is shared, and it does not mention the study history.
        #expect(!prompt.instructions.contains("studied Translation") && !chat.usesHistory && !chat.disclosure.contains("history"))
        for shared in ["topic", "explanation", "your answer", "hint", "name and style", "screenshot"] { #expect(chat.disclosure.contains(shared)) }
        #expect(TutorModel(study: study, service: service).usesHistory)
    }

    @Test func aRelaunchAndMidnightKeepTheConversationAndThePlace() async throws {
        var study = try study()
        var model = practice(study)
        model.start("enzymes", .fifteen)
        try answer(model)
        model.next()
        let answered = try answer(model, right: false)
        var chat = QuestionChat(answered, study: study, service: service)
        await ask(chat, "Why?")
        chat.draft = "And th"

        clock.advance(days: 1)
        study = try self.study()
        model = practice(study)
        #expect(model.screen == .question && model.number == 2 && model.answered(answered.content.id) == answered)
        chat = QuestionChat(try #require(model.answered(answered.content.id)), study: study, service: service)
        #expect(chat.messages.map(\.text) == ["Why?", "Ribosomes read mRNA."] && chat.draft == "And th")
        await ask(chat, "And then?")
        #expect(service.prompts.last?.turns.count == 3)

        // From the report it is the same conversation. Another question has its own.
        model.finish()
        let items = try #require(model.report).items
        #expect(items.count == 2 && model.answered(items[1].id) == answered)
        #expect(QuestionChat(try #require(model.answered(items[0].id)), study: study, service: service).messages.isEmpty)
        model.hide(items[1].id)
        #expect(model.answered(items[1].id) == nil)
    }

    @Test func aBackupCarriesTheConversation() async throws {
        let old = try study()
        let model = practice(old)
        model.start("enzymes", .fifteen)
        let answered = try answer(model)
        let chat = QuestionChat(answered, study: old, service: service)
        await ask(chat, "Why?")
        chat.draft = "More"
        let work = folder.appending(path: "work"), saved = folder.appending(path: "saved")
        let backup = BackupModel(study: old, folder: work)
        await backup.prepare()
        try FileManager.default.copyItem(at: try #require(backup.document).url, to: saved)

        let new = try study("new")
        let restore = BackupModel(study: new, folder: work)
        await restore.open(.success(saved))
        restore.restore()
        let again = QuestionChat(try #require(practice(new).answered(answered.content.id)), study: new, service: service)
        #expect(again.messages == chat.messages && again.messages.count == 2 && again.draft == "More")
    }

    @Test func aReplyThatEndsAfterErasingIsNotSaved() async throws {
        let study = try study()
        let model = practice(study)
        model.start("enzymes", .fifteen)
        let chat = QuestionChat(try answer(model), study: study, service: service)
        service.whileReplying = { study.eraseEverything() }
        await ask(chat, "Why?")
        #expect(chat.messages.isEmpty)
        #expect(try study.store.messages(in: chat.conversationID).isEmpty)
    }

    // MARK: After a lesson

    private func finish(_ tutor: TutorModel) { for step in tutor.lesson.steps { tutor.answer(step, step.item.keyID) } }

    @Test func aLessonEndsOnceEveryQuestionHasAnAnswer() throws {
        let study = try study()
        let gene = TutorModel(study: study, service: service)
        gene.answer(GeneExpressionLesson.question, "no")
        #expect(!gene.isAtEnd)
        gene.answer(GeneExpressionLesson.followUp, "falls")
        #expect(gene.isAtEnd, "a wrong last answer is not a dead end")
        #expect(TutorModel(study: try self.study(), service: service).isAtEnd)
        gene.startAgain()
        #expect(!gene.isAtEnd)
    }

    @Test func theNextStepFollowsWhatIsLeftToDo() throws {
        let study = try study()
        let gene = TutorModel(study: study, service: service), operons = TutorModel(.operons, study: study, service: service)
        let model = practice(study)
        func next(_ lesson: Lesson = .geneExpression) -> LessonNextStep { .after(lesson, lessons: [gene, operons], sessions: model) }
        #expect(next() == .practice(topicID: "transcription"))
        #expect(next(.operons) == .lesson(.geneExpression, hasStarted: false), "no questions on its topic")

        model.start("enzymes", .five)
        #expect(next() == .resumeSession(topicID: "enzymes") && next(.operons) == .resumeSession(topicID: "enzymes"))
        model.finish()

        // Both questions used, one missed. It can be reviewed after midnight.
        model.start("transcription", .five)
        try answer(model, right: false)
        model.next()
        try answer(model)
        model.finish()
        model.closeReport()
        #expect(next() == .lesson(.operons, hasStarted: false))
        operons.showHint(OperonLesson.steps[0])
        #expect(next() == .lesson(.operons, hasStarted: true))
        finish(operons)
        finish(gene)
        #expect(next() == .today && next(.operons) == .today)
        clock.advance(days: 1)
        model.refresh()
        #expect(next() == .practice(topicID: "transcription"))
    }

    @Test func withoutQuestionsALessonLeadsToTheOtherOne() throws {
        let study = try study("empty", StarterBank(files: []))
        let gene = TutorModel(study: study, service: service), operons = TutorModel(.operons, study: study, service: service)
        #expect(LessonNextStep.after(.geneExpression, lessons: [gene, operons], sessions: practice(study)) == .lesson(.operons, hasStarted: false))
    }

    @Test func aLessonThatShowsItsEndingIsNotCalledUnfinished() throws {
        let study = try study("empty", StarterBank(files: []))
        let gene = TutorModel(study: study, service: service), operons = TutorModel(.operons, study: study, service: service)
        let (first, second) = (GeneExpressionLesson.question, GeneExpressionLesson.followUp)
        gene.answer(first, try #require(first.options.first { $0.id != first.item.keyID }).id)
        gene.answer(second, second.item.keyID)
        #expect(gene.isAtEnd && gene.solvedCount == 0)
        #expect(LessonNextStep.after(.operons, lessons: [gene, operons], sessions: practice(study)) == .today)
    }

    /// The questions the app ships, not the demo ones. If a topic lost them or changed its ID, lessons would quietly stop
    /// offering practice.
    @Test(arguments: Lesson.allCases) func everyLessonLeadsToAFullSessionOnShippedQuestions(lesson: Lesson) throws {
        let bundled = try StarterBank.bundled()
        for id in lesson.practiceTopicIDs {
            #expect(bundled.questions.count { $0.topicID == id } >= 5, "\(id) has too few shipped questions")
        }
        let study = try study("shipped", bundled)
        let tutors = Lesson.allCases.map { TutorModel($0, study: study, service: service) }
        finish(try #require(tutors.first { $0.lesson == lesson }))
        let model = practice(study)
        let next = LessonNextStep.after(lesson, lessons: tutors, sessions: model)
        #expect(next == .practice(topicID: "gene_regulation") && model.name(of: "gene_regulation") == "Gene regulation")
        guard case .practice(let topicID) = next else { return }

        model.suggest(topicID)
        model.start(try #require(model.suggestedTopicID), .freestyle)
        while model.screen == .question {
            #expect(model.question?.topicID == topicID)
            try answer(model)
            model.next()
        }
        model.finish()
        #expect(model.report?.new.total ?? 0 >= 5)
    }

    @Test func practiceOpensOnTheSuggestedTopicEvenFromAReport() throws {
        let model = practice(try study())
        model.start("enzymes", .five)
        try answer(model)
        let current = model.current
        model.suggest("transcription")
        #expect(model.screen == .question && model.current == current && model.suggestedTopicID == nil, "an open session is left alone")
        model.finish()
        #expect(model.screen == .report)
        model.suggest("transcription")
        #expect(model.screen == .choosing && model.suggestedTopicID == "transcription")
        model.appeared()
        #expect(model.suggestedTopicID == "transcription")
        model.disappeared()
        #expect(model.suggestedTopicID == nil)
    }
}
