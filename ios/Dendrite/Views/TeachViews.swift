import DendriteCore
import SwiftUI

/// "Teach Pip" among the ways to practice a topic. Nothing shows where it isn't offered.
struct TeachRow: View {
    let shelf: TeachShelf
    let topicID: String
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let topic = shelf.offer(on: topicID) {
            LinkRow(title: shelf.title, detail: shelf.detail(topic), icon: "person.wave.2", color: .lilac) { navigation.openTeach(topicID, shelf) }
        }
    }
}

/// She explains, Pip asks, and then how it went.
struct TeachPage: View {
    let shelf: TeachShelf
    let guided: GuidedLessonShelf
    let account: AppModel
    let topicID: String
    @Environment(Navigation.self) private var navigation
    @Environment(Connectivity.self) private var network
    @AccessibilityFocusState private var focus: Spot?
    @State private var confirmsLeaving = false
    private enum Spot { case question, trouble, result }

    private var exercise: TeachExercise? { shelf.exercise(topicID) }
    private var canReach: Bool { account.connection == .signedIn(plan: true) && !network.isOffline }
    private var moment: [String] { exercise.map { ["\($0.place.turns.count)", "\($0.isOver)"] } ?? [] }
    /// What a key acts on. A reply has to be read before a key goes on from it.
    private var shown: [String] { moment + ["\(exercise?.isWaiting == true)"] }

    var body: some View {
        ScrollViewReader { scroll in
            Page {
                PageTitle(title: shelf.title, detail: shelf.topic(topicID)).id("top")
                VStack(alignment: .leading, spacing: 18) {
                    if let exercise { if let result = exercise.result { end(result) } else { talk(exercise) } } else { none }
                }
                .fixedSize(horizontal: false, vertical: true).card().frame(maxWidth: 820).frame(maxWidth: .infinity)
                .ignoresTapsAtFirst(shown)
            }
            .environment(\.pageScroll, scroll)
            .onChange(of: moment) {
                let isOver = exercise?.isOver == true
                withAnimation { scroll.scrollTo(isOver ? "top" : "teach-now", anchor: .top) }
                // VoiceOver reads the new question from there.
                focus = isOver ? .result : .question
            }
            // Below a long answer the message and its buttons would be off the screen. VoiceOver reads it from there.
            .onChange(of: exercise?.isStuck == true) { _, isStuck in
                guard isStuck else { return }
                withAnimation { scroll.scrollTo("teach-stuck", anchor: .top) }
                focus = .trouble
            }
        }
        .onAppear { shelf.open(topicID) }
        .alert("Leave out what you haven’t sent?", isPresented: $confirmsLeaving) {
            Button("See the points", role: .destructive) { exercise?.finish(leavingOutDraft: true) }
            Button("Keep writing", role: .cancel) {}
        } message: { Text("It hasn’t been checked, and it’s deleted when you see the points.") }
        .keys(keys, shown: shown)
    }

    /// Only ways on that send nothing. Sending has its own key, in the field.
    private var keys: [KeyAction] {
        let back = KeyAction.escape("Back") { navigation.back() }
        guard let exercise, !exercise.isOver else { return KeyAction.go("Done") { navigation.back() } + [back] }
        if exercise.isWaiting { return [.escape("Cancel") { exercise.cancel() }] }
        return (exercise.place.question == nil && exercise.canFinish ? KeyAction.go("See how it went") { finish(exercise) } : []) + [back]
    }

    private func finish(_ exercise: TeachExercise) {
        if exercise.hasDraft { confirmsLeaving = true } else { exercise.finish() }
    }

    @ViewBuilder private var none: some View {
        if shelf.isUnreadable {
            Text("Your place can’t be read right now").font(.display(28)).accessibilityAddTraits(.isHeader)
            Text("Nothing you wrote before was changed.")
            Button("Try again") { shelf.open(topicID) }.buttonStyle(.primary)
            Button("Done") { navigation.back() }.buttonStyle(.quiet)
        } else { nothing }
    }

    @ViewBuilder private var nothing: some View {
        Text("Nothing to explain here right now").font(.display(28)).accessibilityAddTraits(.isHeader)
        Button("Done") { navigation.back() }.buttonStyle(.primary)
    }

    // MARK: Explaining

    @ViewBuilder private func talk(_ exercise: TeachExercise) -> some View {
        let place = exercise.place
        if place.turns.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if account.mode == .mock { Text("Demo replies").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5).background(Color.lilac, in: .capsule) }
                Text("\(shelf.name) is a made-up student who wants to understand this. Explain it in your own words. \(TeachWords.kept)")
            }
        }
        ForEach(Array(place.turns.enumerated()), id: \.offset) { _, turn in
            TutorSays(title: shelf.name, paragraphs: exercise.says(turn.lead, turn.asked))
            YouSaid(turn.said)
        }
        VStack(alignment: .leading, spacing: 18) {
            TutorSays(title: shelf.name, paragraphs: exercise.saysNow).accessibilityFocused($focus, equals: .question).accessibilityIdentifier("teach-question")
            if let pending = place.pending { YouSaid(pending) }
            if exercise.isWaiting {
                TutorSays(title: shelf.name, paragraphs: ["Thinking…"])
                Button("Cancel") { exercise.cancel() }.buttonStyle(.quiet)
            } else if exercise.isStuck {
                help(canReach ? exercise.troubleText : unreachable) {
                    if canReach { Button("Try again") { exercise.tryAgain() } }
                    connect
                    if exercise.canGoOn { Button("Next question") { exercise.goOn() } }
                    Button("Edit what you wrote") { exercise.cancel() }
                    Button("See the points") { finish(exercise) }
                } note: { if canReach { disclosure } }
                .id("teach-stuck")
            } else if place.question == nil {
                Button("See how it went") { finish(exercise) }.buttonStyle(.primary)
            } else {
                answer(exercise)
            }
        }
        .id("teach-now")
    }

    @ViewBuilder private func answer(_ exercise: TeachExercise) -> some View {
        if !canReach { help(unreachable) { connect } note: {} }
        VStack(alignment: .leading, spacing: 10) {
            GapField(placeholder: "Explain it to \(shelf.name)", text: Binding { exercise.draft } set: { exercise.draft = $0 }, canSend: canReach && exercise.canSend, id: "teach-draft") { exercise.send() }
            Text("Type, or tap the microphone on the keyboard. “I don’t know” is fine too.").font(.footnote).foregroundStyle(Color.quiet)
            disclosure
        }
        Button(exercise.hasExplained ? "Stop and see the points" : "Just see the points") { finish(exercise) }.buttonStyle(.quiet)
    }

    /// Beside everything that sends.
    private var disclosure: some View {
        Text(account.mode == .mock ? "Demo mode. Nothing leaves this iPad." : TeachWords.disclosure).font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("teach-disclosure")
    }

    private var unreachable: String {
        if network.isOffline { return "You’re offline, so \(shelf.name) can’t answer. What you wrote is saved." }
        return "\(account.connection == .signedIn(plan: false) ? "ChatGPT is connected, but without plan use" : "ChatGPT isn’t connected"), so \(shelf.name) can’t answer. What you wrote is saved."
    }

    @ViewBuilder private var connect: some View {
        if !canReach, !network.isOffline { Button(account.connection == .signedIn(plan: false) ? "Allow plan use" : "Connect ChatGPT") { navigation.sheet = .profile } }
    }

    private func help(_ text: String, @ViewBuilder _ buttons: () -> some View, @ViewBuilder note: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).fixedSize(horizontal: false, vertical: true).accessibilityFocused($focus, equals: .trouble).accessibilityIdentifier("teach-trouble")
            Flow { buttons() }.buttonStyle(.quiet)
            note()
        }
        .padding(17).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xF8EFE3), in: .rect(cornerRadius: 16))
    }

    // MARK: How it went

    /// Every part ends on the right version.
    @ViewBuilder private func end(_ result: TeachExercise.Result) -> some View {
        let isAll = result.rows(.missed).isEmpty
        VStack(alignment: .leading, spacing: 8) {
            Text(!result.hasExplained ? "Here are the points" : isAll ? "You covered every point" : "Here’s how it went").font(.display(34, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader).accessibilityFocused($focus, equals: .result).accessibilityIdentifier("teach-result")
            Text(result.hasExplained ? "Thanks for explaining this to \(shelf.name). \(TeachWords.deleted)" : "Read them, then try explaining them another time. Nothing here changed your progress.")
            if result.hasUnchecked { Text("Some of what you wrote wasn’t checked, so you may have covered more than this says.") }
        }
        ForEach(Array(result.others.enumerated()), id: \.offset) { _, words in
            VStack(alignment: .leading, spacing: 8) {
                Text("You said: “\(words)”").font(.body.weight(.semibold))
                Text("That may not be right, and it isn’t one of the points here. Check it in the lesson.")
                lessonLink("Open the lesson")
            }
        }
        ForEach(TeachExercise.Result.Standing.allCases, id: \.self) { standing in
            let rows = result.rows(standing)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text(result.hasExplained ? title(standing) : "The points").font(.display(25)).accessibilityAddTraits(.isHeader)
                    ForEach(rows) { row in point(row) }
                }
            }
        }
        Button("Done") { navigation.back() }.buttonStyle(.primary)
    }

    private func title(_ standing: TeachExercise.Result.Standing) -> String {
        switch standing {
        case .alone: "You covered"
        case .asked: "You covered after \(shelf.name) asked"
        case .missed: "Not covered yet"
        }
    }

    private func point(_ row: TeachExercise.Result.Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                if let words = row.words { Text(verbatim: "You said: “\(words)”").foregroundStyle(Color.quiet) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.standing == .missed && row.words != nil ? "The right version" : "The point").eyebrow()
                    StudyText(row.point.text).font(.body.weight(.semibold))
                }
            }
            .accessibilityElement(children: .combine)
            lessonLink("In the lesson: \(row.point.step)")
        }
        .padding(17).frame(maxWidth: .infinity, alignment: .leading)
        .background(row.standing == .missed ? Color(hex: 0xF8EFE3) : Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
    }

    @ViewBuilder private func lessonLink(_ title: String) -> some View {
        if let lesson = guided.lesson(on: topicID) {
            Button { navigation.open(lesson) } label: { Label(title, systemImage: "book").multilineTextAlignment(.leading) }.buttonStyle(.quiet)
        }
    }
}
