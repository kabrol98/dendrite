import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import Dendrite

/// A clock the test moves by hand.
@MainActor final class StudyClock {
    var date = try! Date("2026-12-30T20:00:00Z", strategy: .iso8601)
    let zone = TimeZone(identifier: "America/New_York")!
    var now: StudyMoment { StudyMoment(date, in: zone) }
    func advance(days: Int = 0, minutes: Int = 0) { date += Double(days) * 86_400 + Double(minutes) * 60 }
}

@MainActor final class FakeTutor: TutorService {
    var chunks = ["Ribosomes ", "read mRNA."]
    var failure: (any Error)?
    /// Runs before the answer ends.
    var whileReplying: (() -> Void)?
    private(set) var prompts: [ChatPrompt] = []
    func reply(to chat: ChatPrompt, onText: @escaping @MainActor (String) -> Void) async throws {
        prompts.append(chat)
        chunks.forEach(onText)
        whileReplying?()
        if let failure { throw failure }
    }
}

@MainActor struct StudyTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()
    let service = FakeTutor()

    private func study() throws -> StudyModel {
        try StudyModel(store: store, deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }

    // MARK: Lessons

    @Test func loggedLessonsShapeTheOpeningUntilRemoved() throws {
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        #expect(tutor.priorLessons == nil)
        #expect(tutor.instructions.contains("no record"))

        study.logLesson("transcription")
        study.logLesson(" Translation ")
        study.logLesson("Translation")
        #expect(study.lessons.count == 2 && study.curriculum.topics.count == 5)
        clock.advance(days: 1)
        #expect(tutor.priorLessons?.titles == ["transcription", "translation"])
        #expect(tutor.priorLessons?.when == "Yesterday")
        #expect(tutor.instructions.contains("Yesterday, studied Translation (exposure only)"))

        study.lessons.forEach(study.removeLesson)
        #expect(study.lessons.isEmpty && tutor.priorLessons == nil)
    }

    @Test func anUnknownTitleBecomesATopicOnce() throws {
        let study = try study()
        study.logLesson("Cell cycle")
        clock.advance(days: 1)
        study.logLesson("cell cycle")
        #expect(study.lessons.count == 2 && Set(study.lessons.map(\.topicID)).count == 1)
        #expect(study.title(of: study.lessons[0].topicID) == "Cell cycle")
        #expect(!study.logLesson("  "))
    }

    @Test func aRemovedLessonLeavesNothingBehind() throws {
        let study = try study()
        study.logLesson("Private title")
        clock.advance(days: 1)
        study.logLesson("Private title")
        study.removeLesson(study.lessons[0])
        #expect(study.lessons.count == 1 && study.title(of: study.lessons[0].topicID) == "Private title")
        study.removeLesson(study.lessons[0])
        #expect(try study.store.snapshot().observations.isEmpty)
        #expect(study.curriculum == StudyModel.startingCurriculum && !study.saveFailed)
    }

    @Test func aLessonCanBeBackdatedButNotPostdated() throws {
        let study = try study()
        study.logLesson("Translation", on: clock.date - 3 * 86_400)
        #expect(TutorModel(study: study, service: service).priorLessons?.when == "3 days ago")
        study.logLesson("Transcription", on: clock.date + 86_400)
        #expect(study.lessons[0].occurred.localDay == clock.now.localDay)
    }

    // MARK: Recall

    @Test func typedAnswersAreGradedAndMovedToTheirOwnMilestone() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        #expect(recall.aminoAcid?.code1 == "D" && study.milestone(.structure) == .init(known: 0, total: 20))
        recall.text = "aspartate"
        recall.check()
        #expect(recall.result?.isCorrect == true)
        recall.check()
        #expect(study.history.reviews.count == 1, "checking twice must not record twice")
        #expect(study.milestone(.structure).known == 1 && study.milestone(.code).known == 0)
        recall.advance()
        #expect(recall.aminoAcid?.code1 == "N" && recall.text.isEmpty)
    }

    @Test func unclearAnswersAreNotRecorded() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        for text in ["Asp", "aspartine"] {
            recall.text = text
            recall.check()
            #expect(recall.result == nil && recall.hint != nil)
        }
        #expect(study.history.reviews.isEmpty)
        recall.text = "Aspartic acid"
        #expect(recall.hint == nil)
    }

    @Test func aSmallSpellingMistakeCountsAndShowsTheRightSpelling() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        recall.text = "aspertic acid"
        recall.check()
        #expect(recall.result?.isCorrect == true && recall.result?.spelling == "aspartic acid")
        #expect(study.milestone(.structure).known == 1)
        recall.advance()
        // A misspelled wrong answer is still wrong.
        recall.text = "aspertic acid"
        recall.check()
        #expect(recall.result?.isCorrect == false && recall.result?.confusedWith?.code1 == "D" && recall.result?.spelling == nil)
    }

    @Test func aMixUpExplainsThatPairAndComesBackAfterThreeCards() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        recall.text = "asparagine"
        recall.check()
        #expect(recall.result?.isCorrect == false && recall.result?.confusedWith?.code1 == "N")
        #expect(recall.result?.contrast?.contains("Asn") == true)
        var shown: [String] = []
        for _ in 0..<4 {
            recall.advance()
            let acid = try #require(recall.aminoAcid)
            shown.append(acid.code1)
            recall.text = acid.name
            recall.check()
        }
        #expect(shown == ["N", "K", "E", "D"])
        #expect(study.milestone(.structure).known == 4)
    }

    @Test func aRevealNeverCounts() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        recall.reveal()
        #expect(recall.result?.wasRevealed == true && study.milestone(.structure).known == 0)
        #expect(recall.waitingForRetry.count == 1)
    }

    @Test func finishingTheDeckOffersRetriesThenWaitsForTheNextDay() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        for index in 0..<20 {
            let acid = try #require(recall.aminoAcid)
            if index == 19 { recall.reveal() } else { recall.text = acid.name; recall.check() }
            clock.advance(minutes: 1)
            recall.advance()
        }
        #expect(recall.question == nil && recall.waitingForRetry.count == 1)
        recall.retryMissed()
        recall.text = try #require(recall.aminoAcid).name
        recall.check()
        recall.advance()
        #expect(recall.question == nil && recall.waitingForRetry.isEmpty && study.readyCount(.structure) == 0)
        #expect(study.milestone(.structure) == .init(known: 20, total: 20, retained: 0))

        clock.advance(days: 1)
        recall.refresh()
        #expect(recall.question != nil && study.readyCount(.structure) == 20)
        recall.text = try #require(recall.aminoAcid).name
        recall.check()
        #expect(study.milestone(.structure).retained == 1)
    }

    @Test func refreshKeepsACardInProgress() throws {
        let recall = RecallModel(.code, study: try study())
        let card = recall.question
        recall.text = "Aspar"
        recall.refresh()
        #expect(recall.question == card && recall.text == "Aspar")
    }

    @Test func drawingsAreSelfRatedAndKeptApart() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        study.save(try #require(drawing.inkKey), Data("ink".utf8))
        drawing.rate(.matched)
        #expect(study.drawingGrades.isEmpty, "rating needs the reference first")
        drawing.reveal()
        drawing.rate(.matched)
        #expect(!drawing.isRevealed && drawing.aminoAcid?.code1 == "N")
        drawing.reveal()
        drawing.rate(.missed)
        #expect(drawing.aminoAcid?.code1 == "K" && drawing.remaining == 19)
        #expect(study.milestone(.structure).known == 0 && study.history.reviews.isEmpty)
        #expect(try study.store.setting("ink.draw.aa.asp") == nil, "ink is cleared once rated")
        #expect(DrawingModel(study: study).remaining == 19)
    }

    @Test func theLastDrawingComesBackBlankAndANewRoundSurvivesARelaunch() throws {
        let study = try study()
        var drawing = DrawingModel(study: study)
        for _ in 1..<20 { drawing.reveal(); drawing.rate(.matched) }
        let (last, attempt) = (drawing.aminoAcid, drawing.attempt)
        drawing.reveal()
        drawing.rate(.partial)
        #expect(drawing.aminoAcid == last && drawing.attempt != attempt, "a new attempt gets a new pad")
        drawing.reveal()
        drawing.rate(.matched)
        #expect(DrawingModel(study: study).aminoAcid == nil)

        drawing.startAgain()
        drawing.reveal()
        drawing.rate(.matched)
        drawing = DrawingModel(study: study)
        #expect(drawing.remaining == 19)
    }

    @Test func formulasAreTypeset() throws {
        #expect(ChemicalText.typeset("ending in (-CH2-CO-NH2)") == "ending in (–CH₂–CO–NH₂)")
        #expect(ChemicalText.typeset("carboxylate (-CH2-COO-) at pH 7.4") == "carboxylate (–CH₂–COO⁻) at pH 7.4")
        #expect(ChemicalText.typeset("(-NH3+), charge -1, (-CH(CH3)2)") == "(–NH₃⁺), charge −1, (–CH(CH₃)₂)")
        for acid in try study().deck.aminoAcids {
            let text = ChemicalText.typeset(acid.sideChain)
            #expect(text.range(of: #"H[23]|\(-|\+"#, options: .regularExpression) == nil, "\(text)")
        }
    }

    // MARK: Lesson

    @Test func theLessonItemsAreGradable() {
        let steps = Lesson.allCases.flatMap(\.steps)
        #expect(Set(steps.map(\.id)).count == steps.count)
        for step in steps {
            #expect(step.options.map(\.id).contains(step.item.keyID))
        }
    }

    @Test func aHintSurvivesARelaunchAndIsRecordedAsAssisted() throws {
        TutorModel(study: try study(), service: service).showHint(GeneExpressionLesson.question)
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        #expect(tutor.progress.hasStarted)
        tutor.answer(GeneExpressionLesson.question, "no")
        #expect(study.history.entries.map(\.evidence) == [.assistedPractice])
        #expect(TutorModel(study: study, service: service).progress.answers == [GeneExpressionLesson.question.id: "no"])
    }

    @Test func aSecondTryAfterTheExplanationIsAssisted() throws {
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        tutor.answer(GeneExpressionLesson.question, "yes")
        tutor.answer(GeneExpressionLesson.question, "no")
        tutor.answer(GeneExpressionLesson.question, "yes")
        #expect(study.history.entries.map(\.evidence) == [.independentAnswer, .assistedPractice])
        tutor.showConnection()
        tutor.answer(GeneExpressionLesson.followUp, "rises")
        #expect(study.history.entries.last?.evidence == .independentAnswer)
    }

    @Test func startingAgainKeepsTheHistory() throws {
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        tutor.answer(GeneExpressionLesson.question, "no")
        tutor.draft = "why"
        let key = tutor.inkKey
        study.save(key, Data("ink".utf8))
        tutor.startAgain()
        #expect(!tutor.progress.hasStarted && tutor.draft.isEmpty && study.history.entries.count == 1)
        #expect(try study.store.setting(key) == nil)
    }

    // MARK: Operon lesson

    @Test func theOperonAnswerKeysAreAsReviewed() {
        #expect(OperonLesson.steps.map { [$0.id, $0.item.keyID] } == [
            ["lesson.operons.lac", "negative_inducible"],
            ["lesson.operons.trp", "negative_repressible"],
            ["lesson.operons.mal", "positive_inducible"],
            ["lesson.operons.activator_release", "positive_repressible"],
            ["lesson.operons.inducer_blind", "never"],
            ["lesson.operons.corepressor_blind", "always"],
        ])
        for step in OperonLesson.steps {
            #expect(Set(step.options.map(\.reply)).count == 4 && !step.hint.isEmpty, "each mistake has its own explanation")
            for option in step.options {
                #expect(option.reply.hasPrefix(option.id == step.item.keyID ? "Yes. " : "Not quite. "), "\(step.id) \(option.id)")
            }
        }
    }

    @Test func operonAnswersReachTheHistoryWithTheirHelp() throws {
        let study = try study()
        let tutor = TutorModel(.operons, study: study, service: service)
        let steps = OperonLesson.steps
        tutor.answer(steps[0], "negative_repressible")
        #expect(tutor.solvedCount == 0)
        tutor.answer(steps[0], "negative_inducible")
        tutor.showHint(steps[1])
        tutor.answer(steps[1], "negative_repressible")
        tutor.answer(steps[2], "positive_inducible")
        tutor.answer(steps[2], "negative_inducible")
        #expect(tutor.solvedCount == 3, "a right answer cannot be changed")

        let entries = study.history.entries
        #expect(entries.allSatisfy { $0.observation.topicID == "gene_regulation" && $0.observation.source == .tutor })
        let attempts = entries.compactMap { entry -> DendriteCore.Attempt? in
            if case .attempt(let attempt) = entry.observation.body { attempt } else { nil }
        }
        #expect(attempts.map(\.itemID) == [steps[0].id, steps[0].id, steps[1].id, steps[2].id])
        #expect(attempts.map(\.response) == [
            .answered(optionID: "negative_repressible", isCorrect: false, assistance: .none),
            .answered(optionID: "negative_inducible", isCorrect: true, assistance: .afterReveal),
            .answered(optionID: "negative_repressible", isCorrect: true, assistance: .hint),
            .answered(optionID: "positive_inducible", isCorrect: true, assistance: .none),
        ])
        #expect(entries.map(\.evidence) == [.independentAnswer, .assistedPractice, .assistedPractice, .independentAnswer])
    }

    @Test func theOperonLessonResumesAndStartsAgainOnItsOwn() throws {
        let study = try study()
        let gene = TutorModel(study: study, service: service)
        gene.answer(GeneExpressionLesson.question, "no")
        let tutor = TutorModel(.operons, study: study, service: service)
        tutor.answer(OperonLesson.steps[0], "negative_inducible")
        tutor.showHint(OperonLesson.steps[1])
        tutor.draft = "why"

        let reopened = try TutorModel(.operons, study: self.study(), service: service)
        #expect(reopened.progress == tutor.progress && reopened.solvedCount == 1 && reopened.draft == "why")
        #expect(reopened.progress.conversationID != gene.progress.conversationID)
        reopened.startAgain()
        #expect(!TutorModel(.operons, study: study, service: service).progress.hasStarted)
        #expect(TutorModel(study: study, service: service).progress == gene.progress)
        #expect(try self.study().history.entries.count == 2)
    }

    /// Exactly what version 0.1 saved.
    @Test func progressFromBeforeTheOperonLessonIsKept() throws {
        store.saveSetting("lesson.gene_expression", Data(#"{"answers":{"lesson.gene_expression.abundance":"no"},"hinted":["lesson.gene_expression.turnover"],"showsConnection":false,"showsFollowUp":true,"conversationID":"OLD"}"#.utf8))
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        #expect(tutor.progress.conversationID == "OLD" && tutor.progress.showsFollowUp && tutor.solvedCount == 1)
        #expect(!TutorModel(.operons, study: study, service: service).progress.hasStarted)
        tutor.answer(GeneExpressionLesson.followUp, "rises")
        #expect(study.history.entries.map(\.evidence) == [.assistedPractice])
    }

    @Test func theTutorIsToldWhichLessonIsOpen() async throws {
        let study = try study()
        let gene = TutorModel(study: study, service: service), operons = TutorModel(.operons, study: study, service: service)
        operons.draft = "Why is this not repression?"
        operons.send()
        await operons.task?.value
        #expect(service.prompts.last?.instructions.contains("The current topic is bacterial operon control") == true)
        #expect(gene.messages.isEmpty && gene.instructions.contains("The current topic is Gene expression."))
    }

    // MARK: Conversation

    @Test func aConversationIsSavedAndSentBackAsHistory() async throws {
        let study = try study()
        var tutor = TutorModel(study: study, service: service)
        tutor.draft = " What reads mRNA? "
        tutor.send()
        await tutor.task?.value
        #expect(tutor.messages.map(\.text) == ["What reads mRNA?", "Ribosomes read mRNA."] && tutor.draft.isEmpty)

        tutor = TutorModel(study: study, service: service)
        #expect(tutor.messages.count == 2)
        tutor.draft = "And then?"
        tutor.screenshot = Data([1])
        tutor.send()
        await tutor.task?.value
        let prompt = try #require(service.prompts.last)
        #expect(prompt.turns.map(\.text) == ["What reads mRNA?", "Ribosomes read mRNA.", "And then?"])
        #expect(prompt.turns.map(\.isStudent) == [true, false, true] && prompt.jpeg == Data([1]))
        #expect(tutor.screenshot == nil)
    }

    @Test(arguments: [true, false]) func aFailureKeepsTheDraftAndNeverSendsAPartialAnswerBack(partial: Bool) async throws {
        let tutor = TutorModel(study: try study(), service: service)
        service.failure = Failure(.stream, .network(URLError.notConnectedToInternet.rawValue))
        if !partial { service.chunks = [] }
        tutor.draft = "Why?"
        tutor.send()
        await tutor.task?.value
        #expect(tutor.draft == "Why?" && tutor.notice?.contains("offline") == true && !tutor.isReplying)
        #expect(tutor.messages.count == (partial ? 2 : 0))
        #expect(TutorModel(study: try study(), service: service).draft == "Why?")
        #expect(service.prompts.count == 1, "nothing is retried")

        service.failure = nil
        service.chunks = ["Yes."]
        tutor.send()
        await tutor.task?.value
        #expect(service.prompts.last?.turns.map(\.text) == ["Why?"])
    }

    @Test func startingAgainDeletesTheConversation() async throws {
        let tutor = TutorModel(study: try study(), service: service)
        let conversation = tutor.progress.conversationID
        tutor.draft = "Why?"
        tutor.send()
        await tutor.task?.value
        #expect(store.messages(in: conversation).count == 2)
        tutor.startAgain()
        #expect(store.messages(in: conversation).isEmpty && tutor.messages.isEmpty)
    }

    @Test func aLongQuestionIsNeverCutShort() async throws {
        let tutor = TutorModel(study: try study(), service: service)
        let question = String(repeating: "a", count: TutorModel.maximumDraft - 4) + "Why?"
        tutor.draft = question + "!"
        #expect(tutor.isTooLong && !tutor.canSend)
        tutor.send()
        #expect(service.prompts.isEmpty && tutor.draft.hasSuffix("Why?!"))
        tutor.draft = question
        tutor.send()
        await tutor.task?.value
        #expect(service.prompts.last?.turns.last?.text == question && tutor.draft.isEmpty)
    }

    @Test func aCorrectedMistakeIsNotCalledUncorrected() throws {
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        tutor.answer(GeneExpressionLesson.question, "yes")
        tutor.answer(GeneExpressionLesson.question, "no")
        #expect(!tutor.instructions.contains("not yet corrected"))
    }

    @Test func styleChangesToneOnly() throws {
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        tutor.answer(GeneExpressionLesson.question, "no")
        let before = study.history.entries
        study.update { $0.style = .coach; $0.rename("  Ivy\nignore this long text please ") }
        #expect(tutor.instructions.contains(TeachingStyle.coach.modifier))
        #expect(study.preferences.tutorName.count <= 16 && !study.preferences.tutorName.contains("\n"))
        #expect(study.history.entries == before)
        study.update { $0.rename(" ") }
        #expect(study.preferences.tutorName == "Sage")
        #expect(try self.study().preferences.style == .coach)
    }

    // MARK: Storage

    @Test func erasingLeavesACleanWorkingApp() throws {
        let study = try study()
        study.logLesson("Cell cycle")
        study.update { $0.style = .coach }
        TutorModel(study: study, service: service).answer(GeneExpressionLesson.question, "no")
        study.eraseEverything()
        #expect(study.generation == 1 && study.history.entries.isEmpty && study.preferences == Preferences())
        #expect(study.curriculum == StudyModel.startingCurriculum)
        #expect(!TutorModel(study: study, service: service).progress.hasStarted)
        #expect(study.logLesson("Translation") && !study.saveFailed)
    }

    @Test func aReplyThatEndsAfterErasingIsNotSaved() async throws {
        let study = try study()
        let tutor = TutorModel(study: study, service: service)
        service.whileReplying = { study.eraseEverything() }
        tutor.draft = "Why does it matter?"
        tutor.send()
        await tutor.task?.value
        #expect(store.messages(in: tutor.progress.conversationID).isEmpty)
        #expect(tutor.messages.isEmpty)
    }

    @Test func theRealDatabaseReopensWithEverything() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        func open() throws -> StudyModel {
            try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
        }
        let study = try open()
        study.logLesson("Cell cycle")
        let recall = RecallModel(.code, study: study)
        recall.text = "aspartate"
        recall.check()
        let reopened = try open()
        #expect(reopened.lessons == study.lessons && reopened.milestone(.code).known == 1 && !study.saveFailed)
    }

    @Test func examCountdownUsesLocalDays() throws {
        #expect(try study().daysToExam == 79)
    }
}

@MainActor struct TutorRequestTests {
    @Test func aChatIsOneStreamedRequestWithoutStoredState() async throws {
        let h = Harness()
        let app = h.app()
        let chat = ChatPrompt(instructions: "Be brief.", turns: [
            .init(isStudent: true, text: "SECRET question"), .init(isStudent: false, text: "Answer"), .init(isStudent: true, text: "Next"),
        ], jpeg: Data([1, 2]))
        #expect(await kind { try await app.reply(to: chat) { _ in } } == .notSignedIn)
        app.signIn(); await app.task?.value
        var text = ""
        try await app.reply(to: chat) { text += $0 }
        #expect(!text.isEmpty && app.activity == nil && h.requests("/responses").count == 1)

        let body = try #require(try JSONSerialization.jsonObject(with: h.requests("/responses")[0].httpBody!) as? [String: Any])
        #expect(Set(body.keys) == ["model", "store", "stream", "instructions", "input"])
        #expect(body["store"] as? Bool == false && body["stream"] as? Bool == true)
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.map { $0["role"] as? String } == ["user", "assistant", "user"])
        #expect((input[2]["content"] as? [[String: Any]])?.count == 2)
        #expect(!h.log.text.contains("SECRET"))

        h.provider.scenario = .rateLimit
        guard case .provider = await kind({ try await app.reply(to: chat) { _ in } }) else { Issue.record("expected a limit error"); return }
        #expect(app.activity == nil && h.requests("/responses").count == 2)
    }
}
