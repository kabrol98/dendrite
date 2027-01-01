import DendriteCore
import SwiftUI

/// Recall's first page: today's review, and a way to every topic.
struct RecallHome: View {
    let study: StudyModel
    let plan: RecallPlan
    let review: RecallSession
    let session: RecallSession
    let catalog: TopicCatalog
    @Environment(Navigation.self) private var navigation
    @State private var list: CardList?
    @FocusState private var isSearching: Bool
    @State private var highlighted = 0

    private enum CardList: Identifiable { case browse, hidden; var id: Self { self } }

    var body: some View {
        @Bindable var navigation = navigation
        let searches = !navigation.recallSearch.allSatisfy(\.isWhitespace), found = searches ? catalog.search(navigation.recallSearch) : []
        Page {
            // The keyboard leaves little room in landscape, so while typing the results come right below the field.
            if !isSearching {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) { title; Spacer(); offline }
                    VStack(alignment: .leading, spacing: 6) { title; offline }
                }
                DailyReviewCard(plan: plan, review: review)
                if session.isPaused, !searches { PausedCard(session: session) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { heading; Spacer(minLength: 0); field($navigation.recallSearch, found).frame(minWidth: 320, maxWidth: 420) }
                VStack(alignment: .leading, spacing: 12) { heading; field($navigation.recallSearch, found) }
            }
            if searches {
                TopicResults(found: found, highlighted: highlighted, detail: catalog.detail) { navigation.openTopic($0) }
            } else {
                Tiles(columns: 4, narrow: 2) { ForEach(catalog.suggested(4)) { tile($0) } }
                SubjectButtons(catalog: catalog)
                lists
            }
        }
        .onAppear { review.refresh(); session.refresh() }
        .task(id: navigation.wantsSearch) { if navigation.wantsSearch { (isSearching, navigation.wantsSearch) = (true, false) } }
        .sheet(item: $list) { list in
            Group {
                switch list {
                case .browse: CardBrowser(plan: plan, study: study, catalog: catalog)
                case .hidden: HiddenCards(plan: plan)
                }
            }
            .closesWithEscape()
            .preferredColorScheme(.light).tint(.evergreen)
        }
    }

    private var title: some View { Text("Active recall").font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader) }
    private var offline: some View { Text("Works offline").font(.subheadline).foregroundStyle(Color.quiet) }
    private var heading: some View { Text("Or pick a topic").font(.display(25)).fixedSize().accessibilityAddTraits(.isHeader) }
    private func field(_ text: Binding<String>, _ found: [TopicCatalog.Found]) -> some View {
        SearchField(prompt: "Search \(catalog.topics.count) topics", text: text, focus: $isSearching)
            .searchKeys(text.wrappedValue, $highlighted, count: found.count) { navigation.openTopic(found[$0].id) }
    }

    private func tile(_ topic: TopicCatalog.Topic) -> some View {
        Button { navigation.openTopic(topic.id) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    IconTile(icon: topic.subject.icon, color: topic.subject.color)
                    Spacer(minLength: 0)
                    if catalog.isNew(topic) { Text("New").font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 4).background(Color.lilac, in: .capsule) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(topic.name).font(.body.weight(.semibold))
                    Text(catalog.detail(topic.id)).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading).padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.paper, in: .rect(cornerRadius: 20)).overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.line) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).hoverEffect().accessibilityElement(children: .combine)
    }

    private var lists: some View {
        let count = (plan.schedule?.cards(marked: .flagged).count ?? 0) + (plan.schedule?.cards(marked: .known).count ?? 0)
        return Flow {
            Button("Browse all cards", systemImage: "books.vertical") { list = .browse }
            if count > 0 { Button("Hidden and skipped (\(count))", systemImage: "eye.slash") { list = .hidden } }
        }
        .buttonStyle(.quiet)
    }
}

/// Today's review, the same on Today and in Recall.
struct DailyReviewCard: View {
    let plan: RecallPlan
    let review: RecallSession
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let today = plan.today(isStarted: review.hasAnswers)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) { text(today).frame(minWidth: 380, maxWidth: .infinity, alignment: .leading); buttons(today) }
            VStack(alignment: .leading, spacing: 14) { text(today); buttons(today) }
        }
        .padding(26).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sage, in: .rect(cornerRadius: 24))
        .ignoresTapsAtFirst(today.start)
        .accessibilityElement(children: .contain).accessibilityIdentifier("todays-review")
    }

    private func text(_ today: RecallPlan.Today) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(today.title).font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(today.line)
            if let note = today.note { Text(note).font(.subheadline).foregroundStyle(Color.quiet) }
            if today.more != nil { Text(plan.moreNote).font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func buttons(_ today: RecallPlan.Today) -> some View {
        if let start = today.start { Button(start) { navigation.openReview() }.buttonStyle(.primary).fixedSize() }
        if let more = today.more { Button(more) { plan.askForMore() }.buttonStyle(.quiet).fixedSize() }
    }
}

private struct PausedCard: View {
    let session: RecallSession
    @Environment(Navigation.self) private var navigation

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) { text; Spacer(minLength: 0); button }
            VStack(alignment: .leading, spacing: 14) { text; button }
        }
        .card()
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.title).font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(session.progressText).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    private var button: some View {
        Button("Continue") { if let id = session.round.topicID { navigation.openSession(id) } }.buttonStyle(.quiet).accessibilityLabel("Continue \(session.title)")
    }
}
