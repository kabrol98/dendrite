# Amino acid deck review sheet

**Status: pending human review.** Data: `curriculum/amino_acids.json`. Check: `python3 fixtures/check_amino_acids.py`.

## Table

pKa values are for the side chain of the **free amino acid**, not a residue in a protein. Charge is for the side chain only at pH 7.4: the main form, then the calculated population average. SMILES are drawn uncharged, so they do not show the form present at pH 7.4.

|Name|3|1|Class|Side chain|pKa|Charge pH 7.4 (mean)|SMILES|
|---|---|---|---|---|---|---|---|
| Alanine | Ala | A | nonpolar | Methyl group (-CH3) | — | 0 (0) | `C[C@@H](C(=O)O)N` |
| Arginine | Arg | R | basic | Three-carbon chain ending in a guanidinium group (guanidino when neutral) | 12.48 | +1 (+1.000) | `C(C[C@@H](C(=O)O)N)CN=C(N)N` |
| Asparagine | Asn | N | polar uncharged | One CH2 ending in a carboxamide (-CH2-CO-NH2) | — | 0 (0) | `C([C@@H](C(=O)O)N)C(=O)N` |
| Aspartic acid / aspartate | Asp | D | acidic | One CH2 ending in a carboxylic acid; carboxylate (-CH2-COO-) at pH 7.4 | 3.90 | -1 (-1.000) | `C([C@@H](C(=O)O)N)C(=O)O` |
| Cysteine | Cys | C | polar uncharged | CH2 bearing a thiol (-CH2-SH) | 8.37 | 0 (-0.097) | `C([C@@H](C(=O)O)N)S` |
| Glutamine | Gln | Q | polar uncharged | Two CH2 groups ending in a carboxamide (-CH2-CH2-CO-NH2) | — | 0 (0) | `C(CC(=O)N)[C@@H](C(=O)O)N` |
| Glutamic acid / glutamate | Glu | E | acidic | Two CH2 groups ending in a carboxylic acid; carboxylate (-CH2-CH2-COO-) at pH 7.4 | 4.07 | -1 (-1.000) | `C(CC(=O)O)[C@@H](C(=O)O)N` |
| Glycine | Gly | G | nonpolar | A single hydrogen atom (-H) | — | 0 (0) | `C(C(=O)O)N` |
| Histidine | His | H | basic, aromatic | CH2 bearing an imidazole ring | 6.04 | 0 (+0.042) | `C1=C(NC=N1)C[C@@H](C(=O)O)N` |
| Isoleucine | Ile | I | nonpolar | sec-Butyl group, branched at the beta carbon (-CH(CH3)-CH2-CH3) | — | 0 (0) | `CC[C@H](C)[C@@H](C(=O)O)N` |
| Leucine | Leu | L | nonpolar | Isobutyl group, branched at the gamma carbon (-CH2-CH(CH3)2) | — | 0 (0) | `CC(C)C[C@@H](C(=O)O)N` |
| Lysine | Lys | K | basic | Four CH2 groups ending in a primary amine; ammonium (-NH3+) at pH 7.4 | 10.54 | +1 (+0.999) | `C(CCN)C[C@@H](C(=O)O)N` |
| Methionine | Met | M | nonpolar | Two CH2 groups, then a methyl thioether (-CH2-CH2-S-CH3) | — | 0 (0) | `CSCC[C@@H](C(=O)O)N` |
| Phenylalanine | Phe | F | nonpolar, aromatic | Benzyl group (CH2 bearing a phenyl ring) | — | 0 (0) | `C1=CC=C(C=C1)C[C@@H](C(=O)O)N` |
| Proline | Pro | P | nonpolar | Three CH2 groups that close a ring onto the backbone nitrogen (pyrrolidine) | — | 0 (0) | `C1C[C@H](NC1)C(=O)O` |
| Serine | Ser | S | polar uncharged | CH2 bearing a hydroxyl (-CH2-OH) | — | 0 (0) | `C([C@@H](C(=O)O)N)O` |
| Threonine | Thr | T | polar uncharged | Beta carbon bearing a hydroxyl and a methyl (-CH(OH)-CH3) | — | 0 (0) | `C[C@H]([C@@H](C(=O)O)N)O` |
| Tryptophan | Trp | W | nonpolar, aromatic | CH2 bearing an indole ring system | — | 0 (0) | `C1=CC=C2C(=C1)C(=CN2)C[C@@H](C(=O)O)N` |
| Tyrosine | Tyr | Y | polar uncharged, aromatic | CH2 bearing a phenol ring | 10.46 | 0 (-0.001) | `C1=CC(=CC=C1C[C@@H](C(=O)O)N)O` |
| Valine | Val | V | nonpolar | Isopropyl group (-CH(CH3)2) | — | 0 (0) | `CC(C)[C@@H](C(=O)O)N` |

Cards: 40, two per amino acid (`code1_to_name`, `name_to_code1`). "Aspartate" and "glutamate" are accepted as names.

## Contrast notes

The JSON has 12: Asp/Asn, Glu/Gln, Asp/Glu, Asn/Gln, Leu/Ile, Leu/Lys, Lys/Arg, Arg/His, Phe/Tyr, Tyr/Trp, Ser/Thr, Cys/Met. Read each `note` in `contrasts`.

## pKa by source

| Side chain | Deck: free ([LibreTexts](https://bio.libretexts.org/Courses/Wheaton_College_Massachusetts/Principles_of_Biochemistry/03%3A_Amino_Acids/3.1%3AStructure_and_Property_of_the_Naturally-Occurring_Amino_Acids)) | Free ([NKU](https://nku.edu/~russellk/courses/che311/aminoacids.htm)) | Model peptide ([Thurlkill 2006](https://doi.org/10.1110/ps.051840806)) | Folded proteins, mean ± SD ([Grimsley 2009](https://doi.org/10.1002/pro.19)) |
|---|---|---|---|---|
| Asp | 3.90 | 3.65 | 3.67 | 3.5 ± 1.2 |
| Glu | 4.07 | 4.25 | 4.25 | 4.2 ± 0.9 |
| His | 6.04 | 6.00 | 6.54 | 6.6 ± 1.0 |
| Cys | 8.37 | 8.08 | 8.55 | 6.8 ± 2.7 |
| Tyr | 10.46 | 10.07 | 9.84 | 10.3 ± 1.2 |
| Lys | 10.54 | 10.53 | 10.40 | 10.5 ± 1.1 |
| Arg | 12.48 | 12.48 | not measured | not reported |

Arg was measured at 13.8 ± 0.1 by [Fitch 2015](https://doi.org/10.1002/pro.2647).

Every main charge in the deck is the same with any of these values except one: the folded-protein mean for Cys (6.8) would make it mostly negative. That mean covers only 25 measurements with a wide spread.

## Judgement calls needing sign-off

- [ ] **pKa set.** The deck uses the LibreTexts free amino acid values. If her course book differs, change the values there and in the check's `EXPECTED` table.
- [ ] **His.** Classed as basic, but charge 0 at pH 7.4 (about 4% protonated as a free amino acid, about 12% with the model-peptide pKa). Many tables simply call it positively charged.
- [ ] **Arg.** Uses the textbook 12.48, not the newer 13.8. The charge is +1 either way.
- [ ] **Cys.** Classed as polar uncharged with charge 0. About 10% is deprotonated at pH 7.4.
- [ ] **Tyr.** Classed as polar uncharged and flagged aromatic. Some courses call it nonpolar or aromatic only.
- [ ] **Trp.** Classed as nonpolar and flagged aromatic. Some courses call it moderately nonpolar.
- [ ] **Gly and Pro.** Classed as nonpolar. Some courses use a special-case group, or place Gly with polar residues.
- [ ] **Met.** Classed as nonpolar.
- [ ] **Aromatic flag on His.** Its imidazole ring is aromatic, but many courses list only Phe, Tyr and Trp.
- [ ] **Uncharged SMILES.** Copied from PubChem. For His, PubChem draws the ring hydrogen on the nitrogen nearer the side chain; the IUPAC name (1H-imidazol-4-yl) puts it on the farther one. Both are the same compound.
- [ ] **Names.** Cards show "Aspartic acid (aspartate)" and "Glutamic acid (glutamate)" and accept either.

## Sources

- Names, codes, formulas: [IUPAC-IUB 3AA-1, Table 1](https://iupac.qmul.ac.uk/AminoAcid/AA1n2.html) and the RCSB PDB chemical components ([example: ALA](https://data.rcsb.org/rest/v1/core/chemcomp/ALA)).
- Structures: [PubChem](https://pubchem.ncbi.nlm.nih.gov/) by the CID in each record, cross-checked against RCSB InChIKeys. Connectivity and stereochemistry match for all 20. RCSB lists Arg, His and Lys in protonated form, so only the last letter of those keys differs.
- Classes: LibreTexts (above) and [Lumen Learning, Table 18.2](https://courses.lumenlearning.com/suny-orgbiochemistry/chapter/properties-of-amino-acids/) have compatible groupings for all 20, not identical ones: LibreTexts has one charged polar group, and Lumen lists His as positively charged. Differing schemes: [University of Guelph](https://ecampusontario.pressbooks.pub/bioc2580/?p=50) and [LibreTexts Remix 3.01](https://bio.libretexts.org/Workbench/Biochem_Remix_Acevedo/03%3A_Amino_Acids_Peptides_and_Proteins/3.01%3A_Amino_Acids_and_Peptides).
- pKa: linked in the table above. Only the abstracts of the three research papers were read.

## Limits and remaining work

- The LibreTexts table does not state temperature or ionic strength. It lists alpha-amino and alpha-carboxyl pKa values beside the side chains, which is why it is read as a free amino acid table.
- The [AAMC content outline](https://students-residents.aamc.org/media/9261/download) (2020 edition; not confirmed current) asks for acidic/basic and hydrophobic/hydrophilic but does not assign residues to classes, so it neither confirms nor contradicts this deck.
- Reference drawings are not included. They still need to be made from the SMILES, shown in the pH 7.4 form, and reviewed.
- Descriptions, classification notes and contrast notes were written for this deck and need a human read.
