import DendriteCore
import Foundation
import Testing
@testable import DendriteStoreSQLite

/// Made-up reports, drawn here in the layout of a course's PDF.
@Suite struct ReportReadingTests {
    private func read(_ change: (inout ReportFixture) -> Void = { _ in }) throws -> ReportReading {
        var fixture = ReportFixture()
        change(&fixture)
        return try ReportPDF.read(fixture.data())
    }
    private func row(_ right: Int?, _ total: Int?) -> ReportReading.Row { .init(right: right, total: total) }

    /// The pieces are in another order each time, and the last column is cut off.
    @Test(arguments: [1, 2, 3, 4] as [UInt64]) func everythingIsFoundByItsPlaceInAnyOrder(_ seed: UInt64) throws {
        let reading = try read { $0.seed = seed }
        #expect(reading.name == "Trial 3" && reading.day == LocalDay("2026-12-06"), "the day it was taken, not printed")
        #expect(reading.total == 496 && reading.scores == [.chemPhys: 121, .cars: 125, .bioBiochem: 126, .psychSoc: 124] && reading.workedOut == .psychSoc)
        #expect(ExamSection.allCases.map { reading.rows[.section($0)] } == [row(22, 59), row(31, 53), row(34, 59), row(28, 59)])
        #expect(ReportPart.areas.map { reading.rows[.area($0)] } == ReportFixture().areas.map { row($0.1, $0.0) })
        #expect([ReportSubject.biology, .biochemistry, .generalChemistry, .organicChemistry, .physics].map { reading.rows[.subject($0)] } == [row(23, 40), row(18, 33), row(9, 21), row(4, 13), row(6, 16)])
        #expect(reading.rows[.psychSoc] == row(29, 61) && reading.rows[.carsSubject] == row(31, 53) && reading.rows[.subject(.psychology)] == nil, "one row isn't split")
        #expect(ReportPart.Skill.allCases.map { reading.rows[.skill($0)] } == ReportFixture().skills.map { row($0.right, $0.total) })
        #expect(ReportPart.Difficulty.allCases.map { reading.rows[.difficulty($0)] } == ReportFixture().difficulty.map { row($0.right, $0.total) })
        #expect(ReportPart.Passage.allCases.map { reading.rows[.passage($0)] } == [44, 32, 105, 49].map { row(nil, $0) }, "the numbers right are only a picture")
        #expect(reading.changes == .init(wrongToRight: 11, rightToWrong: 7, wrongToWrong: 9) && reading.flagged == .init(right: 4, unanswered: 1, wrong: 3))
        #expect(reading.uncertain.isEmpty && reading.check.problems.isEmpty)
    }

    @Test func aScoreIsWorkedOutOnlyFromTheTotalAndTheOtherThree() throws {
        let noTotal = try read { $0.total = nil }
        #expect(noTotal.scores.count == 3 && noTotal.workedOut == nil)
        let two = try read { $0.scores.removeLast() }
        #expect(two.scores == [.chemPhys: 121, .cars: 125] && two.workedOut == nil)
        let all = try read { $0.scores.append(("Psychological, Social", "Foundations", 124)); $0.edge = 800 }
        #expect(all.scores[.psychSoc] == 124 && all.workedOut == nil)
        let impossible = try read { $0.total = 520 }
        #expect(impossible.scores.count == 3 && impossible.workedOut == nil && impossible.uncertain.isSuperset(of: [.total, .score(.cars)]) && impossible.check.problems == [.rest(.psychSoc, 148)])
    }

    @Test func numbersThatDoNotAddUpAreUncertain() throws {
        let areas = try read { $0.areas[4].1 -= 1 }
        #expect(areas.check.doubtful.contains(.row(.area(5))) && !areas.check.doubtful.contains(.row(.difficulty(.low))) && areas.rows[.area(5)] == row(12, 34), "shown as read")
        let passages = try read { $0.passageRight["CARS"] = 30 }
        #expect(passages.uncertain == [.row(.section(.cars))] && passages.passageSums[.cars] == .init(right: 30, total: 53) && passages.passageSums[.chemPhys] == .init(right: 22, total: 59))
        let scores = try read { $0.scores.append(("Psychological, Social", "Foundations", 119)); $0.edge = 800 }
        #expect(scores.check.problems == [.total(sections: 491, total: 496)] && scores.check.doubtful.contains(.total))
    }

    @Test func aNumberCutOffAtTheEdgeIsUncertain() throws {
        func row(_ y: Double, _ texts: String...) -> [ReportWord] { texts.enumerated().map { ReportWord($1, x: 40 + Double($0) * 200, y: y, width: 30, height: 9) } }
        let reading = try #require(ReportReading(pages: [row(740, "Score Report") + row(700, "CARS", "31/53", "Corr") + row(600, "Bio/Biochem", "34/5") + row(500, "Psych/Soc", "28/59", "Correct")]))
        #expect(reading.uncertain == [.row(.section(.bioBiochem))] && reading.rows[.section(.cars)] == .init(right: 31, total: 53))
        #expect(try read { $0.taken = "12/6/20" }.uncertain == [.day], "2026 cut off")
    }

    /// A single number in a bar can be all right, all wrong or all open. Only the color of the bar tells.
    @Test func theColorTellsWhatAShareIs() throws {
        func organic(_ right: Int, open: Int = 0, hasColors: Bool = true) throws -> (row: ReportReading.Row?, isMarked: Bool) {
            let reading = try read { ($0.subjects[3].right, $0.subjects[3].open, $0.hasColors) = (right, open, hasColors) }
            return (reading.rows[.subject(.organicChemistry)], reading.uncertain.contains(.row(.subject(.organicChemistry))))
        }
        #expect(try organic(0).row == row(0, 13) && organic(13).row == row(13, 13) && organic(0, open: 13).row == row(0, 13))
        #expect(try organic(0, open: 1).row?.right != 1 && organic(3, open: 5).row == row(3, 13), "one left open isn't one right")
        #expect(try !organic(0).isMarked && !organic(13).isMarked)
        // Printed without colors, nobody can tell one left open from one right.
        for (right, open) in [(0, 0), (13, 0), (0, 13), (0, 1), (4, 0)] { #expect(try organic(right, open: open, hasColors: false).row == row(nil, 13), "\(right) right, \(open) open") }
    }

    @Test func aBarWithoutAClearColorLeavesTheNumberEmpty() throws {
        // Narrower than the number printed on it.
        #expect(try read { $0.subjects[0].right = 1 }.rows[.subject(.biology)] == row(nil, 40))
        #expect(try read { $0.subjects[0].right = 8 }.rows[.subject(.biology)] == row(8, 40))
        for right in [0, 4, 13] { #expect(try read { $0.subjects[3].right = right; $0.isGray = true }.rows[.subject(.organicChemistry)] == row(nil, 13), "\(right) in gray") }
    }

    /// With the arrows beside the subjects open, so each one's topics are listed below it. Some are called like a subject.
    @Test func openTopicsChangeNothingAboutTheirSubjects() throws {
        func read(inset: Double) throws -> ReportReading {
            try self.read { report in
                report.subjects = report.subjects.flatMap { subject -> [ReportFixture.Row] in
                    let topics: [ReportFixture.Row] = switch subject.label {
                    case "Biology": [.init(label: "Cell Biology", total: 12, right: 3), .init(label: "Biochemistry", total: 7, right: 2)]
                    case "Psychology and Sociology": [.init(label: "Psychology", total: 7, right: 2), .init(label: "Sociology", total: 9, right: 9)]
                    default: [.init(label: "A Topic of \(subject.label)", total: 9, right: 4)]
                    }
                    return [subject] + topics.map { var row = $0; row.inset = inset; return row }
                }
            }
        }
        let closed = try self.read(), open = try read(inset: 12)
        #expect(open.rows == closed.rows && open.check.problems.isEmpty && open.conflicting.isEmpty)
        // Not further in, so nothing tells the two rows apart.
        let flat = try read(inset: 0)
        #expect(flat.rows[.subject(.biochemistry)] == row(nil, nil) && flat.conflicting == [.subject(.biochemistry)])
        #expect(flat.rows.filter { $0.key != .subject(.biochemistry) } == closed.rows.filter { $0.key != .subject(.biochemistry) })
    }

    @Test func aRowThatIsThereTwiceOnceWithoutItsNumberStaysEmpty() throws {
        let reading = try read { $0.subjects[0].right = 1; $0.again = [.init(label: "Biology", total: 40, right: 23)] }
        #expect(reading.rows[.subject(.biology)] == row(nil, 40))
    }

    @Test func aRowThatIsThereTwiceWithOtherNumbersStaysEmpty() throws {
        let biology = ReportPart.subject(.biology), low = ReportPart.difficulty(.low)
        let other = try read { $0.again = [.init(label: "Biology", total: 40, right: 20), .init(label: "Low", total: 44, right: 25)] }
        #expect(other.rows[biology] == row(nil, nil) && other.rows[low] == row(nil, nil) && other.conflicting == [biology, low])
        let same = try read { $0.again = [.init(label: "Biology", total: 40, right: 23), .init(label: "Biology", total: 40, right: 23)] }
        #expect(same.rows[biology] == row(23, 40) && same.conflicting.isEmpty)
        let third = try read { $0.again = [.init(label: "Biology", total: 40, right: 20), .init(label: "Biology", total: 40, right: 23)] }
        #expect(third.rows[biology] == row(nil, nil), "the first isn't back")
        let section = try read { $0.sections.append(.init(label: "CARS", total: 53, right: 30)) }
        #expect(section.rows[.section(.cars)] == row(nil, nil) && section.conflicting == [.section(.cars)] && section.rows[.section(.bioBiochem)] == row(34, 59))
    }

    /// One count under a common name doesn't make a report, and neither does the title.
    @Test func aFileThatOnlyLooksAlikeIsRefused() {
        func file(_ lines: [String]) -> Data {
            ReportFixture.pdf([{ context in for (index, line) in (lines + Array(repeating: "These words only fill the page of another file", count: 9)).enumerated() { ReportFixture.text(line, x: 50, y: 700 - Double(index) * 20, size: 11, in: context) } }])
        }
        let common = ["Biology (40) 57.5%", "Physics (16) 37.5%", "High (72) 40.3%", "Medium (85) 50.6%"], own = ["CARS 31/53 Correct", "Foundational Concept 1 (30) 56.7% 0% 43.3%"]
        for lines in [["CARS 31/53 Correct"], common, ["Score Report"] + common, ["Score Report"] + own, own + ["Bio/Biochem 34/59 Correct"]] { #expect(failure(file(lines)) == .otherKind, "\(lines)") }
        #expect(failure(file(["Score Report"] + own + ["Bio/Biochem 34/59 Correct"])) == nil)
    }

    @Test func theNumberRightHasToGiveTheSameShare() throws {
        func right(_ percent: String, _ total: Int) throws -> Int? {
            let words = ["Foundational", "Concept", "1", "(\(total))", percent, "0%", "\(100 - Double(percent.dropLast())!)%"].enumerated().map { ReportWord($1, x: 40 + Double($0) * 40, y: 300, width: 30, height: 9) }
            let rest = [["Score", "Report"], ["CARS", "31/53", "Correct"], ["Bio/Biochem", "34/59", "Correct"]].enumerated().flatMap { line, texts in texts.enumerated().map { ReportWord($1, x: 40 + Double($0) * 40, y: 500 + Double(line) * 20, width: 30, height: 9) } }
            let reading = try #require(ReportReading(pages: [words + rest]))
            #expect(reading.rows[.area(1)]?.total == total)
            return reading.rows[.area(1)]?.right
        }
        #expect(try right("57.5%", 40) == 23 && right("33.3%", 3) == 1 && right("0%", 7) == 0)
        #expect(try right("57%", 40) == nil && right("50%", 3) == nil)
    }

    private func failure(_ data: Data) -> ReportPDF.Failure? { do { _ = try ReportPDF.read(data); return nil } catch { return error } }

    @Test func otherFilesSayWhy() {
        #expect(failure(Data("no".utf8)) == .notAPDF && failure(Data()) == .notAPDF)
        var locked = ReportFixture()
        locked.password = "secret"
        #expect(failure(locked.data()) == .locked)
        #expect(failure(ReportFixture.pdf([{ $0.fill(CGRect(x: 50, y: 50, width: 300, height: 300)) }])) == .noText)
        let letter = ReportFixture.pdf([{ context in for line in 0..<20 { ReportFixture.text("Dear reader, this letter has a score report of 120 words in it", x: 50, y: 700 - Double(line) * 20, size: 11, in: context) } }])
        #expect(failure(letter) == .otherKind)
        #expect(failure(ReportFixture.pdf(Array(repeating: { ReportFixture.text("Page", x: 50, y: 50, size: 9, in: $0) }, count: ReportPDF.maximumPages + 1))) == .otherKind)
        #expect(failure(Data(count: ReportPDF.maximumBytes + 1)) == .tooLarge)
    }

    @Test func namesAreComparedWithoutSigns() {
        #expect(ExamName("Full Length 1") == ExamName("FL-1") && ExamName("Full Length 1") != ExamName("Full Length 11") && ExamName("–") != ExamName("–"))
    }
}

@Suite struct ExamReportStorageTests {
    private func report(_ id: String, _ day: String, _ counts: [Int: (Int, Int)] = [1: (6, 12)]) -> ExamReport {
        let counts = Dictionary(uniqueKeysWithValues: counts.map { (ReportPart.area($0), ExamResult.Count(right: $1.0, total: $1.1)) })
        return ExamReport(exam: .init(id: id, name: "Trial \(id)", day: LocalDay(day)!), printed: .init(name: "Trial \(id)", day: LocalDay(day)), imported: LocalDay("2027-02-01")!, counts: counts)
    }

    @Test func everyPartReadsBackTheSame() throws {
        var full = report("a", "2027-01-02")
        for (index, part) in ReportPart.all.enumerated() { full.counts[part] = .init(right: index, total: 60) }
        (full.total, full.workedOut, full.changes, full.flagged) = (500, .psychSoc, .init(wrongToRight: 1, rightToWrong: 2, wrongToWrong: 3), .init(right: 1, unanswered: 0, wrong: 2))
        var reports = ExamReports()
        reports.save(full)
        reports.save(report("b", "2026-12-20"))
        let read = try ExamReports(reports.data())
        #expect(read == reports && read.reports.map(\.id) == ["b", "a"])
        #expect(Set(ReportPart.all.map(\.rawValue)).count == ReportPart.all.count && ReportPart.all.allSatisfy { ReportPart(rawValue: $0.rawValue) == $0 })
    }

    @Test func theSameReportIsKnownAfterItsExamWasRenamed() {
        var reports = ExamReports()
        reports.save(report("a", "2027-01-02"))
        reports.update(.init(id: "a", name: "Other", day: LocalDay("2027-01-03")!))
        #expect(reports.same(as: .init(name: "trial A", day: LocalDay("2027-01-02")))?.id == "a")
        #expect(reports.same(as: .init(name: "Trial a", day: LocalDay("2027-01-09"))) == nil && reports.same(as: .init(name: nil, day: nil)) == nil)
        reports.save(report("a", "2027-01-02"))
        #expect(reports.reports.count == 1)
    }

    @Test func aMoveNeedsTenQuestionsOnBoth() {
        var reports = ExamReports()
        reports.save(report("a", "2027-01-02", [1: (4, 10), 2: (3, 9), 3: (5, 10)]))
        reports.save(report("b", "2027-01-16", [1: (6, 12), 2: (6, 12), 3: (4, 9)]))
        #expect(reports.move(1, on: "b")?.before == .init(right: 4, total: 10) && reports.move(1, on: "b")?.exam.id == "a")
        #expect(reports.move(2, on: "b") == nil && reports.move(3, on: "b") == nil && reports.move(1, on: "a") == nil)
    }

    @Test(arguments: [#"{"version":2}"#, #"{"version":7,"reports":[]}"#]) func aNewerFileSaysSo(_ text: String) {
        #expect(throws: ExamReports.ReadError.newerVersion) { try ExamReports(Data(text.utf8)) }
    }
    @Test(arguments: [
        "", "[]", #"{"version":1}"#,
        #"{"version":1,"reports":[{"exam":"a","name":"A","day":"2027-02-30","imported":"2027-02-20","counts":{"area:1":{"right":1,"total":2}}}]}"#,
        #"{"version":1,"reports":[{"exam":"a","name":"A","day":"2027-02-20","imported":"2027-02-20","counts":{"area:11":{"right":1,"total":2}}}]}"#,
        #"{"version":1,"reports":[{"exam":"a","name":"A","day":"2027-02-20","imported":"2027-02-20","counts":{"area:1":{"right":3,"total":2}}}]}"#,
        #"{"version":1,"reports":[{"exam":"a","name":"A","day":"2027-02-20","imported":"2027-02-20","counts":{}}]}"#,
        #"{"version":1,"reports":[{"exam":"a","name":"A","day":"2027-02-20","imported":"2027-02-20","total":900,"counts":{}}]}"#,
    ]) func aDamagedFileIsRefusedWhole(_ text: String) {
        #expect(throws: ExamReports.ReadError.damaged) { try ExamReports(Data(text.utf8)) }
    }

    @Test func aBackupCountsThemAndSaysWhenItCannotReadThem() throws {
        let folder = try TemporaryDatabase(), store = try SQLiteStudyStore(path: folder.path), work = folder.directory.appending(path: "work")
        func summary(_ name: String) throws -> StudySummary {
            let file = folder.directory.appending(path: name)
            try store.writeBackup(to: file)
            return try StudyBackup(reading: file, in: work).summary
        }
        var reports = ExamReports()
        reports.save(report("a", "2027-01-02"))
        try store.saveSetting(ExamReports.key, reports.data())
        let good = try summary("good")
        #expect(good.reports == 1 && good.unreadable == 0)
        try store.saveSetting(ExamReports.key, Data("damaged".utf8))
        let damaged = try summary("damaged")
        #expect(damaged.reports == 0 && damaged.unreadable == 1)
    }
}
