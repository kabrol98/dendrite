import DendriteCore
import Foundation
import Observation

/// One science section against the clock, and its results. Every step is saved as it happens. The clock keeps going while the app is
/// closed, so a relaunch returns to the section, or to its results once the time is up.
@MainActor @Observable
final class TimedSectionModel {
    enum Screen: Equatable { case choosing, running, results }

    struct Item: Identifiable {
        let number: Int
        let content: SessionQuestion
        let topicID: String
        let passage: Passage?
        var id: String { content.id }
    }

    /// Results of some of the questions.
    struct Part: Identifiable {
        let id, name: String
        var score = Tally()
        var milliseconds = 0
    }

    /// What a section needs besides its answers. `scrolls` is how far down each passage is, from 0 to 1.
    private struct Place: Codable {
        let session: String
        var clock: SectionClock
        var question: String?
        var scrolls: [String: Double] = [:]
        var hidesClock = false
        var wasWarned = false
    }

    static let sections = ExamSection.allCases.filter(\.hasTopics)
    static let warningMilliseconds = 5 * 60_000
    private static let placeKey = "timed.place"

    let practice: PracticeModel
    private let generation: Int
    /// The saved answers could not be read, so nothing is offered.
    private let isUnreadable: Bool
    private var record: PassageRecord
    private(set) var screen = Screen.choosing
    private(set) var notice: PracticeModel.Notice?
    /// The one in progress, or the one whose results are showing.
    private(set) var session: PassageSession?
    /// Its questions in the order asked, without hidden and withdrawn ones. One whose saved use can't be read is left out too, since it can't take an answer.
    private(set) var items: [Item] = []
    private var uses: [String: QuestionUse] = [:]
    private var marks: [String: PassageMark] = [:]
    private var place: Place?
    /// Minutes left when the one warning came, until it is closed.
    private(set) var warning: Int?
    /// The question open in the review after a section.
    private(set) var reviewedID: String?
    private var pools: [ExamSection: SectionPool] = [:]
    var section = ExamSection.bioBiochem
    var length = SectionLength.full
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let read: () -> ClockReading

    private var study: StudyModel { practice.study }

    /// `read` gives the iPad's clocks.
    init(practice: PracticeModel, read: (() -> ClockReading)? = nil) {
        let study = practice.study
        (self.practice, generation) = (practice, study.generation)
        self.read = read ?? { .current(at: study.now()) }
        do { (record, isUnreadable) = (try study.store.passages(), false) } catch { (record, isUnreadable) = (PassageRecord(), true) }
        guard let open = record.sessions.last(where: { $0.kind == .timed && $0.ended == nil }) else { return }
        show(open)
        let saved: Place? = study.load(Self.placeKey)
        if let saved, saved.session == open.id, (0...limit).contains(saved.clock.elapsed) { place = saved } else {
            // Without its clock, the time since it started is the best there is.
            let used = min(max(open.activeMilliseconds, 0), limit)
            place = Place(session: open.id, clock: SectionClock(ClockReading(boot: "", uptime: 0, wall: open.started.millisecondsSince1970 + Int64(used)), elapsed: used))
        }
        if item == nil { place?.question = (items.first { !isAnswered($0) } ?? items.first)?.id }
        screen = .running
        schedule()
    }

    // MARK: Choosing

    /// While this is false the app shows no way into timed sections.
    var isOffered: Bool { !isUnreadable && study.starter?.passages.isEmpty == false }

    /// Takes in what was used or hidden elsewhere.
    func appeared() {
        guard study.generation == generation, !isUnreadable else { return }
        if let saved = try? study.store.passages() { record = saved }
        if let session, screen == .results { show(session) }
        recount()
        if left(section, length) == 0 { length = left(section, .full) > 0 ? .full : .half }
    }

    private func recount() {
        guard let starter = study.starter else { return }
        pools = Dictionary(uniqueKeysWithValues: Self.sections.map {
            ($0, SectionPool($0, passages: starter.passages, record: record, bank: practice.bank, syllabus: starter.syllabus))
        })
    }

    func left(_ section: ExamSection, _ length: SectionLength) -> Int { pools[section]?.left(length) ?? 0 }

    func choose(_ section: ExamSection) {
        self.section = section
        length = left(section, .full) > 0 ? .full : .half
    }

    /// Ended sections, newest first.
    var past: [PassageSession] { record.sessions.filter { $0.kind == .timed && $0.ended != nil }.reversed() }

    /// Uses up every question of the section at once, so none of them can come up anywhere else.
    func start() {
        guard screen == .choosing else { return }
        recount()
        var random = SystemRandomNumberGenerator()
        guard let ids = pools[section]?.section(length, using: &random) else { return }
        let new = PassageSession(id: UUID().uuidString, kind: .timed, section: section.rawValue, limitMilliseconds: length.limitMilliseconds, started: study.now())
        let uses = new.reserve([], questionIDs: ids), place = Place(session: new.id, clock: SectionClock(read(), elapsed: 0), question: ids.first)
        guard write({ try study.store.startPassages(new, reserving: uses) }, then: { $0.save(new, uses: uses) }) else { return }
        practice.reload()
        show(new)
        (self.place, screen, notice, warning) = (place, .running, nil, nil)
        // Should this fail, the time it started still tells how much is left.
        save()
        schedule()
    }

    // MARK: The clock

    var limit: Int { session?.limitMilliseconds ?? 0 }
    private var elapsed: Int { min(place?.clock.elapsed(at: read()) ?? 0, limit) }
    var remaining: Int { max(0, limit - elapsed) }
    var hidesClock: Bool { place?.hidesClock == true }

    func toggleClock() {
        guard isGoing() else { return }
        save { $0.hidesClock.toggle() }
    }

    func closeWarning() { warning = nil }

    /// Ends the section if its time is up, and warns once when little is left.
    func tick() {
        guard isGoing(), let place else { return }
        let left = remaining
        if !place.wasWarned, left <= Self.warningMilliseconds {
            warning = (left + 59_999) / 60_000
            self.place?.wasWarned = true
            save()
        }
        schedule()
    }

    /// Leaving the app changes nothing, but it is the last chance to save where she was.
    func pause() { if isGoing() { save() } }

    /// `false` once the time is up, whatever else was asked.
    private func isGoing() -> Bool {
        guard screen == .running, let place else { return false }
        let over = place.clock.elapsed(at: read()) - limit
        guard over >= 0 else { return true }
        let now = study.now()
        finish(at: StudyMoment(now.instant.addingTimeInterval(-Double(over) / 1000), in: TimeZone(identifier: now.timeZoneID) ?? .current))
        return false
    }

    private func schedule() {
        timer?.cancel()
        guard screen == .running else { return }
        let wait = place?.wasWarned == true ? remaining : max(0, remaining - Self.warningMilliseconds)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(wait + 20)) } catch { return }
            self?.tick()
        }
    }

    // MARK: Answering

    var item: Item? { items.first { $0.id == place?.question } }
    func use(_ item: Item) -> QuestionUse? { uses[item.id] }
    func isAnswered(_ item: Item) -> Bool { uses[item.id]?.optionID != nil }
    func isFlagged(_ item: Item) -> Bool { marks[item.id]?.isFlagged == true }
    var unanswered: [Item] { items.filter { !isAnswered($0) } }
    var flagged: [Item] { items.filter(isFlagged) }

    /// The one before or after the question on screen.
    func neighbor(_ step: Int) -> Item? { item.flatMap { item in items.first { $0.number == item.number + step } } }

    func go(to item: Item) {
        guard isGoing(), item.id != place?.question, items.contains(where: { $0.id == item.id }) else { return }
        save { $0.question = item.id }
    }

    /// Saved at once. It can change until the section ends.
    func pick(_ optionID: String) {
        guard isGoing(), let item, var use = uses[item.id], use.optionID != optionID, item.content.options.contains(where: { $0.id == optionID }) else { return }
        (use.optionID, use.used) = (optionID, study.now())
        save(use: use)
    }

    func toggleFlag() {
        guard isGoing(), item != nil else { return }
        save(flips: true)
    }

    func scroll(in passage: Passage) -> Double { min(max(place?.scrolls[passage.id] ?? 0, 0), 1) }
    /// Called many times while a passage scrolls. Saved with the next step, or on leaving the app.
    func scrolled(_ passage: Passage, to fraction: Double) { place?.scrolls[passage.id] = fraction }

    func end() { if isGoing() { finish(at: study.now()) } }

    /// Saves where she is, with the time since the last save on the question she was at.
    @discardableResult
    private func save(use: QuestionUse? = nil, flips: Bool = false, ended: StudyMoment? = nil, _ change: (inout Place) -> Void = { _ in }) -> Bool {
        guard var place, var session else { return false }
        let reading = read(), elapsed = min(place.clock.elapsed(at: reading), limit)
        var mark = item.map { marks[$0.id] ?? PassageMark(sessionID: session.id, questionID: $0.id) }
        mark?.milliseconds += max(0, elapsed - place.clock.elapsed)
        if flips { mark?.isFlagged.toggle() }
        place.clock = SectionClock(reading, elapsed: elapsed)
        change(&place)
        (session.activeMilliseconds, session.ended) = (elapsed, ended)
        let isSaved = write({
            try study.store.saveTimed(session, use: use, mark: mark, with: SettingChange(key: Self.placeKey, value: ended == nil ? JSONEncoder().encode(place) : nil))
        }, then: {
            $0.save(session, uses: [use].compactMap { $0 })
            if let mark { $0.save(mark) }
        })
        guard isSaved else { return false }
        (self.session, self.place) = (session, ended == nil ? place : nil)
        if let use { uses[use.questionID] = use }
        if let mark { marks[mark.questionID] = mark }
        return true
    }

    /// Only now do the answers count, all at once.
    private func finish(at moment: StudyMoment) {
        guard save(ended: moment), let session else { return }
        timer?.cancel()
        practice.reload()
        show(session)
        (screen, warning, notice) = (.results, nil, nil)
        study.onAnswer()
    }

    // MARK: Results

    var ranOutOfTime: Bool { session.map { $0.ended != nil && $0.activeMilliseconds >= limit } == true }
    func isRight(_ item: Item) -> Bool { uses[item.id]?.optionID == item.content.keyID }
    func milliseconds(_ item: Item) -> Int { marks[item.id]?.milliseconds ?? 0 }
    func reason(_ item: Item) -> MistakeReason? { marks[item.id]?.reason }

    private func score(_ items: [Item]) -> Tally { Tally(correct: items.count(where: isRight), total: items.count) }
    /// Out of every question, so one without an answer is not right.
    var score: Tally { score(items) }

    /// Each passage in order, and the single questions together.
    var byPassage: [Part] { parts(items.filter { $0.passage != nil } + items.filter { $0.passage == nil }) { $0.passage.map { ($0.id, $0.title) } ?? ("single", "Single questions") } }
    var byKind: [Part] { parts(items) { $0.passage == nil ? ("single", "Single questions") : ("passage", "Passage questions") } }
    /// The weakest first.
    var byTopic: [Part] {
        parts(items) { ($0.topicID, practice.name(of: $0.topicID)) }.sorted { a, b in
            let (x, y) = (a.score.correct * b.score.total, b.score.correct * a.score.total)
            return x == y ? a.name.localizedStandardCompare(b.name) == .orderedAscending : x < y
        }
    }

    private func parts(_ items: [Item], by key: (Item) -> (id: String, name: String)) -> [Part] {
        var order: [String] = [], parts: [String: Part] = [:]
        for item in items {
            let (id, name) = key(item)
            if parts[id] == nil { order.append(id) }
            var part = parts[id] ?? Part(id: id, name: name)
            part.score.total += 1
            part.score.correct += isRight(item) ? 1 : 0
            part.milliseconds += milliseconds(item)
            parts[id] = part
        }
        return order.compactMap { parts[$0] }
    }

    /// Wrong answers return like any other. A question without an answer does not, since nothing is known about it.
    var comingBack: (count: Int, from: LocalDay)? {
        let missed = items.filter { isAnswered($0) && !isRight($0) }.compactMap { uses[$0.id]?.used }
        return missed.max { $0.millisecondsSince1970 < $1.millisecondsSince1970 }.map { (missed.count, $0.localDay.adding(days: 1)) }
    }

    /// For the list of past sections.
    func score(of session: PassageSession) -> Tally { let found = find(session); return Tally(correct: found.items.count { found.uses[$0.id]?.optionID == $0.content.keyID }, total: found.items.count) }

    func open(_ past: PassageSession) {
        guard screen == .choosing else { return }
        show(past)
        (screen, notice) = (.results, nil)
    }

    func closeResults() {
        guard screen == .results else { return }
        (session, items, uses, marks, reviewedID, notice, screen) = (nil, [], [:], [:], nil, nil, .choosing)
        appeared()
    }

    var reviewed: Item? { items.first { $0.id == reviewedID } }
    func review(_ item: Item?) { (reviewedID, notice) = (item?.id, nil) }

    /// Choosing the same reason again takes it back.
    func setReason(_ reason: MistakeReason, _ item: Item) {
        guard screen == .results, let session, !isRight(item) else { return }
        var mark = marks[item.id] ?? PassageMark(sessionID: session.id, questionID: item.id)
        mark.reason = mark.reason == reason ? nil : reason
        guard write({ try study.store.saveTimed(session, use: nil, mark: mark, with: nil) }, then: { $0.save(mark) }) else { return }
        marks[item.id] = mark
    }

    /// Hides a question everywhere and leaves it out of every result.
    func hide(_ item: Item) {
        guard screen == .results, setFlag(item.id, study.now()) else { return }
        reviewedID = nil
        notice = .init(text: "Hidden, and left out of your results. You can bring it back from Hidden questions in Study session.", hidden: item.id)
    }

    func undoHide() { if let id = notice?.hidden, setFlag(id, nil) { notice = nil } }

    private func setFlag(_ id: String, _ moment: StudyMoment?) -> Bool {
        guard write({ try study.store.setFlag(id, moment) }, then: { if Passage.id(ofQuestion: id) != nil { $0.flags[id] = moment } }) else { return false }
        practice.reload()
        if let session { show(session) }
        study.onAnswer()
        return true
    }

    // MARK: Reading and saving

    private func show(_ session: PassageSession) {
        let found = find(session)
        (self.session, items, uses, marks) = (session, found.items, found.uses, found.marks)
    }

    private func find(_ session: PassageSession) -> (items: [Item], uses: [String: QuestionUse], marks: [String: PassageMark]) {
        let used = record.uses(in: session.id), ids = Set(used.map(\.questionID))
        var questions: [String: (SessionQuestion, String, Passage?)] = [:]
        for question in study.starter?.questions ?? [] where ids.contains(question.id) { questions[question.id] = (question.content, question.topicID, nil) }
        for passage in study.starter?.passages ?? [] { for question in passage.questions where ids.contains(question.id) { questions[question.id] = (question.content, question.topicID, passage) } }
        let shown = used.filter { record.flags[$0.questionID] == nil && practice.bank.record.flags[$0.questionID] == nil }.compactMap { questions[$0.questionID] }
        return (
            shown.enumerated().map { Item(number: $0 + 1, content: $1.0, topicID: $1.1, passage: $1.2) },
            Dictionary(used.map { ($0.questionID, $0) }) { _, last in last },
            Dictionary(record.marks.filter { $0.sessionID == session.id }.map { ($0.questionID, $0) }) { _, last in last })
    }

    /// Changes what is shown only after the store has it. Data that was erased or replaced is never written to.
    private func write(_ change: () throws -> Void, then update: (inout PassageRecord) -> Void) -> Bool {
        guard study.generation == generation, !isUnreadable else { return false }
        do { try change() } catch {
            study.saveFailed = true
            return false
        }
        update(&record)
        return true
    }
}

extension SectionLength {
    var title: String { self == .full ? "Full section" : "Half-length" }
}

/// A length of time as on a clock, and as said out loud.
enum ClockText {
    static func clock(_ milliseconds: Int) -> String {
        let seconds = (milliseconds + 999) / 1000
        return seconds < 3600 ? String(format: "%d:%02d", seconds / 60, seconds % 60) : String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    static func words(_ milliseconds: Int) -> String {
        let seconds = milliseconds / 1000
        return seconds < 60 ? "\(seconds) sec" : seconds < 600 && seconds % 60 > 0 ? "\(seconds / 60) min \(seconds % 60) sec" : "\(seconds / 60) min"
    }
}
