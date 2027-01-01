import DendriteCore
import SwiftUI

/// The tutor's first page: pick any topic to ask about.
struct TutorHome: View {
    let catalog: TopicCatalog
    let lessons: [TutorModel]
    @Environment(Navigation.self) private var navigation
    @FocusState private var isSearching: Bool

    var body: some View {
        @Bindable var navigation = navigation
        let searches = !navigation.tutorSearch.allSatisfy(\.isWhitespace)
        Page {
            if !isSearching { Text("Tutor").font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader) }
            VStack(alignment: .leading, spacing: 14) {
                if !isSearching { Text("What do you want help with?").font(.display(25)).accessibilityAddTraits(.isHeader) }
                SearchField(prompt: "Type any topic", text: $navigation.tutorSearch, focus: $isSearching)
                let recent = catalog.recent(4)
                if !searches, !recent.isEmpty {
                    Flow { ForEach(recent) { topic in Button(topic.name) { navigation.openTutorTopic(topic.id) }.buttonStyle(.quiet) } }
                }
            }
            .card()
            if searches {
                TopicResults(found: catalog.search(navigation.tutorSearch), detail: catalog.tutorDetail) { navigation.openTutorTopic($0) }
            } else {
                SubjectButtons(catalog: catalog)
                LessonsCard(title: "Lessons", detail: "Two step-by-step lessons, both on gene regulation.", lessons: lessons)
            }
        }
    }
}

/// Lessons with the student's place in each.
struct LessonsCard: View {
    let title: String
    var detail: String?
    let lessons: [TutorModel]
    @Environment(Navigation.self) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.display(25)).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).foregroundStyle(Color.quiet) }
            RowStack(items: lessons.map(Item.init)) { item in
                LinkRow(title: item.model.lesson.title, detail: progress(item.model), icon: "book", color: .lilac) { navigation.open(item.model.lesson) }
            }
        }
        .card()
    }

    private struct Item: Identifiable { let model: TutorModel; var id: Lesson { model.lesson } }

    private func progress(_ model: TutorModel) -> String {
        if model.isAtEnd { return "\(model.lesson.detail) · Finished" }
        return model.solvedCount == 0 ? model.lesson.detail : "\(model.solvedCount) of \(model.lesson.steps.count) done"
    }
}

/// The tutor on one topic.
struct TutorTopicPage: View {
    let study: StudyModel
    let account: AppModel
    let chat: TopicChat
    let catalog: TopicCatalog
    let practice: PracticeModel
    let lessons: [TutorModel]
    @Environment(Navigation.self) private var navigation
    @State private var confirmsClear = false

    var body: some View {
        ScrollViewReader { scroll in
            Page {
                PageTitle(title: chat.topic)
                let lessons = lessons.filter { TopicLessons.on(chat.topicID).contains($0.lesson) }
                if !lessons.isEmpty { LessonsCard(title: "Lessons", lessons: lessons) }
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
                            PracticeQuestionsRow(practice: practice, catalog: catalog, topicID: chat.topicID)
                        }
                    }
                    .card()
                }
            }
        }
        .onAppear { catalog.opened(chat.topicID) }
        .confirmationDialog("Clear this chat?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear chat", role: .destructive) { chat.clear() }
        } message: { Text("This deletes the conversation from this iPad.") }
    }
}
