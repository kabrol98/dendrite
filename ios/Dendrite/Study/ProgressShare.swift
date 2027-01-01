import DendriteCore
import DendriteStoreSQLite
import Foundation
import Observation

/// Everything that can leave the iPad when the student shares her progress. Both files are made from this alone.
/// It is filled in field by field and never from the database as a whole, so a new record stays out until it is added here
/// and to `ProgressShare.included`. Raise `version` when a field changes its meaning.
struct SharedProgress: Encodable, Equatable {
    struct Features: Encodable, Equatable {
        var factCardAnswers = 0, structureCardAnswers = 0, drawingsRated = 0, lessonAnswers = 0, studySessions = 0
        var lessonsLogged = 0, examMistakesLogged = 0, practiceExamsPlanned = 0, cardsMarkedKnown = 0, questionsAddedByChatGPT = 0
    }
    /// By the latest answer without help to each question and card, as on Progress.
    struct Topic: Encodable, Equatable {
        let id, name, label: String
        let questionsRight, questionsAnswered, cardsRight, cardsAnswered: Int
    }
    struct Answer: Encodable, Equatable {
        enum Kind: String, Encodable { case question, factCard, structureCard, drawing, lessonQuestion }
        enum Result: String, Encodable { case right, rightWithHelp, wrong, answerShown, hintOnly, skipped, ratedGotIt, ratedPartly, ratedMissedIt, saidItWasRight }
        let day: String
        let kind: Kind
        /// A syllabus ID. Missing for a topic the student made up.
        let topic: String?
        /// A question or card that ships with the app or was added by it.
        let item: String?
        let result: Result
    }
    struct Session: Encodable, Equatable {
        let day: String
        /// Missing for a review across topics.
        let topic: String?
        /// 0 for no limit.
        let minutesChosen, secondsSpent: Int
        let isFinished: Bool
    }
    struct LoggedLesson: Encodable, Equatable { let day: String; let topic: String? }
    struct ExamMistake: Encodable, Equatable {
        /// Tells exams apart without their names: 1 is the earliest.
        let exam: Int
        let section: String
        let topic: String?
        let reason: String
    }
    struct Flagged: Encodable, Equatable, Identifiable {
        enum Kind: String, Encodable { case question, factCard }
        let id: String
        let kind: Kind
        let question: String
        var note: String?
    }

    var version = 1
    let appVersion, madeOn: String
    let daysUsed: Int
    let firstDay, lastDay: String?
    let studySessionSeconds: Int
    let cardsDue, questionsDue: Int
    /// Records this version of the app can't read, so they are missing below.
    let unreadableRecords: Int
    let features: Features
    let topics: [Topic]
    let answers: [Answer]
    let sessions: [Session]
    let loggedLessons: [LoggedLesson]
    let examMistakes: [ExamMistake]
    var flagged: [Flagged]
}

extension SharedProgress {
    @MainActor init(study: StudyModel, sessions: PracticeModel, plan: RecallPlan, exams: ExamPlanModel, notes: [String: String]) {
        let syllabus = study.starter?.syllabus ?? study.factCards?.syllabus ?? CardLibrary.bundledSyllabus()
        let known = Dictionary((syllabus?.topics ?? []).map { ($0.id, $0) }) { first, _ in first }
        // The student can make topics and name them, so only the syllabus's own IDs and names are used.
        func topic(_ id: String?) -> String? { id.flatMap { known[$0]?.id } }
        // A lesson is logged under a title. One that names a syllabus topic counts for it, and only that topic's ID is used.
        let lessonTopics = syllabus.map(TopicStrengths.LessonTopics.init), titled = Dictionary(study.curriculum.topics.map { ($0.id, $0) }) { first, _ in first }
        func lessonTopic(_ id: String) -> String? { lessonTopics?.broadTopic(of: titled[id] ?? DendriteCore.Topic(id: id)) }
        func card(_ id: String?) -> String? { id.flatMap { study.cards.card($0)?.id } }
        func rated(_ grade: SelfGrade) -> Answer.Result { switch grade { case .matched: .ratedGotIt; case .partial: .ratedPartly; case .missed: .ratedMissedIt } }

        let bank = sessions.bank, log = exams.mistakes.log, facts = study.schedule?.record ?? FactRecord()
        var answers: [(at: Int64, answer: Answer)] = [], lessons: [LoggedLesson] = [], days: Set<LocalDay> = [], features = Features()
        func add(_ moment: StudyMoment, _ kind: Answer.Kind, _ topic: String?, _ item: String?, _ result: Answer.Result) {
            days.insert(moment.localDay)
            answers.append((moment.millisecondsSince1970, Answer(day: moment.localDay.description, kind: kind, topic: topic, item: item, result: result)))
        }

        for observation in study.history.entries.map(\.observation) {
            switch observation.body {
            case .retraction: break
            case .exposure:
                // A lesson can be logged for an earlier day. She used the app on the day she logged it.
                days.insert(observation.recorded.localDay)
                lessons.append(LoggedLesson(day: observation.occurred.localDay.description, topic: lessonTopic(observation.topicID)))
            case .drawingSelfGrade(let id, let grade):
                features.drawingsRated += 1
                add(observation.occurred, .drawing, topic(observation.topicID), card(id), rated(grade))
            case .attempt(let attempt):
                // What was typed is in the answer too, and is left out.
                let result: Answer.Result = switch attempt.response {
                case .skipped: .skipped
                case .revealed: .answerShown
                case .answered(_, let isCorrect, let help): !isCorrect ? .wrong : help == .none ? .right : .rightWithHelp
                }
                if attempt.cardID == nil { features.lessonAnswers += 1 } else { features.structureCardAnswers += 1 }
                add(observation.occurred, attempt.cardID == nil ? .lessonQuestion : .structureCard, topic(observation.topicID), card(attempt.cardID), result)
            }
        }
        for review in facts.reviews {
            let result: Answer.Result = switch review.response {
            case .typed(_, let isRight): isRight ? .right : .wrong
            case .shown: .answerShown
            case .rated(let grade): rated(grade)
            case .claimed: .saidItWasRight
            }
            add(review.moment, .factCard, topic(study.cards.card(review.cardID)?.topicID), card(review.cardID), result)
        }
        let questions = Dictionary(bank.record.questions.map { ($0.id, $0) }) { first, _ in first }
        for use in bank.record.uses {
            guard let question = questions[use.questionID], use.wasHinted || use.optionID != nil else { continue }
            let result: Answer.Result = use.optionID == nil ? .hintOnly : use.optionID != question.content.keyID ? .wrong : use.wasHinted ? .rightWithHelp : .right
            add(use.used, .question, topic(question.topicID), question.id, result)
        }
        for session in bank.record.sessions { days.insert(session.started.localDay) }
        for mistake in log.mistakes { days.insert(mistake.logged.localDay) }

        let examOrder = log.exams.sorted { ($0.day, $0.id) < ($1.day, $1.id) }.map(\.id)
        let examNumbers = Dictionary(uniqueKeysWithValues: (examOrder + Set(log.mistakes.map(\.examID)).subtracting(examOrder).sorted()).enumerated().map { ($1, $0 + 1) })

        features.factCardAnswers = facts.reviews.count
        features.studySessions = bank.record.sessions.count
        features.lessonsLogged = lessons.count
        features.examMistakesLogged = log.mistakes.count
        features.practiceExamsPlanned = exams.exams.count
        features.cardsMarkedKnown = study.schedule?.cards(marked: .known).count ?? 0
        features.questionsAddedByChatGPT = bank.record.questions.count { $0.origin == .generated }

        let standings = syllabus.map {
            TopicStrengths(syllabus: $0, curriculum: study.curriculum, history: study.history, bank: bank, cards: study.schedule, mistakes: log).standings
        } ?? []
        (appVersion, madeOn) = (AppInfo.version, study.now().localDay.description)
        (daysUsed, firstDay, lastDay) = (days.count, days.min()?.description, days.max()?.description)
        studySessionSeconds = bank.record.sessions.reduce(0) { $0 + $1.activeMilliseconds } / 1000
        cardsDue = plan.offer.map { $0.due.count + $0.waiting.count(where: study.schedule?.isSeen ?? { _ in false }) } ?? 0
        questionsDue = sessions.dueCount
        unreadableRecords = bank.record.unreadable + facts.unreadable + log.unreadable
        self.features = features
        topics = standings.filter { $0.answers.total > 0 }.map {
            Topic(id: $0.id, name: $0.topic.name, label: $0.strength.title, questionsRight: $0.questions.correct, questionsAnswered: $0.questions.total,
                  cardsRight: $0.cards.correct, cardsAnswered: $0.cards.total)
        }
        self.answers = answers.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element.answer)
        self.sessions = bank.record.sessions.map {
            Session(day: $0.started.localDay.description, topic: topic($0.topicID), minutesChosen: $0.length.rawValue, secondsSpent: $0.activeMilliseconds / 1000, isFinished: $0.ended != nil)
        }
        loggedLessons = lessons
        examMistakes = log.mistakes.map { ExamMistake(exam: examNumbers[$0.examID] ?? 0, section: $0.section.rawValue, topic: topic($0.topicID), reason: $0.reason.rawValue) }
        func note(_ id: String) -> String? {
            let text = (notes[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        flagged = bank.hidden.map { Flagged(id: $0.id, kind: .question, question: $0.content.prompt, note: note($0.id)) }
            + (study.schedule?.cards(marked: .flagged) ?? []).compactMap { card in card.fact.map { Flagged(id: $0.id, kind: .factCard, question: $0.prompt, note: note($0.id)) } }
    }

    // MARK: The two files

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// The summary, in plain words.
    var text: String {
        func part(_ title: String, _ lines: [String]) -> String { ([title] + lines.map { "- " + $0 }).joined(separator: "\n") }
        var parts = ["Dendrite study progress\nMade on \(madeOn) with Dendrite \(appVersion)"]
        guard daysUsed > 0 || !flagged.isEmpty else { return (parts + ["No study records yet." + unreadableNote]).joined(separator: "\n\n") + "\n" }

        var use = ["Days used: \(daysUsed)" + (firstDay.flatMap { first in lastDay.map { first == $0 ? " (\(first))" : " (\(first) to \($0))" } } ?? "")]
        use.append("Time in study sessions: \(studySessionSeconds == 0 ? "none" : studySessionSeconds < 60 ? "under 1 min" : "\(studySessionSeconds / 60) min"). Time on cards and lessons isn’t recorded.")
        use.append("Due now: \(cardsDue) \(cardsDue == 1 ? "card" : "cards"), \(questionsDue) \(questionsDue == 1 ? "question" : "questions")")
        parts.append(part("Use", use))

        let counts = [
            ("Fact card answers", features.factCardAnswers), ("Amino acid and functional group answers", features.structureCardAnswers), ("Drawings rated", features.drawingsRated),
            ("Lesson answers", features.lessonAnswers), ("Study sessions", features.studySessions), ("Lessons logged", features.lessonsLogged),
            ("Exam mistakes logged", features.examMistakesLogged), ("Practice exams planned", features.practiceExamsPlanned),
            ("Cards marked “I know this already”", features.cardsMarkedKnown), ("Questions added by ChatGPT", features.questionsAddedByChatGPT),
        ]
        let unused = counts.filter { $0.1 == 0 }.map(\.0)
        parts.append(part("Features used", counts.filter { $0.1 > 0 }.map { "\($0.0): \($0.1)" } + (unused.isEmpty ? [] : ["Not used yet: \(unused.joined(separator: ", "))"])))

        parts.append(part("Results by topic, from the latest answers without help", topics.isEmpty ? ["None yet"] : topics.map { topic in
            let shares = [(topic.questionsRight, topic.questionsAnswered, "questions"), (topic.cardsRight, topic.cardsAnswered, "cards")]
                .filter { $0.1 > 0 }.map { "\($0.0) of \($0.1) \($0.2) right" }
            return "\(topic.name): \(shares.joined(separator: ", ")). \(topic.label)"
        }))

        parts.append(part("Practice exam mistakes", examMistakes.isEmpty ? ["None logged"] : mistakeLines))
        parts.append(part("Marked as looking wrong", flagged.isEmpty ? ["None"] : flagged.map { item in
            "\(item.id): \(item.question)" + (item.note.map { "\n  Note: \($0)" } ?? "")
        }))
        if unreadableRecords > 0 { parts.append(unreadableNote.trimmingCharacters(in: .whitespaces)) }
        return parts.joined(separator: "\n\n") + "\n"
    }

    private var unreadableNote: String {
        unreadableRecords == 0 ? "" : " \(unreadableRecords) saved \(unreadableRecords == 1 ? "record" : "records") can’t be read by this version, so \(unreadableRecords == 1 ? "it is" : "they are") missing here."
    }

    /// One line for each topic, with how often each reason was given.
    private var mistakeLines: [String] {
        let names = CardLibrary.bundledSyllabus().map { Dictionary($0.topics.map { ($0.id, $0.name) }) { first, _ in first } } ?? [:]
        func name(_ mistake: ExamMistake) -> String {
            let section = ExamSection(rawValue: mistake.section)
            return mistake.topic.flatMap { names[$0] } ?? (section?.hasTopics == false ? section!.title : "A topic no longer listed")
        }
        var order: [String] = [], reasons: [String: [String]] = [:]
        for mistake in examMistakes {
            let name = name(mistake)
            if reasons[name] == nil { order.append(name) }
            reasons[name, default: []].append(mistake.reason)
        }
        return order.map { name in
            let counts = MistakeReason.allCases.compactMap { reason -> String? in
                let count = reasons[name]!.count { $0 == reason.rawValue }
                return count == 0 ? nil : "\(reason.title) (\(count))"
            }
            return "\(name): \(counts.joined(separator: ", "))"
        }
    }
}

/// The two files while the share sheet is open. They are deleted once nothing holds them.
struct SharedFiles: Identifiable {
    let folder: TemporaryFolder
    let summary, data: URL
    var id: URL { summary }

    init(_ progress: SharedProgress, in parent: URL) throws {
        folder = try TemporaryFolder(in: parent)
        summary = folder.url.appending(path: "Dendrite progress \(progress.madeOn).txt")
        data = folder.url.appending(path: "Dendrite progress \(progress.madeOn).json")
        try Data(progress.text.utf8).write(to: summary)
        try progress.data().write(to: data)
    }
}

/// Sharing progress by hand. Nothing here uses the network or runs by itself.
@MainActor @Observable
final class ProgressShare {
    /// What the screen says. Keep both in step with `SharedProgress`.
    static let included = [
        "Days you used Dendrite, and time in study sessions",
        "The day, topic and result of each answer and drawing, and the day and topic of each session and logged lesson",
        "Results by topic, and how many reviews are due",
        "How much you used each part of the app",
        "Practice exam mistakes: the section, topic and reason",
        "Questions and cards you marked as wrong, with any note you add below",
        "The app’s version, and the day you share",
    ]
    static let excluded = [
        "Chats with your tutor",
        "Your drawings. Only how you rated them is included",
        "What you typed as answers, and topic names you typed",
        "Exam names, dates and notes",
        "Your name and your tutor’s name",
        "Your ChatGPT sign-in",
    ]
    static let maximumNote = 500
    /// Emptied when the app opens, in case it was closed partway.
    nonisolated static let workFolder = URL.temporaryDirectory.appending(path: "Shared")
    nonisolated static let notesKey = "share.notes"

    private let study: StudyModel
    private let sessions: PracticeModel
    private let plan: RecallPlan
    private let exams: ExamPlanModel
    private let folder: URL
    @ObservationIgnored private let generation: Int
    /// By the ID of what was marked. Kept until the student clears them, like other drafts.
    private var notes: [String: String]
    private(set) var progress: SharedProgress
    private(set) var notice: String?
    var files: SharedFiles?

    init(study: StudyModel, sessions: PracticeModel, plan: RecallPlan, exams: ExamPlanModel, folder: URL = workFolder) {
        (self.study, self.sessions, self.plan, self.exams, self.folder) = (study, sessions, plan, exams, folder)
        generation = study.generation
        let notes: [String: String] = study.load(Self.notesKey) ?? [:]
        self.notes = notes
        progress = SharedProgress(study: study, sessions: sessions, plan: plan, exams: exams, notes: notes)
    }

    /// Reads the records again, so the screen and both files always say the same.
    func refresh() {
        sessions.refresh()
        plan.refresh()
        exams.refresh()
        update()
    }
    private func update() { progress = SharedProgress(study: study, sessions: sessions, plan: plan, exams: exams, notes: notes) }

    func note(on id: String) -> String { notes[id] ?? "" }
    func setNote(_ text: String, on id: String) {
        guard study.generation == generation, text != note(on: id) else { return }
        notes[id] = text.isEmpty ? nil : String(text.prefix(Self.maximumNote))
        study.save(Self.notesKey, notes.isEmpty ? nil : notes)
    }

    func prepare() {
        notice = nil
        update()
        do { files = try SharedFiles(progress, in: folder) } catch {
            notice = "The files could not be made. Check that the iPad has free storage, then try again."
        }
    }

    func finish(shared: Bool) {
        files = nil
        notice = shared ? "Done. Dendrite deleted its own copies of the files." : nil
    }
}
