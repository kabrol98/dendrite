import DendriteCore
import SwiftUI

struct TodayView: View {
    let study: StudyModel
    let tutor: TutorModel
    let operons: TutorModel
    let drawing: DrawingModel
    let exams: ExamPlanModel
    let sessions: PracticeModel
    let facts: FactModel
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Page {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 16); logButton }
                VStack(alignment: .leading, spacing: 14) { title; logButton }
            }
            hero
            Columns { practice } trailing: { milestone }
            NextExamCard(plan: exams)
            ViewThatFits(in: .horizontal) {
                HStack { countdown; Spacer(); customize }
                VStack(alignment: .leading) { countdown; customize }
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(study.now().instant, format: .dateTime.weekday(.wide).month(.wide).day()).eyebrow()
            Text(greeting).font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: study.now().instant) {
        case 4..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }

    private var logButton: some View {
        Button("I just studied…", systemImage: "plus") { navigation.sheet = .log }.buttonStyle(.quiet)
    }

    private var stacksArt: Bool { width == .compact || type.isAccessibilitySize }

    private var hero: some View {
        Group {
            if stacksArt {
                heroText.padding(22)
            } else {
                // Text keeps clear of the art, which fills the rest of the card.
                ColumnLayout(ratio: 1.42, spacing: 0) {
                    heroText.padding(34)
                    HeroArt().clipped()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sage)
        .clipShape(.rect(cornerRadius: 24))
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bio / Biochem  ·  5 min").eyebrow()
            Text("What controls gene expression?").font(.display(38, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            Text(introduction).font(.body).fixedSize(horizontal: false, vertical: true)
            Button { navigation.open(.geneExpression) } label: {
                Label("\(tutor.progress.hasStarted ? "Resume" : "Start") lesson with \(study.preferences.tutorName)", systemImage: "arrow.right")
                    .labelStyle(TrailingIcon())
            }
            .buttonStyle(.primary).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Mentions earlier study only when it was logged.
    private var introduction: String {
        guard let prior = tutor.priorLessons else {
            return "Explore how cells control the amount of protein they make, even when they have the same DNA."
        }
        return "\(prior.when) you studied \(prior.titles.formatted(.list(type: .and))). Now explore how two cells with the same DNA make different proteins."
    }

    /// Not private, so a test can measure it.
    var practice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Quick practice").font(.display(25)).accessibilityAddTraits(.isHeader)
            if sessions.hasQuestions {
                row("Study session", sessions.summary + " · Works offline", "checklist", .sage) { navigation.openPractice() }
                Color.line.frame(height: 1)
            }
            let ready = study.readyCount(.structure)
            row("Amino acid recall", ready == 0 ? "Nothing due · Works offline" : "\(ready) ready · Works offline", "flask", .apricot) { navigation.practice(.structure) }
            Color.line.frame(height: 1)
            if facts.hasCards {
                row("Fact cards", [facts.summary + " · Works offline", facts.todayReason].compactMap { $0 }.joined(separator: "\n"), "rectangle.stack", .chosen) { navigation.practiceFacts() }
                Color.line.frame(height: 1)
            } else if facts.isUnreadable {
                Text(FactModel.unreadableNote).font(.subheadline).padding(.vertical, 10)
                Color.line.frame(height: 1)
            }
            let (solved, total) = (operons.solvedCount, operons.lesson.steps.count)
            row(operons.lesson.title, (solved == 0 ? "\(total) questions" : "\(solved) of \(total) done") + " · Works offline", "switch.2", .mint) { navigation.open(.operons) }
            Color.line.frame(height: 1)
            row("Draw a side chain", "\(drawing.status) · Apple Pencil or touch", "scribble.variable", .lilac) { navigation.practice(.drawing) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private func row(_ title: String, _ detail: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 15) {
                Image(systemName: icon).font(.title3).frame(width: 48, height: 48).background(color, in: .rect(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .multilineTextAlignment(.leading).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(.plain).hoverEffect()
    }

    private var milestone: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Milestone").font(.display(25)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("View progress", systemImage: "arrow.right") { navigation.destination = .progress }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).contentShape(.rect).buttonStyle(.plain).hoverEffect()
            }
            StructureMilestone(study: study)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private var countdown: some View {
        Button { navigation.sheet = .profile } label: { Label(examText, systemImage: "calendar").frame(minHeight: 44) }.buttonStyle(.plain).font(.callout.weight(.medium))
    }
    private var examText: String {
        switch study.daysToExam {
        case .some(1): "1 day to MCAT"
        case .some(0): "MCAT is today"
        case .some(let days) where days > 0: "\(days) days to MCAT"
        default: "Set your MCAT date"
        }
    }
    private var customize: some View {
        Button("Customize tutor") { navigation.sheet = .profile }.buttonStyle(.plain).font(.callout.weight(.medium)).frame(minHeight: 44)
    }
}

struct StructureMilestone: View {
    let study: StudyModel
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { ring; text.frame(minWidth: 130, alignment: .leading) }
            VStack(alignment: .leading, spacing: 14) { ring; text }
        }
    }
    private var ring: some View { MilestoneRing(milestone: study.milestone(.structure)) }
    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Amino acid structures").font(.body.weight(.semibold))
            Text("Type each name from its structure.").font(.subheadline).foregroundStyle(Color.quiet)
        }
    }
}

struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 10) { configuration.title; configuration.icon } }
}
