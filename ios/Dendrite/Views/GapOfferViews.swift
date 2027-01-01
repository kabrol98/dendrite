import DendriteCore
import SwiftUI

/// A label as Progress shows it.
struct StrengthLabel: View {
    let strength: TopicStrength
    var body: some View {
        Text(strength.title).font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 3).background(strength.color, in: .capsule)
    }
}

/// Continues the open session, wherever one could be started.
struct GapContinue: View {
    let gaps: GapModel
    let guided: GuidedLessonShelf
    let session: GapSession
    @Environment(Navigation.self) private var navigation

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { text.frame(minWidth: 260, maxWidth: .infinity, alignment: .leading); button }
            VStack(alignment: .leading, spacing: 12) { text; button }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("gap-continue")
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.material.topic).font(.body.weight(.semibold))
            Text(session.position).font(.subheadline).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }

    private var button: some View {
        Button("Continue") {
            gaps.clearNotice()
            navigation.continueGap(session, lesson: guided.lesson(on: session.topicID))
        }
        .buttonStyle(.quiet).fixedSize().accessibilityLabel("Continue working on \(session.material.topic)")
    }
}

/// The top of a topic's Tutor page.
struct GapTopicCard: View {
    let gaps: GapModel
    let guided: GuidedLessonShelf
    let topicID: String
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let open = gaps.open, open.topicID == topicID {
            GapContinue(gaps: gaps, guided: guided, session: open).card()
        } else if let offer = gaps.offer(on: topicID) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { text(offer).frame(minWidth: 320, maxWidth: .infinity, alignment: .leading); start(offer) }
                VStack(alignment: .leading, spacing: 14) { text(offer); start(offer) }
            }
            .padding(26).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.sage, in: .rect(cornerRadius: 24))
            .accessibilityElement(children: .contain).accessibilityIdentifier("gap-topic")
        }
    }

    private func text(_ offer: GapModel.Offer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(offer.kind == .work ? "Work on your gaps" : "Check this topic").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(offer.evidence)
            if let exam = offer.exam { Text(exam) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func start(_ offer: GapModel.Offer) -> some View {
        Button(offer.start) { navigation.open(offer) }.buttonStyle(.primary).fixedSize()
    }
}
