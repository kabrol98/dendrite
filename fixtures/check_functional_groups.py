"""Check the functional group deck and its drawings. Usage: check_functional_groups.py [deck.json [structures.json]]

EXPECTED and MOLECULES are separate copies of the key facts, worked out by hand, so a changed SMILES, a wrong highlight
or a missing group fails here. It guards against corruption; it does not replace human review. It needs no RDKit;
`curriculum/make_functional_groups.py --check` also compares the wedges and searches every molecule for every group.
"""
import json
import re
import sys
from collections import Counter
from pathlib import Path

# group: (formula of the example, formula of the highlighted atoms with their hydrogens)
EXPECTED = {
    "alcohol": ("C3H8O", "CH3O"), "aldehyde": ("C4H8O", "CHO"), "ketone": ("C4H8O", "CO"),
    "carboxylic_acid": ("C3H6O2", "CHO2"), "carboxylate": ("C3H5O2-", "CO2-"), "ester": ("C5H10O2", "C2H2O2"),
    "amide": ("C4H9NO", "CHNO"), "amine": ("C3H9N", "CH4N"), "ether": ("C4H10O", "C2H4O"), "thiol": ("C3H8S", "CH3S"),
    "disulfide": ("C4H10S2", "C2H4S2"), "alkene": ("C5H10", "C2H"), "arene": ("C8H10", "C6H5"), "phenol": ("C7H8O", "C6H5O"),
    "thioester": ("C5H10OS", "C2H2OS"), "anhydride": ("C4H6O3", "C2O3"), "hemiacetal": ("C4H10O2", "C2H5O2"),
    "acetal": ("C5H12O2", "C3H7O2"), "imine": ("C4H9N", "CN"), "phosphate_ester": ("C2H5O4P--", "CH2O4P--"),
    "phosphoanhydride": ("CH3O7P2---", "O3P2"), "sulfide": ("C4H10S", "C2H4S"), "lactone": ("C4H6O2", "C2H2O2"),
    "lactam": ("C4H7NO", "CHNO"), "acid_halide": ("C3H5ClO", "CClO"), "alkyl_halide": ("C3H7Cl", "CH2Cl"),
    "epoxide": ("C4H8O", "C2H2O"), "enol": ("C3H6O", "C2H3O"), "enamine": ("C5H11N", "C2H2N"), "nitrile": ("C4H7N", "CN"),
    "cyanohydrin": ("C4H7NO", "C2HNO"), "alkyne": ("C5H8", "C2"), "hemiketal": ("C4H10O2", "C2H4O2"),
    "ketal": ("C5H12O2", "C3H6O2"), "quinone": ("C6H4O2", "C6H4O2"),
}
CORE = {
    "alcohol", "aldehyde", "ketone", "carboxylic_acid", "carboxylate", "ester", "amide", "amine", "ether", "thiol", "disulfide",
    "alkene", "arene", "phenol", "thioester", "anhydride", "hemiacetal", "acetal", "imine", "phosphate_ester", "phosphoanhydride", "sulfide",
    "lactone", "lactam", "enol", "enamine", "cyanohydrin",
}
# molecule: (formula as drawn, how often each group occurs)
MOLECULES = {
    "aspirin": ("C9H8O4", {"arene": 1, "ester": 1, "carboxylic_acid": 1}),
    "acetaminophen": ("C8H9NO2", {"phenol": 1, "amide": 1}),
    "dopamine": ("C8H11NO2", {"phenol": 2, "amine": 1}),
    "testosterone": ("C19H28O2", {"alkene": 1, "ketone": 1, "alcohol": 1}),
    "glucose": ("C6H12O6", {"alcohol": 4, "hemiacetal": 1}),
    "sucrose": ("C12H22O11", {"alcohol": 8, "acetal": 2}),
    "glyceraldehyde_3_phosphate": ("C3H5O6P--", {"aldehyde": 1, "alcohol": 1, "phosphate_ester": 1}),
    "phosphoenolpyruvate": ("C3H2O6P---", {"alkene": 1, "carboxylate": 1, "phosphate_ester": 1}),
    "atp": ("C10H12N5O13P3----", {"phosphoanhydride": 2, "phosphate_ester": 1, "alcohol": 2, "amine": 1}),
    "glutathione": ("C10H17N3O6S", {"thiol": 1, "amide": 2, "carboxylic_acid": 2, "amine": 1}),
    "cystine": ("C6H12N2O4S2", {"disulfide": 1, "amine": 2, "carboxylic_acid": 2}),
    "penicillin_g": ("C16H18N2O4S", {"lactam": 1, "amide": 1, "sulfide": 1, "carboxylic_acid": 1, "arene": 1}),
    "ascorbic_acid": ("C6H8O6", {"lactone": 1, "enol": 2, "alcohol": 2}),
    "ubiquinone_1": ("C14H18O4", {"quinone": 1, "ether": 2, "alkene": 1}),
    "acetoacetate": ("C4H5O3-", {"ketone": 1, "carboxylate": 1}),
}
REQUIRED_CONTRASTS = [("ester", "ether"), ("amide", "amine"), ("hemiacetal", "acetal"), ("anhydride", "ester")]
# A ketal is an acetal, and a hemiketal a hemiacetal, so the wider name is right for both.
SHARED_NAMES = {"acetal": {"acetal", "ketal"}, "hemiacetal": {"hemiacetal", "hemiketal"}}
VALENCE = {"C": 4, "N": 3, "O": 2, "S": 2, "P": 5, "Cl": 1}
TOKEN = re.compile(r"\[(?P<symbol>[CO])(?P<mark>@{0,2})(?P<h>H?)(?P<minus>-?)\]|(?P<plain>Cl|[CNOSPcn])|[=#()]|[1-9]")


def parse_smiles(smiles):
    """Atoms as (element, charge, hydrogens) and bonds as {pair: order}, with 1.5 for an aromatic bond."""
    if "".join(m.group() for m in TOKEN.finditer(smiles)) != smiles:
        raise ValueError("unsupported SMILES token")
    elements, charges, explicit, aromatic, bonds = [], [], [], [], {}
    stack, rings, previous, order = [], {}, None, None

    def join(a, b, order):
        bonds[frozenset((a, b))] = order or (1.5 if aromatic[a] and aromatic[b] else 1)

    for match in TOKEN.finditer(smiles):
        token = match.group()
        if token == "(":
            stack.append(previous)
        elif token == ")":
            previous = stack.pop()
        elif token in "=#":
            order = {"=": 2, "#": 3}[token]
        elif token.isdigit():
            if token in rings:
                other, opened = rings.pop(token)
                join(other, previous, order or opened)
            else:
                rings[token] = (previous, order)
            order = None
        else:
            symbol = match["symbol"] or match["plain"]
            elements.append(symbol.capitalize())
            aromatic.append(symbol.islower())
            charges.append(-1 if match["minus"] else 0)
            explicit.append(len(match["h"]) if match["symbol"] else None)
            atom = len(elements) - 1
            if previous is not None:
                join(previous, atom, order)
            previous, order = atom, None
    if stack or rings:
        raise ValueError("unclosed branch or ring")
    atoms = []
    for i, element in enumerate(elements):
        used = [o for pair, o in bonds.items() if i in pair]
        # An aromatic N with three neighbors gives its lone pair to the ring.
        lone_pair = element == "N" and used.count(1.5) >= 2 and len(used) == 3
        # A carbon shared by two rings has three 1.5 bonds but only four bonds in all.
        total = len(used) if lone_pair else min(sum(used), 4) if used.count(1.5) == 3 else sum(used)
        free = VALENCE[element] + charges[i] - int(total)
        if free < 0:
            raise ValueError("valence exceeded")
        hydrogens = free if explicit[i] is None else explicit[i]
        if hydrogens != free:
            raise ValueError("hydrogens do not fit the valence")
        atoms.append((element, charges[i], hydrogens))
    return atoms, bonds


def formula_of(atoms):
    counts = Counter(a[0] for a in atoms)
    counts["H"] = sum(a[2] for a in atoms)
    order = ["C", "H"] + sorted(set(counts) - {"C", "H"})
    return "".join(e + (str(counts[e]) if counts[e] > 1 else "") for e in order if counts[e]) + "-" * -sum(a[1] for a in atoms)


def connected(marked, bonds):
    seen, queue = set(), [marked[0]]
    while queue:
        atom = queue.pop()
        if atom not in seen:
            seen.add(atom)
            queue += [b for b in marked if frozenset((atom, b)) in bonds]
    return seen == set(marked)


def check(deck, structures):
    errors = []

    def need(ok, message):
        if not ok:
            errors.append(message)

    groups, molecules, contrasts = deck["groups"], deck["molecules"], deck["contrasts"]
    need(deck["schema_version"] == structures["schema_version"] == 1, "unknown schema_version")
    need(deck["deck_id"] == "functional_groups", "wrong deck_id")
    need(deck["content_status"] == "source-checked", "unexpected content_status")
    ids = [x["id"] for x in groups + molecules + contrasts]
    need(len(set(ids)) == len(ids), "duplicate ID")
    need([g["id"] for g in groups] == list(dict.fromkeys(g["id"] for g in groups))
         and {g["id"] for g in groups} == {"fg." + slug for slug in EXPECTED}, "wrong set of groups")
    need({m["id"] for m in molecules} == {"fg.mol." + slug for slug in MOLECULES}, "wrong set of molecules")
    need({g["id"] for g in groups if g["core"] is True} == {"fg." + slug for slug in CORE}, "wrong core set")
    drawings = {d["id"]: d for d in structures["structures"]}
    need([d["id"] for d in structures["structures"]] == [x["id"] for x in groups + molecules], "drawings do not match the deck")

    def check_drawing(identifier, atoms, bonds, marked):
        drawing = drawings.get(identifier)
        if drawing is None:
            return
        need([(a["element"], a["charge"], a["hydrogens"]) for a in drawing["atoms"]] == atoms, f"{identifier}: drawing has other atoms")
        need([i for i, a in enumerate(drawing["atoms"]) if a["side_chain"]] == sorted(marked), f"{identifier}: wrong atoms highlighted")
        drawn = {frozenset((b["from"], b["to"])): b for b in drawing["bonds"]}
        need(len(drawn) == len(drawing["bonds"]) and set(drawn) == set(bonds), f"{identifier}: drawing has other bonds")
        for pair, bond in drawn.items():
            order = bonds.get(pair)
            need(bond["order"] in ((1, 2) if order == 1.5 else (order,)), f"{identifier}: wrong bond order")
            need(bond["side_chain"] == (pair <= set(marked)), f"{identifier}: wrong bond highlighted")

    def parsed(identifier, smiles):
        try:
            return parse_smiles(smiles)
        except (ValueError, IndexError, KeyError, TypeError) as error:
            errors.append(f"{identifier}: bad SMILES ({error})")
            return None

    source_ids = {s["id"] for s in deck["sources"]}
    need(len(source_ids) == len(deck["sources"]), "duplicate source")
    need(all(s["url"].startswith("https://") and s["title"] for s in deck["sources"]), "a source has no title or https link")
    cited = [s for x in groups + molecules + contrasts for s in x["sources"]]
    need(all(x["sources"] for x in groups + molecules + contrasts), "something has no source")
    need(set(cited) == source_ids, f"sources unknown or unused: {set(cited) ^ source_ids}")

    owners = {}
    for g in groups:
        slug = g["id"].removeprefix("fg.")
        if slug not in EXPECTED:
            continue
        names = [n.lower() for n in g["accepted_names"] + g["specific_names"]]
        need(g["accepted_names"][0] == g["name"], f"{slug}: accepted_names must start with the name")
        need(len(set(names)) == len(names), f"{slug}: a name is listed twice")
        need(not set(names) & {n.lower() for n in g["partial_names"]}, f"{slug}: a name is both right and partial")
        need(all(n.strip() == n and n for n in names + g["partial_names"]), f"{slug}: blank or padded name")
        for name in names:
            owners.setdefault(name, set()).add(slug)
        text = g["recognize"].lower()
        need(text.endswith(".") and not any(re.search(rf"\b{re.escape(n)}\b", text) for n in names), f"{slug}: recognize names the group")
        mol = parsed(slug, g["example"]["smiles"])
        if mol is None:
            continue
        atoms, bonds = mol
        marked = g["example"]["group_atoms"]
        if not marked or not all(0 <= i < len(atoms) for i in marked):
            errors.append(f"{slug}: group_atoms out of range")
            continue
        need((formula_of(atoms), formula_of([atoms[i] for i in marked])) == EXPECTED[slug], f"{slug}: wrong example or highlight")
        need(connected(marked, bonds), f"{slug}: the highlighted atoms are not one group")
        check_drawing(g["id"], atoms, bonds, marked)
    for name, slugs in owners.items():
        need(len(slugs) == 1 or slugs == SHARED_NAMES.get(name), f"'{name}' is right for {sorted(slugs)}")
    others = {n.lower() for n in deck["other_terms"] + deck["fragment_names"]}
    partial = {n.lower() for g in groups for n in g["partial_names"]}
    need(len(others) == len(deck["other_terms"] + deck["fragment_names"]) and not others & (set(owners) | partial), "an other term is also an answer")

    known = {g["id"] for g in groups}
    for m in molecules:
        slug = m["id"].removeprefix("fg.mol.")
        if slug not in MOLECULES:
            continue
        formula, counts = MOLECULES[slug]
        listed = [g["group_id"] for g in m["groups"]]
        need({g["group_id"].removeprefix("fg."): len(g["atoms"]) for g in m["groups"]} == counts and len(set(listed)) == len(listed),
             f"{slug}: wrong groups")
        also, notes = m["also_right"], [n["group_id"] for n in m["notes"]]
        need(set(listed + also + notes) <= known and len(set(listed + also + notes)) == len(listed + also + notes),
             f"{slug}: a group is unknown or listed twice")
        # One name may count for two groups, but is never both right and partial, and one that always asks again is neither.
        right = [{n.lower() for n in g["specific_names"]} for g in m["groups"]] + [{n.lower() for n in m["also_right_names"]}]
        need(all(len(r) == len(g["specific_names"]) for r, g in zip(right, m["groups"])) and not right[-1] & set().union(*right[:-1])
             and not {n.lower() for n in m["partial_names"]} & set().union(*right)
             and not {n.lower() for n in m["ask_again_names"]} & {n.lower() for n in m["partial_names"]}.union(*right), f"{slug}: a name is listed twice")
        need(all(n["note"].endswith(".") for n in m["notes"]), f"{slug}: empty note")
        need(re.fullmatch(r"[A-Z]{14}-[A-Z]{10}-N", m["inchikey_uncharged"]), f"{slug}: bad InChIKey")
        mol = parsed(slug, m["smiles"])
        if mol is None:
            continue
        atoms, bonds = mol
        need(formula_of(atoms) == formula, f"{slug}: wrong molecule")
        need((m["drawn_form"] == "uncharged") == all(a[1] == 0 for a in atoms), f"{slug}: drawn_form does not fit")
        for g in m["groups"]:
            for marked in g["atoms"]:
                if not marked or not all(0 <= i < len(atoms) for i in marked):
                    errors.append(f"{slug}: atoms out of range")
                    continue
                # An anomeric carbon from a ketose has no H, and a substituted C=C, N or chain has fewer.
                wanted = EXPECTED[g["group_id"].removeprefix("fg.")][1]
                heavy = re.sub(r"H\d*", "", wanted).rstrip("-")
                need(re.sub(r"H\d*", "", formula_of([atoms[i] for i in marked])).rstrip("-") == heavy and connected(marked, bonds),
                     f"{slug}: wrong atoms for {g['group_id']}")
        check_drawing(m["id"], atoms, bonds, [])

    pairs = [frozenset(c["group_ids"]) for c in contrasts]
    need(len(set(pairs)) == len(pairs), "two contrasts for one pair")
    need({frozenset("fg." + s for s in pair) for pair in REQUIRED_CONTRASTS} <= set(pairs), "missing required contrast")
    need(known == set().union(*pairs), "a group has no contrast, or a contrast an unknown group")
    for c in contrasts:
        need(len(set(c["group_ids"])) == 2 and c["id"] == "fg.contrast." + "_".join(i.removeprefix("fg.") for i in c["group_ids"]),
             f"{c['id']}: ID does not match pair")
        need(c["note"].endswith("."), f"{c['id']}: empty note")
    return errors


def main():
    folder = Path(__file__).resolve().parents[1] / "curriculum"
    paths = [folder / "functional_groups.json", folder / "functional_group_structures.json"]
    for i, argument in enumerate(sys.argv[1:3]):
        paths[i] = Path(argument)
    try:
        deck, structures = (json.loads(path.read_text(encoding="utf-8")) for path in paths)
        errors = check(deck, structures)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as error:
        errors = [f"unreadable or malformed deck: {error!r}"]
    if errors:
        print(f"FAILED: {len(errors)} problem(s)", *errors, sep="\n  ")
        return 1
    print(f"Functional group deck passed: {len(deck['groups'])} groups ({len(CORE)} core), "
          f"{len(deck['molecules'])} molecules, {len(deck['contrasts'])} contrasts")
    return 0


if __name__ == "__main__":
    sys.exit(main())
