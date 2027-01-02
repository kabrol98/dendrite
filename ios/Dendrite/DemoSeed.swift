#if DEBUG
import DendriteCore
import DendriteStoreSQLite
import Foundation

/// Deterministic simulator seeding for Debug `-demo -seed <scenario>` launches.
/// Left out of Release builds completely.
@MainActor
enum DemoSeed {
    enum Scenario: String, CaseIterable, Sendable {
        case empty = "empty"
        case v013History = "v013-history"
        case weakTopic = "weak-topic"
        case examTomorrow = "exam-tomorrow"
        case openWork = "open-work"
        case longHistory = "long-history"
    }

    /// Parses `-seed <scenario>` only when `-demo` is also present.
    static func scenario(in arguments: [String] = ProcessInfo.processInfo.arguments) -> Scenario? {
        guard arguments.contains("-demo"),
              let index = arguments.firstIndex(of: "-seed"),
              arguments.indices.contains(index + 1)
        else { return nil }
        return Scenario(rawValue: arguments[index + 1])
    }

    /// Resets the standard simulator database and opens it seeded with `scenario`.
    static func openStandard(_ scenario: Scenario) throws -> StudyModel {
        let folder = URL.applicationSupportDirectory.appending(path: "Study")
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        try SQLiteStudyStore(path: path).deleteAll()

        let study = try StudyModel.standard()
        study.topUps.save { $0.turnOff() }
        guard scenario != .empty else { return study }

        try apply(scenario, to: study)
        // Reopen so `isFirstLaunch` is false and every record round-trips from disk.
        return try StudyModel.standard()
    }

    /// Resets `study` to a clean state and applies `scenario` deterministically using only
    /// `StudyModel` and `StudyStore` APIs.
    static func apply(_ scenario: Scenario, to study: StudyModel) throws {
        study.eraseEverything()
        try study.store.saveSettings([(TourModel.key, nil), (WhatsNewModel.key, nil)])
        guard scenario != .empty else { return }

        switch scenario {
        case .empty:
            break
        case .v013History:
            try seedV013History(study)
        case .weakTopic:
            try seedWeakTopic(study)
        case .examTomorrow:
            try seedExamTomorrow(study)
        case .openWork:
            try seedOpenWork(study)
        case .longHistory:
            try seedLongHistory(study)
        }

        // Refresh `StudyModel`'s in-memory snapshot and schedule from the store.
        let curriculum = try study.store.snapshot().curriculum
        guard study.saveTopics(curriculum) else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: - Shared helpers

    private static func moment(_ study: StudyModel, daysAgo: Int = 0, minutesAgo: Int = 0) -> StudyMoment {
        let now = study.now()
        let zone = TimeZone(identifier: now.timeZoneID) ?? .current
        let offset = -Double(daysAgo * 86_400 + minutesAgo * 60)
        return StudyMoment(now.instant.addingTimeInterval(offset), in: zone)
    }

    private static func encodeSorted(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }

    private static func markOnboarded(_ study: StudyModel, examInDays: Int, style: TeachingStyle = .studyPartner) throws {
        let seen = Set(WhatsNew.released.map(\.id))
        let news = WhatsNewRecord(seen: seen, installed: seen, isNew: nil)
        try study.store.saveSettings([
            (TourModel.key, try encodeSorted(TourProgress(isFinished: true))),
            (WhatsNewModel.key, try encodeSorted(news)),
        ])
        study.update {
            $0.tutorName = "Sage"
            $0.style = style
            $0.examDay = study.now().localDay.adding(days: examInDays).description
            $0.isExamDayConfirmed = true
        }
    }

    private static func ensureTopics(_ topicIDs: [String], in study: StudyModel) throws {
        var curriculum = try study.store.snapshot().curriculum
        let syllabusTopics = Dictionary(
            uniqueKeysWithValues: (study.starter?.syllabus ?? study.factCards?.syllabus)?.topics.map { ($0.id, $0.name) } ?? []
        )
        var existingIDs = Set(curriculum.topics.map(\.id))
        var existingNames = Set(curriculum.topics.flatMap(\.aliases).map { $0.lowercased() })
        var changed = false

        for id in topicIDs where !existingIDs.contains(id) {
            let base = syllabusTopics[id] ?? id.replacingOccurrences(of: "_", with: " ").capitalized
            var alias = base
            var suffix = 1
            while existingNames.contains(alias.lowercased()) {
                alias = suffix == 1 ? "\(base) (lesson)" : "\(base) (lesson \(suffix))"
                suffix += 1
            }
            curriculum.topics.append(Topic(id: id, aliases: [alias]))
            existingIDs.insert(id)
            existingNames.insert(alias.lowercased())
            changed = true
        }
        if changed { try study.store.saveCurriculum(curriculum) }
    }

    private static func questionsByTopic(_ study: StudyModel) throws -> [String: [BankQuestion]] {
        let questions = try study.store.bank().questions
            .filter { !$0.isRetired }
            .sorted { $0.id < $1.id }
        return Dictionary(grouping: questions, by: \.topicID)
    }

    private static func preferredQuestionTopic(_ grouped: [String: [BankQuestion]], minimumCount: Int = 1) -> (String, [BankQuestion])? {
        if let enzymes = grouped["enzymes"], enzymes.count >= minimumCount {
            return ("enzymes", enzymes)
        }
        return grouped
            .filter { $0.value.count >= minimumCount }
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
            .first
            .map { ($0.key, $0.value) }
    }

    private static func wrongOption(for question: SessionQuestion) -> String {
        question.options.first { $0.id != question.keyID }?.id ?? question.keyID
    }

    private static func cardSkills(in study: StudyModel) throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try study.store.snapshot().cards.map { ($0.id, $0.skill) })
    }

    // MARK: - v013-history

    private static func seedV013History(_ study: StudyModel) throws {
        try markOnboarded(study, examInDays: 75, style: .coach)
        try ensureTopics(["transcription", "translation", "enzymes", StudyModel.lessonTopic], in: study)

        let skills = try cardSkills(in: study)
        var observations: [StudyObservation] = []

        // Logged lessons across earlier days.
        for (index, entry) in [("transcription", 4), ("translation", 3), ("enzymes", 2)].enumerated() {
            let at = moment(study, daysAgo: entry.1, minutesAgo: 30)
            observations.append(StudyObservation(
                id: "seed.v013.lesson.\(index)", topicID: entry.0, source: .studentLog,
                occurred: at, recorded: at, body: .exposure))
        }

        // Amino acid structure and code answers (some retained across days).
        let structureQuestions = Array((study.deck.questions[.structure] ?? []).prefix(6))
        for (index, question) in structureQuestions.enumerated() {
            let skill = skills[question.id] ?? "structure_to_name"
            let firstMoment = moment(study, daysAgo: 3, minutesAgo: 40 - index)
            let isFirstRight = index < 4
            observations.append(StudyObservation(
                id: "seed.v013.aa.struct.first.\(index)", topicID: AminoAcidDeck.topicID, source: .practice,
                occurred: firstMoment,
                body: .attempt(DendriteCore.Attempt(
                    itemID: question.id, cardID: question.id, skill: skill, format: "typed",
                    response: .answered(optionID: isFirstRight ? question.item.acceptedAnswers[0] : "Glycine", isCorrect: isFirstRight, assistance: .none)))))
            if isFirstRight {
                let repeatMoment = moment(study, daysAgo: 1, minutesAgo: 25 - index)
                observations.append(StudyObservation(
                    id: "seed.v013.aa.struct.repeat.\(index)", topicID: AminoAcidDeck.topicID, source: .practice,
                    occurred: repeatMoment,
                    body: .attempt(DendriteCore.Attempt(
                        itemID: question.id, cardID: question.id, skill: skill, format: "typed",
                        response: .answered(optionID: question.item.acceptedAnswers[0], isCorrect: true, assistance: .none)))))
            }
        }

        let codeQuestions = Array((study.deck.questions[.code] ?? []).prefix(6))
        for (index, question) in codeQuestions.enumerated() {
            let skill = skills[question.id] ?? "code_to_name"
            let at = moment(study, daysAgo: 2, minutesAgo: 50 - index)
            observations.append(StudyObservation(
                id: "seed.v013.aa.code.\(index)", topicID: AminoAcidDeck.topicID, source: .practice,
                occurred: at,
                body: .attempt(DendriteCore.Attempt(
                    itemID: question.id, cardID: question.id, skill: skill, format: "typed",
                    response: .answered(optionID: question.item.acceptedAnswers[0], isCorrect: true, assistance: .none)))))
        }

        // Drawing self-grades.
        let grades: [SelfGrade] = [.matched, .matched, .partial, .missed]
        for (index, drawing) in study.drawings.prefix(grades.count).enumerated() {
            observations.append(StudyObservation(
                id: "seed.v013.drawing.\(index)", topicID: drawing.topicID, source: .practice,
                occurred: moment(study, daysAgo: 2, minutesAgo: 20 - index),
                body: .drawingSelfGrade(itemID: drawing.id, grade: grades[index])))
        }

        // Completed gene expression lesson answers and conversation.
        let lessonConversationID = "seed.v013.conv.gene_expression"
        let lessonProgress = LessonProgress(
            answers: [
                GeneExpressionLesson.question.id: GeneExpressionLesson.question.item.keyID,
                GeneExpressionLesson.followUp.id: GeneExpressionLesson.followUp.item.keyID,
            ],
            hinted: [],
            showsConnection: true,
            showsFollowUp: true,
            conversationID: lessonConversationID
        )
        for (index, step) in Lesson.geneExpression.steps.enumerated() {
            let attempt = try step.item.grade(.answer(step.item.keyID, assistance: .none))
            observations.append(StudyObservation(
                id: "seed.v013.gene.\(index)", topicID: StudyModel.lessonTopic, source: .tutor,
                occurred: moment(study, daysAgo: 3, minutesAgo: 15 - index), body: .attempt(attempt)))
        }

        try study.store.append(observations)
        try study.store.saveSetting(Lesson.geneExpression.rawValue, try encodeSorted(lessonProgress))

        try study.store.saveMessages([
            ChatMessage(
                id: "seed.v013.msg.1", conversationID: lessonConversationID, role: .student,
                text: "Why can two cells with the same mRNA level still have different amounts of protein?",
                status: .complete, sent: moment(study, daysAgo: 3, minutesAgo: 12)),
            ChatMessage(
                id: "seed.v013.msg.2", conversationID: lessonConversationID, role: .tutor,
                text: "Translation rate and protein degradation rate both change steady-state protein levels even when mRNA abundance matches.",
                status: .complete, sent: moment(study, daysAgo: 3, minutesAgo: 11)),
            ChatMessage(
                id: "seed.v013.msg.3", conversationID: "topic.enzymes", role: .student,
                text: "How does a competitive inhibitor affect Km and Vmax?",
                status: .complete, sent: moment(study, daysAgo: 2, minutesAgo: 10)),
            ChatMessage(
                id: "seed.v013.msg.4", conversationID: "topic.enzymes", role: .tutor,
                text: "It raises apparent Km while leaving Vmax unchanged because excess substrate can outcompete it.",
                status: .complete, sent: moment(study, daysAgo: 2, minutesAgo: 9)),
        ])

        // Completed study session.
        let grouped = try questionsByTopic(study)
        if let (topicID, questions) = preferredQuestionTopic(grouped, minimumCount: 2) {
            let picked = Array(questions.prefix(4))
            let started = moment(study, daysAgo: 2, minutesAgo: 35)
            let ended = moment(study, daysAgo: 2, minutesAgo: 27)
            let session = PracticeSession(
                id: "seed.v013.session.1", topicID: topicID, length: .fifteen,
                activeMilliseconds: 480_000, started: started, ended: ended)
            let uses = picked.enumerated().map { index, question in
                let isRight = index != picked.count - 1
                let option = isRight ? question.content.keyID : wrongOption(for: question.content)
                return QuestionUse(
                    sessionID: session.id, questionID: question.id, wasHinted: false, optionID: option,
                    used: moment(study, daysAgo: 2, minutesAgo: 34 - index))
            }
            try study.store.startSession(session, uses: uses)
        }

        // Practice exams (one completed with score + mistake, one upcoming).
        let today = study.now().localDay
        let pastExam = PracticeExam(id: "seed.v013.exam.1", name: "Practice exam 1", day: today.adding(days: -7))
        let nextExam = PracticeExam(id: "seed.v013.exam.2", name: "Practice exam 2", day: today.adding(days: 21))
        let examPlan = ExamPlan(exams: [pastExam, nextExam])
        try study.store.saveSetting(ExamPlanModel.key, try encodeSorted(examPlan))

        let loggedPast = LoggedExam(id: pastExam.id, name: pastExam.name, day: pastExam.day)
        try study.store.saveMistake(
            ExamMistake(
                id: "seed.v013.mistake.1", examID: pastExam.id, section: .bioBiochem, topicID: "enzymes",
                reason: .reasoningSlip, note: "Mixed up competitive and noncompetitive inhibition slopes.",
                logged: moment(study, daysAgo: 6, minutesAgo: 20)),
            on: loggedPast, with: nil)

        var scores = ExamScores()
        scores.save(ExamResult(
            exam: loggedPast,
            sections: [.chemPhys: 126, .cars: 127, .bioBiochem: 125, .psychSoc: 128]))
        try study.store.saveSetting(ExamScores.key, try scores.data())
    }

    // MARK: - weak-topic

    private static func seedWeakTopic(_ study: StudyModel) throws {
        try markOnboarded(study, examInDays: 60)

        let grouped = try questionsByTopic(study)
        let (weakTopicID, weakQuestions) = preferredQuestionTopic(grouped, minimumCount: 5)
            ?? preferredQuestionTopic(grouped, minimumCount: 1)
            ?? ("enzymes", [])

        try ensureTopics([weakTopicID], in: study)
        let lessonMoment = moment(study, daysAgo: 4, minutesAgo: 30)
        try study.store.append([
            StudyObservation(
                id: "seed.weak.lesson.0", topicID: weakTopicID, source: .studentLog,
                occurred: lessonMoment, recorded: lessonMoment, body: .exposure),
        ])

        // 5 answered questions (1 right, 4 wrong) 2 days ago => "Needs work" (20%) + 4 due questions today.
        let sample = Array(weakQuestions.prefix(5))
        if !sample.isEmpty {
            let started = moment(study, daysAgo: 2, minutesAgo: 45)
            let ended = moment(study, daysAgo: 2, minutesAgo: 33)
            let session = PracticeSession(
                id: "seed.weak.session.1", topicID: weakTopicID, length: .fifteen,
                activeMilliseconds: 720_000, started: started, ended: ended)
            let uses = sample.enumerated().map { index, question in
                let isRight = index == 0
                let option = isRight ? question.content.keyID : wrongOption(for: question.content)
                return QuestionUse(
                    sessionID: session.id, questionID: question.id, wasHinted: false, optionID: option,
                    used: moment(study, daysAgo: 2, minutesAgo: 44 - index * 2))
            }
            try study.store.startSession(session, uses: uses)
        }

        // Due recall cards: core fact cards reviewed 2 days ago (mix of misses & first successes => due today).
        let coreFacts = study.cards.all.filter { $0.fact != nil && $0.isCore }
        let weakFacts = coreFacts.filter { $0.topicID == weakTopicID }
        let otherFacts = coreFacts.filter { $0.topicID != weakTopicID }
        let dueCards = Array((weakFacts + otherFacts).prefix(6))
        for (index, card) in dueCards.enumerated() {
            let response: FactReview.Response = if card.isTyped {
                index < 4 ? .typed("incorrect guess", isRight: false) : .typed("correct recall", isRight: true)
            } else {
                index < 4 ? .rated(.missed) : .rated(.partial)
            }
            try study.store.append(FactReview(
                id: "seed.weak.fact.\(index)", cardID: card.id, response: response,
                moment: moment(study, daysAgo: 2, minutesAgo: 20 - index)))
        }
    }

    // MARK: - exam-tomorrow

    private static func seedExamTomorrow(_ study: StudyModel) throws {
        try markOnboarded(study, examInDays: 45)
        let today = study.now().localDay

        let priorExam = PracticeExam(id: "seed.exam.prior", name: "Practice exam 1", day: today.adding(days: -7))
        let loggedPrior = LoggedExam(id: priorExam.id, name: priorExam.name, day: priorExam.day)

        // Prior exam mistakes across sections.
        let mistakes: [(String, ExamSection, String?, MistakeReason, String)] = [
            ("seed.exam.mistake.1", .bioBiochem, "enzymes", .didNotKnow, "Forgot how uncompetitive inhibition shifts Km and Vmax together."),
            ("seed.exam.mistake.2", .chemPhys, "circuits", .reasoningSlip, "Summed parallel resistors instead of using reciprocals."),
            ("seed.exam.mistake.3", .cars, nil, .misread, "Missed a negation cue in the question stem."),
        ]
        for (index, item) in mistakes.enumerated() {
            try study.store.saveMistake(
                ExamMistake(
                    id: item.0, examID: priorExam.id, section: item.1, topicID: item.2,
                    reason: item.3, note: item.4, logged: moment(study, daysAgo: 6, minutesAgo: 30 - index)),
                on: loggedPrior, with: nil)
        }

        // Seed a couple of due fact cards so the due-cards prep goal is backed by real scheduled cards.
        let coreFacts = Array(study.cards.all.filter { $0.fact != nil && $0.isCore }.prefix(5))
        for (index, card) in coreFacts.enumerated() {
            let response: FactReview.Response = card.isTyped ? .typed("missed recall", isRight: false) : .rated(.missed)
            try study.store.append(FactReview(
                id: "seed.exam.fact.\(index)", cardID: card.id, response: response,
                moment: moment(study, daysAgo: 3, minutesAgo: 20 - index)))
        }

        // Deterministic prep goals on tomorrow's exam (both checked suggestions and a student goal).
        let since = moment(study, daysAgo: 2).millisecondsSince1970
        var goals: [PrepGoal] = []
        if !coreFacts.isEmpty {
            goals.append(PrepGoal(
                id: "seed.exam.goal.cards",
                title: "Review \(coreFacts.count) due cards",
                why: "These cards are due before your practice exam.",
                check: PrepGoal.Check(
                    since: since, items: coreFacts.map(\.id), needed: coreFacts.count,
                    allowsHelp: false, place: GoalPlace.dueCards.rawValue)))
        }
        let grouped = try questionsByTopic(study)
        if let (topicID, questions) = preferredQuestionTopic(grouped, minimumCount: 3) {
            let chosen = Array(questions.prefix(3))
            let topicName = study.starter?.syllabus.topics.first { $0.id == topicID }?.name ?? study.title(of: topicID)
            goals.append(PrepGoal(
                id: "seed.exam.goal.topic",
                title: "Practice 3 questions on \(topicName)",
                why: "You missed this on Practice exam 1.",
                check: PrepGoal.Check(
                    since: since, items: chosen.map(\.id), needed: chosen.count,
                    allowsHelp: false, place: GoalPlace.topic(topicID).rawValue)))
        }
        goals.append(PrepGoal(
            id: "seed.exam.goal.custom",
            title: "Review Michaelis-Menten and parallel resistor formulas",
            why: "", check: nil, isTicked: false))

        let tomorrowExam = PracticeExam(
            id: "seed.exam.tomorrow", name: "Practice exam 2", day: today.adding(days: 1), goals: goals)
        try study.store.saveSetting(ExamPlanModel.key, try encodeSorted(ExamPlan(exams: [priorExam, tomorrowExam])))

        var scores = ExamScores()
        scores.save(ExamResult(
            exam: loggedPrior,
            sections: [.chemPhys: 125, .cars: 127, .bioBiochem: 126, .psychSoc: 128]))
        try study.store.saveSetting(ExamScores.key, try scores.data())
    }

    // MARK: - open-work

    private static func seedOpenWork(_ study: StudyModel) throws {
        try markOnboarded(study, examInDays: 60)
        let today = study.now().localDay.description
        var openedKeys: [String] = []

        // 1. Unfinished study session.
        let grouped = try questionsByTopic(study)
        if let (topicID, questions) = preferredQuestionTopic(grouped, minimumCount: 2) {
            let started = moment(study, minutesAgo: 30)
            let session = PracticeSession(
                id: "seed.open.session", topicID: topicID, length: .fifteen,
                activeMilliseconds: 180_000, started: started, ended: nil)
            let first = QuestionUse(
                sessionID: session.id, questionID: questions[0].id, wasHinted: false,
                optionID: questions[0].content.keyID, used: moment(study, minutesAgo: 28))
            let second = QuestionUse(
                sessionID: session.id, questionID: questions[1].id, wasHinted: false,
                optionID: nil, used: moment(study, minutesAgo: 25))
            try study.store.startSession(session, uses: [first, second])
            openedKeys.append("session")
        }

        // 2. Unfinished science passage.
        if let passage = study.starter?.passages.first(where: { $0.questions.count >= 2 }) {
            let session = PassageSession(
                id: "seed.open.passage", kind: .practice, section: passage.section,
                started: moment(study, minutesAgo: 45), ended: nil)
            var reserved = session.reserve([passage])
            if !reserved.isEmpty {
                reserved[0].optionID = passage.questions[0].content.keyID
                reserved[0].used = moment(study, minutesAgo: 42)
            }
            try study.store.startPassages(session, reserving: reserved)

            struct PassagePlace: Encodable { let session, question: String; let scroll: Double }
            let place = PassagePlace(session: session.id, question: passage.questions[1].id, scroll: 0.35)
            try study.store.saveSetting("passage.place", try encodeSorted(place))
            openedKeys.append("passage")
        }

        // 3. Unfinished guided lesson.
        if let library = study.factCards {
            let lessons = GuidedLessonShelf.bundled(library)
            if let lesson = lessons.first(where: { $0.id == "lesson.enzymes" && $0.questions.count >= 2 })
                ?? lessons.first(where: { $0.questions.count >= 2 }) {
                try ensureTopics([lesson.topicID], in: study)
                let firstQuestion = lesson.questions[0]
                let attempt = try firstQuestion.item.grade(.answer(firstQuestion.item.keyID, assistance: .none))
                let place = GuidedLessonShelf.Place(
                    lessonID: lesson.id,
                    questionID: lesson.questions[1].id,
                    tried: [firstQuestion.id: [firstQuestion.item.keyID]],
                    hinted: [],
                    shown: []
                )
                try study.store.append(
                    [StudyObservation(
                        id: "seed.open.guided.0", topicID: lesson.topicID, source: .practice,
                        occurred: moment(study, minutesAgo: 55), body: .attempt(attempt))],
                    with: ("lessons.open", try encodeSorted([place]))
                )
                openedKeys.append("guided.\(lesson.id)")
            }
        }

        // Record recency so Today surfaces the open session in the hero and the passage + lesson in "Jump back in".
        struct OpenedEntry: Encodable { let key, day: String }
        let entries = openedKeys.map { OpenedEntry(key: $0, day: today) }
        try study.store.saveSetting(OpenWorkModel.key, try encodeSorted(entries))
    }

    // MARK: - long-history

    private static func seedLongHistory(_ study: StudyModel) throws {
        try markOnboarded(study, examInDays: 80)

        let syllabusTopics = (study.starter?.syllabus ?? study.factCards?.syllabus)?.topics ?? []
        let allTopicIDs = syllabusTopics.map(\.id)
        try ensureTopics(allTopicIDs, in: study)

        let skills = try cardSkills(in: study)
        let structureCards = study.cards.all.filter { $0.isStructure && $0.isTyped && skills[$0.id] != nil }
        let drawings = study.drawings
        let factCards = study.cards.all.filter { $0.fact != nil || $0.isDrill }
        let lessons = study.factCards.map { GuidedLessonShelf.bundled($0) } ?? []
        let lessonQuestions = lessons.flatMap { lesson in lesson.questions.map { (lesson.topicID, $0.id) } }
        let grouped = try questionsByTopic(study)
        let questionTopics = grouped.keys.sorted()

        var rng = SeededRandom(seed: 2026_01_01)
        let now = study.now()
        let zone = TimeZone(identifier: now.timeZoneID) ?? .current
        func momentAt(fraction: Double) -> StudyMoment {
            let secondsAgo = (1.0 - fraction) * 90.0 * 86_400.0 + 3_600.0
            return StudyMoment(now.instant.addingTimeInterval(-secondsAgo), in: zone)
        }

        // 1. 1,200 synthetic study observations (structure answers, lesson steps, drawings) + 30 logged lessons in one batch.
        var observations: [StudyObservation] = []
        observations.reserveCapacity(1_230)

        let lessonTopicPool = allTopicIDs.isEmpty ? [StudyModel.lessonTopic, AminoAcidDeck.topicID] : allTopicIDs
        for index in 0..<30 {
            let topicID = lessonTopicPool[(index * 7) % lessonTopicPool.count]
            let at = momentAt(fraction: Double(index) / 30.0)
            observations.append(StudyObservation(
                id: "seed.long.exposure.\(index)", topicID: topicID, source: .studentLog,
                occurred: at, recorded: at, body: .exposure))
        }

        for index in 0..<1_200 {
            let fraction = Double(index) / 1_200.0
            let at = momentAt(fraction: fraction)
            let isRight = Int(rng.next() % 100) < 74
            let bucket = index % 10

            if bucket < 5, !structureCards.isEmpty {
                let window = max(1, min(structureCards.count, Int(Double(structureCards.count) * max(0.2, fraction))))
                let card = structureCards[Int(rng.next() % UInt64(window))]
                let skill = skills[card.id] ?? "structure_to_name"
                observations.append(StudyObservation(
                    id: "seed.long.obs.\(index)", topicID: card.topicID, source: .practice,
                    occurred: at,
                    body: .attempt(DendriteCore.Attempt(
                        itemID: card.id, cardID: card.id, skill: skill, format: "typed",
                        response: .answered(optionID: isRight ? "answer" : "guess", isCorrect: isRight, assistance: .none)))))
            } else if bucket < 8, !lessonQuestions.isEmpty {
                let (topicID, itemID) = lessonQuestions[index % lessonQuestions.count]
                observations.append(StudyObservation(
                    id: "seed.long.obs.\(index)", topicID: topicID, source: .practice,
                    occurred: at,
                    body: .attempt(DendriteCore.Attempt(
                        itemID: itemID, skill: "guided_step", format: "choice",
                        response: .answered(optionID: "a", isCorrect: isRight, assistance: .none)))))
            } else if !drawings.isEmpty {
                let drawing = drawings[index % drawings.count]
                let grade: SelfGrade = isRight ? .matched : (index % 3 == 0 ? .partial : .missed)
                observations.append(StudyObservation(
                    id: "seed.long.obs.\(index)", topicID: drawing.topicID, source: .practice,
                    occurred: at, body: .drawingSelfGrade(itemID: drawing.id, grade: grade)))
            } else if let fallback = structureCards.first, let skill = skills[fallback.id] {
                observations.append(StudyObservation(
                    id: "seed.long.obs.\(index)", topicID: fallback.topicID, source: .practice,
                    occurred: at,
                    body: .attempt(DendriteCore.Attempt(
                        itemID: fallback.id, cardID: fallback.id, skill: skill, format: "typed",
                        response: .answered(optionID: isRight ? "answer" : "guess", isCorrect: isRight, assistance: .none)))))
            }
        }
        try study.store.append(observations)

        // 2. 400 fact/drill reviews across topics.
        if !factCards.isEmpty {
            for index in 0..<400 {
                let fraction = Double(index) / 400.0
                let window = max(20, Int(Double(factCards.count) * max(0.15, fraction)))
                let card = factCards[Int(rng.next() % UInt64(min(factCards.count, window)))]
                let isRight = Int(rng.next() % 100) < 76
                let response: FactReview.Response = card.isTyped
                    ? .typed(isRight ? "answer" : "guess", isRight: isRight)
                    : .rated(isRight ? .matched : .missed)
                try study.store.append(FactReview(
                    id: "seed.long.fact.\(index)", cardID: card.id, response: response,
                    moment: momentAt(fraction: fraction)))
            }
        }

        // 3. 400 question-bank answers across sessions (each session uses distinct questions).
        if !questionTopics.isEmpty {
            var remaining = 400
            var sessionIndex = 0
            while remaining > 0 {
                let topicID = questionTopics[sessionIndex % questionTopics.count]
                let pool = grouped[topicID] ?? []
                guard !pool.isEmpty else { break }
                let batchSize = min(remaining, min(pool.count, 5))
                let fraction = Double(400 - remaining) / 400.0
                let started = momentAt(fraction: fraction)
                let ended = StudyMoment(started.instant.addingTimeInterval(Double(batchSize * 75)), in: zone)
                let session = PracticeSession(
                    id: "seed.long.session.\(sessionIndex)", topicID: topicID, length: .fifteen,
                    activeMilliseconds: batchSize * 75_000, started: started, ended: ended)
                let offset = (sessionIndex * 3) % pool.count
                var uses: [QuestionUse] = []
                uses.reserveCapacity(batchSize)
                for step in 0..<batchSize {
                    let question = pool[(offset + step) % pool.count]
                    let isRight = Int(rng.next() % 100) < 72
                    let option = isRight ? question.content.keyID : wrongOption(for: question.content)
                    let used = StudyMoment(started.instant.addingTimeInterval(Double((step + 1) * 60)), in: zone)
                    uses.append(QuestionUse(
                        sessionID: session.id, questionID: question.id, wasHinted: false, optionID: option, used: used))
                }
                try study.store.startSession(session, uses: uses)
                remaining -= batchSize
                sessionIndex += 1
            }
        }
    }
}
#endif
