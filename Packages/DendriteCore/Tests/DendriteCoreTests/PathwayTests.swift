import Foundation
import Testing
@testable import DendriteCore

func loadPathways() throws -> PathwayDeck { try PathwayDeck(curriculumFile("pathways.json"), topics: broadTopics()) }

@Suite struct PathwayTests {
    private let deck: PathwayDeck
    init() throws { deck = try loadPathways() }

    private func question(_ id: String) throws -> PathwayDeck.Question { try #require(deck.questions.first { $0.id == "path." + id }) }
    private func read(_ text: String, _ step: String) throws -> PathwayDeck.EnzymeReading { try #require(deck.read(text, for: question(step + ".enzyme"))) }

    @Test func everyPathwayLoads() {
        #expect(deck.pathways.count == 15 && deck.pathways.flatMap(\.steps).count == 89)
        #expect(deck.questions.count { $0.form == .enzyme } == 55 && deck.questions.count { $0.form == .control } == 21)
        #expect(deck.pathway("path.glycolysis")?.steps.first?.reaction == "glucose → glucose 6-phosphate")
        #expect(deck.pathway("path.glycolysis")?.steps[1].reaction == "glucose 6-phosphate ⇌ fructose 6-phosphate")
        #expect(Set(deck.questions.map(\.id) + deck.pathways.map(\.orderCardID)).count == 91)
    }

    // MARK: Order

    @Test func everyOrderingHasOneAnswerAndStartsOutOfOrder() {
        for pathway in deck.pathways {
            var asked: Set<String> = []
            for number in 0..<200 {
                let ordering = deck.ordering(for: pathway, number: number), ids = ordering.solution.map(\.id)
                asked.formUnion(ids)
                #expect((min(5, pathway.steps.count)...6).contains(ids.count) && Set(ordering.shuffled.map(\.id)) == Set(ids))
                #expect(ordering.grade(ids).isRight && !ordering.grade(ordering.shuffled.map(\.id)).isRight)
                // A step outside the part never fits inside it.
                let places = ordering.solution.map(\.place)
                #expect(ordering.before.map { $0.place < places.first! } ?? true && ordering.after.map { $0.place > places.last! } ?? true)
            }
            #expect(asked.count == pathway.steps.count, "\(pathway.id): every step comes up")
        }
    }

    @Test func stepsThatCanSwapAreRightEitherWay() throws {
        let pathway = try #require(deck.pathway("path.glycogen_breakdown")), ordering = deck.ordering(for: pathway, number: 0)
        var ids = ordering.solution.map(\.id)
        ids.swapAt(1, 2)
        #expect(ordering.grade(ids).isRight)
        ids.swapAt(0, 1)
        #expect(ordering.grade(ids) == .init(isComplete: true, misplaced: [ids[0], ids[1]]))
        for incomplete in [[], Array(ids.dropLast()), ids + [ids[0]], Array(ids.dropLast()) + [ids[0]], Array(ids.dropLast()) + ["path.glycolysis.aldolase"]] {
            #expect(!ordering.grade(incomplete).isComplete && !ordering.grade(incomplete).isRight)
        }
    }

    /// Fixed on purpose. If this fails, an update would change the order a student has open.
    @Test func aCardShowsTheSameOrderingUntilItIsAnswered() throws {
        let pathway = try #require(deck.pathway("path.glycolysis")), again = try loadPathways()
        #expect((0..<20).map { deck.ordering(for: pathway, number: $0) } == (0..<20).map { again.ordering(for: pathway, number: $0) })
        #expect(deck.ordering(for: pathway, number: 0).shuffled.map { $0.id.split(separator: ".").last! } == ["triose_isomerase", "aldolase", "phosphofructokinase", "phosphoglycerate_kinase", "isomerase", "gapdh"])
    }

    // MARK: Enzymes

    @Test func everyAcceptedNameIsRightAndNoOtherEnzymeIs() throws {
        for question in deck.questions where question.form == .enzyme {
            let enzyme = try #require(question.step.enzyme)
            for name in enzyme.accepted {
                for text in [name, name.uppercased(), " the \(name) ", PathwayDeck.plain(name), name.replacing("-", with: " ")] {
                    #expect(deck.read(text, for: question) == .right(spelling: nil), "\(question.id): \(text)")
                }
            }
            for other in deck.pathways.flatMap(\.steps).compactMap(\.enzyme) where Set(other.accepted).isDisjoint(with: enzyme.accepted) {
                #expect(deck.read(other.name, for: question) == .wrong(named: other.name), "\(question.id): \(other.name)")
            }
        }
    }

    @Test func fairSpellingsCount() throws {
        #expect(try read("hexokinse", "glycolysis.hexokinase") == .right(spelling: "hexokinase"))
        #expect(try read("phosphofructokinase 1", "glycolysis.phosphofructokinase") == .right(spelling: nil))
        #expect(try read("phosphofructokinase-2", "glycolysis.phosphofructokinase") == .wrong(named: nil))
        for text in ["alpha ketoglutarate dehydrogenase", "a-ketoglutarate dehydrogenase", "α ketoglutarate dehydrogenase", "alpha-ketogluterate dehydrogenase"] {
            guard case .right = try read(text, "citric_acid_cycle.ketoglutarate_dehydrogenase") else { Issue.record("\(text)"); continue }
        }
        #expect(try read("β hydroxybutyrate dehydrogenase", "ketone_synthesis.hydroxybutyrate") == .right(spelling: nil))
        for text in ["acetyl coa carboxylase", "acetyl coenzyme A carboxylase", "Acetyl-CoA Carboxylase"] { #expect(try read(text, "fatty_acid_synthesis.acetyl_coa_carboxylase") == .right(spelling: nil)) }
        #expect(try read("malate dehydrogenase", "citric_acid_cycle.succinate_dehydrogenase") == .wrong(named: "malate dehydrogenase"))
        #expect(try read("pyruvate carboxylase", "glycolysis.pyruvate_kinase") == .wrong(named: "pyruvate carboxylase"))
        #expect(try read("complex III", "electron_transport.complex_iv") == .wrong(named: "complex III"))
    }

    @Test func aVagueAnswerAsksAgain() throws {
        for text in ["", "  ", "dehydrogenase", "a dehydrogenase", "the kinase"] { #expect(try read(text, "citric_acid_cycle.malate_dehydrogenase") == .unclear, "\(text)") }
        #expect(try read("phosphorylase", "glycogen_breakdown.phosphorylase") == .right(spelling: nil), "a whole name here")
        #expect(try deck.read("hexokinase", for: question("glycolysis.hexokinase.control")) == nil)
    }

    @Test func twoEnzymesCountInEitherOrderAndOneAsksForTheOther() throws {
        let step = "pentose_phosphate.rearrangement"
        for text in [
            "transketolase and transaldolase", "Transaldolase and transketolase", "transaldolase, transketolase", "transketolase/transaldolase", "transketolase + transaldolase",
            "transketolase transaldolase", "transketolase, transaldolase, transketolase", "the transketolase & transaldolase", "both transaldolase and transketolase",
        ] { #expect(try read(text, step) == .right(spelling: nil), "\(text)") }
        #expect(try read("transketolse and transaldolase", step) == .right(spelling: "transketolase and transaldolase"))
        for text in ["transketolase", "a transaldolase", "transketolse"] { #expect(try read(text, step) == .incomplete, "\(text)") }
        #expect(try read("transketolase and aldolase", step) == .wrong(named: nil))
        #expect(try read("aldolase", step) == .wrong(named: "aldolase"))
    }

    /// Without its number, the name also fits another enzyme. It isn't wrong, so it isn't a miss.
    @Test func aNameWithoutItsNumberAsksForIt() throws {
        for (step, names) in [
            ("beta_oxidation.cpt1", ["carnitine palmitoyltransferase", "carnitine palmitoyl transferase", "carnitine acyltransferase", "CPT", "the CPT"]),
            ("urea_cycle.cps1", ["carbamoyl phosphate synthetase", "carbamoyl phosphate synthase", "CPS"]), ("ketone_use.coa_transferase", ["CoA transferase", "coenzyme A transferase"]),
            // One of the enzyme's two jobs.
            ("glycogen_breakdown.debranching", ["α-1,6-glucosidase", "alpha-1,6-glucosidase", "amylo-α-1,6-glucosidase", "amylo-1,6-glucosidase", "4-α-glucanotransferase", "4-alpha-glucanotransferase"]),
        ] { for name in names { #expect(try read(name, step) == .incomplete, "\(name)") } }
        #expect(try read("carnitine palmitoyltransferase II", "beta_oxidation.cpt1") == .wrong(named: "carnitine palmitoyltransferase II"))
        for name in ["carbamoyl phosphate synthetase II", "CPS II"] { #expect(try read(name, "urea_cycle.cps1") == .wrong(named: nil), "\(name)") }
        for name in ["CPT-1", "CPT 1"] { #expect(try read(name, "beta_oxidation.cpt1") == .right(spelling: nil), "\(name)") }
        #expect(try read("CPS 1", "urea_cycle.cps1") == .right(spelling: nil))
        for (step, names) in [
            ("glycogen_breakdown.debranching", ["AGL", "debranching enzyme"]), ("beta_oxidation.cpt1", ["CPT1A", "carnitine palmitoyltransferase 1B"]),
            ("glycogen_synthesis.branching", ["4:6 transferase", "glycosyl-(4→6)-transferase", "amylo (1→4) to (1→6) transglycosylase"]),
            ("ketone_use.coa_transferase", ["3-ketoacid CoA-transferase", "succinyl-CoA transferase", "succinyl CoA transferase"]),
            ("ketone_synthesis.hmg_coa_synthase", ["β-hydroxy-β-methylglutaryl-CoA synthase", "beta-hydroxy-beta-methylglutaryl CoA synthase", "3-hydroxy-3-methylglutaryl-CoA synthetase"]),
        ] { for name in names { #expect(try read(name, step) == .right(spelling: nil), "\(name)") } }
        for name in ["succinyl-CoA:3-ketoacid coenzyme A transferase", "3-oxoacid CoA transferase"] { #expect(try read(name, "ketone_use.coa_transferase") == .right(spelling: nil), "\(name)") }
    }

    // MARK: Loading

    @Test(arguments: [
        ("\"place\": 2,", "\"place\": 4,"), ("\"path.glycolysis.aldolase\"", "\"path.glycolysis.enolase\""),
        ("\"schema_version\": 1", "\"schema_version\": 2"), ("\"topic\": \"citric_acid_cycle\"", "\"topic\": \"nothing\""), ("\"name\": \"aldolase\"", "\"name\": \"aldolases\""),
        ("\"products\": [\"phosphoenolpyruvate\"]", "\"products\": []"), ("The aldose sugar turns into a ketose.", " "), ("\"url\": \"https:", "\"url\": \"http:"),
    ])
    func aBrokenFileIsRefused(_ change: (String, String)) throws {
        let text = try #require(String(data: curriculumFile("pathways.json"), encoding: .utf8))
        let isFound = text.contains(change.0)
        #expect(isFound, "\(change.0)")
        let broken = text.replacing(change.0, with: change.1)
        #expect(throws: (any Error).self) { try PathwayDeck(Data(broken.utf8), topics: broadTopics()) }
    }
}
