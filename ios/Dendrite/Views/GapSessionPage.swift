import DendriteCore
import SwiftUI

/// The number of a step in a circle, or a check mark once it is done.
struct StepNumber: View {
    enum State { case idle, done, current, next }
    let number: Int
    let state: State
    @ScaledMetric(relativeTo: .subheadline) private var size = 30.0

    var body: some View {
        Group { if state == .done { Image(systemName: "checkmark") } else { Text("\(number)") } }
            .font(.subheadline.weight(.semibold)).foregroundStyle(state == .current ? .white : Color.ink)
            .frame(width: size, height: size)
            .background(state == .current ? Color.evergreen : state == .next ? .clear : Color.chosen, in: .circle)
            .overlay { if state == .next { Circle().strokeBorder(Color(hex: 0xC9D2C6)) } }
            .accessibilityHidden(true)
    }
}

/// Close, and where she is. The steps are labels, not buttons.
private struct GapHeader: View {
    let steps: [String]
    let index: Int
    /// The last step has its own way out.
    private var canClose: Bool { index < steps.count - 1 }
    let close: () -> Void
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { if canClose { button.fixedSize() }; Spacer(minLength: 16); labels.fixedSize(); Spacer(minLength: 16); if canClose { button.fixedSize().hidden() } }
            HStack(spacing: 16) { if canClose { button.fixedSize() }; current.fixedSize(); Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 8) { if canClose { button }; current }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 12)
        .overlay(alignment: .bottom) { Color.line.frame(height: 1) }
    }

    private var button: some View {
        Button("Close", systemImage: "xmark", action: close).buttonStyle(.quiet).accessibilityHint("Your place is saved.")
    }

    private var labels: some View {
        HStack(spacing: 20) {
            ForEach(Array(steps.enumerated()), id: \.offset) { number, title in
                HStack(spacing: 8) {
                    StepNumber(number: number + 1, state: number < index ? .done : number == index ? .current : .next)
                    Text(title).fontWeight(number == index ? .semibold : .regular).foregroundStyle(number == index ? Color.ink : .quiet)
                }
            }
        }
        .accessibilityElement().accessibilityLabel("Step \(index + 1) of \(steps.count), \(steps[index])").accessibilityIdentifier("gap-step")
    }

    private var current: some View {
        Text("\(Text(steps[index]).bold()) · Step \(index + 1) of \(steps.count)").fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("gap-step")
    }
}

private extension EnvironmentValues {
    /// The page's scroll view, for the fields deep inside it.
    @Entry var pageScroll: ScrollViewProxy?
}

extension GapSession {
    /// The quick replies and the main button. Sharing has no key: what is sent to ChatGPT first is always a tap.
    /// Nor does trying again, or anything in place of a reply that didn't come.
    func stepKeys(canReach: Bool) -> [KeyAction] {
        if isCovered { return [] }
        if isWaiting { return [.escape("Cancel") { self.cancel() }] }
        guard place.sharing == nil else { return [] }
        switch place.step {
        case .mixUp:
            guard canReach, !isStuck, !place.isGuessWrong else { return [] }
            if place.guess != nil { return KeyAction.go("Yes, that’s it", space: false) { self.confirmGuess() } }
            return zip("123456789", place.opening?.quickReplies ?? []).map { number, reply in
                KeyAction(title: "Reply \(number)", key: KeyEquivalent(number)) { self.answer(reply) }
            }
        case .fix: return work.reply == nil ? [] : KeyAction.go(nextIdeaTitle) { self.nextIdea() }
        case .review: return KeyAction.go(nextItemTitle) { self.nextItem() }
        // The questions have keys of their own, and the other two lead to other pages.
        case .lesson, .questions, .end: return []
        }
    }

    fileprivate var nextIdeaTitle: String { isLastIdea ? "Try new questions" : "Next idea" }
    fileprivate var nextItemTitle: String { isLastItem ? "Try new questions" : "Next" }
}

extension QuestionRun {
    /// As in a study session. "Looks wrong" has no key.
    func questionKeys(checked: @escaping @MainActor () -> Void = {}, next: @escaping @MainActor () -> Void) -> [KeyAction] {
        guard let question else { return [] }
        if answer != nil { return KeyAction.go(nextTitle, next) }
        return KeyAction.answers(question.content.options.map(\.id), pick) + (picked == nil ? [] : KeyAction.go("Check", space: false) { self.check(); checked() })
    }

    fileprivate var nextTitle: String { isLast ? "See how it went" : "Next question" }
}

/// The open session on her gaps.
struct GapSessionPage: View {
    let study: StudyModel
    let gaps: GapModel
    let guided: GuidedLessonShelf
    let account: AppModel
    let session: GapSession
    @Environment(Navigation.self) private var navigation
    @Environment(Connectivity.self) private var network
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    @State private var room = CGSize(width: 1000, height: 1000)
    @AccessibilityFocusState private var isAtTop: Bool

    private var isWide: Bool { room.width >= 980 && !type.isAccessibilitySize }
    /// The largest text leaves no room for a header that stays.
    private var isCramped: Bool { type.isAccessibilitySize }
    private var canReach: Bool { account.connection == .signedIn(plan: true) && !network.isOffline }

    /// A new one starts at the top.
    private var moment: [String] {
        let place = session.place
        return [session.hasStartedOver ? "over" : "", place.step.rawValue, "\(place.idea)", "\(place.item)", "\(session.run?.index ?? 0)", place.sharing?.rawValue ?? ""]
    }

    var body: some View {
        // Read on every pass. While the page is held back nothing else does, and then the measured width would be missed.
        let _ = isWide
        VStack(spacing: 0) {
            if !isCramped { header }
            ScrollViewReader { scroll in
                Page {
                    if isCramped { header.padding(.horizontal, width == .compact ? -18 : -40) }
                    content.id("top").accessibilityFocused($isAtTop)
                }
                .environment(\.pageScroll, scroll)
                .onChange(of: moment) { scroll.scrollTo("top", anchor: .top); isAtTop = true }
            }
        }
        .ignoresTapsAtFirst(moment)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .onAppear { session.opened() }
        .onChange(of: session.isUnreadable) { session.opened() }
        .keys(keys, shown: shown)
        .onChange(of: session.spoken) { _, spoken in if let spoken { AccessibilityNotification.Announcement(spoken.text).post() } }
    }

    private var header: some View {
        GapHeader(steps: session.steps, index: session.stepIndex) {
            close()
        }
    }

    private func close() {
        gaps.closed()
        navigation.destination = .today
    }

    /// A reply can be asked for just before the press. Then Escape stops that.
    private func leave() { if session.isWaiting { session.cancel() } else { close() } }

    /// Escape stops a reply first, and then closes.
    private var keys: [KeyAction] {
        let step = session.stepKeys(canReach: canReach)
        switch session.place.step {
        case .end: return KeyAction.go("Done") { navigation.back() } + [.escape("Done") { navigation.back() }]
        case _ where session.isCovered: return [.escape("Close", close)]
        case _ where session.isWaiting: return step
        case .lesson:
            let open = guided.lesson(on: session.topicID).map { lesson in KeyAction.go("Open the lesson") { navigation.startGap(lesson: lesson) } } ?? []
            return open + [.escape("Close", leave)]
        case .questions where gaps.blocking == nil && session.run?.question == nil: return KeyAction.go("Finish") { session.finish() } + [.escape("Close", leave)]
        default: return step + [.escape("Close", leave)]
        }
    }

    /// Also changes with each reply, which has to be read before a key goes on from it.
    private var shown: [String] {
        let place = session.place
        return moment + [place.opening?.question ?? "", place.guess ?? "", session.work.reply ?? "", "\(place.isGuessWrong) \(session.isWaiting) \(session.isCovered)"]
    }

    @ViewBuilder private var content: some View {
        switch session.place.step {
        case _ where session.isGivingAway: narrow { GapBlocked(name: gaps.blocking ?? "this topic", isSameQuestion: true) }
        case _ where session.isUnreadable: narrow { Text("Your saved answers can’t be read right now, so this waits. Your place is saved.").fixedSize(horizontal: false, vertical: true) }
        case _ where session.isHeldBack:
            narrow {
                Text("This page shows right answers, so Dendrite first has to save that you’ve seen them. Check that the iPad has free storage, then try again.").fixedSize(horizontal: false, vertical: true)
                Button("Try again") { session.opened() }.buttonStyle(.quiet)
            }
        case .mixUp where session.place.sharing != nil: columns { ShareAgain(gaps: gaps, session: session, help: help, isDemo: account.mode == .mock) } trailing: { missed }
        case .mixUp: columns { missed } trailing: { MixUpCard(session: session, canReach: canReach, help: help) }
        case .fix: columns { IdeaCard(session: session, canReach: canReach, isStacked: !isWide, help: help) } trailing: { OwnWordsCard(session: session, canReach: canReach, help: help) }
        case .review: narrow { review }
        case .lesson: narrow { lesson }
        case .questions: questions
        case .end: GapEnd(gaps: gaps, session: session, isWide: isWide)
        }
    }

    private func columns(@ViewBuilder _ leading: () -> some View, @ViewBuilder trailing: () -> some View) -> some View {
        Group { if isWide { ColumnLayout(ratio: 1.1, spacing: 22) { leading(); trailing() } } else { VStack(spacing: 22) { leading(); trailing() } } }
    }

    private func narrow(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 18, content: content).fixedSize(horizontal: false, vertical: true).card().frame(maxWidth: 820).frame(maxWidth: .infinity)
    }

    /// In place of what needs the tutor, when there is no reply or no connection.
    private var help: GapHelp { GapHelp(session: session, isOffline: network.isOffline, canReach: canReach, needsPlanUse: account.connection == .signedIn(plan: false)) }

    private var missed: some View { MissedView(item: session.first).fixedSize(horizontal: false, vertical: true).card() }

    @ViewBuilder private var review: some View {
        let item = session.item
        Text("\(session.place.item + 1) of \(session.material.missed.count)").eyebrow()
        MissedView(item: item)
        if !item.explanation.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Why").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                StudyText(item.explanation)
                if let mixUp = item.mixUp { StudyText("A common mix-up: \(mixUp.lowercasedFirst)").foregroundStyle(Color.quiet) }
            }
        }
        Button(session.nextItemTitle) { session.nextItem() }.buttonStyle(.primary)
    }

    /// Only if the lesson itself can't be opened from where she continued.
    @ViewBuilder private var lesson: some View {
        Text("Take the lesson").font(.display(28)).accessibilityAddTraits(.isHeader)
        Flow {
            if let lesson = guided.lesson(on: session.topicID) { Button("Open the lesson") { navigation.startGap(lesson: lesson) }.buttonStyle(.primary) }
            Button("Try new questions") { session.startQuestions() }.buttonStyle(.quiet)
        }
    }

    @ViewBuilder private var questions: some View {
        if let blocking = gaps.blocking {
            narrow { GapBlocked(name: blocking) }
        } else if let run = session.run, run.question != nil {
            narrow {
                RunCard(run: run, title: "New question \(run.position)", aside: session.place.way == .tutor ? "Your tutor waits until you finish" : "On your own", hide: session.hideQuestion) { session.nextQuestion() }
            }
        } else {
            narrow {
                Text("No new questions left").font(.display(28)).accessibilityAddTraits(.isHeader)
                Text("You’ve answered every question on this topic. \(session.place.way == .lesson ? "The ones you missed come back" : "The ones you missed come back tomorrow"), so Dendrite can check this then.")
                Button("Finish") { session.finish() }.buttonStyle(.primary)
            }
        }
    }
}

// MARK: Pieces

private extension Color {
    static let tutor = Color(hex: 0xEFEBF8), tutorInk = Color(hex: 0x57458F), warning = Color(hex: 0xF8EFE3)
}

/// Says who wrote a text: the tutor, or Dendrite's checked content.
private struct Written: View {
    let text: String
    var isTutor = false
    var body: some View {
        Label(text, systemImage: isTutor ? "text.bubble" : "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(isTutor ? Color.tutorInk : .ring)
    }
}

private struct TutorSays: View {
    var title = "Your tutor"
    let paragraphs: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Written(text: title, isTutor: true)
            // Plain text only: replies are never treated as markup or links.
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { StudyText($1).textSelection(.enabled) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(17).frame(maxWidth: .infinity, alignment: .leading).background(Color.tutor, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

private struct YouSaid: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 15).padding(.vertical, 11)
            .background(Color(hex: 0xECEEE6), in: .rect(cornerRadius: 16)).padding(.leading, 40).frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("You said: \(text)")
    }
}

private struct Thinking: View {
    let session: GapSession
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TutorSays(paragraphs: ["Thinking…"])
            Button("Cancel") { session.cancel() }.buttonStyle(.quiet)
        }
    }
}

/// Why the tutor can't go on, and the ways that don't need it.
private struct GapHelp: View {
    let session: GapSession
    let isOffline, canReach, needsPlanUse: Bool
    @Environment(Navigation.self) private var navigation

    /// Something is in the way of the step on screen.
    var isNeeded: Bool { !session.isWaiting && (!canReach || session.isStuck) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("gap-trouble")
            Flow {
                if canReach {
                    if session.isStuck { Button("Try again") { session.tryAgain() } }
                } else if !isOffline {
                    Button(needsPlanUse ? "Allow plan use" : "Connect ChatGPT") { navigation.sheet = .profile }
                }
                if session.isAsideAsking { Button("Back to the idea") { session.dropAside() } }
                Button("Go over it on your own") { session.goOverAlone() }
            }
            .buttonStyle(.quiet)
        }
        .padding(17).frame(maxWidth: .infinity, alignment: .leading).background(Color.warning, in: .rect(cornerRadius: 16))
    }

    private var text: String {
        if isOffline { return "You’re offline, so your tutor can’t answer. Your place is saved." }
        if needsPlanUse { return "ChatGPT is connected, but without plan use, so your tutor can’t answer. Your place is saved." }
        if !canReach { return "ChatGPT isn’t connected, so your tutor can’t answer. Your place is saved." }
        return session.troubleText
    }
}

/// Typing beside a send button. The keyboard's Return key starts a new line.
private struct GapField: View {
    let placeholder: String
    @Binding var text: String
    let canSend: Bool
    let id: String
    let send: () -> Void
    @FocusState private var isTyping: Bool
    @Environment(\.pageScroll) private var scroll

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 6) {
                TextField(placeholder, text: $text, axis: .vertical).lineLimit(1...6).padding(14).focused($isTyping).leavesWithEscape().accessibilityIdentifier(id)
                Button(action: leaveAndSend) {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(Color.evergreen.opacity(canSend ? 1 : 0.4), in: .circle)
                }
                .buttonStyle(.plain).hoverEffect().disabled(!canSend).accessibilityLabel("Send").padding(4)
            }
            .background(.white, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xC9D2C6)) }
            if text.count > GapSession.maximumDraft {
                Label("That’s \(text.count.formatted()) characters. Shorten it to \(GapSession.maximumDraft.formatted()) to send it.", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Color.sideChain)
            }
        }
        .keptAboveKeyboard(isTyping: isTyping, hint: nil, scroll, id: id + "-field")
        // Two fields can be on the page, so this is for the one with the cursor.
        .keys(isTyping && canSend ? [KeyAction(title: "Send", key: .return, modifiers: .command, run: leaveAndSend)] : [])
    }

    private func leaveAndSend() {
        guard canSend else { return }
        isTyping = false
        send()
    }
}

/// A missed question or card with her answer and the right one.
private struct MissedView: View {
    let item: MissedItem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.isCard ? "A card you missed" : "A question you missed").font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet)
            StudyText(item.prompt).accessibilityAddTraits(.isHeader)
            if let chosen = item.chosen { box(item.isCard ? "Your answer" : "You chose", chosen, Color.apricot) } else if item.sawAnswer { Text("You asked to see the answer.").foregroundStyle(Color.quiet) }
            if !item.answer.isEmpty { box("Right answer", item.answer, Color(hex: 0xEBF3E9)) }
        }
    }

    private func box(_ title: String, _ text: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(title).font(.footnote.weight(.semibold)); StudyText(text) }
            .padding(15).frame(maxWidth: .infinity, alignment: .leading).background(color, in: .rect(cornerRadius: 16)).accessibilityElement(children: .combine)
    }
}

// MARK: Sharing again

/// The tutor's part waits at its start: it came from a backup, or ended with her agreement. Nothing is sent from here until she starts it, and
/// agrees if she hasn't.
private struct ShareAgain: View {
    let gaps: GapModel
    let session: GapSession
    let help: GapHelp
    let isDemo: Bool
    @State private var shown: GapShown?
    @State private var isReady = false
    @State private var asks = false

    var body: some View {
        let hasAgreed = gaps.sharing.isOn
        VStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Start again with your tutor").font(.display(28)).accessibilityAddTraits(.isHeader)
                Text(GapWording.startAgain(session.place.sharing ?? .restored)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("gap-share-again")
                if help.canReach {
                    Flow {
                        Button("Start with your tutor") { if hasAgreed { session.startAgain() } else { asks = true } }.buttonStyle(.primary).disabled(!isReady)
                        Button("Go over it on your own") { session.goOverAlone() }.buttonStyle(.quiet)
                    }
                } else {
                    help
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            if help.canReach, isReady { GapShared(material: session.material, isDemo: isDemo, hasAgreed: hasAgreed, isBlocked: gaps.blocking != nil) { shown = gaps.shown(session.material) } }
        }
        // What is listed has to be complete before she starts.
        .task { await session.prepareToShare(); isReady = true }
        .sheet(item: $shown, onDismiss: gaps.closedShown) { GapSharedSheet(shown: $0).preferredColorScheme(.light).tint(.evergreen).staysOpenAtFirst() }
        .sheet(isPresented: $asks) {
            TutorSharingSheet(gaps: gaps, isDemo: isDemo) { session.startAgain() }.closesWithEscape().preferredColorScheme(.light).tint(.evergreen).staysOpenAtFirst()
        }
    }
}

// MARK: Find the mix-up

private struct MixUpCard: View {
    @Bindable var session: GapSession
    let canReach: Bool
    let help: GapHelp

    var body: some View {
        let place = session.place
        VStack(alignment: .leading, spacing: 16) {
            if session.hasStartedOver { Text(GapWording.startedOver).font(.subheadline).foregroundStyle(Color.quiet).accessibilityIdentifier("gap-started-over") }
            if let opening = place.opening, place.guess == nil { TutorSays(paragraphs: [opening.question]) }
            if let said = place.said { YouSaid(said) }
            if let guess = place.guess { TutorSays(title: "Your tutor’s guess", paragraphs: [guess]) }
            if place.isGuessWrong { TutorSays(paragraphs: ["Okay. " + GapSession.whatInstead]) }
            if let pending = session.pendingText { YouSaid(pending) }
            if session.isWaiting { Thinking(session: session) } else if help.isNeeded { help } else { choices }
            if place.guess == nil, place.opening != nil {
                Text("Not scored. This just helps your tutor find the mix-up.").font(.footnote).foregroundStyle(Color.quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        // The guess and its buttons take the place of the quick replies.
        .ignoresTapsAtFirst([place.guess != nil, place.isGuessWrong, session.isWaiting])
    }

    @ViewBuilder private var choices: some View {
        let place = session.place
        if place.isGuessWrong {
            GapField(placeholder: "Tell your tutor", text: $session.draft, canSend: session.canSend, id: "gap-draft", send: session.send)
            Button("I’m not sure") { session.isNotSure() }.buttonStyle(.quiet)
        } else if place.guess != nil {
            Flow {
                Button("Yes, that’s it") { session.confirmGuess() }.buttonStyle(.primary)
                Button("Not quite") { session.rejectGuess() }.buttonStyle(.quiet)
            }
        } else if let opening = place.opening {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(opening.quickReplies, id: \.self) { reply in
                    Button { session.answer(reply) } label: { StudyText(reply).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(.quiet)
                }
            }
            GapField(placeholder: "Or say it in your own words", text: $session.draft, canSend: session.canSend, id: "gap-draft", send: session.send)
        }
    }
}

// MARK: Fix it

private struct IdeaCard: View {
    @Bindable var session: GapSession
    let canReach: Bool
    /// The open question is further down, and could be out of view after a side question.
    let isStacked: Bool
    let help: GapHelp
    @State private var asks = false

    var body: some View {
        if let idea = session.idea {
            let work = session.work, isAside = session.isAsideAsking
            VStack(alignment: .leading, spacing: 16) {
                Text("Idea \(session.place.idea + 1) of \(session.place.ideas.count)").eyebrow()
                StudyText(idea.title).font(.display(28)).accessibilityAddTraits(.isHeader)
                TutorSays(paragraphs: idea.paragraphs)
                if work.showsAnotherWay { TutorSays(title: "Another way to see it", paragraphs: [idea.anotherWay]) }
                ForEach(Array(work.asked.enumerated()), id: \.offset) { _, exchange in
                    YouSaid(exchange.asked)
                    TutorSays(paragraphs: [exchange.reply])
                }
                if isStacked, !work.asked.isEmpty, work.reply == nil, !isAside {
                    StudyText("Your question is still open: \(idea.question)").font(.subheadline.weight(.semibold)).accessibilityIdentifier("gap-still-open")
                }
                if isAside {
                    if let pending = session.pendingText { YouSaid(pending) }
                    if session.isWaiting { Thinking(session: session) } else { help }
                } else {
                    Flow {
                        if !work.showsAnotherWay { Button("Explain it another way") { session.showAnotherWay() } }
                        if canReach, !asks { Button("Ask a question") { asks = true }.disabled(session.place.pending != nil) }
                    }
                    .buttonStyle(.quiet)
                    if asks, canReach { GapField(placeholder: "Ask about this idea", text: $session.sideDraft, canSend: session.canAsk, id: "gap-side-draft") { session.askAside(); asks = false } }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            .onAppear { asks = !session.sideDraft.isEmpty }
            .onChange(of: session.place.idea) { asks = false }
            // Cancel gives the question back, in its field.
            .onChange(of: isAside) { _, isAside in if !isAside, !session.sideDraft.isEmpty { asks = true } }
        }
    }
}

/// The open question. It stays here whatever she asks beside it.
private struct OwnWordsCard: View {
    @Bindable var session: GapSession
    let canReach: Bool
    let help: GapHelp

    var body: some View {
        if let idea = session.idea {
            let work = session.work, checked = session.checkedText, isAside = session.isAsideAsking
            VStack(alignment: .leading, spacing: 16) {
                StudyText("In your own words: \(idea.question.lowercasedFirst)").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("gap-question")
                if let answer = work.answer { YouSaid(answer) }
                if let reply = work.reply {
                    TutorSays(paragraphs: [reply])
                    // A side answer on its way would be lost.
                    Button(session.nextIdeaTitle) { session.nextIdea() }.buttonStyle(.primary).disabled(session.isWaiting)
                } else if !isAside, let pending = session.pendingText {
                    YouSaid(pending)
                    if session.isWaiting { Thinking(session: session) } else { help; skip }
                } else {
                    if canReach {
                        GapField(placeholder: "Your answer", text: $session.draft, canSend: session.canSend, id: "gap-draft", send: session.send)
                    } else if !isAside {
                        help
                    }
                    if !session.isWaiting { skip }
                }
                checkedBox(checked)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            .ignoresTapsAtFirst([work.reply != nil, session.isWaiting])
        }
    }

    private var skip: some View {
        Flow {
            Text("Not scored. Or").font(.footnote).foregroundStyle(Color.quiet).frame(minHeight: 44)
            Button { session.nextIdea() } label: { Text("skip this").font(.footnote.weight(.semibold)).underline().frame(minHeight: 44).contentShape(.rect) }
                .buttonStyle(.plain).hoverEffect().accessibilityLabel("Skip this question").accessibilityHint(session.nextIdeaTitle)
        }
    }

    private func checkedBox(_ checked: (isLesson: Bool, text: String)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Written(text: "From the \(checked.isLesson ? "lesson" : "explanation") · checked by Dendrite")
            StudyText(checked.text).font(.subheadline)
        }
        .padding(17).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16)).accessibilityElement(children: .combine)
    }
}

// MARK: New questions

/// One new question, graded by Dendrite. There is no hint and no tutor here.
struct RunCard: View {
    let run: QuestionRun
    let title: String
    let aside: String
    /// "Looks wrong".
    let hide: () -> Void
    let next: @MainActor () -> Void
    @AccessibilityFocusState private var readsFeedback: Bool

    var body: some View {
        if let question = run.question {
            let content = question.content, answer = run.answer
            ViewThatFits(in: .horizontal) {
                HStack { Text(title).eyebrow(); Spacer(minLength: 12); Text(aside).font(.subheadline).foregroundStyle(Color.quiet) }
                VStack(alignment: .leading, spacing: 6) { Text(title).eyebrow(); Text(aside).font(.subheadline).foregroundStyle(Color.quiet) }
            }
            if let note = run.note { Label(note, systemImage: "flag").font(.subheadline).foregroundStyle(Color.quiet).accessibilityIdentifier("gap-hidden") }
            if question.origin == .generated { GeneratedNote() } else { Written(text: "Checked question · graded by Dendrite") }
            StudyText(content.prompt).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 9) { ForEach(content.options) { option($0, content, answer) } }.ignoresTapsAtFirst(question.id)
            if answer != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(run.isRight ? "Right, without help" : "Not quite. This one comes back on a later day.").font(.body.weight(.semibold)).foregroundStyle(run.isRight ? Color.ring : .sideChain)
                    StudyText(content.explanation)
                }
                .padding(17).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
                .accessibilityElement(children: .combine).accessibilityFocused($readsFeedback)
            }
            Flow {
                if answer != nil {
                    Button(run.nextTitle, action: next).buttonStyle(.primary)
                    Button("Looks wrong", systemImage: "flag", action: hide).buttonStyle(.quiet)
                        .accessibilityHint("Hides this question and leaves it out of your results. You can bring it back.")
                } else {
                    Button("Check") { run.check(); readsFeedback = true }.disabled(run.picked == nil).accessibilityHint(run.picked == nil ? "Choose an answer first." : "Your first checked answer counts.")
                        .buttonStyle(.primary)
                }
            }
            .ignoresTapsAtFirst(answer != nil)
            .keys(run.questionKeys(checked: { readsFeedback = true }, next: next), shown: [question.id, answer?.optionID])
            .onChange(of: run.note) { _, note in if let note { AccessibilityNotification.Announcement(note).post() } }
        }
    }

    private func option(_ option: SessionOption, _ content: SessionQuestion, _ answer: QuestionUse?) -> some View {
        let isPicked = (answer?.optionID ?? run.picked) == option.id, isKey = answer != nil && option.id == content.keyID
        let icon = isKey ? "checkmark.circle.fill" : answer != nil && isPicked ? "xmark.circle" : isPicked ? "largecircle.fill.circle" : "circle"
        let isWrong = answer != nil && isPicked && !isKey
        return Button { run.pick(option.id) } label: {
            VStack(alignment: .leading, spacing: 3) {
                if answer != nil, isPicked { Text("Your answer").font(.footnote.weight(.semibold)).foregroundStyle(isWrong ? Color.sideChain : .ring) }
                Label { StudyText(option.text) } icon: { Image(systemName: icon).foregroundStyle(isWrong ? Color.sideChain : .ink) }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.quiet(selected: isKey || isPicked && !isWrong))
        .overlay { if isWrong { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.sideChain).allowsHitTesting(false) } }
        // Not disabled once answered, because that would fade the text being read.
        .allowsHitTesting(answer == nil)
        .accessibilityLabel(option.text + (answer == nil ? "" : isKey ? ", correct" + (isPicked ? ", your answer" : "") : isPicked ? ", your answer, not right" : ""))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

// MARK: What's next

private struct GapEnd: View {
    let gaps: GapModel
    let session: GapSession
    let isWide: Bool
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let back = session.comingBack, showsBack = back != .init(now: 0, tomorrow: 0, later: 0, cards: 0, inAWeek: 0)
        Group {
            if isWide, showsBack { ColumnLayout(ratio: 1.1, spacing: 22) { VStack(spacing: 22) { result; note }; comingBack(back) } } else { VStack(spacing: 22) { result; note; if showsBack { comingBack(back) } } }
        }
        .ignoresTapsAtFirst(true)
    }

    private var result: some View {
        let count = session.run?.ids.count ?? 0, wrong = session.run?.wrong ?? []
        return VStack(alignment: .leading, spacing: 18) {
            Text(count == 0 ? "No new questions this time" : "\(session.run?.right.count ?? 0) of \(count) right, without help").font(.display(34, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            if let standing = gaps.standing(session.topicID) {
                Flow { Text(standing.topic.name).font(.body.weight(.semibold)); StrengthLabel(strength: standing.strength) }
                Text(GapWording.change(standing, rightBefore: session.place.rightBefore, answeredBefore: session.place.answeredBefore, answered: count))
            }
            Flow {
                Button("Done") { navigation.back() }.buttonStyle(.primary)
                ForEach(Array(wrong.enumerated()), id: \.element) { index, answered in
                    Button(wrong.count == 1 ? "Go over the one you missed" : "Go over missed question \(index + 1)") { navigation.sheet = .question(answered) }.buttonStyle(.quiet)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    /// What went into the notebook. After "Not quite" nothing did, and she can write it herself.
    @ViewBuilder private var note: some View {
        let notebook = gaps.notebook
        if let entry = notebook.confirmed(in: session.place.id) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Noted in \(notebook.title)", systemImage: "bookmark").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                StudyText(entry.sentence)
                Button("Open notebook") { navigation.openNotebook(entry.id) }.buttonStyle(.quiet)
            }
            .fixedSize(horizontal: false, vertical: true).card().accessibilityElement(children: .contain).accessibilityIdentifier("gap-noted")
        } else if session.place.isGuessWrong, !session.material.missed.isEmpty, !notebook.isUnreadable, notebook.notebook.entry(about: session.first.id) == nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Want to remember what it was?").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Your tutor’s guess wasn’t right, so it wasn’t noted. You can write it yourself.").foregroundStyle(Color.quiet)
                Button("Write your own note") { navigation.sheet = .note(notebook.draft(after: session)) }.buttonStyle(.quiet)
            }
            .fixedSize(horizontal: false, vertical: true).card()
        }
    }

    private func comingBack(_ back: GapSession.ComingBack) -> some View {
        let missed = { (count: Int) in "\(TopicCatalog.items(count, "question")) you missed" }
        let rows = [
            (back.now, "Ready now", missed(back.now)), (back.tomorrow, "Tomorrow", missed(back.tomorrow)), (back.later, "On a later day", missed(back.later)),
            (back.cards, "In your daily review", "\(TopicCatalog.items(back.cards, "card")) you missed"),
            (back.inAWeek, "In a week", back.inAWeek == 1 ? "The one you got right, to check it stuck" : "The \(back.inAWeek) you got right, to check they stuck"),
        ].filter { $0.0 > 0 }
        return VStack(alignment: .leading, spacing: 14) {
            Text("What comes back").font(.display(25)).accessibilityAddTraits(.isHeader)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 14) {
                    StepNumber(number: index + 1, state: .idle)
                    VStack(alignment: .leading, spacing: 2) { Text(row.1).font(.body.weight(.semibold)); Text(row.2).font(.subheadline).foregroundStyle(Color.quiet) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }
}

enum GapWording {
    static let startedOver = "Something you missed here was hidden, withdrawn or settled, so your tutor started over with what’s left."

    static func startAgain(_ reason: GapSession.Sharing) -> String {
        switch reason {
        case .removed, .changed: "What you missed here has changed, so your tutor starts over with what’s there now."
        case .notAgreed: "Your tutor works with you once you’ve agreed to what it gets. Nothing more is sent until then, and it starts over."
        case .signedOut: "ChatGPT was disconnected, so what you agreed to has ended. Nothing more is sent until you agree again, and your tutor starts over."
        case .restored: "This came from a backup, so your tutor starts over. Nothing is sent until you start."
        }
    }

    /// What the new answers did to the topic's record. Only the app's own counts and label, and the same answers as the label.
    static func change(_ standing: TopicStrengths.Standing, rightBefore: Int, answeredBefore: Int, answered: Int) -> String {
        let answers = standing.answers, things = standing.cards.total == 0 ? TopicCatalog.items(answers.total, "question") : "\(answers.total) questions and cards"
        let now = "\(answers.correct) of \(things) right."
        guard answered > 0 else { return "There are no new questions left on this topic, so nothing has changed yet: " + now }
        let before = answeredBefore == 0 ? "You had answered none before." : "Before this it was \(rightBefore) of \(answeredBefore)."
        // Cards can't make up for too many missed questions.
        let share = standing.share != answers.accuracy ? " of the questions" : ""
        let next: String? = switch standing.strength {
        case .needsWork: "It stays at Needs work until 60%\(share) are right."
        case .gettingThere: standing.isMostlyRight ? "Strong needs right answers on another day too." : "Strong needs 80%\(share), on two different days."
        case .notEnough: "Dendrite needs \(TopicStrengths.minimumAnswers) answers to say more."
        case .rightSoFar, .strong: nil
        }
        return [now, before, next].compactMap { $0 }.joined(separator: " ")
    }
}

// MARK: Too little to go on

/// A few new questions on a topic missed on a practice exam, to see whether there is a gap.
struct GapCheckPage: View {
    let gaps: GapModel
    let topicID: String
    @Environment(Navigation.self) private var navigation
    @State private var run: QuestionRun?
    @State private var isOver = false
    @AccessibilityFocusState private var isAtTop: Bool

    /// A new one starts at the top.
    private var moment: [Int] { [run?.index ?? 0, isOver ? 1 : 0] }

    var body: some View {
        let standing = gaps.standing(topicID)
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: "xmark") { navigation.back() }.buttonStyle(.quiet).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 40).padding(.vertical, 12)
            ScrollViewReader { scroll in Page {
                VStack(alignment: .leading, spacing: 18) {
                    if let blocking = gaps.blocking {
                        GapBlocked(name: blocking)
                    } else if let run, !isOver {
                        if run.index == 0, run.answer == nil, let standing {
                            Text("You’ve answered \(TopicCatalog.items(standing.answers.total, standing.cards.total > 0 ? "question or card" : "question")) on this topic. \(run.ids.count == 1 ? "This one shows" : "These \(run.ids.count) show") whether there’s a gap.")
                                .foregroundStyle(Color.quiet)
                        }
                        RunCard(run: run, title: "\(standing?.topic.name ?? "") · \(run.position)", aside: "On your own", hide: { hide(run) }) { if !run.next() { isOver = true } }
                    } else if isOver, let standing {
                        end(standing)
                    }
                }
                .fixedSize(horizontal: false, vertical: true).card().frame(maxWidth: 820).frame(maxWidth: .infinity)
                .id("top").accessibilityFocused($isAtTop)
            }
            .onChange(of: moment) { scroll.scrollTo("top", anchor: .top); isAtTop = true } }
        }
        .ignoresTapsAtFirst(moment)
        .onAppear { if let run { run.showedAnswers() } else if gaps.blocking == nil { run = gaps.check(topicID) } }
        .keys((isOver ? KeyAction.go(isWeak ? "Work on it" : "Done", goOn) : []) + [.escape("Close") { navigation.back() }], shown: moment)
    }

    private var isWeak: Bool { gaps.offer(on: topicID)?.kind == .work }
    /// The start page says what would be sent, and sends nothing itself.
    private func goOn() { if isWeak { navigation.openGapStart(topicID) } else { navigation.back() } }

    private func hide(_ run: QuestionRun) {
        guard run.answer != nil else { return }
        run.hide { gaps.newQuestions(on: topicID, after: [], count: $0) }
        if run.ids.isEmpty { isOver = true }
    }

    @ViewBuilder private func end(_ standing: TopicStrengths.Standing) -> some View {
        let answers = standing.answers, missing = TopicStrengths.minimumAnswers - answers.total
        Text(standing.topic.name).eyebrow()
        Text("\(answers.correct) of \(answers.total) right so far").font(.display(34, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
        StrengthLabel(strength: standing.strength)
        if missing > 0 {
            Text("That’s not enough to say yet. Dendrite needs \(missing) more \(missing == 1 ? "answer" : "answers").")
        } else {
            Text(isWeak ? "That’s enough to see a gap. You can work on it now." : standing.strength == .needsWork ? "That’s enough to see a gap. What you missed comes back on a later day." : "No clear gap here. What you missed comes back on a later day.")
        }
        Flow {
            if isWeak {
                Button("Work on it", action: goOn).buttonStyle(.primary)
                Button("Not now") { navigation.back() }.buttonStyle(.quiet)
            } else {
                Button("Done", action: goOn).buttonStyle(.primary)
                if missing > 0, gaps.newCount(topicID) > 0 { Button("Answer \(min(missing, gaps.newCount(topicID))) more") { (run, isOver) = (gaps.check(topicID, count: missing), false) }.buttonStyle(.quiet) }
            }
        }
    }
}
