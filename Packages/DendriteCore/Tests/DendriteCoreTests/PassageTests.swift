import Foundation
import Testing
@testable import DendriteCore

private let curriculum = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardized

/// Every JSON file in a curriculum folder. None if the folder is missing.
private func files(in folder: String) throws -> [Data] {
    let folder = curriculum.appending(path: folder)
    guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return [] }
    return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { try Data(contentsOf: $0) }
}

private func replacing(_ old: String, _ new: String, in text: String) -> Data {
    precondition(text.contains(old), old)
    return Data(text.replacingOccurrences(of: old, with: new).utf8)
}

@Suite struct PassageTests {
    private let syllabus: Syllabus

    init() throws { syllabus = try Syllabus(Data(contentsOf: curriculum.appending(path: "syllabus.json"))) }

    private func load(_ old: String = "Made-up", _ new: String = "Made-up", checkingWording: Bool = true) throws -> [Passage] {
        try Passages(syllabus: syllabus, files: [replacing(old, new, in: sample)], checkingWording: checkingWording).passages
    }

    @Test func theShippedFilesLoadEvenWhenThereAreNone() throws {
        #expect(try Passages(syllabus: syllabus, files: []).passages.isEmpty)
        let files = try files(in: "passages")
        #expect(try Passages(syllabus: syllabus, files: files).passages.count == files.count)
    }

    @Test func everythingInTheFileIsRead() throws {
        let passage = try #require(load().first)
        #expect(passage.id == "bb.p.sums" && passage.section == "BB" && passage.title == "Made-up sums" && passage.blocks.count == 4)
        #expect(passage.blocks[0] == .text("Sums rise (Table 1, Figure 1)."))
        guard case .table(let table) = passage.blocks[1], case .chart(let chart) = passage.blocks[2] else { Issue.record("wrong kinds"); return }
        #expect(table.label == "Table 1" && table.columns == ["Group", "Rate (µM/s)"] && table.rows == [["Control", "12"]])
        #expect(chart.style == .line && chart.x.unit == "µM" && chart.y.unit == "" && chart.y.scale == .log)
        #expect(chart.series.map(\.name) == ["Control"] && chart.series[0].points.map(\.error) == [nil, 1] && chart.series[0].points.map(\.x) == [0, 5])
        #expect(passage.questions.map(\.id) == (1...4).map { "bb.p.sums.q\($0)" })
        #expect(passage.questions.map(\.needsPassage) == [false, true, true, true] && passage.questions[0].topicID == "enzymes")
        #expect(passage.questions[0].content.keyID == "c" && passage.questions[0].content.sources.count == 1)
    }

    @Test(arguments: [
        (#""schema_version": 1"#, #""schema_version": 2"#, PassageError.unsupportedVersion),
        ("source-checked", "draft", .notChecked("bb.p.sums")),
        (#""invented""#, #""real""#, .notChecked("bb.p.sums")),
        (#""section": "BB""#, #""section": "CP""#, .badID("bb.p.sums")),
        (#""kind": "text", "text": "More.""#, #""kind": "image", "text": "More.""#, .unknownBlock("bb.p.sums")),
        ("Made-up sums", " ", .badText("bb.p.sums")),
        ("More.", "See https://example.org.", .badText("bb.p.sums")),
        (#""kind": "text", "text": "More.""#, #""kind": "table", "label": "Table 2", "caption": "More", "columns": ["A", "B"], "rows": [["1", "2"]]"#, .badText("bb.p.sums")),
        (#""label": "Table 1""#, #""label": "Table 2""#, .badExhibit("bb.p.sums", "Table 2")),
        (#"[["Control", "12"]]"#, #"[["Control"]]"#, .badExhibit("bb.p.sums", "Table 1")),
        (#"[["Control", "12"]]"#, "[]", .badExhibit("bb.p.sums", "Table 1")),
        (#""style": "line""#, #""style": "bar""#, .badExhibit("bb.p.sums", "Figure 1")),
        (#""unit": "µM", "scale": "linear""#, #""unit": "µM", "scale": "log""#, .badExhibit("bb.p.sums", "Figure 1")),
        (#""unit": "µM", "#, "", .badExhibit("bb.p.sums", "Figure 1")),
        (#""y": 1}"#, #""y": 0}"#, .badExhibit("bb.p.sums", "Figure 1")),
        (#""error": 1"#, #""error": 10"#, .badExhibit("bb.p.sums", "Figure 1")),
        (#""error": 1"#, #""error": -1"#, .badExhibit("bb.p.sums", "Figure 1")),
        (#""x": 5"#, #""x": 0"#, .badExhibit("bb.p.sums", "Figure 1")),
        (#""x": 5"#, #""category": "A""#, .badExhibit("bb.p.sums", "Figure 1")),
        (#""needs_passage": true"#, #""needs_passage": false"#, .badQuestions("bb.p.sums")),
        (#""needs_passage": false, "#, "", .badQuestions("bb.p.sums")),
    ]) func aBrokenPassageIsRejected(_ old: String, _ new: String, _ error: PassageError) {
        #expect(throws: error) { try load(old, new) }
    }

    @Test(arguments: [
        ("bb.p.sums.q2", "bb.p.sums.q1", StarterQuestionError.badID("bb.p.sums.q1")),
        ("bb.p.sums.q2", "bb.p.sums.q0", .badID("bb.p.sums.q0")),
        ("bb.p.sums.q2", "bb.p.sums.q05", .badID("bb.p.sums.q05")),
        ("bb.p.sums.q2", "bb.p.sums.q+5", .badID("bb.p.sums.q+5")),
        ("bb.p.sums.q2", "bb.p.more.q2", .badID("bb.p.more.q2")),
        (#""topic": "enzymes""#, #""topic": "amino_acid_chirality""#, .badTopic("bb.p.sums.q1")),
        (#""topic": "enzymes""#, #""topic": "circuits""#, .badTopic("bb.p.sums.q1")),
        (#""key": "c""#, #""key": "e""#, .badOptions("bb.p.sums.q1")),
        ("Count up.", "The answer is C.", .badText("bb.p.sums.q1")),
        ("What is 2 + 4?", "what is  1 + 4?", .repeatedPrompt("bb.p.sums.q2")),
        ("openstax.org", "example.org", .badSource("os")),
        ("openstax.org", "en.wikipedia.org", .badSource("bb.p.sums.q1")),
    ]) func aBrokenQuestionIsRejected(_ old: String, _ new: String, _ error: StarterQuestionError) {
        #expect(throws: error) { try load(old, new) }
    }

    @Test func aReplacementKeepsThePlaceAndTakesAnUnusedNumber() throws {
        #expect(try load("bb.p.sums.q2", "bb.p.sums.q12")[0].questions.map(\.id) == ["q1", "q12", "q3", "q4"].map { "bb.p.sums." + $0 })
    }

    /// The app goes by this file to know which answers to withdrawn questions were right.
    @Test func theReleasedQuestionsAreReadAndKeepTheirKeys() throws {
        let released = try JSONDecoder().decode([String: ReleasedQuestion].self, from: Data(contentsOf: curriculum.appending(path: "passages_released.json")))
        #expect(released.count >= 728 && released.allSatisfy { Passage.id(ofQuestion: $0.key) != nil && SessionScreen.optionIDs.contains($0.value.key) })
        let shipped = try Passages(syllabus: syllabus, files: files(in: "passages"), checkingWording: false).passages.flatMap(\.questions)
        #expect(shipped.allSatisfy { released[$0.id] == nil || released[$0.id]?.key == $0.content.keyID })
    }

    @Test func aTopicListedInAnotherSectionFitsBoth() throws {
        let chemistry = String(decoding: replacing("bb.p.", "cp.p.", in: sample), as: UTF8.self)
        let file = replacing(#""section": "BB""#, #""section": "CP""#, in: chemistry)
        #expect(try Passages(syllabus: syllabus, files: [file]).passages.first?.section == "CP")
    }

    @Test func barsShareTheirCategories() throws {
        let bars = #""style": "bar", "x": {"label": "Group"}, "y": {"label": "Rate", "unit": "µM/s", "scale": "linear"}, "series": "#
            + #"[{"name": "Day 1", "points": [{"category": "Control", "y": 1}, {"category": "Treated", "y": 2, "error": 1}]},"#
            + #" {"name": "Day 2", "points": [{"category": "Control", "y": 3}, {"category": "Treated", "y": 4}]}]}"#
        let start = sample.range(of: #""style": "line""#)!.lowerBound, end = sample.range(of: #"]}]}"#, range: start..<sample.endIndex)!.upperBound
        let text = sample.replacingCharacters(in: start..<end, with: bars)
        func load(_ text: Data) throws -> [Passage] { try Passages(syllabus: syllabus, files: [text]).passages }
        guard case .chart(let chart) = try #require(load(Data(text.utf8)).first).blocks[2] else { Issue.record("not a chart"); return }
        #expect(chart.x.scale == nil && chart.series[1].points.map(\.category) == ["Control", "Treated"])
        #expect(throws: PassageError.badExhibit("bb.p.sums", "Figure 1")) { try load(replacing(#""Treated", "y": 4"#, #""Other", "y": 4"#, in: text)) }
        #expect(throws: PassageError.badExhibit("bb.p.sums", "Figure 1")) { try load(replacing(#""µM/s", "scale": "linear""#, #""µM/s", "scale": "log""#, in: text)) }
    }

    @Test func theQuickLoadSkipsOnlyWording() throws {
        #expect(try load(checkingWording: false) == load() && load("Count up.", "The answer is C.", checkingWording: false).count == 1)
        #expect(throws: PassageError.badText("bb.p.sums")) { try load("More.", " ", checkingWording: false) }
        #expect(throws: StarterQuestionError.badOptions("bb.p.sums.q1")) { try load(#""key": "c""#, #""key": "e""#, checkingWording: false) }
    }

    @Test func twoPassagesCannotShareAnID() {
        #expect(throws: PassageError.badID("bb.p.sums")) { try Passages(syllabus: syllabus, files: [Data(sample.utf8), Data(sample.utf8)]) }
    }

    private let sample = #"""
        {"schema_version": 1, "content_status": "source-checked", "id": "bb.p.sums", "section": "BB", "title": "Made-up sums", "data": "invented",
         "sources": [{"id": "os", "title": "Adding", "url": "https://openstax.org/books/made-up/pages/1"}],
         "blocks": [
          {"kind": "text", "text": "Sums rise (Table 1, Figure 1)."},
          {"kind": "table", "label": "Table 1", "caption": "Sums", "columns": ["Group", "Rate (µM/s)"], "rows": [["Control", "12"]]},
          {"kind": "chart", "label": "Figure 1", "caption": "Sums", "style": "line", "x": {"label": "Dose", "unit": "µM", "scale": "linear"},
           "y": {"label": "pH", "unit": "", "scale": "log"}, "series": [{"name": "Control", "points": [{"x": 0, "y": 1}, {"x": 5, "y": 10, "error": 1}]}]},
          {"kind": "text", "text": "More."}],
         "questions": [
        """# + (1...4).map { n in
            #"{"id": "bb.p.sums.q\#(n)", "topic": "enzymes", "subtopic": "Adding", "needs_passage": \#(n > 1), "prompt": "What is \#(n) + 4?","#
                + #" "options": {"a": "1", "b": "2", "c": "\#(n + 4)", "d": "20"}, "key": "c", "hint": "Count up.", "explanation": "Add them.", "sources": ["os"]}"#
        }.joined(separator: ",\n") + "]}"
}

@Suite struct StudyIdeaTests {
    private let library: CardLibrary

    /// One broad topic, one narrower one and another category, with a card on each of the first two.
    init() throws {
        library = try CardLibrary(syllabus: syllabusJSON(), cardFiles: [Data(#"""
            {"schema_version": 1, "category": "1A", "sources": [{"id": "s", "title": "S", "url": "https://example.org/a"}], "drawings_needed": [], "cards": [
             {"id": "1a.broad", "topic": "enzymes", "kind": "reveal", "prompt": "P", "answer": "A", "explanation": "E", "sources": ["s"]},
             {"id": "1a.narrow", "topic": "kinetics", "kind": "reveal", "prompt": "P", "answer": "A", "explanation": "E", "sources": ["s"]}]}
            """#.utf8)])
    }

    private let questions = [sum("1a.q.one", topic: "enzymes"), sum("1a.q.two", topic: "enzymes"), sum("2a.q.cell", topic: "cells")]

    private func load(_ old: String = "one_thing", _ new: String = "one_thing") throws -> StudyIdeas {
        try StudyIdeas(library: library, questions: questions, files: [replacing(old, new, in: sample)])
    }

    @Test func theShippedFilesLoadEvenWhenThereAreNone() throws {
        let library = try loadLibrary()
        let questions = try StarterQuestions(syllabus: library.syllabus, files: files(in: "questions"), checkingWording: false).questions
        let none = try StudyIdeas(library: library, questions: questions, files: [])
        #expect(none.ideas.isEmpty && none.idea(for: questions[0].id) == nil && none.questions(for: "enzymes.x").isEmpty)
        _ = try StudyIdeas(library: library, questions: questions, files: files(in: "ideas"))
    }

    @Test func ideasAreFoundBothWays() throws {
        let ideas = try load()
        let idea = try #require(ideas.idea(for: "1a.q.one"))
        #expect(idea == StudyIdea(id: "enzymes.one_thing", topicID: "enzymes", name: "One", mixUp: "Thinks it is two"))
        #expect(ideas.idea(for: "1a.broad") == idea && ideas.idea(for: "1a.narrow")?.id == "enzymes.two" && ideas.idea(for: "2a.q.cell") == nil)
        #expect(ideas.questions(for: idea.id).map(\.id) == ["1a.q.one", "1a.q.two"] && ideas.questions(for: "enzymes.two").isEmpty)
        #expect(ideas.ideas.map(\.id) == ["enzymes.one_thing", "enzymes.two", "enzymes.three"])
    }

    @Test(arguments: [
        (#""schema_version": 1"#, #""schema_version": 2"#, StudyIdeaError.unsupportedVersion),
        (#""category": "1A""#, #""category": "9Z""#, .badCategory("9Z")),
        (#"{"enzymes": ["#, #"{"kinetics": ["#, .badTopic("kinetics")),
        (#"{"enzymes": ["#, #"{"cells": ["#, .badTopic("cells")),
        (#", {"id": "three", "name": "Three", "mix_up": "Thinks it is four"}"#, "", .badTopic("enzymes")),
        (#""id": "three""#, #""id": "two""#, .badIdea("enzymes.two")),
        ("Thinks it is four", " ", .badIdea("enzymes.three")),
        ("1a.q.two", "1a.q.gone", .badTag("1a.q.gone")),
        (#""1a.narrow": "enzymes.two""#, #""1a.narrow": "enzymes.four""#, .badTag("1a.narrow")),
        (#", "1a.q.two": "enzymes.one_thing""#, "", .untagged("1a.q.two")),
        (#", "1a.narrow": "enzymes.two""#, "", .untagged("1a.narrow")),
    ]) func aBrokenFileIsRejected(_ old: String, _ new: String, _ error: StudyIdeaError) {
        #expect(throws: error) { try load(old, new) }
    }

    @Test func twoFilesForOneCategoryAreRejected() {
        #expect(throws: StudyIdeaError.badCategory("1A")) {
            try StudyIdeas(library: library, questions: questions, files: [Data(sample.utf8), Data(sample.utf8)])
        }
    }

    private let sample = #"""
        {"schema_version": 1, "category": "1A",
         "topics": {"enzymes": [{"id": "one_thing", "name": "One", "mix_up": "Thinks it is two"}, {"id": "two", "name": "Two", "mix_up": "Thinks it is three"}, {"id": "three", "name": "Three", "mix_up": "Thinks it is four"}]},
         "questions": {"1a.q.one": "enzymes.one_thing", "1a.q.two": "enzymes.one_thing"},
         "cards": {"1a.broad": "enzymes.one_thing", "1a.narrow": "enzymes.two"}}
        """#
}
