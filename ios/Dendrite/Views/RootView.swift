import DendriteCore
import SwiftUI

enum Destination: String, CaseIterable, Identifiable {
    case today = "Today", tutor = "Tutor", recall = "Recall", progress = "Progress"
    var id: Self { self }
    var icon: String {
        switch self {
        case .today: "house"
        case .tutor: "text.bubble"
        case .recall: "rectangle.on.rectangle"
        case .progress: "chart.bar"
        }
    }
}

/// Which screen and sheet are showing.
@MainActor @Observable
final class Navigation {
    enum Sheet: Hashable, Identifiable { case log, profile, exams, examLog(String), question(AnsweredQuestion); var id: Self { self } }
    var destination = Destination.today { didSet { (showsTopics, showsPractice) = (false, false) } }
    /// Topic connections, opened from Progress. Choosing any tab closes it.
    private(set) var showsTopics = false
    /// Study sessions, opened from Today. Choosing any tab closes it.
    private(set) var showsPractice = false
    var exercise = AminoAcidDeck.Exercise.structure
    /// Recall shows the fact cards instead of `exercise`.
    var showsFacts = false
    var lesson = Lesson.geneExpression
    var sheet: Sheet?

    func practice(_ exercise: AminoAcidDeck.Exercise) {
        self.exercise = exercise
        showsFacts = false
        destination = .recall
    }

    func practiceFacts() {
        showsFacts = true
        destination = .recall
    }

    func open(_ lesson: Lesson) {
        self.lesson = lesson
        destination = .tutor
    }

    func openTopics() {
        destination = .progress
        showsTopics = true
    }

    func openPractice() {
        destination = .today
        showsPractice = true
    }
}

/// The screens' models, each created once on first use. SwiftUI may create `RootView` many times.
@MainActor final class ScreenModels {
    private let study: StudyModel
    private let account: AppModel
    lazy var tutor = TutorModel(study: study, service: account)
    lazy var operons = TutorModel(.operons, study: study, service: account)
    lazy var structure = RecallModel(.structure, study: study)
    lazy var code = RecallModel(.code, study: study)
    lazy var drawing = DrawingModel(study: study)
    lazy var exams = ExamPlanModel(study: study, sessions: practice)
    lazy var practice = PracticeModel(study: study)
    lazy var facts = FactModel(study: study, exams: exams)
    lazy var topUps = TopUpModel(study: study, practice: practice, account: account)
    lazy var examLog = ExamLogPrompt(study: study, exams: exams)
    lazy var strengths = TopicStrengthModel(study: study, sessions: practice, facts: facts, exams: exams)

    private var chats: [String: QuestionChat] = [:]

    init(study: StudyModel, account: AppModel) {
        self.study = study
        self.account = account
    }

    /// The same one each time, so an answer still arriving when its sheet closes is there on the way back.
    func chat(about answered: AnsweredQuestion) -> QuestionChat {
        if let chat = chats[answered.conversationID] { return chat }
        let chat = QuestionChat(answered, study: study, service: account)
        chats[answered.conversationID] = chat
        return chat
    }

    func cancelReplies() {
        tutor.cancel()
        operons.cancel()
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

    private var tutor: TutorModel { models.tutor }
    private var operons: TutorModel { models.operons }
    private var structure: RecallModel { models.structure }
    private var code: RecallModel { models.code }
    private var drawing: DrawingModel { models.drawing }
    private var exams: ExamPlanModel { models.exams }
    private var practice: PracticeModel { models.practice }
    private var facts: FactModel { models.facts }
    private var topUps: TopUpModel { models.topUps }

    private var isCompact: Bool { width == .compact || type.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            header
            screen.frame(maxWidth: .infinity, maxHeight: .infinity)
                // The button that led here is gone, and something else is in its place.
                .ignoresTapsAtFirst(navigation.destination).ignoresTapsAtFirst([navigation.showsPractice, navigation.showsTopics])
            // Above the keyboard it would cover what is being typed.
            if isCompact, !isKeyboardUp { tabs.padding(.vertical, 6).frame(maxWidth: .infinity).background(Color.paper).overlay(alignment: .top) { Color.line.frame(height: 1) } }
        }
        // When only a bar is left of the keyboard, its frame changes but it never hides.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { isKeyboardUp = Self.isOnScreenKeyboard($0) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isKeyboardUp = false }
        .background(Color.canvas)
        .foregroundStyle(Color.ink)
        .tint(.evergreen)
        .preferredColorScheme(.light)
        .environment(navigation)
        .sheet(item: $navigation.sheet) { sheet in
            Group {
                switch sheet {
                case .log: LogLessonSheet(study: study)
                case .profile: ProfileSheet(study: study, account: account, topUps: topUps)
                case .exams: ExamPlanSheet(plan: exams, navigation: navigation)
                case .examLog(let id): ExamPlanSheet(plan: exams, navigation: navigation, path: [.mistakes(id)])
                case .question(let answered): QuestionTutorSheet(study: study, account: account, topUps: topUps, chat: models.chat(about: answered)).environment(navigation)
                }
            }
            .preferredColorScheme(.light).tint(.evergreen)
            .staysOpenAtFirst()
        }
        .alert("That could not be saved", isPresented: $study.saveFailed) {} message: {
            Text("Nothing changed. Check that the iPad has free storage, then try again.")
        }
        .alert("Backup restored", isPresented: $study.wasRestored) {} message: { Text("Everything on this iPad now comes from the backup.") }
        .task {
            // Made before anything is sent, so a limit the tutor meets is noted.
            _ = topUps
            await account.load()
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
            drawing.refresh()
            practice.refresh()
            facts.refresh()
            topUps.run()
        }
        // Session time stops under Profile and the other sheets.
        .onChange(of: navigation.sheet != nil) { _, isCovered in practice.isCovered = isCovered }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { practice.pause(); return }
            practice.refresh()
            structure.refresh()
            code.refresh()
            drawing.refresh()
            exams.refresh()
            facts.refresh()
            topUps.run()
            Task { await account.returnedToForeground() }
        }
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
            ForEach(Array(Destination.allCases.enumerated()), id: \.element) { index, item in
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
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var screen: some View {
        switch navigation.destination {
        case .today:
            if navigation.showsPractice {
                PracticeView(model: practice, topUps: topUps)
            } else {
                TodayView(study: study, tutor: tutor, operons: operons, drawing: drawing, exams: exams, sessions: practice, facts: facts, examLog: models.examLog)
            }
        case .tutor:
            // Each lesson has its own conversation and ink, so nothing on the page carries over.
            TutorView(study: study, account: account, tutor: navigation.lesson == .operons ? operons : tutor, lessons: [tutor, operons], sessions: practice)
                .id(navigation.lesson)
        case .recall: RecallView(study: study, structure: structure, code: code, drawing: drawing, facts: facts)
        case .progress: if navigation.showsTopics { TopicsScreen(study: study) } else { ProgressScreen(study: study, facts: facts, sessions: practice, strengths: models.strengths) }
        }
    }
}

private extension View {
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
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .frame(maxWidth: 1120)
                .padding(.horizontal, width == .compact ? 18 : 40)
                .padding(.vertical, width == .compact ? 22 : 34)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
