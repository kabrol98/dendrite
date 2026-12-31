import DendriteCore
import Foundation

/// What the session screens need from the sign-in and inference code.
@MainActor protocol SessionService: AnyObject {
    /// Makes one source-checked session with two generation requests, or one if the draft is already unusable.
    /// Never retries. Cancel the calling task to stop. Throws `SessionFailure`, or `CancellationError` when cancelled.
    func makeSession(_ request: SessionRequest, onStage: @escaping @MainActor (SessionStage) -> Void) async throws -> StudySession
}

enum SessionStage: Equatable, Sendable { case drafting, checking }

enum SessionFailure: Error, Equatable {
    case usageLimit
    /// The plan, workspace or model does not allow web search.
    case searchUnavailable
    /// The response finished without a completed search, or without a page from an allowed site.
    case noSources
    case refused, incomplete, interrupted, malformed
    case tooFewQuestions(kept: Int, needed: Int)
    /// Anything else, such as being offline or signed out.
    case request(Failure)

    init(_ failure: Failure) {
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

    var message: String {
        switch self {
        case .usageLimit: "A plan or app usage limit was reached. Check Manage usage. There is no paid fallback."
        case .searchUnavailable: "Web search is not available with this account or model, so no session was made. Sessions are never made without sources."
        case .noSources: "The search returned no usable sources, so no session was made."
        case .refused: "The model declined to write this session. Try a different topic."
        case .incomplete: "The provider ended the response before the session was complete. Nothing was retried."
        case .interrupted: "The response stopped early, so no session was made. Nothing was retried."
        case .malformed: "The response was not in the expected format, so no session was made."
        case .tooFewQuestions(let kept, let needed): "Only \(kept) questions passed the checks, and this length needs at least \(needed). No session was made."
        case .request(let failure): failure.message
        }
    }
}

struct SessionGenerator: Sendable {
    let inference: InferenceClient
    var now: @Sendable () -> Date = { .now }

    func make(_ request: SessionRequest, model: String, onStage: @MainActor (SessionStage) -> Void) async throws -> StudySession {
        await onStage(.drafting)
        let (draft, draftPages): (SessionDraft, _) = try await send(.draft(request), model: model)
        var random = SystemRandomNumberGenerator()
        let screen = SessionScreen(draft, returned: draftPages, using: &random)
        // Too few already, so a second request would only use up the plan.
        try require(screen.candidates.count, for: request.length)

        await onStage(.checking)
        let (check, checkPages): (SessionCheck, _) = try await send(.check(screen.checkQuestions), model: model)
        let (questions, dropped) = screen.confirmed(by: check, returned: checkPages)
        try require(questions.count, for: request.length)
        return StudySession(
            id: UUID().uuidString, created: now(), request: request, primer: screen.primer,
            questions: Array(questions.prefix(request.length.questions)), dropped: dropped)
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
        do { reply = try await inference.generate(.session(prompt), model: model) { _ in } } catch let failure as Failure {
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
