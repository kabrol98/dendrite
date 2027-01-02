import DendriteAppCore
import DendriteCore
import Foundation

/// Headless macOS runner for offline/synthetic Dendrite tutor, gap-session, and drawing-check scenarios.
/// Never contacts OpenAI in `--dry-run` mode.
@main
struct DendriteEval {
    enum Scenario: String, CaseIterable {
        case all, tutor, gap, drawing
    }

    struct Options {
        var showHelp = false
        var dryRun = false
        var curriculumPath: String?
        var scenario: Scenario = .all
    }

    static func main() async {
        do {
            let options = try parse(Array(CommandLine.arguments.dropFirst()))
            if options.showHelp {
                print(usage)
                return
            }
            guard options.dryRun else {
                fputs("Error: pass --dry-run to run local synthetic scenarios, or --help for usage.\n", stderr)
                exit(2)
            }
            if let path = options.curriculumPath {
                CurriculumResources.default = .directory(URL(filePath: path).standardized)
            }
            let ok = try await runDryRun(options.scenario)
            exit(ok ? 0 : 1)
        } catch {
            fputs("DendriteEval error: \(error)\n", stderr)
            exit(1)
        }
    }

    private static let usage = """
    DendriteEval — headless macOS runner for DendriteAppCore scenarios

    Usage:
      swift run --package-path Packages/DendriteCore DendriteEval --dry-run [options]

    Options:
      --help, -h               Show this help text and exit.
      --dry-run                Run synthetic offline scenarios locally (never contacts OpenAI).
      --scenario <name>        Scenario to run: all (default), tutor, gap, drawing.
      --curriculum <dir>       Path to a curriculum/ directory (defaults to auto-discovery).
    """

    private static func parse(_ args: [String]) throws -> Options {
        var options = Options()
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--help", "-h":
                options.showHelp = true
            case "--dry-run":
                options.dryRun = true
            case "--curriculum":
                i += 1
                guard i < args.count else { throw EvalError("missing value for --curriculum") }
                options.curriculumPath = args[i]
            case "--scenario":
                i += 1
                guard i < args.count, let s = Scenario(rawValue: args[i]) else {
                    throw EvalError("unknown --scenario; choose one of: \(Scenario.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                options.scenario = s
            default:
                throw EvalError("unknown argument: \(args[i])")
            }
            i += 1
        }
        return options
    }

    @MainActor
    private static func runDryRun(_ scenario: Scenario) async throws -> Bool {
        let clock = ContinuousClock()
        let start = clock.now
        let deck = try StudyModel.bundledDeck()
        let groups = try StudyModel.bundledGroups()
        let starter = try StarterBank.bundled()
        let cards = CardLibrary.bundled(starter.syllabus)
        print("Loaded curriculum: \(starter.syllabus.topics.count) topics, \(deck.aminoAcids.count) amino acids, \(groups.groups.count) functional groups, \(starter.questions.count) questions, \(cards?.cards.count ?? 0) fact cards.")

        var allPassed = true
        if scenario == .all || scenario == .tutor {
            allPassed = try await runTutorScenario(deck: deck, groups: groups, starter: starter, cards: cards) && allPassed
        }
        if scenario == .all || scenario == .gap {
            allPassed = try await runGapScenario(deck: deck, groups: groups, starter: starter, cards: cards) && allPassed
        }
        if scenario == .all || scenario == .drawing {
            allPassed = try await runDrawingScenario(deck: deck, groups: groups, starter: starter, cards: cards) && allPassed
        }

        let elapsed = clock.now - start
        print("Dry-run \(allPassed ? "PASSED" : "FAILED") in \(elapsed) (offline synthetic provider; 0 network requests).")
        return allPassed
    }

    @MainActor
    private static func runTutorScenario(
        deck: AminoAcidDeck,
        groups: FunctionalGroupDeck,
        starter: StarterBank,
        cards: CardLibrary?
    ) async throws -> Bool {
        let store = InMemoryStudyStore()
        let moment = StudyMoment(try Date("2026-12-30T20:00:00Z", strategy: .iso8601), in: TimeZone(identifier: "America/New_York")!)
        let study = try StudyModel(store: store, deck: deck, groups: groups, starter: starter, factCards: cards, now: { moment })
        let service = DryRunService()
        let tutor = TutorModel(study: study, service: service)
        tutor.draft = "How does a repressor control transcription?"
        tutor.send()
        await tutor.task?.value
        let ok = tutor.messages.count == 2
            && tutor.messages.last?.status == .complete
            && !(tutor.messages.last?.text.isEmpty ?? true)
            && service.chatRequests == 1
        print("  [tutor]   \(ok ? "PASS" : "FAIL") — messages=\(tutor.messages.count), requests=\(service.chatRequests)")
        return ok
    }

    @MainActor
    private static func runGapScenario(
        deck: AminoAcidDeck,
        groups: FunctionalGroupDeck,
        starter: StarterBank,
        cards: CardLibrary?
    ) async throws -> Bool {
        let store = InMemoryStudyStore()
        var current = try Date("2026-12-30T20:00:00Z", strategy: .iso8601)
        let zone = TimeZone(identifier: "America/New_York")!
        let study = try StudyModel(store: store, deck: deck, groups: groups, starter: starter, factCards: cards, now: { StudyMoment(current, in: zone) })
        let practice = PracticeModel(study: study)
        let exams = ExamPlanModel(study: study, sessions: practice)
        let strengths = TopicStrengthModel(study: study, sessions: practice, exams: exams)
        let guided = GuidedLessonShelf(study: study)
        let service = DryRunService()
        let gaps = GapModel(study: study, practice: practice, strengths: strengths, guided: guided, service: service)

        // Seed 5 synthetic answers on enzymes (4 wrong) so enzymes qualifies as a gap topic.
        practice.start("enzymes", .freestyle)
        for isRight in [true, false, false, false, false] {
            guard let content = practice.question?.content else { break }
            let choice = isRight ? content.keyID : (content.options.first { $0.id != content.keyID }?.id ?? content.keyID)
            practice.answer(choice)
            practice.next()
        }
        practice.finish()
        practice.closeReport()
        current += 300

        _ = gaps.sharing.agree()
        guard let material = gaps.material("enzymes"), gaps.start(material, .tutor), let session = gaps.session else {
            print("  [gap]     FAIL — could not start gap session on enzymes")
            return false
        }
        session.opened()
        await session.task?.value
        let openedOK = session.place.opening != nil
        session.answer("I mixed up competitive and noncompetitive inhibition.")
        await session.task?.value
        let guessedOK = session.place.guess != nil
        session.confirmGuess()
        await session.task?.value
        let fixOK = session.place.step == .fix && !session.place.ideas.isEmpty
        let ok = openedOK && guessedOK && fixOK && service.chatRequests == 3
        print("  [gap]     \(ok ? "PASS" : "FAIL") — topic=enzymes, missed=\(material.missed.count), step=\(session.place.step.rawValue), requests=\(service.chatRequests)")
        return ok
    }

    @MainActor
    private static func runDrawingScenario(
        deck: AminoAcidDeck,
        groups: FunctionalGroupDeck,
        starter: StarterBank,
        cards: CardLibrary?
    ) async throws -> Bool {
        let store = InMemoryStudyStore()
        let moment = StudyMoment(try Date("2026-12-30T20:00:00Z", strategy: .iso8601), in: TimeZone(identifier: "America/New_York")!)
        let study = try StudyModel(store: store, deck: deck, groups: groups, starter: starter, factCards: cards, now: { moment })
        let service = DryRunService()
        let network = Connectivity(isOffline: false)
        // Minimal valid JPEG marker bytes for synthetic ink rendering on macOS.
        let syntheticJPEG = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let checker = DrawingChecker(study: study, service: service, network: network, renderInk: { _ in syntheticJPEG })
        checker.consent()

        guard let acid = deck.aminoAcids.first else {
            print("  [drawing] FAIL — no amino acids loaded")
            return false
        }
        let inkKey = "eval.ink.\(acid.id)"
        study.save(inkKey, Data("synthetic-ink".utf8))
        let state = await checker.check(DrawingCheck(acid), inkKey: inkKey)
        let ok: Bool
        if case .done(let reply) = state {
            ok = reply.verdict == .right && reply.suggestion == .matched && service.drawingRequests == 1
        } else {
            ok = false
        }
        print("  [drawing] \(ok ? "PASS" : "FAIL") — acid=\(acid.name), state=\(state), requests=\(service.drawingRequests)")
        return ok
    }
}

private struct EvalError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Offline synthetic provider for `--dry-run`. Never touches the network.
@MainActor
private final class DryRunService: TutorService, DrawingService {
    var signInID: String? = "dry-run-session"
    var canCheckDrawings: Bool { true }
    private(set) var chatRequests = 0
    private(set) var drawingRequests = 0

    func reply(
        to chat: ChatPrompt,
        willSend: @escaping @MainActor () throws -> Void,
        onText: @escaping @MainActor (String) -> Void
    ) async throws {
        try willSend()
        chatRequests += 1
        if let name = chat.format?.name {
            let payload: [String: Any] = switch name {
            case "gap_opening":
                [
                    "question": "Looking at the questions you missed on enzymes, what seemed trickiest?",
                    "quick_replies": ["Km vs Vmax shifts", "Inhibitor binding sites", "Not sure yet"],
                ]
            case "gap_guess":
                [
                    "guess": "It sounds like the main mix-up is how inhibitors change Km versus Vmax.",
                ]
            case "gap_ideas":
                [
                    "ideas": [
                        [
                            "about": "missed_1",
                            "title": "Competitive vs noncompetitive kinetics",
                            "paragraphs": [
                                "Competitive inhibitors bind the active site, raising apparent Km without changing Vmax.",
                                "Noncompetitive inhibitors bind elsewhere, lowering Vmax while leaving Km unchanged.",
                            ],
                            "another_way": "Think of a competitive inhibitor as traffic at the same parking spot: more substrate still fills every spot at high concentration.",
                            "question": "If you flood the reaction with substrate, which type of inhibition can you overcome?",
                        ] as [String: Any],
                    ],
                ]
            default:
                ["text": "Synthetic structured reply for \(name)."]
            }
            let data = try JSONSerialization.data(withJSONObject: payload)
            onText(String(decoding: data, as: UTF8.self))
        } else {
            onText("A repressor binds the operator DNA to block RNA polymerase from transcribing the operon.")
        }
    }

    func checkDrawing(
        _ check: DrawingCheck,
        jpeg: Data,
        willSend: @escaping @MainActor () throws -> Void
    ) async throws -> String {
        try willSend()
        drawingRequests += 1
        let data = try JSONSerialization.data(withJSONObject: [
            "counted": "One methyl group attached to alpha carbon",
            "drawn": "*C",
            "verdict": "right",
            "why": [] as [String],
        ])
        return String(decoding: data, as: UTF8.self)
    }
}
