"""Check the syllabus and the card files, then report coverage by category.

python3 fixtures/check_cards.py              check the real files
python3 fixtures/check_cards.py --self-test  prove each rule catches a broken file
"""
import copy
import re
import sys
from collections import Counter
from pathlib import Path
from urllib.parse import urlparse

import strict_json

root = Path(__file__).resolve().parents[1]
ID = re.compile(r"[0-9a-z]+(?:[._][0-9a-z]+)*")
STATUS = {"pending human review", "human reviewed"}


def fold(text):
    """Lowercase, like the app's own grading."""
    return " ".join(str(text).lower().split())


def plain(text):
    """Drops punctuation, so prompts that differ only in that count as the same."""
    return " ".join(re.findall(r"\w+", fold(text)))


def contains(prompt, answer):
    """Whole words only, so the answer "c" is not found inside "acid"."""
    return re.search(r"(?<!\w)" + re.escape(fold(answer)) + r"(?!\w)", fold(prompt)) is not None


def text(value):
    return isinstance(value, str) and bool(value.strip())


def is_records(value):
    return isinstance(value, list) and all(isinstance(x, dict) for x in value)


def is_texts(value):
    return isinstance(value, list) and all(isinstance(x, str) for x in value)


def syllabus_problems(syllabus):
    out = []
    if syllabus.get("schema_version") != 1:
        out.append("syllabus: unsupported schema_version")
    if syllabus.get("content_status") not in STATUS:
        out.append("syllabus: unknown content_status")
    sections = {s["id"] for s in syllabus["sections"]}
    disciplines = {d["id"] for d in syllabus["disciplines"]}
    categories = {c["id"] for c in syllabus["categories"]}
    topics = {t.get("id"): t for t in syllabus["topics"]}
    ids = [c["id"] for c in syllabus["categories"]] + [t.get("id") for t in syllabus["topics"]]
    out += [f"syllabus: duplicate ID {i}" for i, n in Counter(ids).items() if n > 1]
    out += [f"category {c['id']}: unknown section" for c in syllabus["categories"] if c["section"] not in sections]
    for topic in syllabus["topics"]:
        where = f"topic {topic.get('id')}"
        if not text(topic.get("id")) or not ID.fullmatch(topic["id"]):
            out.append(f"{where}: missing or malformed ID")
        if not text(topic.get("name")):
            out.append(f"{where}: empty name")
        if topic.get("category") not in categories:
            out.append(f"{where}: unknown category")
        if not topic.get("disciplines") or not set(topic["disciplines"]) <= disciplines:
            out.append(f"{where}: missing or unknown discipline")
        if not set(topic.get("also_in", [])) <= categories - {topic.get("category")}:
            out.append(f"{where}: bad also_in")
        # Following parents must end at the topic's own category.
        seen, parent = set(), topic.get("parent")
        while parent in topics and parent not in seen:
            seen.add(parent)
            parent = topics[parent].get("parent")
        if parent != topic.get("category"):
            out.append(f"{where}: parent does not lead to its category")
    for a, _, b in syllabus["edges"]:
        if a not in topics or b not in topics:
            out.append(f"edge {a} -> {b}: unknown topic")
    out += [f"edge {e}: listed twice" for e, n in Counter(map(tuple, syllabus["edges"])).items() if n > 1]
    return out


def card_problems(syllabus, files):
    """`files` maps a category ID, taken from the file name, to that file's content."""
    out, ids, prompts = [], Counter(), {}
    home = {t["id"]: t["category"] for t in syllabus["topics"]}
    categories = {c["id"] for c in syllabus["categories"]}
    for name, file in files.items():
        if name not in categories or file.get("category") != name:
            out.append(f"{name}: file name and category must match a syllabus category")
        if file.get("schema_version") != 1:
            out.append(f"{name}: unsupported schema_version")
        if file.get("content_status") not in STATUS:
            out.append(f"{name}: unknown content_status")
        # The app can't read a file without these lists, and one bad file hides every card.
        missing = [f for f in ("sources", "cards", "drawings_needed") if not is_records(file.get(f))]
        if missing:
            out += [f"{name}: {f} must be a list of objects, even if empty" for f in missing]
            continue
        wrong = [f"card {c.get('id')}: {f} must be a list of text" for c in file["cards"]
                 for f in ("sources", "accepted_answers") if f in c and not is_texts(c[f])]
        if wrong:
            out += wrong
            continue

        sources = Counter(s.get("id") for s in file["sources"])
        out += [f"{name}: source {i} listed twice" for i, n in sources.items() if n > 1]
        for source in file["sources"]:
            url = urlparse(source.get("url") or "")
            if not text(source.get("id")) or not text(source.get("title")):
                out.append(f"{name}: source without an ID or title")
            if url.scheme != "https" or not url.netloc:
                out.append(f"{name}: source {source.get('id')} needs an https URL")
        used = {s for c in file["cards"] for s in c.get("sources") or []}
        out += [f"{name}: source {s} is never used" for s in sources if s not in used]

        for card in file["cards"] + file["drawings_needed"]:
            card_id, where = card.get("id"), f"card {card.get('id')}"
            ids[card_id] += 1
            if not text(card_id) or not ID.fullmatch(card_id):
                out.append(f"{name}: missing or malformed card ID {card_id!r}")
            elif not card_id.startswith(name.lower() + "."):
                out.append(f"{where}: ID must start with {name.lower()}.")
            if card.get("topic") not in home:
                out.append(f"{where}: unknown topic {card.get('topic')}")
            elif home[card["topic"]] != name:
                out.append(f"{where}: topic {card['topic']} belongs to {home[card['topic']]}")

        for drawing in file["drawings_needed"]:
            if not text(drawing.get("description")):
                out.append(f"card {drawing.get('id')}: empty description")

        for card in file["cards"]:
            where = f"card {card.get('id')}"
            out += [f"{where}: empty {f}" for f in ("prompt", "answer", "explanation") if not text(card.get(f))]
            if not card.get("sources"):
                out.append(f"{where}: no source")
            out += [f"{where}: undefined source {s}" for s in card.get("sources") or [] if s not in sources]
            # Optional, so files written before the field still pass.
            if not isinstance(card.get("core", False), bool):
                out.append(f"{where}: core must be true or false")
            if "was_core" in card and (card["was_core"] is not True or card.get("core")):
                out.append(f"{where}: was_core must be true, on a card outside the core")

            accepted = card.get("accepted_answers")
            if card.get("kind") == "typed":
                if not accepted or not all(text(a) for a in accepted):
                    out.append(f"{where}: typed card needs accepted answers")
                    accepted = []
                if fold(card.get("answer")) not in map(fold, accepted):
                    out.append(f"{where}: its own answer is not accepted")
                if len(set(map(fold, accepted))) != len(accepted):
                    out.append(f"{where}: accepted answer listed twice")
                out += [f"{where}: accepted answer {a!r} is in the prompt" for a in accepted
                        if contains(card.get("prompt", ""), a)]
            elif card.get("kind") == "reveal":
                if accepted is not None:
                    out.append(f"{where}: reveal cards are not graded, so they take no accepted answers")
            else:
                out.append(f"{where}: unknown kind {card.get('kind')!r}")

            key = plain(card.get("prompt", ""))
            if key in prompts:
                other = prompts[key]
                same = fold(other.get("answer")) == fold(card.get("answer"))
                out.append(f"{where}: {'duplicate' if same else 'conflicting'} prompt, also on {other.get('id')}")
            elif key:
                prompts[key] = card
    out += [f"card ID {i} used {n} times" for i, n in ids.items() if n > 1]
    return out


def report(syllabus, files):
    print("category  topics  covered  typed  reveal  cards  core  drawings needed")
    total = Counter()
    for category in (c["id"] for c in syllabus["categories"]):
        topics = {t["id"]: t for t in syllabus["topics"] if t["category"] == category}
        cards = files.get(category, {}).get("cards", [])
        used = {c["topic"] for c in cards}
        # A broader topic is covered when a topic under it is.
        for topic in list(used):
            while topic in topics:
                used.add(topic)
                topic = topics[topic]["parent"]
        kinds = Counter(c["kind"] for c in cards)
        row = [len(topics), len(used & topics.keys()), kinds["typed"], kinds["reveal"], len(cards),
               sum(c.get("core", False) for c in cards), len(files.get(category, {}).get("drawings_needed", []))]
        total.update(dict(enumerate(row)))
        print("{:8}  {:6}  {:7}  {:5}  {:6}  {:5}  {:4}  {:6}".format(category, *row))
        # The amino acid deck covers its own topic.
        gaps = [t for t in topics if t not in used and t != "amino_acids"] if cards else []
        if gaps:
            print("          no cards:", ", ".join(gaps))
    print("{:8}  {:6}  {:7}  {:5}  {:6}  {:5}  {:4}  {:6}".format("total", *(total[i] for i in range(7))))


def self_test(syllabus):
    topics = [t["id"] for t in syllabus["topics"] if t["category"] == "1D"]
    other = next(t["id"] for t in syllabus["topics"] if t["category"] == "2A")
    typed = dict(id="1d.a", topic=topics[0], kind="typed", prompt="Which gas is used?", answer="Oxygen",
                 accepted_answers=["Oxygen", "O2"], explanation="Because.", sources=["s"])
    reveal = dict(id="1d.b", topic=topics[0], kind="reveal", prompt="Why is it used?", answer="It accepts electrons.",
                  explanation="Because.", sources=["s"])
    good = dict(schema_version=1, content_status="pending human review", category="1D",
                sources=[dict(id="s", title="T", url="https://example.org/a")], cards=[typed, reveal],
                drawings_needed=[dict(id="1d.c", topic=topics[0], description="A curve.")])
    assert card_problems(syllabus, {"1D": good}) == []
    for value in (True, False):
        reveal["core"] = value
        assert card_problems(syllabus, {"1D": good}) == []
    del reveal["core"]

    def broken(expected, change):
        file = copy.deepcopy(good)
        change(file, *file["cards"])
        found = card_problems(syllabus, {"1D": file})
        assert any(expected in p for p in found), (expected, found)

    broken("used 2 times", lambda f, a, b: b.update(id="1d.a"))
    broken("used 2 times", lambda f, a, b: f["drawings_needed"][0].update(id="1d.a"))
    broken("missing or malformed card ID", lambda f, a, b: a.pop("id"))
    broken("must start with", lambda f, a, b: a.update(id="2a.a"))
    broken("unknown topic", lambda f, a, b: a.update(topic="nope"))
    broken("belongs to 2A", lambda f, a, b: a.update(topic=other))
    for field in ("prompt", "answer", "explanation"):
        broken(f"empty {field}", lambda f, a, b: b.update({field: " "}))
    broken("duplicate prompt", lambda f, a, b: b.update(prompt="which gas  is used", answer="oxygen"))
    broken("conflicting prompt", lambda f, a, b: b.update(prompt="Which gas is used?"))
    broken("is in the prompt", lambda f, a, b: a.update(prompt="Is O2 used?"))
    for field in ("sources", "cards", "drawings_needed"):
        broken(f"{field} must be a list", lambda f, a, b: f.pop(field))
        broken(f"{field} must be a list", lambda f, a, b: f.update({field: None}))
        broken(f"{field} must be a list", lambda f, a, b: f.update({field: ["x"]}))
    broken("accepted_answers must be a list of text", lambda f, a, b: a.update(accepted_answers="Oxygen"))
    broken("accepted_answers must be a list of text", lambda f, a, b: a.update(accepted_answers=["Oxygen", 2]))
    broken("sources must be a list of text", lambda f, a, b: a.update(sources="s"))
    broken("own answer is not accepted", lambda f, a, b: a.update(accepted_answers=["O2"]))
    broken("needs accepted answers", lambda f, a, b: a.update(accepted_answers=[]))
    broken("take no accepted answers", lambda f, a, b: b.update(accepted_answers=["x"]))
    broken("unknown kind", lambda f, a, b: a.update(kind="choice"))
    broken("no source", lambda f, a, b: a.update(sources=[]))
    broken("undefined source", lambda f, a, b: a.update(sources=["t"]))
    broken("needs an https URL", lambda f, a, b: f["sources"][0].update(url="http://example.org/a"))
    broken("needs an https URL", lambda f, a, b: f["sources"][0].pop("url"))
    for value in ("true", 1, None):
        broken("core must be true or false", lambda f, a, b: a.update(core=value))
    broken("was_core must be true", lambda f, a, b: a.update(core=False, was_core=False))
    broken("was_core must be true", lambda f, a, b: a.update(core=True, was_core=True))
    broken("content_status", lambda f, a, b: f.update(content_status="reviewed"))
    broken("schema_version", lambda f, a, b: f.update(schema_version=2))
    broken("must match", lambda f, a, b: f.update(category="1A"))

    cycle = copy.deepcopy(syllabus)
    cycle["topics"][0]["parent"] = cycle["topics"][0]["id"]
    assert any("does not lead" in p for p in syllabus_problems(cycle))
    twice = copy.deepcopy(syllabus)
    twice["topics"].append(twice["topics"][0])
    assert any("duplicate ID" in p for p in syllabus_problems(twice))
    strict_json.self_test()
    print("Self-test passed: every broken file was caught")


if __name__ == "__main__":
    syllabus = strict_json.load(root / "curriculum/syllabus.json")
    if "--self-test" in sys.argv[1:]:
        self_test(syllabus)
        sys.exit()
    files = {p.stem: strict_json.load(p) for p in sorted((root / "curriculum/cards").glob("*.json"))}
    problems = syllabus_problems(syllabus) + card_problems(syllabus, files)
    if problems:
        sys.exit("\n".join(problems + [f"{len(problems)} problems"]))
    report(syllabus, files)
    print("Syllabus and card checks passed")
