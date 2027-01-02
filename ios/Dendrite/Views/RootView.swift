import DendriteCore
import SwiftUI

/// The screens' models, each created once on first use. SwiftUI may create `RootView` many times.
@MainActor final class ScreenModels {
    private let study: StudyModel
    private let account: AppModel
    lazy var tutor = TutorModel(study: study, service: account, sharing: gaps.sharing)
    lazy var operons = TutorModel(.operons, study: study, service: account, sharing: gaps.sharing)
    /// Both older lessons, in order.
    var lessons: [TutorModel] { [tutor, operons] }
    lazy var guided = GuidedLessonShelf(study: study)
    lazy var catalog = TopicCatalog(study: study, practice: practice)
    /// Made together, since an exam's goals ask the recall plan which cards are due.
    private lazy var plans: (exams: ExamPlanModel, recall: RecallPlan) = {
        let exams = ExamPlanModel(study: study, sessions: practice)
        return (exams, RecallPlan(study: study, exams: exams))
    }()
    var exams: ExamPlanModel { plans.exams }
    lazy var practice = PracticeModel(study: study)
    lazy var passages = PassageModel(practice: practice)
    lazy var timed = TimedSectionModel(practice: practice)
    var plan: RecallPlan { plans.recall }
    lazy var drawings = DrawingChecker(study: study, service: account, network: network)
    lazy var review = RecallSession(.review, study: study, plan: plan, checker: drawings)
    lazy var session = RecallSession(.topic, study: study, plan: plan, checker: drawings)
    lazy var topUps = TopUpModel(study: study, practice: practice, account: account)
    lazy var examLog = ExamLogPrompt(study: study, exams: exams)
    lazy var openWork = OpenWorkModel(study: study, sessions: practice, passages: passages, guided: guided, lessons: lessons, gaps: gaps, review: review, recall: session)
    lazy var scorePrompt = ExamScorePrompt(study: study, exams: exams)
    lazy var strengths = TopicStrengthModel(study: study, sessions: practice, exams: exams)
    lazy var week = WeekModel(study: study, exams: exams, sessions: practice, recall: plan, guided: guided, session: session, gaps: gaps)
    var ways: NotebookWays { NotebookWays(gaps: gaps, week: week, passages: passages, timed: timed, lessons: lessons) }
    lazy var tour = TourModel(study: study) { [unowned self] in hasStudied }
    lazy var whatsNew = WhatsNewModel(study: study, tour: tour)
    /// Starts an update's own tour. Once, as the app opens.
    func showUpdate() {
        guard let update = whatsNew.tourOfUpdate else { return }
        tour.show(update) { [whatsNew] in whatsNew.markSeen() }
    }
    /// Answers that can't be read are still answers.
    private var hasStudied: Bool { !study.history.entries.isEmpty || study.schedule?.record.reviews.isEmpty != true || !practice.bank.record.uses.isEmpty }
    /// Restoring from the tour's first step.
    lazy var backup = BackupModel(study: study)
    /// Made again each time, since it holds a copy of the records.
    func share() -> ProgressShare { ProgressShare(study: study, sessions: practice, plan: plan, exams: exams) }
    lazy var gaps: GapModel = {
        let gaps = GapModel(study: study, practice: practice, strengths: strengths, guided: guided, service: account)
        account.onAccessGone = { [weak gaps] in gaps?.endSharing() }
        return gaps
    }()
    let network: Connectivity

    private var chats: [String: TutorChat] = [:]

    init(study: StudyModel, account: AppModel, network: Connectivity = Connectivity()) {
        (self.study, self.account, self.network) = (study, account, network)
    }

    /// The same one each time, so an answer still arriving when its sheet closes is there on the way back.
    func chat(about answered: AnsweredQuestion) -> QuestionChat {
        kept(answered.conversationID) { QuestionChat(answered, study: study, service: account, sharing: gaps.sharing) }
    }

    func chat(on topicID: String) -> TopicChat {
        kept("topic." + topicID) { TopicChat(topicID: topicID, topic: plan.name(of: topicID), study: study, service: account, sharing: gaps.sharing) }
    }

    private func kept<Chat: TutorChat>(_ id: String, _ make: () -> Chat) -> Chat {
        if let chat = chats[id] as? Chat { return chat }
        let chat = make()
        chats[id] = chat
        return chat
    }

    func cancelReplies() {
        tutor.cancel()
        operons.cancel()
        gaps.cancelReplies()
        chats.values.forEach { $0.cancel() }
    }
}

struct RootView: View {
    @Bindable var study: StudyModel
    let account: AppModel
    @State private var navigation: Navigation
    @State private var models: ScreenModels
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var scenePhase
    @State private var isKeyboardUp = false

    /// Tests pass the last two, to see what the screens do to them.
    init(study: StudyModel, account: AppModel, navigation: Navigation = Navigation(), models: ScreenModels? = nil) {
        self.study = study
        self.account = account
        _navigation = State(initialValue: navigation)
        _models = State(initialValue: models ?? ScreenModels(study: study, account: account))
    }

    private var exams: ExamPlanModel { models.exams }
    private var practice: PracticeModel { models.practice }
    private var topUps: TopUpModel { models.topUps }
    private var tour: TourModel { models.tour }
    private var timed: TimedSectionModel { models.timed }

    /// Nothing may be sent, and no section is on screen: it can't be read whether one is open.
    private var isLocked: Bool { timed.screen != .running && practice.isInTimedSection }

    private var isCompact: Bool { width == .compact || type.isAccessibilitySize }

    var body: some View {
        // Asks the store, so only once.
        let isLocked = isLocked
        VStack(spacing: 0) {
            if timed.screen == .running {
                TimedSectionPage(model: timed).ignoresTapsAtFirst(timed.screen)
            } else if isLocked {
                UnreadPage()
            } else if tour.isShowing {
                TourView(tour: tour, study: study, account: account, exams: exams, sessions: practice, backup: models.backup)
            } else {
                if tour.isAside { TourBar(tour: tour) }
                pages
            }
        }
        .onAppear { if timed.screen != .running, !isLocked { models.showUpdate() } }
        .onChange(of: study.preferences.tutorName, initial: true) { navigation.notebookTitle = models.gaps.notebook.title }
        // Opening a screen from the tour, or from a sheet over it, makes way for that screen.
        .onChange(of: navigation.moves) {
            tour.stepAside()
            models.openWork.opened(navigation.screen)
        }
        // A section that ran out while the app was closed shows its results right away.
        .onChange(of: timed.screen) { _, screen in
            models.passages.reload()
            if screen == .results, navigation.screen != .timed { navigation.openTimed() }
            // None started while it was open.
            if screen == .results { topUps.run() }
        }
        // What couldn't be read until now.
        .onChange(of: [isLocked, practice.isUnreadable]) {
            guard !isLocked, !practice.isUnreadable else { return }
            models.passages.reload()
            exams.refresh()
            refreshCards()
            topUps.run()
            showedOvernight()
            Task { await models.gaps.load() }
        }
        // When only a bar is left of the keyboard, its frame changes but it never hides.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { isKeyboardUp = Self.isOnScreenKeyboard($0) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isKeyboardUp = false }
        .background(Color.canvas)
        .foregroundStyle(Color.ink)
        .tint(.evergreen)
        .preferredColorScheme(.light)
        .environment(navigation)
        .environment(models.network)
        .environment(models.whatsNew)
        .sheet(item: $navigation.sheet) { sheet in
            Group {
                switch sheet {
                case .log: LogLessonSheet(study: study)
                case .profile: ProfileSheet(study: study, account: account, topUps: topUps, tour: tour, news: WhatsNewList(items: models.whatsNew.all, model: models.whatsNew, sessions: practice, navigation: navigation), share: models.share, gaps: models.gaps)
                case .exams: ExamPlanSheet(plan: exams, navigation: navigation)
                case .whatsNew: WhatsNewSheet(list: WhatsNewList(items: models.whatsNew.unseen, title: models.whatsNew.title, model: models.whatsNew, sessions: practice, navigation: navigation))
                case .shortcuts: ShortcutList()
                case .share: ShareProgressSheet(model: models.share())
                case .addExams: ExamPlanSheet(plan: exams, navigation: navigation, path: [.add])
                case .examLog(let id): ExamPlanSheet(plan: exams, navigation: navigation, path: [.mistakes(id)])
                case .logMistake(let id): LogMistakeSheet(plan: exams, examID: id)
                case .examScores(let id): ScoreSheet(plan: exams, examID: id)
                case .question(let answered): QuestionTutorSheet(study: study, account: account, topUps: topUps, chat: models.chat(about: answered)).environment(navigation).environment(models.network)
                case .sharing: TutorSharingSheet(gaps: models.gaps, isDemo: account.mode == .mock)
                case .note(let draft): NoteSheet(notebook: models.gaps.notebook, catalog: models.catalog, draft: draft)
                }
            }
            .closesWithEscape()
            .preferredColorScheme(.light).tint(.evergreen)
            .staysOpenAtFirst()
        }
        .alert("That could not be saved", isPresented: $study.saveFailed) {} message: {
            Text("Nothing changed. Check that the iPad has free storage, then try again.")
        }
        .task {
            // Made before anything is sent, so a limit the tutor meets is noted, and before the account is read, so that what she agreed
            // to share ends if it is gone.
            _ = (topUps, models.gaps)
            models.catalog.prepareSearch()
            models.network.start()
            async let content: Void = models.gaps.load()
            await account.load()
            await content
        }
        // Erasing or restoring all data replaces this view, so stop any answer still arriving.
        .onDisappear { models.cancelReplies(); topUps.cancel() }
        // Launching, signing in or out, and finishing a session are the moments to add questions.
        .onChange(of: account.connection) { topUps.run() }
        .onChange(of: practice.screen) { _, screen in
            if screen == .report { topUps.run() } else { topUps.addHeld() }
        }
        // Midnight, or a new time zone.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            exams.refresh()
            models.scorePrompt.refresh()
            practice.refresh()
            showedOvernight()
            refreshCards()
            topUps.run()
        }
        // Back on a page that was left on an earlier day.
        .onChange(of: navigation.screen) { showedOvernight() }
        // Session time stops under Profile and the other sheets.
        .onChange(of: navigation.sheet != nil) { _, isCovered in
            practice.isCovered = isCovered
            // A question can also be opened a day after it was answered.
            if isCovered { showedOvernight() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { practice.pause(); timed.pause(); return }
            timed.tick()
            models.scorePrompt.refresh()
            practice.refresh()
            showedOvernight()
            exams.refresh()
            refreshCards()
            topUps.run()
            Task { await account.returnedToForeground() }
            // A restore that could not read everything yet.
            Task { await models.gaps.load() }
        }
    }

    private var pages: some View {
        VStack(spacing: 0) {
            header
            screen.frame(maxWidth: .infinity, maxHeight: .infinity)
                // The button that led here is gone, and something else is in its place.
                .ignoresTapsAtFirst(navigation.destination).ignoresTapsAtFirst(navigation.screen)
                // Closing the card on what is new moves the page up.
                .ignoresTapsAtFirst(models.whatsNew.isOffered)
            // Above the keyboard it would cover what is being typed.
            if isCompact, !isKeyboardUp { tabs.padding(.vertical, 6).frame(maxWidth: .infinity).background(Color.paper).overlay(alignment: .top) { Color.line.frame(height: 1) } }
        }
        .keys(keys, isGeneral: true)
    }

    /// Works on every page. A question, card or lesson in progress isn't left for a search by accident.
    private var keys: [KeyAction] {
        let tabs = zip("1234", Destination.allCases).map { number, tab in
            KeyAction(title: tab.rawValue, key: KeyEquivalent(number), modifiers: .command) { navigation.destination = tab }
        }
        let isBusy = switch navigation.screen {
        case .review, .session, .guidedLesson, .gap, .gapCheck, .comeback, .workedMistake: true
        case .practice: practice.screen == .question
        case .passage: models.passages.screen == .question
        default: false
        }
        return tabs + [KeyAction(title: "All shortcuts", key: "/", modifiers: .command) { navigation.sheet = .shortcuts }] + (isBusy ? [] : [KeyAction(title: "Search topics", key: "f", modifiers: .command) { navigation.openSearch() }])
    }

    /// Answers on the page that is open may be from an earlier day, and were seen today too. `practice` sees to its own.
    private func showedOvernight() {
        // Over whichever page it was opened from, and while that is locked.
        if case .question(let answered) = navigation.sheet { practice.showedAnswers([answered.content.id]) }
        guard timed.screen != .running, !isLocked, !tour.isShowing else { return }
        switch navigation.screen {
        case .passage: models.passages.showedAnswers()
        case .timed: timed.showedAnswers()
        case .review: practice.showedAnswers(models.review.shownSinceEarlierDay)
        case .session: practice.showedAnswers(models.session.shownSinceEarlierDay)
        case .gap: models.gaps.session?.showedAnswers()
        case .gapStart: models.gaps.showedAnswers()
        case .gapCheck: models.gaps.checking?.showedAnswers()
        case .comeback: models.gaps.notebook.comeback?.run.showedAnswers()
        case .workedMistake: models.gaps.worked.exercise?.run.showedAnswers()
        default: break
        }
    }

    private func refreshCards() {
        models.review.refresh()
        models.session.refresh()
        Task { await models.week.update() }
    }

    /// Not the shortcut bar of a hardware keyboard, nor another app's keyboard. One that is leaving keeps its height, but below the screen.
    static func isOnScreenKeyboard(_ note: Notification) -> Bool {
        let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
        let screen = (note.object as? UIScreen ?? .main).bounds
        return frame.intersection(screen).height > 150 && note.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool != false
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Logo()
                Text("Dendrite").font(.display(28)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if !isCompact {
                // Portrait on a small iPad has less room. A name never breaks in the middle.
                ViewThatFits(in: .horizontal) { tabs; tabs(padding: 8); tabs(padding: 4, isStacked: true) }
                Spacer(minLength: 8)
            }
            Button { navigation.sheet = .profile } label: {
                Image(systemName: "person").font(.title3).frame(width: 46, height: 46).background(Color(hex: 0xF5DFCC), in: .circle)
            }
            .buttonStyle(.plain).hoverEffect().accessibilityLabel("Profile and tutor settings")
        }
        // The whole row, so that the name keeps its room.
        .clearOfWindowControls()
        .padding(.horizontal, isCompact ? 18 : 40)
        .frame(minHeight: isCompact ? 65 : 82)
        .overlay(alignment: .bottom) { Color(hex: 0xDEDFD5).frame(height: 1) }
    }

    private var tabs: some View { tabs(padding: isCompact ? 4 : 16, isStacked: isCompact) }

    private func tabs(padding: CGFloat, isStacked: Bool = false) -> some View {
        HStack(spacing: 4) {
            ForEach(Destination.allCases) { item in
                let isSelected = navigation.destination == item
                Button { navigation.destination = item } label: {
                    Group {
                        if isStacked {
                            VStack(spacing: 3) { Image(systemName: item.icon); Text(item.rawValue).font(.caption).lineLimit(1).minimumScaleFactor(0.5) }
                                .frame(maxWidth: .infinity)
                        } else {
                            Label(item.rawValue, systemImage: item.icon).font(.callout.weight(.semibold)).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, padding).frame(minHeight: 46)
                    .background(isSelected ? Color.chosen : .clear, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain).hoverEffect()
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var screen: some View {
        switch navigation.screen {
        case nil: firstPage
        case .practice: PracticeView(model: practice, topUps: topUps, passages: models.passages, timed: timed, week: models.week)
        case .passage: PassageView(model: models.passages)
        case .timed: TimedSectionView(model: timed)
        case .connections: TopicsScreen(study: study)
        case .week: WeekPage(week: models.week, plan: models.plan, review: models.review)
        case .subject(let subject): SubjectPage(catalog: models.catalog, subject: subject)
        case .topic(let id, let exercise):
            TopicPage(study: study, plan: models.plan, session: models.session, practice: practice, catalog: models.catalog, guided: models.guided, topicID: id, exercise: exercise).id(navigation.screen)
        case .review: SessionView(study: study, model: models.review).id(RecallSession.Scope.review)
        case .session: SessionView(study: study, model: models.session).id(RecallSession.Scope.topic)
        case .tutorTopic(let id):
            TutorTopicPage(study: study, gaps: models.gaps, account: account, chat: models.chat(on: id), catalog: models.catalog, practice: practice, guided: models.guided, lessons: models.lessons).id(id)
        case .lesson(let lesson):
            // Each lesson has its own conversation and ink, so nothing on the page carries over.
            LessonPage(study: study, account: account, tutor: lesson == .operons ? models.operons : models.tutor, lessons: models.lessons, sessions: practice).id(lesson)
        case .guidedLesson(let id):
            if let lesson = models.guided.model(id) { GuidedLessonPage(model: lesson, topic: models.plan.name(of: lesson.lesson.topicID), session: models.session, gaps: models.gaps).id(id) }
        case .gapStart(let id): GapStartPage(gaps: models.gaps, guided: models.guided, account: account, topicID: id).id(id)
        case .gap: if let session = models.gaps.session { GapSessionPage(study: study, gaps: models.gaps, guided: models.guided, account: account, session: session).id(session.place.id) }
        case .gapCheck(let id): GapCheckPage(gaps: models.gaps, topicID: id).id(id)
        case .notebook(let noteID): NotebookPage(ways: models.ways, noteID: noteID)
        case .comeback(let id): ComebackPage(gaps: models.gaps, entryID: id).id(id)
        case .workedMistake(let id): WorkedMistakePage(gaps: models.gaps, mistakeID: id).id(id)
        }
    }

    @ViewBuilder private var firstPage: some View {
        switch navigation.destination {
        case .today:
            TodayView(study: study, guided: models.guided, lessons: models.lessons, exams: exams, sessions: practice, plan: models.plan, review: models.review, session: models.session, catalog: models.catalog, examLog: models.examLog, week: models.week, gaps: models.gaps, openWork: models.openWork, passages: models.passages, scorePrompt: models.scorePrompt)
        case .tutor: TutorHome(
            catalog: models.catalog, guided: models.guided, lessons: models.lessons, gaps: models.gaps,
            outlook: TutorOutlook(study: study, exams: exams, practice: practice, plan: models.plan, openWork: models.openWork, week: models.week, guided: models.guided, gaps: models.gaps), account: account)
        case .recall: RecallHome(study: study, plan: models.plan, review: models.review, session: models.session, catalog: models.catalog)
        case .progress: ProgressScreen(study: study, plan: models.plan, sessions: practice, strengths: models.strengths, ways: models.ways, exams: exams, timed: timed)
        }
    }
}

extension View {
    /// Moves aside for the close, minimize and resize buttons iPadOS puts in the corner of a window.
    @ViewBuilder func clearOfWindowControls() -> some View {
        if #available(iOS 26, *) { containerCornerOffset(.leading, sizeToFit: true) } else { self }
    }
}

/// The scrolling page every screen uses.
struct Page<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var width
    @ViewBuilder var content: Content
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) { content }
                    .frame(maxWidth: 1120)
                    .padding(.horizontal, width == .compact ? 18 : 40)
                    .padding(.vertical, width == .compact ? 22 : 34)
                    .frame(maxWidth: .infinity)
            }
            .environment(\.resultScroll, scroll)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
