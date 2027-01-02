"""Check the worked mistakes, then report how many each topic has.

python3 fixtures/check_worked_mistakes.py              check the real files
python3 fixtures/check_worked_mistakes.py --self-test  prove each rule catches a broken file

WorkedMistakes.swift applies the structural rules too. The format is in curriculum/worked-mistakes/README.md.
"""
import copy
import re
import sys
from collections import Counter
from pathlib import Path

import strict_json
from check_questions import BY_LETTER, LETTER_VERDICT, SUPPORTING, TRUSTED, change_problems, on, reasons, released, unpunctuated, usable

root = Path(__file__).resolve().parents[1]
RECORD = {"id", "topic", "idea", "problem", "steps", "wrong_step", "why", "fixed_steps", "question", "sources"}
QUESTION = {"prompt", "options", "key", "explanation"}
SOURCE = {"url", "claim"}


def whole(value):
    return isinstance(value, int) and not isinstance(value, bool)


def plain(text):
    """To compare two texts: the same with other spaces, capitals or punctuation at the end is the same.

    A plus or minus with a space on one side only can be a sign, as in "5 −2", so it stays apart from "5 − 2"."""
    text = unpunctuated(re.sub(r"[.!?…]+\s*$", "", str(text).strip())).lower()
    return re.sub(r" ([+−-]) ", r"\1", re.sub(r" ?([=×÷·*/]) ?", r"\1", text))


def by_id(files):
    """Their new questions, as check_questions.py compares them. Only those have answers stored under the ID."""
    return {r["id"]: r["question"] for records in files.values() for r in records}


def problems(syllabus, ideas, bank, files):
    """`files` maps a topic ID, taken from the file name, to its list. `ideas` holds full IDs, and `bank` the questions' prompts."""
    categories = {c["id"] for c in syllabus["categories"]}
    broad = {t["id"] for t in syllabus["topics"] if t["parent"] in categories}
    out, ids = [], Counter()
    prompts = {plain(p): "the question bank" for p in bank}
    for name, records in files.items():
        if name not in broad:
            out.append(f"{name}: file name must be a broad topic")
        if not isinstance(records, list) or not records:
            out.append(f"{name}: needs a list with at least one worked mistake")
            continue
        for record in records:
            where = f"worked mistake {record.get('id')}"
            if set(record) != RECORD:
                out.append(f"{where}: missing or unknown fields {sorted(set(record) ^ RECORD)}")
                continue
            question = record["question"]
            if set(question) != QUESTION:
                out.append(f"{where}: missing or unknown question fields {sorted(set(question) ^ QUESTION)}")
                continue
            ids[record["id"]] += 1
            if record["topic"] != name:
                out.append(f"{where}: topic must match the file name")
            if not re.fullmatch(rf"wm\.{re.escape(name)}\.[0-9a-z]+(_[0-9a-z]+)*", str(record["id"])):
                out.append(f"{where}: ID must look like wm.{name}.short_name")
            if record["idea"] not in ideas or str(record["idea"]).split(".")[0] != name:
                out.append(f"{where}: {record['idea']} is not an idea of {name}")

            steps, fixed, options = record["steps"], record["fixed_steps"], question["options"]
            if not all(isinstance(part, list) for part in (steps, fixed, options)):
                out.append(f"{where}: steps, fixed_steps and options must be lists")
                continue
            if not 3 <= len(steps) <= 5:
                out.append(f"{where}: needs 3 to 5 steps")
            if not whole(record["wrong_step"]) or not 1 <= record["wrong_step"] <= len(steps):
                out.append(f"{where}: wrong_step must be one of the steps, counted from 1")
            elif plain(steps[record["wrong_step"] - 1]) in map(plain, fixed):
                out.append(f"{where}: the wrong step is still in fixed_steps")
            if not fixed:
                out.append(f"{where}: needs fixed_steps")
            if len(options) != 4 or not whole(question["key"]) or not 0 <= question["key"] <= 3:
                out.append(f"{where}: needs 4 options and a key from 0 to 3")
            elif len({unpunctuated(o) for o in options}) != 4:
                out.append(f"{where}: two options read the same")
            texts = [record["problem"], record["why"], question["prompt"], question["explanation"], *steps, *fixed, *options]
            if not all(map(usable, texts)):
                out.append(f"{where}: blank, untrimmed or oversized text, or a link in the text")
            elif any(map(BY_LETTER.search, texts)) or any(map(LETTER_VERDICT.search, texts)):
                out.append(f"{where}: name an option by its content, not its letter")

            sources = record["sources"]
            if not sources or any(set(s) != SOURCE or not usable(s["claim"]) for s in sources):
                out.append(f"{where}: needs sources, each with a url and the claim it supports")
            elif not all(on(s["url"], TRUSTED + SUPPORTING) for s in sources):
                out.append(f"{where}: each source needs an https page on an allowed site")
            elif not any(on(s["url"], TRUSTED) for s in sources):
                out.append(f"{where}: needs a source from {', '.join(TRUSTED)}")
            elif len({s["url"] for s in sources}) != len(sources):
                out.append(f"{where}: lists a page twice")
            for text in (record["problem"], question["prompt"]):
                text = plain(text)
                if text in prompts:
                    out.append(f"{where}: same prompt as {prompts[text]}")
                prompts[text] = record["id"]
    return out + [f"worked mistake ID {i} used {n} times" for i, n in ids.items() if n > 1]


def warnings(files):
    """For the writer to weigh. Call it only on files without problems."""
    records, out = [r for f in files.values() for r in f], []
    for record in records:
        options, key = record["question"]["options"], record["question"]["key"]
        others = [len(o) for i, o in enumerate(options) if i != key]
        if len(options[key]) > 1.5 * max(others):
            out.append(f"worked mistake {record['id']}: the right option is much longer than the others")
    if len(records) >= 6:
        for what, values in (("wrong step", [r["wrong_step"] for r in records]), ("key", [r["question"]["key"] for r in records])):
            value, count = Counter(values).most_common(1)[0]
            if count > len(records) / 2:
                out.append(f"over half have {what} {value}. Vary it")
    return out


def self_test(syllabus):
    categories = {c["id"] for c in syllabus["categories"]}
    topic, other = [t["id"] for t in syllabus["topics"] if t["parent"] in categories][:2]
    narrow = next(t["id"] for t in syllabus["topics"] if t["parent"] not in categories)
    ideas = {f"{topic}.order", f"{other}.order"}
    first = dict(id=f"wm.{topic}.sum", topic=topic, idea=f"{topic}.order", problem="What is 2 + 3 × 4?", wrong_step=2,
                 steps=["There is a plus and a times.", "2 + 3 = 5.", "5 × 4 = 20."], why="Multiply first.", fixed_steps=["3 × 4 = 12.", "2 + 12 = 14."],
                 question=dict(prompt="What is 1 + 5 × 2?", options=["12", "11", "10", "8"], key=1, explanation="1 + 10 = 11."),
                 sources=[dict(url="https://openstax.org/books/made-up/pages/1", claim="Multiply before adding.")])
    second = copy.deepcopy(first) | dict(id=f"wm.{topic}.more", problem="What is 4 + 2 × 2?")
    second["question"]["prompt"] = "What is 9 + 1 × 3?"
    good = {topic: [first, second]}
    assert problems(syllabus, ideas, [], {}) == [] and problems(syllabus, ideas, ["Another?"], good) == [] and warnings(good) == []

    def broken(expected, change, check=lambda f: problems(syllabus, ideas, ["In the bank?"], f)):
        files = copy.deepcopy(good)
        change(files, files[topic][0])
        found = check(files)
        assert any(expected in p for p in found), (expected, found)

    broken("must be a broad topic", lambda f, r: f.update({narrow: f.pop(topic)}))
    broken("at least one", lambda f, r: f.update({topic: []}))
    broken("unknown fields", lambda f, r: r.update(note="x"))
    broken("unknown fields", lambda f, r: r.pop("why"))
    broken("unknown question fields", lambda f, r: r["question"].update(hint="x"))
    broken("match the file name", lambda f, r: r.update(topic=other))
    broken("must look like", lambda f, r: r.update(id=f"wm.{topic}.Sum"))
    broken("must look like", lambda f, r: r.update(id=f"wm.{other}.sum"))
    broken("used 2 times", lambda f, r: r.update(id=f"wm.{topic}.more"))
    broken("not an idea", lambda f, r: r.update(idea=f"{topic}.gone"))
    broken("not an idea", lambda f, r: r.update(idea=f"{other}.order"))
    broken("must be lists", lambda f, r: r.update(steps="1. Add."))
    broken("3 to 5 steps", lambda f, r: r["steps"].pop())
    broken("3 to 5 steps", lambda f, r: r["steps"].extend(["6", "7", "8"]))
    for step in (0, 4, True, "2"):
        broken("counted from 1", lambda f, r: r.update(wrong_step=step))
    broken("still in fixed_steps", lambda f, r: r["fixed_steps"].append(r["steps"][1]))
    broken("still in fixed_steps", lambda f, r: r["fixed_steps"].append(" 2 +  3 = 5"))
    broken("still in fixed_steps", lambda f, r: r["fixed_steps"].append("2+3=5"))
    broken("needs fixed_steps", lambda f, r: r.update(fixed_steps=[]))
    broken("needs 4 options", lambda f, r: r["question"]["options"].pop())
    for key in (4, -1, "b", True):
        broken("key from 0 to 3", lambda f, r: r["question"].update(key=key))
    broken("read the same", lambda f, r: r["question"]["options"].__setitem__(0, "11."))
    broken("blank", lambda f, r: r.update(why=" "))
    broken("blank", lambda f, r: r["steps"].__setitem__(0, ""))
    broken("link in the text", lambda f, r: r["question"].update(explanation="See https://example.org."))
    broken("not its letter", lambda f, r: r["question"].update(explanation="The answer is B."))
    broken("needs sources", lambda f, r: r.update(sources=[]))
    broken("needs sources", lambda f, r: r["sources"][0].pop("claim"))
    broken("allowed site", lambda f, r: r["sources"][0].update(url="https://example.org/a"))
    broken("allowed site", lambda f, r: r["sources"][0].update(url="https://openstax.org/"))
    broken("needs a source from", lambda f, r: r["sources"][0].update(url="https://en.wikipedia.org/wiki/Addition"))
    broken("a page twice", lambda f, r: r["sources"].append(r["sources"][0]))
    broken("same prompt as the question bank", lambda f, r: r["question"].update(prompt="in the  bank?"))
    broken("same prompt as wm.", lambda f, r: r.update(problem="what is 9 + 1 × 3?"))
    broken("same prompt as the question bank", lambda f, r: r.update(problem="In the bank ?"))
    broken("same prompt as wm.", lambda f, r: r.update(problem="What is  9 + 1 × 3"))
    broken("same prompt as wm.", lambda f, r: r.update(problem=r["question"]["prompt"].replace("?", ".")))
    broken("same prompt as wm.", lambda f, r: r.update(problem="What is 9+1×3?"))
    for one, other_way in (("8 ÷ 2 − 1 = 3", "8÷2−1=3"), ("x = −2", "x=−2"), ("2 × −3", "2×−3"), ("6 / 2 - 1", "6/2-1"), ("5 − −2", "5−−2")):
        assert plain(one) == plain(other_way), (one, other_way)
    for one, another in (("x = −2", "x = 2"), ("5 −2", "5 − 2"), ("2 + 3", "2 − 3"), ("2 × 3", "2 ÷ 3"), ("2 + 3", "23"), ("1.5 + 2", "15 + 2"), ("1 + 0.5", "1 + 5"), ("x′ + 1", "x + 1"), ("2 3", "23")):
        assert plain(one) != plain(another), (one, another)
    assert plain("Is it −2.5?") != plain("Is it 2.5?") and plain("x′") != plain("x")
    broken("much longer", lambda f, r: r["question"]["options"].__setitem__(1, "11, because 5 × 2 comes first"), warnings)
    broken("over half have wrong step 2", lambda f, r: f[topic].extend([r] * 4), warnings)

    # The files of a release: another order, key, option or prompt under the same ID would change what a stored answer meant.
    old, first_id = by_id(good), first["id"]
    assert change_problems(old, old, {}) == [] and change_problems({}, old, {}) == []
    options = first["question"]["options"]
    for change in (dict(key=0), dict(options=options[::-1]), dict(options=options[::-1], key=2), dict(options=["13", *options[1:]]), dict(prompt="What is 1 + 5 × 3?")):
        new = copy.deepcopy(good)
        new[topic][0]["question"].update(change)
        assert "differ from the released" in change_problems(old, by_id(new), {})[0], change
        assert change_problems(old, by_id(new), {first_id: "The key was wrong."}) == []
    assert change_problems(old, by_id({topic: [dict(first, why="Times goes first."), second]}), {}) == []
    strict_json.self_test()
    print("Self-test passed: every broken file was caught")


if __name__ == "__main__":
    syllabus = strict_json.load(root / "curriculum/syllabus.json")
    if "--self-test" in sys.argv[1:]:
        self_test(syllabus)
        sys.exit()

    def load(folder):
        return {p.stem: strict_json.load(p) for p in sorted((root / "curriculum" / folder).glob("*.json"))}

    files = load("worked-mistakes")
    ideas = {f"{topic}.{idea['id']}" for f in load("ideas").values() for topic, found in f["topics"].items() for idea in found}
    found = problems(syllabus, ideas, [q["prompt"] for f in load("questions").values() for q in f["questions"]], files)
    if not found:
        found = change_problems(released("worked-mistakes", by_id), by_id(files), reasons(isWorked=True))
    if found:
        sys.exit("\n".join(found + [f"{len(found)} problems"]))
    for warning in warnings(files):
        print(f"Warning: {warning}")
    for topic, records in files.items():
        print(f"{topic}: {len(records)}")
    print(f"Worked mistake checks passed: {sum(map(len, files.values()))} in {len(files)} topics")
