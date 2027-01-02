import DendriteCore
import Foundation
import Observation

/// Whether the tutor may be told what the app remembers. She agrees once, for every chat and every gap session, and it holds until
/// she turns it off, disconnects or signs in again. Without it chats are told nothing of this, and gap sessions go on without the tutor.
@MainActor @Observable
public final class TutorSharing {
    public struct Answer: Codable, Equatable {
        /// What the screen listed. Raise it when something is added, and she is asked again.
        public var version = TutorSharing.version
        public var isOn: Bool
        /// The sign-in she answered on. It counts on no other, even if its end could not be saved.
        public var signIn: String?

        public init(version: Int = TutorSharing.version, isOn: Bool, signIn: String? = nil) {
            self.version = version
            self.isOn = isOn
            self.signIn = signIn
        }
    }

    public static let key = "tutor.sharing"
    public nonisolated static let version = 2
    private let study: StudyModel
    private let practice: PracticeModel
    private let service: any TutorService
    /// Owns this.
    public unowned let gaps: GapModel
    private let generation: Int
    private var answer: Answer?

    public init(study: StudyModel, practice: PracticeModel, service: any TutorService, gaps: GapModel) {
        (self.study, self.practice, self.service, self.gaps) = (study, practice, service, gaps)
        generation = study.generation
        answer = study.load(Self.key)
    }

    /// She said yes, maybe on another sign-in: which one it is isn't known until the account has been read.
    public var hasAgreed: Bool { study.generation == generation && answer?.isOn == true && answer?.version == Self.version }
    /// What counts for every request, right before it leaves.
    public var isOn: Bool { hasAgreed && answer?.signIn == service.signInID }
    /// The screen hasn't been answered on this sign-in, so it comes by itself once.
    public var isUnanswered: Bool { study.generation == generation && (answer?.version != Self.version || answer?.signIn != service.signInID) }

    /// False if it could not be saved, and then nothing changed.
    @discardableResult
    public func agree() -> Bool { study.generation == generation && save(Answer(isOn: true, signIn: service.signInID)) }
    /// "Not now", or closing the screen.
    public func decline() { if isUnanswered { _ = save(Answer(isOn: false, signIn: service.signInID)) } }
    /// Off at once, also if that can't be saved. Then she is told, since a relaunch would bring it back.
    public func turnOff() { end(Answer(isOn: false, signIn: service.signInID)) }
    /// The account is gone, or may change.
    public func end() { end(nil) }

    private func end(_ new: Answer?) {
        guard study.generation == generation else { return }
        answer = new
        study.save(Self.key, new)
    }

    private func save(_ new: Answer) -> Bool {
        guard study.save(Self.key, new) else { return false }
        answer = new
        return true
    }

    /// As it is at this moment, so that a note she changed, deleted or just sorted out is right in the very next request. `nil` if there is nothing.
    /// `topic` is the name of what she is working on.
    public func memory(on topic: String?) -> TutorMemory? {
        guard study.generation == generation else { return nil }
        let last = TutorOutlook.lastTopic(study, practice).map { (topic: practice.name(of: $0.id), at: $0.at) }
        let memory = TutorMemory(notebook: gaps.notebook.current, guesses: gaps.notebook.guesses.map { .init(mix_up: $0.sentence, topic: $0.about) }, labels: gaps.labels, last: last, on: topic, at: study.now(), name: practice.name)
        return memory.isEmpty ? nil : memory
    }
}

/// The words about everything the tutor gets. Change them together with `TutorMemory`, `GapPrompt` and the chats' `instructions`.
/// If something is added that goes only with her agreement, raise `TutorSharing.version`, so that she is asked again.
public enum TutorSharingWords {
    public static let title = "What your tutor gets"
    public static let intro = "Your tutor can help more if it knows where you are. If you agree, Dendrite sends this to ChatGPT, along with what you write."
    public static let memory = "Your open mix-ups and those sorted out lately, each with its topic and day, and up to three guesses you haven’t said yes to, marked as guesses. How your topics are going, by name, and what you last worked on. Notes you wrote or changed go in your own words, so anything you put in one is sent too."
    /// `notebook` is its name.
    public static func rows(_ notebook: String) -> [(title: String, detail: String)] { [
        ("From \(notebook)", memory),
        ("What you ask about", "The topic or lesson, or the question with your answer and its explanation. In the two lessons with a chat, also up to three notes on what you studied."),
        ("What you missed, when you work on a gap", "The questions and cards you missed on that topic, your answers, why you missed it on practice exams, and Dendrite’s own notes on it."),
        ("What you explain to your made-up student", "What you write there, which points you’ve covered, the topic’s name, and Dendrite’s own points and questions on it. Nothing from your notes or your progress."),
        ("Your conversation", "What you and your tutor write, screenshots you attach, and your tutor’s style."),
    ] }
    public static let never = "other notes the app makes, such as from a score report or a practice exam, exam scores and score reports, exam names, dates and notes, drawings, or your tutor’s name, unless you write them in a note or a message yourself. Checking a drawing asks you separately."
    public static let when = "It goes to OpenAI through your ChatGPT plan, and only when you use your tutor. You agree once. That holds until you turn it off in Profile, disconnect ChatGPT or sign in again. If you change or delete a note, the next message has it that way."
    public static let without = "Without this, you can still chat and explain topics to your made-up student, and your notes stay on this iPad. Working on a gap then goes on without your tutor."
}
