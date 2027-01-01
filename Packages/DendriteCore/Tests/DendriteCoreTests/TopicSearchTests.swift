@testable import DendriteCore
import Foundation
import Testing

private let shared = Result { try loadLibrary().syllabus }
private let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardized

/// curriculum/search_words.json
private struct Words: Decodable { let courses, topics: [String: [String]] }
/// fixtures/topic_searches.json
private struct Searches: Decodable { let searches: [String: [String]]; let nonsense: [String] }

private func read<T: Decodable>(_ path: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(contentsOf: repository.appending(path: path)))
}

@Suite struct TopicSearchTests {
    /// The first topic a student sees for what they typed.
    @Test(arguments: [
        ("krebs", "citric_acid_cycle"), ("the Kreb’s cycle", "citric_acid_cycle"), ("TCA", "citric_acid_cycle"), ("DNA replication", "dna_replication"),
        ("lac operon", "bacterial_gene_control"), ("SN1", "alcohol_reactions"), ("sn2 reactions", "alcohol_reactions"), ("SN1/SN2", "alcohol_reactions"),
        ("snell", "reflection_and_refraction"), ("Snells law", "reflection_and_refraction"), ("ohm", "resistance"), ("Ohm's law", "resistance"),
        ("ideal gas", "gas_laws"), ("piaget", "cognitive_development"), ("Freud", "personality"), ("erikson", "identity_theories"), ("gene expression", "gene_regulation"),
        ("michaelis menten", "enzyme_kinetics"), ("β-oxidation", "fatty_acid_oxidation"), ("le châtelier", "chemical_equilibrium"), ("PV=nRT", "gas_laws"),
        ("na/k pump", "active_transport"), ("ETC", "electron_transport_chain"), ("kinematics", "motion"),
        ("natural selection", "natural_selection"), ("mitosis", "mitosis"), ("autonomic", "autonomic_nervous_system"), ("calorimetry", "heat_and_calorimetry"),
        ("attenuation", "bacterial_gene_control"), ("cofactor", "cofactors_and_vitamins"), ("ΔG", "free_energy_and_equilibrium"), ("species", "speciation"),
    ])
    func everydayNamesFindTheirTopic(_ text: String, _ id: String) throws {
        #expect(try shared.get().search(text).first?.id == id, "\(text)")
    }

    /// What a student would type finds the broad topic among the first three, and nonsense finds nothing.
    @Test func realisticSearchesFindTheirTopic() throws {
        let syllabus = try shared.get(), list: Searches = try read("fixtures/topic_searches.json")
        let broad = Set(syllabus.topics.filter { $0.parentID == nil }.map(\.id)), texts = list.searches.values.joined()
        #expect(Set(list.searches.keys) == broad && texts.count >= 300)
        for (id, texts) in list.searches {
            for text in texts {
                let found = syllabus.search(text, broadOnly: true).prefix(3).map(\.id)
                #expect(found.contains(id), "\(text): \(found)")
            }
        }
        for text in list.nonsense { #expect(syllabus.search(text, broadOnly: true).isEmpty, "\(text)") }
    }

    /// Searches written by someone who had not seen the words, with the topics that would be right.
    @Test func searchesWrittenBlindFindTheirTopic() throws {
        let syllabus = try shared.get(), list: [String: [String]] = try read("fixtures/blind_searches.json")
        #expect(list.count == 280)
        for (text, right) in list {
            let found = syllabus.search(text).prefix(3).map(\.id), broad = syllabus.search(text, broadOnly: true).prefix(3).map(\.id)
            guard !right.isEmpty else { #expect(found.isEmpty && broad.isEmpty, "\(text): \(found)"); continue }
            #expect(right.contains(where: found.contains), "\(text): \(found)")
            #expect(right.contains { broad.contains(syllabus.broadTopic(of: $0)?.id ?? "") }, "\(text): \(broad)")
        }
    }

    /// Words from the same list and from its review, each to the topic whose cards or questions are about it.
    @Test(arguments: [
        ("gene flow", "evolution"), ("gene migration", "evolution"), ("genetic drift", "genetic_drift"), ("zymogen", "zymogens"), ("Western blot", "protein_electrophoresis"),
        ("Western blot", "dna_detection"), ("Big 5", "personality"), ("habituation", "habituation"), ("EEG", "brain_regions"), ("EEG", "sleep"), ("ADP", "atp_and_phosphoryl_transfer"),
        ("HCl", "acid_strength"), ("HCl", "mouth_to_stomach"), ("H₂O", "ph_and_water"), ("hormone-sensitive lipase", "fat_transport"), ("opsonization", "antibodies_and_antigens"),
        ("histidine", "amino_acids"),
    ])
    func aWordLeadsToWhereItIsTaught(_ text: String, _ id: String) throws {
        let found = try shared.get().search(text).prefix(2).map(\.id)
        #expect(found.contains(id), "\(text): \(found)")
    }

    /// As the app compares them: "the Krebs cycle" and "Krebs cycles" are "Krebs cycle".
    @Test func aWordIsOnOneBroadTopicUnlessShared() throws {
        struct Shared: Decodable { let shared: [String] }
        let syllabus = try shared.get(), words: Words = try read("curriculum/search_words.json"), list: Shared = try read("curriculum/search_words.json")
        func whole(_ text: String) -> String { SearchWord.split(text).map { SearchWord($0).form }.joined() }
        var broad: [String: Set<String>] = [:]
        for topic in syllabus.topics { broad[whole(topic.name), default: []].insert(syllabus.broadTopic(of: topic.id)!.id) }
        for (id, names) in words.topics { for name in names { broad[whole(name), default: []].insert(syllabus.broadTopic(of: id)!.id) } }
        let declared = Set(list.shared.map(whole))
        #expect(Set(broad.filter { $1.count > 1 }.keys) == declared)
        // The content check has its own copy of these rules, tested with the same words.
        #expect(whole("the Krebs cycle") == whole("Krebs cycles") && whole("mitochondria") == "mitochondri+a" && whole("Vitamin A") == "vitamina" && whole("β-lenses") == "betalens")
    }

    /// The first result for a word is a topic that has it, or that is called that. So no word leads to a surprising topic.
    @Test func everyWordFindsItsTopicAndNoSurprisingOne() throws {
        let syllabus = try shared.get(), words: Words = try read("curriculum/search_words.json")
        func whole(_ text: String) -> String { SearchWord.split(text).map { SearchWord($0).form }.joined() }
        var owners: [String: Set<String>] = [:]
        for (id, names) in words.topics { for name in names { owners[whole(name), default: []].insert(id) } }
        for topic in syllabus.topics { owners[whole(topic.name), default: []].insert(topic.id) }
        for (id, names) in words.topics {
            let broad = try #require(syllabus.broadTopic(of: id)?.id, "\(id)")
            for name in names {
                let found = syllabus.search(name, broadOnly: true).prefix(3).map(\.id), first = syllabus.search(name).first?.id ?? ""
                #expect(found.contains(broad), "\(id): \(name) finds \(found)")
                #expect(owners[whole(name)]!.contains(first), "\(id): \(name) finds \(first)")
            }
        }
        for topic in syllabus.topics { #expect(syllabus.search(topic.name).first == topic, "\(topic.name)") }
    }

    @Test func aCourseFindsItsTopics() throws {
        let syllabus = try shared.get(), words: Words = try read("curriculum/search_words.json")
        for (discipline, names) in words.courses {
            for name in names {
                let found = Set(syllabus.search(name, broadOnly: true)), taught = syllabus.topics.filter { $0.parentID == nil && $0.disciplines.contains(discipline) }
                #expect(!taught.isEmpty && found.isSuperset(of: taught), "\(name)")
                #expect(!syllabus.matches(name, ownNamesOnly: true).contains { $0.strength == .course }, "cards are not searched by course")
            }
        }
        #expect(syllabus.search("orgo alcohols", broadOnly: true).first?.id == "alcohols")
    }

    /// One wrong, missing, extra or swapped letter.
    @Test(arguments: [
        ("glycolisis", "glucose_pathways"), ("nuerons", "neurons"), ("mitocondria", "organelles"), ("evoluton", "evolution"), ("enzimes", "enzymes"),
        ("amno acids", "amino_acids"), ("cell divison", "cell_division"), ("schizophernia", "psychological_disorders"), ("nmeory", nil), ("cars", nil), ("paris", nil),
        ("glycolsyiss", nil), ("sn3", nil),
    ])
    func oneSmallTypoIsForgiven(_ text: String, _ id: String?) throws {
        #expect(try shared.get().search(text, broadOnly: true).first?.id == id, "\(text)")
    }

    @Test func anExactMatchIsNeverBelowALooseOne() throws {
        let syllabus = try shared.get(), list: Searches = try read("fixtures/topic_searches.json")
        for text in list.searches.values.joined() {
            let strengths = syllabus.matches(text).map(\.strength)
            #expect(strengths == strengths.sorted(), "\(text)")
            #expect(!strengths.contains(.typo) || strengths.allSatisfy { $0 == .typo }, "\(text)")
        }
        #expect(syllabus.matches("cell theory").first?.strength == .name && syllabus.matches("krebs cycle").first?.strength == .otherName)
        #expect(syllabus.matches("glycolisis", ownNamesOnly: true).isEmpty, "cards are searched as typed")
    }

    @Test(arguments: [
        ["ovum", "ova"], ["bacterium", "bacteria"], ["nucleus", "nuclei"], ["artery", "arteries", "Artery's"], ["lens", "lenses"], ["reflex", "reflexes"],
        ["Hess", "Hess's", "hess’s"], ["Hückel", "huckel"], ["virus", "viruses"],
    ])
    func formsOfAWordAreTheSame(_ words: [String]) {
        #expect(Set(words.map { SearchWord.split($0).map { SearchWord($0).form } }).count == 1, "\(words)")
    }

    @Test func smallWordsAndPunctuationDoNotCount() {
        #expect(SearchWord.split("The structure of the atom!") == ["structure", "atom"] && SearchWord.split("vitamin A") == ["vitamin", "a"])
        #expect(SearchWord.split("x-ray") == ["x", "ray"] && SearchWord.split("the") == ["the"] && SearchWord.split(" ’ ").isEmpty)
    }

    /// Counted in processor time, since other work shares the Mac.
    private func milliseconds(_ work: () -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        work()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000
    }

    /// Less than 10 ms for most letters typed, even in a debug build, once the index is ready. Alone it takes under 1 ms, and 5 at most.
    /// A single letter gets more room, since on a busy Mac even processor time varies several times over.
    @Test func aLetterTypedIsSearchedQuickly() throws {
        let syllabus = try loadLibrary().syllabus, cold = milliseconds(syllabus.prepareSearch)
        var times: [Double] = []
        for text in ["electron transport chain", "fundamental attribution eror", "qwertyuiop"] {
            for end in text.indices.dropFirst() {
                let typed = String(text[..<end])
                // The best of three: on a busy Mac, one slow try says nothing about the search.
                times.append((0..<3).map { _ in milliseconds { _ = syllabus.search(typed, broadOnly: true) } }.min()!)
                #expect(times.last! < 100, "\(typed): \(times.last!) ms")
            }
        }
        let typical = times.sorted()[times.count / 2]
        #expect(typical < 10)
        #expect(milliseconds(syllabus.prepareSearch) < 1, "built once")
        print("SEARCH cold \(cold) ms, first \(times[0]) ms, slowest \(times.max()!) ms, typical \(typical) ms")
    }

    @Test func aMistakeInTheWordsIsAnError() throws {
        let syllabus = try Data(contentsOf: repository.appending(path: "curriculum/syllabus.json"))
        for words in [#"{"schema_version":1,"courses":{},"topics":{"gone":["word"]}}"#, #"{"schema_version":2,"courses":{},"topics":{}}"#, "{"] {
            #expect(throws: (any Error).self) { try Syllabus(syllabus, searchWords: Data(words.utf8)) }
        }
        let plain = try Syllabus(syllabus)
        #expect(plain.search("glycolysis").first?.id == "glycolysis" && plain.search("krebs").isEmpty)
    }

    @Test func aTopicsOwnNameComesBeforeAnEverydayOne() throws {
        let found = try shared.get().search("transcription").map(\.id)
        #expect(found.first == "transcription" && found.contains("eukaryotic_transcription_control"))
    }

    @Test func shortNamesOnlyMatchTheStartOfAWord() throws {
        let syllabus = try shared.get()
        // "Attenuation" and "potential" hold these letters.
        #expect(!syllabus.search("ten").contains { $0.id == "sound_speed_and_intensity" })
        #expect(syllabus.search("krebs zzz").isEmpty && syllabus.search("  ").isEmpty && syllabus.search("’").isEmpty)
        #expect(!syllabus.search("the").isEmpty, "small words count while nothing else is typed")
    }

    /// The session page lists only broad topics.
    @Test(arguments: [
        ("krebs", "citric_acid_cycle"), ("lac operon", "gene_regulation"), ("SN2", "alcohols"), ("Snell’s law", "optics"), ("ohm", "circuits"), ("ideal gas", "gases"),
        ("piaget", "cognition"), ("freud", "personality"), ("glycolysis", "glucose_pathways"), ("glycolysis gluconeogenesis", "glucose_pathways"),
        ("mitosis", "cell_division"), ("bones", "skeletal_system"), ("blood", "circulatory_system"), ("hormones", "endocrine_system"), ("alcohol", "alcohols"),
        ("Arrhenius", "reaction_kinetics"), ("natural selection", "evolution"), ("biochem amino", "amino_acids"),
        ("antibody", "immune_system"), ("antibodies", "immune_system"), ("artery", "circulatory_system"), ("ovary", "reproductive_system"),
        ("prokaryote", "prokaryotic_cells"), ("ΔG", "bioenergetics"), ("ΔH", "thermodynamics"), ("carbs", "carbohydrates"), ("gas", "gases"),
    ])
    func everydayNamesFindTheirBroadTopic(_ text: String, _ id: String) throws {
        #expect(try shared.get().search(text, broadOnly: true).first?.id == id, "\(text)")
    }

    @Test func aWordInsideAnotherComesLast() throws {
        // "Backbone" holds "bone", which is no reason to list it above the skeleton.
        let found = try shared.get().search("bone")
        let inside = try #require(found.firstIndex { !$0.name.lowercased().split(separator: " ").contains { $0.hasPrefix("bone") } && $0.name.lowercased().contains("bone") })
        #expect(found.prefix(inside).contains { $0.id == "bone_tissue" })
    }

    @Test func broadOnlyNamesEachBroadTopicOnce() throws {
        let syllabus = try shared.get()
        #expect(syllabus.search("SN2", broadOnly: true).map(\.id) == ["alcohols"])
        for text in ["cell", "acid", "freud"] {
            let found = syllabus.search(text, broadOnly: true)
            #expect(!found.isEmpty && found.allSatisfy { $0.parentID == nil } && Set(found).count == found.count)
        }
    }
}
