import DendriteCore
import Foundation

/// What she can do about a note: only what can start now, or what an open session holds up. The first is the one to suggest.
@MainActor public struct NotebookWays {
    public struct Way: Identifiable {
        public enum Kind {
            /// The one new question that checks a mix-up.
            case check(MixUpNotebook.Entry)
            /// The made-up student's answer with the same mix-up, and the note it is for.
            case workedMistake(WorkedMistake, noteID: String)
            case goOn(GapSession)
            case work(GapModel.Offer)
            case lesson(GuidedLesson), lessonWithChat(Lesson)
            case questions(TopicStrengthModel.Row)
            case cards([String], String)
            case topicCards(String)
            /// A question on each topic of an area that nobody knows enough about.
            case area(Int)
            case timed, passages
            /// By its topic.
            case teach(String)
        }
        public let title, detail: String
        public let kind: Kind
        /// Only one session can be open.
        public var isBlocked = false
        public var id: String { title }
    }

    public let gaps: GapModel
    public let week: WeekModel
    public let passages: PassageModel
    public let timed: TimedSectionModel
    /// The two lessons with a chat.
    public var lessons: [TutorModel] = []

    public init(gaps: GapModel, week: WeekModel, passages: PassageModel, timed: TimedSectionModel, lessons: [TutorModel] = []) {
        (self.gaps, self.week, self.passages, self.timed, self.lessons) = (gaps, week, passages, timed, lessons)
    }

    public var notebook: NotebookModel { gaps.notebook }
    public var strengths: TopicStrengthModel { gaps.strengths }
    private var practice: PracticeModel { notebook.practice }

    /// `rows` are those of `TopicStrengthModel.Overview`, by ID.
    public func ways(_ note: NotebookNote, _ rows: [String: TopicStrengthModel.Row]) -> [Way] {
        guard note.state.isOpen else { return [] }
        return practiceWays(note, rows) + teach(note.topicID)
    }

    /// Last, since it checks nothing and needs her ChatGPT.
    private func teach(_ topicID: String?) -> [Way] {
        guard let topicID, let topic = gaps.teach.offer(on: topicID) else { return [] }
        return [Way(title: gaps.teach.title, detail: gaps.teach.detail(topic), kind: .teach(topicID))]
    }

    private func practiceWays(_ note: NotebookNote, _ rows: [String: TopicStrengthModel.Row]) -> [Way] {
        let row = note.topicID.flatMap { rows[$0] }
        switch note.source {
        case .entry(let entry):
            let check = notebook.canTry(entry) ? [Way(title: "Try a new question", detail: WeekModel.minutes(WeekPlanner.questionSeconds), kind: .check(entry), isBlocked: gaps.blocking != nil)] : []
            return workedMistake(entry.point.ideaID, note) + check + lesson(note.topicID) + questions(row)
        case .noticed(let noticed):
            switch noticed.kind {
            case .maybe(let ideaID): return workedMistake(ideaID, note) + lesson(note.topicID) + questions(row)
            case .forgotten(let cards):
                guard let topicID = note.topicID else { return [] }
                return [Way(title: cards.count == 1 ? "Recall that card" : "Recall those cards", detail: TopicCatalog.items(cards.count, "card"), kind: .cards(cards, topicID))] + lesson(topicID)
            case .topic(let standing):
                if let open = gaps.open, open.topicID == standing.id { return [Way(title: "Continue", detail: open.position, kind: .goOn(open))] + lesson(standing.id) + questions(row) }
                let offer = gaps.offer(on: standing.id).map { [Way(title: $0.start, detail: $0.kind == .work ? "Go over what you missed, then try new questions" : "To see how this topic is going", kind: .work($0))] } ?? []
                // Once she has had the lesson, working on it comes first.
                let (lesson, rest) = (lesson(standing.id), questions(row))
                return noticed.state == .working ? offer + lesson + rest : lesson + offer + rest
            case .area(let area):
                let count = areaQuestions(area.number).count
                return count == 0 ? [] : [Way(title: "Answer \(TopicCatalog.items(count, "question"))", detail: "One on each topic, to find which need work · \(WeekModel.minutes(count * WeekPlanner.questionSeconds).lowercasedFirst)", kind: .area(area.number), isBlocked: gaps.blocking != nil)]
            case .exam:
                return (timed.isOffered && (timed.screen == .running || !timed.sectionsLeft().isEmpty) ? [Way(title: "Do a timed section", detail: "95 minutes, or half of that", kind: .timed)] : [])
                    + (passages.hasPassages ? [Way(title: "Read a science passage", detail: passages.summary, kind: .passages)] : [])
            }
        }
    }

    private func workedMistake(_ ideaID: String?, _ note: NotebookNote) -> [Way] {
        guard let ideaID, let mistake = gaps.worked.offer(onIdea: ideaID) else { return [] }
        return [Way(title: gaps.worked.title, detail: gaps.worked.detail(mistake), kind: .workedMistake(mistake, noteID: note.id))]
    }

    private func lesson(_ topicID: String?) -> [Way] {
        guard let topicID else { return [] }
        let guided = gaps.guided.lesson(on: topicID).map { [Way(title: gaps.guided.open.contains($0) ? "Continue the lesson" : "Take the lesson", detail: gaps.guided.detail($0), kind: .lesson($0))] } ?? []
        return guided + lessons.filter { TopicLessons.on(topicID).contains($0.lesson) }.map { Way(title: "Lesson: \($0.lesson.title)", detail: $0.lesson.detail, kind: .lessonWithChat($0.lesson)) }
    }

    private func questions(_ row: TopicStrengthModel.Row?) -> [Way] {
        guard let row else { return [] }
        switch row.practice {
        case .questions, .blocked: return [Way(title: "Practice questions", detail: "You pick how long", kind: .questions(row), isBlocked: row.practice == .blocked)]
        case .resume: return [Way(title: "Resume your session", detail: "On this topic", kind: .questions(row))]
        case .cards: return [Way(title: "Practice its cards", detail: "In Recall", kind: .topicCards(row.id))]
        case .nothing: return []
        }
    }

    private func areaQuestions(_ area: Int) -> [BankQuestion] { gaps.labels.map { CheckUp.questions(in: area, $0, practice.bank, at: notebook.study.now()) } ?? [] }

    public func follow(_ way: Way, _ navigation: Navigation) {
        guard !practice.isInTimedSection else { navigation.openTimed(); return }
        switch way.kind {
        case .check(let entry): navigation.openComeback(entry.id)
        case .workedMistake(let mistake, let noteID): navigation.open(mistake, for: noteID)
        case .goOn(let session):
            gaps.clearNotice()
            navigation.continueGap(session, lesson: gaps.guided.lesson(on: session.topicID))
        case .work(let offer): navigation.open(offer)
        case .lesson(let lesson): navigation.open(lesson)
        case .lessonWithChat(let lesson): navigation.open(lesson)
        case .questions(let row): strengths.practice(row, navigation)
        case .cards(let cards, let topicID): week.openCards(cards, on: topicID, navigation)
        case .topicCards(let id): navigation.openTopic(id)
        case .area(let area):
            let questions = areaQuestions(area)
            guard gaps.blocking == nil, !questions.isEmpty else { return }
            practice.closeReport()
            practice.startCheckUp(questions)
            if gaps.blocking != nil { navigation.openPractice() }
        case .timed:
            timed.closeResults()
            navigation.openTimed()
        case .passages:
            passages.closeResults()
            navigation.openPassages()
        case .teach(let id): navigation.openTeach(id, gaps.teach)
        }
    }
}
