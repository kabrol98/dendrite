import Foundation

public struct StudySnapshot: Hashable, Sendable {
    public var curriculum: Curriculum
    public var cards: [ReviewCard]
    /// Append order, including corrected originals.
    public var observations: [Observation]

    public init(curriculum: Curriculum = .init(), cards: [ReviewCard] = [], observations: [Observation] = []) {
        self.curriculum = curriculum
        self.cards = cards
        self.observations = observations
    }
}

/// Local storage. Each write either applies completely or throws and changes nothing.
public protocol StudyStore: Sendable {
    func snapshot() throws -> StudySnapshot
    /// Replaces the topic map. Throws if it drops a topic that cards or observations use.
    /// Limits: observations stay under the topic they were logged with, so splitting or merging
    /// topics does not move their history. Corrected originals stay in the log and count as use,
    /// so correcting an observation to another topic does not free the old one.
    func saveCurriculum(_ curriculum: Curriculum) throws
    /// Inserts cards, or updates those whose ID exists. Changing a card's topic does not move
    /// its past observations.
    func saveCards(_ cards: [ReviewCard]) throws
    func append(_ observations: [Observation]) throws
    /// Permanently removes an observation with everything it corrects or that corrects it.
    func deleteObservation(id: String) throws
    /// Permanently removes everything, including edited topic mappings.
    func deleteAll() throws
}

public enum StudyStoreError: Error, Equatable {
    case duplicateID(String)
    case unknownTopic(String)
    case topicInUse(String)
    case unknownCard(String)
    case unknownObservation(String)
    case retractionWithoutTarget(String)
    /// The file was written by a newer version of the app.
    case newerSchema
    case corruptRecord(String)
}

public final class InMemoryStudyStore: StudyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state = StudySnapshot()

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

    public func append(_ observations: [Observation]) throws {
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

    public func deleteAll() { write { $0 = StudySnapshot() } }

    private static func requireTopic(_ id: String, in state: StudySnapshot) throws {
        guard state.curriculum.topics.contains(where: { $0.id == id }) else {
            throw StudyStoreError.unknownTopic(id)
        }
    }
}
