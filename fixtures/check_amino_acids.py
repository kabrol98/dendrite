"""Check the amino acid deck. Usage: check_amino_acids.py [path to JSON]

EXPECTED is a separate copy of the key facts, so a swapped code or edited pKa
fails here. It guards against corruption; it does not replace human review.
"""
import json
import re
import sys
from collections import Counter
from pathlib import Path

# code3: (name, code1, formula, class, free amino acid pKa, charge when protonated)
EXPECTED = {
    "Ala": ("Alanine", "A", "C3H7NO2", "nonpolar", None, None),
    "Arg": ("Arginine", "R", "C6H14N4O2", "basic", 12.48, 1),
    "Asn": ("Asparagine", "N", "C4H8N2O3", "polar_uncharged", None, None),
    "Asp": ("Aspartic acid", "D", "C4H7NO4", "acidic", 3.90, 0),
    "Cys": ("Cysteine", "C", "C3H7NO2S", "polar_uncharged", 8.37, 0),
    "Gln": ("Glutamine", "Q", "C5H10N2O3", "polar_uncharged", None, None),
    "Glu": ("Glutamic acid", "E", "C5H9NO4", "acidic", 4.07, 0),
    "Gly": ("Glycine", "G", "C2H5NO2", "nonpolar", None, None),
    "His": ("Histidine", "H", "C6H9N3O2", "basic", 6.04, 1),
    "Ile": ("Isoleucine", "I", "C6H13NO2", "nonpolar", None, None),
    "Leu": ("Leucine", "L", "C6H13NO2", "nonpolar", None, None),
    "Lys": ("Lysine", "K", "C6H14N2O2", "basic", 10.54, 1),
    "Met": ("Methionine", "M", "C5H11NO2S", "nonpolar", None, None),
    "Phe": ("Phenylalanine", "F", "C9H11NO2", "nonpolar", None, None),
    "Pro": ("Proline", "P", "C5H9NO2", "nonpolar", None, None),
    "Ser": ("Serine", "S", "C3H7NO3", "polar_uncharged", None, None),
    "Thr": ("Threonine", "T", "C4H9NO3", "polar_uncharged", None, None),
    "Trp": ("Tryptophan", "W", "C11H12N2O2", "nonpolar", None, None),
    "Tyr": ("Tyrosine", "Y", "C9H11NO3", "polar_uncharged", 10.46, 0),
    "Val": ("Valine", "V", "C5H11NO2", "nonpolar", None, None),
}
ALIASES = {"Asp": ["Aspartate"], "Glu": ["Glutamate"]}
DIRECTIONS = {"code1_to_name", "name_to_code1"}
REQUIRED_CONTRASTS = {frozenset({"aa.asp", "aa.asn"}), frozenset({"aa.glu", "aa.gln"})}
VALENCE = {"C": 4, "N": 3, "O": 2, "S": 2}
WEIGHT = {"H": 1, "C": 6, "N": 7, "O": 8, "S": 16}
TOKEN = re.compile(r"\[C(@@?)H\]|[CNOS]|[=()]|[1-9]")


def parse_smiles(smiles):
    """Parse the uncharged Kekule SMILES subset used here.

    Returns elements, chirality marks, bond orders, and neighbors in SMILES
    order (the implicit H of a chiral atom is the string "H").
    """
    if "".join(m.group() for m in TOKEN.finditer(smiles)) != smiles:
        raise ValueError("unsupported SMILES token")
    elements, marks, neighbors, orders = [], [], [], {}
    stack, rings, previous, order = [], {}, None, 1
    for match in TOKEN.finditer(smiles):
        token = match.group()
        if token == "(":
            stack.append(previous)
        elif token == ")":
            previous = stack.pop()
        elif token == "=":
            order = 2
        elif token.isdigit():
            if token in rings:
                other, slot, opened = rings.pop(token)
                neighbors[other][slot] = previous
                neighbors[previous].append(other)
                orders[frozenset((other, previous))] = max(order, opened)
            else:
                rings[token] = (previous, len(neighbors[previous]), order)
                neighbors[previous].append(None)
            order = 1
        else:
            atom = len(elements)
            elements.append("C" if token.startswith("[") else token)
            marks.append(match.group(1))
            neighbors.append([])
            if previous is not None:
                neighbors[previous].append(atom)
                neighbors[atom].append(previous)
                orders[frozenset((previous, atom))] = order
            if match.group(1):
                neighbors[atom].append("H")
            previous, order = atom, 1
    if stack or rings:
        raise ValueError("unclosed branch or ring")
    return elements, marks, neighbors, orders


def formula_of(mol):
    elements, _, neighbors, orders = mol
    counts = Counter(elements)
    for atom, element in enumerate(elements):
        used = sum(orders[frozenset((atom, n))] for n in neighbors[atom] if n != "H")
        if used > VALENCE[element]:
            raise ValueError("valence exceeded")
        counts["H"] += VALENCE[element] - used
    return "".join(e + (str(counts[e]) if counts[e] > 1 else "")
                   for e in ("C", "H", "N", "O", "S") if counts[e])


def cip_labels(mol):
    """R/S for each marked atom, by position. Two shells settle every case here."""
    elements, marks, neighbors, orders = mol

    def rank(atom, center):
        if atom == "H":
            return (1, [])
        shell = []
        for n in neighbors[atom]:
            if n == "H":
                continue
            order = orders[frozenset((atom, n))]
            copies = order - 1 if n == center else order
            shell += [WEIGHT[elements[n]]] * copies
        return (WEIGHT[elements[atom]], sorted(shell, reverse=True))

    labels = {}
    for atom, mark in enumerate(marks):
        if not mark:
            continue
        ranks = [rank(n, atom) for n in neighbors[atom]]
        if len(ranks) != 4 or any(ranks.count(r) > 1 for r in ranks):
            raise ValueError("marked atom is not a resolvable stereocenter")
        inversions = sum(ranks[i] > ranks[j] for i in range(4) for j in range(i + 1, 4))
        # Order (H, low, mid, high) with "@" is S; each swap or "@@" flips it.
        is_s = (inversions % 2 == 0) == (mark == "@")
        has_n = any(n != "H" and elements[n] == "N" for n in neighbors[atom])
        position = "alpha" if has_n else "beta"
        if position in labels:
            raise ValueError("duplicate stereocenter position")
        labels[position] = "S" if is_s else "R"
    return labels


def check(deck):
    errors = []

    def need(ok, message):
        if not ok:
            errors.append(message)

    acids, cards = deck["amino_acids"], deck["cards"]
    need(deck["schema_version"] == 1, "unknown schema_version")
    need(deck["content_status"] == "pending human review", "unexpected content_status")
    need(len(acids) == 20, f"expected 20 amino acids, found {len(acids)}")
    for field in ("id", "name", "code3", "code1"):
        values = [a[field] for a in acids]
        need(len(set(values)) == len(values), f"duplicate amino acid {field}")
    need({a["code3"] for a in acids} == set(EXPECTED), "wrong set of three-letter codes")
    everything = [x["id"] for x in acids + cards + deck["contrasts"]]
    need(len(set(everything)) == len(everything), "duplicate ID")

    ph = deck["conditions"]["ph"]
    need(ph == 7.4, "charges are labelled pH 7.4 but conditions.ph differs")
    for a in acids:
        code3 = a["code3"]
        if code3 not in EXPECTED:
            continue
        name, code1, formula, cls, pka, protonated = EXPECTED[code3]
        need(a["id"] == "aa." + code3.lower(), f"{code3}: ID does not match code")
        need((a["name"], a["code1"]) == (name, code1), f"{code3}: wrong name or one-letter code")
        need(a["aliases"] == ALIASES.get(code3, []), f"{code3}: wrong aliases")
        need(a["side_chain_class"] == cls, f"{code3}: wrong side-chain class")
        need(cls in deck["schema_notes"]["side_chain_classes"], f"{code3}: undocumented class")
        need(bool(a["side_chain"]), f"{code3}: missing side-chain description")

        s = a["structure"]
        cip = {} if code3 == "Gly" else {"alpha": "R" if code3 == "Cys" else "S"}
        cip.update({"Thr": {"beta": "R"}, "Ile": {"beta": "S"}}.get(code3, {}))
        need(s["chirality"] == ("achiral" if code3 == "Gly" else "L"), f"{code3}: wrong chirality")
        need((s["cip"] or {}) == cip, f"{code3}: wrong CIP labels")
        try:
            mol = parse_smiles(s["smiles"])
            need(formula_of(mol) == s["formula"] == formula, f"{code3}: SMILES or formula mismatch")
            need(cip_labels(mol) == cip, f"{code3}: SMILES stereochemistry is not the L form")
        except (ValueError, IndexError, KeyError, TypeError) as error:
            errors.append(f"{code3}: bad SMILES ({error})")

        ion, charge = a["ionization"], a["charge_ph_7_4"]
        need((ion is None) == (pka is None), f"{code3}: wrong ionizable status")
        if ion is None:
            need(charge == {"predominant": 0, "mean": 0}, f"{code3}: non-ionizable but charged")
            continue
        need(ion["pka_free_amino_acid"] == pka, f"{code3}: pKa differs from the source value")
        need(ion["charge_protonated"] == protonated
             and ion["charge_deprotonated"] == ion["charge_protonated"] - 1,
             f"{code3}: wrong acid/base charges")
        mean = ion["charge_protonated"] - 1 / (1 + 10 ** (ion["pka_free_amino_acid"] - ph))
        need(abs(charge["mean"] - mean) <= 0.0006, f"{code3}: mean charge inconsistent with pKa")
        need(charge["predominant"] == round(mean), f"{code3}: predominant charge inconsistent with pKa")

    by_id = {a["id"]: a for a in acids}
    need(set(deck["schema_notes"]["directions"]) == DIRECTIONS, "direction vocabulary mismatch")
    pairs = Counter((c["amino_acid_id"], c["direction"]) for c in cards)
    need(pairs == Counter((i, d) for i in by_id for d in DIRECTIONS), "card directions incomplete")
    for c in cards:
        a = by_id.get(c["amino_acid_id"])
        if a is None:
            errors.append(f"{c['id']}: unknown amino acid")
            continue
        need(c["id"] == f"{a['id']}.{c['direction']}", f"{c['id']}: ID does not match card")
        shown = a["name"] + (f" ({a['aliases'][0].lower()})" if a["aliases"] else "")
        content = {"code1_to_name": (a["code1"], a["name"], [a["name"], *a["aliases"]]),
                   "name_to_code1": (shown, a["code1"], [a["code1"]])}.get(c["direction"])
        need((c["prompt"], c["answer"], c["accepted_answers"]) == content,
             f"{c['id']}: prompt or answer does not match amino acid")

    contrasts = {frozenset(c["amino_acid_ids"]) for c in deck["contrasts"]}
    need(REQUIRED_CONTRASTS <= contrasts, "missing Asp/Asn or Glu/Gln contrast")
    for c in deck["contrasts"]:
        ids = c["amino_acid_ids"]
        need(len(set(ids)) == 2 and set(ids) <= set(by_id), f"{c['id']}: bad reference")
        need(c["id"] == "contrast." + "_".join(i.removeprefix("aa.") for i in ids),
             f"{c['id']}: ID does not match pair")
        need(bool(c["note"]), f"{c['id']}: empty note")
    return errors


def main():
    default = Path(__file__).resolve().parents[1] / "curriculum/amino_acids.json"
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else default
    try:
        deck = json.loads(path.read_text(encoding="utf-8"))
        errors = check(deck)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as error:
        errors = [f"unreadable or malformed deck: {error!r}"]
    if errors:
        print(f"FAILED: {len(errors)} problem(s)", *errors, sep="\n  ")
        return 1
    print(f"Amino acid deck passed: {len(deck['amino_acids'])} amino acids, "
          f"{len(deck['cards'])} cards, {len(deck['contrasts'])} contrasts")
    return 0


if __name__ == "__main__":
    sys.exit(main())
