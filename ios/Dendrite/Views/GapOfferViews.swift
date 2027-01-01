import DendriteCore
import SwiftUI

/// A label as Progress shows it.
struct StrengthLabel: View {
    let strength: TopicStrength
    var body: some View {
        Text(strength.title).font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 3).background(strength.color, in: .capsule)
    }
}

/// The topic's name, its label, and the answers behind it.
private struct GapEvidence: View {
    let offer: GapModel.Offer
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Flow { Text(offer.name).font(.body.weight(.semibold)); StrengthLabel(strength: offer.standing.strength) }
            Text(offer.evidence).font(.subheadline).foregroundStyle(Color.quiet)
            if let exam = offer.exam { Text(exam).font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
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

/// Today: the one topic to work on, or the session to continue.
struct GapTodayCard: View {
    let gaps: GapModel
    let guided: GuidedLessonShelf
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let offer = gaps.open == nil ? gaps.suggestion : nil
        Group {
            if let notice = gaps.notice { Label(notice, systemImage: "checkmark.circle").foregroundStyle(Color.ring).frame(minHeight: 44).accessibilityIdentifier("gap-notice") }
            if let open = gaps.open {
                GapContinue(gaps: gaps, guided: guided, session: open).card()
            } else if let offer {
                card(offer)
            }
        }
        // "Not today" can bring up another topic.
        .ignoresTapsAtFirst(offer?.id)
        .onChange(of: gaps.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice).post() } }
    }

    private func card(_ offer: GapModel.Offer) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack { title(offer); Spacer(minLength: 12); notToday(offer) }
                VStack(alignment: .leading, spacing: 10) { title(offer); notToday(offer) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { IconTile(icon: "leaf", color: .mint); GapEvidence(offer: offer).frame(minWidth: 300, maxWidth: .infinity, alignment: .leading); start(offer) }
                VStack(alignment: .leading, spacing: 14) { GapEvidence(offer: offer); start(offer) }
            }
        }
        .card()
        .accessibilityElement(children: .contain).accessibilityIdentifier("gap-offer")
    }

    private func title(_ offer: GapModel.Offer) -> some View {
        Text(offer.kind == .work ? "A topic to work on" : "A topic to check").font(.display(25)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func notToday(_ offer: GapModel.Offer) -> some View {
        Button("Not today") { gaps.notToday(offer) }.buttonStyle(.quiet).fixedSize().accessibilityHint("Hides \(offer.name) here until tomorrow.")
    }

    private func start(_ offer: GapModel.Offer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(offer.start) { gaps.clearNotice(); navigation.open(offer) }.buttonStyle(.quiet).fixedSize().accessibilityLabel("\(offer.start): \(offer.name)")
            Text(offer.time).font(.footnote).foregroundStyle(Color.quiet)
        }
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
