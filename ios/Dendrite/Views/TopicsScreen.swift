import DendriteCore
import SwiftUI

/// How topics connect, as sentences the student can correct.
struct TopicsScreen: View {
    private enum Editing: Identifiable {
        case rename(Topic), connect(String?), change(TopicEdge)
        var id: String {
            switch self {
            case .rename(let topic): "rename " + topic.id
            case .connect(let topicID): "connect " + (topicID ?? "")
            case .change(let edge): "change \(edge)"
            }
        }
    }

    let study: StudyModel
    @Environment(Navigation.self) private var navigation
    @State private var map: TopicMap
    @State private var editing: Editing?

    init(study: StudyModel) {
        self.study = study
        _map = State(initialValue: TopicMap(study: study))
    }

    var body: some View {
        Page {
            Button("Progress", systemImage: "chevron.left") { navigation.destination = .progress }.buttonStyle(.quiet)
                .accessibilityLabel("Back to Progress")
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 16); addButton }
                VStack(alignment: .leading, spacing: 14) { title; addButton }
            }
            Columns(ratio: 1.2) { connections } trailing: { topics }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let summary = map.undoSummary { undoBar(summary) } }
        .onChange(of: map.undoSummary) { _, summary in
            if let summary { AccessibilityNotification.Announcement(summary + " Undo is at the bottom of the screen.").post() }
        }
        .sheet(item: $editing) { editing in
            Group {
                switch editing {
                case .rename(let topic): RenameSheet(study: study, map: map, topic: topic)
                case .connect(let topicID): ConnectionSheet(study: study, map: map, to: topicID)
                case .change(let edge): ConnectionSheet(study: study, map: map, old: edge)
                }
            }
            .preferredColorScheme(.light).tint(.evergreen)
        }
    }

    private var title: some View { Text("Topic connections").font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader) }
    private var addButton: some View { Button("Add connection", systemImage: "plus") { editing = .connect(nil) }.buttonStyle(.quiet) }

    // MARK: Connections

    private var connections: some View {
        VStack(alignment: .leading, spacing: 18) {
            let used = study.curriculum.edges.filter(study.tutorCanUse), others = study.curriculum.edges.filter { !study.tutorCanUse($0) }
            let (tutor, lesson, notes) = (study.preferences.tutorName, study.title(of: StudyModel.lessonTopic), study.tutorNotes)
            Text("\(tutor) can use these").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Your lessons are about \(lesson), so \(tutor) looks at the topics connected from it. \(tutor) sees what you studied and answered there, not how you worded the connection.")
                .foregroundStyle(Color.quiet)
            if used.isEmpty { Text("None yet. Add one that starts with \(lesson).") }
            ForEach(used, id: \.self, content: row)
            VStack(alignment: .leading, spacing: 6) {
                Text(notes.isEmpty ? "Nothing recent to share if you ask a question now." : "If you ask a question now, \(tutor) sees:").font(.subheadline.weight(.semibold))
                ForEach(Array(notes.enumerated()), id: \.offset) { Text(verbatim: "• " + $1).font(.subheadline) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
            if !others.isEmpty {
                Text("Other connections").font(.display(25)).accessibilityAddTraits(.isHeader).padding(.top, 10)
                Text("These are for you. \(tutor) doesn’t use them.").foregroundStyle(Color.quiet)
                ForEach(others, id: \.self, content: row)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private func row(_ edge: TopicEdge) -> some View {
        let sentence = study.sentence(edge)
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: sentence).font(.body.weight(.semibold))
                ForEach([edge.from, edge.to], id: \.self) { id in
                    Text(verbatim: "\(study.title(of: id)): \(study.record(of: id))").font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            options("Options for \(sentence)") {
                Button("Change", systemImage: "pencil") { editing = .change(edge) }
                // A failed save shows the app's own alert.
                Button("Remove", systemImage: "trash", role: .destructive) { try? map.remove(edge) }
            }
        }
    }

    private func options(_ label: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        Menu(content: buttons) {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).padding(.horizontal, 10).frame(minWidth: 46, minHeight: 46)
                .background(Color.paper, in: .capsule).overlay { Capsule().strokeBorder(Color.line) }.contentShape(.capsule)
                .accessibilityLabel(label)
        }
        .buttonStyle(.plain).hoverEffect()
    }

    // MARK: Topics

    private var topics: some View {
        VStack(alignment: .leading, spacing: 18) {
            let loose = study.unconnectedTopics, looseIDs = Set(loose.map(\.id))
            Text("Your topics").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Dates show what you covered, not what you know.").foregroundStyle(Color.quiet)
            ForEach(loose + study.curriculum.topics.filter { !looseIDs.contains($0.id) }, id: \.id) { topic in
                let name = study.title(of: topic.id), isLoose = looseIDs.contains(topic.id)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: name).font(.body.weight(.semibold))
                            Text(verbatim: study.record(of: topic.id).capitalizedFirst + (isLoose ? " · Not connected" : "")).font(.subheadline).foregroundStyle(Color.quiet)
                            if topic.aliases.count > 1 {
                                Text(verbatim: "Also called \(topic.aliases.dropFirst().formatted(.list(type: .or)))").font(.footnote).foregroundStyle(Color.quiet)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 8)
                        options("Options for \(name)") {
                            Button("Rename", systemImage: "pencil") { editing = .rename(topic) }
                            Button("Connect", systemImage: "plus") { editing = .connect(topic.id) }
                        }
                    }
                    if isLoose { Button("Connect") { editing = .connect(topic.id) }.buttonStyle(.quiet).accessibilityLabel("Connect \(name)") }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private func undoBar(_ summary: String) -> some View {
        HStack(spacing: 14) {
            Text(verbatim: summary).frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo") { try? map.undo() }.buttonStyle(.quiet)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Color.sage)
        .overlay(alignment: .top) { Color.line.frame(height: 1) }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

private struct RenameSheet: View {
    let study: StudyModel
    let map: TopicMap
    let topic: Topic
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var problem: TopicMap.Problem?

    init(study: StudyModel, map: TopicMap, topic: Topic) {
        (self.study, self.map, self.topic) = (study, map, topic)
        _name = State(initialValue: study.title(of: topic.id))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Topic name", text: $name).submitLabel(.done).onSubmit(save).accessibilityIdentifier("topic-name")
                        .onChange(of: name) { _, text in
                            problem = nil
                            if text.count > LogLessonSheet.maximumTitle { name = String(text.prefix(LogLessonSheet.maximumTitle)) }
                        }
                    if let problem { ProblemLabel(problem: problem) }
                } footer: { Text("Its history and connections stay with it. If you log “\(study.title(of: topic.id))” again, it still counts as this topic.") }
            }
            .navigationTitle("Rename topic").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
    }

    private func save() {
        problem = ProblemLabel.problem(study) { () throws(TopicMap.Problem) in try map.rename(topic.id, to: name) }
        if problem == nil { dismiss() }
    }
}

private struct ConnectionSheet: View {
    let study: StudyModel
    let map: TopicMap
    let old: TopicEdge?
    @Environment(\.dismiss) private var dismiss
    @State private var from: String?
    @State private var predicate: String
    @State private var to: String?
    @State private var problem: TopicMap.Problem?

    /// `to` is filled in when starting from a topic, because connections that start with the lesson's topic are the useful ones.
    init(study: StudyModel, map: TopicMap, old: TopicEdge? = nil, to: String? = nil) {
        (self.study, self.map, self.old) = (study, map, old)
        _from = State(initialValue: old?.from)
        _predicate = State(initialValue: old?.predicate ?? "can_relate_to")
        _to = State(initialValue: old?.to ?? to)
    }

    private var edge: TopicEdge? {
        guard let from, let to else { return nil }
        return TopicEdge(from: from, predicate: predicate, to: to)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    topicPicker("First topic", $from, except: to)
                    Picker("Connection", selection: $predicate) {
                        ForEach(map.predicates, id: \.self) { Text(verbatim: StudyModel.words($0)).tag($0) }
                    }
                    topicPicker("Second topic", $to, except: from)
                    Button("Swap topics", systemImage: "arrow.up.arrow.down") { (from, to) = (to, from) }.disabled(from == nil && to == nil)
                    if let problem { ProblemLabel(problem: problem) }
                }
                Section("Reads as") {
                    if let edge { Text(verbatim: study.sentence(edge) + ".").font(.display(22, relativeTo: .title3)) } else { Text("Choose two topics.").foregroundStyle(Color.quiet) }
                    Text(tutorUse).font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
            .onChange(of: edge) { problem = nil }
            .navigationTitle(old == nil ? "Add connection" : "Change connection").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(edge == nil) }
            }
        }
    }

    private var tutorUse: String {
        let (tutor, lesson) = (study.preferences.tutorName, study.title(of: StudyModel.lessonTopic))
        if let edge, study.tutorCanUse(edge) { return "\(tutor) can use this when you’ve studied \(study.titleInSentence(edge.to)) recently." }
        return "\(tutor) only uses connections that start with \(lesson)."
    }

    private func topicPicker(_ title: String, _ selection: Binding<String?>, except other: String?) -> some View {
        Picker(title, selection: selection) {
            if selection.wrappedValue == nil { Text("Choose").tag(String?.none) }
            ForEach(study.curriculum.topics.filter { $0.id != other }, id: \.id) { Text(verbatim: study.title(of: $0.id)).tag(Optional($0.id)) }
        }
    }

    private func save() {
        guard let edge else { return }
        problem = ProblemLabel.problem(study) { () throws(TopicMap.Problem) in try map.connect(edge, replacing: old) }
        if problem == nil { dismiss() }
    }
}

private struct ProblemLabel: View {
    let problem: TopicMap.Problem
    var body: some View { Label(problem.message, systemImage: "exclamationmark.circle").foregroundStyle(Color.sideChain) }

    /// Runs one correction and announces why it was refused.
    static func problem(_ study: StudyModel, _ change: () throws(TopicMap.Problem) -> Void) -> TopicMap.Problem? {
        do { try change(); return nil } catch {
            // The sheet shows this itself; the app's alert would wait behind it.
            study.saveFailed = false
            AccessibilityNotification.Announcement(error.message).post()
            return error
        }
    }
}
