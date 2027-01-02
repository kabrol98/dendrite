"""Check the starter question files, then report how many questions each topic has.

python3 fixtures/check_questions.py              check the real files
python3 fixtures/check_questions.py --self-test  prove each rule catches a broken file

StarterQuestions.swift applies most of these rules too. Repeated fields, hints that give the answer away, answer positions,
most ways to name an option by its letter and changes to released questions are only checked here.

Released questions are read from the v* tags. Changing one's prompt, options or key fails until curriculum/question_changes.json
gives the reason, as described in curriculum/questions.md.
"""
import copy
import io
import re
import subprocess
import sys
import tarfile
from collections import Counter
from pathlib import Path
from urllib.parse import urlparse

import strict_json

root = Path(__file__).resolve().parents[1]
TRUSTED = ("openstax.org", "ncbi.nlm.nih.gov", "aamc.org")
SUPPORTING = ("libretexts.org", "wikipedia.org")
TARGET = 5
FILE = {"schema_version", "content_status", "category", "sources", "questions"}
QUESTION = {"id", "topic", "subtopic", "prompt", "options", "key", "hint", "explanation", "sources"}
BY_LETTER = re.compile(r"\b([Oo]ption|[Cc]hoice|[Aa]nswer)s? \(?[A-D]\b|(?i:\b(all|none) of the above\b)"
                       r"|\b(?i:(answer|option|choice)s?( is| are|:)) ([\"“(]?[A-D]|\([a-d])(?=\s*($|[.,;:!?)\"”]|because\b|since\b))"
                       r"|\b(?i:(answer|option|choice)s? (must|should|has to|have to|can only|could only|would) be) ([\"“(]?[A-D]|\([a-d])(?=\s*($|[.,;:!?)\"”]|because\b|since\b))")
# "C is correct" and "A and B are both wrong", but only where a clause starts, so that "vitamin C is correct" is left alone.
LETTER = r"\(?[A-D]\)?"
CLAUSE = r"(?:^|[.;:!?]\s+|,\s+(?:(?:and|but|or|so)\s+)?|\b(?i:so|because|since|that|why|but|while|whereas|only|both|thus|therefore|hence|then|if|whether)\s+)"
VERDICT = r"\s+(?:(?:both|all|also|not|clearly|therefore|still|the)\s+)*(?:correct|incorrect|right|wrong|true|false|best)\b"
LETTER_VERDICT = re.compile(CLAUSE + rf"(?:{LETTER}\s+(?:is|was|must be|cannot be|can't be|can’t be)"
                            rf"|{LETTER}(?:,\s+{LETTER})*,?\s+(?:and|or|nor)\s+{LETTER}\s+(?:are|were|is|must be|cannot be))" + VERDICT)


def fold(text):
    return " ".join(str(text).split())


def unpunctuated(text):
    """Without sentence punctuation. Signs, decimal points and primes stay, because they change the answer."""
    return fold(re.sub(r'[.,;:?"“”](?!\w)', "", str(text)))


def usable(value):
    """Trimmed plain text without a link."""
    return (isinstance(value, str) and value == value.strip() and 0 < len(value) <= 4000
            and "://" not in value and "www." not in value.lower())


def on(url, sites):
    parts = urlparse(url if isinstance(url, str) else "")
    host = (parts.hostname or "").lower()
    return parts.scheme == "https" and any(host == s or host.endswith("." + s) for s in sites) and bool(parts.path.strip("/"))


def problems(syllabus, files):
    """`files` maps a category ID, taken from the file name, to that file's content."""
    out, ids, prompts = [], Counter(), {}
    categories = {c["id"] for c in syllabus["categories"]}
    broad = {t["id"]: t["category"] for t in syllabus["topics"] if t["parent"] in categories}
    for name, file in files.items():
        if set(file) != FILE:
            out.append(f"{name}: missing or unknown fields {sorted(set(file) ^ FILE)}")
            continue
        if name not in categories or file["category"] != name:
            out.append(f"{name}: file name and category must match a syllabus category")
        if file["schema_version"] != 1:
            out.append(f"{name}: unsupported schema_version")
        if file["content_status"] != "source-checked":
            out.append(f"{name}: only source-checked files can ship")

        sources = {}
        for source in file["sources"]:
            if source.get("id") in sources:
                out.append(f"{name}: source {source.get('id')} listed twice")
            if not usable(source.get("title")):
                out.append(f"{name}: source {source.get('id')} needs a title")
            if not on(source.get("url"), TRUSTED + SUPPORTING):
                out.append(f"{name}: source {source.get('id')} needs an https page on an allowed site")
            sources[source.get("id")] = source.get("url")
        used = {s for q in file["questions"] for s in q.get("sources", [])}
        out += [f"{name}: source {s} is never used" for s in sources if s not in used]

        keys = Counter()
        for question in file["questions"]:
            where = f"question {question.get('id')}"
            if set(question) != QUESTION:
                out.append(f"{where}: missing or unknown fields {sorted(set(question) ^ QUESTION)}")
                continue
            ids[question["id"]] += 1
            if not re.fullmatch(re.escape(name.lower()) + r"\.q\.[0-9a-z]+(_[0-9a-z]+)*", str(question["id"])):
                out.append(f"{where}: ID must look like {name.lower()}.q.short_name")
            if broad.get(question["topic"]) != name:
                out.append(f"{where}: {question['topic']} is not a broad topic of {name}")

            options, key = question["options"], question["key"]
            if sorted(options) != list("abcd") or key not in options:
                out.append(f"{where}: needs options a to d and a key among them")
                continue
            if len({unpunctuated(o) for o in options.values()}) != 4:
                out.append(f"{where}: two options read the same")
            texts = [question[f] for f in ("subtopic", "prompt", "hint", "explanation")] + list(options.values())
            if not all(map(usable, texts)):
                out.append(f"{where}: blank, untrimmed or oversized text, or a link in the text")
            elif any(map(BY_LETTER.search, texts)) or any(map(LETTER_VERDICT.search, texts)):
                out.append(f"{where}: name an option by its content, not its letter")
            answer = re.escape(fold(options[key]).lower())
            if re.search(r"(?<!\w)" + answer + r"(?!\w)", fold(question["hint"]).lower()):
                out.append(f"{where}: the hint gives the answer away")
            keys[key] += 1

            cited = question["sources"]
            if not cited or len(set(cited)) != len(cited) or not set(cited) <= set(sources):
                out.append(f"{where}: missing, repeated or undefined source")
            elif not any(on(sources[s], TRUSTED) for s in cited):
                out.append(f"{where}: needs a source from {', '.join(TRUSTED)}")
            prompt = fold(question["prompt"]).lower()
            if prompt in prompts:
                out.append(f"{where}: same prompt as {prompts[prompt]}")
            prompts[prompt] = question["id"]
        if keys.total() >= 12 and max(keys.values()) > keys.total() / 2:
            out.append(f"{name}: over half the answers are {keys.most_common(1)[0][0]}. Spread them out")
    return out + [f"question ID {i} used {n} times" for i, n in ids.items() if n > 1]


def warnings(files):
    """Allowed, because case can carry meaning, as in the genotypes Aa and aa."""
    return [f"question {q['id']}: two options differ only by case. Check that this is meant"
            for f in files.values() for q in f["questions"] if len({unpunctuated(o).lower() for o in q["options"].values()}) != 4]


def by_id(files):
    return {q["id"]: q for f in files.values() for q in f["questions"]}


def released(folder="questions", by_id=by_id):
    """Every question that ever shipped in a folder of curriculum/, as the latest release with it had it."""
    def git(*command):
        return subprocess.run(["git", *command], cwd=root, check=True, capture_output=True).stdout
    tags = git("tag", "--list", "v*", "--sort=v:refname").decode().split()
    if not tags:
        sys.exit("No v* tags, so released questions cannot be compared. Run: git fetch --tags")
    questions = {}
    for tag in tags:
        with tarfile.open(fileobj=io.BytesIO(git("archive", "--format=tar", tag, "curriculum"))) as archive:
            files = {m.name: archive.extractfile(m).read() for m in archive if re.fullmatch(rf"curriculum/{folder}/[^/]+\.json", m.name)}
        questions.update(by_id({name: strict_json.parse(text) for name, text in files.items()}))
    return questions


def reasons(isWorked=False):
    """Why a released question changed. Those of worked mistakes, whose IDs start with `wm.`, are for check_worked_mistakes.py."""
    return {i: r for i, r in strict_json.load(root / "curriculum/question_changes.json").items() if i.startswith("wm.") == isWorked}


def change_problems(old, new, reasons):
    """Stored answers hold only an option's letter, so a new prompt or new options can change what an old answer meant."""
    def meaning(question):
        return unpunctuated(question["prompt"]).lower(), question["options"], question["key"]
    changed = {i for i in old.keys() & new.keys() if meaning(old[i]) != meaning(new[i])}
    return ([f"question {i}: prompt, options or key differ from the released ones. Use a new ID, or give the reason in curriculum/question_changes.json"
             for i in sorted(changed - reasons.keys())]
            + [f"question_changes.json: {i} is not a changed question. Remove it" for i in sorted(reasons.keys() - changed)]
            + [f"question_changes.json: {i} needs a reason" for i, reason in reasons.items() if not usable(reason)])


def self_test(syllabus):
    categories = {c["id"] for c in syllabus["categories"]}
    topic = next(t["id"] for t in syllabus["topics"] if t["parent"] == "1D")
    narrow = next(t["id"] for t in syllabus["topics"] if t["category"] == "1D" and t["parent"] not in categories)
    question = dict(id="1d.q.sum", topic=topic, subtopic="Adding", prompt="What is 3 + 4?", key="c",
                    options=dict(a="5", b="6", c="7", d="8"), hint="Count up.", explanation="3 + 4 = 7.", sources=["s", "w"])
    second = dict(question, options=dict(question["options"]), id="1d.q.more", prompt="What is 4 + 4?", key="d", sources=["s"])
    good = dict(schema_version=1, content_status="source-checked", category="1D", questions=[question, second], sources=[
        dict(id="s", title="Made up", url="https://openstax.org/books/made-up/pages/1"),
        dict(id="w", title="Addition", url="https://en.wikipedia.org/wiki/Addition")])
    assert problems(syllabus, {}) == [] and problems(syllabus, {"1D": good}) == []

    def broken(expected, change):
        file = copy.deepcopy(good)
        change(file, file["questions"][0])
        found = problems(syllabus, {"1D": file})
        assert any(expected in p for p in found), (expected, found)

    broken("must match", lambda f, q: f.update(category="1A"))
    broken("schema_version", lambda f, q: f.update(schema_version=2))
    broken("only source-checked", lambda f, q: f.update(content_status="draft"))
    broken("unknown fields", lambda f, q: f.update(note="x"))
    broken("unknown fields", lambda f, q: q.pop("hint"))
    broken("listed twice", lambda f, q: f["sources"].append(f["sources"][0]))
    broken("never used", lambda f, q: q.update(sources=["s"]))
    broken("allowed site", lambda f, q: f["sources"][0].update(url="https://example.org/a"))
    broken("allowed site", lambda f, q: f["sources"][0].update(url="https://openstax.org/"))
    broken("needs a title", lambda f, q: f["sources"][0].update(title=" "))
    broken("used 2 times", lambda f, q: q.update(id="1d.q.more"))
    broken("must look like", lambda f, q: q.update(id="1d.sum"))
    broken("not a broad topic", lambda f, q: q.update(topic=narrow))
    broken("not a broad topic", lambda f, q: q.update(topic="enzymes"))
    broken("options a to d", lambda f, q: q["options"].pop("d"))
    broken("options a to d", lambda f, q: q.update(key="e"))
    broken("read the same", lambda f, q: q["options"].update(a="7"))
    broken("blank", lambda f, q: q.update(explanation=" "))
    broken("link in the text", lambda f, q: q.update(explanation="See https://example.org."))
    broken("not its letter", lambda f, q: q.update(explanation="Option A is too low."))
    broken("not its letter", lambda f, q: q["options"].update(d="None of the above"))
    broken("gives the answer away", lambda f, q: q.update(hint="It is 7."))
    broken("undefined source", lambda f, q: q.update(sources=["x"]))
    broken("needs a source from", lambda f, q: q.update(sources=["w"]))
    broken("same prompt", lambda f, q: q.update(prompt="what is  4 + 4?"))
    broken("over half", lambda f, q: f["questions"].extend(dict(q, id=f"1d.q.n{n}", prompt=f"{n}?") for n in range(12)))
    for text in ("The answer is C.", "the answer is (b) no, Answer: D", "Correct answer is A because it adds up.", "The answer is (c).",
                 "C is correct.", "The answer must be C.", "A and B are both wrong.", "Count up, so (C) is right.", "A, B, and D are incorrect."):
        broken("not its letter", lambda f, q: q.update(explanation=text))
    broken("read the same", lambda f, q: q["options"].update(a="7."))
    broken("allowed site", lambda f, q: f["sources"][0].update(url="https://openstax.org/?q=sums"))

    def accepted(change):
        file = copy.deepcopy(good)
        change(file["questions"][0])
        assert problems(syllabus, {"1D": file}) == [], problems(syllabus, {"1D": file})
        return warnings({"1D": file})

    assert accepted(lambda q: q.update(explanation="The answer is B cells, and the choice is A-form DNA.")) == []
    for text in ("B cells are correct here, and vitamin C is correct for collagen.", "The answer must be B cells.", "Hepatitis B is wrong.",
                 "Vitamins A and D are both correct.", "C is the symbol for carbon.", "Types A and B are both wrong for an O recipient."):
        assert accepted(lambda q: q.update(explanation=text)) == []
    assert accepted(lambda q: q["options"].update(a="+7", b="-7", d="0.7")) == []
    assert len(accepted(lambda q: q["options"].update(a="Bb", b="bb"))) == 1

    old = by_id({"1D": good})
    assert change_problems(old, old, {}) == [] and change_problems(old, {}, {}) == []
    for change in (dict(key="a"), dict(options=dict(question["options"], a="7", c="5"), key="a"), dict(options=dict(question["options"], a="five")), dict(prompt="What is 3 + 5?")):
        new = dict(old, **{"1d.q.sum": dict(question, **change)})
        assert "differ from the released" in change_problems(old, new, {})[0]
        assert change_problems(old, new, {"1d.q.sum": "The key was wrong."}) == []
        assert "needs a reason" in change_problems(old, new, {"1d.q.sum": " "})[0]
    assert change_problems(old, dict(old, **{"1d.q.sum": dict(question, prompt="what is  3 + 4", hint="Add.")}), {}) == []
    assert "Remove it" in change_problems(old, old, {"1d.q.sum": "Old news."})[0]
    strict_json.self_test()
    print("Self-test passed: every broken file was caught")


if __name__ == "__main__":
    syllabus = strict_json.load(root / "curriculum/syllabus.json")
    if "--self-test" in sys.argv[1:]:
        self_test(syllabus)
        sys.exit()
    files = {p.stem: strict_json.load(p) for p in sorted((root / "curriculum/questions").glob("*.json"))}
    found = problems(syllabus, files)
    if not found:
        found = change_problems(released(), by_id(files), reasons())
        print("\n".join(f"Warning: {w}" for w in warnings(files)), end="\n" if warnings(files) else "")
    if found:
        sys.exit("\n".join(found + [f"{len(found)} problems"]))
    counts = Counter(q["topic"] for f in files.values() for q in f["questions"])
    for topic, count in sorted(counts.items()):
        print(f"{topic}: {count}" + (f" (aim for {TARGET})" if count < TARGET else ""))
    print(f"Starter question checks passed: {counts.total()} questions, {len(counts)} topics")
