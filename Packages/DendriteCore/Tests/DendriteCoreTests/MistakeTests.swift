import DendriteCore
import Foundation
import GRDB
import Testing
@testable import DendriteStoreSQLite

private let first = LoggedExam(id: "e1", name: "Trial 1", day: LocalDay("2026-12-05")!)
private let second = LoggedExam(id: "e2", name: "Trial 2", day: LocalDay("2026-12-12")!)

private func mistake(
    _ id: String, on exam: LoggedExam = first, _ section: ExamSection = .bioBiochem, _ topic: String? = "enzymes",
    _ reason: MistakeReason = .misread, note: String = "", at: StudyMoment = noon(5)
) -> ExamMistake {
    ExamMistake(id: id, examID: exam.id, section: section, topicID: topic, reason: reason, note: note, logged: at)
}

/// Four rows: two exams and two mistakes.
func fillMistakes(_ store: some StudyStore) throws {
    try store.saveMistake(mistake("m1", note: "Check the units 🧪"), on: first)
    try store.saveMistake(mistake("m2", on: second, .cars, nil, .ranOutOfTime, at: moment("2026-12-05T03:30:00.123Z", in: tokyo)), on: second)
}

@Suite struct MistakeTests {
    private func eachStore(_ body: (any StudyStore) throws -> Void) throws {
        try body(InMemoryStudyStore())
        let file = try TemporaryDatabase()
        try body(SQLiteStudyStore(path: file.path))
    }

    @Test func mistakesAreSavedChangedAndDeleted() throws {
        try eachStore { store in
            #expect(try store.mistakeLog() == MistakeLog())
            try fillMistakes(store)
            try store.saveMistake(mistake("m3", note: "later"), on: first)
            #expect(try store.mistakeLog().mistakes.map(\.id) == ["m1", "m2", "m3"] && store.mistakeLog().exams == [first, second])

            var changed = mistake("m1", .psychSoc, "memory", .reasoningSlip, note: "New")
            try store.saveMistake(changed, on: LoggedExam(id: "e1", name: "Renamed", day: first.day))
            #expect(try store.mistakeLog().mistakes[0] == changed && store.mistakeLog().exams[0].name == "Renamed", "kept in place")
            changed.note = "Newer"
            try store.saveMistake(changed, on: nil)
            #expect(try store.mistakeLog().mistakes[0].note == "Newer" && store.mistakeLog().exams[0].name == "Renamed")

            try store.updateLoggedExam(first)
            try store.updateLoggedExam(LoggedExam(id: "none", name: "No log", day: first.day))
            #expect(try store.mistakeLog().exams == [first, second])

            try store.deleteMistake("m1")
            #expect(try store.mistakeLog().exams == [first, second])
            try store.deleteMistake("m3")
            #expect(try store.mistakeLog().exams == [second], "an exam goes with the last of its log")
            try store.saveMistake(mistake("m4"), on: first)
            try store.deleteMistakes(in: "e2")
            #expect(try store.mistakeLog().mistakes.map(\.id) == ["m4"] && store.mistakeLog().exams == [first])
            try store.deleteAll()
            #expect(try store.mistakeLog() == MistakeLog())
        }
    }

    @Test func aMistakeNeedsAKnownExam() throws {
        try eachStore { store in
            #expect(throws: (any Error).self) { try store.saveMistake(mistake("m"), on: nil) }
            #expect(throws: (any Error).self) { try store.saveMistake(mistake("m"), on: second) }
            #expect(try store.mistakeLog() == MistakeLog(), "nothing is saved, not even the other exam")
            try store.saveMistake(mistake("m"), on: first)
            try store.saveMistake(mistake("n"), on: nil)
            #expect(try store.mistakeLog().mistakes.count == 2)
        }
    }

    @Test func aSettingIsSavedWithItsChangeOrNotAtAll() throws {
        try eachStore { store in
            try store.saveMistake(mistake("m1"), on: first, with: ("draft", Data("a".utf8)))
            #expect(try store.setting("draft") == Data("a".utf8) && store.mistakeLog().mistakes.count == 1)
            #expect(throws: (any Error).self) { try store.saveMistake(mistake("m2", on: second), on: nil, with: ("draft", nil)) }
            #expect(try store.setting("draft") != nil)
            try store.deleteMistake("m1", with: ("draft", nil))
            #expect(try store.setting("draft") == nil && store.mistakeLog() == MistakeLog())
            try store.saveMistake(mistake("m1"), on: first)
            try store.deleteMistakes(in: "e1", with: ("draft", Data("b".utf8)))
            #expect(try store.setting("draft") == Data("b".utf8) && store.mistakeLog() == MistakeLog())
        }
        let file = try TemporaryDatabase()
        let store = try SQLiteStudyStore(path: file.path)
        try store.saveMistake(mistake("m1"), on: first, with: ("draft", Data()))
        try store.database.write {
            try $0.execute(sql: "CREATE TRIGGER fail BEFORE DELETE ON settings BEGIN SELECT RAISE(ABORT, 'boom'); END")
        }
        let before = try store.mistakeLog()
        #expect(throws: DatabaseError.self) { try store.saveMistake(mistake("m2"), on: first, with: ("draft", nil)) }
        #expect(throws: DatabaseError.self) { try store.deleteMistake("m1", with: ("draft", nil)) }
        #expect(throws: DatabaseError.self) { try store.deleteMistakes(in: "e1", with: ("draft", nil)) }
        #expect(try store.mistakeLog() == before)
    }

    @Test func deletingALogKeepsRecordsThatCannotBeRead() throws {
        let file = try TemporaryDatabase()
        let store = try SQLiteStudyStore(path: file.path)
        try fillMistakes(store)
        try store.saveMistake(mistake("m3"), on: first)
        try store.database.write { try $0.execute(sql: "UPDATE mistake_entries SET reason = 'from a newer version' WHERE id = 'm3'") }
        try store.deleteMistakes(in: "e1")
        #expect(try store.mistakeLog().mistakes.map(\.id) == ["m2"] && store.mistakeLog().unreadable == 1)
        #expect(try store.mistakeLog().exams == [first, second], "the kept record still has its exam")
        try store.deleteMistakes(in: "e2")
        #expect(try store.mistakeLog().exams == [first])
    }

    @Test func aSummaryCountsOneExamByTopicAndReason() {
        var log = MistakeLog()
        for (id, topic, reason) in [
            ("a", "optics", MistakeReason.ranOutOfTime), ("b", "enzymes", .misread), ("c", "enzymes", .misread), ("d", "memory", .didNotKnow),
        ] { log.save(mistake(id, .chemPhys, topic, reason), on: first) }
        log.save(mistake("e", .cars, nil, .misread), on: first)
        log.save(mistake("f", on: second, .chemPhys, "optics"), on: second)
        let summary = log.summary(of: "e1")
        #expect(summary.total == 5 && summary.withoutTopic == 1)
        #expect(summary.topics.map(\.value) == ["enzymes", "optics", "memory"] && summary.topics.map(\.count) == [2, 1, 1])
        #expect(summary.reasons.map(\.value) == [.misread, .didNotKnow, .ranOutOfTime] && summary.reasons.map(\.count) == [3, 1, 1])
        #expect(log.summary(of: "none").total == 0)
    }

    @Test func loggedTopicsCoverEveryExamButNotCARS() {
        var log = MistakeLog()
        log.save(mistake("a"), on: first)
        log.save(mistake("b", .cars, nil), on: first)
        log.save(mistake("c", on: second, .chemPhys, "enzymes", .didNotKnow, at: noon(13)), on: second)
        #expect(log.loggedTopics.map(\.topicID) == ["enzymes", "enzymes"])
        #expect(log.loggedTopics.map(\.examDay) == [first.day, second.day] && log.loggedTopics.map(\.reason) == [.misread, .didNotKnow])
        #expect(log.loggedTopics.map(\.examID) == ["e1", "e2"] && log.loggedTopics[1].logged == noon(13))
        #expect(log.loggedTopics.map(\.id) == ["a", "c"])
    }

    @Test func aMissIsDatedByItsExamAndNeverInTheFuture() {
        var log = MistakeLog()
        log.save(mistake("a", at: noon(6)), on: first)
        log.save(mistake("b", at: noon(8)), on: first)
        #expect(log.loggedTopics.map(\.examDay) == [first.day, first.day], "logging over two days is still one exam")
        log.update(LoggedExam(id: "e1", name: "Trial 1", day: LocalDay("2027-01-30")!))
        #expect(log.loggedTopics.map(\.examDay) == [noon(6).localDay, noon(6).localDay], "moved to a day still to come")
        // The exam's own record could not be read.
        log.exams = []
        #expect(log.loggedTopics.map(\.examDay) == [noon(6).localDay, noon(6).localDay])
    }

    @Test func onlySomeReasonsSuggestATopicGap() {
        #expect(MistakeReason.allCases.filter(\.suggestsTopicGap) == [.didNotKnow, .reasoningSlip])
    }

    @Test func theLogSurvivesReopeningAndDeletedNotesLeaveNoBytes() throws {
        let file = try TemporaryDatabase()
        try fillMistakes(SQLiteStudyStore(path: file.path))
        let store = try SQLiteStudyStore(path: file.path)
        #expect(try store.mistakeLog().mistakes.map(\.note) == ["Check the units 🧪", ""])
        #expect(try store.mistakeLog().mistakes[1].logged == moment("2026-12-05T03:30:00.123Z", in: tokyo))
        #expect(try file.contains("Check the units"))
        try store.deleteMistake("m1")
        #expect(try !file.contains("Check the units"))
    }

    @Test func aFailedSaveKeepsNeitherTheMistakeNorTheExam() throws {
        let file = try TemporaryDatabase()
        let store = try SQLiteStudyStore(path: file.path)
        try store.database.write {
            try $0.execute(sql: "CREATE TRIGGER fail BEFORE INSERT ON mistake_entries BEGIN SELECT RAISE(ABORT, 'boom'); END")
        }
        #expect(throws: DatabaseError.self) { try store.saveMistake(mistake("m"), on: first) }
        #expect(try store.mistakeLog() == MistakeLog())
    }

    @Test func aVersion4FileGainsAnEmptyLogAndKeepsItsData() throws {
        let file = try TemporaryDatabase()
        do {
            let old = try DatabaseQueue(path: file.path)
            try Schema.migrator.migrate(old, upTo: Schema.v4)
            try old.write { try $0.execute(sql: "INSERT INTO settings VALUES ('exam.plan', x'7b7d')") }
        }
        let store = try SQLiteStudyStore(path: file.path)
        #expect(try store.setting("exam.plan") == Data("{}".utf8) && store.mistakeLog() == MistakeLog())
        try fillMistakes(store)
    }

    /// Version 5 or 6 can be missing while the other is there, since they were built apart. The missing one is added later.
    @Test(arguments: [Schema.v5, Schema.v6]) func eitherOfVersions5And6CanComeFirst(missing: String) throws {
        let file = try TemporaryDatabase()
        let hasMistakes = missing == Schema.v5
        do {
            let queue = try DatabaseQueue(path: file.path)
            try queue.write {
                try $0.execute(sql: "CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY); INSERT INTO grdb_migrations VALUES (?)", arguments: [missing])
            }
            try Schema.migrator.migrate(queue)
            try queue.write { db in
                try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = ?", arguments: [missing])
                #expect(try db.tableExists("fact_reviews") != hasMistakes && db.tableExists("mistake_entries") == hasMistakes)
                try db.execute(sql: hasMistakes ? """
                    INSERT INTO mistake_exams VALUES ('e1', 'Trial 1', '2026-12-05');
                    INSERT INTO mistake_entries VALUES (1, 'm1', 'e1', 'BB', 'enzymes', 'misread', '', 1796490000000, 'America/New_York', '2026-12-05');
                    """ : """
                    INSERT INTO fact_reviews VALUES (1, 'f1', 'c1', 'rated', NULL, NULL, 0, 'partial', 1796490000000, 'America/New_York', '2026-12-05');
                    """)
            }
        }
        let backup = try StudyBackup(reading: URL(filePath: file.path), in: file.directory.appending(path: "work"))
        #expect(backup.summary.mistakes == (hasMistakes ? 1 : 0) && backup.summary.ratings == (hasMistakes ? 0 : 1))
        let store = try SQLiteStudyStore(path: file.path)
        func expectTheRecord() throws {
            #expect(try store.mistakeLog().mistakes == (hasMistakes ? [mistake("m1")] : []))
            #expect(try store.facts().reviews.map(\.id) == (hasMistakes ? [] : ["f1"]))
        }
        try expectTheRecord()
        try store.deleteAll()
        try store.replaceEverything(with: backup)
        try expectTheRecord()
        try fillMistakes(store)
        if hasMistakes { try fillFacts(store) }
    }
}
