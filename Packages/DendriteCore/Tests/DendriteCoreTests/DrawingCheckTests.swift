import Foundation
import Testing
@testable import DendriteCore

/// What goes beside a drawing, and how strictly the reply is read.
struct DrawingCheckTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardized
    private static func data(_ name: String) throws -> Data { try Data(contentsOf: root.appending(path: name)) }
    private let acids: AminoAcidDeck, groups: FunctionalGroupDeck

    init() throws {
        acids = try AminoAcidDeck(deck: Self.data("amino_acids.json"), structures: Self.data("amino_acid_structures.json"))
        groups = try FunctionalGroupDeck(deck: Self.data("functional_groups.json"), structures: Self.data("functional_group_structures.json"))
    }

    private func acid(_ id: String) throws -> DrawingCheck { DrawingCheck(try #require(acids.aminoAcid(id))) }

    @Test(arguments: [
        ("aa.gly", "*[H]"), ("aa.ala", "*C"), ("aa.asp", "*CC(=O)[O-]"), ("aa.lys", "*CCCC[NH3+]"), ("aa.arg", "*CCCNC(N)=[NH2+]"),
        ("aa.tyr", "*CC=1C=CC(O)=CC=1"), ("aa.trp", "*CC1=CNC2=CC=CC=C12"), ("aa.pro", "O=C([O-])C1CCC[NH2+]1"),
    ])
    func aSideChainStartsAtTheAlphaCarbon(id: String, smiles: String) throws {
        #expect(try acid(id).request.structure == smiles)
    }

    @Test func theMessageHoldsOnlyTheCard() throws {
        let sent = try #require(JSONSerialization.jsonObject(with: Data(acid("aa.asp").message.utf8)) as? [String: String])
        #expect(sent == [
            "asked": "Draw the side chain at physiological pH: Aspartic acid (aspartate)", "name": "Aspartic acid (aspartate)",
            "structure": "*CC(=O)[O-]", "rule": acids.aminoAcid("aa.asp")!.sideChain,
        ])
        let nitrile = DrawingCheck(try #require(groups.group("fg.nitrile"))).request
        #expect(nitrile.structure == "CCCC#N" && nitrile.asked == "Draw any small molecule that has this group: Nitrile")
        #expect(groups.groups.allSatisfy { !DrawingCheck($0).message.isEmpty })
    }

    /// Requests sort their keys, and the model answers in that order. It must read the drawing before it judges.
    @Test func theDrawingIsReadBeforeTheVerdict() throws {
        let keys = try #require(DrawingCheck.schema["properties"] as? [String: Any]).keys.sorted()
        #expect(keys == ["counted", "drawn", "verdict", "why"] && DrawingCheck.schema["required"] as? [String] == keys)
    }

    private func reply(_ verdict: String, _ why: [String] = [], drawn: String = "CC") -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: ["counted": "", "drawn": drawn, "verdict": verdict, "why": why]), as: UTF8.self)
    }

    @Test func aReplySuggestsARating() throws {
        let asp = try acid("aa.asp"), ester = DrawingCheck(try #require(groups.group("fg.ester")))
        #expect(asp.read(reply("right")) == .init(verdict: .right, differences: [], suggestion: .matched))
        #expect(asp.read(reply("wrong", ["One carbon\n too many."])) == .init(verdict: .wrong, differences: ["One carbon too many."], suggestion: .partial))
        #expect(asp.read(reply("wrong", ["a", "b"]))?.suggestion == .missed)
        // Without the group, nothing that was asked for is there.
        #expect(ester.read(reply("wrong", ["The C=O is missing."]))?.suggestion == .missed)
        #expect(asp.read(reply("unclear", ["x"])) == .init(verdict: .unclear, differences: [], suggestion: nil))
        // Right, but with a difference: it disagrees with itself.
        #expect(asp.read(reply("right", ["The OH is missing."])) == .init(verdict: .unclear, differences: [], suggestion: nil))
    }

    @Test func anAnswerWithoutItsGroundsIsUnclear() throws {
        let unclear = DrawingCheck.Reply(verdict: .unclear, differences: [], suggestion: nil)
        for check in [try acid("aa.asp"), DrawingCheck(try #require(groups.group("fg.ester")))] {
            // It read nothing.
            #expect(check.read(reply("right", drawn: "")) == unclear && check.read(reply("right", drawn: " \n")) == unclear)
            // It gives no reason.
            #expect(check.read(reply("wrong")) == unclear && check.read(reply("wrong", ["", " \n"])) == unclear)
        }
    }

    @Test func anythingElseIsRefused() throws {
        let asp = try acid("aa.asp")
        let long = String(repeating: "a", count: 161)
        for text in ["", "right", reply("maybe"), reply("wrong", ["a", "b", "c"]), reply("wrong", [long]), #"{"verdict":"right"}"#, "```json\n\(reply("right"))\n```"] {
            #expect(asp.read(text) == nil, "\(text)")
        }
    }
}
