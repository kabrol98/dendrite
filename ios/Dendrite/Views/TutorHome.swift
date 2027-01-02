import DendriteCore
import SwiftUI

/// The tutor's first page: pick any topic to ask about.
struct TutorHome: View {
    let catalog: TopicCatalog
    let guided: GuidedLessonShelf
    let lessons: [TutorModel]
    let gaps: GapModel
    let outlook: TutorOutlook
    let account: AppModel
    @Environment(Navigation.self) private var navigation
    @FocusState private var isSearching: Bool
    @State private var highlighted = 0

    var body: some View {
        @Bindable var navigation = navigation
        let searches = !navigation.tutorSearch.allSatisfy(\.isWhitespace), found = searches ? catalog.search(navigation.tutorSearch) : []
        Page {
            if !isSearching {
                Text("Tutor").font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                if !searches { OutlookCard(outlook: outlook) }
            }
            VStack(alignment: .leading, spacing: 14) {
                if !isSearching { Text("What do you want help with?").font(.display(25)).accessibilityAddTraits(.isHeader) }
                SearchField(prompt: "Type any topic", text: $navigation.tutorSearch, focus: $isSearching)
                    .searchKeys(navigation.tutorSearch, $highlighted, count: found.count) { navigation.openTutorTopic(found[$0].id) }
                let recent = catalog.recent(4)
                if !searches, !recent.isEmpty {
                    Flow { ForEach(recent) { topic in Button(topic.name) { navigation.openTutorTopic(topic.id) }.buttonStyle(.quiet) } }
                }
            }
            .card()
            if searches {
                TopicResults(found: found, highlighted: highlighted, detail: catalog.tutorDetail) { navigation.openTutorTopic($0) }
            } else {
                SubjectButtons(catalog: catalog)
                // Every topic's own page has its lesson.
                LessonsCard(title: "Continue a lesson", shelf: guided, guided: guided.open, lessons: lessons.filter { $0.progress.hasStarted && !$0.isAtEnd })
            }
        }
        .asksWhatToShare(gaps.sharing, account)
        .task(id: outlook.week.calendar) { await gaps.notebook.update(); await outlook.week.update() }
        .task(id: navigation.wantsSearch) { if navigation.wantsSearch { (isSearching, navigation.wantsSearch) = (true, false) } }
    }
}

/// Lessons with the student's place in each. Nothing shows when there are none.
struct LessonsCard: View {
    let title: String
    let shelf: GuidedLessonShelf
    let guided: [GuidedLesson]
    /// The two that have their own chat.
    let lessons: [TutorModel]
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let items = guided.map(Item.guided) + lessons.map(Item.withChat)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.display(25)).accessibilityAddTraits(.isHeader)
                RowStack(items: items) { item in
                    switch item {
                    case .guided(let lesson): GuidedLessonRow(shelf: shelf, lesson: lesson)
                    case .withChat(let model): LinkRow(title: model.lesson.title, detail: progress(model), icon: "book", color: .lilac) { navigation.open(model.lesson) }
                    }
                }
            }
            .card()
        }
    }

    private enum Item: Identifiable {
        case guided(GuidedLesson), withChat(TutorModel)
        var id: String {
            switch self { case .guided(let lesson): lesson.id; case .withChat(let model): model.lesson.rawValue }
        }
    }

    private func progress(_ model: TutorModel) -> String {
        if model.isAtEnd { return "\(model.lesson.detail) · Finished" }
        return model.solvedCount == 0 ? model.lesson.detail : "\(model.solvedCount) of \(model.lesson.steps.count) done"
    }
}

struct GuidedLessonRow: View {
    let shelf: GuidedLessonShelf
    let lesson: GuidedLesson
    @Environment(Navigation.self) private var navigation
    var body: some View { LinkRow(title: lesson.title, detail: shelf.detail(lesson), icon: "book", color: .lilac) { navigation.open(lesson) } }
}

/// The tutor on one topic.
struct TutorTopicPage: View {
    let study: StudyModel
    let gaps: GapModel
    let account: AppModel
    let chat: TopicChat
    let catalog: TopicCatalog
    let practice: PracticeModel
    let guided: GuidedLessonShelf
    let lessons: [TutorModel]
    @Environment(Navigation.self) private var navigation
    @State private var confirmsClear = false

    var body: some View {
        ScrollViewReader { scroll in
            Page {
                PageTitle(title: chat.topic)
                GapTopicCard(gaps: gaps, guided: guided, topicID: chat.topicID)
                NotebookLine(notebook: gaps.notebook, topicID: chat.topicID)
                let lessons = lessons.filter { TopicLessons.on(chat.topicID).contains($0.lesson) }, guided = [guided.lesson(on: chat.topicID)].compactMap { $0 }
                LessonsCard(title: lessons.count + guided.count == 1 ? "Lesson" : "Lessons", shelf: self.guided, guided: guided, lessons: lessons)
                Columns {
                    Conversation(study: study, account: account, tutor: chat, title: "Ask your tutor", connect: { navigation.sheet = .profile }, clear: { confirmsClear = true }) {
                        withAnimation { scroll.scrollTo(Conversation.composerID, anchor: .bottom) }
                    }
                } trailing: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Practice this topic").font(.display(25)).accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            if catalog.cardCount(chat.topicID) > 0 {
                                LinkRow(title: "Recall", detail: catalog.detail(chat.topicID), icon: "rectangle.on.rectangle", color: .apricot) { navigation.openTopic(chat.topicID) }
                            }
                            WorkedMistakeRow(shelf: gaps.worked, topicID: chat.topicID)
                            PracticeQuestionsRow(practice: practice, catalog: catalog, topicID: chat.topicID)
                            TeachRow(shelf: gaps.teach, topicID: chat.topicID)
                        }
                    }
                    .card()
                }
            }
            .task(id: navigation.wantedExercise) {
                guard let wanted = navigation.wantedExercise else { return }
                // The notes come in above it, so after them.
                await gaps.notebook.update()
                try? await Task.sleep(for: .milliseconds(100))
                scroll.scrollTo(wanted)
                navigation.wantedExercise = nil
            }
        }
        .asksWhatToShare(gaps.sharing, account)
        .onAppear { catalog.opened(chat.topicID) }
        .task { await gaps.notebook.update() }
        .confirmationDialog("Clear this chat?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear chat", role: .destructive) { chat.clear() }
        } message: { Text("This deletes the conversation from this iPad.") }
    }
}
