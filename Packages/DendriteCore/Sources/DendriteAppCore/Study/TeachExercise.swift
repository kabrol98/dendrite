import DendriteCore
import Foundation
import Observation

extension WhatsNew {
    public static let teach = WhatsNew(id: "teach", items: [
        TourFeature(id: "teach", title: "Teach Pip", text: "Explain a topic to a made-up student who asks about what you left out, then see what you covered and what you missed. It’s on three topics in Tutor, once ChatGPT is connected.", icon: "person.wave.2", place: .exercise(.teach)),
    ])
}

extension StarterBank {
    /// Apart from the questions, so that a broken file costs only its own topic. The package's tests check the same files and fail instead.
    mutating func addShippedTeachTopics() {
        let syllabus = syllabus, files = CurriculumResources.urls(in: "teach")
        // Each is named after its topic.
        teach = files.compactMap { try? Data(contentsOf: $0) }.flatMap { (try? TeachTopics(syllabus: syllabus, files: [$0]).all) ?? [] }
    }
}

/// The words about what is sent, as in the chats.
public enum TeachWords {
    public static let disclosure = "Each time you send, OpenAI gets everything you’ve written here so far, which points you’ve covered, the topic’s name, and Dendrite’s own points and questions on it. It uses your ChatGPT plan."
    public static let kept = "What you write is kept only until you see the points. Nothing here is scored, and it changes nothing in your progress."
    public static let deleted = "What you wrote is now deleted from this iPad. A backup you made before can still have it. Nothing here changed your progress."
}

/// "Teach Pip": which topics have it, and her place in the ones she left. Nothing here is evidence: no answer, label, note or plan
/// changes, whatever she does in it.
@MainActor @Observable
public final class TeachShelf {
    /// What is saved of an unfinished one, with her words. All of it is deleted in the write that ends it.
    public struct Place: Codable, Equatable, Identifiable {
        /// What Pip says before the next question. Words in it are always hers.
        public enum Lead: Codable, Equatable {
            case plain, heard
            /// She said something wrong, and the next question is about it, or the right version comes at the end.
            case unsure(String), later(String)
            var words: String? { switch self { case .plain, .heard: nil; case .unsure(let words), .later(let words): words } }
        }
        public struct Turn: Codable, Equatable {
            /// A point's ID, or `TeachTopics.opening`.
            public let asked: String
            public let lead: Lead
            public let said: String
            /// A usable reply came since.
            public var isChecked: Bool
        }
        /// A point she made or got wrong, with her words and the place of their turn. A mistake can be about no point of ours.
        public struct Mark: Codable, Equatable { public let point, words: String; public let turn: Int }

        /// Raise it with any change to what is saved. A place from a newer version can't be read then, and so stays as it is.
        struct Version: Codable, Equatable {
            static let current = 1
            init() {}
            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                guard try container.decode(Int.self) == Self.current else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Another version") }
            }
            func encode(to encoder: any Encoder) throws { var container = encoder.singleValueContainer(); try container.encode(Self.current) }
        }

        private(set) var version = Version()
        /// The topic's.
        public let id: String
        public var turns: [Turn] = []
        /// As in `Turn`. `nil` once there is nothing left to ask.
        public var question: String? = TeachTopics.opening
        public var lead = Lead.plain
        public var covered: [Mark] = []
        public var wrong: [Mark] = []
        /// Sent, without a usable reply yet.
        public var pending: String?
        public var draft = ""

        public init(id: String) { self.id = id }
        var isEmpty: Bool { turns.isEmpty && pending == nil && draft.isEmpty }
    }

    public static let key = "teach.open"
    private let study: StudyModel
    fileprivate let practice: PracticeModel
    fileprivate let service: any TutorService
    private let generation: Int
    /// Whether her ChatGPT can be asked now. Until the app says how to tell, it can't.
    @ObservationIgnored public var canReach: () -> Bool = { false }
    /// `nil` while nobody knows what is saved. Then nothing is saved over it.
    private var saved: SavedPlaces<Place>?
    /// The same one each time, so that a reply on its way finds its place. Also once it is over.
    private var exercises: [String: TeachExercise] = [:]

    public init(study: StudyModel, practice: PracticeModel, service: any TutorService) {
        (self.study, self.practice, self.service, generation) = (study, practice, service, study.generation)
        saved = SavedPlaces(study.store, Self.key)
        tidy()
    }

    fileprivate var isCurrent: Bool { study.generation == generation }
    private var topics: [TeachTopic] { study.starter?.teach ?? [] }
    public var name: String { study.preferences.studentName }
    public var title: String { "Teach \(name)" }
    public func topic(_ id: String) -> String { practice.name(of: id) }

    // MARK: Which ones

    private func isOpen(_ id: String) -> Bool { saved?.places.contains { $0.id == id } == true }

    /// `nil` if the topic has none, and then no button shows. A new one needs her ChatGPT. One she left can still show its points without.
    public func offer(on topicID: String) -> TeachTopic? { topics.first { $0.id == topicID }.flatMap { isOpen(topicID) || canReach() ? $0 : nil } }
    /// The one she left last, or else the first of these topics that has one, or else the first of all.
    public func offer(preferring topicIDs: [String]) -> TeachTopic? {
        ((saved?.places.map(\.id) ?? []) + topicIDs + topics.map(\.id)).lazy.compactMap { self.offer(on: $0) }.first
    }
    public func detail(_ topic: TeachTopic) -> String { isOpen(topic.id) ? "Continue where you left off" : "Explain this topic in your own words · about 5 min" }

    /// What she left can't be read right now, so nothing opens.
    public var isUnreadable: Bool { saved == nil }

    /// From a button. One that is over makes way for a new one.
    public func begin(_ topicID: String) { if exercises[topicID]?.isOver == true { exercises[topicID] = nil } }
    public func exercise(_ topicID: String) -> TeachExercise? { exercises[topicID] }

    /// For its page. Looking at it saves and sends nothing.
    public func open(_ topicID: String) {
        guard isCurrent, exercises[topicID] == nil, let topic = topics.first(where: { $0.id == topicID }) else { return }
        if saved == nil { saved = SavedPlaces(study.store, Self.key) }
        // An empty one would be saved over hers later.
        guard let saved else { return }
        exercises[topicID] = TeachExercise(topic, saved.places.first { $0.id == topicID } ?? Place(id: topicID), shelf: self)
    }

    public func stop() { exercises.values.forEach { $0.cancel() } }

    // MARK: Saving

    /// If that fails she is told, and what she wrote is still kept for the next save. With `orNothing` it is as if she hadn't tried.
    @discardableResult
    fileprivate func save(_ place: Place, orNothing: Bool = false) -> Bool {
        guard isCurrent, var new = saved else { return false }
        if place.isEmpty { new.places.removeAll { $0.id == place.id } } else { new.put(place) }
        let isSaved = write(&new)
        if !isSaved { study.saveFailed = true }
        if isSaved || !orNothing { saved = new }
        return isSaved
    }

    /// Deletes all she wrote in it. False if that failed, and then it isn't over. One from a newer version isn't this one, and stays.
    fileprivate func end(_ id: String) -> Bool {
        guard isCurrent, var new = saved else { return false }
        new.places.removeAll { $0.id == id }
        guard write(&new) else { study.saveFailed = true; return false }
        saved = new
        return true
    }

    private func write(_ new: inout SavedPlaces<Place>) -> Bool {
        do { try study.store.saveSettings(new.changes(in: study.store, Self.key)) } catch { return false }
        new.damaged = nil
        return true
    }

    /// Her words on a topic that was taken out could never be seen or deleted again. One this version doesn't know may be from a newer one,
    /// and one whose file can't be read still ships, so both stay.
    func tidy() {
        guard isCurrent, let gone = study.starter?.retiredTeachIDs, !gone.isEmpty, var new = saved ?? SavedPlaces(study.store, Self.key) else { return }
        let count = new.places.count
        new.places.removeAll { gone.contains($0.id) }
        // If that fails, the next launch tries again.
        if new.places.count != count { _ = write(&new) }
        saved = new
    }
}

/// One of them: her explanation, Pip's questions and how it went. ChatGPT says which points her words make. The app checks that she
/// wrote those words, chooses among its own questions, and never shows anything else from a reply.
@MainActor @Observable
public final class TeachExercise {
    /// Questions after the first one.
    public static let followUps = 4
    public static let maximumDraft = GapSession.maximumDraft
    public static let limitText = "You’ve reached your ChatGPT limit. What you wrote is saved. Try later, or see the points now."

    public struct Result: Equatable {
        public enum Standing: CaseIterable { case alone, asked, missed }
        public struct Row: Equatable, Identifiable {
            public let point: TeachTopic.Point
            public let standing: Standing
            /// What she said on it, right or, for a missed one, wrong.
            public let words: String?
            public var id: String { point.id }
        }
        public let rows: [Row]
        /// What may be wrong, and isn't about one of the points.
        public let others: [String]
        /// Some of what she wrote never got a usable reply, so a point can be missing.
        public let hasUnchecked: Bool
        /// Not if she only wanted to see the points.
        public let hasExplained: Bool
        public func rows(_ standing: Standing) -> [Row] { rows.filter { $0.standing == standing } }
    }

    public let topic: TeachTopic
    public private(set) var place: TeachShelf.Place
    /// Once it is over.
    public private(set) var result: Result?
    public private(set) var isWaiting = false
    public private(set) var trouble: GapSession.Trouble?
    @ObservationIgnored public private(set) var task: Task<Void, Never>?
    /// The shelf holds this one. Held both ways, her words would stay in memory after she erases or restores everything.
    private weak var shelf: TeachShelf?
    /// Changes when a reply is no longer wanted.
    @ObservationIgnored private var round = 0

    fileprivate init(_ topic: TeachTopic, _ place: TeachShelf.Place, shelf: TeachShelf) {
        (self.topic, self.shelf) = (topic, shelf)
        self.place = Self.sound(place, topic)
    }

    public var isOver: Bool { result != nil }

    private func change(_ edit: (inout TeachShelf.Place) -> Void) {
        guard !isOver else { return }
        var new = place
        edit(&new)
        guard new != place else { return }
        place = new
        shelf?.save(new)
    }

    /// From an update with other points, or an edited backup: a mark needs a point we have and words she wrote.
    private static func sound(_ place: TeachShelf.Place, _ topic: TeachTopic) -> TeachShelf.Place {
        var place = place
        func isHers(_ mark: TeachShelf.Place.Mark) -> Bool { place.turns.indices.contains(mark.turn) && OwnWords.find(mark.words, in: place.turns[mark.turn].said) != nil }
        let (covered, wrong) = (place.covered.filter { topic.point($0.point) != nil && isHers($0) }, place.wrong.filter { ($0.point == TeachTopics.other || topic.point($0.point) != nil) && isHers($0) })
        (place.covered, place.wrong) = (covered.filter { one in !wrong.contains { $0.point == one.point } }, wrong)
        if let words = place.lead.words, !place.turns.contains(where: { OwnWords.find(words, in: $0.said) != nil }) { place.lead = .plain }
        if place.turns.isEmpty { place.question = TeachTopics.opening } else if let question = place.question, !askable(place, topic).contains(question) { place.question = askable(place, topic).first }
        return place
    }

    /// Points whose question can still come, in order. Each is asked once.
    private static func askable(_ place: TeachShelf.Place, _ topic: TeachTopic) -> [String] {
        let asked = Set(place.turns.map(\.asked)), covered = Set(place.covered.map(\.point))
        return place.turns.count > followUps ? [] : topic.points.map(\.id).filter { !asked.contains($0) && !covered.contains($0) }
    }

    // MARK: What the screen shows

    /// What Pip said, by paragraph. All of it is ours, except for her own words in quotes.
    public func says(_ lead: TeachShelf.Place.Lead, _ question: String?) -> [String] {
        let ask = question.map { topic.point($0)?.question ?? ($0 == TeachTopics.opening ? topic.opening : "") } ?? "That’s everything I wanted to ask. Thank you!"
        let first: String? = switch lead {
        case .plain: question == TeachTopics.opening ? nil : question == nil ? "Okay." : "Okay, let me ask about one part."
        case .heard: "Okay, I can follow that."
        case .unsure(let words): "Wait, I’m not sure about this part: “\(words)”"
        case .later(let words): "I’m not sure about this part: “\(words)” Let’s check it at the end."
        }
        return [first, ask].compactMap { $0 }.filter { !$0.isEmpty }
    }
    public var saysNow: [String] { says(place.lead, place.question) }

    public var draft: String { get { place.draft } set { change { $0.draft = newValue } } }
    public var isTooLong: Bool { place.draft.count > Self.maximumDraft }
    private var typed: String? {
        let text = place.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || isTooLong ? nil : text
    }
    public var canSend: Bool { !isOver && !isWaiting && place.pending == nil && place.question != nil && typed != nil }
    /// Also before she writes anything. That sends nothing.
    public var canFinish: Bool { !isOver && !isWaiting }
    /// The screen asks before this is thrown away.
    public var hasDraft: Bool { !place.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var hasExplained: Bool { !place.turns.isEmpty || place.pending != nil }
    /// There is a message without a usable reply, and nothing is on its way.
    public var isStuck: Bool { place.pending != nil && !isWaiting }
    public var canGoOn: Bool { isStuck && !isOver && !Self.askable(answered(isChecked: false), topic).isEmpty }

    public var troubleText: String {
        switch trouble {
        case .message(let text): text
        case .noAnswer, .stopped, nil: "\(shelf?.name ?? "") didn’t answer. What you wrote is saved."
        }
    }

    // MARK: What she does

    public func send() {
        guard canSend, let text = typed, let shelf, shelf.isCurrent, !shelf.practice.isInTimedSection else { return }
        var new = place
        (new.pending, new.draft) = (text, "")
        // Otherwise it could be sent, and then be gone or sent again after the app closes. Her draft stays, and so does Send.
        guard shelf.save(new, orNothing: true) else { return }
        place = new
        ask()
    }

    /// Never happens by itself.
    public func tryAgain() { if isStuck { ask() } }

    /// Stops waiting, or gives up on a reply, and puts her message back in its box.
    public func cancel() {
        round += 1
        task?.cancel()
        (isWaiting, trouble) = (false, nil)
        guard let pending = place.pending else { return }
        change { ($0.draft, $0.pending) = ([pending, $0.draft].filter { !$0.isEmpty }.joined(separator: "\n"), nil) }
    }

    /// The next question without a reply to the last message, which the next reply can still take in.
    public func goOn() {
        guard canGoOn else { return }
        var new = answered(isChecked: false)
        (new.question, new.lead) = (Self.askable(new, topic).first, .plain)
        trouble = nil
        change { $0 = new }
    }

    /// At any time. What she wrote is deleted in this one step, and only then the points show.
    public func finish(leavingOutDraft: Bool = false) {
        guard canFinish, leavingOutDraft || !hasDraft, let shelf, shelf.end(place.id) else { return }
        let rows = topic.points.map { point in
            guard let mark = place.covered.first(where: { $0.point == point.id }) else { return Result.Row(point: point, standing: .missed, words: place.wrong.last { $0.point == point.id }?.words) }
            return Result.Row(point: point, standing: place.turns[...mark.turn].contains { $0.asked == point.id } ? .asked : .alone, words: mark.words)
        }
        let result = Result(rows: rows, others: place.wrong.filter { $0.point == TeachTopics.other }.map(\.words), hasUnchecked: place.pending != nil || place.turns.contains { !$0.isChecked }, hasExplained: hasExplained)
        (self.result, trouble) = (result, nil)
        place = .init(id: place.id)
    }

    // MARK: ChatGPT

    /// The place with the last message among the answered ones.
    private func answered(isChecked: Bool) -> TeachShelf.Place {
        var new = place
        if let pending = new.pending { new.turns.append(.init(asked: new.question ?? TeachTopics.opening, lead: new.lead, said: pending, isChecked: isChecked)) }
        new.pending = nil
        return new
    }

    private var prompt: TeachPrompt {
        let all = answered(isChecked: false)
        return TeachPrompt(name: shelf?.topic(topic.id) ?? "", topic: topic, said: all.turns.map { ($0.asked, $0.said) }, unchecked: all.turns.count { !$0.isChecked }, covered: Set(all.covered.map(\.point)), askable: Self.askable(all, topic))
    }

    /// One request for each tap.
    private func ask() {
        guard !isWaiting, !isOver, place.pending != nil, let shelf, shelf.isCurrent, !shelf.practice.isInTimedSection else { return }
        (trouble, isWaiting) = (nil, true)
        round += 1
        let round = round, prompt = prompt, service = shelf.service, signIn = service.signInID
        task = Task {
            var trouble: GapSession.Trouble? = .noAnswer, text = ""
            do {
                try await service.reply(to: prompt.chat) { [self] in
                    // She can stop, erase everything, start a timed section or change the account before it leaves.
                    guard !Task.isCancelled, self.round == round, shelf.isCurrent, !shelf.practice.isInTimedSection, signIn == nil || service.signInID == signIn else { throw CancellationError() }
                } onText: { text += $0 }
                guard self.round == round, shelf.isCurrent else { return }
                take(try prompt.judgment(text))
                trouble = nil
            } catch let error as Failure { trouble = GapSession.trouble(error, limit: Self.limitText) } catch {}
            guard self.round == round else { return }
            (isWaiting, self.trouble) = (false, trouble)
        }
    }

    /// Takes in only what her own words bear out. The rest of a reply is as if it weren't there.
    private func take(_ judgment: TeachPrompt.Judgment) {
        var new = answered(isChecked: false)
        let fresh = new.turns.indices.filter { !new.turns[$0].isChecked }
        func mark(_ found: TeachPrompt.Found, in turns: some Sequence<Int>, where isFit: @escaping (Int) -> Bool = { _ in true }) -> TeachShelf.Place.Mark? {
            turns.lazy.filter { !OwnWords.isDontKnow(new.turns[$0].said) && !OwnWords.isRequest(found.words, in: new.turns[$0].said) && isFit($0) }.compactMap { turn in OwnWords.find(found.words, in: new.turns[turn].said).map { .init(point: found.point, words: $0, turn: turn) } }.first
        }
        let wrong = judgment.wrong.compactMap { mark($0, in: fresh.reversed()) }, points = Set(judgment.wrong.map(\.point))
        for one in wrong where !new.wrong.contains(one) {
            if one.point != TeachTopics.other {
                new.wrong.removeAll { $0.point == one.point }
                new.covered.removeAll { $0.point == one.point }
            }
            new.wrong.append(one)
        }
        var isHeard = false
        for found in judgment.covered where !points.contains(found.point) && !new.covered.contains(where: { $0.point == found.point }) {
            guard let point = topic.point(found.point) else { continue }
            // After a mistake, only something she said later puts it right.
            let since = new.wrong.last { $0.point == found.point }?.turn ?? -1
            guard let one = mark(found, in: new.turns.indices, where: { $0 > since && OwnWords.canEarn(found.words, in: new.turns[$0].said, point, answering: new.turns[$0].asked, of: self.topic) }) else { continue }
            // Nor can the words of a mistake earn another point.
            guard !new.wrong.contains(where: { $0.turn == one.turn && OwnWords.find(one.words, in: $0.words) != nil }) else { continue }
            new.covered.append(one)
            new.wrong.removeAll { $0.point == found.point }
            isHeard = true
        }
        for index in fresh { new.turns[index].isChecked = true }
        // What she got wrong comes first, and then what the reply picked.
        let askable = Self.askable(new, topic), about = wrong.first { askable.contains($0.point) }
        new.question = about?.point ?? judgment.next.flatMap { askable.contains($0) ? $0 : nil } ?? askable.first
        // Pip never goes along with a mistake, also not with one whose words weren't found.
        new.lead = about.map { .unsure($0.words) } ?? wrong.first.map { .later($0.words) } ?? (isHeard && judgment.wrong.isEmpty ? .heard : .plain)
        change { $0 = new }
    }
}
