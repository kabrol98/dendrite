import DendriteCore
import Testing

private let shared = Result { try loadLibrary().syllabus }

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

    @Test func everyNameBelongsToARealTopicAndFindsIt() throws {
        let syllabus = try shared.get(), ids = Set(syllabus.topics.map(\.id))
        for (id, names) in Syllabus.everydayNames {
            #expect(ids.contains(id), "\(id)")
            #expect(!names.isEmpty && Set(names).count == names.count, "\(id)")
            for name in names { #expect(syllabus.search(name).contains { $0.id == id }, "\(id): \(name)") }
        }
        for topic in syllabus.topics { #expect(syllabus.search(topic.name).contains(topic), "\(topic.name)") }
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
