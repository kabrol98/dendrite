import DendriteCore
import Foundation
import PencilKit

/// What checking a drawing needs from the sign-in and inference code.
@MainActor protocol DrawingService: AnyObject {
    /// Signed in, with plan use allowed.
    var canCheckDrawings: Bool { get }
    /// Sends exactly one request and returns the whole reply.
    func checkDrawing(_ check: DrawingCheck, jpeg: Data) async throws -> String
}

/// Sends one drawing when the student taps, and turns the reply into a suggested rating. It saves only that she agreed.
@MainActor final class DrawingChecker {
    enum State: Equatable {
        case checking, done(DrawingCheck.Reply)
        /// Why there is no suggestion. Rating works as if nothing had been asked.
        case failed(String)
    }

    static let question = "Send this drawing to ChatGPT?"
    static let disclosure = "Dendrite will send OpenAI a picture of this drawing, what the card asked for, and Dendrite’s own answer. Nothing else goes with it: no history, scores, dates or other topics. It uses your ChatGPT plan.\n\nThe check can be wrong, so you still give the rating. Each check needs your tap. You’ll be asked this only once."
    private static let consentKey = "drawing.checkConsent"

    private let study: StudyModel
    private let service: any DrawingService
    private let network: Connectivity
    private let limit: Duration

    init(study: StudyModel, service: any DrawingService, network: Connectivity, limit: Duration = .seconds(10)) {
        (self.study, self.service, self.network, self.limit) = (study, service, network, limit)
    }

    /// Without this the button isn't there.
    var isOffered: Bool { service.canCheckDrawings && !network.isOffline }
    var hasConsent: Bool { study.load(Self.consentKey) ?? false }
    func consent() { study.save(Self.consentKey, true) }

    /// Never tries twice. `.failed` holds one plain line.
    func check(_ check: DrawingCheck, inkKey: String) async -> State {
        guard hasConsent else { return .failed("Nothing was sent. Rate it yourself.") }
        // PencilKit reports the last stroke a moment after the pen lifts.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, let data: Data = study.load(inkKey), let drawing = try? PKDrawing(data: data), let jpeg = Self.picture(of: drawing) else {
            return .failed("Your drawing couldn’t be read, so nothing was sent. Rate it yourself.")
        }
        var isLate = false
        let work = Task { try await service.checkDrawing(check, jpeg: jpeg) }
        let timer = Task {
            try await Task.sleep(for: limit)
            isLate = true
            work.cancel()
        }
        defer { timer.cancel() }
        do {
            let text = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard !isLate else { return .failed(Self.late) }
            return check.read(text).map(State.done) ?? .failed("ChatGPT’s answer couldn’t be read. Rate it yourself.")
        } catch {
            return .failed(isLate ? Self.late : Self.line(for: error))
        }
    }

    private static let late = "The check took too long, so it was stopped. Rate it yourself."

    private static func line(for error: any Error) -> String {
        let failure = error as? Failure
        if failure?.providerError?.rawCode == "subscription_sharing_usage_limit_exceeded" { return "Your ChatGPT plan’s limit is reached. Rate it yourself." }
        return switch failure?.kind {
        case .busy: "ChatGPT is busy with something else you asked. Rate it yourself."
        case .network: "The iPad couldn’t reach ChatGPT. Rate it yourself."
        case .revoked, .notSignedIn, .noPlanAccess: "ChatGPT isn’t connected any more. Rate it yourself."
        default: "The check didn’t work this time. Rate it yourself."
        }
    }

    /// Only the ink, with a margin, on white. At most 768 pixels on the long side.
    static func picture(of drawing: PKDrawing) -> Data? {
        guard !drawing.strokes.isEmpty, !drawing.bounds.isEmpty else { return nil }
        let area = drawing.bounds.insetBy(dx: -24, dy: -24)
        let scale = min(2, 768 / max(area.width, area.height))
        let size = CGSize(width: (area.width * scale).rounded(.up), height: (area.height * scale).rounded(.up))
        // In dark mode PencilKit would draw dark ink light.
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { ink = drawing.image(from: area, scale: scale) }
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ink.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

extension RecallCard {
    /// `nil` for a card that isn't drawn.
    var drawingCheck: DrawingCheck? {
        switch kind {
        case .sideChain(let acid): DrawingCheck(acid)
        case .groupDrawing(let group): DrawingCheck(group)
        default: nil
        }
    }
}
