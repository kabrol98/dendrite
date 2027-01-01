import PencilKit
import SwiftUI

/// A dotted scratchpad for Apple Pencil or touch. Ink is saved on this iPad under `key`. Only `DrawingChecker` ever sends any, when the student asks.
struct InkPad: View {
    let study: StudyModel
    let key: String
    var height = 240.0
    /// Whether the ink still belongs to this pad's work. PencilKit can report changes after the pad has been replaced.
    var isCurrent: () -> Bool = { true }
    /// Hears `true` as soon as a stroke starts, then whether there is ink after every change.
    var onInk: (Bool) -> Void = { _ in }
    @State private var ink = InkController()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InkCanvas(controller: ink, study: study, key: key, isCurrent: isCurrent, onInk: onInk)
                .id(key)
                .frame(height: height)
                .background {
                    Canvas { context, size in
                        for x in stride(from: 9.0, to: size.width, by: 17) {
                            for y in stride(from: 9.0, to: size.height, by: 17) {
                                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.8, height: 1.8)), with: .color(Color(hex: 0xD5D8CE)))
                            }
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line) }
                .accessibilityLabel("Drawing area")
                .accessibilityValue(ink.isEmpty ? "Empty" : "Has ink")
            Flow {
                Button("Undo", systemImage: "arrow.uturn.backward") { ink.undo() }.disabled(!ink.canUndo)
                Button("Clear ink", systemImage: "trash") { ink.clear() }.disabled(ink.isEmpty)
            }
            .buttonStyle(.quiet)
        }
    }
}

@MainActor @Observable
final class InkController {
    var isEmpty = true
    var canUndo = false
    weak var canvas: PKCanvasView?

    func refresh() {
        guard let canvas else { return }
        isEmpty = canvas.drawing.strokes.isEmpty
        canUndo = !isEmpty || canvas.undoManager?.canUndo == true
    }

    /// Ink from an earlier visit has no undo history, so its last stroke goes instead.
    func undo() {
        guard let canvas else { return }
        if let history = canvas.undoManager, history.canUndo { history.undo() } else if !canvas.drawing.strokes.isEmpty { canvas.drawing.strokes.removeLast() }
        refresh()
    }

    /// Can be undone.
    func clear() {
        guard let canvas else { return }
        let old = canvas.drawing
        canvas.undoManager?.registerUndo(withTarget: canvas) { canvas in MainActor.assumeIsolated { canvas.drawing = old } }
        canvas.drawing = PKDrawing()
    }
}

/// Zooms out when saved ink reaches past the pad, such as after rotating to a narrower layout, so none is hidden.
private final class FittingCanvas: PKCanvasView {
    private var fitted = CGSize.zero
    /// Its own, so Undo never reaches typing elsewhere or a pad that has been replaced.
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    /// Runs when it comes on screen.
    var onShown: () -> Void = {}

    /// Follows "Only Draw with Apple Pencil" in Settings. When it is on, fingers scroll the page. When it is off, they draw.
    /// The `.default` policy does not do this: without a tool picker it ignores fingers.
    func followDrawingSetting() {
        drawingPolicy = UIPencilInteraction.prefersPencilOnlyDrawing ? .pencilOnly : .anyInput
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: UIApplication.didBecomeActiveNotification, object: nil)
        guard window != nil else { return }
        onShown()
        followDrawingSetting()
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func becameActive() { followDrawingSetting() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != fitted, bounds.width > 0, bounds.height > 0 else { return }
        fitted = bounds.size
        let ink = drawing.bounds
        let scale = drawing.strokes.isEmpty ? 1 : max(0.25, min(1, bounds.width / (ink.maxX + 4), bounds.height / (ink.maxY + 4)))
        minimumZoomScale = scale
        maximumZoomScale = scale
        zoomScale = scale
        contentSize = bounds.size
        contentOffset = .zero
    }
}

struct InkCanvas: UIViewRepresentable {
    let controller: InkController
    let study: StudyModel
    let key: String
    let isCurrent: () -> Bool
    let onInk: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(controller, study, key, isCurrent, onInk) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = FittingCanvas()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.followDrawingSetting()
        canvas.isScrollEnabled = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.tool = PKInkingTool(.pen, color: UIColor(Color.evergreen), width: 4)
        if let data: Data = study.load(key), let saved = try? PKDrawing(data: data) { canvas.drawing = saved }
        canvas.delegate = context.coordinator
        // Only once it shows: as the card changes, SwiftUI can also make a pad for it that it drops right away.
        canvas.onShown = { [weak canvas] in if let canvas { Self.note(canvas, study, key) } }
        if isCurrent() { onInk(!canvas.drawing.strokes.isEmpty) }
        let controller = controller
        Task { @MainActor in
            controller.canvas = canvas
            controller.refresh()
        }
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {}

    /// The pad to send from, if she asks.
    fileprivate static func note(_ canvas: PKCanvasView, _ study: StudyModel, _ key: String) {
        study.openInk[key] = { [weak canvas] in canvas?.drawing.dataRepresentation() }
    }

    @MainActor final class Coordinator: NSObject, PKCanvasViewDelegate {
        private let controller: InkController
        private let study: StudyModel
        private let key: String
        private let generation: Int
        private let isCurrent: () -> Bool
        private let onInk: (Bool) -> Void

        init(_ controller: InkController, _ study: StudyModel, _ key: String, _ isCurrent: @escaping () -> Bool, _ onInk: @escaping (Bool) -> Void) {
            self.controller = controller
            self.study = study
            self.key = key
            self.isCurrent = isCurrent
            self.onInk = onInk
            generation = study.generation
        }

        func canvasViewDidBeginUsingTool(_ canvas: PKCanvasView) { if isCurrent() { onInk(true) } }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            // PencilKit reports a stroke a moment after the pen lifts, which can be just after a rating cleared the ink.
            guard isCurrent() else { return }
            InkCanvas.note(canvas, study, key)
            let empty = canvas.drawing.strokes.isEmpty
            onInk(!empty)
            // PencilKit can report a stroke late, after all data was erased or restored.
            if study.generation == generation { study.save(key, empty ? nil : canvas.drawing.dataRepresentation()) }
            controller.refresh()
        }
    }
}
