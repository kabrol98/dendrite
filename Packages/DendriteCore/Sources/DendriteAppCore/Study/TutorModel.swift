import DendriteCore
import Foundation
import Observation

/// One lesson and its conversation. Every change is saved, so a relaunch resumes in place.
@MainActor @Observable
public final class TutorModel: TutorChat {
    public nonisolated let lesson: Lesson
    public private(set) var progress: LessonProgress
    public var inkKey: String { "ink.lesson.\(progress.conversationID)" }

    public init(_ lesson: Lesson = .geneExpression, study: StudyModel, service: any TutorService, sharing: TutorSharing? = nil) {
        self.lesson = lesson
        let saved: LessonProgress? = study.load(lesson.rawValue)
        let progress = saved ?? LessonProgress()
        self.progress = progress
        super.init(conversationID: progress.conversationID, study: study, service: service, sharing: sharing)
        if saved == nil { study.save(lesson.rawValue, progress) }
    }

    // MARK: What the tutor may say about the past

    public var context: [ContextItem] { study.tutorContext }

    /// Lessons on earlier days that this one builds on, with when they were studied.
    public var priorLessons: (titles: [String], when: String, topicIDs: [String])? {
        let items = context.compactMap { item -> (String, Int)? in
            guard case .recentExposure(let days) = item.reason, item.topicID != StudyModel.lessonTopic else { return nil }
            return (item.topicID, days)
        }
        guard !items.isEmpty else { return nil }
        // Transcription before translation, the order they happen in.
        let order = study.curriculum.topics.map(\.id)
        let topicIDs = items.map(\.0).sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! }
        let days = Set(items.map(\.1))
        let when = days.count > 1 ? "Recently" : Self.phrase(days.first!)
        return (topicIDs.map(study.titleInSentence), when, topicIDs)
    }

    public static func phrase(_ daysAgo: Int) -> String {
        switch daysAgo {
        case 0: "Earlier today"
        case 1: "Yesterday"
        default: "\(daysAgo) days ago"
        }
    }

    public var contextNotes: [String] { study.tutorNotes }

    // MARK: Lesson

    private func change(_ edit: (inout LessonProgress) -> Void) {
        edit(&progress)
        study.save(lesson.rawValue, progress)
    }

    /// Steps answered correctly so far, counted from the first.
    public var solvedCount: Int { lesson.steps.prefix { progress.answers[$0.id] == $0.item.keyID }.count }

    /// Every question has an answer and its explanation, so nothing further opens on the page.
    public var isAtEnd: Bool { lesson.steps.allSatisfy { progress.answers[$0.id] != nil } }

    public func answer(_ step: LessonStep, _ option: String) {
        let previous = progress.answers[step.id]
        guard previous != step.item.keyID, previous != option else { return }
        // A wrong answer shows the explanation, so a second try is assisted.
        let assistance: Assistance = previous != nil ? .afterReveal : progress.hinted.contains(step.id) ? .hint : .none
        guard let attempt = try? step.item.grade(.answer(option, assistance: assistance)),
              study.record(attempt, topicID: StudyModel.lessonTopic, source: .tutor) else { return }
        change { $0.answers[step.id] = option }
    }

    public func showHint(_ step: LessonStep) { change { $0.hinted.insert(step.id) } }

    public func showConnection() {
        change {
            $0.showsConnection = true
            // The explanation gives away the first answer.
            if $0.answers[GeneExpressionLesson.question.id] == nil { $0.hinted.insert(GeneExpressionLesson.question.id) }
        }
    }

    public func showFollowUp() { change { $0.showsFollowUp = true } }

    /// Past answers stay in the history. Only this run of the lesson is cleared.
    public func startAgain() {
        do { try study.store.deleteMessages(in: progress.conversationID) } catch { study.saveFailed = true; return }
        study.save(inkKey, nil as Data?)
        progress = LessonProgress()
        startOver(as: progress.conversationID)
        study.save(lesson.rawValue, progress)
    }

    // MARK: Conversation

    public override var placeholder: String { "Ask about this lesson, or paste a question" }
    public override var disclosure: String {
        isSharing
            ? "Sending shares this conversation, up to three notes from your study history, \(sharedWithEveryMessage) with OpenAI. It uses your ChatGPT plan."
            : "Sending shares this conversation, your tutor’s name and style, any screenshot you attach and up to three notes from your study history with OpenAI. It uses your ChatGPT plan."
    }
    public override var usesHistory: Bool { true }

    public override var instructions: String {
        let notes = contextNotes, more = memory != nil
        return instructions(subject: lesson.subject, record: notes.isEmpty
            ? (more ? "What the app remembers below is your only record of what the student studied before. Do not claim or imply anything else." : "You have no record of what the student studied before. Do not claim or imply any.") + " Ask what they know or give a short primer."
            : "What the app has recorded about the student:\n" + notes.map { "- \($0)" }.joined(separator: "\n") + "\nThese\(more ? ", and what the app remembers below," : "") are the only claims you may make about their past. \"Studied\" means they covered it. It does not show they learned it, so say \"you studied\", never \"you know\".")
    }
}
