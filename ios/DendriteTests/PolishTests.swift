import DendriteCore
import DendriteStoreSQLite
import Foundation
import PencilKit
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Small things a playtest found.
@MainActor struct PolishTests {
    private func canvas(_ strokes: Int) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawing = PKDrawing(strokes: (0..<strokes).map { index in
            let points = (0..<4).map { PKStrokePoint(location: CGPoint(x: $0 * 10, y: index * 10), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
            return PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: points, creationDate: .now))
        })
        return canvas
    }

    @Test func undoTakesBackInkFromAnEarlierVisit() {
        let (ink, canvas) = (InkController(), canvas(2))
        ink.canvas = canvas
        ink.refresh()
        #expect(ink.canUndo && !ink.isEmpty)
        ink.undo()
        #expect(canvas.drawing.strokes.count == 1 && ink.canUndo)
        ink.undo()
        #expect(canvas.drawing.strokes.isEmpty && !ink.canUndo && ink.isEmpty)
    }

    /// The real pad, left and opened again.
    @Test func aReopenedPadOffersUndoAndSavesIt() async throws {
        let clock = StudyClock()
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), now: { clock.now })
        study.save("ink", canvas(2).drawing.dataRepresentation())
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        let ink = InkController()
        window.rootViewController = UIHostingController(rootView: InkCanvas(controller: ink, study: study, key: "ink", isCurrent: { true }, onInk: { _ in }))
        window.makeKeyAndVisible()
        for _ in 0..<40 where ink.canvas == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(ink.canUndo && ink.canvas?.drawing.strokes.count == 2)
        ink.clear()
        #expect(ink.canvas?.drawing.strokes.isEmpty == true)
        ink.undo()
        #expect(ink.canvas?.drawing.strokes.count == 2, "clearing can still be undone")
        ink.undo()
        for _ in 0..<40 where (try saved(study)) != 1 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try saved(study) == 1)
    }

    private func saved(_ study: StudyModel) throws -> Int? {
        let data: Data? = study.load("ink")
        return try data.map { try PKDrawing(data: $0).strokes.count }
    }

    /// A new table must be named before it can be erased without a word.
    @Test func theEraseWarningCoversEveryTable() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        _ = try SQLiteStudyStore(path: path)
        var (db, statement): (OpaquePointer?, OpaquePointer?)
        #expect(sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        defer { sqlite3_close(db) }
        #expect(sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations'", -1, &statement, nil) == SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        var tables: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW { tables.insert(String(cString: sqlite3_column_text(statement, 0))) }
        #expect(tables.count > 10 && Set(EraseWarning.contents.flatMap(\.tables)) == tables)
        for part in EraseWarning.contents { #expect(EraseWarning.text.contains(part.name)) }
    }

    @Test func aWrongAnswerIsCalledWrong() {
        for step in Lesson.allCases.flatMap(\.steps) {
            for option in step.options {
                #expect(option.reply.hasPrefix("Not quite") == (option.id != step.item.keyID), "\(step.id) \(option.id)")
            }
        }
    }

    @Test func theLessonAndItsTopicShareAName() throws {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck())
        let syllabus = try StarterBank(files: []).syllabus
        #expect(Lesson.geneExpression.title == study.title(of: StudyModel.lessonTopic))
        #expect(Lesson.geneExpression.title == syllabus.topics.first { $0.id == StudyModel.lessonTopic }?.name)
    }

    @Test func onlyASavedBackupReadsAsASuccess() async throws {
        let model = BackupModel(study: try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck()))
        #expect(!model.didSave)
        model.finishSaving(saved: true)
        #expect(model.didSave)
        model.finishSaving(saved: false)
        #expect(!model.didSave && model.notice == nil)
    }

    /// The art's left edge is where the text starts, so nothing may be drawn against it.
    @Test(arguments: [CGSize(width: 420, height: 235), CGSize(width: 310, height: 300), CGSize(width: 440, height: 340)])
    func theHeroArtIsNotCutOnTheLeft(_ size: CGSize) throws {
        let renderer = ImageRenderer(content: HeroArt().frame(width: size.width, height: size.height))
        let image = try #require(renderer.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        #expect(stride(from: 0, to: pixels.count, by: image.width * 4).allSatisfy { pixels[$0 + 3] == 0 })
        #expect(pixels.contains { $0 > 0 })
    }
}
