import DendriteCore
import PhotosUI
import SwiftUI

/// One step-by-step lesson with its own chat.
struct LessonPage: View {
    let study: StudyModel
    let account: AppModel
    let tutor: TutorModel
    let lessons: [TutorModel]
    let sessions: PracticeModel
    @Environment(Navigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var confirmsRestart = false
    @AccessibilityFocusState private var readsConnection: Bool
    private static let connectionID = "connection"

    var body: some View {
        ScrollViewReader { scroll in
            Page {
                BackRow {
                    ViewThatFits(in: .horizontal) {
                        HStack { title; Spacer(); controls.fixedSize(horizontal: true, vertical: false) }
                        VStack(alignment: .leading, spacing: 12) { title; controls }
                    }
                }
                Columns(ratio: 1.3) { lesson.ignoresTapsAtFirst(tutor.progress).keys(tutor.questionKeys, shown: tutor.progress.answers) } trailing: { scratchpad }
                Conversation(study: study, account: account, tutor: tutor, connect: { navigation.sheet = .profile }) { withAnimation { scroll.scrollTo(Conversation.composerID, anchor: .bottom) } }
            }
            // An explanation or hint can open below the edge of the screen.
            .onChange(of: tutor.progress) { old, new in
                if new.showsConnection, !old.showsConnection {
                    withAnimation { scroll.scrollTo(Self.connectionID) }
                    readsConnection = true
                    return
                }
                guard let step = tutor.lesson.steps.first(where: {
                    old.answers[$0.id] != new.answers[$0.id] || old.hinted.contains($0.id) != new.hinted.contains($0.id)
                }) else { return }
                // The next step shows once, when it appears, and only where the explanation above it still fits.
                let wasAtEnd = tutor.lesson.steps.allSatisfy { old.answers[$0.id] != nil }
                withAnimation { scroll.scrollTo(tutor.isAtEnd && !wasAtEnd && !textSize.isAccessibilitySize ? NextStep.id : step.replyID) }
            }
        }
    }

    private var title: some View { Text(tutor.lesson.title).font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader) }

    private var controls: some View {
        Flow {
            Button("\(study.preferences.tutorName) · \(study.preferences.style.title)") { navigation.sheet = .profile }
            Button("Start again", systemImage: "arrow.counterclockwise") { confirmsRestart = true }
                .disabled(!tutor.progress.hasStarted && tutor.messages.isEmpty)
                .confirmationDialog("Start this lesson again?", isPresented: $confirmsRestart, titleVisibility: .visible) {
                    Button("Start again", role: .destructive) { tutor.startAgain() }
                } message: { Text("This clears the page, scratchpad and conversation. Your answers stay in your history.") }
        }
        .buttonStyle(.quiet)
    }

    @ViewBuilder private var lesson: some View {
        switch tutor.lesson {
        case .geneExpression: geneExpression
        case .operons: operons
        }
    }

    /// Each question appears once the one before it is right.
    private var operons: some View {
        VStack(alignment: .leading, spacing: 14) {
            let (steps, solved) = (OperonLesson.steps, tutor.solvedCount)
            Text("Two separate questions").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(OperonLesson.introduction)
            Reply(OperonLesson.regulatorQuestion)
            Reply(OperonLesson.moleculeQuestion)
            ForEach(Array(steps.prefix(solved + 1).enumerated()), id: \.element.id) { index, step in
                Divider().padding(.vertical, 4)
                Text("Question \(index + 1) of \(steps.count)").eyebrow().accessibilityAddTraits(.isHeader)
                StepView(step: step, tutor: tutor)
                if tutor.progress.answers[step.id] == nil, !tutor.progress.hinted.contains(step.id) {
                    Button("Hint") { tutor.showHint(step) }.buttonStyle(.quiet)
                }
            }
            if solved == steps.count {
                Divider().padding(.vertical, 4)
                Text("All \(steps.count) done").font(.display(25)).accessibilityAddTraits(.isHeader)
                Text(OperonLesson.summary)
            }
            nextStep
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private var geneExpression: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("01 / Protein abundance").eyebrow()
            Text(GeneExpressionLesson.opening(study.preferences.style)).font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(premise)
            StepView(step: GeneExpressionLesson.question, tutor: tutor)
            Flow {
                if tutor.progress.answers[GeneExpressionLesson.question.id] == nil {
                    Button("Hint") { tutor.showHint(GeneExpressionLesson.question) }
                }
                // Its explanation stays open, so there is nothing left to tap for.
                if !tutor.progress.showsConnection { Button("How does this connect?") { tutor.showConnection() } }
                if !tutor.progress.showsFollowUp {
                    // The next thing to do once the question is answered.
                    if tutor.progress.answers[GeneExpressionLesson.question.id] != nil {
                        Button("Try a follow-up") { tutor.showFollowUp() }.buttonStyle(.primary)
                    } else {
                        Button("Try a follow-up") { tutor.showFollowUp() }
                    }
                }
            }
            .buttonStyle(.quiet)
            if tutor.progress.showsConnection { Reply(GeneExpressionLesson.connection).id(Self.connectionID).accessibilityFocused($readsConnection) }
            if tutor.progress.showsFollowUp {
                Divider().padding(.vertical, 4)
                Text("02 / Follow-up").eyebrow()
                StepView(step: GeneExpressionLesson.followUp, tutor: tutor)
                if tutor.progress.answers[GeneExpressionLesson.followUp.id] == nil {
                    Button("Hint") { tutor.showHint(GeneExpressionLesson.followUp) }.buttonStyle(.quiet)
                }
            }
            nextStep
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    @ViewBuilder private var nextStep: some View {
        if tutor.isAtEnd { NextStep(step: .after(tutor.lesson, lessons: lessons, sessions: sessions), sessions: sessions) }
    }

    private var premise: String {
        let start = if let prior = tutor.priorLessons {
            "\(prior.when) you studied \(prior.titles.formatted(.list(type: .and))). "
                + (prior.topicIDs.contains { ["transcription", "translation"].contains($0) } ? "Think back to the ribosome reading a message." : "Ribosomes translate mRNA into protein.")
        } else {
            "Ribosomes translate mRNA into protein."
        }
        return start + " Two cells contain equal amounts of the same mRNA."
    }

    private var scratchpad: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scratchpad").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Sketch a pathway or jot down your reasoning. Ink is never sent to your tutor.").foregroundStyle(Color.quiet)
            InkPad(study: study, key: tutor.inkKey, height: 300)
        }
        .card()
    }
}

struct Reply: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        StudyText(text).fixedSize(horizontal: false, vertical: true)
            .padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }
}

extension TutorChat {
    /// A reply can finish just before the press, so each key looks again and does only what it is listed for.
    func chatKeys(canSend: @escaping @MainActor () -> Bool, send: @escaping @MainActor () -> Void) -> [KeyAction] {
        if isReplying {
            let stop = { @MainActor in if self.isReplying { self.cancel() } }
            return [KeyAction(title: "Stop the reply", key: .return, modifiers: .command, run: stop), .escape("Stop the reply", stop)]
        }
        return canSend() ? [KeyAction(title: "Send", key: .return, modifiers: .command) { if !self.isReplying, canSend() { send() } }] : []
    }
}

extension TutorModel {
    /// For the question that is open. One key answers it, as one tap does.
    var questionKeys: [KeyAction] {
        let open = switch lesson {
        case .operons: lesson.steps.dropFirst(solvedCount).first
        case .geneExpression: lesson.steps.prefix(progress.showsFollowUp ? 2 : 1).first { progress.answers[$0.id] == nil }
        }
        if let open { return KeyAction.answers(open.options.map(\.id), grades: true) { self.answer(open, $0) } }
        return lesson == .geneExpression && !progress.showsFollowUp ? KeyAction.go("Try a follow-up", showFollowUp) : []
    }
}

private extension LessonStep { var replyID: String { "reply." + id } }

private struct StepView: View {
    let step: LessonStep
    let tutor: TutorModel
    @AccessibilityFocusState private var readsReply: Bool

    var body: some View {
        let chosen = tutor.progress.answers[step.id]
        VStack(alignment: .leading, spacing: 12) {
            if !step.scenario.isEmpty { Text(step.scenario).fixedSize(horizontal: false, vertical: true) }
            Text(step.prompt).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            ForEach(step.options, id: \.id) { option in
                let isChosen = chosen == option.id
                Button { tutor.answer(step, option.id); readsReply = true } label: {
                    Label(option.text, systemImage: isChosen ? "largecircle.fill.circle" : "circle")
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.quiet(selected: isChosen))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
            if let chosen {
                Reply(step.reply(to: chosen)).id(step.replyID).accessibilityFocused($readsReply)
            } else if tutor.progress.hinted.contains(step.id), !tutor.progress.showsConnection || step.id != GeneExpressionLesson.question.id {
                Reply(step.hint).id(step.replyID)
            }
        }
    }
}

/// Free questions to the tutor. The only part of the screen that needs a connection.
struct Conversation: View {
    let study: StudyModel
    let account: AppModel
    @Bindable var tutor: TutorChat
    @Environment(Navigation.self) private var navigation
    @Environment(Connectivity.self) private var network
    @State private var photo: PhotosPickerItem?
    @State private var photoFailed = false
    @State private var showsSharing = false
    @FocusState private var isTyping: Bool
    /// Otherwise the tutor's own name.
    var title: String?
    let connect: () -> Void
    /// Shown once there is something to clear.
    var clear: (() -> Void)?
    /// Brings the text field, and the reply above it, into view.
    let showComposer: () -> Void
    static let composerID = "composer"

    private var isConnected: Bool { account.connection == .signedIn(plan: true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title ?? "Ask \(study.preferences.tutorName)").font(.display(25)).accessibilityAddTraits(.isHeader)
                if account.mode == .mock {
                    Text("Demo replies").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5).background(Color.lilac, in: .capsule)
                }
            }
            ForEach(tutor.messages) { MessageRow(message: $0, tutorName: study.preferences.tutorName, isStreaming: tutor.isReplying && $0.id == tutor.messages.last?.id) }
            if let notice = tutor.notice { Label(notice, systemImage: "info.circle").foregroundStyle(Color.sideChain).accessibilityIdentifier("tutor-notice") }
            if tutor.messages.isEmpty, !tutor.starters.isEmpty { starters }
            composer.id(Self.composerID)
            // Another conversation's reply may still be coming in.
            if canReach, !tutor.isReplying, account.activity == .generation {
                Label("Another reply is still coming in. You can send this when it finishes.", systemImage: "hourglass").foregroundStyle(Color.quiet)
            }
            if tutor.isTooLong {
                Label("That’s \(tutor.draft.count.formatted()) characters. Shorten it to \(TutorChat.maximumDraft.formatted()) to send it.", systemImage: "exclamationmark.circle").foregroundStyle(Color.sideChain)
            }
            if network.isOffline {
                Label("You’re offline. Everything else here still works, and your draft is saved.", systemImage: "wifi.slash").foregroundStyle(Color.quiet).accessibilityIdentifier("offline")
            } else if isConnected {
                Text(account.mode == .mock
                    ? "Demo mode. Nothing leaves this iPad."
                    : tutor.disclosure)
                    .font(.footnote).foregroundStyle(Color.quiet)
                if let sharing = tutor.sharing {
                    Button(sharing.isOn ? "See exactly what’s sent" : "Let your tutor use your notes") { showsSharing = true }.buttonStyle(.quiet)
                }
            } else {
                Label("Connect ChatGPT to chat with your tutor. Everything else works without it, and your draft is saved.", systemImage: "bolt.horizontal.circle").foregroundStyle(Color.quiet)
                Button("Connect ChatGPT", action: connect).buttonStyle(.quiet)
            }
            if tutor.usesHistory { Button("See which topics \(study.preferences.tutorName) can use", systemImage: "point.3.connected.trianglepath.dotted") { navigation.openConnections() }.buttonStyle(.quiet) }
        }
        .card()
        .keys(keys, shown: tutor.isReplying)
        // Here and not in `Navigation`, since the chat can be in a sheet itself.
        .sheet(isPresented: $showsSharing) {
            if let sharing = tutor.sharing {
                TutorSharingSheet(gaps: sharing.gaps, isDemo: account.mode == .mock, chat: tutor).closesWithEscape().preferredColorScheme(.light).tint(.evergreen).staysOpenAtFirst()
            }
        }
        .onChange(of: tutor.messages.last?.text) { showComposer() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            if isTyping { showComposer() }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            // At once, so the same image can be chosen again.
            (photo, photoFailed) = (nil, false)
            Task {
                let isRead = await tutor.attach { (try? await item.loadTransferable(type: Data.self)).flatMap(Screenshot.prepared) }
                if !isRead { photoFailed = true }
            }
        }
    }

    /// One tap sends it. Without a connection it waits as the draft, so nothing tapped is lost.
    private var starters: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(tutor.starters, id: \.self) { starter in
                Button { tutor.draft = starter; if canPress { tutor.send() } } label: { Text(starter).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
                    .buttonStyle(.quiet).disabled(tutor.isReplying || !(tutor.draft.isEmpty || tutor.starters.contains(tutor.draft)))
            }
        }
    }

    private func sendOrStop() { if tutor.isReplying { tutor.cancel() } else { send() } }

    private func send() {
        isTyping = false
        tutor.send()
    }

    private var keys: [KeyAction] { tutor.chatKeys(canSend: { canSend }, send: send) }

    private var canReach: Bool { isConnected && !network.isOffline }
    private var canSend: Bool { canReach && tutor.canSend && account.activity == nil }
    private var canPress: Bool { tutor.isReplying || canSend }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let data = tutor.screenshot, let image = UIImage(data: data) {
                HStack {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 110).clipShape(.rect(cornerRadius: 10)).accessibilityLabel("Attached screenshot")
                    Button("Remove screenshot", systemImage: "xmark.circle.fill") { tutor.screenshot = nil }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
            if photoFailed { Text("That image could not be read. Try another one.").foregroundStyle(Color.sideChain) }
            // Send sits beside the text, so the keyboard never covers it.
            HStack(alignment: .bottom, spacing: 6) {
                TextField(tutor.placeholder, text: $tutor.draft, axis: .vertical)
                    .lineLimit(2...8).padding(14)
                    .focused($isTyping).leavesWithEscape().accessibilityIdentifier("tutor-draft")
                Button(action: sendOrStop) {
                    Image(systemName: tutor.isReplying ? "stop.fill" : "arrow.up").font(.body.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(Color.evergreen.opacity(canPress ? 1 : 0.4), in: .circle)
                }
                .buttonStyle(.plain).hoverEffect().disabled(!canPress)
                .accessibilityLabel(tutor.isReplying ? "Stop" : "Send").padding(8)
                // Stop takes the place of Send.
                .ignoresTapsAtFirst(tutor.isReplying)
            }
            .background(.white, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xC9D2C6)) }
            Flow {
                PhotosPicker(selection: $photo, matching: .images) { Label("Add screenshot", systemImage: "photo") }.disabled(tutor.isReplying)
                if let clear, !tutor.messages.isEmpty { Button("Clear chat", systemImage: "trash", action: clear).disabled(tutor.isReplying) }
            }
            .buttonStyle(.quiet)
        }
    }
}

private struct MessageRow: View {
    let message: ChatMessage
    let tutorName: String
    let isStreaming: Bool

    var body: some View {
        let isStudent = message.role == .student
        VStack(alignment: .leading, spacing: 5) {
            Text(isStudent ? "You" : tutorName).font(.caption.weight(.semibold)).foregroundStyle(Color.quiet)
            // Plain text only: replies are never treated as markup or links.
            Text(verbatim: message.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !isStudent, message.status == .incomplete, !isStreaming {
                Text("Incomplete answer").font(.caption).foregroundStyle(Color.sideChain)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(isStudent ? Color.canvas : Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

enum Screenshot {
    /// Shrinks the image and re-encodes it, which also drops location and other metadata.
    static func prepared(_ data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, 1600 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
