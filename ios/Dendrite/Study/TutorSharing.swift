import DendriteCore
import Foundation
import Observation

/// Whether the tutor may be told what the app remembers. She agrees once, for every chat and every gap session, and it holds until
/// she turns it off, disconnects or signs in again. Without it chats are told nothing of this, and gap sessions go on without the tutor.
@MainActor @Observable
final class TutorSharing {
    struct Answer: Codable, Equatable {
        /// What the screen listed. Raise it when something is added, and she is asked again.
        var version = TutorSharing.version
        var isOn: Bool
        /// The sign-in she answered on. It counts on no other, even if its end could not be saved.
        var signIn: String?
    }

    static let key = "tutor.sharing"
    nonisolated static let version = 2
    private let study: StudyModel
    private let practice: PracticeModel
    private let service: any TutorService
    /// Owns this.
    unowned let gaps: GapModel
    private let generation: Int
    private var answer: Answer?

    init(study: StudyModel, practice: PracticeModel, service: any TutorService, gaps: GapModel) {
        (self.study, self.practice, self.service, self.gaps) = (study, practice, service, gaps)
        generation = study.generation
        answer = study.load(Self.key)
    }

    /// She said yes, maybe on another sign-in: which one it is isn't known until the account has been read.
    var hasAgreed: Bool { study.generation == generation && answer?.isOn == true && answer?.version == Self.version }
    /// What counts for every request, right before it leaves.
    var isOn: Bool { hasAgreed && answer?.signIn == service.signInID }
    /// The screen hasn't been answered on this sign-in, so it comes by itself once.
    var isUnanswered: Bool { study.generation == generation && (answer?.version != Self.version || answer?.signIn != service.signInID) }

    /// False if it could not be saved, and then nothing changed.
    @discardableResult
    func agree() -> Bool { study.generation == generation && save(Answer(isOn: true, signIn: service.signInID)) }
    /// "Not now", or closing the screen.
    func decline() { if isUnanswered { _ = save(Answer(isOn: false, signIn: service.signInID)) } }
    /// Off at once, also if that can't be saved. Then she is told, since a relaunch would bring it back.
    func turnOff() { end(Answer(isOn: false, signIn: service.signInID)) }
    /// The account is gone, or may change.
    func end() { end(nil) }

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
    func memory(on topic: String?) -> TutorMemory? {
        guard study.generation == generation else { return nil }
        let last = TutorOutlook.lastTopic(study, practice).map { (topic: practice.name(of: $0.id), at: $0.at) }
        let memory = TutorMemory(notebook: gaps.notebook.current, guesses: gaps.notebook.guesses.map { .init(mix_up: $0.sentence, topic: $0.about) }, labels: gaps.labels, last: last, on: topic, at: study.now(), name: practice.name)
        return memory.isEmpty ? nil : memory
    }
}
