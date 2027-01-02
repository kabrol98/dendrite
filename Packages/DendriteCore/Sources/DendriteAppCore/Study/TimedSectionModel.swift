import DendriteCore
import Foundation
import Observation

/// One science section against the clock, and its results. Every step is saved as it happens. The clock keeps going while the app is
/// closed, so a relaunch returns to the section, or to its results once the time is up.
@MainActor @Observable
public final class TimedSectionModel {
    public enum Screen: Equatable, Sendable { case choosing, running, results }

    public struct Item: Identifiable, Sendable {
        public let number: Int
        public let content: SessionQuestion
        public let topicID: String
        public let passage: Passage?
        public var id: String { content.id }
    }

    /// Results of some of the questions.
    public struct Part: Identifiable {
        public let id, name: String
        public var score = Tally()
        public var milliseconds = 0
    }

    /// An ended section in the list.
    public struct Past: Identifiable {
        public let session: PassageSession
        public let score: Tally
        public var id: String { session.id }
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

    public static let sections = ExamSection.allCases.filter(\.hasTopics)
    public static let warningMilliseconds = 5 * 60_000
    public static let noScore = "There’s no exam score here. These questions haven’t been matched to the real exam’s scale, so a score would be a guess."
    public static func noAnswer(_ count: Int) -> String {
        "\(count) \(count == 1 ? "question" : "questions") had no answer. \(count == 1 ? "It counts as not right and doesn’t" : "They count as not right and don’t") come back."
    }
    public func title(of session: PassageSession) -> String {
        let length = SectionLength.allCases.first { $0.limitMilliseconds == session.limitMilliseconds }
        return [ExamSection(rawValue: session.section)?.title, length?.title].compactMap { $0 }.joined(separator: " · ")
    }
    private static let placeKey = "timed.place"

    public let practice: PracticeModel
    private let generation: Int
    /// The saved answers could not be read, so nothing is offered until they can.
    private var isUnreadable = true
    private var record = PassageRecord()
    public private(set) var screen = Screen.choosing
    public private(set) var notice: PracticeModel.Notice?
    /// The one in progress, or the one whose results are showing.
    public private(set) var session: PassageSession?
    /// Its questions in the order asked, without hidden and withdrawn ones. One whose saved use can't be read is left out too, since it can't take an answer.
    public private(set) var items: [Item] = []
    /// How many of its questions an update has withdrawn since it started. The answers stay saved.
    public private(set) var withdrawn = 0
    private var uses: [String: QuestionUse] = [:]
    private var marks: [String: PassageMark] = [:]
    private var place: Place?
    /// What the time left is counted from. After a restart the saved clock has to go by the date once, and from then on this runs by itself.
    private var clock: SectionClock?
    /// The one warning is showing.
    public private(set) var isWarning = false
    /// Misses of the section in the results that still come back, and from which day.
    private var returning: [String: LocalDay] = [:]
    /// Ended sections, newest first. Worked out once for each change.
    public private(set) var past: [Past] = []
    /// Everything that ships with the app, by ID.
    @ObservationIgnored private let shipped: [String: (content: SessionQuestion, topicID: String, passage: Passage?)]
    /// The question open in the review after a section.
    public private(set) var reviewedID: String?
    private var pools: [ExamSection: SectionPool] = [:]
    public var section = ExamSection.bioBiochem
    public var length = SectionLength.full
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let read: () -> ClockReading

    private var study: StudyModel { practice.study }

    /// `read` gives the iPad's clocks.
    public init(practice: PracticeModel, read: (() -> ClockReading)? = nil) {
        let study = practice.study
        (self.practice, generation) = (practice, study.generation)
        self.read = read ?? { .current(at: study.now()) }
        var shipped = Dictionary((study.starter?.questions ?? []).map { ($0.id, (content: $0.content, topicID: $0.topicID, passage: Passage?.none)) }) { first, _ in first }
        for passage in study.starter?.passages ?? [] { for question in passage.questions { shipped[question.id] = (question.content, question.topicID, passage) } }
        self.shipped = shipped
        resume()
    }

    /// Opens the saved section. If nothing can be read now there may be one, and nothing is sent until that is known, so it tries again until it is.
    private func resume() {
        guard study.generation == generation else { return }
        guard let found = try? study.store.passages() else {
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.resume()
            }
            return
        }
        (record, isUnreadable) = (found, false)
        if practice.isUnreadable { practice.reload() }
        guard let open = record.sessions.last(where: { $0.kind == .timed && $0.ended == nil }) else { return }
        show(open)
        let saved: Place? = study.load(Self.placeKey)
        if let saved, saved.session == open.id, (0...limit).contains(saved.clock.elapsed) { place = saved } else {
            // Without its clock, the time since it started is the best there is.
            let used = min(max(open.activeMilliseconds, 0), limit)
            place = Place(session: open.id, clock: SectionClock(ClockReading(boot: "", uptime: 0, wall: open.started.millisecondsSince1970 + Int64(used)), elapsed: used))
        }
        if let place {
            let now = self.read()
            clock = SectionClock(now, elapsed: place.clock.elapsed(at: now))
        }
        if item == nil {
            let next = (items.first { !isAnswered($0) } ?? items.first)?.id
            // The one she was at is gone. The time until now belongs to it, and if that was all there was, the section ends with it.
            if place?.question == nil || remaining > 0 && !save({ $0.question = next }) { place?.question = next }
        }
        screen = .running
        schedule()
    }

    // MARK: Choosing

    /// While this is false the app shows no way into timed sections.
    public var isOffered: Bool { !isUnreadable && study.starter?.passages.isEmpty == false }

    /// Takes in what was used or hidden elsewhere.
    public func appeared() {
        guard study.generation == generation, !isUnreadable else { return }
        if let saved = try? study.store.passages() { record = saved }
        refresh()
        showedAnswers()
        recount()
        if left(section, length) == 0 { length = left(section, .full) > 0 ? .full : .half }
    }

    private func recount() { pools = counted(record) }

    private func counted(_ record: PassageRecord) -> [ExamSection: SectionPool] {
        guard let starter = study.starter else { return [:] }
        // She may be looking at the new questions of a tutor session.
        let place: GapSession.Place? = study.load(GapSession.key), taken = Set(place?.questions ?? [])
        return Dictionary(uniqueKeysWithValues: Self.sections.map {
            ($0, SectionPool($0, passages: starter.passages, record: record, bank: practice.bank, syllabus: starter.syllabus, taken: taken))
        })
    }

    /// The sections that another one can be made of, for a page that only links here. It changes nothing: `appeared` would count an answer
    /// left open in the results as seen today.
    public func sectionsLeft() -> Set<ExamSection> {
        guard study.generation == generation, !isUnreadable else { return [] }
        let pools = counted((try? study.store.passages()) ?? record)
        return Set(pools.filter { _, pool in SectionLength.allCases.contains { pool.left($0) > 0 } }.keys)
    }

    public func left(_ section: ExamSection, _ length: SectionLength) -> Int { pools[section]?.left(length) ?? 0 }

    /// Keeps the length she picked if there is one of it: a section can't be paused, so it never gets longer by itself.
    public func choose(_ section: ExamSection) {
        self.section = section
        if left(section, length) == 0 { length = left(section, .full) > 0 ? .full : .half }
    }

    /// The list of past sections, and the results on screen.
    private func refresh() {
        if let session, screen == .results { show(session) }
        let ended = record.sessions.filter { $0.kind == .timed && $0.ended != nil }, flags = practice.bank.record.flags
        var scores = Dictionary(ended.map { ($0.id, Tally()) }) { first, _ in first }
        for use in record.uses where scores[use.sessionID] != nil {
            guard let question = shipped[use.questionID], record.flags[use.questionID] == nil, flags[use.questionID] == nil else { continue }
            scores[use.sessionID]!.total += 1
            scores[use.sessionID]!.correct += use.optionID == question.content.keyID ? 1 : 0
        }
        past = ended.reversed().map { Past(session: $0, score: scores[$0.id] ?? Tally()) }
    }

    /// Uses up every question of the section at once, so none of them can come up anywhere else.
    public func start() {
        guard screen == .choosing else { return }
        recount()
        var random = SystemRandomNumberGenerator()
        guard let ids = pools[section]?.section(length, using: &random) else { return }
        let new = PassageSession(id: UUID().uuidString, kind: .timed, section: section.rawValue, limitMilliseconds: length.limitMilliseconds, started: study.now())
        let uses = new.reserve([], questionIDs: ids), place = Place(session: new.id, clock: SectionClock(read(), elapsed: 0), question: ids.first)
        guard write({ try study.store.startPassages(new, reserving: uses) }, then: { $0.save(new, uses: uses) }) else { return }
        practice.reload()
        show(new)
        (self.place, clock, screen, notice, isWarning) = (place, place.clock, .running, nil, false)
        // Should this fail, the time it started still tells how much is left.
        save()
        schedule()
    }

    // MARK: The clock

    public var limit: Int { session?.limitMilliseconds ?? 0 }
    private var elapsed: Int { min(clock?.elapsed(at: read()) ?? 0, limit) }
    public var remaining: Int { max(0, limit - elapsed) }
    /// Rounded up, so that five minutes are left until the clock shows 4:59.
    public var minutesLeft: Int { (remaining + 59_999) / 60_000 }
    public var hidesClock: Bool { place?.hidesClock == true }

    public func toggleClock() {
        guard isGoing() else { return }
        save { $0.hidesClock.toggle() }
    }

    public func closeWarning() { isWarning = false }

    /// Ends the section if its time is up, and warns once when little is left.
    public func tick() {
        guard isGoing(), let place else { return }
        if !place.wasWarned, remaining <= Self.warningMilliseconds {
            isWarning = true
            self.place?.wasWarned = true
            save()
        } else if place.clock.reading.boot != clock?.reading.boot {
            // So that the next launch doesn't have to go by the date again.
            save()
        }
        schedule()
    }

    /// Leaving the app changes nothing, but it is the last chance to save where she was.
    public func pause() { if isGoing() { save() } }

    /// `false` once the time is up, whatever else was asked.
    private func isGoing() -> Bool {
        guard screen == .running, let clock else { return false }
        let over = clock.elapsed(at: read()) - limit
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

    public var item: Item? { items.first { $0.id == place?.question } }
    public func use(_ item: Item) -> QuestionUse? { uses[item.id] }
    public func isAnswered(_ item: Item) -> Bool { uses[item.id]?.optionID != nil }
    public func isFlagged(_ item: Item) -> Bool { marks[item.id]?.isFlagged == true }
    public var unanswered: [Item] { items.filter { !isAnswered($0) } }
    public var flagged: [Item] { items.filter(isFlagged) }

    /// The one before or after the question on screen.
    public func neighbor(_ step: Int) -> Item? { item.flatMap { item in items.first { $0.number == item.number + step } } }

    public func go(to item: Item) {
        guard isGoing(), item.id != place?.question, items.contains(where: { $0.id == item.id }) else { return }
        save { $0.question = item.id }
    }

    /// Saved at once. It can change until the section ends.
    public func pick(_ optionID: String) {
        guard isGoing(), let item, var use = uses[item.id], use.optionID != optionID, item.content.options.contains(where: { $0.id == optionID }) else { return }
        (use.optionID, use.used) = (optionID, study.now())
        save(use: use)
    }

    public func toggleFlag() {
        guard isGoing(), item != nil else { return }
        save(flips: true)
    }

    public func scroll(in passage: Passage) -> Double { min(max(place?.scrolls[passage.id] ?? 0, 0), 1) }
    /// Called many times while a passage scrolls. Saved with the next step, or on leaving the app.
    public func scrolled(_ passage: Passage, to fraction: Double) { place?.scrolls[passage.id] = fraction }

    public func end() { if isGoing() { finish(at: study.now()) } }

    /// Saves where she is, with the time since the last save on the question she was at.
    @discardableResult
    private func save(use: QuestionUse? = nil, flips: Bool = false, ended: StudyMoment? = nil, _ change: (inout Place) -> Void = { _ in }) -> Bool {
        guard var place, var session else { return false }
        let reading = read(), elapsed = min(clock?.elapsed(at: reading) ?? place.clock.elapsed, limit)
        // Also for one that an update has withdrawn while she was at it.
        var mark = place.question.flatMap { id in uses[id].map { _ in marks[id] ?? PassageMark(sessionID: session.id, questionID: id) } }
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
        (self.session, self.place, clock) = (session, ended == nil ? place : nil, ended == nil ? place.clock : nil)
        if let use { uses[use.questionID] = use }
        if let mark { marks[mark.questionID] = mark }
        return true
    }

    /// Only now do the answers count, all at once.
    private func finish(at moment: StudyMoment) {
        guard save(ended: moment), let session else { return }
        timer?.cancel()
        practice.reload()
        (self.session, screen, isWarning, notice) = (session, .results, false, nil)
        refresh()
        study.onAnswer()
    }

    // MARK: Results

    public var ranOutOfTime: Bool { session.map { $0.ended != nil && $0.activeMilliseconds >= limit } == true }
    public func isRight(_ item: Item) -> Bool { uses[item.id]?.optionID == item.content.keyID }
    public func milliseconds(_ item: Item) -> Int { marks[item.id]?.milliseconds ?? 0 }
    public func reason(_ item: Item) -> MistakeReason? { marks[item.id]?.reason }

    private func score(_ items: [Item]) -> Tally { Tally(correct: items.count(where: isRight), total: items.count) }
    /// Out of every question, so one without an answer is not right.
    public var score: Tally { score(items) }

    /// Each passage in order, and the single questions together.
    public var byPassage: [Part] { parts(items.filter { $0.passage != nil } + items.filter { $0.passage == nil }) { $0.passage.map { ($0.id, $0.title) } ?? ("single", "Single questions") } }
    public var byKind: [Part] { parts(items) { $0.passage == nil ? ("single", "Single questions") : ("passage", "Passage questions") } }
    /// The weakest first.
    public var byTopic: [Part] {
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

    /// Wrong answers return like any other, until one is right. A question without an answer does not, since nothing is known about it.
    /// `now` is how many can be asked today, and `from` the day all of them can.
    public var comingBack: (count: Int, now: Int, from: LocalDay)? {
        let today = study.now().localDay
        return returning.values.max().map { (returning.count, returning.values.count { $0 <= today }, $0) }
    }
    /// A wrong answer not made up for since.
    public func comesBack(_ item: Item) -> Bool { returning[item.id] != nil }

    public func open(_ past: PassageSession) {
        guard screen == .choosing else { return }
        show(past)
        (screen, notice) = (.results, nil)
    }

    public func closeResults() {
        guard screen == .results else { return }
        (session, items, uses, marks, returning, reviewedID, notice, screen) = (nil, [], [:], [:], [:], nil, nil, .choosing)
        appeared()
    }

    public var reviewed: Item? { items.first { $0.id == reviewedID } }
    /// Shows the answer, so a right one later today proves nothing, and the question waits until tomorrow.
    public func review(_ item: Item?) {
        (reviewedID, notice) = (item?.id, nil)
        showedAnswers()
    }

    public func showedAnswers() {
        guard screen == .results, let reviewed else { return }
        practice.showedAnswers([reviewed.id])
        findReturning()
    }

    /// Choosing the same reason again takes it back.
    public func setReason(_ reason: MistakeReason, _ item: Item) {
        guard screen == .results, let session, !isRight(item) else { return }
        var mark = marks[item.id] ?? PassageMark(sessionID: session.id, questionID: item.id)
        mark.reason = mark.reason == reason ? nil : reason
        guard write({ try study.store.saveTimed(session, use: nil, mark: mark, with: nil) }, then: { $0.save(mark) }) else { return }
        marks[item.id] = mark
    }

    /// Hides a question everywhere and leaves it out of every result.
    public func hide(_ item: Item) {
        guard screen == .results, setFlag(item.id, study.now()) else { return }
        reviewedID = nil
        notice = .init(text: "Hidden, and left out of your results. You can bring it back from Hidden questions in Study session.", hidden: item.id)
    }

    public func undoHide() { if let id = notice?.hidden, setFlag(id, nil) { notice = nil } }

    private func setFlag(_ id: String, _ moment: StudyMoment?) -> Bool {
        guard write({ try study.store.setFlag(id, moment) }, then: { if Passage.id(ofQuestion: id) != nil { $0.flags[id] = moment } }) else { return false }
        practice.reload()
        refresh()
        study.onAnswer()
        return true
    }

    // MARK: Reading and saving

    private func show(_ session: PassageSession) {
        let used = record.uses(in: session.id), flags = practice.bank.record.flags
        let shown = used.filter { record.flags[$0.questionID] == nil && flags[$0.questionID] == nil }.compactMap { shipped[$0.questionID] }
        self.session = session
        withdrawn = used.count { shipped[$0.questionID] == nil }
        items = shown.enumerated().map { Item(number: $0 + 1, content: $1.content, topicID: $1.topicID, passage: $1.passage) }
        uses = Dictionary(used.map { ($0.questionID, $0) }) { _, last in last }
        marks = Dictionary(record.marks.filter { $0.sessionID == session.id }.map { ($0.questionID, $0) }) { _, last in last }
        findReturning()
    }

    private func findReturning() {
        guard session?.ended != nil else { returning = [:]; return }
        let missed = Set(items.filter { isAnswered($0) && !isRight($0) }.map(\.id)), now = study.now()
        returning = Dictionary(practice.bank.reviews(at: now).filter { !$0.isCheck && missed.contains($0.question.id) }.map { ($0.question.id, now.localDay.adding(days: $0.daysAway)) }) { first, _ in first }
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
    public var title: String { self == .full ? "Full section" : "Half-length" }
}

/// A length of time as on a clock, and as said out loud.
public enum ClockText {
    public static func clock(_ milliseconds: Int) -> String {
        let seconds = (milliseconds + 999) / 1000
        return seconds < 3600 ? String(format: "%d:%02d", seconds / 60, seconds % 60) : String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    /// The same seconds as `clock` shows, for VoiceOver.
    public static func spoken(_ milliseconds: Int) -> String {
        Duration.seconds((milliseconds + 999) / 1000).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    public static func words(_ milliseconds: Int) -> String {
        let seconds = milliseconds / 1000
        return seconds < 60 ? "\(seconds) sec" : seconds < 600 && seconds % 60 > 0 ? "\(seconds / 60) min \(seconds % 60) sec" : "\(seconds / 60) min"
    }
}
