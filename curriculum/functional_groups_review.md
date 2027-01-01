# Functional group deck review sheet

**Status: source-checked, not yet reviewed by a person.** Two models named every drawing and listed every molecule's groups without seeing the key. Both agreed with all 35 groups, all 15 molecules and all 50 drawings. Their fixes to clues, accepted names and notes are in, and a recheck of those edits led to a second round of fixes.

Data: [`functional_groups.json`](functional_groups.json), [`functional_group_structures.json`](functional_group_structures.json). The field meanings are in the file's `schema_notes`.

```
python3 fixtures/check_functional_groups.py
python curriculum/make_functional_groups.py --check   # needs RDKit
```

The first needs only Python and runs in CI. The second reads each drawing back and compares it with its SMILES, and searches every molecule for every group. Run it without `--check` after changing a SMILES or a highlight.

## Exercises

| Exercise | Cards | Card ID | Scored |
|---|---|---|---|
| Structure → name | 35 | `fg.ketone.structure_to_name` | Typed |
| Name → draw | 35 | `fg.ketone.draw` | Self-rated, kept apart from scores |
| Which groups are in this molecule? | 15 | `fg.mol.aspirin.groups` | Typed list, one result for the whole list |

## Which names are right

| Typed | Result |
|---|---|
| Another name for the group: "thioether" for a sulfide | Right |
| A name that covers two groups in a molecule: "enone" in testosterone | Right, and counts for both |
| A narrower name that is true of the drawing: "primary amine" | Right. "Secondary amine" for the same drawing is wrong. |
| A true name that doesn't settle it: "carbonyl" for a ketone, "ester" for a lactone, "ether" for an acetal, "carboxylic acid" for a carboxylate | Asks for a more exact name and records nothing |
| Another group or real term: "ether" for an ester, "alkane" for an alkene | Wrong, with the contrast for that pair if there is one |
| Anything else, or a slip that could mean two groups | Asks again and records nothing |

- "Acetal" is right for a ketal, and "hemiacetal" for a hemiketal, because the narrower names are kinds of the wider ones. The reverse is wrong.
- "Alcohol" is wrong for a phenol or an enol, whose OH is not on a saturated carbon, so it is a different group. "Hydroxyl" asks again there.
- On a hemiacetal or hemiketal, "alcohol" and "ether" each name only part of the pattern, so both ask again. Look for an OH and an OR on the same saturated carbon.
- A closing "group", "bond" or "linkage" is ignored. Small spelling mistakes follow the [fact card rules](../docs/tasks/004-fact-cards.md#typed-answers).
- A count is never a typo. "Dicarboxylate" asks again for a carboxylate, and "phosphodiester" is wrong for a phosphate ester.
- A molecule is right when every listed group is named, no wrong one is, and nothing typed is unclear.
  - An unclear entry always asks again, even beside a full answer: "enone" for aspirin, or a word the deck doesn't know.
  - A partial entry asks again only while a group is missing. "Carbonyl" beside a full answer is accepted.
  - Names under "always asks again" are close to one of the groups but not strictly true of the molecule, so they count as unclear.
- Groups and names under "also right" are neither asked for nor wrong. A molecule's own names come before the general ones.

## Groups

| Group | Core | Example | SMILES | How to recognize it | Sources |
|---|---|---|---|---|---|
| Alcohol | Yes | propan-1-ol | `CCCO` | An OH on a carbon with only single bonds, and no other oxygen or C≡N on that carbon. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [17 Why This Chapter? Alcohols](https://openstax.org/books/organic-chemistry/pages/17-why-this-chapter), [17.1 Naming Alcohols and Phenols](https://openstax.org/books/organic-chemistry/pages/17-1-naming-alcohols-and-phenols) |
| Aldehyde | Yes | butanal | `CCCC=O` | A C=O carbon bonded to an H and to either a carbon or a second H. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups) |
| Ketone | Yes | butan-2-one | `CCC(C)=O` | A single C=O carbon with a carbon on both sides. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups) |
| Carboxylic acid | Yes | propanoic acid | `CCC(=O)O` | One carbon holds both a C=O and an OH. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [20.1 Naming Carboxylic Acids and Nitriles](https://openstax.org/books/organic-chemistry/pages/20-1-naming-carboxylic-acids-and-nitriles) |
| Carboxylate | Yes | propanoate | `CCC(=O)[O-]` | One carbon holds a C=O and a negatively charged oxygen: the form left after the acid gives up its proton. | [20.3 Biological Acids](https://openstax.org/books/organic-chemistry/pages/20-3-biological-acids-and-the-henderson-hasselbalch-equation) |
| Ester | Yes | ethyl propanoate | `CCC(=O)OCC` | An oxygen outside a ring that joins a C=O carbon to a carbon without one. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [21.1 Naming Carboxylic Acid Derivatives](https://openstax.org/books/organic-chemistry/pages/21-1-naming-carboxylic-acid-derivatives) |
| Amide | Yes | N-methylpropanamide | `CCC(=O)NC` | A nitrogen bonded directly to a C=O carbon, with that bond outside a ring. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [21.1 Naming Carboxylic Acid Derivatives](https://openstax.org/books/organic-chemistry/pages/21-1-naming-carboxylic-acid-derivatives) |
| Amine | Yes | propan-1-amine | `CCCN` | A nitrogen with only single bonds, joined to carbon, but not to a C=O carbon or to a C=C outside an aromatic ring. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [24.1 Naming Amines](https://openstax.org/books/organic-chemistry/pages/24-1-naming-amines) |
| Ether | Yes | diethyl ether | `CCOCC` | An oxygen between two carbons that hold no C=O and no other oxygen, outside a three-membered ring. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [18 Why This Chapter? Ethers](https://openstax.org/books/organic-chemistry/pages/18-why-this-chapter) |
| Thiol | Yes | propane-1-thiol | `CCCS` | An SH on a carbon that has no C=O. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [18.7 Thiols and Sulfides](https://openstax.org/books/organic-chemistry/pages/18-7-thiols-and-sulfides) |
| Disulfide | Yes | diethyl disulfide | `CCSSCC` | Two sulfurs bonded to each other, with a carbon at each end. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [18.7 Thiols and Sulfides](https://openstax.org/books/organic-chemistry/pages/18-7-thiols-and-sulfides) |
| Alkene | Yes | 2-methylbut-2-ene | `CC=C(C)C` | Look for a carbon–carbon double bond. In this example it is in an open chain, and neither end carries an OH or a nitrogen. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [7 Why This Chapter? Alkenes](https://openstax.org/books/organic-chemistry/pages/7-why-this-chapter) |
| Arene | Yes | ethylbenzene | `CCc1ccccc1` | A six-membered carbon ring drawn with alternating single and double bonds, with no OH on it. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [15.1 Naming Aromatic Compounds](https://openstax.org/books/organic-chemistry/pages/15-1-naming-aromatic-compounds) |
| Phenol | Yes | 4-methylphenol | `Cc1ccc(O)cc1` | An OH attached straight to a benzene ring. | [17 Why This Chapter? Alcohols](https://openstax.org/books/organic-chemistry/pages/17-why-this-chapter), [17.1 Naming Alcohols and Phenols](https://openstax.org/books/organic-chemistry/pages/17-1-naming-alcohols-and-phenols) |
| Thioester | Yes | S-ethyl propanethioate | `CCC(=O)SCC` | A sulfur that joins a C=O carbon to a carbon without one. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [21.1 Naming Carboxylic Acid Derivatives](https://openstax.org/books/organic-chemistry/pages/21-1-naming-carboxylic-acid-derivatives), [21.8 Thioesters and Acyl Phosphates](https://openstax.org/books/organic-chemistry/pages/21-8-chemistry-of-thioesters-and-acyl-phosphates-biological-carboxylic-acid-derivatives) |
| Anhydride | Yes | acetic anhydride | `CC(=O)OC(C)=O` | One oxygen shared by two C=O carbons. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [21.1 Naming Carboxylic Acid Derivatives](https://openstax.org/books/organic-chemistry/pages/21-1-naming-carboxylic-acid-derivatives) |
| Hemiacetal | Yes | 1-methoxypropan-1-ol | `CCC(O)OC` | One carbon holds both an OH and an OR, and also an H. | [19.10 Acetal Formation](https://openstax.org/books/organic-chemistry/pages/19-10-nucleophilic-addition-of-alcohols-acetal-formation), [25.5 Cyclic Structures of Monosaccharides](https://openstax.org/books/organic-chemistry/pages/25-5-cyclic-structures-of-monosaccharides-anomers), [Wikipedia, Hemiacetal](https://en.wikipedia.org/wiki/Hemiacetal) |
| Acetal | Yes | 1,1-dimethoxypropane | `CCC(OC)OC` | One carbon holds two OR groups, no OH, and an H. | [19.10 Acetal Formation](https://openstax.org/books/organic-chemistry/pages/19-10-nucleophilic-addition-of-alcohols-acetal-formation), [Wikipedia, Acetal](https://en.wikipedia.org/wiki/Acetal) |
| Imine | Yes | N-methylpropan-2-imine | `CC(C)=NC` | A carbon joined to a nitrogen by a double bond, outside an aromatic ring. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [19.8 Imine and Enamine Formation](https://openstax.org/books/organic-chemistry/pages/19-8-nucleophilic-addition-of-amines-imine-and-enamine-formation) |
| Phosphate ester | Yes | ethyl phosphate | `CCOP(=O)([O-])[O-]` | Look for a phosphorus with four oxygen neighbors. One oxygen leads to a carbon without a C=O. In this drawing none leads to a second phosphorus. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [29.1 Metabolism and Biochemical Energy](https://openstax.org/books/organic-chemistry/pages/29-1-an-overview-of-metabolism-and-biochemical-energy) |
| Phosphoanhydride | Yes | methyl diphosphate | `COP(=O)([O-])OP(=O)([O-])[O-]` | One oxygen shared by two phosphorus atoms. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [29.1 Metabolism and Biochemical Energy](https://openstax.org/books/organic-chemistry/pages/29-1-an-overview-of-metabolism-and-biochemical-energy), [21.8 Thioesters and Acyl Phosphates](https://openstax.org/books/organic-chemistry/pages/21-8-chemistry-of-thioesters-and-acyl-phosphates-biological-carboxylic-acid-derivatives) |
| Sulfide | Yes | diethyl sulfide | `CCSCC` | A sulfur between two carbons, with no C=O on either one. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [18.7 Thiols and Sulfides](https://openstax.org/books/organic-chemistry/pages/18-7-thiols-and-sulfides) |
| Lactone | Yes | gamma-butyrolactone | `O=C1CCCO1` | A ring oxygen that joins a C=O carbon to a carbon without one, all in the same ring. | [21.6 Chemistry of Esters](https://openstax.org/books/organic-chemistry/pages/21-6-chemistry-of-esters) |
| Lactam | Yes | pyrrolidin-2-one | `O=C1CCCN1` | A ring nitrogen bonded to one C=O carbon in the same ring. | [21.7 Chemistry of Amides](https://openstax.org/books/organic-chemistry/pages/21-7-chemistry-of-amides) |
| Acid halide |  | propanoyl chloride | `CCC(=O)Cl` | A halogen bonded directly to a C=O carbon. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [21.1 Naming Carboxylic Acid Derivatives](https://openstax.org/books/organic-chemistry/pages/21-1-naming-carboxylic-acid-derivatives) |
| Alkyl halide |  | 1-chloropropane | `CCCCl` | A halogen on a carbon that has only single bonds. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [10.1 Names and Structures of Alkyl Halides](https://openstax.org/books/organic-chemistry/pages/10-1-names-and-structures-of-alkyl-halides) |
| Epoxide |  | 2,2-dimethyloxirane | `CC1(C)CO1` | A three-membered ring made of two carbons and one oxygen. | [18.4 Cyclic Ethers](https://openstax.org/books/organic-chemistry/pages/18-4-cyclic-ethers-epoxides) |
| Enol | Yes | prop-1-en-2-ol | `CC(=C)O` | An OH on a carbon that is part of a C=C outside an aromatic ring. | [17 Why This Chapter? Alcohols](https://openstax.org/books/organic-chemistry/pages/17-why-this-chapter), [22.1 Keto-Enol Tautomerism](https://openstax.org/books/organic-chemistry/pages/22-1-keto-enol-tautomerism) |
| Enamine | Yes | N,N-dimethylprop-1-en-2-amine | `CC(=C)N(C)C` | A nitrogen single-bonded to a carbon that is part of a C=C outside an aromatic ring. | [19.8 Imine and Enamine Formation](https://openstax.org/books/organic-chemistry/pages/19-8-nucleophilic-addition-of-amines-imine-and-enamine-formation) |
| Nitrile |  | butanenitrile | `CCCC#N` | A carbon joined to a nitrogen by a triple bond, with no OH on the next carbon. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [20.1 Naming Carboxylic Acids and Nitriles](https://openstax.org/books/organic-chemistry/pages/20-1-naming-carboxylic-acids-and-nitriles) |
| Cyanohydrin | Yes | 2-hydroxy-2-methylpropanenitrile | `CC(C)(O)C#N` | One carbon holds both an OH and a C≡N. | [19.6 Cyanohydrin Formation](https://openstax.org/books/organic-chemistry/pages/19-6-nucleophilic-addition-of-hcn-cyanohydrin-formation) |
| Alkyne |  | pent-2-yne | `CC#CCC` | Two carbons joined by a triple bond. | [3.1 Functional Groups](https://openstax.org/books/organic-chemistry/pages/3-1-functional-groups), [9 Why This Chapter? Alkynes](https://openstax.org/books/organic-chemistry/pages/9-why-this-chapter) |
| Hemiketal |  | 2-methoxypropan-2-ol | `CC(C)(O)OC` | One carbon holds both an OH and an OR, and two more carbons but no H. | [19.10 Acetal Formation](https://openstax.org/books/organic-chemistry/pages/19-10-nucleophilic-addition-of-alcohols-acetal-formation), [Wikipedia, Hemiacetal](https://en.wikipedia.org/wiki/Hemiacetal) |
| Ketal |  | 2,2-dimethoxypropane | `CC(C)(OC)OC` | One carbon holds two OR groups and two more carbons, with no OH or H. | [19.10 Acetal Formation](https://openstax.org/books/organic-chemistry/pages/19-10-nucleophilic-addition-of-alcohols-acetal-formation), [Wikipedia, Acetal](https://en.wikipedia.org/wiki/Acetal) |
| Quinone |  | 1,4-benzoquinone | `O=C1C=CC(=O)C=C1` | A six-membered ring with two C=O carbons and two C=C bonds: the oxidized partner of a ring with two OH groups. | [17.10 Reactions of Phenols](https://openstax.org/books/organic-chemistry/pages/17-10-reactions-of-phenols) |

## Molecules

| Molecule | Groups asked for | Also right | Always asks again | Drawn | Record |
|---|---|---|---|---|---|
| Aspirin | Arene, Ester, Carboxylic acid |  | "phenyl", "phenyl ring", "carboxylate", "hydrocarbon" | uncharged | [AIN](https://data.rcsb.org/rest/v1/core/chemcomp/AIN) |
| Acetaminophen | Phenol, Amide | Arene, "benzene ring" | "phenyl", "phenyl ring", "hydrocarbon", "aromatic hydrocarbon" | uncharged | [TYL](https://data.rcsb.org/rest/v1/core/chemcomp/TYL) |
| Dopamine | Phenol ×2, Amine | Arene, "benzene ring" | "phenyl", "phenyl ring", "hydrocarbon", "aromatic hydrocarbon" | uncharged | [LDP](https://data.rcsb.org/rest/v1/core/chemcomp/LDP) |
| Testosterone | Alkene, Ketone, Alcohol |  | "hydrocarbon" | uncharged | [TES](https://data.rcsb.org/rest/v1/core/chemcomp/TES) |
| β-D-Glucose (ring form) | Alcohol ×4, Hemiacetal | Ether, "cyclic ether" |  | uncharged | [BGC](https://data.rcsb.org/rest/v1/core/chemcomp/BGC) |
| Sucrose | Alcohol ×8, Acetal ×2 | Ketal, Ether, "cyclic ether" |  | uncharged | [CHEBI:17992](https://www.ebi.ac.uk/chebi/CHEBI:17992) |
| D-Glyceraldehyde 3-phosphate | Aldehyde, Alcohol, Phosphate ester |  |  | charged, near pH 7.4 | [G3H](https://data.rcsb.org/rest/v1/core/chemcomp/G3H) |
| Phosphoenolpyruvate (PEP) | Alkene, Carboxylate, Phosphate ester |  | "carboxylic acid", "hydrocarbon" | charged, near pH 7.4 | [PEP](https://data.rcsb.org/rest/v1/core/chemcomp/PEP) |
| ATP | Phosphoanhydride ×2, Phosphate ester, Alcohol ×2, Amine | Ether, "aromatic ring", "aromatic", "heteroaromatic ring", "heteroaromatic", "aromatic heterocycle", "purine", "purine ring", "imidazole", "imidazole ring", "pyrimidine", "pyrimidine ring", "cyclic ether", "N-glycosidic", "N-glycoside", "N,O-acetal" | "arene", "aryl" | charged, near pH 7.4 | [ATP](https://data.rcsb.org/rest/v1/core/chemcomp/ATP) |
| Glutathione | Thiol, Amide ×2, Carboxylic acid ×2, Amine |  | "carboxylate" | uncharged | [GSH](https://data.rcsb.org/rest/v1/core/chemcomp/GSH) |
| Cystine | Disulfide, Amine ×2, Carboxylic acid ×2 |  | "carboxylate" | uncharged | [CHEBI:16283](https://www.ebi.ac.uk/chebi/CHEBI:16283) |
| Penicillin G | Lactam, Amide, Sulfide, Carboxylic acid, Arene |  | "carboxylate", "hydrocarbon" | uncharged | [PNN](https://data.rcsb.org/rest/v1/core/chemcomp/PNN) |
| Vitamin C (ascorbic acid) | Lactone, Enol ×2, Alcohol ×2 | Alkene | "hydrocarbon" | uncharged | [ASC](https://data.rcsb.org/rest/v1/core/chemcomp/ASC) |
| Ubiquinone with a short tail (coenzyme Q1) | Quinone, Ether ×2, Alkene | Ketone | "hydrocarbon" | uncharged | [UQ1](https://data.rcsb.org/rest/v1/core/chemcomp/UQ1) |
| Acetoacetate | Ketone, Carboxylate |  | "carboxylic acid" | charged, near pH 7.4 | [AAE](https://data.rcsb.org/rest/v1/core/chemcomp/AAE) |

Each InChIKey matches its record. The records are uncharged. The phosphates, PEP and acetoacetate are drawn charged, as they are near pH 7.4.

## Judgment calls

- [ ] **Ketals and hemiketals** have their own cards but are not core. Courses differ on whether they use these names.
- [ ] **Phenols** count as one group with their ring, so "arene" is also right there and not asked for.
- [ ] **Vitamin C:** both OH groups on the ring's C=C count as enols, and "enediol" names them. "Hydroxyl" asks again, because it also has two alcohols.
- [ ] **PEP:** its C=C counts as an alkene. It is not an enol, because the oxygen carries a phosphate. "Enol phosphate" counts for the alkene and the phosphate ester.
- [ ] **ATP:** "ether" (the ring oxygen), "aromatic ring" and "purine" are also right. "Arene" and "aryl" always ask again, and "phenyl" and "benzene ring" are wrong, because both rings contain nitrogen. "Phosphate" asks again, because it fits two of the groups. "Acetal" is wrong, because the anomeric carbon holds one oxygen and one nitrogen.
- [ ] **Sugars:** "ether" is also right for glucose and sucrose, but never stands in for the hemiacetal or acetal.
- [ ] **"Phenyl"** is C₆H₅–, with one attachment. The rings of aspirin, acetaminophen and dopamine have more, so it always asks again there, and "benzene ring" is right. It is not marked wrong, because students often say it.
- [ ] **Penicillin G** has a tertiary β-lactam and a separate secondary amide. "Tertiary amide" describes only the ring, so it asks for a more specific name.
- [ ] **Acids and their ions:** "carboxylate" always asks again where the acid is drawn, and "carboxylic acid" where the ion is.
- [ ] **Uncharged amines and acids** in glutathione, cystine, penicillin and dopamine are drawn as most textbooks do, not as they are at pH 7.4.
- [ ] **Left out:** sulfoxide, acyl phosphate, phosphodiester and heterocycles by name.

## Limits

- The alkyne, nitrile and cyanohydrin drawings have a triple bond, and cyanohydrin is core. `MoleculeView` draws it as a single bond, which is the wrong molecule. Don't show a drawing with `hasTripleBond` until it can.
- The IUPAC Gold Book blocks scripted reading, so it was not used. Wikipedia supports the two statements about ketals and hemiketals.
