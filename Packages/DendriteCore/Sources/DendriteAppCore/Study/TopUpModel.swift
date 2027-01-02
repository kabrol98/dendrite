import DendriteCore
import Foundation
import Observation

/// Adds questions written with the student's ChatGPT plan to topics that need them. It starts at most one batch each time
/// something happens, such as opening the app or finishing a session, and nothing else waits for it.
@MainActor @Observable
public final class TopUpModel {
    public static var dailyQuestions: Int { TopUpRecord.maximumBatches * TopUpPlan.batch.questions }

    /// What went wrong last. Forgotten on relaunch.
    public enum Problem { case offline, stopped, rejected }

    private let study: StudyModel
    private let practice: PracticeModel
    private let account: AppModel
    private let ledger: TopUpLedger
    @ObservationIgnored private let generation: Int
    /// The topic questions are being written for.
    public private(set) var writing: String?
    public private(set) var problem: Problem?
    @ObservationIgnored public private(set) var task: Task<Void, Never>?
    /// Turned on again while the last batch was still stopping.
    @ObservationIgnored private var startsAgain = false

    public init(study: StudyModel, practice: PracticeModel, account: AppModel) {
        (self.study, self.practice, self.account, ledger) = (study, practice, account, study.topUps)
        generation = study.generation
        // Holds no screens, so it still works while they are being replaced.
        account.onUsageLimit = { [ledger, now = study.now] in ledger.note { $0.pause(for: .usageLimit, now()) } }
        account.isInTimedSection = { [weak practice] in practice?.isInTimedSection ?? false }
        // Signing in again, perhaps with another account, must not start anything by itself.
        account.onSignOut = { [ledger] in ledger.note { $0.turnOff() } }
        settle()
    }

    public var isOn: Bool { ledger.record.isOn }

    // MARK: What the screens show

    /// One plain sentence, or `nil` while the switch is off.
    public var status: String? {
        guard isOn else { return nil }
        let (record, now) = (ledger.record, study.now())
        switch account.connection {
        case .signedOut: return "Connect ChatGPT in Profile to get new questions. The ones you have work without it."
        case .signedIn(plan: false): return "Allow plan use in Profile to get new questions. The ones you have work without it."
        case .unreadable: return "Your ChatGPT sign-in couldn’t be read. Connect again in Profile. The questions you have still work."
        case .signedIn(plan: true): break
        }
        if let writing { return "Writing questions on \(practice.name(of: writing)). You can keep studying." }
        switch record.pause(now) {
        case .usageLimit: return "A ChatGPT usage limit was reached. Dendrite will wait a day before it tries again. The questions you have still work."
        case .unavailable: return "ChatGPT can’t write questions with this account right now. Dendrite will wait a day before it tries again."
        case .unreadable: return "Dendrite couldn’t read how many questions it added lately, so it will wait a day before it adds more. The questions you have still work."
        case nil: break
        }
        if let held = record.held {
            let count = "\(held.questions.count) new \(held.questions.count == 1 ? "question is" : "questions are") ready."
            return count + (practice.isIdle ? " They couldn’t be saved yet. Dendrite will try again later." : " They’ll be added when you finish your session and close its report.")
        }
        if ledger.isStuck { return "The iPad couldn’t save Dendrite’s limits, so no more questions will be added until you reopen the app. Check that it has free storage." }
        let sum = record.added(now), added = "\(sum) new \(sum == 1 ? "question" : "questions") added in the last 24 hours."
        if record.count(now) >= TopUpRecord.maximumBatches { return (sum == 0 ? "No new questions were added in the last 24 hours." : added) + " That’s the limit for now." }
        switch problem {
        case .offline: return "The iPad is offline, so no new questions were added. The ones you have still work."
        case .stopped: return "The last try stopped early, so nothing was added. Dendrite will try again later."
        case .rejected: return "The last questions didn’t pass the checks, so none were added. Dendrite will try again later."
        case nil: break
        }
        if sum > 0 { return added }
        guard let plan else { return nil }
        if plan.reasons.isEmpty { return "Nothing to add yet. New questions follow the topics you practice and the lessons you log." }
        return plan.topicIDs.isEmpty ? "Your topics have enough questions for now." : "New questions will be added while you use Dendrite."
    }

    public var isAtLimit: Bool { isOn && ledger.record.pause(study.now()) == .usageLimit }

    /// `nil` if the shipped topics could not be read.
    private var plan: TopUpPlan? {
        guard let syllabus = study.starter?.syllabus else { return nil }
        let names = Dictionary(uniqueKeysWithValues: study.curriculum.topics.map { ($0.id, $0.aliases) })
        let lessons = study.lessons.compactMap { lesson in
            syllabus.broadTopic(of: lesson.topicID, names: names[lesson.topicID] ?? []).map { (topicID: $0.id, at: lesson.occurred) }
        }
        return TopUpPlan(bank: practice.bank, syllabus: syllabus, lessons: lessons, now: study.now())
    }

    // MARK: The switch

    public func setOn(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        // Turning off stops the batch even if the iPad cannot save the switch.
        if !isOn { task?.cancel() }
        startsAgain = isOn && task != nil
        guard ledger.save({ if isOn { $0.isOn = true } else { $0.turnOff() } }) else { (study.saveFailed, startsAgain) = (true, false); return }
        if isOn { run() }
    }

    // MARK: Adding questions

    /// Starts one batch if the switch, the account, the limits and a topic all allow it. Safe to call at any time.
    public func run() {
        guard study.generation == generation else { return }
        settle()
        addHeld()
        guard isOn, account.connection == .signedIn(plan: true) else { task?.cancel(); return }
        // Nothing starts during a timed section, or without knowing which questions there are already.
        guard !practice.isInTimedSection, !practice.isUnreadable else { return }
        let now = study.now(), record = ledger.record
        guard task == nil, account.activity == nil, !account.isMakingSession, !ledger.isStuck, record.canStart(now),
            let syllabus = study.starter?.syllabus, let topicID = plan?.topicIDs.first(where: { !record.hasFailed($0, now) }),
            let request = SessionRequest(
                topicID: topicID, syllabus: syllabus, cards: study.factCards?.cards(topicID: topicID) ?? [],
                bank: practice.bank.record, length: TopUpPlan.batch)
        else { return }
        // Counted before anything is sent, so closing the app cannot lead to more than the limit.
        let id = UUID().uuidString
        guard ledger.save({ $0.start(id, now) }) else { return }
        (writing, problem) = (topicID, nil)
        task = Task {
            await write(request, id)
            (writing, task) = (nil, nil)
            if startsAgain { startsAgain = false; run() }
        }
    }

    /// Adds questions that waited for a session or its report to close.
    public func addHeld() {
        guard study.generation == generation, practice.isIdle, !practice.isUnreadable, let held = ledger.record.held else { return }
        do {
            // The app may have closed after adding them and before noting it.
            let isKnown = held.questions.contains { practice.bank.question($0.id) != nil }
            let count = isKnown ? held.questions.count : try practice.add(held.questions, topicID: held.topicID)
            problem = nil
            ledger.note { $0.held = nil; $0.finish(held.batchID, added: count) }
        } catch is StudyStoreError {
            // They can never be added, so waiting would stop every later batch.
            problem = .rejected
            ledger.note { $0.held = nil }
        } catch {
            // Usually a full iPad. The student did not start this, so there is no alert, and it tries again later.
        }
    }

    /// The screens are going away.
    public func cancel() {
        startsAgain = false
        task?.cancel()
    }

    private func write(_ request: SessionRequest, _ id: String) async {
        let answers = account.responseCount
        do {
            let session = try await account.makeSession(request) { _ in }
            try Task.checkCancellation()
            // Erased, restored or disconnected in the meantime.
            guard study.generation == generation, isOn else { ledger.note { $0.finish(id) }; return }
            ledger.note {
                $0.finish(id)
                $0.held = .init(batchID: id, topicID: request.topicID, questions: session.questions)
            }
            addHeld()
        } catch is CancellationError {
            // Turned off, disconnected or stopped by a limit. It stays counted, but nothing went wrong.
            ledger.note { $0.finish(id) }
        } catch let failure as SessionFailure {
            let now = study.now()
            switch failure {
            // The account has noted the limit already.
            case .usageLimit: ledger.note { $0.finish(id) }
            case .searchUnavailable: ledger.note { $0.finish(id); $0.pause(for: .unavailable, now) }
            case .noSources, .refused, .incomplete, .malformed, .tooFewQuestions:
                problem = .rejected
                ledger.note { $0.finish(id); $0.fail(request.topicID, now) }
            case .interrupted: problem = .stopped
            case .request(let failure): handle(failure, id, isUnanswered: account.responseCount == answers)
            }
        } catch { problem = .stopped }
    }

    private func handle(_ failure: Failure, _ id: String, isUnanswered: Bool) {
        let isOffline = failure.kind == .network(URLError.notConnectedToInternet.rawValue)
        // Any other request without a response, such as one that timed out, may have reached the model.
        if isUnanswered, isOffline || failure.kind == .notSignedIn || failure.kind == .busy { ledger.note { $0.giveBack(id) } }
        switch failure.kind {
        // The connection says what to do.
        case .notSignedIn, .revoked, .noPlanAccess, .busy: ledger.note { $0.finish(id) }
        case .provider(let error) where ["subscription_sharing_user_not_eligible", "subscription_sharing_unsupported_capability"].contains(error.rawCode):
            let now = study.now()
            ledger.note { $0.finish(id); $0.pause(for: .unavailable, now) }
        default: problem = isOffline ? .offline : .stopped
        }
    }

    /// Compares the saved times with the clock.
    private func settle() {
        let now = study.now()
        ledger.note { $0.settle(now) }
    }
}
