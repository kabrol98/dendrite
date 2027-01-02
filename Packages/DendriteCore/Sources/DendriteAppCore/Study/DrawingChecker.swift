import DendriteCore
import Foundation
#if canImport(PencilKit) && canImport(UIKit)
import PencilKit
import UIKit
#endif

/// What checking a drawing needs from the sign-in and inference code.
@MainActor public protocol DrawingService: AnyObject {
    /// Signed in, with plan use allowed and no sign that the models are too small.
    var canCheckDrawings: Bool { get }
    /// Sends exactly one request and returns the whole reply.
    /// `willSend` runs just before it goes out, and stops it by throwing.
    func checkDrawing(_ check: DrawingCheck, jpeg: Data, willSend: @escaping @MainActor () throws -> Void) async throws -> String
}

/// Sends one drawing when the student taps, and turns the reply into a suggested rating. It saves only that she agreed.
@MainActor public final class DrawingChecker {
    public enum State: Equatable, Sendable {
        case checking, done(DrawingCheck.Reply)
        /// Why there is no suggestion. Rating works as if nothing had been asked.
        case failed(String)
    }

    public static let question = "Send this drawing to ChatGPT?"
    public static let disclosure = "Dendrite will send OpenAI a picture of this drawing, what the card asked for, and Dendrite’s own answer. Nothing else goes with it: no history, scores, dates or other topics. It uses your ChatGPT plan.\n\nThe check can be wrong, so you still give the rating. Each check needs your tap. You’ll be asked this only once."
    private static let consentKey = "drawing.checkConsent"

    private let study: StudyModel
    private let service: any DrawingService
    private let network: Connectivity
    private let limits: Limits
    private let renderInk: @MainActor (Data) -> Data?

    /// The longest waits: until the drawing goes out, then for the answer.
    public struct Limits {
        public var sending = Duration.seconds(10), answer = Duration.seconds(20)

        public init(sending: Duration = .seconds(10), answer: Duration = .seconds(20)) {
            self.sending = sending
            self.answer = answer
        }

        /// In a Debug build, `-slowchecks` leaves minutes to look at a check under way. The fake provider then never answers one.
        public static var standard: Limits {
            #if DEBUG
            if isSlow { return Limits(answer: .seconds(600)) }
            #endif
            return Limits()
        }
        #if DEBUG
        public static var isSlow: Bool { ProcessInfo.processInfo.arguments.contains("-slowchecks") }
        #endif
    }

    public init(
        study: StudyModel,
        service: any DrawingService,
        network: Connectivity,
        limits: Limits = .standard,
        renderInk: @escaping @MainActor (Data) -> Data? = DrawingChecker.defaultRenderInk
    ) {
        (self.study, self.service, self.network, self.limits, self.renderInk) = (study, service, network, limits, renderInk)
    }

    /// Without this the button isn't there.
    public var isOffered: Bool { service.canCheckDrawings && !network.isOffline }
    public var hasConsent: Bool { study.load(Self.consentKey) ?? false }
    public func consent() { study.save(Self.consentKey, true) }

    /// Never tries twice. `.failed` holds one plain line. Returns as soon as there is an answer, time is up or the caller is
    /// cancelled, whatever the request is still waiting for.
    public func check(_ check: DrawingCheck, inkKey: String) async -> State {
        guard hasConsent else { return .failed("Nothing was sent. Rate it yourself.") }
        let generation = study.generation
        // PencilKit reports the last stroke a moment after the pen lifts.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, study.generation == generation else { return .failed(Self.stopped) }
        // What she sees, not what was saved: that can be older if saving failed. A pad that has closed since sends nothing.
        let ink: Data? = if let open = study.openInk[inkKey] { open() } else { study.load(inkKey) }
        guard let data = ink, let jpeg = renderInk(data) else {
            return .failed("Your drawing couldn’t be read, so nothing was sent. Rate it yourself.")
        }
        let (states, state) = AsyncStream<State>.makeStream()
        var isOver = false
        func stop(after limit: Duration, _ line: String) -> Task<Void, any Error> {
            Task {
                try await Task.sleep(for: limit)
                // The sleep can end just before it is cancelled. Then the drawing went out in time.
                try Task.checkCancellation()
                isOver = true
                state.yield(.failed(line))
            }
        }
        // Signing in again and finding the model come first, so the answer's own time starts when the drawing goes out.
        var timer = stop(after: limits.sending, "ChatGPT took too long to reach, so nothing was sent. Rate it yourself.")
        let work = Task {
            do {
                let text = try await service.checkDrawing(check, jpeg: jpeg) { [study, limits] in
                    // Nothing goes out once she was told so, and erased or replaced data never does.
                    guard !isOver, !Task.isCancelled, study.generation == generation else { throw CancellationError() }
                    timer.cancel()
                    timer = stop(after: limits.answer, "The check took too long, so it was stopped. Rate it yourself.")
                }
                state.yield(check.read(text).map(State.done) ?? .failed("ChatGPT’s answer couldn’t be read. Rate it yourself."))
            } catch { state.yield(.failed(Self.line(for: error))) }
        }
        defer {
            work.cancel()
            timer.cancel()
        }
        for await first in states { return first }
        return .failed(Self.stopped)
    }

    public static let stopped = "The check was stopped. Rate it yourself."

    private static func line(for error: any Error) -> String {
        if error is CancellationError { return stopped }
        let failure = error as? Failure
        if failure?.providerError?.rawCode == "subscription_sharing_usage_limit_exceeded" { return "Your ChatGPT plan’s limit is reached. Rate it yourself." }
        return switch failure?.kind {
        case .busy: "ChatGPT is busy with something else you asked. Rate it yourself."
        case .noSuitableModel: "Checking drawings isn’t available with the models your ChatGPT plan offers. Nothing was sent. Rate it yourself."
        case .network: "The iPad couldn’t reach ChatGPT. Rate it yourself."
        case .revoked, .notSignedIn, .noPlanAccess: "ChatGPT isn’t connected any more. Rate it yourself."
        default: "The check didn’t work this time. Rate it yourself."
        }
    }

    public static func defaultRenderInk(_ data: Data) -> Data? {
        #if canImport(PencilKit) && canImport(UIKit)
        guard let drawing = try? PKDrawing(data: data) else { return nil }
        return picture(of: drawing)
        #else
        return nil
        #endif
    }

    #if canImport(PencilKit) && canImport(UIKit)
    /// Only the ink, with a margin, on white. At most 768 pixels on the long side.
    public static func picture(of drawing: PKDrawing) -> Data? {
        guard !drawing.strokes.isEmpty, !drawing.bounds.isEmpty else { return nil }
        let area = drawing.bounds.insetBy(dx: -24, dy: -24)
        let scale = min(2, 768 / max(area.width, area.height))
        func side(_ length: CGFloat) -> CGFloat { min(768, max(1, (length * scale).rounded(.up))) }
        let size = CGSize(width: side(area.width), height: side(area.height))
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
    #endif
}

extension RecallCard {
    /// `nil` for a card that isn't drawn.
    public var drawingCheck: DrawingCheck? {
        switch kind {
        case .sideChain(let acid): DrawingCheck(acid)
        case .groupDrawing(let group): DrawingCheck(group)
        default: nil
        }
    }
}
