import DendriteCore
import Foundation

/// The screens' models, each created once on first use. SwiftUI may create `RootView` many times.
@MainActor public final class ScreenModels {
    private let study: StudyModel
    private let account: AppModel
    public lazy var tutor = TutorModel(study: study, service: account, sharing: gaps.sharing)
    public lazy var operons = TutorModel(.operons, study: study, service: account, sharing: gaps.sharing)
    /// Both older lessons, in order.
    public var lessons: [TutorModel] { [tutor, operons] }
    public lazy var guided = GuidedLessonShelf(study: study)
    public lazy var catalog = TopicCatalog(study: study, practice: practice)
    /// Made together, since an exam's goals ask the recall plan which cards are due.
    private lazy var plans: (exams: ExamPlanModel, recall: RecallPlan) = {
        let exams = ExamPlanModel(study: study, sessions: practice)
        return (exams, RecallPlan(study: study, exams: exams))
    }()
    public var exams: ExamPlanModel { plans.exams }
    public lazy var practice = PracticeModel(study: study)
    public lazy var passages = PassageModel(practice: practice)
    public lazy var timed = TimedSectionModel(practice: practice)
    public var plan: RecallPlan { plans.recall }
    public lazy var drawings = DrawingChecker(study: study, service: account, network: network)
    public lazy var review = RecallSession(.review, study: study, plan: plan, checker: drawings)
    public lazy var session = RecallSession(.topic, study: study, plan: plan, checker: drawings)
    public lazy var topUps = TopUpModel(study: study, practice: practice, account: account)
    public lazy var examLog = ExamLogPrompt(study: study, exams: exams)
    public lazy var openWork = OpenWorkModel(study: study, sessions: practice, passages: passages, guided: guided, lessons: lessons, gaps: gaps, review: review, recall: session)
    public lazy var scorePrompt = ExamScorePrompt(study: study, exams: exams)
    public lazy var strengths = TopicStrengthModel(study: study, sessions: practice, exams: exams)
    public lazy var week = WeekModel(study: study, exams: exams, sessions: practice, recall: plan, guided: guided, session: session, gaps: gaps)
    public var ways: NotebookWays { NotebookWays(gaps: gaps, week: week, passages: passages, timed: timed, lessons: lessons) }
    public lazy var tour = TourModel(study: study) { [unowned self] in hasStudied }
    public lazy var whatsNew = WhatsNewModel(study: study, tour: tour)
    /// Starts an update's own tour. Once, as the app opens.
    public func showUpdate() {
        guard let update = whatsNew.tourOfUpdate else { return }
        tour.show(update) { [whatsNew] in whatsNew.markSeen() }
    }
    /// Where the tour and What's new lead for an exercise: by what she last answered, then
    /// the topics she opened last, then those in her notebook. `nil` if none can be offered now.
    public func topic(with exercise: TopicExercise) -> String? {
        let last = [TutorOutlook.lastTopic(study, practice)?.id].compactMap { $0 }
        let topics = last + catalog.recents + gaps.notebook.notes.open.compactMap(\.topicID)
        return switch exercise {
        case .workedMistake: gaps.worked.offer(preferring: topics)?.topicID
        case .teach: gaps.teach.offer(preferring: topics)?.topicID
        }
    }
    /// Answers that can't be read are still answers.
    private var hasStudied: Bool { !study.history.entries.isEmpty || study.schedule?.record.reviews.isEmpty != true || !practice.bank.record.uses.isEmpty }
    /// Restoring from the tour's first step.
    public lazy var backup = BackupModel(study: study)
    /// Made again each time, since it holds a copy of the records.
    public func share() -> ProgressShare { ProgressShare(study: study, sessions: practice, plan: plan, exams: exams) }
    public lazy var gaps: GapModel = {
        let gaps = GapModel(study: study, practice: practice, strengths: strengths, guided: guided, service: account)
        gaps.teach.canReach = { [account, network] in account.connection == .signedIn(plan: true) && !network.isOffline }
        account.onAccessGone = { [weak gaps] in gaps?.endSharing() }
        return gaps
    }()
    public let network: Connectivity

    private var chats: [String: TutorChat] = [:]

    public init(study: StudyModel, account: AppModel, network: Connectivity = Connectivity()) {
        (self.study, self.account, self.network) = (study, account, network)
    }

    /// The same one each time, so an answer still arriving when its sheet closes is there on the way back.
    public func chat(about answered: AnsweredQuestion) -> QuestionChat {
        kept(answered.conversationID) { QuestionChat(answered, study: study, service: account, sharing: gaps.sharing) }
    }

    public func chat(on topicID: String) -> TopicChat {
        kept("topic." + topicID) { TopicChat(topicID: topicID, topic: plan.name(of: topicID), study: study, service: account, sharing: gaps.sharing) }
    }

    private func kept<Chat: TutorChat>(_ id: String, _ make: () -> Chat) -> Chat {
        if let chat = chats[id] as? Chat { return chat }
        let chat = make()
        chats[id] = chat
        return chat
    }

    public func cancelReplies() {
        tutor.cancel()
        operons.cancel()
        gaps.cancelReplies()
        chats.values.forEach { $0.cancel() }
    }
}
