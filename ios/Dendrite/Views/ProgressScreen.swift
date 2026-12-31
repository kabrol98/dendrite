import DendriteCore
import SwiftUI

struct ProgressScreen: View {
    let study: StudyModel
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Page {
            Text("Progress").font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            Columns { lessons } trailing: { recall }
        }
    }

    private var lessons: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Study history").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Logged lessons show what you covered, not what you know. Remove any you didn’t cover.").foregroundStyle(Color.quiet)
            if study.lessons.isEmpty { Text("No lessons logged yet.").padding(.vertical, 8) }
            ForEach(study.lessons) { lesson in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: study.title(of: lesson.topicID)).font(.body.weight(.semibold))
                        Text(lesson.occurred.localDay.friendly).font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    Spacer()
                    Button("Remove") { study.removeLesson(lesson) }.buttonStyle(.quiet)
                        .accessibilityLabel("Remove \(study.title(of: lesson.topicID)), \(lesson.occurred.localDay.friendly)")
                }
            }
            Button("I just studied…", systemImage: "plus") { navigation.sheet = .log }.buttonStyle(.quiet).padding(.top, 6)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private var recall: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Recall milestone").font(.display(25)).accessibilityAddTraits(.isHeader)
            StructureMilestone(study: study)
            fact("Structures recalled on a later day", study.milestone(.structure).retained, 20)
            fact("Codes recalled, both directions", study.milestone(.code).known, study.milestone(.code).total)
            fact("Drawings you rated a match", study.drawingGrades.values.count { $0 == .matched }, 20)
            Text(source).font(.footnote).foregroundStyle(Color.quiet)
            Button("Practice") { navigation.practice(.structure) }.buttonStyle(.primary)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private func fact(_ title: String, _ count: Int, _ total: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text("\(count) of \(total)").font(.body.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var source: String {
        guard let practice = study.history.estimates[AminoAcidDeck.topicID] else { return "No amino acid practice yet." }
        return "Counts your latest unassisted typed answer for each card since \(practice.firstDay.friendly). Shown answers don’t count. Drawings are your own ratings."
    }
}
