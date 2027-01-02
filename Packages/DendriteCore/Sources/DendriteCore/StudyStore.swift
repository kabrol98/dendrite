import Foundation

public struct StudySnapshot: Hashable, Sendable {
    public var curriculum: Curriculum
    public var cards: [ReviewCard]
    /// Append order, including corrected originals.
    public var observations: [StudyObservation]

    public init(curriculum: Curriculum = .init(), cards: [ReviewCard] = [], observations: [StudyObservation] = []) {
        self.curriculum = curriculum
        self.cards = cards
        self.observations = observations
    }
}

/// Local storage. Each write either applies completely or throws and changes nothing.
public protocol StudyStore: MistakeStore, PassageStore {
    func snapshot() throws -> StudySnapshot
    /// Replaces the topic map. Throws if it drops a topic that cards or observations use.
    /// Limits: observations stay under the topic they were logged with, so splitting or merging
    /// topics does not move their history. Corrected originals stay in the log and count as use,
    /// so correcting an observation to another topic does not free the old one.
    func saveCurriculum(_ curriculum: Curriculum) throws
    /// Inserts cards, or updates those whose ID exists. Changing a card's topic does not move
    /// its past observations.
    func saveCards(_ cards: [ReviewCard]) throws
    /// Saves them together with the setting, or nothing.
    func append(_ observations: [StudyObservation], with setting: SettingChange?) throws
    /// Permanently removes an observation with everything it corrects or that corrects it.
    func deleteObservation(id: String) throws
    /// Permanently removes everything: history, edited topic mappings, settings, messages, the question bank, fact card reviews,
    /// exam mistakes, passage answers and timed sections.
    func deleteAll() throws

    /// Preferences and unfinished work, such as a draft. Study evidence belongs in observations.
    func setting(_ key: String) throws -> Data?
    /// `nil` removes the setting.
    func saveSetting(_ key: String, _ value: Data?) throws
    /// Saves all of them or none.
    func saveSettings(_ settings: [SettingChange]) throws
    /// One conversation, oldest first.
    func messages(in conversationID: String) throws -> [ChatMessage]
    /// Appends messages, or replaces the text and status of those whose ID exists.
    func saveMessages(_ messages: [ChatMessage]) throws
    /// Permanently removes one conversation.
    func deleteMessages(in conversationID: String) throws

    func bank() throws -> BankSnapshot
    /// Makes the starter questions exactly these. One left out is retired rather than deleted, so its answers stay
    /// and it can return. Questions from elsewhere, flags and answers are not touched.
    func saveStarterQuestions(_ questions: [BankQuestion]) throws
    /// Adds questions made with the student's ChatGPT plan, all of them or none. Throws if an ID is taken or a question
    /// cannot be shown and graded.
    @discardableResult
    func addGeneratedQuestions(_ questions: [SessionQuestion], topicID: String) throws -> [BankQuestion]
    /// Inserts or updates a session, together with one question's use, one flag and settings when given. All of it is saved or none.
    /// The use and the flag can be a passage question's, which is then kept with the passages.
    func saveSession(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?, with settings: [SettingChange]) throws
    /// Inserts a session together with all the questions it will ask, or nothing.
    func startSession(_ session: PracticeSession, uses: [QuestionUse]) throws
    /// Hides a question, or brings it back when `flagged` is `nil`.
    func setFlag(_ questionID: String, _ flagged: StudyMoment?) throws

    /// Answers to fact cards, and the student's marks on them. A card needs no record here first.
    func facts() throws -> FactRecord
    /// Saves the answer and the mark that comes with it, or neither.
    func append(_ review: FactReview, with change: MarkChange?) throws
    /// Marks a typed miss as right by the student's own word, or takes that back. Saves the mark that comes with it too, or neither.
    func setClaimed(_ isClaimed: Bool, _ reviewID: String, with change: MarkChange?) throws
    /// `nil` removes the mark.
    func setMark(_ mark: FactMark, _ cardID: String, _ moment: StudyMoment?) throws
}

extension StudyStore {
    public func saveSession(_ session: PracticeSession, use: QuestionUse?) throws { try saveSession(session, use: use, hiding: nil) }
    public func saveSession(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?) throws { try saveSession(session, use: use, hiding: flag, with: []) }
    public func append(_ observations: [StudyObservation]) throws { try append(observations, with: nil) }
    public func append(_ review: FactReview) throws { try append(review, with: nil) }
    public func setClaimed(_ isClaimed: Bool, _ reviewID: String) throws { try setClaimed(isClaimed, reviewID, with: nil) }

    /// Checked before anything is written.
    package func generated(_ questions: [SessionQuestion], topicID: String) throws -> [BankQuestion] {
        try questions.map {
            guard let question = BankQuestion(topicID: topicID, origin: .generated, content: $0) else { throw StudyStoreError.corruptRecord($0.id) }
            return question
        }
    }
}

public struct ChatMessage: Hashable, Sendable, Identifiable {
    public enum Role: String, Hashable, Sendable { case student, tutor }
    /// Only `complete` messages are sent back to the tutor as history.
    public enum Status: String, Hashable, Sendable { case complete, incomplete }

    public var id: String
    public var conversationID: String
    public var role: Role
    public var text: String
    public var status: Status
    public var sent: StudyMoment

    public init(
        id: String, conversationID: String, role: Role, text: String, status: Status = .complete, sent: StudyMoment
    ) {
        self.id = id
        self.conversationID = conversationID
        self.role = role
        self.text = text
        self.status = status
        self.sent = sent
    }
}

public enum StudyStoreError: Error, Equatable {
    case duplicateID(String)
    case unknownTopic(String)
    case topicInUse(String)
    case unknownCard(String)
    case unknownObservation(String)
    case unknownQuestion(String)
    /// A timed section asked for a question that was used before.
    case questionInUse(String)
    /// There is no typed miss with this ID.
    case unknownReview(String)
    /// A mistake names an exam that has no log and was not given.
    case unknownExam(String)
    case retractionWithoutTarget(String)
    /// The file was written by a newer version of the app.
    case newerSchema
    case corruptRecord(String)
}

public final class InMemoryStudyStore: StudyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state = StudySnapshot()
    private var settings: [String: Data] = [:]
    private var messages: [ChatMessage] = []
    private var questionBank = BankSnapshot()
    private var factRecord = FactRecord()
    private var examMistakes = MistakeLog()
    private var passageRecord = PassageRecord()

    public init() {}

    public func snapshot() -> StudySnapshot { lock.withLock { state } }

    /// Works on a copy, so a throw leaves the state untouched.
    private func write(_ change: (inout StudySnapshot) throws -> Void) rethrows {
        try lock.withLock {
            var copy = state
            try change(&copy)
            state = copy
        }
    }

    public func saveCurriculum(_ curriculum: Curriculum) throws {
        try write { state in
            var topicIDs: Set<String> = []
            for topic in curriculum.topics where !topicIDs.insert(topic.id).inserted {
                throw StudyStoreError.duplicateID(topic.id)
            }
            var edges: Set<TopicEdge> = []
            for edge in curriculum.edges {
                for id in [edge.from, edge.to] where !topicIDs.contains(id) {
                    throw StudyStoreError.unknownTopic(id)
                }
                guard edges.insert(edge).inserted else { throw StudyStoreError.duplicateID("\(edge)") }
            }
            for id in state.cards.map(\.topicID) + state.observations.map(\.topicID)
            where !topicIDs.contains(id) {
                throw StudyStoreError.topicInUse(id)
            }
            state.curriculum = curriculum
        }
    }

    public func saveCards(_ cards: [ReviewCard]) throws {
        try write { state in
            for card in cards {
                try Self.requireTopic(card.topicID, in: state)
                if let index = state.cards.firstIndex(where: { $0.id == card.id }) {
                    state.cards[index] = card
                } else {
                    state.cards.append(card)
                }
            }
        }
    }

    public func append(_ observations: [StudyObservation], with setting: SettingChange?) throws {
        try write { state in
            for observation in observations {
                if state.observations.contains(where: { $0.id == observation.id }) {
                    throw StudyStoreError.duplicateID(observation.id)
                }
                try Self.requireTopic(observation.topicID, in: state)
                if let target = observation.corrects {
                    guard state.observations.contains(where: { $0.id == target }) else {
                        throw StudyStoreError.unknownObservation(target)
                    }
                } else if observation.body == .retraction {
                    throw StudyStoreError.retractionWithoutTarget(observation.id)
                }
                if case .attempt(let attempt) = observation.body, let cardID = attempt.cardID,
                   !state.cards.contains(where: { $0.id == cardID }) {
                    throw StudyStoreError.unknownCard(cardID)
                }
                state.observations.append(observation)
            }
            // Nothing below can fail, so a refused answer leaves the setting alone.
            if let setting { settings[setting.key] = setting.value }
        }
    }

    public func deleteObservation(id: String) throws {
        try write { state in
            guard var root = state.observations.first(where: { $0.id == id }) else {
                throw StudyStoreError.unknownObservation(id)
            }
            while let target = root.corrects, let next = state.observations.first(where: { $0.id == target }) {
                root = next
            }
            // Corrections always follow their target, so one pass finds the whole chain.
            var chain: Set<String> = [root.id]
            for observation in state.observations {
                if let target = observation.corrects, chain.contains(target) { chain.insert(observation.id) }
            }
            state.observations.removeAll { chain.contains($0.id) }
        }
    }

    public func deleteAll() {
        lock.withLock {
            (state, settings, messages) = (StudySnapshot(), [:], [])
            (questionBank, factRecord, examMistakes, passageRecord) = (BankSnapshot(), FactRecord(), MistakeLog(), PassageRecord())
        }
    }

    public func setting(_ key: String) -> Data? { lock.withLock { settings[key] } }
    public func saveSetting(_ key: String, _ value: Data?) { lock.withLock { settings[key] = value } }
    public func saveSettings(_ changes: [SettingChange]) { lock.withLock { for change in changes { settings[change.key] = change.value } } }

    public func messages(in conversationID: String) -> [ChatMessage] {
        lock.withLock { messages.filter { $0.conversationID == conversationID } }
    }

    public func saveMessages(_ new: [ChatMessage]) {
        lock.withLock {
            for message in new {
                if let index = messages.firstIndex(where: { $0.id == message.id }) {
                    messages[index].text = message.text
                    messages[index].status = message.status
                } else {
                    messages.append(message)
                }
            }
        }
    }

    public func deleteMessages(in conversationID: String) {
        lock.withLock { messages.removeAll { $0.conversationID == conversationID } }
    }

    public func bank() -> BankSnapshot { lock.withLock { questionBank } }

    public func saveStarterQuestions(_ questions: [BankQuestion]) {
        lock.withLock {
            let current = Set(questions.map(\.id))
            for index in questionBank.questions.indices where questionBank.questions[index].origin == .starter {
                questionBank.questions[index].isRetired = !current.contains(questionBank.questions[index].id)
            }
            for question in questions {
                if let index = questionBank.questions.firstIndex(where: { $0.id == question.id }) {
                    questionBank.questions[index] = question
                } else {
                    questionBank.questions.append(question)
                }
            }
        }
    }

    public func addGeneratedQuestions(_ questions: [SessionQuestion], topicID: String) throws -> [BankQuestion] {
        let new = try generated(questions, topicID: topicID)
        try lock.withLock {
            var ids = Set(questionBank.questions.map(\.id))
            for question in new where !ids.insert(question.id).inserted { throw StudyStoreError.duplicateID(question.id) }
            questionBank.questions += new
        }
        return new
    }

    public func saveSession(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?, with settings: [SettingChange]) throws {
        try lock.withLock {
            for id in [use?.questionID, flag?.questionID].compactMap({ $0 }) where Passage.id(ofQuestion: id) == nil && !questionBank.questions.contains(where: { $0.id == id }) {
                throw StudyStoreError.unknownQuestion(id)
            }
            let (usesPassage, hidesPassage) = (use.flatMap { Passage.id(ofQuestion: $0.questionID) } != nil, flag.flatMap { Passage.id(ofQuestion: $0.questionID) } != nil)
            questionBank.save(session, use: usesPassage ? nil : use, hiding: hidesPassage ? nil : flag)
            if usesPassage, let use { passageRecord.save(use) }
            if hidesPassage, let flag { passageRecord.flags[flag.questionID] = flag.at }
            for change in settings { self.settings[change.key] = change.value }
        }
    }

    public func startSession(_ session: PracticeSession, uses: [QuestionUse]) throws {
        try lock.withLock {
            let known = Set(questionBank.questions.map(\.id))
            if let use = uses.first(where: { Passage.id(ofQuestion: $0.questionID) == nil && !known.contains($0.questionID) }) { throw StudyStoreError.unknownQuestion(use.questionID) }
            guard !questionBank.sessions.contains(where: { $0.id == session.id }) else { throw StudyStoreError.duplicateID(session.id) }
            questionBank.save(session, use: nil)
            for use in uses { if Passage.id(ofQuestion: use.questionID) != nil { passageRecord.save(use) } else { questionBank.save(session, use: use) } }
        }
    }

    public func setFlag(_ questionID: String, _ flagged: StudyMoment?) throws {
        try lock.withLock {
            if Passage.id(ofQuestion: questionID) != nil { passageRecord.flags[questionID] = flagged; return }
            guard questionBank.questions.contains(where: { $0.id == questionID }) else {
                throw StudyStoreError.unknownQuestion(questionID)
            }
            questionBank.flags[questionID] = flagged
        }
    }

    public func passages() -> PassageRecord { lock.withLock { passageRecord } }
    public func isInTimedSection() -> Bool { passages().sessions.contains { $0.kind == .timed && $0.ended == nil } }

    public func startPassages(_ session: PassageSession, reserving uses: [QuestionUse]) throws {
        try lock.withLock {
            guard !passageRecord.sessions.contains(where: { $0.id == session.id }) else { throw StudyStoreError.duplicateID(session.id) }
            let used = session.kind == .timed ? passageRecord.usedQuestionIDs.union(questionBank.uses.filter(\.isSpent).map(\.questionID)) : []
            if let use = uses.first(where: { used.contains($0.questionID) }) { throw StudyStoreError.questionInUse(use.questionID) }
            passageRecord.save(session, uses: uses)
        }
    }

    public func savePassages(_ session: PassageSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?) {
        lock.withLock { passageRecord.save(session, uses: [use].compactMap { $0 }, hiding: flag) }
    }

    public func saveTimed(_ session: PassageSession, use: QuestionUse?, mark: PassageMark?, with setting: SettingChange?) {
        lock.withLock {
            passageRecord.save(session, uses: [use].compactMap { $0 })
            if let mark { passageRecord.save(mark) }
            if let setting { settings[setting.key] = setting.value }
        }
    }

    public func facts() -> FactRecord { lock.withLock { factRecord } }

    public func append(_ review: FactReview, with change: MarkChange?) throws {
        try lock.withLock {
            guard !factRecord.reviews.contains(where: { $0.id == review.id }) else { throw StudyStoreError.duplicateID(review.id) }
            factRecord.reviews.append(review)
            factRecord.apply(change)
        }
    }

    public func setClaimed(_ isClaimed: Bool, _ reviewID: String, with change: MarkChange?) throws {
        try lock.withLock {
            guard factRecord.setClaimed(isClaimed, reviewID) else { throw StudyStoreError.unknownReview(reviewID) }
            factRecord.apply(change)
        }
    }

    public func setMark(_ mark: FactMark, _ cardID: String, _ moment: StudyMoment?) {
        lock.withLock { factRecord.set(mark, cardID, moment) }
    }

    public func mistakeLog() -> MistakeLog { lock.withLock { examMistakes } }
    public func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?, with setting: SettingChange?) throws {
        try lock.withLock {
            guard exam?.id == mistake.examID || examMistakes.exams.contains(where: { $0.id == mistake.examID }) else {
                throw StudyStoreError.unknownExam(mistake.examID)
            }
            examMistakes.save(mistake, on: exam)
            if let setting { settings[setting.key] = setting.value }
        }
    }
    public func updateLoggedExam(_ exam: LoggedExam) { lock.withLock { examMistakes.update(exam) } }
    public func deleteMistake(_ id: String, with setting: SettingChange?) {
        lock.withLock {
            examMistakes.delete(id)
            if let setting { settings[setting.key] = setting.value }
        }
    }
    public func deleteMistakes(in examID: String, with setting: SettingChange?) {
        lock.withLock {
            examMistakes.deleteAll(in: examID)
            if let setting { settings[setting.key] = setting.value }
        }
    }

    private static func requireTopic(_ id: String, in state: StudySnapshot) throws {
        guard state.curriculum.topics.contains(where: { $0.id == id }) else {
            throw StudyStoreError.unknownTopic(id)
        }
    }
}
