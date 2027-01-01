"""Check the pathways.

python3 fixtures/check_pathways.py              the file
python3 fixtures/check_pathways.py --self-test

MAKEUP is a second copy of the chemistry, written from molecular formulas and not from the file. Each reaction must balance in
carbon, nitrogen, phosphate, coenzyme A and electrons, so a wrong product, a missing CO₂ or an NADH on the wrong side shows up
here. Water and protons can't be checked this way: they carry none of these. An enzyme's name must fit what its step does,
and the yields that the summaries give must follow from the steps.

It can't tell whether a control, a place in the cell or a reversible step is right. A reader has to check those.
"""
import argparse
import copy
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

from strict_json import load

ROOT = Path(__file__).resolve().parent.parent
SITES = re.compile(r"https://(openstax\.org/books/|(bio|chem|med)\.libretexts\.org/|en\.wikipedia\.org/wiki/|www\.ncbi\.nlm\.nih\.gov/)")


def made(formula="", **parts):
    """Carbon, nitrogen and electrons of a neutral molecule, with the groups it carries. Water, a proton and phosphoric acid have
    no electrons to give by this count, so an ester or a charge changes nothing."""
    atoms = Counter()
    for atom, count in re.findall(r"([CHON])(\d*)", formula):
        atoms[atom] += int(count or 1)
    total = Counter(C=atoms["C"], N=atoms["N"], e=4 * atoms["C"] + atoms["H"] - 2 * atoms["O"] - 3 * atoms["N"])
    total.update(parts)
    return total


def chain(units):
    return made(f"C{6 * units}H{12 * units}O{6 * units}")


GLUCOSE, PALMITATE = "C6H12O6", "C16H32O2"
MAKEUP = {
    # Carriers. Each letter is the part that never changes.
    "ATP": made(A=1, P=3), "ADP": made(A=1, P=2), "AMP": made(A=1, P=1), "GTP": made(G=1, P=3), "GDP": made(G=1, P=2), "UTP": made(U=1, P=3),
    "UDP": made(U=1, P=2), "NAD⁺": made(D=1), "NADH": made(D=1, e=2), "NADP⁺": made(R=1), "NADPH": made(R=1, e=2), "FAD": made(F=1),
    "FADH₂": made(F=1, e=2), "ubiquinone": made(Q=1), "ubiquinol": made(Q=1, e=2), "cytochrome c (oxidized)": made(Y=1),
    "cytochrome c (reduced)": made(Y=1, e=1), "coenzyme A": made(S=1), "carnitine": made(K=1),
    "inorganic phosphate": made(P=1), "pyrophosphate": made(P=2), "water": made("H2O"), "CO₂": made("CO2"), "O₂": made("O2"), "bicarbonate": made("CH2O3"),
    "ammonia": made("H3N"), "proton gradient": made(),
    # Sugars.
    "glucose": made(GLUCOSE), "free glucose": made(GLUCOSE), "glucose 6-phosphate": made(GLUCOSE, P=1), "glucose 1-phosphate": made(GLUCOSE, P=1),
    "fructose 6-phosphate": made(GLUCOSE, P=1), "fructose 1,6-bisphosphate": made(GLUCOSE, P=2), "UDP-glucose": made(GLUCOSE, U=1, P=2),
    "dihydroxyacetone phosphate": made("C3H6O3", P=1), "glyceraldehyde 3-phosphate": made("C3H6O3", P=1), "1,3-bisphosphoglycerate": made("C3H6O4", P=2),
    "3-phosphoglycerate": made("C3H6O4", P=1), "2-phosphoglycerate": made("C3H6O4", P=1), "phosphoenolpyruvate": made("C3H4O3", P=1),
    "6-phosphogluconolactone": made("C6H10O6", P=1), "6-phosphogluconate": made("C6H12O7", P=1), "ribulose 5-phosphate": made("C5H10O5", P=1),
    "ribose 5-phosphate": made("C5H10O5", P=1), "five-carbon sugar phosphates": made("C5H10O5", P=1),
    "glycogen chain": chain(10), "glycogen": chain(10), "branched glycogen": chain(10), "branch of glycogen": chain(10), "longer glycogen chain": chain(11),
    "shorter glycogen": chain(9), "unbranched chain": chain(9),
    # Acids.
    "pyruvate": made("C3H4O3"), "oxaloacetate": made("C4H4O5"), "citrate": made("C6H8O7"), "isocitrate": made("C6H8O7"), "α-ketoglutarate": made("C5H6O5"),
    "succinate": made("C4H6O4"), "fumarate": made("C4H4O4"), "malate": made("C4H6O5"), "acetyl-CoA": made("C2H4O2", S=1), "succinyl-CoA": made("C4H6O4", S=1),
    "malonyl-CoA": made("C3H4O4", S=1),
    # Fat, with palmitate as the example.
    "fatty acid": made(PALMITATE), "fatty acyl-CoA": made(PALMITATE, S=1), "acylcarnitine": made(PALMITATE, K=1), "trans-enoyl-CoA": made("C16H30O2", S=1),
    "3-hydroxyacyl-CoA": made("C16H32O3", S=1), "3-ketoacyl-CoA": made("C16H30O3", S=1), "shorter fatty acyl-CoA": made("C14H28O2", S=1),
    "acetyl group": made("C2H4O2"), "malonyl group": made("C3H4O4"), "four-carbon ketoacyl group": made("C4H6O3"), "ketoacyl group": made("C4H6O3"),
    "hydroxyacyl group": made("C4H8O3"), "enoyl group": made("C4H6O2"), "saturated acyl group": made("C4H8O2"),
    "acetoacetyl-CoA": made("C4H6O3", S=1), "HMG-CoA": made("C6H10O5", S=1), "acetoacetate": made("C4H6O3"), "β-hydroxybutyrate": made("C4H8O3"),
    "acetone": made("C3H6O"),
    # Urea cycle.
    "carbamoyl phosphate": made("CH3NO2", P=1), "ornithine": made("C5H12N2O2"), "citrulline": made("C6H13N3O3"), "aspartate": made("C4H7NO4"),
    "argininosuccinate": made("C10H18N4O6"), "arginine": made("C6H14N4O2"), "urea": made("CH4N2O"),
}
# How many of each a step needs, where it is not one of each. The file leaves these out.
COUNTS = {
    "path.gluconeogenesis.reverse_glycolysis": {"phosphoenolpyruvate": 2, "ATP": 2, "NADH": 2},
    "path.electron_transport.complex_iii": {"cytochrome c (oxidized)": 2, "cytochrome c (reduced)": 2},
    "path.electron_transport.complex_iv": {"cytochrome c (reduced)": 4, "cytochrome c (oxidized)": 4, "water": 2},
    "path.pentose_phosphate.rearrangement": {"five-carbon sugar phosphates": 3, "fructose 6-phosphate": 2},
}
# What a used carrier leaves behind when the file does not list it.
SPENT = {"ATP": "ADP", "GTP": "GDP", "NADPH": "NADP⁺", "NADH": "NAD⁺"}
# Net yield of a pathway, as its summary has it. `times` is how often each step runs for one turn.
YIELDS = {
    "path.glycolysis": ({"ATP": 2, "NADH": 2}, lambda place: 2 if place >= 6 else 1),
    "path.citric_acid_cycle": ({"NADH": 3, "FADH₂": 1, "GTP": 1, "CO₂": 2}, lambda place: 1),
    "path.gluconeogenesis": ({"ATP": -4, "GTP": -2, "NADH": -2}, lambda place: 2 if place <= 2 else 1),
    "path.beta_oxidation": ({"FADH₂": 1, "NADH": 1}, lambda place: 1),
}


def amount(name):
    """"ATP (2)" is two of them."""
    found = re.fullmatch(r"(.+) \((\d+)\)", name)
    return (found[1], int(found[2])) if found else (name, 1)


def listed(step, *keys):
    counts = COUNTS.get(step["id"], {})
    total = Counter()
    for key in keys:
        for name in step[key]:
            name, count = amount(name)
            total[name] += counts.get(name, count)
    return total


def unbalanced(step):
    """The elements and carriers that differ between the two sides."""
    into, out = listed(step, "substrates", "uses"), listed(step, "products", "makes")
    for name in [*into, *out]:
        if name not in MAKEUP:
            return [f"unknown compound {name}"]
    free = 0
    for name, left in SPENT.items():
        if into[name] and not out[left] and not (name == "ATP" and out["AMP"]):
            out[left] += into[name]
            free += into[name] if name in ("ATP", "GTP") else 0
    change = Counter()
    for side, sign in ((into, 1), (out, -1)):
        for name, count in side.items():
            for part, size in MAKEUP[name].items():
                change[part] += sign * count * size
    # An ATP that is only split leaves a phosphate behind.
    if 0 < change["P"] <= free and "inorganic phosphate" not in out:
        change["P"] = 0
    return [f"{part} {count:+}" for part, count in sorted(change.items()) if count]


def misnamed(step):
    """Whether an enzyme's name says something else than its step does."""
    name, into, out = step["enzyme"]["name"], listed(step, "substrates", "uses"), listed(step, "products", "makes")
    everything = {**into, **out}
    electrons = {"NADH", "NADPH", "FADH₂"} & set(everything)
    rules = [
        ("dehydrogenase", bool(electrons)), ("kinase", "carboxykinase" in name or {"ATP", "ADP"} & set(everything)),
        ("synthetase", bool({"ATP", "GTP"} & set(everything))), (" carboxylase", "CO₂" in into), ("carboxykinase", "CO₂" in out),
        ("phosphatase", "inorganic phosphate" in out), ("hydratase", "water" in into), ("phosphorylase", bool({"inorganic phosphate", "pyrophosphate"} & set(everything))),
        ("isomerase", sum(into.values()) == sum(out.values()) == 1), ("mutase", sum(into.values()) == sum(out.values()) == 1),
    ]
    return [word for word, fits in rules if name.endswith(word) and not fits]


def says(text, name):
    return re.search(rf"(?<![\w-]){re.escape(name.lower())}(?![\w-])", text.lower()) is not None


def check(file, topics):
    errors = []
    bad = lambda where, what: errors.append(f"{where}: {what}")
    if set(file) != {"schema_version", "content_status", "schema_notes", "sources", "pathways"} or file["schema_version"] != 1:
        return ["the file has other fields or another version"]
    if file["content_status"] != "pending human review":
        bad("file", "content_status changes only after a review")
    sources = {s["id"]: s for s in file["sources"]}
    if len(sources) != len(file["sources"]) or len({s["url"] for s in sources.values()}) != len(sources):
        bad("sources", "repeated ID or page")
    for source in sources.values():
        if set(source) != {"id", "title", "url"} or not source["title"].strip() or not SITES.match(source["url"]):
            bad(source["id"], "not a page on an allowed site")
    used, ids, names = set(), Counter(), defaultdict(set)
    lists = ("substrates", "products", "uses", "makes", "activators", "inhibitors", "sources")
    for pathway in file["pathways"]:
        where, steps = pathway["id"], pathway["steps"]
        ids[where] += 1
        if set(pathway) != {"id", "topic", "name", "summary", "steps"} or not re.fullmatch(r"path\.[a-z_]+", where):
            bad(where, "other fields, or a bad ID")
        if pathway["topic"] not in topics:
            bad(where, "not a broad topic")
        places = [s["place"] for s in steps]
        if sorted(set(places)) != list(range(1, max(places) + 1)) or places != sorted(places) or len(set(places)) < 3:
            bad(where, "places have a gap, are out of order or are fewer than three")
        if len({s["event"] for s in steps}) != len(steps):
            bad(where, "two steps look the same in the ordering drill")
        for index, step in enumerate(steps):
            at = step["id"]
            ids[at] += 1
            if set(step) - {"note"} != {"id", "place", "event", "enzyme", "reversible", "location", *lists} or not re.fullmatch(re.escape(where) + r"\.[a-z0-9_]+", at):
                bad(at, "other fields, or a bad ID")
                continue
            texts = [step["event"], step["location"], step.get("note", "x"), *(t for key in lists for t in step[key])]
            if any(not isinstance(t, str) or not t.strip() or t != t.strip() for t in texts) or not step["event"].endswith("."):
                bad(at, "blank or untrimmed text, or an event without a period")
            used |= set(step["sources"])
            if not step["sources"] or not set(step["sources"]) <= set(sources):
                bad(at, "no source, or an unknown one")
            elif not any("openstax.org" in sources[s]["url"] for s in step["sources"]) and len(step["sources"]) < 2:
                bad(at, "needs the textbook library or two public sources")
            if set(step["activators"]) & set(step["inhibitors"]):
                bad(at, "the same control both ways")
            if bool(step["substrates"]) != bool(step["products"]) or step["reversible"] not in (None, True, False):
                bad(at, "half a reaction")
            for product in step["products"]:
                if says(step["event"], product):
                    bad(at, f"the event gives away {product}")
            enzyme = step["enzyme"]
            if enzyme:
                accepted = enzyme["accepted"]
                incomplete = enzyme.get("incomplete", [])
                if set(enzyme) - {"incomplete"} != {"name", "accepted", "asked"} or accepted[:1] != [enzyme["name"]] or len({a.lower() for a in accepted}) != len(accepted):
                    bad(at, "accepted names are repeated, or the first is not the shown one")
                if {a.lower() for a in accepted} & {i.lower() for i in incomplete} or any(not i.strip() for i in incomplete):
                    bad(at, "a name is both enough and not enough")
                if says(step["event"], enzyme["name"]):
                    bad(at, "the event names the enzyme")
                if enzyme["asked"] and not step["substrates"]:
                    bad(at, "asks for the enzyme of no reaction")
                names[enzyme["name"]].add(at)
            if not step["substrates"]:
                continue
            for problem in unbalanced(step):
                bad(at, f"does not balance: {problem}")
            for word in misnamed(step) if enzyme else []:
                bad(at, f"does not do what “{word}” says")
            # Something it starts from must come from an earlier step, unless it is the first reaction.
            earlier = {p for s in steps[:index] for p in s["products"] + s["makes"]}
            if any(s["substrates"] for s in steps[:index]) and not earlier & set(step["substrates"]) and at not in LOOSE:
                bad(at, "nothing it starts from was made before it")
        if where in YIELDS and not errors:
            expected, times = YIELDS[where]
            net = Counter()
            for step in steps:
                if not step["substrates"]:
                    continue
                turns = times(step["place"])
                for side, sign in (("makes", 1), ("uses", -1)):
                    for name, count in listed(step, side).items():
                        net[name] += sign * count * turns
            for name, count in expected.items():
                if net[name] != count:
                    bad(where, f"makes {net[name]} {name}, not {count}")
                if not re.search(rf"\b{abs(count)} {re.escape(name)}", pathway["summary"]) and not (abs(count) == 1 and f"one {name}" in pathway["summary"]):
                    bad(where, f"the summary does not say {abs(count)} {name}")
    for name, count in ids.items():
        if count > 1:
            bad(name, "repeated ID")
    for source in set(sources) - used:
        bad(source, "not cited")
    return errors


# Steps that start from a general kind of molecule, or join electrons from elsewhere.
LOOSE = {
    "path.electron_transport.complex_ii", "path.electron_transport.atp_synthase", "path.pentose_phosphate.rearrangement", "path.glycogen_synthesis.branching",
    "path.glycogen_breakdown.debranching", "path.fatty_acid_synthesis.condensation", "path.fatty_acid_synthesis.first_reduction",
}


def self_test(file, topics):
    """Each of these must be caught, and by the check meant for it."""
    def step(data, name):
        return next(s for p in data["pathways"] for s in p["steps"] if s["id"] == "path." + name)

    def edit(name, key, value):
        return lambda data: step(data, name).__setitem__(key, value)

    def swap(data):
        steps = data["pathways"][0]["steps"]
        steps[1]["place"], steps[2]["place"] = 3, 2
        steps[1], steps[2] = steps[2], steps[1]

    cases = [
        ("a wrong product", edit("citric_acid_cycle.isocitrate_dehydrogenase", "products", ["succinate"]), "does not balance: C"),
        ("a missing CO₂", edit("citric_acid_cycle.ketoglutarate_dehydrogenase", "makes", ["NADH"]), "does not balance: C"),
        ("the wrong carrier", edit("citric_acid_cycle.succinate_dehydrogenase", "makes", ["NADH"]), "does not balance: D"),
        ("no electrons out", edit("glycolysis.gapdh", "makes", ["NAD⁺"]), "does not balance: e"),
        ("a lost phosphate", edit("glycolysis.pyruvate_kinase", "makes", ["ADP"]), "does not balance: P"),
        ("a lost nitrogen", edit("urea_cycle.ass", "substrates", ["citrulline"]), "does not balance: C"),
        ("an unknown compound", edit("glycolysis.enolase", "products", ["phosphoenolpiruvate"]), "unknown compound"),
        ("steps swapped", swap, "was made before"),
        ("a gap", edit("urea_cycle.arginase", "place", 7), "places have a gap"),
        ("a product in the event", edit("urea_cycle.arginase", "event", "Urea is cut off."), "gives away urea"),
        ("one enzyme for another", lambda d: step(d, "glycolysis.aldolase")["enzyme"].update(name="hexose kinase", accepted=["hexose kinase"]), "what “kinase” says"),
        ("a dehydrogenase without electrons", lambda d: step(d, "glycolysis.enolase")["enzyme"].update(name="x dehydrogenase", accepted=["x dehydrogenase"]), "“dehydrogenase”"),
        ("a repeated name", lambda d: step(d, "glycolysis.aldolase")["enzyme"]["accepted"].append("Aldolase"), "accepted names"),
        ("a name that is and isn't enough", lambda d: step(d, "urea_cycle.cps1")["enzyme"]["incomplete"].append("CPS I"), "both enough"),
        ("a control both ways", edit("glycolysis.phosphofructokinase", "activators", ["ATP"]), "both ways"),
        ("one web page", edit("urea_cycle.asl", "sources", ["wiki_urea"]), "two public sources"),
        ("an unknown source", edit("urea_cycle.asl", "sources", ["nowhere"]), "unknown one"),
        ("another site", lambda d: d["sources"][0].update(url="https://example.com/a"), "allowed site"),
        ("a narrow topic", lambda d: d["pathways"][0].update(topic="amino_acids_x"), "broad topic"),
        ("a repeated step", lambda d: step(d, "urea_cycle.asl").update(id="path.urea_cycle.otc"), "repeated ID"),
        ("a wrong yield", lambda d: d["pathways"][0].update(summary="A net gain of 4 ATP and 2 NADH."), "summary does not say 2 ATP"),
        ("certified early", lambda d: d.update(content_status="reviewed"), "after a review"),
        ("an extra field", lambda d: step(d, "urea_cycle.asl").update(extra=1), "other fields"),
    ]
    missed = []
    for name, change, message in cases:
        data = copy.deepcopy(file)
        change(data)
        found = check(data, topics)
        if not any(message in error for error in found):
            missed.append(f"{name}: {found[:2]}")
    # The chemistry itself: known to balance, and known not to.
    lactate = dict(id="x", substrates=["pyruvate"], uses=["NADH"], products=["lactate"], makes=["NAD⁺"])
    MAKEUP["lactate"] = made("C3H6O3")
    if unbalanced(lactate) or not unbalanced(dict(lactate, uses=[])):
        missed.append("pyruvate to lactate")
    return missed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true")
    options = parser.parse_args()
    topics = {t["id"] for t in load(ROOT / "curriculum/syllabus.json")["topics"] if t["parent"] == t["category"]}
    file = load(ROOT / "curriculum/pathways.json")
    errors = check(file, topics)
    if not errors and options.self_test:
        errors = [f"Self-test missed {m}" for m in self_test(file, topics)]
    if errors:
        print(*errors, sep="\n")
        sys.exit(1)
    steps = [s for p in file["pathways"] for s in p["steps"]]
    print("Self-test passed: every planted mistake was caught" if options.self_test else
          f"Pathways check passed: {len(file['pathways'])} pathways, {len(steps)} steps, {sum(bool(s['substrates']) for s in steps)} balanced reactions")


if __name__ == "__main__":
    main()
