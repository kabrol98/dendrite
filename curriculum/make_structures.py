"""Makes amino_acid_structures.json, the drawings for all 20 amino acids at pH 7.4.

Needs RDKit (`pip install rdkit`). Run from the repo root. `--check` only verifies the saved file:
each drawing is read back from its own coordinates, bonds and wedges, then compared with the deck.
"""
import json, sys
from pathlib import Path
from rdkit import Chem, RDLogger
from rdkit.Chem import AllChem, rdDepictor
from rdkit.Chem.MolStandardize import rdMolStandardize
from rdkit.Geometry import Point2D, Point3D

RDLogger.DisableLog("rdApp.*")
HERE = Path(__file__).parent
OUT = HERE / "amino_acid_structures.json"
DECK = json.loads((HERE / "amino_acids.json").read_text())["amino_acids"]
BACKBONE = Chem.MolFromSmarts("[NX3,NX4;+0,+1][CX4][CX3](=O)[O-,OH]")
STEREO = {Chem.BondDir.BEGINWEDGE: "wedge", Chem.BondDir.BEGINDASH: "hash"}


def charged(aa):
    """The deck's uncharged structure in its main form at pH 7.4."""
    mol = Chem.MolFromSmiles(aa["structure"]["smiles"])
    rules = ["[CX3:1](=[O:2])[OH:3]>>[C:1](=[O:2])[O-:3]"]
    rules.append("[NX3;H1,H2;+0;!$(N-C=[O,N]);!$(N~[c,n]):1][CX4:2]>>[N+:1][C:2]")
    if aa["code3"] == "Arg":
        rules.append("[CH2:1][N:2]=[C:3]([NH2:4])[NH2:5]>>[C:1][N:2][C:3](=[N+:4])[N:5]")
    for rule in rules:
        reaction = AllChem.ReactionFromSmarts(rule)
        for _ in range(3):
            products = reaction.RunReactants((mol,))
            if not products:
                break
            mol = products[0][0]
            Chem.SanitizeMol(mol)
    # Atom order and H counts from a clean round trip.
    return Chem.MolFromSmiles(Chem.MolToSmiles(mol))


def chain(mol, start, seen):
    """Longest path away from `start` that avoids `seen` and stops at a ring."""
    paths = []
    for atom in mol.GetAtomWithIdx(start).GetNeighbors():
        i = atom.GetIdx()
        if i not in seen:
            paths.append([i] if atom.IsInRing() else [i] + chain(mol, i, seen | {start}))
    return max(paths, key=len, default=[])


def draw(aa):
    mol = charged(aa)
    n, ca, c, o, ominus = mol.GetSubstructMatch(BACKBONE)
    s = 1.5
    x, y = s * 0.8660254, s / 2
    fixed = {ca: (0, 0), n: (0, s), c: (-x, -y), o: (-x, -y - s), ominus: (-2 * x, 0)}
    if aa["code3"] == "Pro":
        del fixed[n]
    else:
        # Zigzag the longest chain to the right, up to the first ring atom.
        for i, atom in enumerate(chain(mol, ca, {n, c})):
            fixed[atom] = ((i + 1) * x, -y if i % 2 == 0 else 0)
    rdDepictor.SetPreferCoordGen(False)
    rdDepictor.Compute2DCoords(mol, canonOrient=False, clearConfs=True,
                               coordMap={i: Point2D(*p) for i, p in fixed.items()})
    conf = mol.GetConformer()
    Chem.WedgeMolBonds(mol, conf)
    if aa["code3"] not in ("Gly", "Pro"):
        # NH3+ on a wedge is the L form in this layout. `verify` proves it.
        for bond in mol.GetAtomWithIdx(ca).GetBonds():
            if bond.GetBeginAtomIdx() == ca:
                bond.SetBondDir(Chem.BondDir.NONE)
        bond = mol.GetBondBetweenAtoms(ca, n)
        if bond.GetBeginAtomIdx() != ca:
            bond.SetBeginAtomIdx(ca), bond.SetEndAtomIdx(n)
        bond.SetBondDir(Chem.BondDir.BEGINWEDGE)
    Chem.Kekulize(mol)
    backbone = {n, ca, c, o, ominus}
    atoms = []
    for atom in mol.GetAtoms():
        p = conf.GetAtomPosition(atom.GetIdx())
        atoms.append({"element": atom.GetSymbol(), "x": round(p.x / s, 3) + 0.0, "y": round(-p.y / s, 3) + 0.0,
                      "charge": atom.GetFormalCharge(), "hydrogens": atom.GetTotalNumHs(),
                      "side_chain": atom.GetIdx() not in backbone})
    bonds = []
    for bond in mol.GetBonds():
        a, b = bond.GetBeginAtomIdx(), bond.GetEndAtomIdx()
        bonds.append({"from": a, "to": b, "order": int(bond.GetBondTypeAsDouble()),
                      "stereo": STEREO.get(bond.GetBondDir()), "side_chain": not {a, b} <= backbone})
    return {"id": aa["id"], "atoms": atoms, "bonds": bonds}


def verify(aa, drawing):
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
            mol.GetBondBetweenAtoms(b["from"], b["to"]).SetBondDir(
                {v: k for k, v in STEREO.items()}[b["stereo"]])
    mol.AddConformer(conf)
    Chem.SanitizeMol(mol)
    Chem.AssignChiralTypesFromBondDirs(mol)
    Chem.AssignStereochemistry(mol, cleanIt=True, force=True)
    name = aa["code3"]
    side = sum(a["charge"] for a in drawing["atoms"] if a["side_chain"])
    assert side == aa["charge_ph_7_4"]["predominant"], f"{name}: side chain charge {side}"
    neutral = Chem.MolFromSmiles(Chem.MolToSmiles(rdMolStandardize.Uncharger().uncharge(mol)))
    assert Chem.MolToInchiKey(neutral) == aa["structure"]["inchikey"], f"{name}: not the deck's molecule"
    points = [(a["x"], a["y"]) for a in drawing["atoms"]]
    closest = min(((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2) ** .5 for i, p in enumerate(points) for q in points[:i])
    assert closest > 0.7, f"{name}: atoms overlap"


if "--check" not in sys.argv:
    text = ",\n".join(json.dumps(draw(aa)) for aa in DECK)
    OUT.write_text('{"schema_version": 1, "ph": 7.4, "made_by": "make_structures.py", "structures": [\n' + text + "\n]}\n")
saved = {d["id"]: d for d in json.loads(OUT.read_text())["structures"]}
assert list(saved) == [aa["id"] for aa in DECK]
for aa in DECK:
    verify(aa, saved[aa["id"]])
print(f"Structures passed: {len(saved)} drawings match the deck's molecules, stereochemistry and charges")
