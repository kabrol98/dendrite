import DendriteCore
import Foundation
import Observation

extension Preferences {
    static let defaultStudentName = "Pip"
    static let suggestedStudentNames = [defaultStudentName, "Fern", "Basil", "Juniper"]
    /// The made-up student who makes the mistakes. They go by "they".
    var studentName: String { chosenStudentName ?? Self.defaultStudentName }

    /// By the rules of the tutor's name.
    mutating func renameStudent(_ text: String) {
        let clean = Self.cleanName(text)
        chosenStudentName = clean.isEmpty || clean == Self.defaultStudentName ? nil : clean
    }
}

extension WhatsNew {
    static let workedMistakes = WhatsNew(id: "worked-mistakes", items: [
        TourFeature(id: "worked-mistakes", title: "Fix Pip’s mistake", text: "Pip is a made-up student. Find the step where their answer goes wrong, then try a question of your own. Look for it on some topics in Tutor and on some notes in your notebook. You can rename Pip in Profile.", icon: "wrench.and.screwdriver", place: .tab(.tutor)),
    ])
}

extension StarterBank {
    /// Apart from the questions, so that a broken file costs only its own mistakes. The package's tests check the same files and fail instead.
    mutating func addShippedWorkedMistakes() {
        let files = Self.files("worked-mistakes")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            worked = (try? Self.demoMistakes(StudyIdea.named(in: Self.files("ideas")).filter { $0.topicID == "enzymes" })) ?? []
            return
        }
        #endif
        guard !files.isEmpty else { return }
        let ideas = StudyIdea.named(in: Self.files("ideas")), syllabus = syllabus
        func read(_ files: [Data]) -> [WorkedMistake]? { try? WorkedMistakes(syllabus: syllabus, ideas: ideas, files: files, checkingWording: false).all }
        worked = read(files) ?? files.flatMap { read([$0]) ?? [] }
    }

    private static func files(_ folder: String) -> [Data] {
        (Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: folder) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { try? Data(contentsOf: $0) }
    }

    #if DEBUG
    /// Two sums that nobody could mistake for study material, on the first two ideas, for `-demo` launches and tests. Left out of Release builds.
    static func demoMistakes(_ ideas: [StudyIdea]) throws -> [WorkedMistake] {
        let sums: [[String: Any]] = [
            ["name": "add_first", "problem": "Demo: what is 2 + 3 × 4?", "wrong_step": 2,
             "steps": ["The sum has a plus and a times.", "Going from the left, 2 + 3 = 5.", "Then 5 × 4 = 20."],
             "why": "Multiplying comes before adding, so 3 × 4 has to be worked out first.", "fixed_steps": ["The sum has a plus and a times.", "Multiply first: 3 × 4 = 12.", "Then 2 + 12 = 14."],
             "question": ["prompt": "Demo: what is 1 + 5 × 2?", "options": ["12", "11", "10", "8"], "key": 1, "explanation": "5 × 2 = 10, and 1 + 10 = 11. This is a made-up question for testing the app."]],
            ["name": "carry", "problem": "Demo: what is 17 + 25?", "wrong_step": 3,
             "steps": ["Add the ones: 7 + 5 = 12.", "Write 2 and carry 1.", "Add the tens: 1 + 2 = 3.", "So the answer is 32."],
             "why": "The 1 that was carried is a ten too, so the tens are 1 + 2 + 1.", "fixed_steps": ["Add the ones: 7 + 5 = 12.", "Write 2 and carry 1.", "Add the tens: 1 + 2 + 1 = 4.", "So the answer is 42."],
             "question": ["prompt": "Demo: what is 38 + 14?", "options": ["42", "412", "52", "54"], "key": 2, "explanation": "8 + 4 = 12, and 3 + 1 + 1 = 5 tens. This is a made-up question for testing the app."]],
        ]
        let files = try zip(sums, ideas).map { sum, idea in
            var record = sum.filter { $0.key != "name" }
            (record["id"], record["topic"], record["idea"]) = ("wm.\(idea.topicID).\(sum["name"] as? String ?? "")", idea.topicID, idea.id)
            record["sources"] = [["url": "https://openstax.org/books/made-up/pages/1-sums", "claim": "Made up."]]
            return try JSONSerialization.data(withJSONObject: [record])
        }
        return try WorkedMistakes(syllabus: .bundled(), ideas: ideas, files: files).all
    }
    #endif
}

/// "Fix Pip's mistake": which ones can start, and her place in the ones she left. Her answer to the question is an ordinary one in the
/// bank. Nothing here sends anything.
@MainActor @Observable
final class WorkedMistakeShelf {
    /// What is saved of an unfinished one. It is removed when she answers the question.
    struct Place: Codable, Equatable {
        enum Step: String, Codable { case find, compare, question }
        let id: String
        /// When she saw the right version.
        var compared: StudyMoment?
        var step = Step.find
        /// The step she tapped.
        var picked: Int?
        /// Her explanation so far, so that leaving doesn't lose it. Not an answer: nothing grades, counts or sends it.
        var words = ""
    }

    static let key = "worked.open"
    static let maximumWords = 1_000
    /// Starts the ID of the session its answer is stored under, so never change it.
    private static let sessionPrefix = "worked."
    private let study: StudyModel
    private let practice: PracticeModel
    private let generation: Int
    /// The latest first. One whose question she has answered since, or that no longer ships, stays out of sight and goes with the next change.
    private var places: [Place]
    /// On screen, also once it is over.
    private(set) var exercise: WorkedMistakeExercise?

    init(study: StudyModel, practice: PracticeModel) {
        (self.study, self.practice, generation) = (study, practice, study.generation)
        places = study.load(Self.key) ?? []
    }

    fileprivate var now: StudyMoment { study.now() }
    var name: String { study.preferences.studentName }
    var title: String { "Fix \(name)’s mistake" }

    // MARK: Which ones

    private var all: [WorkedMistake] { study.starter?.worked ?? [] }
    /// None while her answers can't be read: one she has had could look new.
    private var fresh: [WorkedMistake] { practice.isUnreadable ? [] : practice.bank.fresh(all) }

    private func offer(_ isWanted: (WorkedMistake) -> Bool) -> WorkedMistake? {
        let fresh = fresh.filter(isWanted)
        return places.lazy.compactMap { place in fresh.first { $0.id == place.id } }.first ?? fresh.first
    }
    /// The one she left, or else the first she hasn't had. `nil` if there is none, and then no button shows.
    func offer(on topicID: String) -> WorkedMistake? { offer { $0.topicID == topicID } }
    func offer(onIdea ideaID: String) -> WorkedMistake? { offer { $0.ideaID == ideaID } }

    func detail(_ mistake: WorkedMistake) -> String {
        places.contains { $0.id == mistake.id } ? "Continue where you left off" : "Find the step that goes wrong · about 3 min"
    }

    /// Whether she has read the right version of one on the same idea since the note was opened, or answered its question.
    func hasWorked(on entry: MixUpNotebook.Entry) -> Bool {
        guard let ideaID = entry.point.ideaID else { return false }
        let ids = Set(all.filter { $0.ideaID == ideaID }.map(\.id))
        guard !ids.isEmpty else { return false }
        func isSince(_ moment: StudyMoment) -> Bool { moment.millisecondsSince1970 >= entry.opened.millisecondsSince1970 }
        return places.contains { ids.contains($0.id) && $0.compared.map(isSince) == true } || practice.bank.record.uses.contains { ids.contains($0.questionID) && isSince($0.used) }
    }

    // MARK: Her place

    /// For its page. One that is over stays on screen when she returns to it.
    func open(_ id: String) {
        guard study.generation == generation, exercise?.mistake.id != id, !practice.isInTimedSection else { exercise?.run.showedAnswers(); return }
        guard let mistake = fresh.first(where: { $0.id == id }) else { exercise = nil; return }
        var place = places.first { $0.id == id } ?? Place(id: id)
        // From an update with fewer steps, or an edited backup.
        if let picked = place.picked, !mistake.steps.indices.contains(picked) { (place.picked, place.step) = (nil, .find) }
        if place.picked == nil { place.step = .find }
        exercise = WorkedMistakeExercise(mistake, place, run: QuestionRun("\(Self.sessionPrefix)\(id).\(UUID().uuidString)", [id], practice: practice), shelf: self)
    }

    fileprivate func save(_ place: Place) { save([place] + places.filter { $0.id != place.id }) }
    fileprivate func remove(_ id: String) { if places.contains(where: { $0.id == id }) { save(places.filter { $0.id != id }) } }

    private func save(_ new: [Place]) {
        guard study.generation == generation else { return }
        let fresh = Set(fresh.map(\.id))
        places = practice.isUnreadable ? new : new.filter { fresh.contains($0.id) }
        study.save(Self.key, places.isEmpty ? nil : places)
    }
}

/// One of them, from the worked answer to her own.
@MainActor @Observable
final class WorkedMistakeExercise {
    let mistake: WorkedMistake
    let run: QuestionRun
    private(set) var place: WorkedMistakeShelf.Place
    /// She went on from the answered question.
    private(set) var isOver = false
    private let shelf: WorkedMistakeShelf

    fileprivate init(_ mistake: WorkedMistake, _ place: WorkedMistakeShelf.Place, run: QuestionRun, shelf: WorkedMistakeShelf) {
        (self.mistake, self.place, self.run, self.shelf) = (mistake, place, run, shelf)
    }

    private func change(_ edit: (inout WorkedMistakeShelf.Place) -> Void) {
        var new = place
        edit(&new)
        guard new != place else { return }
        place = new
        shelf.save(new)
    }

    /// She can change her mind until she looks.
    func pick(_ step: Int) { if place.step == .find, mistake.steps.indices.contains(step) { change { $0.picked = step } } }
    func write(_ words: String) { if place.step == .find { change { $0.words = String(words.prefix(WorkedMistakeShelf.maximumWords)) } } }
    var isPickRight: Bool { place.picked == mistake.wrongStep }

    func compare() { if place.step == .find, place.picked != nil { change { ($0.step, $0.compared) = (.compare, shelf.now) } } }
    func askQuestion() { if place.step == .compare { change { $0.step = .question } } }

    /// Her answer is saved, so nothing else has to be.
    func answered() { if run.answer != nil { shelf.remove(mistake.id) } }
    func finish() {
        guard run.answer != nil else { return }
        _ = run.next()
        isOver = true
    }
    /// "Looks wrong". The answer counts for nothing. There is no other question on this one.
    func hide() {
        guard run.answer != nil, run.hide({ _ in [] }) else { return }
        isOver = true
    }
    var isHidden: Bool { run.question == nil }
}
