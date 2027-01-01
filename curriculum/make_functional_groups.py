"""Makes functional_group_structures.json: one drawing per functional group and per molecule in functional_groups.json.

Needs RDKit (`pip install rdkit`). Run from the repo root. `--check` only verifies the saved files:
- each drawing is read back from its own atoms, bonds, coordinates and wedges, then compared with the SMILES;
- the highlighted atoms must be the group that PATTERNS finds, which is written separately from the deck;
- PATTERNS searches every molecule for every group, so a group the deck leaves out fails.
"""
import json, math, sys
from pathlib import Path
from rdkit import Chem, RDLogger
from rdkit.Chem import rdDepictor
from rdkit.Chem.MolStandardize import rdMolStandardize
from rdkit.Geometry import Point3D

RDLogger.DisableLog("rdApp.*")
HERE = Path(__file__).parent
DECK = HERE / "functional_groups.json"
OUT = HERE / "functional_group_structures.json"
STEREO = {Chem.BondDir.BEGINWEDGE: "wedge", Chem.BondDir.BEGINDASH: "hash"}
BOND = 1.5
# Shown the usual way round: (seen from behind, degrees turned counterclockwise). The wedges are worked out afterwards.
VIEW = {"fg.mol.testosterone": (True, 0), "fg.mol.glucose": (False, -120)}

ACYL = "[CX3](=[OX1])"
OR = "[OX2;!$(OC=O)][#6]"  # the O of an ether or acetal, and its carbon
PATTERNS = {
    "fg.alcohol": "[CX4][OX2H]",
    "fg.aldehyde": "[$([CX3H1][#6]),$([CX3H2])]=[OX1]",
    "fg.ketone": "[$([CX3]([#6])[#6])]=[OX1]",
    "fg.carboxylic_acid": ACYL + "[OX2H]",
    "fg.carboxylate": ACYL + "[OX1-]",
    "fg.ester": "[$([CX3]([#6,#1])(=O)O);!$(C(O)(=O)[O,N,S])](=[OX1])[OX2][#6;!$(C=O)]",
    "fg.amide": ACYL + "[NX3]",
    "fg.amine": "[#6;!$(C=[O,N,S])][NX3;+0;!$(NC=[O,N,S])]",
    "fg.ether": "[#6;!$(C=O)][OX2][#6;!$(C=O)]",
    "fg.thiol": "[#6;!$(C=O)][SX2H]",
    "fg.disulfide": "[#6][SX2][SX2][#6]",
    "fg.alkene": "[CX3]=[CX3]",
    "fg.arene": "c1ccccc1",
    "fg.phenol": "[OX2H]c1ccccc1",
    "fg.thioester": ACYL + "[SX2][#6]",
    "fg.anhydride": ACYL + "[OX2]" + ACYL,
    "fg.hemiacetal": "[CX4;H1,H2]([OX2H])" + OR,
    "fg.acetal": "[CX4](" + OR + ")" + OR,
    "fg.imine": "[CX3]=[NX2]",
    "fg.phosphate_ester": "[#6][OX2]P(=O)([O;H1,-])[O]",
    "fg.phosphoanhydride": "O=P[OX2]P=O",
    "fg.sulfide": "[#6;!$(C=O)][SX2][#6;!$(C=O)]",
    "fg.lactone": "[#6R](=[OX1])@[OX2R]@[#6R]",
    "fg.lactam": "[#6R](=[OX1])@[NX3R]",
    "fg.acid_halide": ACYL + "[F,Cl,Br,I]",
    "fg.alkyl_halide": "[CX4][F,Cl,Br,I]",
    "fg.epoxide": "[CX4]1[CX4][OX2]1",
    "fg.enol": "[CX3](=[CX3])[OX2H]",
    "fg.enamine": "[CX3](=[CX3])[NX3;!$(NC=O)]",
    "fg.nitrile": "[CX2]#[NX1]",
    "fg.cyanohydrin": "[CX4]([OX2H])[CX2]#[NX1]",
    "fg.alkyne": "[CX2]#[CX2]",
    "fg.hemiketal": "[CX4;H0]([OX2H])" + OR,
    "fg.ketal": "[CX4;H0](" + OR + ")" + OR,
    "fg.quinone": "O=C1C=CC(=O)C=C1",
}
QUERIES = {group: Chem.MolFromSmarts(smarts) for group, smarts in PATTERNS.items()}
# Names such as "primary amine" are right only where these match.
DEGREES = {
    "primary alcohol": "[CX4;H2,H3][OX2H]", "secondary alcohol": "[CX4;H1]([#6])([#6])[OX2H]", "tertiary alcohol": "[CX4;H0]([#6])([#6])([#6])[OX2H]",
    "primary amine": "[NX3H2;!$(NC=O)]", "secondary amine": "[NX3H1;!$(NC=O)]", "tertiary amine": "[NX3H0;!$(NC=O)]",
    "primary amide": "[NX3H2]C=O", "secondary amide": "[NX3H1;!R]C=O", "tertiary amide": "[NX3H0;!R]C=O",
}
# A group that lies wholly inside one of these is part of it, such as the C=C of an enol.
WITHIN = {
    "fg.alkene": ["fg.quinone", "fg.enol", "fg.enamine"],
    "fg.ketone": ["fg.quinone"],
    "fg.arene": ["fg.phenol"],
    "fg.alcohol": ["fg.hemiacetal", "fg.hemiketal", "fg.cyanohydrin"],
    "fg.nitrile": ["fg.cyanohydrin"],
    "fg.ether": ["fg.epoxide", "fg.hemiacetal", "fg.hemiketal", "fg.acetal", "fg.ketal"],
    "fg.ester": ["fg.lactone"],
    "fg.amide": ["fg.lactam"],
    "fg.amine": ["fg.enamine"],
}


def parse(smiles):
    mol = Chem.MolFromSmiles(smiles)
    assert mol, f"bad SMILES {smiles}"
    return mol


def matches(mol, group):
    """Each occurrence as sorted atom positions. A phosphate takes in every oxygen on its phosphorus."""
    found = {tuple(sorted(m)) for m in mol.GetSubstructMatches(QUERIES[group], useChirality=False)}
    if group == "fg.phosphate_ester":
        found = {tuple(sorted({*m, *(n.GetIdx() for i in m if mol.GetAtomWithIdx(i).GetSymbol() == "P"
                                     for n in mol.GetAtomWithIdx(i).GetNeighbors())})) for m in found}
    return sorted(list(m) for m in found)


def instances(mol):
    """Every group in a molecule, without those that are part of a larger group."""
    every = {group: matches(mol, group) for group in PATTERNS}
    return {group: kept for group, found in every.items()
            if (kept := [m for m in found if not any(set(m) <= set(big) for g in WITHIN.get(group, []) for big in every[g])])}


def check_degrees(name, mol, listed):
    """`listed` maps each group of the card to its narrower names."""
    given = {n for names in listed.values() for n in names if n in DEGREES}
    true = {n for n, smarts in DEGREES.items() if "fg." + n.split()[1] in listed and mol.HasSubstructMatch(Chem.MolFromSmarts(smarts))}
    assert given == true, f"{name}: lists {given}, but {true} are true"


def draw(identifier, smiles, marked):
    """Keeps the SMILES atom order, so the deck's atom positions also fit the drawing."""
    mol = parse(smiles)
    rdDepictor.SetPreferCoordGen(False)
    rdDepictor.Compute2DCoords(mol, canonOrient=True, clearConfs=True)
    rdDepictor.StraightenDepiction(mol)
    conf = mol.GetConformer()
    if identifier in VIEW:
        flip, turn = VIEW[identifier]
        for i in range(mol.GetNumAtoms()):
            p = conf.GetAtomPosition(i)
            x, c, s = (-p.x if flip else p.x), math.cos(math.radians(turn)), math.sin(math.radians(turn))
            conf.SetAtomPosition(i, Point3D(x * c - p.y * s, x * s + p.y * c, 0))
    Chem.WedgeMolBonds(mol, conf)
    Chem.Kekulize(mol, clearAromaticFlags=True)
    atoms = []
    for atom in mol.GetAtoms():
        p = conf.GetAtomPosition(atom.GetIdx())
        atoms.append({"element": atom.GetSymbol(), "x": round(p.x / BOND, 3) + 0.0, "y": round(-p.y / BOND, 3) + 0.0,
                      "charge": atom.GetFormalCharge(), "hydrogens": atom.GetTotalNumHs(),
                      "side_chain": atom.GetIdx() in marked})
    bonds = [{"from": b.GetBeginAtomIdx(), "to": b.GetEndAtomIdx(), "order": int(b.GetBondTypeAsDouble()),
              "stereo": STEREO.get(b.GetBondDir()), "side_chain": {b.GetBeginAtomIdx(), b.GetEndAtomIdx()} <= marked}
             for b in mol.GetBonds()]
    return {"id": identifier, "atoms": atoms, "bonds": bonds}


def read_back(drawing):
    """Rebuilds the molecule from the drawing alone."""
    mol = Chem.RWMol()
    conf = Chem.Conformer(len(drawing["atoms"]))
    for i, a in enumerate(drawing["atoms"]):
        atom = Chem.Atom(a["element"])
        atom.SetFormalCharge(a["charge"])
        atom.SetNumExplicitHs(a["hydrogens"])
        atom.SetNoImplicit(True)
        mol.AddAtom(atom)
        conf.SetAtomPosition(i, Point3D(a["x"], -a["y"], 0))
    for b in drawing["bonds"]:
        mol.AddBond(b["from"], b["to"], Chem.BondType.values[b["order"]])
        if b["stereo"]:
            mol.GetBondBetweenAtoms(b["from"], b["to"]).SetBondDir({v: k for k, v in STEREO.items()}[b["stereo"]])
    mol.AddConformer(conf)
    Chem.SanitizeMol(mol)
    Chem.AssignChiralTypesFromBondDirs(mol)
    Chem.AssignStereochemistry(mol, cleanIt=True, force=True)
    return mol


def verify(name, smiles, marked, drawing):
    wanted, mol = parse(smiles), read_back(drawing)
    for m in (wanted, mol):
        # A wedge never settles a C=C, and no example needs one that is cis or trans.
        loose = [b for b in Chem.FindPotentialStereo(m) if b.type == Chem.StereoType.Bond_Double]
        assert not loose, f"{name}: has a cis or trans C=C that the SMILES must specify"
        # Charged phosphorus is left out: its O⁻ and =O trade places, so it has no fixed configuration to draw.
        open_centers = [s for s in Chem.FindPotentialStereo(m) if s.type == Chem.StereoType.Atom_Tetrahedral
                        and m.GetAtomWithIdx(s.centeredOn).GetSymbol() == "C" and s.specified != Chem.StereoSpecified.Specified]
        assert not open_centers or name in UNSPECIFIED, f"{name}: a stereocenter is not specified"
    assert Chem.MolToSmiles(mol) == Chem.MolToSmiles(wanted), f"{name}: the drawing is another molecule"
    assert [a["element"] for a in drawing["atoms"]] == [a.GetSymbol() for a in wanted.GetAtoms()], f"{name}: atom order"
    assert {i for i, a in enumerate(drawing["atoms"]) if a["side_chain"]} == marked, f"{name}: wrong atoms highlighted"
    for b in drawing["bonds"]:
        assert b["side_chain"] == ({b["from"], b["to"]} <= marked), f"{name}: wrong bond highlighted"
        p, q = drawing["atoms"][b["from"]], drawing["atoms"][b["to"]]
        assert 0.6 < ((p["x"] - q["x"]) ** 2 + (p["y"] - q["y"]) ** 2) ** .5 < 1.5, f"{name}: odd bond length"
    points = [(a["x"], a["y"]) for a in drawing["atoms"]]
    closest = min(((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2) ** .5 for i, p in enumerate(points) for q in points[:i])
    assert closest > 0.6, f"{name}: atoms overlap"


# The examples whose central carbon is a stereocenter. Either form shows the group.
UNSPECIFIED = {"fg.hemiacetal"}


def main():
    deck = json.loads(DECK.read_text(encoding="utf-8"))
    groups, molecules = deck["groups"], deck["molecules"]
    wanted = [(g["id"], g["example"]["smiles"], set(g["example"]["group_atoms"])) for g in groups]
    wanted += [(m["id"], m["smiles"], set()) for m in molecules]
    if "--check" not in sys.argv:
        text = ",\n".join(json.dumps(draw(*item)) for item in wanted)
        OUT.write_text('{"schema_version": 1, "made_by": "make_functional_groups.py", "structures": [\n' + text + "\n]}\n")
    saved = {d["id"]: d for d in json.loads(OUT.read_text())["structures"]}
    assert list(saved) == [item[0] for item in wanted], "the drawings do not match the deck's list"
    assert {g["id"] for g in groups} == set(PATTERNS), "the deck and PATTERNS list different groups"
    for item in wanted:
        verify(*item, saved[item[0]])
    for g in groups:
        found = matches(parse(g["example"]["smiles"]), g["id"])
        assert found == [sorted(g["example"]["group_atoms"])], f"{g['id']}: PATTERNS finds {found}"
        check_degrees(g["id"], parse(g["example"]["smiles"]), {g["id"]: g["specific_names"]})
    for m in molecules:
        mol = parse(m["smiles"])
        neutral = rdMolStandardize.Uncharger().uncharge(Chem.Mol(mol))
        assert Chem.MolToInchiKey(neutral) == m["inchikey_uncharged"], f"{m['id']}: not the cited molecule"
        found, listed = instances(mol), {g["group_id"]: g["atoms"] for g in m["groups"]}
        # An acetal made from a ketone is both, and the deck asks for the wider name.
        both = {"fg.ketal": "fg.acetal", "fg.hemiketal": "fg.hemiacetal"}
        needed = {g: a for g, a in found.items() if both.get(g) not in listed and g not in m["also_right"]}
        assert needed == listed, f"{m['id']}: the deck lists {listed}, PATTERNS finds {needed}"
        check_degrees(m["id"], mol, {g["group_id"]: g["specific_names"] for g in m["groups"]})
        true = {g for g in PATTERNS if matches(mol, g)}
        # The ring of adenine is aromatic too, though it is not a benzene ring.
        assert all(g in true or (g == "fg.arene" and any(a.GetIsAromatic() for a in mol.GetAtoms()))
                   for g in m["also_right"]), f"{m['id']}: also_right lists a group that is not there"
        assert not {n["group_id"] for n in m["notes"]} & {*listed, *m["also_right"]}, f"{m['id']}: note on a right answer"
    print(f"Structures passed: {len(groups)} groups and {len(molecules)} molecules match their SMILES, highlights and groups")


if __name__ == "__main__":
    main()
