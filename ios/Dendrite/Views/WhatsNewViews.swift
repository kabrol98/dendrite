import SwiftUI

/// One line at the top of Today after an update, or after the first tour, until she opens or closes it.
struct WhatsNewCard: View {
    @Environment(WhatsNewModel.self) private var model: WhatsNewModel?
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let model, model.isOffered {
            let title = model.isForNew ? model.title : "New in this update"
            HStack(spacing: 8) {
                Button { navigation.sheet = .whatsNew } label: {
                    HStack(spacing: 10) {
                        Text(title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48).contentShape(.rect)
                }
                .accessibilityHint(model.isForNew ? "Shows what the tour left out." : "Shows what was added.")
                Button { model.markSeen() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(minWidth: 48, minHeight: 48).contentShape(.rect) }
                    .accessibilityLabel("Close \(title)").accessibilityHint("You can find it again in Profile, under What’s new.")
            }
            .buttonStyle(.plain).hoverEffect()
            .padding(.leading, 18).padding(.trailing, 4).padding(.vertical, 2)
            .background(Color.paper, in: .rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.line) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("whats-new")
        }
    }
}

/// What was added, with a way to each. From Profile it is everything, and from Today what she hasn't seen.
struct WhatsNewList: View {
    /// Kept from when the page opened, since opening it marks them as seen.
    @State var items: [TourFeature]
    @State var title = "What’s new"
    let model: WhatsNewModel
    let sessions: PracticeModel
    let topicWith: (TopicExercise) -> String?
    let navigation: Navigation

    var body: some View {
        ScrollView {
            RowStack(items: items.filter { $0.place != .practice || sessions.hasQuestions }) { item in
                if let place = item.place {
                    LinkRow(title: item.title(navigation.notebookTitle), detail: item.text, icon: item.icon, color: .sage) { navigation.open(place, sessions, topicWith: topicWith) }
                } else {
                    FeatureNote(feature: item)
                }
            }
            .card()
            .frame(maxWidth: 720).frame(maxWidth: .infinity).padding(18)
        }
        .foregroundStyle(Color.ink).background(Color.canvas)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .onAppear { model.markSeen() }
    }
}

struct WhatsNewSheet: View {
    let list: WhatsNewList
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { list.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
    }
}

/// A feature without one screen to open.
struct FeatureNote: View {
    let feature: TourFeature
    var body: some View {
        HStack(spacing: 15) {
            IconTile(icon: feature.icon, color: .apricot)
            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title).font(.body.weight(.semibold))
                Text(feature.text).font(.subheadline).foregroundStyle(Color.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10).accessibilityElement(children: .combine)
    }
}
