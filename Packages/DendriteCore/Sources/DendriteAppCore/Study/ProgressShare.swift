import DendriteCore
import DendriteStoreSQLite
import Foundation
import Observation

/// Everything that can leave the iPad when the student shares her progress. Both files are made from this alone.
/// It is filled in field by field and never from the database as a whole, so a new record stays out until it is added here
/// and to `ProgressShare.included`. Raise `version` when a field changes its meaning.
public struct SharedProgress: Encodable, Equatable, Sendable {
    public struct Features: Encodable, Equatable, Sendable {
        public var factCardAnswers = 0, structureCardAnswers = 0, drawingsRated = 0, lessonAnswers = 0, studySessions = 0, checkUps = 0, passagesOpened = 0, timedSections = 0
        public var lessonsLogged = 0, examMistakesLogged = 0, practiceExamsPlanned = 0, cardsMarkedKnown = 0, questionsAddedByChatGPT = 0
    }
    /// By the latest answer without help to each question and card, as on Progress.
    public struct Topic: Encodable, Equatable, Sendable {
        public let id, name, label: String
        public let questionsRight, questionsAnswered, cardsRight, cardsAnswered: Int
    }
    public struct Answer: Encodable, Equatable, Sendable {
        public enum Kind: String, Encodable, Sendable { case question, passageQuestion, factCard, structureCard, drawing, lessonQuestion }
        public enum Result: String, Encodable, Sendable { case right, rightWithHelp, rightAfterSeeingIt, wrong, answerShown, hintOnly, skipped, ratedGotIt, ratedPartly, ratedMissedIt, saidItWasRight }
        public let day: String
        public let kind: Kind
        /// A syllabus ID. Missing for a topic the student made up.
        public let topic: String?
        /// A question or card that ships with the app, or the random ID of a question ChatGPT wrote.
        public let item: String?
        public let result: Result
    }
    public struct Session: Encodable, Equatable, Sendable {
        public let day: String
        /// Missing for a review across topics and a short check-up.
        public let topic: String?
        /// 0 for no limit.
        public let minutesChosen, secondsSpent: Int
        public let isFinished, isCheckUp: Bool
    }
    /// One that has ended. A question without an answer counts as not right.
    public struct TimedSection: Encodable, Equatable, Sendable {
        public let day, section: String
        public let minutesAllowed, secondsSpent, questionsRight, questions: Int
    }
    public struct LoggedLesson: Encodable, Equatable, Sendable { public let day: String; public let topic: String? }
    public struct ExamMistake: Encodable, Equatable, Sendable {
        /// Tells exams apart without their names: 1 is the earliest of all she planned or logged.
        public let exam: Int
        public let section: String
        public let topic: String?
        public let reason: String
    }
    public struct Flagged: Encodable, Equatable, Sendable {
        public enum Kind: String, Encodable, Sendable { case question, questionByChatGPT, factCard, equationCard, pathwayCard }
        /// As `Answer.item`.
        public let id: String?
        public let kind: Kind
        public let question: String
        public var note: String?
        /// The ID it is saved under, which its note goes by. Not shared, since a restored file could hold any text there.
        public let key: String
        public enum CodingKeys: CodingKey { case id, kind, question, note }
    }

    public var version = 1
    public let appVersion, madeOn: String
    public let daysUsed: Int
    public let firstDay, lastDay: String?
    public let studySessionSeconds: Int
    public let cardsDue, questionsDue: Int
    /// Records this version of the app can't read, so they are missing below.
    public let unreadableRecords: Int
    public let features: Features
    public let topics: [Topic]
    public let answers: [Answer]
    public let sessions: [Session]
    public let timedSections: [TimedSection]
    public let loggedLessons: [LoggedLesson]
    public var examMistakes: [ExamMistake]
    public var flagged: [Flagged]
}

/// A copy of the records that `SharedProgress` is worked out from, so that can happen off the main thread.
public struct ShareRecords: Sendable {
    public let now: StudyMoment
    public var syllabus: Syllabus?
    /// The questions that ship with this version, with those of passages.
    public var shipped: [BankQuestion] = []
    public var cards = RecallCards()
    public var curriculum = Curriculum()
    public var history = StudyHistory([])
    public var bank = QuestionBank(BankSnapshot())
    /// The answers in it are in `bank` too.
    public var passages = PassageRecord()
    public var schedule: CardSchedule?
    public var mistakes = MistakeLog()
    /// What she went over with the answers in view, which the labels leave out.
    public var discussed = Discussions()
    /// The whole calendar, by the exams' IDs.
    public var examDays: [String: LocalDay] = [:]
    public var cardsDue = 0
}

extension ShareRecords {
    /// `nil` while any of it can't be read, since what is missing would count as zero.
    @MainActor public init?(study: StudyModel, sessions: PracticeModel, plan: RecallPlan, exams: ExamPlanModel) {
        guard let saved = try? study.store.passages(), !sessions.isUnreadable, !sessions.isBehind, study.schedule != nil, !exams.isUnreadable, !exams.mistakes.isUnreadable else { return nil }
        (now, syllabus, shipped) = (study.now(), study.starter?.syllabus ?? study.factCards?.syllabus, study.starter?.allQuestions ?? [])
        shipped += (study.starter?.passages ?? []).flatMap(\.questions).compactMap { BankQuestion(topicID: $0.topicID, origin: .starter, content: $0.content) }
        passages = saved
        (cards, curriculum, history, schedule) = (study.cards, study.curriculum, study.history, study.schedule)
        (bank, mistakes, discussed) = (sessions.bank, exams.mistakes.log, study.discussed)
        examDays = Dictionary(exams.exams.map { ($0.id, $0.day) }) { first, _ in first }
        cardsDue = plan.offer.map { $0.due.count + $0.waiting.count(where: study.schedule?.isSeen ?? { _ in false }) } ?? 0
    }
}

extension SharedProgress {
    /// Without notes, which are added as they are typed.
    public init(_ records: ShareRecords) {
        let syllabus = records.syllabus ?? CardLibrary.bundledSyllabus(), bank = records.bank, log = records.mistakes, schedule = records.schedule
        let known = Set((syllabus?.topics ?? []).map(\.id)), shipped = Dictionary(records.shipped.map { ($0.id, $0) }) { first, _ in first }
        // The student can make topics and name them, and a restored file can hold any text as an ID. So only IDs that ship with the app are used,
        // and random ones.
        func topic(_ id: String?) -> String? { id.flatMap { known.contains($0) ? $0 : nil } }
        func item(_ question: BankQuestion) -> String? {
            switch question.origin {
            case .starter: shipped[question.id]?.id
            case .generated: UUID(uuidString: question.id)?.uuidString
            }
        }
        // A lesson is logged under a title. One that names a syllabus topic counts for it, and only that topic's ID is used.
        let lessonTopics = syllabus.map(TopicStrengths.LessonTopics.init), titled = Dictionary(records.curriculum.topics.map { ($0.id, $0) }) { first, _ in first }
        func lessonTopic(_ id: String) -> String? { lessonTopics?.broadTopic(of: titled[id] ?? DendriteCore.Topic(id: id)) }
        func rated(_ grade: SelfGrade) -> Answer.Result { switch grade { case .matched: .ratedGotIt; case .partial: .ratedPartly; case .missed: .ratedMissedIt } }

        let facts = schedule?.record ?? FactRecord()
        var answers: [(at: Int64, answer: Answer)] = [], lessons: [LoggedLesson] = [], days: Set<LocalDay> = []
        func add(_ moment: StudyMoment, _ kind: Answer.Kind, _ topic: String?, _ item: String?, _ result: Answer.Result) {
            answers.append((moment.millisecondsSince1970, Answer(day: moment.localDay.description, kind: kind, topic: topic, item: item, result: result)))
        }

        // Anything she did makes a day one she used the app on. Answers to what is hidden, marked as wrong or withdrawn are not results, though.
        for observation in records.history.entries.map(\.observation) {
            // A lesson can be logged for an earlier day. She used the app on the day she logged it.
            days.insert(observation.body == .exposure ? observation.recorded.localDay : observation.occurred.localDay)
            switch observation.body {
            case .retraction: break
            case .exposure: lessons.append(LoggedLesson(day: observation.occurred.localDay.description, topic: lessonTopic(observation.topicID)))
            case .drawingSelfGrade(let id, let grade):
                if let card = records.cards.card(id) { add(observation.occurred, .drawing, topic(observation.topicID), card.id, rated(grade)) }
            case .attempt(let attempt):
                // What was typed is in the answer too, and is left out.
                let result: Answer.Result = switch attempt.response {
                case .skipped: .skipped
                case .revealed: .answerShown
                case .answered(_, let isCorrect, let help): !isCorrect ? .wrong : help != .none ? .rightWithHelp : attempt.isAfterSeeing(records.discussed, at: observation.occurred) ? .rightAfterSeeingIt : .right
                }
                if let id = attempt.cardID {
                    if let card = records.cards.card(id) { add(observation.occurred, .structureCard, topic(observation.topicID), card.id, result) }
                } else {
                    add(observation.occurred, .lessonQuestion, topic(observation.topicID), nil, result)
                }
            }
        }
        for review in facts.reviews {
            days.insert(review.moment.localDay)
            guard let card = records.cards.card(review.cardID), schedule?.has(.flagged, card.id) != true else { continue }
            let result: Answer.Result = switch review.response {
            case .typed(_, let isRight): !isRight ? .wrong : schedule?.isAfterSeeing(review) == true ? .rightAfterSeeingIt : .right
            case .shown: .answerShown
            case .rated(let grade): rated(grade)
            case .claimed: .saidItWasRight
            }
            add(review.moment, .factCard, topic(card.topicID), card.id, result)
        }
        for use in bank.record.uses {
            days.insert(use.used.localDay)
            guard let question = bank.question(use.questionID), use.wasHinted || use.optionID != nil else { continue }
            let result: Answer.Result = switch bank.result(of: use) {
            case .right: .right
            case .helped: .rightWithHelp
            case .seen: .rightAfterSeeingIt
            case .wrong: .wrong
            case nil: .hintOnly
            }
            add(use.used, question.passageID == nil ? .question : .passageQuestion, topic(question.topicID), item(question), result)
        }
        let marked = Array(bank.record.flags.values) + facts.marks.values.flatMap(\.values)
        for moment in marked where moment != BankSnapshot.unknownTime { days.insert(moment.localDay) }
        for session in bank.record.sessions { days.formUnion([session.started, session.ended].compactMap { $0?.localDay }) }
        for session in records.passages.sessions { days.formUnion([session.started, session.ended].compactMap { $0?.localDay }) }
        for mistake in log.mistakes { days.insert(mistake.logged.localDay) }

        // Exams without mistakes count too, so her second exam is never called the first. A log can outlast its exam.
        let examDays = records.examDays.merging(log.exams.map { ($0.id, $0.day) }) { planned, _ in planned }
        let examOrder = examDays.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map(\.key)
        let examNumbers = Dictionary(uniqueKeysWithValues: (examOrder + Set(log.mistakes.map(\.examID)).subtracting(examOrder).sorted()).enumerated().map { ($1, $0 + 1) })

        let counts = answers.reduce(into: [:]) { $0[$1.answer.kind, default: 0] += 1 }
        features = Features(
            factCardAnswers: counts[.factCard] ?? 0, structureCardAnswers: counts[.structureCard] ?? 0, drawingsRated: counts[.drawing] ?? 0, lessonAnswers: counts[.lessonQuestion] ?? 0,
            studySessions: bank.record.sessions.count { !$0.isCheckUp }, checkUps: bank.record.sessions.count(where: \.isCheckUp), passagesOpened: records.passages.sessions.count { $0.kind == .practice }, timedSections: records.passages.sessions.count { $0.kind == .timed }, lessonsLogged: lessons.count, examMistakesLogged: log.mistakes.count, practiceExamsPlanned: records.examDays.count,
            cardsMarkedKnown: schedule?.cards(marked: .known).count ?? 0, questionsAddedByChatGPT: bank.record.questions.count { $0.origin == .generated })

        // Topic results already leave out questions and facts that are hidden or withdrawn, but not a withdrawn structure.
        func isWithdrawn(_ entry: StudyHistory.Entry) -> Bool {
            if case .attempt(let attempt) = entry.observation.body, let id = attempt.cardID { records.cards.card(id) == nil } else { false }
        }
        let history = records.history.entries.contains(where: isWithdrawn) ? StudyHistory(records.history.entries.filter { !isWithdrawn($0) }.map(\.observation)) : records.history
        let standings = syllabus.map {
            TopicStrengths(syllabus: $0, curriculum: records.curriculum, history: history, bank: bank, cards: schedule, mistakes: log, discussed: records.discussed).standings
        } ?? []
        (appVersion, madeOn) = (AppInfo.version, records.now.localDay.description)
        (daysUsed, firstDay, lastDay) = (days.count, days.min()?.description, days.max()?.description)
        studySessionSeconds = bank.record.sessions.reduce(0) { $0 + $1.activeMilliseconds } / 1000
        (cardsDue, questionsDue) = (records.cardsDue, bank.reviews(at: records.now).count(where: \.isDue))
        unreadableRecords = bank.record.unreadable + records.passages.unreadable + facts.unreadable + log.unreadable
        topics = standings.filter { $0.answers.total > 0 }.map {
            Topic(id: $0.id, name: $0.topic.name, label: $0.strength.title, questionsRight: $0.questions.correct, questionsAnswered: $0.questions.total,
                  cardsRight: $0.cards.correct, cardsAnswered: $0.cards.total)
        }
        self.answers = answers.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element.answer)
        sessions = bank.record.sessions.map {
            Session(day: $0.started.localDay.description, topic: topic($0.topicID), minutesChosen: $0.length.rawValue, secondsSpent: $0.activeMilliseconds / 1000, isFinished: $0.ended != nil, isCheckUp: $0.isCheckUp)
        }
        timedSections = records.passages.sessions.filter { $0.kind == .timed && $0.ended != nil }.compactMap { session in
            guard let section = ExamSection(rawValue: session.section) else { return nil }
            let uses = records.passages.uses(in: session.id).filter { shipped[$0.questionID] != nil && bank.record.flags[$0.questionID] == nil }
            return TimedSection(
                day: session.started.localDay.description, section: section.rawValue, minutesAllowed: (session.limitMilliseconds ?? 0) / 60_000, secondsSpent: session.activeMilliseconds / 1000,
                questionsRight: uses.count { $0.optionID == shipped[$0.questionID]?.content.keyID }, questions: uses.count)
        }
        loggedLessons = lessons
        examMistakes = log.mistakes.map { ExamMistake(exam: examNumbers[$0.examID] ?? 0, section: $0.section.rawValue, topic: topic($0.topicID), reason: $0.reason.rawValue) }
        // The text of a question ChatGPT wrote is needed to check it. Any other text comes from the app.
        flagged = bank.hidden.compactMap { question in
            let isGenerated = question.origin == .generated
            return (isGenerated ? question : shipped[question.id]).map {
                Flagged(id: item(question), kind: isGenerated ? .questionByChatGPT : .question, question: $0.content.prompt, key: question.id)
            }
        } + (schedule?.cards(marked: .flagged) ?? []).compactMap { card in
            // An equation or a pathway has no question of its own, so its name says what it is.
            let kind: Flagged.Kind? = switch card.kind {
            case .fact: .factCard
            case .equation: .equationCard
            case .pathwayOrder, .pathwayStep: .pathwayCard
            case .aminoAcid, .sideChain, .group, .groupDrawing, .molecule: nil
            }
            return kind.map { Flagged(id: card.id, kind: $0, question: card.summary, key: card.id) }
        }
    }

    public func adding(_ notes: [String: String]) -> SharedProgress {
        var copy = self
        for index in copy.flagged.indices {
            let text = (notes[flagged[index].key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            copy.flagged[index].note = text.isEmpty ? nil : text
        }
        return copy
    }

    // MARK: The two files

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    private static let topicNames = CardLibrary.bundledSyllabus().map { Dictionary($0.topics.map { ($0.id, $0.name) }) { first, _ in first } } ?? [:]
    private var isEmpty: Bool { daysUsed == 0 && flagged.isEmpty && features == Features() && unreadableRecords == 0 }

    /// The summary, in plain words.
    public var text: String { text(names: Self.topicNames) }
    public func text(names: [String: String]) -> String {
        func part(_ title: String, _ lines: [String]) -> String { ([title] + lines.map { "- " + $0 }).joined(separator: "\n") }
        var parts = ["Dendrite study progress\nMade on \(madeOn) with Dendrite \(appVersion)"]
        if isEmpty { return (parts + ["No study records yet."]).joined(separator: "\n\n") + "\n" }

        var use = ["Days used: \(daysUsed)" + (firstDay.flatMap { first in lastDay.map { first == $0 ? " (\(first))" : " (\(first) to \($0))" } } ?? "")]
        use.append("Time in study sessions: \(studySessionSeconds == 0 ? "none" : studySessionSeconds < 60 ? "under 1 min" : "\(studySessionSeconds / 60) min"). Time on cards and lessons isn’t recorded.")
        use.append("Due now: \(cardsDue) \(cardsDue == 1 ? "card" : "cards"), \(questionsDue) \(questionsDue == 1 ? "question" : "questions")")
        parts.append(part("Use", use))

        let counts = [
            ("Fact card answers", features.factCardAnswers), ("Amino acid and functional group answers", features.structureCardAnswers), ("Drawings rated", features.drawingsRated),
            ("Lesson answers", features.lessonAnswers), ("Study sessions", features.studySessions), ("Short check-ups", features.checkUps), ("Science passages", features.passagesOpened), ("Timed sections", features.timedSections), ("Lessons logged", features.lessonsLogged),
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

        if !timedSections.isEmpty {
            parts.append(part("Timed sections", timedSections.map {
                "\($0.day), \(ExamSection(rawValue: $0.section)?.title ?? $0.section): \($0.questionsRight) of \($0.questions) right in \($0.secondsSpent / 60) of \($0.minutesAllowed) min"
            }))
        }
        parts.append(part("Practice exam mistakes", examMistakes.isEmpty ? ["None logged"] : mistakeLines(names)))
        parts.append(part("Marked as looking wrong", flagged.isEmpty ? ["None"] : flagged.map { item in
            [item.id, item.kind == .questionByChatGPT ? "written by ChatGPT" : nil].compactMap { $0 }.joined(separator: ", ") + ": \(item.question)" + (item.note.map { "\n  Note: \($0)" } ?? "")
        }))
        if unreadableRecords > 0 {
            let isOne = unreadableRecords == 1
            parts.append("\(unreadableRecords) saved \(isOne ? "record" : "records") can’t be read by this version, so \(isOne ? "it is" : "they are") missing here.")
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// By section, with one line for each topic and how often each reason was given. Topics are told apart by ID, since two can share a name.
    private func mistakeLines(_ names: [String: String]) -> [String] {
        ExamSection.allCases.flatMap { section -> [String] in
            let mistakes = examMistakes.filter { $0.section == section.rawValue }
            func reasons(_ mistakes: [ExamMistake]) -> String {
                MistakeReason.allCases.compactMap { reason in
                    let count = mistakes.count { $0.reason == reason.rawValue }
                    return count == 0 ? nil : "\(reason.title) (\(count))"
                }.joined(separator: ", ")
            }
            if mistakes.isEmpty { return [] }
            guard section.hasTopics else { return ["\(section.title): \(reasons(mistakes))"] }
            let byTopic = Dictionary(grouping: mistakes, by: \.topic)
            var seen: Set<String?> = []
            return [([section.title] + mistakes.map(\.topic).filter { seen.insert($0).inserted }.map { topic in
                "  - \(topic.flatMap { names[$0] } ?? "A topic no longer listed"): \(reasons(byTopic[topic]!))"
            }).joined(separator: "\n")]
        }
    }
}

/// The two files while the share sheet is open. They are deleted once nothing holds them.
public struct SharedFiles: Identifiable, Sendable {
    public let folder: TemporaryFolder
    public let summary, data: URL
    public var id: URL { summary }

    public init(_ progress: SharedProgress, in parent: URL) throws {
        folder = try TemporaryFolder(in: parent)
        summary = folder.url.appending(path: "Dendrite progress \(progress.madeOn).txt")
        data = folder.url.appending(path: "Dendrite progress \(progress.madeOn).json")
        try Data(progress.text.utf8).write(to: summary)
        try progress.data().write(to: data)
    }
}

/// Sharing progress by hand. Nothing here uses the network or runs by itself.
@MainActor @Observable
public final class ProgressShare {
    /// What the screen says, and the fields of `SharedProgress` each line stands for. A test fails if a field has no line.
    public static let included: [(text: String, fields: [String])] = [
        ("How many days you used Dendrite, and the first and last", ["daysUsed", "firstDay", "lastDay"]),
        ("Each answer and drawing, including answers to science passages: the day, what kind it was, the topic, which question or card, and how it went", ["answers.day", "answers.kind", "answers.topic", "answers.item", "answers.result"]),
        ("Each study session: the day, the topic, the time you chose, the time you spent, if you finished it, and if it was a short check-up. Also your total time",
         ["sessions.day", "sessions.topic", "sessions.minutesChosen", "sessions.secondsSpent", "sessions.isFinished", "sessions.isCheckUp", "studySessionSeconds"]),
        ("Each timed section: the day, which section, the time allowed, the time you spent, how many questions counted, and how many you got right",
         ["day", "section", "minutesAllowed", "secondsSpent", "questionsRight", "questions"].map { "timedSections." + $0 }),
        ("Each lesson you logged: the day and topic", ["loggedLessons.day", "loggedLessons.topic"]),
        ("Results by topic, and how many reviews are due",
         ["topics.id", "topics.name", "topics.label", "topics.questionsRight", "topics.questionsAnswered", "topics.cardsRight", "topics.cardsAnswered", "cardsDue", "questionsDue"]),
        ("How much you used each part of the app, and how many practice exams you planned, cards you already knew and questions ChatGPT added",
         ["factCardAnswers", "structureCardAnswers", "drawingsRated", "lessonAnswers", "studySessions", "checkUps", "passagesOpened", "timedSections", "lessonsLogged", "examMistakesLogged", "practiceExamsPlanned", "cardsMarkedKnown", "questionsAddedByChatGPT"].map { "features." + $0 }),
        ("Practice exam mistakes: the section, topic and reason, and if it was your first exam, your second and so on", ["examMistakes.exam", "examMistakes.section", "examMistakes.topic", "examMistakes.reason"]),
        ("Questions and cards you marked as wrong, including ones ChatGPT wrote, with any note you add below", ["flagged.id", "flagged.kind", "flagged.question", "flagged.note"]),
        ("The day you share, the app’s version, and how many saved records it can’t read", ["madeOn", "appVersion", "version", "unreadableRecords"]),
    ]
    public static let excluded = [
        "Chats with your tutor",
        "Your drawings. Only how you rated them is included",
        "What you typed as answers, and topic names you typed",
        "Your practice exam scores, results by subject and imported score reports",
        "Exam names, dates and notes",
        "The plan in Your week, and what you skipped or swapped",
        "Your name and your tutor’s name",
        "Your ChatGPT sign-in",
    ]
    public static let maximumNote = 500
    /// Emptied when the app opens, in case it was closed partway.
    public nonisolated static let workFolder = URL.temporaryDirectory.appending(path: "Shared")
    public nonisolated static let notesKey = "share.notes"

    private let study: StudyModel
    private let sessions: PracticeModel
    private let plan: RecallPlan
    private let exams: ExamPlanModel
    private let folder: URL
    private let write: @Sendable (SharedProgress, URL) async throws -> SharedFiles
    @ObservationIgnored private let generation: Int
    /// By the ID of what was marked. Kept until the student clears them, like other drafts.
    private var notes: [String: String] = [:]
    /// They can't be read, or a newer version saved them. They are then left as they are, and left out.
    public let hasUnreadableNotes: Bool
    /// The last change to a note could not be saved.
    public private(set) var noteSaveFailed = false
    /// The screen and both files are made from this, so they always say the same.
    private var records: SharedProgress?
    private var isReading = false
    /// Something she saved can't be read right now, so nothing is shared.
    public private(set) var isUnreadable = false
    public private(set) var isPreparing = false
    public private(set) var notice: String?
    public var files: SharedFiles?

    public init(study: StudyModel, sessions: PracticeModel, plan: RecallPlan, exams: ExamPlanModel, folder: URL = workFolder,
         write: @escaping @Sendable (SharedProgress, URL) async throws -> SharedFiles = { try SharedFiles($0, in: $1) }) {
        (self.study, self.sessions, self.plan, self.exams, self.folder, self.write) = (study, sessions, plan, exams, folder, write)
        generation = study.generation
        do {
            notes = try study.store.setting(Self.notesKey).map { try JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            hasUnreadableNotes = false
        } catch { hasUnreadableNotes = true }
    }

    /// `nil` until the records have been read.
    public var progress: SharedProgress? { records?.adding(notes) }

    /// For the screen. Sharing reads the records again.
    public func load() async { if records == nil { await read() } }

    private func read() async {
        guard !isReading, study.generation == generation else { return }
        isReading = true
        defer { isReading = false }
        sessions.refresh()
        plan.refresh()
        exams.refresh()
        let copy = ShareRecords(study: study, sessions: sessions, plan: plan, exams: exams)
        isUnreadable = copy == nil
        guard let copy else { records = nil; return }
        records = await Task.detached { SharedProgress(copy) }.value
    }

    public func note(on key: String) -> String { notes[key] ?? "" }
    /// Keeps all of it, even when it is too long to share, so nothing she typed disappears.
    public func setNote(_ text: String, on key: String) {
        guard study.generation == generation, !hasUnreadableNotes, text != note(on: key) else { return }
        notes[key] = text.isEmpty ? nil : text
        do {
            try study.store.saveSetting(Self.notesKey, notes.isEmpty ? nil : JSONEncoder().encode(notes))
            noteSaveFailed = false
        } catch { noteSaveFailed = true }
    }
    /// Shown near the limit and above it.
    public func noteLength(on key: String) -> String? {
        let count = note(on: key).count
        if count > Self.maximumNote { return "\(count) of \(Self.maximumNote) characters. Shorten this note to share." }
        return count >= Self.maximumNote * 4 / 5 ? "\(count) of \(Self.maximumNote) characters" : nil
    }
    public var hasLongNote: Bool { records?.flagged.contains { note(on: $0.key).count > Self.maximumNote } ?? false }
    public var canShare: Bool { records != nil && !isPreparing && files == nil && !hasLongNote }

    /// Makes the files. Does nothing while they are being made or shared.
    public func prepare() async {
        guard !isPreparing, files == nil else { return }
        isPreparing = true
        defer { isPreparing = false }
        notice = nil
        // Something may have arrived since the screen opened.
        await read()
        /// Nothing was erased or restored meanwhile, and the screen is still open.
        func isCurrent() -> Bool { study.generation == generation && !Task.isCancelled }
        guard let progress, !hasLongNote, isCurrent() else { return }
        let (folder, write) = (folder, write)
        do {
            let made = try await Task.detached { try await write(progress, folder) }.value
            // Files that are not handed on are deleted.
            if isCurrent() { files = made }
        } catch {
            notice = "The files could not be made. Check that the iPad has free storage, then try again."
        }
    }

    public func finish(shared: Bool) {
        files = nil
        notice = shared ? "Done. Dendrite deleted its own copies of the files." : nil
    }
}
