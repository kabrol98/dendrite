import DendriteCore
import Foundation

/// What question top-ups need from the sign-in and inference code.
@MainActor public protocol SessionService: AnyObject {
    /// Makes one source-checked session with three generation requests, or fewer if too few questions are left before the last.
    /// Never retries. Cancel the calling task to stop. Throws `SessionFailure`, or `CancellationError` when cancelled.
    func makeSession(_ request: SessionRequest, onStage: @escaping @MainActor (SessionStage) -> Void) async throws -> StudySession
}

public enum SessionStage: Equatable, Sendable { case drafting, checking, reviewing }

public enum SessionFailure: Error, Equatable {
    case usageLimit
    /// The plan, workspace or model does not allow web search.
    case searchUnavailable
    /// The response finished without a completed search, or without a page from an allowed site.
    case noSources
    case refused, incomplete, interrupted, malformed
    case tooFewQuestions(kept: Int, needed: Int)
    /// Anything else, such as being offline or signed out.
    case request(Failure)

    public init(_ failure: Failure) {
        self = switch failure.kind {
        case .provider(let error) where error.rawCode == "subscription_sharing_usage_limit_exceeded": .usageLimit
        case .provider(let error) where (error.status == 400 || error.rawCode == "subscription_sharing_unsupported_capability")
            && ["tools", "tool", "include"].contains(error.param?.description): .searchUnavailable
        case .refused: .refused
        case .incomplete: .incomplete
        case .interrupted: .interrupted
        case .malformed: .malformed
        default: .request(failure)
        }
    }
}

public struct SessionGenerator: Sendable {
    public let inference: InferenceClient
    /// Runs before each request, and stops by throwing.
    public var willSend: @MainActor @Sendable () throws -> Void = {}

    public func make(_ request: SessionRequest, model: String, onStage: @MainActor (SessionStage) -> Void) async throws -> StudySession {
        await onStage(.drafting)
        let (draft, draftPages): (SessionDraft, _) = try await send(.draft(request), model: model)
        var random = SystemRandomNumberGenerator()
        let screen = SessionScreen(draft, for: request, returned: draftPages, using: &random)
        // Too few already, so a second request would only use up the plan.
        try require(screen.candidates.count, for: request.length)

        await onStage(.checking)
        let (check, checkPages): (SessionCheck, _) = try await send(.check(screen.checkQuestions), model: model)
        let (agreed, dropped) = screen.confirmed(by: check, returned: checkPages)
        try require(agreed.count, for: request.length)

        // Only now, so the second pass had to find the answers by itself.
        await onStage(.reviewing)
        let (review, reviewPages): (SessionReview, _) = try await send(.review(SessionScreen.reviewQuestions(agreed)), model: model)
        let (questions, rejected) = SessionScreen.approved(agreed, by: review, returned: reviewPages)
        try require(questions.count, for: request.length)
        return StudySession(request: request, questions: request.pick(questions), dropped: dropped + rejected)
    }

    private func require(_ kept: Int, for length: SessionLength) throws {
        guard kept >= length.minimum else {
            inference.log.info(.stream, "too few session questions passed the checks", count: kept)
            throw SessionFailure.tooFewQuestions(kept: kept, needed: length.minimum)
        }
    }

    /// Sends one request and returns its decoded answer with the pages the provider says it found.
    private func send<Answer: Decodable>(_ prompt: SessionPrompt, model: String) async throws -> (Answer, [String]) {
        let reply: ModelReply
        do {
            // Before the sign-in may be renewed too.
            try await willSend()
            reply = try await inference.generate(.session(prompt), model: model, willSend: willSend) { _ in }
        } catch let failure as Failure {
            inference.log.fail(failure)
            throw SessionFailure(failure)
        }
        guard !reply.refused else {
            let failure = Failure(.stream, .refused)
            inference.log.fail(failure)
            throw SessionFailure(failure)
        }
        try Task.checkCancellation()
        guard reply.searches > 0, reply.pages.contains(where: { SourcePolicy.canonical($0) != nil }) else {
            inference.log.info(.stream, "session response had no usable search results", count: reply.searches)
            throw SessionFailure.noSources
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(reply.text.utf8)) else {
            let failure = Failure(.stream, .malformed)
            inference.log.fail(failure)
            throw SessionFailure(failure)
        }
        return (answer, reply.pages)
    }
}
