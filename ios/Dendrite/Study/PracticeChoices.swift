import DendriteCore
import Foundation

/// The topics a session can be on, in the order the page shows them. Each topic is listed once.
struct PracticeChoices {
    typealias Row = PracticeModel.TopicGroup.Row
    struct Suggestion: Identifiable {
        let row: Row
        let reason: String?
        var id: String { row.id }
    }
    struct Section: Identifiable {
        let name: String
        let groups: [PracticeModel.TopicGroup]
        var id: String { name }
    }

    static let maximumSuggestions = 2

    /// Topics with missed questions that can come back now, the most first.
    let due: [Row]
    let suggested: [Suggestion]
    /// Everything else, by exam section and then category.
    let sections: [Section]
    let rows: [Row]

    @MainActor init(_ model: PracticeModel) {
        let groups = model.groups
        rows = groups.flatMap(\.topics)
        due = rows.enumerated().filter { $0.element.standing.due > 0 }
            .sorted { ($1.element.standing.due, $0.offset) < ($0.element.standing.due, $1.offset) }.map(\.element)
        var listed = Set(due.map(\.id)), suggested: [Suggestion] = []
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        for (id, reason) in model.topicSuggestions where suggested.count < Self.maximumSuggestions {
            guard let row = byID[id], row.standing.unused > 0, listed.insert(id).inserted else { continue }
            suggested.append(Suggestion(row: row, reason: reason))
        }
        self.suggested = suggested
        var sections: [Section] = []
        for group in groups {
            let rest = group.topics.filter { !listed.contains($0.id) }
            guard !rest.isEmpty else { continue }
            let group = PracticeModel.TopicGroup(id: group.id, name: group.name, section: group.section, topics: rest)
            if sections.last?.name == group.section {
                sections[sections.count - 1] = Section(name: group.section, groups: sections[sections.count - 1].groups + [group])
            } else {
                sections.append(Section(name: group.section, groups: [group]))
            }
        }
        self.sections = sections
    }

    /// The student's choice or the topic they were sent here for, and otherwise the first with something to do.
    func selected(_ id: String?) -> Row? {
        rows.first { $0.id == id } ?? due.first ?? suggested.first?.row ?? rows.first { $0.standing.unused > 0 } ?? rows.first
    }
}

extension PracticeModel {
    /// Lately means this many days.
    private static let recentDays = 14

    /// The topic the student was sent here for, then lessons logged lately, then topics practiced lately. A topic can repeat.
    var topicSuggestions: [(topicID: String, reason: String?)] {
        guard let syllabus = study.starter?.syllabus else { return [] }
        func recent(_ moment: StudyMoment) -> Int? { let days = now.days(since: moment); return (0...Self.recentDays).contains(days) ? days : nil }
        var found: [(topicID: String, reason: String?)] = suggestedTopicID.map { [($0, nil)] } ?? []
        let lessonTopics = TopicStrengths.LessonTopics(syllabus)
        for lesson in study.lessons {
            guard let days = recent(lesson.occurred), let topic = study.curriculum.topics.first(where: { $0.id == lesson.topicID }),
                let id = lessonTopics.broadTopic(of: topic) else { continue }
            found.append((id, "You logged this \(StudyModel.ago(days))"))
        }
        for use in bank.record.uses.reversed() where use.optionID != nil || use.wasHinted {
            guard let days = recent(use.used), let question = bank.question(use.questionID), !found.contains(where: { $0.topicID == question.topicID }) else { continue }
            found.append((question.topicID, "You practiced this \(StudyModel.ago(days))"))
        }
        return found
    }

    /// Topics holding every word, the closest first: by name, then by an everyday name, then by what the topic covers.
    func search(_ text: String) -> [TopicGroup.Row] {
        let words = Self.words(text)
        guard !words.isEmpty, let syllabus = study.starter?.syllabus else { return [] }
        let covered = Dictionary(grouping: syllabus.topics.filter { $0.parentID != nil }) { syllabus.broadTopic(of: $0.id)?.id ?? "" }
        func rank(_ row: TopicGroup.Row, _ group: TopicGroup) -> Int? {
            var known: [String] = []
            let layers = [[row.name], Self.everydayNames[row.id] ?? [], (covered[row.id] ?? []).map(\.name), [group.name, group.section]]
            for (rank, names) in layers.enumerated() {
                known += names.flatMap(Self.words)
                if words.allSatisfy({ word in known.contains { $0.hasPrefix(word) } }) { return rank }
            }
            return nil
        }
        return groups.flatMap { group in group.topics.compactMap { row in rank(row, group).map { (row, $0) } } }
            .enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map(\.element.0)
    }

    private static func words(_ text: String) -> [String] {
        text.replacing("’", with: "").replacing("'", with: "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// What people call a topic when its syllabus name says it another way.
    static let everydayNames: [String: [String]] = [
        "enzyme_control": ["Km Vmax", "Lineweaver-Burk", "competitive inhibitor", "enzyme kinetics"],
        "nonenzymatic_proteins": ["hemoglobin", "myoglobin"],
        "nucleic_acids": ["DNA structure", "RNA structure", "Watson-Crick"],
        "dna_replication": ["DNA replication", "DNA polymerase", "Okazaki fragments", "telomerase"],
        "genetic_code": ["codon table", "central dogma", "mutations"],
        "transcription": ["mRNA synthesis", "RNA polymerase"],
        "translation": ["protein synthesis", "tRNA"],
        "chromosome_organization": ["chromatin", "histones"],
        "gene_regulation": ["gene expression", "lac operon", "trp operon", "epigenetics"],
        "biotechnology": ["PCR", "gel electrophoresis", "Southern blot", "Western blot", "CRISPR", "cloning"],
        "mendelian_genetics": ["Punnett square", "dominant recessive"],
        "genetic_analysis": ["Hardy-Weinberg", "Punnett square"],
        "evolution": ["natural selection", "Darwin"],
        "bioenergetics": ["Gibbs free energy", "delta G", "ATP"],
        "carbohydrates": ["sugars", "glucose"],
        "glucose_pathways": ["glycolysis", "PPP", "gluconeogenesis"],
        "metabolic_regulation": ["glycogenesis", "glycogenolysis"],
        "citric_acid_cycle": ["Krebs cycle", "TCA cycle"],
        "fat_and_protein_metabolism": ["beta oxidation", "fatty acid oxidation", "ketogenesis"],
        "oxidative_phosphorylation": ["ETC", "electron transport chain", "ATP synthase", "chemiosmosis"],
        "fuel_integration": ["insulin glucagon", "metabolism"],
        "plasma_membrane": ["cell membrane", "phospholipid bilayer", "sodium potassium pump", "osmosis"],
        "cytoskeleton": ["microtubules", "actin"],
        "cell_division": ["mitosis"],
        "embryogenesis": ["germ layers", "embryology"],
        "development": ["stem cells", "differentiation"],
        "nervous_system": ["autonomic", "fight or flight"],
        "neurons": ["action potential", "nerve cells"],
        "receptor_signaling": ["GPCR"],
        "endocrine_system": ["hormones", "thyroid", "pituitary"],
        "respiratory_system": ["lungs", "breathing"],
        "circulatory_system": ["heart", "cardiovascular", "blood"],
        "immune_system": ["antibodies", "B cells T cells"],
        "digestive_system": ["GI tract", "stomach", "gastrointestinal"],
        "excretory_system": ["kidney", "renal", "nephron"],
        "skeletal_system": ["bones"],
        "motion": ["kinematics", "projectile"],
        "forces": ["Newtons laws", "friction"],
        "mechanical_equilibrium": ["torque", "levers"],
        "mechanical_energy": ["kinetic energy", "potential energy"],
        "waves_basics": ["simple harmonic motion", "springs", "pendulum"],
        "fluids": ["Bernoulli", "Archimedes", "buoyancy", "Pascal", "Poiseuille"],
        "gases": ["ideal gas law", "PV=nRT", "Boyle", "Charles", "Dalton"],
        "electrostatics": ["Coulomb", "electric charge"],
        "circuits": ["Ohms law", "Kirchhoff", "resistors", "electricity"],
        "magnetism": ["Lorentz force"],
        "electrochemistry": ["galvanic", "electrolytic cell", "redox"],
        "sound": ["Doppler"],
        "light": ["electromagnetic spectrum", "Youngs double slit"],
        "spectroscopy": ["NMR", "IR", "UV-Vis"],
        "optics": ["Snells law", "lenses", "mirrors", "refraction"],
        "nucleus_of_the_atom": ["radioactivity", "half-life", "nuclear"],
        "electronic_structure": ["Bohr", "quantum numbers", "photoelectric effect"],
        "periodic_table": ["electronegativity", "periodic trends"],
        "acids_and_bases": ["pH", "pKa", "buffers", "Henderson-Hasselbalch"],
        "solubility": ["Ksp", "molarity"],
        "covalent_bonding": ["VSEPR", "hybridization", "Lewis"],
        "stereochemistry": ["chirality", "enantiomers", "R and S"],
        "intermolecular_forces": ["hydrogen bonds", "van der Waals", "IMF"],
        "separations": ["chromatography", "distillation", "HPLC"],
        "alcohols": ["SN1", "SN2", "nucleophilic substitution"],
        "aldehydes_and_ketones": ["carbonyl", "aldol"],
        "acid_derivatives": ["esters", "amides", "anhydrides"],
        "thermodynamics": ["enthalpy", "entropy", "calorimetry", "Hess"],
        "reaction_kinetics": ["rate law", "Arrhenius", "activation energy"],
        "chemical_equilibrium": ["Le Chatelier", "Keq"],
        "sensation": ["Weber", "signal detection"],
        "perception": ["Gestalt", "depth perception"],
        "cognition": ["Piaget", "heuristics", "IQ"],
        "consciousness": ["sleep stages", "REM", "drugs"],
        "memory": ["working memory", "long-term memory"],
        "language": ["Chomsky", "Broca", "Wernicke"],
        "emotion": ["James-Lange", "Cannon-Bard", "Schachter-Singer"],
        "stress": ["cortisol"],
        "personality": ["Freud", "Big Five", "psychoanalytic", "Maslow"],
        "psychological_disorders": ["depression", "schizophrenia", "DSM"],
        "motivation": ["Maslow", "drive reduction"],
        "attitudes": ["cognitive dissonance", "Festinger"],
        "social_influence": ["bystander effect", "Milgram", "Asch", "social loafing"],
        "associative_learning": ["Pavlov", "Skinner", "reinforcement", "classical conditioning", "operant conditioning"],
        "observational_learning": ["Bandura", "Bobo doll", "modeling"],
        "persuasion": ["elaboration likelihood"],
        "identity_formation": ["Erikson", "Freud", "Kohlberg", "Vygotsky"],
        "attribution": ["fundamental attribution error", "attribution theory"],
        "self_presentation": ["Goffman", "impression management", "dramaturgy"],
        "sociological_theories": ["functionalism", "Marx", "Durkheim", "conflict theory", "symbolic interactionism"],
        "demographic_change": ["demographic transition", "Malthus"],
        "social_class": ["socioeconomic status", "SES", "social mobility"],
        "health_inequality": ["health disparities"],
    ]
}
