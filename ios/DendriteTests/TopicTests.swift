import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import Dendrite

/// Correcting the topic map.
@MainActor final class TopicTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let lesson = StudyModel.lessonTopic
    let control = TopicEdge(from: StudyModel.lessonTopic, predicate: "can_control", to: "transcription")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The same name reopens the same database file.
    private func study(_ name: String = "live") throws -> StudyModel {
        let path = folder.appending(path: name + ".sqlite").path(percentEncoded: false)
        return try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }
    private func log(_ title: String, _ study: StudyModel) throws -> String {
        #expect(study.logLesson(title))
        return try #require(study.topic(named: title)).id
    }

    @Test func connectionsReadAsSentences() throws {
        let study = try study()
        let id = try log("DNA repair", study)
        #expect(study.curriculum.edges.map(study.sentence) == [
            "Gene regulation can control transcription", "Gene regulation can control translation",
            "Translation uses amino acids", "Amino acids influence protein structure",
        ])
        #expect(study.sentence(TopicEdge(from: lesson, predicate: "can_lead_to", to: id)) == "Gene regulation can lead to DNA repair")
        #expect(TopicMap(study: study).predicates == TopicMap.predicates + ["uses", "influence"])
    }

    @Test func theOldLessonTopicNameIsReplacedOnce() throws {
        let path = folder.appending(path: "old.sqlite").path(percentEncoded: false)
        do {
            var old = StudyModel.startingCurriculum
            old.topics[2].aliases.reverse()
            try SQLiteStudyStore(path: path).saveCurriculum(old)
        }
        do {
            let study = try study("old")
            #expect(study.title(of: lesson) == "Gene regulation" && study.topic(named: "Gene expression")?.id == lesson)
            try TopicMap(study: study).rename(lesson, to: "Gene expression")
        }
        #expect(try study("old").title(of: lesson) == "Gene expression")
    }

    @Test func aRecordSaysWhatWasDoneAndWhen() throws {
        let study = try study()
        #expect(study.record(of: "translation") == "nothing logged yet")
        study.logLesson("Translation", on: clock.date - 10 * 86_400)
        #expect(study.record(of: "translation") == "studied December 20")
        study.logLesson("Translation")
        clock.advance(days: 1)
        #expect(study.record(of: "translation") == "studied yesterday")
        study.record(try OperonLesson.steps[0].item.grade(.answer("negative_inducible", assistance: .none)), topicID: "translation")
        #expect(study.record(of: "translation") == "studied yesterday, practiced today")
    }

    @Test func aNewConnectionReachesTheTutorAndARemovedOneDoesNot() throws {
        let study = try study()
        let (map, tutor) = (TopicMap(study: study), TutorModel(study: study, service: FakeTutor()))
        let id = try log("Cell cycle", study)
        clock.advance(days: 1)
        #expect(study.unconnectedTopics.map(\.id) == [id] && tutor.contextNotes.isEmpty)

        // Pointing at the lesson is not enough.
        let incoming = TopicEdge(from: id, predicate: "can_affect", to: lesson)
        try map.connect(incoming)
        #expect(!study.tutorCanUse(incoming) && tutor.contextNotes.isEmpty && study.unconnectedTopics.isEmpty)
        let outgoing = TopicEdge(from: lesson, predicate: "can_affect", to: id)
        try map.connect(outgoing, replacing: incoming)
        #expect(study.tutorCanUse(outgoing) && study.curriculum.edges.last == outgoing && study.curriculum.edges.count == 5)
        #expect(tutor.contextNotes == ["Yesterday, studied Cell cycle (exposure only)"])
        #expect(tutor.instructions.contains("studied Cell cycle") && tutor.priorLessons?.titles == ["Cell cycle"])

        try map.remove(outgoing)
        #expect(tutor.contextNotes.isEmpty && tutor.instructions.contains("no record"))
        #expect(map.undoSummary == "Removed: Gene regulation can affect Cell cycle.")
        try map.undo()
        #expect(tutor.contextNotes.count == 1 && map.undoSummary == nil)
    }

    @Test func aRenamedTopicKeepsItsHistoryAndItsOldNames() throws {
        let study = try study()
        let map = TopicMap(study: study)
        try map.rename("translation", to: "  Protein synthesis ")
        try map.rename("translation", to: "Making protein")
        #expect(try log("TRANSLATION", study) == "translation" && study.topic(named: "protein synthesis")?.id == "translation")
        #expect(study.curriculum.topics.count == 5 && study.title(of: "translation") == "Making protein")
        clock.advance(days: 1)
        #expect(TutorModel(study: study, service: FakeTutor()).contextNotes == ["Yesterday, studied Making protein (exposure only)"])
        // An earlier name can come back without being listed twice.
        try map.rename("translation", to: "translation")
        #expect(study.curriculum.topics[1].aliases == ["translation", "Making protein", "Protein synthesis"])
        try map.undo()
        #expect(study.title(of: "translation") == "Making protein")
    }

    @Test func correctionsThatMakeNoSenseAreRefused() throws {
        let study = try study()
        let map = TopicMap(study: study)
        let id = try log("Cell cycle", study)
        let before = study.curriculum
        #expect(throws: TopicMap.Problem.emptyName) { try map.rename(id, to: " \n ") }
        // An alias counts as taken too.
        #expect(throws: TopicMap.Problem.nameTaken("Gene regulation")) { try map.rename(id, to: "gene EXPRESSION") }
        #expect(throws: TopicMap.Problem.sameTopic) { try map.connect(TopicEdge(from: id, predicate: "can_affect", to: id)) }
        #expect(throws: TopicMap.Problem.alreadyConnected) { try map.connect(control) }
        #expect(throws: TopicMap.Problem.alreadyConnected) { try map.connect(control, replacing: study.curriculum.edges[1]) }
        #expect(study.curriculum == before && map.undoSummary == nil && !study.saveFailed)
    }

    @Test func undoIsOnlyOfferedWhileTheMapIsUntouched() throws {
        let study = try study()
        let map = TopicMap(study: study)
        try map.remove(control)
        #expect(map.undoSummary != nil)
        _ = try log("Cell cycle", study)
        #expect(map.undoSummary == nil)
        try map.undo()
        #expect(study.topic(named: "Cell cycle") != nil && !study.curriculum.edges.contains(control))
    }

    @Test func removingTheLastLessonNamesTheConnectionsItTakes() throws {
        let study = try study()
        let id = try log("Cell cycle", study)
        #expect(study.connectionsLost(removing: study.lessons[0]).isEmpty)
        let edge = TopicEdge(from: lesson, predicate: "can_affect", to: id)
        try TopicMap(study: study).connect(edge)
        #expect(study.connectionsLost(removing: study.lessons[0]) == [edge])
        clock.advance(days: 1)
        study.logLesson("Cell cycle")
        #expect(study.connectionsLost(removing: study.lessons[0]).isEmpty, "another lesson keeps the topic")
        study.removeLesson(study.lessons[0])
        study.removeLesson(study.lessons[0])
        #expect(study.curriculum == StudyModel.startingCurriculum)
        // A starting topic always stays.
        study.logLesson("Transcription")
        #expect(study.connectionsLost(removing: study.lessons[0]).isEmpty)
    }

    @Test func correctionsSurviveARelaunchABackupAndARestore() async throws {
        let study = try study()
        let map = TopicMap(study: study)
        let id = try log("Cell cycle", study)
        try map.rename("translation", to: "Making protein")
        try map.rename(id, to: "Mitosis")
        try map.remove(control)
        try map.connect(TopicEdge(from: lesson, predicate: "can_involve", to: id), replacing: study.curriculum.edges[0])
        let corrected = study.curriculum
        #expect(corrected.edges.count == 3)
        #expect(try self.study().curriculum == corrected, "a relaunch puts nothing back")

        let work = folder.appending(path: "work")
        let backup = BackupModel(study: study, folder: work)
        await backup.prepare()
        let file = folder.appending(path: "saved")
        try FileManager.default.copyItem(at: #require(backup.document).url, to: file)
        let other = try self.study("other")
        let restore = BackupModel(study: other, folder: work)
        await restore.open(.success(file))
        restore.restore()
        #expect(other.curriculum == corrected && other.generation == 1)
        let reopened = try self.study("other")
        #expect(reopened.curriculum == corrected)
        #expect(try log("cell cycle", reopened) == id && log("Translation", reopened) == "translation")
        #expect(reopened.curriculum == corrected)
    }

    @Test func removingEveryConnectionIsRemembered() throws {
        let study = try study()
        let map = TopicMap(study: study)
        for edge in study.curriculum.edges { try map.remove(edge) }
        #expect(try self.study().curriculum.edges.isEmpty)
    }

    @Test func aFailedSaveIsReportedAndChangesNothing() throws {
        let store = InMemoryStudyStore()
        let study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
        let map = TopicMap(study: study)
        // The file gained a topic with history that this model has not seen, so the store refuses the map.
        var other = store.snapshot().curriculum
        other.topics.append(Topic(id: "unseen", aliases: ["Unseen"]))
        try store.saveCurriculum(other)
        try store.append([StudyObservation(id: "1", topicID: "unseen", source: .studentLog, occurred: clock.now, body: .exposure)])
        #expect(throws: TopicMap.Problem.notSaved) { try map.remove(control) }
        #expect(study.curriculum.edges.contains(control) && map.undoSummary == nil && study.saveFailed)
    }

    @Test func choosingATabClosesTheTopics() {
        let navigation = Navigation()
        navigation.openTopics()
        #expect(navigation.showsTopics && navigation.destination == .progress)
        navigation.destination = .progress
        #expect(!navigation.showsTopics)
    }
}
