import DendriteCore
import Foundation
import Testing
@testable import DendriteStoreSQLite

/// Made-up exams and scores.
@Suite struct ExamScoreTests {
    private func exam(_ id: String, _ day: String) -> LoggedExam { LoggedExam(id: id, name: "Trial \(id)", day: LocalDay(day)!) }
    private func result(_ id: String, _ day: String, _ scores: [Int?], _ subjects: [ReportSubject: ExamResult.Count] = [:]) -> ExamResult {
        let pairs = zip(ExamSection.allCases, scores).compactMap { section, score in score.map { (section, $0) } }
        return ExamResult(exam: exam(id, day), sections: Dictionary(uniqueKeysWithValues: pairs), subjects: subjects)
    }

    @Test func theTotalNeedsAllFourAndStaysInRange() {
        #expect(result("a", "2027-01-02", [118, 118, 118, 118]).total == 472 && result("a", "2027-01-02", [132, 132, 132, 132]).total == 528)
        #expect(result("a", "2027-01-02", [124, nil, 126, 127]).total == nil)
    }

    @Test func onlyPossibleNumbersAreValid() {
        for score in [118, 132] { #expect(result("a", "2027-01-02", [score]).isValid) }
        for score in [0, 117, 133, 500] { #expect(!result("a", "2027-01-02", [score]).isValid) }
        #expect(!result("a", "2027-01-02", []).isValid, "nothing entered")
        for (right, total, isValid) in [(0, 1, true), (28, 28, true), (29, 28, false), (0, 0, false), (-1, 5, false), (1, 1000, false)] {
            #expect(result("a", "2027-01-02", [], [.physics: .init(right: right, total: total)]).isValid == isValid, "\(right) of \(total)")
        }
    }

    @Test func theyAreInOrderOfTheExamsAndFollowAMove() {
        var scores = ExamScores()
        scores.save(result("b", "2027-01-16", [126, 125, 127, 128]))
        scores.save(result("a", "2027-01-02", [124, nil, 127, 128]))
        #expect(scores.results.map(\.id) == ["a", "b"] && scores.points(.chemPhys).map(\.score) == [124, 126] && scores.points(.cars).map(\.score) == [125])
        scores.update(exam("a", "2027-01-30"))
        #expect(scores.results.map(\.id) == ["b", "a"] && scores.result(of: "a")?.sections[.chemPhys] == 124)
        scores.update(exam("none", "2027-01-30"))
        scores.delete("b")
        #expect(scores.results.map(\.id) == ["a"])
    }

    @Test func theLowestIsOnTheLatestExamThatCanCompare() {
        var scores = ExamScores()
        scores.save(result("a", "2027-01-02", [124, 123, 127, 128]))
        #expect(scores.lowest?.sections == [.cars] && scores.lowest?.score == 123 && scores.lowest?.isAll == false)
        scores.save(result("b", "2027-01-16", [nil, nil, 120, nil]))
        #expect(scores.lowest?.exam.id == "a", "one section can't be the lowest")
        scores.save(result("c", "2027-01-30", [125, 126, 125, nil]))
        #expect(scores.lowest?.sections == [.chemPhys, .bioBiochem] && scores.lowest?.scored == 3)
        scores.save(result("d", "2027-02-13", [125, 125, 125, 125]))
        #expect(scores.lowest?.isAll == true)
    }

    @Test func aSavedFileReadsBackTheSame() throws {
        var scores = ExamScores()
        scores.save(result("a", "2027-01-02", [124, nil, 127, 128], [.organicChemistry: .init(right: 9, total: 15), .biology: .init(right: 0, total: 3)]))
        scores.save(result("b", "2027-01-02", [124]))
        let isSame = try ExamScores(scores.data()) == scores
        #expect(isSame)
    }

    /// Dropping the part that can't be read would delete it with the next save.
    @Test(arguments: [
        #"{"version":2,"results":[]}"#, #"{"version":2,"something":"else"}"#,
    ]) func aNewerFileSaysSo(_ text: String) {
        #expect(throws: ExamScores.ReadError.newerVersion) { try ExamScores(Data(text.utf8)) }
    }
    @Test(arguments: [
        "", "[]", "{}", #"{"version":0,"results":[]}"#, #"{"version":1}"#,
        #"{"version":1,"results":[{"exam":"a","name":"A","day":"2027-02-30","sections":{"CP":124},"subjects":{}}]}"#,
        #"{"version":1,"results":[{"exam":"a","name":"A","day":"2027-02-20","sections":{"CP":133},"subjects":{}}]}"#,
        #"{"version":1,"results":[{"exam":"a","name":"A","day":"2027-02-20","sections":{"XX":124},"subjects":{}}]}"#,
        #"{"version":1,"results":[{"exam":"a","name":"A","day":"2027-02-20","sections":{"CP":124},"subjects":{"art":{"right":1,"total":2}}}]}"#,
        #"{"version":1,"results":[{"exam":"a","name":"A","day":"2027-02-20","sections":{"CP":124},"subjects":{"physics":{"right":3,"total":2}}}]}"#,
        #"{"version":1,"results":[{"exam":"a","name":"A","day":"2027-02-20","sections":{"CP":124},"subjects":{}},{"exam":"a","name":"A","day":"2027-02-20","sections":{"CP":124},"subjects":{}}]}"#,
    ]) func aDamagedFileIsRefusedWhole(_ text: String) {
        #expect(throws: ExamScores.ReadError.damaged) { try ExamScores(Data(text.utf8)) }
    }

    /// A version without scores can open a backup that has them only while the tables stay the same.
    @Test func scoresNeededNoMigration() { #expect(Schema.migrator.migrations.last == "v10-timed-sections") }

    @Test func aBackupCountsThemAndSaysWhenItCannotReadThem() throws {
        let folder = try TemporaryDatabase(), store = try SQLiteStudyStore(path: folder.path), work = folder.directory.appending(path: "work")
        func summary(_ name: String) throws -> StudySummary {
            let file = folder.directory.appending(path: name)
            try store.writeBackup(to: file)
            return try StudyBackup(reading: file, in: work).summary
        }
        #expect(try summary("none").scoredExams == 0)
        var scores = ExamScores()
        scores.save(result("a", "2027-01-02", [124]))
        try store.saveSetting(ExamScores.key, scores.data())
        let good = try summary("good")
        #expect(good.scoredExams == 1 && good.unreadable == 0)
        try store.saveSetting(ExamScores.key, Data(#"{"version":9}"#.utf8))
        let newer = try summary("newer")
        #expect(newer.scoredExams == 0 && newer.unreadable == 1)
    }

    @Test func severalSettingsAreSavedOrRemovedTogether() throws {
        let folder = try TemporaryDatabase(), stores: [any StudyStore] = [InMemoryStudyStore(), try SQLiteStudyStore(path: folder.path)]
        for store in stores {
            try store.saveSettings([("a", Data("1".utf8)), ("b", Data("2".utf8))])
            try store.saveSettings([("a", nil), ("b", Data("3".utf8))])
            #expect(try store.setting("a") == nil && store.setting("b") == Data("3".utf8))
        }
    }
}
