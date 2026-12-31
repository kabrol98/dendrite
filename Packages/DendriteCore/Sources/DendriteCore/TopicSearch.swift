import Foundation

extension Syllabus {
    /// Topics called exactly this, then those with every word in their name or in one of their `everydayNames`, in any order.
    /// Last come topics that need the words of the broader topic or the category too. Case, accents and punctuation don't
    /// matter: "Ohm’s law" is "ohms law".
    ///
    /// `broadOnly` puts the broad topic in place of a narrower one, for screens that list only those. It also finds a broad
    /// topic by words from different things it covers, such as "glycolysis gluconeogenesis".
    ///
    /// `ownNamesOnly` leaves out the topics that need the words of the broader topic or the category.
    public func search(_ text: String, broadOnly: Bool = false, ownNamesOnly: Bool = false) -> [Entry] {
        let typed = Self.plain(text).split(separator: " ").map(String.init)
        let telling = typed.filter { !Self.fillers.contains($0) }
        let words = (telling.isEmpty ? typed : telling).map(Self.stem)
        guard !words.isEmpty else { return [] }

        let whole = Self.phrase(text)
        /// Every word starts a word of the text.
        func starts(_ text: String) -> Bool { words.allSatisfy { text.contains(" " + $0) } }
        var tiers = Array(repeating: [Entry](), count: 7)
        for (topic, text) in zip(topics, searchTexts) {
            let tier: Int? =
                if text.name == whole { 0 }
                else if text.others.contains(whole) { 1 }
                else if starts(text.name) { 2 }
                else if text.others.contains(where: { starts(text.name + $0) }) { 3 }
                // "Peptide" is in "polypeptide", but "bone" is also in "backbone".
                else if words.allSatisfy(text.name.contains) { 4 }
                else if !ownNamesOnly, words.allSatisfy({ text.name.contains($0) || text.around.contains($0) }) { 5 }
                else if broadOnly, starts(text.covered) { 6 }
                else { nil }
            if let tier { tiers[tier].append(topic) }
        }
        guard broadOnly else { return tiers.flatMap { $0 } }
        var seen: Set<String> = []
        return tiers.flatMap { tier in tier.filter { $0.parentID == nil } + tier.filter { $0.parentID != nil } }
            .compactMap { broadTopic(of: $0.id) }.filter { seen.insert($0.id).inserted }
    }

    /// A topic's words as `search` compares them. Each text starts with a space, so a space and a word finds the start of a word.
    struct SearchText: Sendable {
        let name: String
        let others: [String]
        /// The broader topic and the category.
        let around: String
        /// For a broad topic: all its names, those of the topics under it, its category and its exam section. Otherwise empty.
        let covered: String
    }

    static func searchTexts(_ topics: [Entry], _ categories: [Category], sections: [String: String]) -> [SearchText] {
        let byID = Dictionary(uniqueKeysWithValues: topics.map { ($0.id, $0) })
        let categories = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        var under: [String: String] = [:]
        for topic in topics {
            // The loader has checked that parents end.
            var broad = topic
            while let parent = broad.parentID.flatMap({ byID[$0] }) { broad = parent }
            under[broad.id, default: ""] += ([phrase(topic.name)] + (phrases[topic.id] ?? [])).joined()
        }
        return topics.map { topic in
            let category = categories[topic.categoryID]
            return SearchText(
                name: phrase(topic.name), others: phrases[topic.id] ?? [],
                around: phrase("\(topic.parentID.flatMap { byID[$0]?.name } ?? "") \(category?.name ?? "")"),
                covered: topic.parentID == nil ? under[topic.id, default: ""] + phrase("\(category?.name ?? "") \(category.flatMap { sections[$0.section] } ?? "")") : "")
        }
    }

    /// Worked out once, since the syllabus can be loaded several times.
    private static let phrases = everydayNames.mapValues { $0.map(phrase) }
    private static let fillers: Set<String> = ["a", "an", "and", "in", "of", "the", "to", "vs"]
    private static let greek = ["α": "alpha", "β": "beta", "γ": "gamma", "δ": "delta", "λ": "lambda", "π": "pi", "σ": "sigma"]

    private static func plain(_ text: String) -> String {
        // The mapping makes "FADH₂" the same as "FADH2".
        var text = text.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        for (letter, name) in greek { text = text.replacing(letter, with: " \(name) ") }
        text.removeAll { "'’‘`".contains($0) }
        return text.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static func phrase(_ text: String) -> String { plain(text).split(separator: " ").map { " " + singular(String($0)) }.joined() }

    /// For a typed word, which only has to start a word of the text: "artery" also finds "arteries", and the other way round.
    private static func stem(_ word: String) -> String {
        if word.count > 5, word.hasSuffix("ies") { return String(word.dropLast(3)) }
        return word.count > 4 && word.hasSuffix("y") ? String(word.dropLast()) : singular(word)
    }

    /// "Enzymes" also finds "enzyme".
    private static func singular(_ word: String) -> String {
        word.count > 4 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }
}

extension Syllabus {
    /// What a student might type instead of a topic's name, by topic ID. Used only to find a topic, and never shown.
    /// Put a name on the narrowest topic that covers it. A test checks that every ID exists and every name finds its topic.
    public static let everydayNames: [String: [String]] = [
        // Proteins and enzymes
        "amino_acids": ["residues", "essential amino acids"],
        "amino_acid_chirality": ["L and D amino acids", "alpha carbon stereochemistry"],
        "amino_acid_ionization": ["isoelectric point", "pI", "zwitterion", "amino acid pKa"],
        "amino_acid_classes": ["R groups", "polar and nonpolar amino acids", "hydrophobic side chains", "acidic and basic amino acids"],
        "peptide_bonds": ["amide bond", "peptide hydrolysis"],
        "disulfide_bonds": ["disulfide bridge", "cystine"],
        "protein_structure_levels": ["primary structure", "quaternary structure"],
        "secondary_structure": ["alpha helix", "beta sheet", "beta pleated sheet"],
        "tertiary_structure": ["hydrophobic interactions", "salt bridge"],
        "protein_folding": ["denaturation", "chaperones", "hydrophobic effect"],
        "protein_electrophoresis": ["SDS-PAGE", "gel electrophoresis", "isoelectric focusing"],
        "ligand_binding": ["hemoglobin", "myoglobin", "oxygen dissociation curve"],
        "motor_proteins": ["kinesin", "dynein", "myosin"],
        "enzyme_classes": ["oxidoreductase", "transferase", "hydrolase", "lyase", "isomerase", "ligase", "kinase", "phosphatase"],
        "enzyme_energetics": ["enzyme catalysis", "enzyme activation energy", "transition state"],
        "enzyme_specificity": ["lock and key", "induced fit", "active site"],
        "cofactors_and_vitamins": ["cofactors", "coenzymes", "vitamin B", "vitamin C", "prosthetic group", "holoenzyme", "apoenzyme"],
        "enzyme_kinetics": ["Km", "Vmax", "kcat", "Lineweaver-Burk plot", "turnover number", "catalytic efficiency"],
        "cooperativity": ["Hill coefficient", "sigmoidal curve"],
        "enzyme_inhibition": ["competitive inhibitor", "noncompetitive inhibitor", "uncompetitive inhibitor", "mixed inhibition", "suicide inhibitor"],
        "feedback_regulation": ["negative feedback", "feedback inhibition"],
        "allosteric_enzymes": ["allostery", "allosteric regulation"],
        "covalent_modification": ["phosphorylation", "kinase", "phosphatase"],
        "zymogens": ["proenzyme", "trypsinogen", "pepsinogen"],

        // DNA, RNA and genes
        "nucleic_acids": ["RNA structure"],
        "nucleotides": ["nucleosides", "purines", "pyrimidines", "phosphodiester bond"],
        "dna_double_helix": ["Watson and Crick", "base pairing", "Chargaff's rule", "DNA structure"],
        "dna_melting": ["annealing", "Tm", "DNA denaturation"],
        "dna_replication": ["DNA replication", "replicating DNA", "DNA synthesis"],
        "replication_model": ["Meselson and Stahl", "semiconservative replication"],
        "replication_machinery": ["DNA polymerase", "helicase", "primase", "topoisomerase", "Okazaki fragments", "lagging strand", "leading strand", "origin of replication", "DNA ligase"],
        "telomere_replication": ["telomerase", "telomeres"],
        "dna_repair": ["mismatch repair", "nucleotide excision repair", "base excision repair", "proofreading", "thymine dimers"],
        "codons": ["codon table", "start codon", "stop codon", "central dogma"],
        "wobble_and_degeneracy": ["wobble base", "anticodon"],
        "coding_mutations": ["mutations", "missense", "nonsense", "silent mutation", "point mutation", "frameshift"],
        "transcription": ["RNA polymerase", "promoter", "TATA box", "mRNA synthesis"],
        "rna_types": ["tRNA", "rRNA", "mRNA"],
        "rna_processing": ["splicing", "introns and exons", "spliceosome", "5' cap", "poly-A tail"],
        "translation": ["tRNA", "protein synthesis", "initiation elongation termination"],
        "ribosomes": ["A P E sites", "70S and 80S"],
        "protein_modification": ["post-translational modification", "glycosylation", "ubiquitin"],
        "chromatin": ["histones", "nucleosome", "euchromatin", "heterochromatin"],
        "gene_regulation": ["gene expression", "control of gene expression"],
        "bacterial_gene_control": ["lac operon", "trp operon", "attenuation", "Jacob-Monod", "operator", "repressor", "inducible and repressible"],
        "eukaryotic_transcription_control": ["enhancer", "silencer", "transcription factor"],
        "gene_dosage": ["gene amplification", "gene duplication"],
        "rna_level_control": ["alternative splicing", "microRNA", "miRNA", "siRNA", "RNA interference"],
        "epigenetic_control": ["epigenetics", "histone acetylation", "imprinting"],
        "cancer_genes": ["cancer", "tumor suppressor", "proto-oncogene", "p53"],
        "biotechnology": ["lab techniques", "genetic engineering"],
        "cloning": ["restriction enzymes", "plasmid", "recombinant DNA", "vector", "cDNA library"],
        "dna_detection": ["gel electrophoresis", "Southern blot", "Northern blot", "Western blot", "blotting", "agarose gel"],
        "pcr_and_sequencing": ["polymerase chain reaction", "Sanger sequencing"],
        "gene_function_studies": ["knockout", "RT-PCR", "microarray"],
        "biotechnology_uses": ["gene therapy", "stem cells", "CRISPR"],

        // Heredity and evolution
        "dna_as_genetic_material": ["Hershey and Chase", "Griffith", "Avery", "transformation experiment"],
        "mendelian_genetics": ["Mendel", "Punnett square", "monohybrid cross", "dihybrid cross"],
        "genetics_vocabulary": ["phenotype", "homozygous", "heterozygous", "locus", "wild type"],
        "dominance_patterns": ["dominant and recessive", "codominance", "incomplete dominance", "penetrance", "expressivity", "recessive"],
        "meiosis": ["prophase I", "synapsis", "tetrad", "nondisjunction"],
        "linkage_and_crossing_over": ["independent assortment", "recombination", "chiasma", "linked genes"],
        "sex_linkage": ["X-linked", "Y-linked", "X inactivation"],
        "extranuclear_inheritance": ["mitochondrial inheritance", "cytoplasmic inheritance", "maternal inheritance"],
        "mutation": ["translocation", "inversion", "deletion", "insertion", "point mutation"],
        "genetic_drift": ["bottleneck", "founder effect", "gene flow"],
        "hardy_weinberg": ["allele frequency", "p2 + 2pq + q2"],
        "crosses_and_mapping": ["Punnett square", "recombination frequency", "centimorgan", "pedigree", "backcross"],
        "evolution": ["Darwin"],
        "natural_selection": ["natural selection", "directional selection", "stabilizing selection", "disruptive selection", "group selection", "survival of the fittest"],
        "speciation": ["reproductive isolation", "polymorphism", "inbreeding", "outbreeding"],

        // Metabolism
        "free_energy_and_equilibrium": ["Gibbs free energy", "delta G", "Keq", "spontaneous reaction"],
        "reaction_heat": ["endothermic", "exothermic"],
        "atp_and_phosphoryl_transfer": ["ATP hydrolysis", "phosphate group transfer"],
        "biological_redox": ["redox", "oxidation and reduction", "half-reactions"],
        "electron_carriers": ["NADH", "NAD+", "FADH2", "FAD", "NADPH", "flavoproteins"],
        "carbohydrates": ["sugars", "carbs"],
        "monosaccharides": ["glucose", "fructose", "galactose", "aldose", "ketose", "hexose", "pentose"],
        "sugar_stereochemistry": ["epimers", "anomers", "D and L sugars", "Fischer projection"],
        "sugar_rings": ["Haworth projection", "hemiacetal", "mutarotation", "pyranose", "furanose", "anomeric carbon"],
        "glycosidic_bonds": ["glycosidic linkage", "reducing sugar", "Tollens test", "Benedict's test"],
        "disaccharides": ["sucrose", "lactose", "maltose"],
        "polysaccharides": ["complex carbohydrates", "amylose", "amylopectin"],
        "glycolysis": ["hexokinase", "phosphofructokinase", "PFK-1", "pyruvate kinase", "Embden-Meyerhof pathway"],
        "fermentation": ["anaerobic respiration", "lactic acid", "ethanol fermentation"],
        "gluconeogenesis": ["Cori cycle", "making glucose"],
        "pentose_phosphate_pathway": ["PPP", "hexose monophosphate shunt", "G6PD"],
        "respiration_energy_yield": ["ATP yield", "cellular respiration", "substrate-level phosphorylation"],
        "glycogen_metabolism": ["glycogenesis", "glycogenolysis", "glycogen synthase", "glycogen phosphorylase"],
        "pathway_flux": ["rate-limiting step", "committed step"],
        "citric_acid_cycle": ["Krebs cycle", "TCA cycle", "tricarboxylic acid cycle"],
        "acetyl_coa_production": ["pyruvate dehydrogenase", "PDH complex", "pyruvate decarboxylation", "pyruvate oxidation"],
        "fatty_acid_structure": ["saturated and unsaturated fats", "omega-3"],
        "fat_transport": ["lipoproteins", "chylomicrons", "LDL", "HDL", "VLDL", "lipolysis", "bile salts"],
        "fatty_acid_oxidation": ["beta-oxidation", "carnitine shuttle"],
        "ketone_bodies": ["ketogenesis", "ketosis", "ketoacidosis"],
        "fat_synthesis": ["fatty acid synthesis", "lipogenesis", "fatty acid synthase"],
        "protein_catabolism": ["urea cycle", "transamination", "deamination", "proteolysis", "amino acid metabolism"],
        "oxidative_phosphorylation": ["oxphos", "aerobic respiration"],
        "electron_transport_chain": ["ETC", "cytochrome c", "coenzyme Q", "ubiquinone", "complex I"],
        "atp_synthase": ["chemiosmosis", "proton motive force", "chemiosmotic coupling"],
        "respiration_control": ["cyanide", "uncouplers", "uncoupling", "oligomycin"],
        "mitochondria_and_cell_death": ["reactive oxygen species", "free radicals"],
        "fuel_integration": ["metabolism"],
        "metabolic_hormones": ["insulin", "glucagon", "epinephrine", "cortisol"],
        "tissue_fuel_use": ["fasting", "starvation", "fed state"],
        "body_mass_regulation": ["leptin", "ghrelin", "BMI"],

        // Cells, microbes and development
        "plasma_membrane": ["cell membrane", "fluid mosaic model"],
        "membrane_lipids": ["phospholipid bilayer", "phospholipids", "cholesterol"],
        "membrane_fluidity": ["integral proteins", "peripheral proteins"],
        "osmosis_and_diffusion": ["osmotic pressure", "tonicity", "hypertonic", "hypotonic", "isotonic", "passive transport", "facilitated diffusion", "colligative properties", "van't Hoff factor"],
        "active_transport": ["sodium-potassium pump", "Na+/K+ ATPase", "symport", "antiport", "secondary active transport"],
        "vesicle_traffic": ["phagocytosis", "pinocytosis", "receptor-mediated endocytosis", "clathrin"],
        "cell_junctions": ["tight junctions", "gap junctions", "desmosomes"],
        "organelles": ["cell organelles"],
        "nucleus": ["nucleolus", "nuclear envelope", "nuclear pore"],
        "mitochondria": ["mitochondrion", "powerhouse", "endosymbiotic theory"],
        "secretory_pathway": ["rough ER", "smooth ER", "Golgi apparatus", "signal sequence"],
        "cytoskeletal_filaments": ["microtubules", "microfilaments", "intermediate filaments", "actin"],
        "cilia_and_centrioles": ["centrosome", "9+2"],
        "epithelial_and_connective_tissue": ["epithelial cells", "simple squamous", "columnar", "tissue types"],
        "prokaryotic_cells": ["bacteria", "prokaryotes"],
        "prokaryote_domains_and_shapes": ["archaea", "cocci", "bacilli", "spirilli"],
        "prokaryote_structure": ["Gram stain", "Gram positive and negative", "peptidoglycan", "flagellum"],
        "bacterial_reproduction": ["binary fission", "lag phase", "log phase", "exponential growth"],
        "bacterial_adaptation": ["antibiotic resistance", "anaerobes", "aerobes", "symbiosis", "chemotaxis"],
        "bacterial_genetics": ["conjugation", "transformation", "transduction", "transposons", "plasmids", "F factor"],
        "virus_structure": ["capsid", "bacteriophage", "viral envelope"],
        "viral_replication": ["lytic cycle", "lysogenic cycle"],
        "retroviruses": ["HIV", "reverse transcriptase"],
        "mitosis": ["mitosis", "prophase", "metaphase", "anaphase", "telophase", "cytokinesis", "spindle", "kinetochore"],
        "cell_cycle": ["interphase", "G1", "S phase", "G2", "cyclins", "CDK"],
        "gametogenesis": ["spermatogenesis", "oogenesis", "sperm", "ovum"],
        "reproductive_sequence": ["pregnancy", "gestation", "placenta"],
        "embryogenesis": ["embryology"],
        "early_embryo": ["zygote", "morula", "blastocyst", "implantation", "acrosome reaction"],
        "gastrulation_and_germ_layers": ["ectoderm", "mesoderm", "endoderm", "gastrula"],
        "neurulation": ["neural tube", "notochord", "neural plate"],
        "cell_specialization": ["differentiation", "determination", "totipotent", "pluripotent", "stem cells"],
        "developmental_signaling": ["induction", "morphogens", "cell migration"],
        "cell_death_and_aging": ["programmed cell death", "senescence"],

        // Nerves, hormones and body systems
        "nervous_system": ["CNS", "PNS", "central nervous system", "peripheral nervous system"],
        "autonomic_nervous_system": ["autonomic", "ANS", "fight or flight", "rest and digest"],
        "reflexes": ["reflex arc", "knee jerk"],
        "neurons": ["nerve cells"],
        "neuron_structure": ["axon", "dendrites", "soma", "myelin sheath", "glial cells", "Schwann cells", "oligodendrocytes", "nodes of Ranvier"],
        "synapses": ["neurotransmitters", "EPSP", "IPSP", "neuromuscular junction"],
        "membrane_and_action_potentials": ["depolarization", "hyperpolarization", "refractory period", "resting membrane potential", "threshold potential", "saltatory conduction"],
        "nernst_and_concentration_cells": ["Nernst potential", "equilibrium potential"],
        "gated_ion_channels": ["voltage-gated channels", "ligand-gated channels"],
        "g_protein_receptors": ["GPCR", "G proteins"],
        "steroids_and_terpenes": ["steroid", "cholesterol", "terpenoids", "isoprene"],
        "endocrine_system": ["hormones"],
        "endocrine_glands": ["thyroid", "adrenal glands", "pancreas", "pineal", "parathyroid", "calcitonin", "cortisol", "aldosterone"],
        "neuroendocrine_control": ["HPA axis", "anterior pituitary", "posterior pituitary", "oxytocin", "ADH", "vasopressin", "ACTH", "TSH", "growth hormone"],
        "hormone_types": ["steroid hormones", "peptide hormones", "amino acid derived hormones"],
        "second_messengers": ["cAMP", "IP3", "DAG", "adenylyl cyclase"],
        "respiratory_system": ["lungs"],
        "breathing_mechanics": ["diaphragm", "tidal volume", "vital capacity", "surfactant", "inhalation and exhalation"],
        "airway_defense": ["mucociliary", "mucus", "nose hairs"],
        "alveolar_gas_exchange": ["alveoli", "Henry's law"],
        "breathing_control": ["bicarbonate buffer", "respiratory acidosis", "respiratory alkalosis", "hyperventilation"],
        "circulatory_system": ["cardiovascular system"],
        "heart_and_circuits": ["systole", "diastole", "cardiac output", "SA node", "atria and ventricles", "heart valves", "pulmonary circulation"],
        "blood_vessels": ["arteries", "veins", "capillaries", "Starling forces", "hydrostatic and oncotic pressure"],
        "blood": ["blood", "red blood cells", "erythrocytes", "platelets", "plasma", "blood types", "ABO", "clotting cascade", "hematocrit"],
        "blood_gas_transport": ["hemoglobin", "Bohr effect", "oxygen dissociation curve", "carbonic anhydrase"],
        "lymphatic_system": ["lymph nodes"],
        "immune_cells": ["B cells and T cells", "T cells", "B cells", "macrophages", "neutrophils", "white blood cells", "leukocytes", "lymphocytes", "innate immunity"],
        "lymphoid_tissues": ["thymus", "spleen", "bone marrow"],
        "antibodies_and_antigens": ["antibodies", "antibody", "immunoglobulins", "epitope"],
        "adaptive_responses": ["MHC", "adaptive immunity", "clonal selection", "autoimmune disease", "memory cells", "vaccines"],
        "digestive_system": ["gastrointestinal", "GI tract", "digestion"],
        "mouth_to_stomach": ["saliva", "amylase", "peristalsis", "gastric acid", "pepsin", "parietal cells", "chief cells"],
        "liver_bile_and_pancreas": ["gallbladder", "lipase", "trypsin", "bile salts"],
        "intestines": ["small intestine", "large intestine", "colon", "villi", "microvilli", "duodenum", "jejunum", "ileum"],
        "digestion_control": ["gastrin", "secretin", "CCK", "cholecystokinin", "enteric nervous system"],
        "excretory_system": ["renal system", "kidneys"],
        "nephron": ["glomerulus", "Bowman's capsule", "loop of Henle", "proximal tubule", "distal tubule", "collecting duct"],
        "urine_formation": ["filtration", "reabsorption", "secretion", "countercurrent multiplier", "aldosterone", "ADH", "renin", "RAAS"],
        "urine_storage": ["bladder", "urination", "ureter", "urethra"],
        "reproductive_anatomy": ["testes", "ovaries", "uterus", "fallopian tubes"],
        "reproductive_hormones": ["menstrual cycle", "estrogen", "progesterone", "testosterone", "LH", "FSH", "ovulation", "hCG"],
        "muscle_types": ["skeletal muscle", "smooth muscle", "cardiac muscle", "fast twitch", "slow twitch"],
        "sarcomere_contraction": ["sliding filament model", "actin and myosin", "troponin", "tropomyosin", "sarcoplasmic reticulum", "cross-bridge cycle"],
        "muscle_control": ["motor units", "neuromuscular junction", "oxygen debt"],
        "bones_and_joints": ["synovial joint", "axial skeleton", "appendicular skeleton"],
        "bone_tissue": ["osteoblasts", "osteoclasts", "osteocytes", "hydroxyapatite", "bone remodeling", "calcium homeostasis", "vitamin D"],
        "skin_structure": ["epidermis", "dermis", "keratinocytes", "melanocytes", "integumentary system"],
        "skin_homeostasis": ["thermoregulation", "sweat glands", "vasodilation", "vasoconstriction"],

        // Physics
        "motion": ["kinematics"],
        "vectors": ["scalars", "vector components"],
        "velocity_and_acceleration": ["projectile motion", "free fall", "kinematic equations", "displacement"],
        "newtons_laws": ["Newton's second law", "F = ma", "inertia"],
        "friction_and_center_of_mass": ["static friction", "kinetic friction", "inclined plane", "center of gravity"],
        "mechanical_equilibrium": ["torque", "lever arm", "rotational equilibrium", "translational equilibrium"],
        "work": ["work-energy theorem", "mechanical advantage", "pulleys"],
        "mechanical_energy": ["kinetic energy", "potential energy", "conservation of energy", "springs", "Hooke's law"],
        "waves_basics": ["springs", "simple harmonic motion", "pendulum", "frequency and wavelength", "amplitude", "transverse and longitudinal waves"],
        "fluids": ["fluid dynamics"],
        "fluid_statics": ["Archimedes' principle", "Pascal's law", "hydrostatic pressure", "specific gravity", "buoyant force"],
        "fluid_flow": ["Poiseuille's law", "continuity equation", "Reynolds number", "laminar flow"],
        "bernoulli": ["Venturi effect", "Pitot tube", "Bernoulli's equation"],
        "gases": ["gas"],
        "gas_conditions": ["STP", "standard temperature and pressure", "Kelvin", "barometer"],
        "gas_laws": ["ideal gas", "ideal gas law", "PV = nRT", "Boyle's law", "Charles's law", "Avogadro's law", "Gay-Lussac's law", "combined gas law"],
        "kinetic_theory": ["kinetic molecular theory", "ideal gas", "Graham's law", "effusion", "Boltzmann constant", "root mean square speed"],
        "real_gases": ["van der Waals equation", "nonideal gas"],
        "partial_pressures": ["Dalton's law", "mole fraction"],
        "electrostatics": ["Coulomb's law", "static electricity", "electric charge"],
        "electric_fields": ["electric potential", "voltage", "equipotential lines", "dipole", "Gauss's law"],
        "circuits": ["electricity"],
        "current_and_voltage": ["Kirchhoff's laws", "electromotive force", "emf", "ammeter", "voltmeter"],
        "resistance": ["Ohm's law", "resistors", "resistivity", "series and parallel resistors"],
        "capacitors": ["capacitance", "dielectric"],
        "magnetism": ["Lorentz force", "right-hand rule", "magnets"],
        "electrochemistry": ["electrochemical cell", "anode and cathode", "redox"],
        "electrolytic_cells": ["electrolytic cell", "Faraday's law", "electroplating"],
        "galvanic_cells": ["voltaic cell", "salt bridge", "standard reduction potential", "Daniell cell"],
        "batteries": ["lead-acid battery", "nickel-cadmium", "NiCd"],
        "sound_speed_and_intensity": ["decibels", "attenuation"],
        "doppler_effect": ["Doppler shift", "sonic boom"],
        "resonance_and_ultrasound": ["harmonics", "pipes and strings", "fundamental frequency"],
        "electromagnetic_spectrum": ["EM spectrum", "photon energy", "Planck's constant", "speed of light", "visible light", "E = hf"],
        "interference_and_diffraction": ["double slit", "Young's experiment", "diffraction grating", "thin films", "X-ray diffraction"],
        "infrared_spectroscopy": ["IR", "IR spectroscopy"],
        "uv_visible_spectroscopy": ["UV-Vis", "Beer-Lambert law", "Beer's law", "absorbance", "conjugated systems"],
        "nmr": ["nuclear magnetic resonance", "chemical shift", "spin-spin splitting", "H NMR"],
        "optics": ["ray diagrams"],
        "reflection_and_refraction": ["Snell's law", "total internal reflection", "index of refraction", "critical angle", "prism"],
        "mirrors": ["concave mirror", "convex mirror", "focal length", "mirror equation"],
        "lenses": ["thin lens equation", "converging lens", "diverging lens", "magnification", "diopters", "microscope", "nearsighted", "farsighted", "myopia", "hyperopia", "chromatic aberration"],

        // General chemistry
        "nucleus_of_the_atom": ["nuclear"],
        "nuclear_composition": ["mass defect", "atomic mass", "strong nuclear force", "E = mc2"],
        "radioactive_decay": ["radioactivity", "half-life", "alpha decay", "beta decay", "gamma decay", "nuclear chemistry", "positron"],
        "mass_spectrometry": ["mass spec", "MS"],
        "quantum_numbers": ["quantum numbers", "Pauli exclusion principle", "Hund's rule", "Aufbau principle", "Heisenberg uncertainty principle", "subshells", "paramagnetic", "diamagnetic"],
        "atomic_spectra": ["Bohr", "Bohr model", "Rydberg", "Balmer series", "emission spectrum", "absorption spectrum"],
        "effective_nuclear_charge": ["Zeff"],
        "photoelectric_effect": ["Einstein", "work function"],
        "element_families": ["alkali metals", "halogens", "noble gases", "transition metals", "metalloids"],
        "periodic_trends": ["electronegativity", "ionization energy", "electron affinity", "atomic radius"],
        "moles_and_formulas": ["Avogadro's number", "empirical formula", "molecular formula", "molar mass", "molecular weight"],
        "oxidation_states": ["oxidation numbers", "oxidizing agent", "reducing agent", "disproportionation"],
        "balancing_and_yields": ["limiting reactant", "limiting reagent", "theoretical yield", "percent yield"],
        "acids_and_bases": ["Bronsted-Lowry", "Arrhenius acid", "Lewis acid", "conjugate base"],
        "ph_and_water": ["pH", "Kw", "pOH", "autoionization"],
        "acid_strength": ["Ka", "Kb", "acid dissociation constant"],
        "buffers": ["Henderson-Hasselbalch equation"],
        "ions_in_water": ["polyatomic ions", "hydration", "anions and cations", "electrolytes"],
        "solubility": ["Ksp", "solubility product", "saturated solution"],
        "concentration_units": ["molarity", "molality", "normality"],
        "common_ions_and_complexes": ["common ion effect", "complex ions", "ligand"],
        "titration": ["equivalence point", "titration curve", "indicators", "half-equivalence point"],
        "lewis_structures": ["Lewis dot structure", "octet rule"],
        "bond_polarity": ["dipole moment", "electronegativity difference"],
        "hybridization_and_shape": ["hybridization", "VSEPR", "sp3", "sp2", "molecular geometry", "bond angles"],
        "multiple_bonds": ["sigma and pi bonds", "bond length"],
        "intermolecular_forces": ["hydrogen bonding", "London dispersion forces", "van der Waals forces", "dipole-dipole", "IMF"],
        "laws_of_thermodynamics": ["first law of thermodynamics", "second law of thermodynamics", "entropy", "zeroth law"],
        "pv_work": ["adiabatic", "isothermal", "isobaric", "PV diagram"],
        "heat_and_calorimetry": ["calorimetry", "specific heat", "calorimeter", "conduction convection radiation", "thermal expansion", "q = mc delta T"],
        "enthalpy": ["Hess's law", "heat of formation", "bond dissociation energy", "delta H"],
        "phase_changes": ["phase diagram", "heat of fusion", "heat of vaporization", "triple point", "critical point", "boiling point", "melting point"],
        "reaction_kinetics": ["reaction rates", "chemical kinetics"],
        "rate_laws": ["reaction order", "rate-determining step", "rate constant", "first order", "second order"],
        "activation_energy": ["activation energy", "Arrhenius", "Arrhenius equation", "transition state", "catalysis"],
        "kinetic_vs_thermodynamic": ["kinetic control", "thermodynamic control"],
        "chemical_equilibrium": ["Le Chatelier's principle", "Keq", "equilibrium constant", "reaction quotient", "law of mass action"],

        // Organic chemistry and separations
        "isomers": ["enantiomers", "diastereomers", "meso compounds", "conformers", "Newman projection", "structural isomers", "chair conformation", "cis-trans"],
        "optical_activity": ["racemic mixture", "polarimeter", "specific rotation", "chirality"],
        "stereochemical_naming": ["R and S", "E and Z", "Cahn-Ingold-Prelog", "CIP rules", "absolute configuration"],
        "extraction_and_distillation": ["fractional distillation", "separatory funnel", "liquid-liquid extraction", "recrystallization"],
        "chromatography": ["TLC", "HPLC", "column chromatography", "gas chromatography", "Rf", "ion exchange", "affinity chromatography", "size exclusion"],
        "protein_purification": ["Bradford assay", "protein assay", "affinity chromatography"],
        "resolving_enantiomers": ["chiral resolution", "racemic mixture"],
        "amino_acid_synthesis": ["Strecker synthesis", "Gabriel synthesis"],
        "storage_lipids": ["triglycerides", "triacylglycerols", "saponification", "soap"],
        "structural_lipids": ["phospholipids", "sphingolipids", "waxes"],
        "signaling_lipids": ["prostaglandins", "vitamin A", "vitamin D", "vitamin E", "vitamin K"],
        "sugar_tautomerism": ["keto-enol tautomerism", "isomerization of sugars"],
        "aldehydes_and_ketones": ["carbonyls"],
        "carbonyl_addition": ["nucleophilic addition", "acetals", "hemiacetals", "imines", "enamines", "cyanohydrin", "Grignard"],
        "enolates": ["aldol condensation", "aldol reaction", "keto-enol tautomerism", "retro-aldol"],
        "alcohols": ["hydroxyl group"],
        "alcohol_reactions": ["SN1 and SN2", "SN1", "SN2", "nucleophilic substitution", "leaving group", "mesylates", "tosylates", "PCC", "oxidation of alcohols", "protecting groups"],
        "carboxylic_acid_reactions": ["decarboxylation", "Fischer esterification", "beta-keto acids"],
        "acid_derivatives": ["esters", "amides", "anhydrides", "acid chlorides", "lactams", "lactones"],
        "acyl_substitution": ["nucleophilic acyl substitution", "transesterification", "hydrolysis of esters"],
        "acyl_reactivity": ["ring strain", "steric hindrance", "beta-lactam"],
        "phenols_and_quinones": ["ubiquinone", "hydroquinone"],
        "aromatic_heterocycles": ["aromaticity", "Huckel's rule", "benzene"],

        // Senses, thinking and feeling
        "sensory_thresholds": ["Weber", "Weber's law", "signal detection theory", "just noticeable difference", "JND", "absolute threshold"],
        "sensory_receptors": ["transduction", "sensory adaptation"],
        "eye": ["retina", "rods and cones", "cornea", "fovea"],
        "visual_processing": ["feature detection", "parallel processing", "optic nerve", "visual cortex", "trichromatic theory", "opponent process"],
        "hearing": ["cochlea", "auditory processing", "hair cells", "place theory", "organ of Corti"],
        "touch_and_pain": ["somatosensation", "nociceptors", "gate control theory"],
        "taste_and_smell": ["gustation", "olfaction", "pheromones"],
        "body_position_senses": ["proprioception", "vestibular sense", "kinesthesia", "semicircular canals"],
        "perception": ["Gestalt principles", "bottom-up processing", "top-down processing", "depth perception", "perceptual constancy"],
        "attention": ["selective attention", "divided attention", "cocktail party effect", "Broadbent"],
        "cognitive_development": ["Piaget", "Piaget's stages", "sensorimotor", "preoperational", "concrete operational", "formal operational", "object permanence"],
        "problem_solving": ["heuristics", "algorithms", "confirmation bias", "availability heuristic", "representativeness heuristic", "functional fixedness", "decision making"],
        "intelligence": ["IQ", "Gardner", "Spearman", "g factor", "multiple intelligences"],
        "sleep": ["REM", "circadian rhythm", "sleep stages", "insomnia", "narcolepsy", "EEG"],
        "psychoactive_drugs": ["stimulants", "depressants", "hallucinogens", "opioids", "alcohol", "substance use"],
        "encoding_and_storage": ["short-term memory", "long-term memory", "working memory", "chunking", "Baddeley", "semantic memory", "episodic memory"],
        "retrieval": ["recall and recognition", "priming", "retrieval cues", "serial position effect"],
        "forgetting": ["amnesia", "interference", "false memories", "Ebbinghaus", "Alzheimer's", "misinformation effect", "source monitoring"],
        "synaptic_plasticity": ["long-term potentiation", "LTP", "neuroplasticity"],
        "language": ["Chomsky", "Sapir-Whorf", "linguistic relativity", "Broca's area", "Wernicke's area", "aphasia", "nativist theory"],
        "emotion_theories": ["James-Lange", "Cannon-Bard", "Schachter-Singer"],
        "emotion_biology": ["amygdala", "limbic system"],
        "emotion": ["universal emotions", "Ekman"],
        "stressors_and_appraisal": ["Lazarus", "cognitive appraisal", "eustress"],
        "stress_responses": ["cortisol", "general adaptation syndrome", "Selye", "coping"],
        "nervous_system_and_behavior": ["dopamine", "serotonin", "GABA", "glutamate", "acetylcholine"],
        "brain_regions": ["frontal lobe", "parietal lobe", "temporal lobe", "occipital lobe", "hippocampus", "cerebellum", "hypothalamus", "fMRI", "PET scan", "Broca's area", "Wernicke's area"],
        "behavioral_genetics": ["twin studies", "adoption studies", "nature versus nurture", "heritability"],
        "physical_development": ["motor development", "puberty", "primitive reflexes"],

        // Personality, groups and learning
        "personality": ["Maslow", "Freud", "id ego superego", "Big Five", "OCEAN", "psychoanalytic", "humanistic", "Rogers", "trait theory", "defense mechanisms", "Jung"],
        "psychological_disorders": ["DSM-5", "mental illness"],
        "disorder_types": ["depression", "bipolar", "schizophrenia", "anxiety", "OCD", "PTSD", "personality disorders", "phobia"],
        "disorder_biology": ["Parkinson's disease", "Alzheimer's disease", "dopamine hypothesis"],
        "motivation_theories": ["Maslow's hierarchy of needs", "drive reduction theory", "incentive theory", "Yerkes-Dodson", "arousal theory", "instincts"],
        "attitudes": ["cognitive dissonance", "Festinger", "ABC model of attitudes"],
        "effects_of_an_audience": ["bystander effect", "social loafing", "social facilitation", "deindividuation", "diffusion of responsibility"],
        "conformity_and_obedience": ["Asch", "Milgram", "peer pressure", "Zimbardo", "Stanford prison experiment", "compliance"],
        "group_decisions": ["group polarization"],
        "social_norms": ["Durkheim", "taboo", "folkways", "mores"],
        "deviance_and_crowds": ["labeling theory", "strain theory", "differential association", "Merton", "mob mentality", "mass hysteria"],
        "socialization": ["agents of socialization", "resocialization"],
        "habituation": ["dishabituation", "sensitization", "nonassociative learning"],
        "classical_conditioning": ["Pavlov", "conditioned stimulus", "unconditioned response", "extinction", "spontaneous recovery"],
        "operant_conditioning": ["Skinner", "reinforcement", "punishment", "reinforcement schedules", "shaping", "variable ratio"],
        "observational_learning": ["Bandura", "Bobo doll", "modeling", "mirror neurons", "social learning"],
        "persuasion": ["elaboration likelihood model", "central and peripheral route", "foot in the door", "social cognitive theory"],
        "self_concept": ["self-esteem", "self-efficacy", "locus of control", "Bandura"],
        "identity_theories": ["Erikson", "Kohlberg", "Vygotsky", "Freud", "psychosexual stages", "psychosocial stages", "moral development", "zone of proximal development"],
        "social_shaping_of_identity": ["looking-glass self", "Cooley", "Mead", "reference group", "I and me"],
        "attribution": ["attribution theory", "fundamental attribution error", "self-serving bias", "just-world hypothesis", "actor-observer bias"],
        "prejudice": ["bias", "contact hypothesis"],
        "stereotypes": ["stereotype threat", "self-fulfilling prophecy"],
        "stigma_and_ethnocentrism": ["cultural relativism", "in-group and out-group"],
        "status_and_roles": ["ascribed status", "achieved status", "role conflict", "role strain", "master status", "role exit"],
        "groups_and_networks": ["primary group", "secondary group", "dyad", "triad"],
        "bureaucracy": ["Weber", "McDonaldization", "iron law of oligarchy"],
        "self_presentation": ["Goffman", "dramaturgy", "dramaturgical approach", "impression management", "front stage and back stage"],
        "communication": ["nonverbal communication", "body language"],
        "relationships_and_aggression": ["attachment theory", "Ainsworth", "Harlow", "strange situation", "mere exposure effect", "secure attachment"],
        "animal_social_behavior": ["altruism", "inclusive fitness", "game theory", "mate choice", "foraging"],
        "discrimination": ["racism", "sexism", "institutional discrimination"],

        // Society
        "sociological_theories": ["functionalism", "conflict theory", "symbolic interactionism", "social constructionism", "Marx", "Weber", "Durkheim", "feminist theory", "exchange theory", "rational choice"],
        "education": ["hidden curriculum", "teacher expectancy"],
        "family": ["marriage", "divorce", "kinship", "polygamy"],
        "religion": ["secularization", "church and sect", "fundamentalism"],
        "government_and_economy": ["capitalism", "socialism", "democracy", "division of labor"],
        "medicine_as_institution": ["sick role", "medicalization", "illness experience", "Parsons"],
        "culture": ["material culture", "symbolic culture", "values and beliefs"],
        "cultural_change": ["culture shock", "cultural lag", "assimilation", "multiculturalism", "cultural diffusion", "transmission"],
        "subcultures_and_media": ["counterculture", "popular culture"],
        "age_and_aging": ["ageism", "life course", "elderly"],
        "gender_and_orientation": ["LGBTQ", "gender roles", "sex versus gender"],
        "race_ethnicity_and_immigration": ["racialization", "immigrants"],
        "population_dynamics": ["Malthus", "demographic transition", "fertility rate", "mortality rate", "population pyramid"],
        "social_movements": ["relative deprivation", "activism"],
        "globalization_and_urbanization": ["gentrification", "suburbanization", "world systems theory", "cities"],
        "spatial_inequality": ["residential segregation", "environmental justice", "neighborhoods"],
        "social_class": ["socioeconomic status", "SES", "social stratification", "social inequality"],
        "class_theory": ["cultural capital", "social capital", "Bourdieu", "Marx", "class consciousness", "false consciousness", "intersectionality", "privilege", "social reproduction"],
        "social_mobility": ["meritocracy", "upward mobility", "intergenerational mobility"],
        "poverty": ["absolute poverty", "relative poverty", "social exclusion"],
        "health_inequality": ["health disparities", "healthcare disparities", "access to healthcare"],
    ]
}
