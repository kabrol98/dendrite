import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import DendriteAppCore

/// Missed equations and pathway steps in work on a weak topic, with the files that ship and made-up questions.
@MainActor final class GapDrillTests {
    private static let syllabus = CardLibrary.bundledSyllabus(), facts = CardLibrary.bundled(nil)
    private static let equations = Result { try StudyModel.bundledEquations(syllabus) }, pathways = Result { try StudyModel.bundledPathways(syllabus) }
    private static let starter = Result { try StarterBank(files: [StarterBank.demoFile("4C", ["circuits": 8]), StarterBank.demoFile("1D", ["glucose_pathways": 8])]) }
    private final class Quiet: TutorService {
        let signInID: String? = nil
        func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void, onText: @escaping @MainActor (String) -> Void) async throws { throw CancellationError() }
    }
    private typealias All = (study: StudyModel, models: ScreenModels, gaps: GapModel)
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The same student every time. `update` changes a text in the equations or the pathways, as an update could.
    private func launch(_ update: (file: String, old: String, new: String)? = nil) throws -> All {
        func changed(_ file: String) throws -> Data? {
            guard let update, update.file == file else { return nil }
            let text = try String(contentsOf: #require(CurriculumResources.url(forResource: file, withExtension: "json")), encoding: .utf8)
            #expect(text.contains(update.old))
            return Data(text.replacing(update.old, with: update.new).utf8)
        }
        let topics = Set(try #require(Self.syllabus).topics.filter { $0.parentID == nil }.map(\.id))
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: "study.sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: Self.starter.get(), factCards: Self.facts,
            equations: changed("equations").map { try EquationDeck($0, topics: topics) } ?? Self.equations.get(), pathways: changed("pathways").map { try PathwayDeck($0, topics: topics) } ?? Self.pathways.get(),
            now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        return (study, models, GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: Quiet()))
    }

    private func weak(_ topic: String) throws -> All {
        let all = try launch()
        all.models.practice.start(topic, .freestyle)
        for _ in 0..<5 {
            let content = try #require(all.models.practice.question).content
            all.models.practice.answer(content.options.first { $0.id != content.keyID }!.id)
            all.models.practice.next()
        }
        #expect(all.models.practice.finish())
        all.models.practice.closeReport()
        return all
    }

    private func open(_ all: All, _ ids: String...) throws -> RecallSession {
        let cards = try ids.map { try #require(all.study.cards.card($0)) }, session = all.models.session
        session.start(topicID: cards[0].topicID, cards: cards)
        return session
    }
    private func type(_ text: String, _ session: RecallSession) { session.text = text; session.check() }

    private struct Sent: Decodable {
        struct Missed: Decodable { let key, kind, prompt, student_answer, explanation: String; let right_answer: String? }
        let missed: [Missed]
    }
    /// A card's part of the first request, as it leaves.
    private func sent(_ all: All, _ topic: String, _ id: String) throws -> Sent.Missed? {
        let material = try #require(all.gaps.material(topic)), request = all.gaps.firstRequest(material)
        let body = try #require(JSONSerialization.jsonObject(with: Prompt.chat(request).body(model: "m")) as? [String: Any]), text = try #require(body["instructions"] as? String)
        let start = try #require(text.range(of: "The checked notes:\n")).upperBound, end = try #require(text.range(of: "\n\nWhat the app remembers") ?? text.range(of: "\n\nTHIS STEP")).lowerBound
        let notes = try JSONDecoder().decode(Sent.self, from: Data(text[start..<end].utf8))
        #expect(notes.missed.count == material.missed.count)
        return material.missed.firstIndex { $0.id == id }.map { notes.missed[$0] }
    }

    // MARK: Equations

    @Test func aMissedProblemIsSentWithItsNumbersHerAnswerAndTheWork() throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.solve")
        // So that the one she misses isn't the first.
        type(String(try #require(session.problem).answer.value), session)
        clock.advance(days: 1)
        let again = try open(all, "eq.ohm.solve"), problem = try #require(again.problem)
        type("123456", again)
        again.next()
        for all in [all, try launch()] {
            let item = try #require(try sent(all, "circuits", "eq.ohm.solve")), unit = problem.answer.unit
            #expect(item.kind == "card" && item.student_answer == "123456 \(unit)" && item.right_answer == "\(problem.unknown.symbol) = \(problem.answer.text)")
            #expect(item.prompt.hasPrefix(problem.setup) && item.prompt.hasSuffix(problem.question) && problem.givens.allSatisfy { item.prompt.contains("\($0.text), \($0.variable.meaning)") })
            #expect(!item.prompt.contains("Ohm") && item.explanation.hasPrefix("Ohm’s law\nEquation: V = IR") && problem.steps.allSatisfy { item.explanation.contains("\($0.kind.title): \($0.text)") })
        }
        // The start page counts it, and the sheet lists the same text.
        let material = try #require(all.gaps.material("circuits"))
        #expect(material.count == "5 questions and 1 card" && GapDisclosure.rows(material)[1].detail.hasPrefix("5 questions and 1 card"))
        #expect(all.gaps.offer(on: "circuits") != nil && material.missed.last?.chosen == "123456 \(problem.answer.unit)")
    }

    @Test func aRetryDoesNotChangeTheProblemSheMissed() throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.solve"), problem = try #require(session.problem)
        session.reveal(); session.next(); session.retryMissed()
        #expect(session.problem != problem)
        type(String(try #require(session.problem).answer.value), session)
        let item = try #require(try sent(all, "circuits", "eq.ohm.solve"))
        #expect(item.student_answer == "asked to see the answer" && item.prompt.hasSuffix(problem.question) && problem.givens.allSatisfy { item.prompt.contains($0.text) })
    }

    /// The same card waits in a topic session while the daily review asks it. Counting its answers would give other numbers.
    @Test func aProblemAnsweredInTwoPlacesKeepsItsOwnNumbers() throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.solve"), problem = try #require(session.problem)
        let other = FactReview(id: "other", cardID: "eq.ohm.solve", response: .typed("1", isRight: true), moment: clock.now)
        #expect(all.study.writeFacts({ try all.study.store.append(other) }, then: { $0.reviews.append(other) }))
        clock.advance(days: 1)
        type("123456", session)
        let item = try #require(try sent(all, "circuits", "eq.ohm.solve"))
        #expect(item.prompt.hasSuffix(problem.question) && problem.givens.allSatisfy { item.prompt.contains($0.text) })
    }

    @Test func aProblemThatCannotBeShownAgainIsLeftOut() throws {
        let all = try weak("circuits")
        // From before the numbers were noted.
        try all.study.store.append(FactReview(id: "old", cardID: "eq.ohm.solve", response: .typed("123456", isRight: false), moment: clock.now))
        #expect(try launch().gaps.material("circuits")?.missed.count == 5)
        clock.advance(days: 1)
        let now = try launch(), session = try open(now, "eq.ohm.solve")
        type("123456", session)
        #expect(try sent(now, "circuits", "eq.ohm.solve") != nil)
        now.models.plan.set(.flagged, "eq.ohm.solve", true)
        #expect(try sent(now, "circuits", "eq.ohm.solve") == nil)
    }

    /// As eq.photon_energy.solve did. Her answer belonged to the old text, so it isn't shown with the new one.
    @Test func aProblemAnUpdateRewordedIsGoneOverInItsNewWords() throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.solve"), problem = try #require(session.problem)
        type("123456", session)
        func updated() throws -> All { try launch(("equations", "A current flows through a resistor.", "A resistor carries a current.")) }
        let item = try #require(try sent(updated(), "circuits", "eq.ohm.solve"))
        #expect(item.prompt.hasPrefix("A resistor carries a current.") && item.prompt.hasSuffix(problem.question) && item.right_answer == "\(problem.unknown.symbol) = \(problem.answer.text)")
        #expect(item.student_answer == "missed, and the answer isn't known")
        clock.advance(days: 1)
        let again = try open(all, "eq.ohm.solve")
        again.reveal()
        #expect(try sent(updated(), "circuits", "eq.ohm.solve")?.student_answer == "asked to see the answer")
    }

    /// An enzyme can be asked again without its number, so nothing says which words her answer was for.
    @Test func withoutAFingerprintHerAnswerIsLeftOut() throws {
        let all = try weak("glucose_pathways"), id = "path.glycolysis.hexokinase.enzyme"
        type("aldolase", try open(all, id))
        #expect(try sent(all, "glucose_pathways", id)?.student_answer == "aldolase")
        #expect(all.study.save(MissedDrill.key, [String: MissedDrill]()))
        let old = "A first phosphate traps the sugar in the cell.", new = "The first phosphate keeps the sugar inside the cell."
        for all in [try launch(), try launch(("pathways", old, new))] {
            let item = try #require(try sent(all, "glucose_pathways", id))
            #expect(item.student_answer == "missed, and the answer isn't known" && item.right_answer == "Hexokinase")
        }
        #expect(try sent(launch(("pathways", old, new)), "glucose_pathways", id)?.prompt.contains(new) == true)
    }

    /// Work that was open during an update goes on in place, with the words of now.
    @Test func openWorkShowsARewordedProblemInItsNewWords() throws {
        let all = try weak("circuits"), id = "eq.ohm.solve"
        type("123456", try open(all, id))
        clock.advance(minutes: 5)
        let material = try #require(all.gaps.material("circuits"))
        // A session doesn't hold its model.
        var launched: [All] = []
        func updated() throws -> GapSession {
            launched.append(try launch(("equations", "A current flows through a resistor.", "A resistor carries a current.")))
            return try #require(launched.last?.gaps.open)
        }

        // What the tutor was told stays until she leaves that conversation.
        #expect(all.gaps.sharing.agree())
        #expect(all.gaps.start(material, .tutor))
        let tutored = try updated()
        #expect(tutored.material == material && tutored.place.step == .mixUp)
        tutored.goOverAlone()
        #expect(tutored.place.step == .review && tutored.material.missed.last?.prompt.hasPrefix("A resistor carries a current.") == true && tutored.material.missed.last?.chosen == nil)

        #expect(all.gaps.start(material, .alone))
        let session = try #require(all.gaps.open)
        while !session.isLastItem { session.nextItem() }
        let before = session.place, same = try #require(launch().gaps.open).place
        #expect(before.item == 5 && session.item.id == id && session.item.chosen?.hasPrefix("123456") == true && same == before)
        let again = try updated(), item = again.item
        #expect(item.id == id && item.prompt.hasPrefix("A resistor carries a current.") && item.chosen == nil && item.answer == session.item.answer)
        #expect(again.place.item == 5 && again.place.id == before.id && again.place.step == .review && again.place.sharing == nil)
        #expect(again.material.missed.dropLast() == before.material.missed.dropLast())
        again.nextItem()
        #expect(again.place.step == .questions && again.run?.ids.isEmpty == false)
    }

    @Test func anEquationSheRatedMissedIsSentWithItsLetters() throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.recall", "eq.electric_power.recall", "eq.resistivity.recall")
        session.reveal(); session.rate(.missed)
        session.reveal(); session.rate(.partial)
        session.reveal(); session.rate(.matched)
        // A retry right after seeing it changes nothing, as for a typed card.
        session.retryMissed(); session.reveal(); session.rate(.matched)
        let item = try #require(try sent(all, "circuits", "eq.ohm.recall"))
        #expect(item.prompt == "What is this equation?\nOhm’s law\nLinks the voltage across a resistor to the current through it." && item.right_answer == "V = IR")
        #expect(item.explanation == "V: voltage, in V\nI: current, in A\nR: resistance, in Ω" && item.student_answer == "missed, and the answer isn't known")
        #expect(try #require(all.gaps.material("circuits")).missed.filter(\.isCard).map(\.id) == ["eq.ohm.recall"])
        clock.advance(days: 1)
        let later = try open(all, "eq.ohm.recall")
        later.reveal(); later.rate(.matched)
        #expect(try sent(all, "circuits", "eq.ohm.recall") == nil)
    }

    // MARK: Pathways

    @Test func missedStepsAreSentWithTheReactionTheEnzymeAndTheControls() throws {
        let all = try weak("glucose_pathways"), enzyme = "path.glycolysis.hexokinase.enzyme", control = "path.glycolysis.phosphofructokinase.control", session = try open(all, enzyme, control)
        type("aldolase", session)
        session.next(); session.reveal(); session.rate(.missed)
        func step(_ id: String) throws -> PathwayDeck.Step { try #require(all.study.cards.pathways?.questions.first { $0.id == id }).step }
        let first = try #require(try sent(all, "glucose_pathways", enzyme)), hexokinase = try step(enzyme), reaction = try #require(hexokinase.reaction)
        #expect(first.prompt.hasPrefix("Which enzyme does this? (Glycolysis)\n\(reaction)\n") && !first.prompt.lowercased().contains("hexokinase"))
        #expect(first.student_answer == "aldolase" && first.right_answer == "Hexokinase" && first.explanation.contains(reaction))
        let second = try #require(try sent(all, "glucose_pathways", control)), kinase = try step(control), name = try #require(kinase.enzyme).name.capitalizedFirst
        #expect(second.prompt.contains(name) && !kinase.activators.isEmpty && (kinase.activators + kinase.inhibitors).allSatisfy { second.right_answer?.contains($0) == true })
    }

    @Test func aMissedOrderIsSentAsSheHadIt() throws {
        let all = try weak("glucose_pathways"), session = try open(all, "path.glycolysis.order"), ordering = try #require(session.ordering)
        session.moveStep(session.steps[0].id, to: 2)
        let hers = session.steps
        session.check()
        #expect(session.result?.isRight == false)
        let item = try #require(try sent(all, "glucose_pathways", "path.glycolysis.order"))
        func numbered(_ steps: [PathwayDeck.Step]) -> String { steps.enumerated().map { "\($0 + 1). \($1.event)" }.joined(separator: "\n") }
        #expect(item.student_answer == numbered(hers) && item.right_answer == numbered(ordering.solution) && ordering.shuffled.allSatisfy { item.prompt.contains("• \($0.event)") })
        #expect(try sent(launch(("pathways", "The aldose sugar turns into a ketose.", "An aldose becomes a ketose.")), "glucose_pathways", "path.glycolysis.order")?.student_answer == "missed, and the answer isn't known")
    }

    /// Every drill has all its words, so none is ever sent half empty.
    @Test func everyDrillHasItsText() throws {
        let study = try launch().study
        for card in study.cards.all where card.isDrill {
            for number in 0..<3 {
                let text = try #require(DrillText(card, number: number, in: study.cards), "\(card.id)")
                #expect(![text.prompt, text.answer, text.explanation].contains { $0.isEmpty || $0.contains("Optional") || $0.contains("\n\n") }, "\(card.id)")
            }
            #expect((DrillText(card, number: nil, in: study.cards) == nil) == [.solve, .order].contains(card.exercise))
        }
    }

    // MARK: The hold

    @Test func whatWasGoneOverAndWhatItGivesAwayWaitUntilTomorrow() throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.solve", "eq.electric_power.recall")
        session.reveal(); session.next(); session.reveal(); session.rate(.missed)
        clock.advance(minutes: 5)
        let material = try #require(all.gaps.material("circuits"))
        #expect(material.missed.filter(\.isCard).count == 2 && all.gaps.shown(material) != nil)
        let schedule = try #require(all.study.schedule), ids = ["eq.ohm.solve", "eq.ohm.recall", "eq.electric_power.solve", "eq.electric_power.recall"]
        #expect(ids.allSatisfy { schedule.isHeld($0, at: clock.now) } && !schedule.isHeld("eq.resistivity.solve", at: clock.now))
        #expect(!schedule.waitingForRetry(at: clock.now).contains { ids.contains($0.id) })
        // A right answer now is practice, and changes neither the score nor what is gone over.
        let again = try open(all, "eq.ohm.solve", "eq.electric_power.recall")
        type(String(try #require(again.problem).answer.value), again)
        again.next(); again.reveal(); again.rate(.matched)
        #expect(again.extra == 2 && all.gaps.material("circuits") == material)
        clock.advance(days: 1)
        #expect(ids.allSatisfy { all.study.schedule?.isHeld($0, at: clock.now) == false })
    }

    @Test func sharedProgressSaysThatSheHadJustSeenIt() async throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.solve")
        type("123456", session)
        clock.advance(minutes: 5)
        let material = try #require(all.gaps.material("circuits")), isShown = all.gaps.shown(material) != nil
        let again = try open(all, "eq.ohm.solve")
        type(String(try #require(again.problem).answer.value), again)
        let isRight = again.result?.isRight, extra = again.extra
        #expect(isShown && isRight == true && extra == 1)
        clock.advance(days: 1)
        let later = try open(all, "eq.ohm.solve")
        type(String(try #require(later.problem).answer.value), later)
        let share = all.models.share()
        await share.load()
        let results = (share.progress?.answers ?? []).filter { $0.item == "eq.ohm.solve" }.map(\.result.rawValue)
        #expect(results == ["wrong", "rightAfterSeeingIt", "right"])
    }

    /// What a backup holds can be damaged. Without a number that the card can have had, the drill is left out, and nothing crashes.
    @Test(arguments: [Int.max, .min, -1, 1, 1_000_000]) func aDamagedNumberLeavesTheDrillOut(_ number: Int) throws {
        let all = try weak("circuits"), ids = ["eq.ohm.solve", "path.glycolysis.order"], topics = ["circuits", "glucose_pathways"]
        for id in ids {
            let session = try open(all, id)
            if id.hasPrefix("eq") { type("123456", session) } else { session.moveStep(session.steps[0].id, to: 2); session.check() }
        }
        func shown(_ all: All) -> [String] {
            let items = MissedItems(study: all.study, bank: all.models.practice.bank, lessons: [], ideas: [])
            return ids.filter { items.item(.factCard($0)) != nil }
        }
        let before = shown(all)
        #expect(before == ids)
        // With a fingerprint that fits, as far as there is a text at all.
        var damaged = all.study.missedDrills
        for id in ids {
            let noted = try #require(damaged[id]), text = number == .max ? nil : all.study.cards.card(id).flatMap { DrillText($0, number: number, in: all.study.cards) }
            damaged[id] = MissedDrill(reviewID: noted.reviewID, number: number, fingerprint: text?.fingerprint ?? noted.fingerprint)
        }
        let isSaved = all.study.save(MissedDrill.key, damaged), again = try launch(), isLoaded = again.study.missedDrills == damaged, after = shown(again)
        #expect(isSaved && isLoaded && after.isEmpty)
        for topic in topics { _ = again.gaps.material(topic) }
    }

    /// A saved order has each step once, and anything else is not one she gave.
    @Test func aDamagedOrderLeavesTheDrillOut() throws {
        let all = try weak("glucose_pathways"), id = "path.glycolysis.order", session = try open(all, id), card = try #require(all.study.cards.card(id))
        session.moveStep(session.steps[0].id, to: 2)
        session.check()
        let typed = try #require(all.study.schedule?.record.reviews.last).response, text = try #require(DrillText(card, number: 0, in: all.study.cards))
        guard case .typed(let order, isRight: false) = typed else { Issue.record("no order"); return }
        let names = order.components(separatedBy: ", ")
        let hers = text.chosen(order)
        #expect(hers != nil)
        for damaged in [Array(names.dropLast()), names + [names[0]], names.dropLast() + [names[0]], []] {
            let read = text.chosen(damaged.joined(separator: ", "))
            #expect(read == nil)
        }
    }

    @Test func aBackupCarriesWhichProblemItWasAndErasingForgetsIt() throws {
        let all = try weak("circuits"), session = try open(all, "eq.ohm.solve")
        type("123456", session)
        let before = try #require(all.gaps.material("circuits")), file = folder.appending(path: "copy.sqlite")
        try #require(all.study.store as? SQLiteStudyStore).writeBackup(to: file)
        let other = try launch()
        other.study.eraseEverything()
        #expect(other.study.missedDrills.isEmpty)
        try other.study.restore(StudyBackup(reading: file, in: folder))
        #expect(try launch().gaps.material("circuits") == before)
    }
}
