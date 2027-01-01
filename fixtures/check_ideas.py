"""Check the idea tags, then report how many ideas each topic has.

python3 fixtures/check_ideas.py              check the real files
python3 fixtures/check_ideas.py --self-test  prove each rule catches a broken file

StudyIdeas.swift applies the structural rules too. The format is in curriculum/questions.md.
"""
import copy
import re
import sys
from collections import Counter
from pathlib import Path

import strict_json
from check_questions import usable

root = Path(__file__).resolve().parents[1]
FILE = {"schema_version", "category", "topics", "questions", "cards"}
IDEA = {"id", "name", "mix_up"}


def problems(syllabus, files, content):
    """`files` maps a category ID to its ideas. `content` maps "questions" and "cards" to each ID's topic."""
    out = []
    categories = {c["id"] for c in syllabus["categories"]}
    topics = {t["id"]: t for t in syllabus["topics"]}

    def broad(topic):
        while topics[topic]["parent"] not in categories:
            topic = topics[topic]["parent"]
        return topic

    for name, file in files.items():
        if set(file) != FILE:
            out.append(f"{name}: missing or unknown fields {sorted(set(file) ^ FILE)}")
            continue
        if name not in categories or file["category"] != name:
            out.append(f"{name}: file name and category must match a syllabus category")
        if file["schema_version"] != 1:
            out.append(f"{name}: unsupported schema_version")
        known = set()
        for topic, ideas in file["topics"].items():
            if topic not in topics or topics[topic]["parent"] != name:
                out.append(f"{name}: {topic} is not a broad topic of {name}")
            if not 3 <= len(ideas) <= 8:
                out.append(f"{name}: {topic} needs 3 to 8 ideas")
            for idea in ideas:
                where = f"idea {topic}.{idea.get('id')}"
                if set(idea) != IDEA:
                    out.append(f"{where}: missing or unknown fields {sorted(set(idea) ^ IDEA)}")
                    continue
                if not re.fullmatch(r"[0-9a-z]+(_[0-9a-z]+)*", str(idea["id"])):
                    out.append(f"{where}: ID must look like short_name")
                if not usable(idea["name"]) or not usable(idea["mix_up"]):
                    out.append(f"{where}: blank, untrimmed or oversized text, or a link in the text")
                if f"{topic}.{idea['id']}" in known:
                    out.append(f"{where}: listed twice")
                known.add(f"{topic}.{idea['id']}")
        for kind, topic_of in content.items():
            for item, tag in file[kind].items():
                if item not in topic_of:
                    out.append(f"{name}: no such entry in the {kind}: {item}")
                elif tag not in known:
                    out.append(f"{name}: {item} has an unknown idea {tag}")
                elif tag.split(".")[0] != broad(topic_of[item]):
                    out.append(f"{name}: {item} is on {broad(topic_of[item])}, but its idea is {tag}")
            out += [f"{name}: {item} has no idea" for item, topic in topic_of.items() if topics[topic]["category"] == name and item not in file[kind]]
    return out


def warnings(files):
    """Soft limits. Call it only on files without problems."""
    out = []
    for file in files.values():
        asked = Counter(file["questions"].values())
        for topic, ideas in file["topics"].items():
            for idea in ideas:
                where = f"idea {topic}.{idea['id']}"
                for field, most in (("name", 6), ("mix_up", 15)):
                    if len(idea[field].split()) > most:
                        out.append(f"{where}: {field} is over {most} words")
                count = asked[f"{topic}.{idea['id']}"]
                if count < 2:
                    out.append(f"{where}: {count} questions, aim for 2 so that a fresh one can prove a fix")
    return out


def self_test(syllabus):
    categories = {c["id"] for c in syllabus["categories"]}
    topic, other = [t["id"] for t in syllabus["topics"] if t["parent"] == "1D"][:2]
    narrow = next(t for t in syllabus["topics"] if t["category"] == "1D" and t["parent"] not in categories)
    content = {"questions": {f"1d.q.n{n}": topic for n in range(6)} | {"1a.q.x": "enzymes"}, "cards": {"1d.card": topic}}
    good = dict(schema_version=1, category="1D", topics={topic: [dict(id=i, name="Adding", mix_up="Thinks it subtracts") for i in ("one", "two", "three")]},
                questions={f"1d.q.n{n}": f"{topic}.{('one', 'two', 'three')[n % 3]}" for n in range(6)}, cards={"1d.card": f"{topic}.one"})
    assert problems(syllabus, {}, content) == [] and problems(syllabus, {"1D": good}, content) == [] and warnings({"1D": good}) == []

    def broken(expected, change, check=lambda file: problems(syllabus, {"1D": file}, content)):
        file = copy.deepcopy(good)
        change(file)
        found = check(file)
        assert any(expected in p for p in found), (expected, found)

    broken("unknown fields", lambda f: f.update(note="x"))
    broken("must match", lambda f: f.update(category="1A"))
    broken("schema_version", lambda f: f.update(schema_version=2))
    broken("not a broad topic", lambda f: f["topics"].update({narrow["id"]: f["topics"][topic]}))
    broken("not a broad topic", lambda f: f["topics"].update(enzymes=f["topics"][topic]))
    broken("3 to 8 ideas", lambda f: f["topics"][topic].pop())
    broken("unknown fields", lambda f: f["topics"][topic][0].pop("mix_up"))
    broken("look like", lambda f: f["topics"][topic][0].update(id="One"))
    broken("blank", lambda f: f["topics"][topic][0].update(mix_up=" "))
    broken("listed twice", lambda f: f["topics"][topic][0].update(id="two"))
    broken("no such entry", lambda f: f["questions"].update({"1d.q.gone": f"{topic}.one"}))
    broken("unknown idea", lambda f: f["cards"].update({"1d.card": f"{topic}.four"}))
    broken("but its idea is", lambda f: (f["topics"].update({other: f["topics"][topic]}), f["cards"].update({"1d.card": f"{other}.one"})))
    broken("has no idea", lambda f: f["questions"].pop("1d.q.n0"))
    broken("has no idea", lambda f: f["cards"].clear())
    for expected, change in (("name is over 6", lambda f: f["topics"][topic][0].update(name="a b c d e f g")),
                             ("mix_up is over 15", lambda f: f["topics"][topic][0].update(mix_up="a " * 15 + "b")),
                             ("1 questions", lambda f: f["questions"].update({"1d.q.n0": f"{topic}.two"}))):
        broken(expected, change, lambda file: warnings({"1D": file}))
    # A card on a narrower topic takes an idea of its broad topic.
    content["cards"]["1d.narrow"] = narrow["id"]
    file = copy.deepcopy(good)
    file["topics"][narrow["parent"]] = file["topics"][topic]
    file["cards"]["1d.narrow"] = f"{narrow['parent']}.one"
    assert problems(syllabus, {"1D": file}, content) == [], problems(syllabus, {"1D": file}, content)
    strict_json.self_test()
    print("Self-test passed: every broken file was caught")


if __name__ == "__main__":
    syllabus = strict_json.load(root / "curriculum/syllabus.json")
    if "--self-test" in sys.argv[1:]:
        self_test(syllabus)
        sys.exit()

    def load(folder):
        return {p.stem: strict_json.load(p) for p in sorted((root / "curriculum" / folder).glob("*.json"))}

    files = load("ideas")
    found = problems(syllabus, files, {kind: {i["id"]: i["topic"] for f in load(kind).values() for i in f[kind]} for kind in ("questions", "cards")})
    if found:
        sys.exit("\n".join(found + [f"{len(found)} problems"]))
    for warning in warnings(files):
        print(f"Warning: {warning}")
    for file in files.values():
        for topic, ideas in file["topics"].items():
            print(f"{topic}: {len(ideas)}")
    print(f"Idea checks passed: {sum(len(i) for f in files.values() for i in f['topics'].values())} ideas in {len(files)} categories")
