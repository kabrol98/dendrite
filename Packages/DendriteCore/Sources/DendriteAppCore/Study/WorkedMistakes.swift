import DendriteCore
import Foundation
import Observation

extension Preferences {
    static let defaultStudentName = "Pip"
    public static let suggestedStudentNames = [defaultStudentName, "Fern", "Basil", "Juniper"]
    /// The made-up student who makes the mistakes. They go by "they".
    public var studentName: String { chosenStudentName ?? Self.defaultStudentName }

    /// By the rules of the tutor's name.
    public mutating func renameStudent(_ text: String) {
        let clean = Self.cleanName(text)
        chosenStudentName = clean.isEmpty || clean == Self.defaultStudentName ? nil : clean
    }
}

extension WhatsNew {
    public static let workedMistakes = WhatsNew(id: "worked-mistakes", items: [
        TourFeature(id: "worked-mistakes", title: "Fix Pip’s mistake", text: "Find the step where a made-up student’s answer goes wrong, then try a question of your own. It’s on some topics in Tutor and some notes in your notebook.", icon: "wrench.and.screwdriver", place: .workedMistake),
    ])
}

extension StarterBank {
    /// Apart from the questions, so that a broken file costs only its own mistakes. The package's tests check the same files and fail instead.
    mutating func addShippedWorkedMistakes() {
        let files = Self.files("worked-mistakes")
        guard !files.isEmpty else { return }
        let ideas = StudyIdea.named(in: Self.files("ideas")), syllabus = syllabus
        func read(_ files: [Data]) -> [WorkedMistake]? { try? WorkedMistakes(syllabus: syllabus, ideas: ideas, files: files, checkingWording: false).all }
        worked = read(files) ?? files.flatMap { read([$0]) ?? [] }
    }

    private static func files(_ folder: String) -> [Data] { CurriculumResources.urls(in: folder).compactMap { try? Data(contentsOf: $0) } }
}

/// "Fix Pip's mistake": which ones can start, and her place in the ones she left. Her answer to the question is an ordinary one in the
/// bank. Nothing here sends anything.
@MainActor @Observable
public final class WorkedMistakeShelf {
    /// What is saved of an unfinished one. It is removed together with saving her answer to the question.
    public struct Place: Codable, Equatable {
        public enum Step: String, Codable { case find, compare, question }
        public let id: String
        /// When she saw the right version, and when she first saw the new question.
        public var compared, asked: StudyMoment?
        public var step = Step.find
        /// The step she tapped.
        public var picked: Int?
        /// Her explanation so far, so that leaving doesn't lose it. Not an answer: nothing grades, counts or sends it.
        public var words = ""
        /// The note she started from, if any.
        public var noteID: String?
    }

    /// All that is saved, as a list. An entry this version can't read stays in it as it is.
    private struct Saved {
        struct Unread { let id: String?, json: Data }
        /// The latest first.
        var places: [Place] = []
        var unread: [Unread] = []
        /// It isn't a list at all. It gets a place of its own before anything is saved over it, as with the notebook.
        var damaged: Data?

        init(_ data: Data?) {
            guard let data else { return }
            guard let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { damaged = data; return }
            for entry in list {
                guard let json = try? JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed) else { continue }
                if let place = try? JSONDecoder().decode(Place.self, from: json) { places.append(place) } else { unread.append(Unread(id: (entry as? [String: Any])?["id"] as? String, json: json)) }
            }
        }

        mutating func remove(_ isGone: (String) -> Bool) {
            places.removeAll { isGone($0.id) }
            unread.removeAll { $0.id.map(isGone) ?? false }
        }

        func data() throws -> Data? {
            let entries = try places.map { try JSONEncoder().encode($0) } + unread.map(\.json)
            return entries.isEmpty ? nil : Data("[".utf8) + entries.joined(separator: Data(",".utf8)) + Data("]".utf8)
        }
    }

    public static let key = "worked.open"
    static let maximumWords = 1_000
    private let study: StudyModel
    private let practice: PracticeModel
    private let generation: Int
    /// `nil` while nobody knows what is saved. Then nothing is saved over it.
    private var saved: Saved?
    /// On screen, also once it is over.
    public private(set) var exercise: WorkedMistakeExercise?

    public init(study: StudyModel, practice: PracticeModel) {
        (self.study, self.practice, generation) = (study, practice, study.generation)
        saved = read()
        tidy()
    }

    /// Nothing saved is an empty list. `nil` only if it couldn't be read.
    private func read() -> Saved? { do { return Saved(try study.store.setting(Self.key)) } catch { return nil } }
    private var places: [Place] { saved?.places ?? [] }

    fileprivate var now: StudyMoment { study.now() }
    public var name: String { study.preferences.studentName }
    public var title: String { "Fix \(name)’s mistake" }

    // MARK: Which ones

    private var all: [WorkedMistake] { study.starter?.worked ?? [] }
    /// None while her answers can't be read: one she has had could look new.
    private var fresh: [WorkedMistake] { practice.isUnreadable ? [] : practice.bank.fresh(all) }

    private func offer(_ isWanted: (WorkedMistake) -> Bool) -> WorkedMistake? {
        let fresh = fresh.filter(isWanted)
        return places.lazy.compactMap { place in fresh.first { $0.id == place.id } }.first ?? fresh.first
    }
    /// The one she left, or else the first she hasn't had. `nil` if there is none, and then no button shows.
    public func offer(on topicID: String) -> WorkedMistake? { offer { $0.topicID == topicID } }
    public func offer(onIdea ideaID: String) -> WorkedMistake? { offer { $0.ideaID == ideaID } }

    /// The one she left last, or else one on the first of these topics that has any, or else the first of all.
    public func offer(preferring topicIDs: [String]) -> WorkedMistake? {
        let fresh = fresh, ids = Set(fresh.map(\.id))
        if let left = places.first(where: { ids.contains($0.id) }) { return fresh.first { $0.id == left.id } }
        return topicIDs.lazy.compactMap { id in fresh.first { $0.topicID == id } }.first ?? fresh.first
    }

    public func topic(_ mistake: WorkedMistake) -> String { practice.name(of: mistake.topicID) }

    public func detail(_ mistake: WorkedMistake) -> String {
        places.contains { $0.id == mistake.id } ? "Continue where you left off" : "Find the step that goes wrong · about 3 min"
    }

    /// Whether she has read the right version of one on the same idea since the note was opened, or answered its question there. When the
    /// question comes back in a review, that isn't work on the note.
    func hasWorked(on entry: MixUpNotebook.Entry) -> Bool {
        guard let ideaID = entry.point.ideaID else { return false }
        let ids = Set(all.filter { $0.ideaID == ideaID }.map(\.id))
        guard !ids.isEmpty else { return false }
        func isSince(_ moment: StudyMoment) -> Bool { moment.millisecondsSince1970 >= entry.opened.millisecondsSince1970 }
        return places.contains { ids.contains($0.id) && $0.compared.map(isSince) == true }
            || practice.bank.record.uses.contains { ids.contains($0.questionID) && $0.optionID != nil && PracticeSession.isWorkedID($0.sessionID) && isSince($0.used) }
    }

    // MARK: Her place

    /// For its page. One that is over stays on screen when she returns to it.
    public func open(_ id: String, for noteID: String? = nil) {
        guard study.generation == generation, exercise?.mistake.id != id, !practice.isInTimedSection else {
            if exercise?.mistake.id == id { exercise?.start(from: noteID) }
            exercise?.run.showedAnswers()
            return
        }
        guard let mistake = fresh.first(where: { $0.id == id }) else { exercise = nil; return }
        if saved == nil { saved = read() }
        var place = places.first { $0.id == id } ?? Place(id: id)
        // From an update with fewer steps, or an edited backup.
        if let picked = place.picked, !mistake.steps.indices.contains(picked) { (place.picked, place.step) = (nil, .find) }
        if place.picked == nil { place.step = .find }
        exercise = WorkedMistakeExercise(mistake, place, run: QuestionRun(PracticeSession.newWorkedID("\(id).\(UUID().uuidString)"), [id], practice: practice), shelf: self)
        exercise?.start(from: noteID)
    }

    fileprivate func isSaved(_ id: String) -> Bool { places.contains { $0.id == id } }

    /// `false` if that failed. What she did is still kept for the next save, unless it `mustSave`.
    @discardableResult
    fileprivate func save(_ place: Place, mustSave: Bool = false) -> Bool {
        guard study.generation == generation else { return false }
        guard var new = saved ?? read() else { study.saveFailed = true; return false }
        new.places = [place] + new.places.filter { $0.id != place.id }
        clear(&new)
        do {
            try study.store.saveSettings(changes(to: new))
            new.damaged = nil
        } catch {
            study.saveFailed = true
            if mustSave { return false }
            saved = new
            return false
        }
        saved = new
        return true
    }

    private func changes(to new: Saved) throws -> [SettingChange] {
        guard let damaged = new.damaged else { return [(Self.key, try new.data())] }
        guard let free = try (1...9).map({ NotebookModel.keptKey($0, Self.key) }).first(where: { try study.store.setting($0) == nil }) else { throw CocoaError(.fileWriteUnknown) }
        return [(free, damaged), (Self.key, try new.data())]
    }

    /// Takes out those whose question she has answered, and those that no longer ship. One that can't be read may be from a newer version
    /// with more of them, so it goes only once it is answered.
    private func clear(_ saved: inout Saved) {
        guard !practice.isUnreadable, !all.isEmpty else { return }
        let fresh = Set(fresh.map(\.id)), done = Set(all.map(\.id)).subtracting(fresh)
        saved.places.removeAll { !fresh.contains($0.id) }
        saved.remove(done.contains)
    }

    /// An answer and what is saved here can part ways, as in a backup that was edited. Her words never outlast the answer.
    func tidy() {
        guard study.generation == generation, var new = saved ?? read() else { return }
        let count = new.places.count + new.unread.count
        clear(&new)
        saved = new
        guard new.places.count + new.unread.count != count else { return }
        // If that fails, the next launch tries again.
        try? study.store.saveSettings(changes(to: new))
    }

    /// What is saved once this one is answered. `nil` if that isn't known, and then her answer isn't saved either.
    fileprivate func removing(_ id: String) -> (settings: [SettingChange], then: () -> Void)? {
        guard study.generation == generation else { return nil }
        guard var new = saved ?? read() else { study.saveFailed = true; return nil }
        new.remove { $0 == id }
        guard let settings = try? changes(to: new) else { study.saveFailed = true; return nil }
        return (settings, { [weak self] in
            new.damaged = nil
            self?.saved = new
        })
    }
}

/// One of them, from the worked answer to her own.
@MainActor @Observable
public final class WorkedMistakeExercise {
    public let mistake: WorkedMistake
    public let run: QuestionRun
    public private(set) var place: WorkedMistakeShelf.Place
    /// She went on from the answered question.
    public private(set) var isOver = false
    private let shelf: WorkedMistakeShelf

    fileprivate init(_ mistake: WorkedMistake, _ place: WorkedMistakeShelf.Place, run: QuestionRun, shelf: WorkedMistakeShelf) {
        (self.mistake, self.place, self.run, self.shelf) = (mistake, place, run, shelf)
        // Her words go in the same step that saves the answer, so that neither a crash nor a full iPad leaves them behind.
        var then: (() -> Void)?
        run.saving = { [weak self] in
            guard let removal = shelf.removing(mistake.id) else { return nil }
            then = removal.then
            return (self?.place.asked ?? self?.place.compared, removal.settings)
        }
        run.onAnswer = { [weak self] in
            then?()
            self?.place.words = ""
        }
    }

    private func change(_ edit: (inout WorkedMistakeShelf.Place) -> Void) {
        var new = place
        edit(&new)
        guard new != place else { return }
        place = new
        shelf.save(new)
    }

    /// She can change her mind until she looks.
    public func pick(_ step: Int) { if place.step == .find, mistake.steps.indices.contains(step) { change { $0.picked = step } } }
    public func write(_ words: String) { if place.step == .find { change { $0.words = String(words.prefix(WorkedMistakeShelf.maximumWords)) } } }
    public var isPickRight: Bool { place.picked == mistake.wrongStep }

    public func compare() { if place.step == .find, place.picked != nil { change { ($0.step, $0.compared) = (.compare, shelf.now) } } }
    /// The question shows only once its time is saved. Otherwise a relaunch would save a later one, and the answer could count too early.
    public func askQuestion() {
        guard place.step == .compare else { return }
        var new = place
        (new.step, new.asked) = (.question, new.asked ?? shelf.now)
        if shelf.save(new, mustSave: true) { place = new }
    }

    public func finish() {
        guard run.answer != nil else { return }
        _ = run.next()
        isOver = true
    }
    /// "Looks wrong". The answer counts for nothing. There is no other question on this one.
    public func hide() {
        guard run.answer != nil, run.hide({ _ in [] }) else { return }
        isOver = true
    }
    public var isHidden: Bool { run.question == nil }

    // MARK: The note

    /// She came to it from a note. Once it is answered, the one it was for stays. Only looking at it saves nothing yet.
    fileprivate func start(from noteID: String?) {
        guard let noteID, run.answer == nil, !isHidden else { return }
        if shelf.isSaved(mistake.id) { change { $0.noteID = noteID } } else { place.noteID = noteID }
    }

    /// The note to show once it is over: the one she started from while it is still on this idea, whatever its state, or else one that the
    /// answer sorted out or left open, or any open one on the same idea.
    public func entry(in notebook: MixUpNotebook) -> MixUpNotebook.Entry? {
        func isTried(_ entry: MixUpNotebook.Entry) -> Bool { entry.tries.contains { $0.questionID == mistake.id } }
        func isAbout(_ entry: MixUpNotebook.Entry) -> Bool { entry.point.ideaID == mistake.ideaID }
        return place.noteID.flatMap { notebook.entry($0) }.flatMap { isAbout($0) ? $0 : nil } ?? notebook.entries.last(where: isTried) ?? notebook.entries.last { isAbout($0) && $0.state == .open }
    }
}
