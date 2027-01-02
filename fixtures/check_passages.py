"""Check the science passages, then report their topics, exhibits and questions.

python3 fixtures/check_passages.py                      check curriculum/passages
python3 fixtures/check_passages.py bb.p.a.json ...      check only these files, still against the question bank
python3 fixtures/check_passages.py --self-test          prove each rule catches a broken file
python3 fixtures/check_passages.py --record-release X   after a release: freeze the questions of commit X

Keep it in fixtures/, because it uses the other checks. Problems fail. Warnings are for the writer to weigh.
Passages.swift applies the structural rules too. The format is in curriculum/passages.md.
"""
import copy
import hashlib
import io
import json
import math
import re
import subprocess
import sys
import tarfile
import tempfile
from collections import Counter
from pathlib import Path

import strict_json
from check_questions import BY_LETTER, LETTER_VERDICT, SUPPORTING, TRUSTED, by_id, fold, on, unpunctuated, usable

root = Path(__file__).resolve().parents[1]
FILE = {"schema_version", "content_status", "id", "section", "title", "data", "sources", "blocks", "questions"}
# Every question that ever shipped: its topic, its key, and a fingerprint of what its answers mean. The app reads the topic and key.
RELEASED = root / "curriculum/passages_released.json"
# 0.6.1 (18), the first release with passages. Every later one is listed in the file.
FIRST_RELEASE = "dcc8c96e6169b9a9df15d04f79a679083d7826e5"
QUESTION = {"id", "topic", "subtopic", "needs_passage", "prompt", "options", "key", "hint", "explanation", "sources"}
BLOCKS = {"text": {"kind", "text"}, "table": {"kind", "label", "caption", "columns", "rows"},
          "chart": {"kind", "label", "caption", "style", "x", "y", "series"}}
AXIS = {"label", "unit", "scale"}
MAX_WORDS = {"BB": 400, "CP": 400, "PS": 450}
MARKUP = re.compile(r"\*\*|`|\$[^$\n]*[\\^_][^$\n]*\$|\\[A-Za-z(\[]|[_^]\{|</?[a-z]+>|^\s*(#+|[-*•])\s|\w\^|->|<=|>=|\+/-", re.M)
COLOR = re.compile(r"\b(red|orange|yellow|green|blue|purple|pink|black|gr[ae]y)\s+(line|curve|bar|point|dot|series)s?\b", re.I)
EXHIBIT = re.compile(r"\b(Figure|Table)(s?) (\d+)((?:(?:,| and| or|, and|, or) \d+)*)")
OTHER_QUESTION = re.compile(r"\b(previous|preceding|last|next|earlier) question\b|\bquestion \d", re.I)
NUMBER = re.compile(r"([−-]?\d[\d,]*(?:\.\d+)?)(.*)", re.S)


def exhibits_named(text):
    found = set()
    for kind, plural, first, rest in EXHIBIT.findall(text):
        found |= {f"{kind} {n}" for n in [first] + (re.findall(r"\d+", rest) if plural else [])}
    return found


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def words(passage):
    return sum(len(b["text"].split()) for b in passage["blocks"] if b.get("kind") == "text")


def axis_problems(axis, name, category=False):
    if not isinstance(axis, dict) or set(axis) != ({"label"} if category else AXIS):
        return [f"{name} axis needs exactly {sorted({'label'} if category else AXIS)}"]
    out = [] if usable(axis["label"]) else [f"{name} axis needs a label"]
    if not category:
        # An empty unit is for a quantity without one, such as pH.
        if axis["unit"] != "" and not usable(axis["unit"]):
            out.append(f"{name} axis has a bad unit")
        if axis["scale"] not in ("linear", "log"):
            out.append(f"{name} axis scale must be linear or log")
    return out


def chart_problems(chart):
    style, series = chart["style"], chart["series"]
    if style not in ("line", "scatter", "bar"):
        return ["style must be line, scatter or bar"]
    bar = style == "bar"
    out = axis_problems(chart["x"], "x", category=bar) + axis_problems(chart["y"], "y")
    if out:
        return out
    if not isinstance(series, list) or not 1 <= len(series) <= 4:
        return ["needs 1 to 4 series"]
    if not all(isinstance(s, dict) and set(s) == {"name", "points"} and usable(s["name"]) and isinstance(s["points"], list) for s in series):
        return ["each series needs exactly a name and points"]
    if len({fold(s["name"]).lower() for s in series}) != len(series):
        out.append("two series share a name")
    across = "category" if bar else "x"
    for s in series:
        name, points = s["name"], s["points"]
        if not (1 if bar else 2) <= len(points) <= 12:
            out.append(f"{name}: needs {1 if bar else 2} to 12 points")
        if not all(isinstance(p, dict) and {across, "y"} <= set(p) <= {across, "y", "error"} for p in points):
            out.append(f"{name}: a point has {across}, y and an optional error, nothing else")
            continue
        if not all(number(v) for p in points for f, v in p.items() if f != "category") or any(p.get("error", 0) < 0 for p in points):
            out.append(f"{name}: a value is not a number, or an error is negative")
            continue
        if chart["style"] == "bar" and chart["y"]["scale"] == "log":
            out.append(f"{name}: bars start at zero, so they need a linear scale")
        if chart["y"]["scale"] == "log" and any(p["y"] - p.get("error", 0) <= 0 for p in points):
            out.append(f"{name}: a log scale needs values above 0, error bars included")
        if bar:
            if not all(usable(p["category"]) for p in points) or len({p["category"] for p in points}) != len(points):
                out.append(f"{name}: blank or repeated category")
        else:
            if chart["x"]["scale"] == "log" and any(p["x"] <= 0 for p in points):
                out.append(f"{name}: a log scale needs values above 0")
            if style == "line" and any(a["x"] >= b["x"] for a, b in zip(points, points[1:])):
                out.append(f"{name}: line points must go up in x")
    if bar and not out:
        if len({tuple(p["category"] for p in s["points"]) for s in series}) != 1:
            out.append("every series needs the same categories in the same order")
        elif len(series) * len(series[0]["points"]) < 2:
            out.append("one bar compares nothing")
    return out


def table_problems(table):
    columns, rows = table["columns"], table["rows"]
    if not isinstance(columns, list) or not 2 <= len(columns) <= 5 or not isinstance(rows, list) or not 1 <= len(rows) <= 7:
        return ["needs 2 to 5 columns and 1 to 7 rows"]
    if not all(isinstance(r, list) and len(r) == len(columns) for r in rows):
        return ["every row needs one cell for each column"]
    if not all(usable(c) for r in [columns] + rows for c in r):
        return ["a cell is blank, untrimmed or not text. Write “Not measured” for a gap"]
    return ["two columns share a name"] if len({fold(c).lower() for c in columns}) != len(columns) else []


def exhibit_texts(block):
    """Everything a student reads in a chart or table. Call it only on a sound one."""
    if block["kind"] == "table":
        return [block["caption"], *block["columns"], *(c for r in block["rows"] for c in r)]
    axes = [block["x"]["label"], block["y"]["label"], block["x"].get("unit") or "", block["y"]["unit"]]
    return [block["caption"], *axes, *(s["name"] for s in block["series"]), *(p["category"] for s in block["series"] for p in s["points"] if "category" in p)]


def block_problems(passage):
    out, labels, prose, shown = [], [], [], []
    if not isinstance(passage["blocks"], list):
        return ["blocks must be a list"], set()
    for block in passage["blocks"]:
        kind = block.get("kind") if isinstance(block, dict) else None
        if kind not in BLOCKS or set(block) != BLOCKS[kind]:
            out.append(f"a {kind} block has missing or unknown fields" if kind in BLOCKS else f"unknown kind of block {kind}")
        elif kind == "text":
            if not usable(block["text"]) or "\n" in block["text"]:
                out.append("a text block is one trimmed paragraph without links")
            else:
                prose.append(block["text"])
        else:
            labels.append(block["label"])
            found = chart_problems(block) if kind == "chart" else table_problems(block)
            if not usable(block["caption"]):
                found.append("needs a caption")
            out += [f"{block['label']}: {p}" for p in found]
            if not found:
                shown += exhibit_texts(block)
    if not prose:
        out.append("needs text")
    if len(labels) > 2:
        out.append("at most 2 exhibits")
    for kind, name in (("chart", "Figure"), ("table", "Table")):
        have = [b.get("label") for b in passage["blocks"] if isinstance(b, dict) and b.get("kind") == kind]
        if have != [f"{name} {n + 1}" for n in range(len(have))]:
            out.append(f"label each {kind} {name} 1, {name} 2 in order, not {have}")
    labels = {str(label) for label in labels}
    named = set().union(*map(exhibits_named, prose + shown))
    out += [f"the text never mentions {label}" for label in sorted(labels - set().union(*map(exhibits_named, prose)))]
    out += [f"the passage mentions {label}, which it does not have" for label in sorted(named - labels)]
    if any(map(MARKUP.search, prose + shown)):
        out.append("the passage has Markdown, LaTeX or typed stand-ins such as -> or ^. Use real symbols")
    if any(map(COLOR.search, prose + shown)):
        out.append("the passage describes a color, but the app chooses colors")
    return out, labels


def question_problems(question, passage_topics, sources, labels):
    """The rules of check_questions.py, and those that only a passage has."""
    out = []
    topic = passage_topics.get(question["topic"])
    if topic is None:
        out.append(f"{question['topic']} is not a broad topic of this section")
    if not isinstance(question["needs_passage"], bool):
        out.append("needs_passage must be true or false")
    options, key = question["options"], question["key"]
    if not isinstance(options, dict) or sorted(options) != list("abcd") or key not in options:
        return out + ["needs options a to d and a key among them"]
    if len({unpunctuated(o) for o in options.values()}) != 4:
        out.append("two options read the same")
    texts = [question[f] for f in ("subtopic", "prompt", "hint", "explanation")] + list(options.values())
    if not all(map(usable, texts)):
        out.append("blank, untrimmed or oversized text, or a link in the text")
    else:
        if any(map(BY_LETTER.search, texts)) or any(map(LETTER_VERDICT.search, texts)):
            out.append("name an option by its content, not its letter")
        if any(map(MARKUP.search, texts)):
            out.append("has Markdown, LaTeX or typed stand-ins such as -> or ^. Use real symbols")
        if any(map(COLOR.search, texts)):
            out.append("describes a color, but the app chooses colors")
        if any(map(OTHER_QUESTION.search, texts)):
            out.append("must not depend on another question")
        out += [f"mentions {label}, which the passage does not have" for label in sorted(set().union(*map(exhibits_named, texts)) - labels)]
        if re.search(r"(?<!\w)" + re.escape(fold(options[key]).lower()) + r"(?!\w)", fold(question["hint"]).lower()):
            out.append("the hint gives the answer away")
    cited = question["sources"]
    if not isinstance(cited, list) or not cited or len(set(cited)) != len(cited) or not set(cited) <= set(sources):
        out.append("missing, repeated or undefined source")
    elif not any(on(sources[s], TRUSTED) for s in cited):
        out.append(f"needs a source from {', '.join(TRUSTED)}")
    return out


def problems(syllabus, files, bank=()):
    """`files` maps a passage ID, taken from the file name, to that file's content. `bank` maps question IDs to questions."""
    bank = dict(bank)
    out, ids, standalone, keys = [], Counter(bank.keys()), {fold(q["prompt"]).lower(): i for i, q in bank.items()}, Counter()
    sections = {c["id"]: c["section"] for c in syllabus["categories"]}
    broad = {t["id"]: {sections[c] for c in [t["category"], *t.get("also_in", [])]} for t in syllabus["topics"] if t["parent"] in sections}
    for name, file in files.items():
        if not isinstance(file, dict) or set(file) != FILE:
            out.append(f"{name}: missing or unknown fields {sorted(set(file) ^ FILE)}")
            continue
        section = file["section"]
        if section not in MAX_WORDS:
            out.append(f"{name}: section must be BB, CP or PS")
            continue
        if file["id"] != name or not re.fullmatch(section.lower() + r"\.p\.[0-9a-z]+(_[0-9a-z]+)*", name):
            out.append(f"{name}: file name and ID must match and look like {section.lower()}.p.short_name")
        if file["schema_version"] != 1:
            out.append(f"{name}: unsupported schema_version")
        if file["content_status"] != "source-checked":
            out.append(f"{name}: only source-checked files can ship")
        if file["data"] != "invented":
            out.append(f"{name}: data must be invented")
        if not usable(file["title"]) or MARKUP.search(file["title"]):
            out.append(f"{name}: needs a plain title")

        found, labels = block_problems(file)
        out += [f"{name}: {p}" for p in found]
        if not found and not 200 <= words(file) <= 550:
            out.append(f"{name}: {words(file)} words of text is far from the 250 to {MAX_WORDS[section]} asked for")

        sources = {}
        for source in file["sources"]:
            if set(source) != {"id", "title", "url"}:
                out.append(f"{name}: a source needs exactly an id, a title and a url")
                continue
            if source["id"] in sources:
                out.append(f"{name}: source {source['id']} listed twice")
            if not usable(source["title"]):
                out.append(f"{name}: source {source['id']} needs a title")
            if not on(source["url"], TRUSTED + SUPPORTING):
                out.append(f"{name}: source {source['id']} needs an https page on an allowed site")
            sources[source["id"]] = source["url"]
        used = {s for q in file["questions"] for s in q.get("sources", [])}
        out += [f"{name}: source {s} is never used" for s in sources if s not in used]

        questions, prompts = file["questions"], set()
        if not 4 <= len(questions) <= 7:
            out.append(f"{name}: needs 4 to 7 questions")
        if 3 * sum(q.get("needs_passage") is False for q in questions) > len(questions):
            out.append(f"{name}: more than a third of the questions do not need the passage")
        topics = {t: s for t, s in broad.items() if section in s}
        for question in questions:
            where = f"question {question.get('id')}"
            if set(question) != QUESTION:
                out.append(f"{name}: {where}: missing or unknown fields {sorted(set(question) ^ QUESTION)}")
                continue
            ids[question["id"]] += 1
            if not re.fullmatch(re.escape(name) + r"\.q[1-9][0-9]*", str(question["id"])):
                out.append(f"{name}: {where}: ID must be {name}.q and a number")
            found = question_problems(question, topics, sources, labels)
            out += [f"{where}: {p}" for p in found]
            if found:
                continue
            keys[question["key"]] += 1
            prompt = fold(question["prompt"]).lower()
            # “What does Figure 1 show?” is a new question in each passage. One that needs no passage has to be new everywhere.
            if prompt in prompts or (not question["needs_passage"] and prompt in standalone):
                out.append(f"{where}: same prompt as {standalone.get(prompt, 'another question here')}")
            prompts.add(prompt)
            if not question["needs_passage"]:
                standalone[prompt] = question["id"]
    if keys.total() >= 12 and max(keys.values()) > keys.total() / 2:
        out.append(f"over half of all answers are {keys.most_common(1)[0][0]}. Spread them out")
    return out + [f"question ID {i} used {n} times" for i, n in ids.items() if n > 1]


def record(question):
    """Hints, explanations and needs_passage are left out, because they don't change what a stored answer means."""
    meaning = json.dumps([question["prompt"], question["options"], question["key"]], ensure_ascii=False, sort_keys=True)
    return dict(topic=question["topic"], key=question["key"], fingerprint=hashlib.sha256(meaning.encode()).hexdigest()[:16])


def release_problems(released, files):
    """Stored answers hold only an option's letter, so a question that shipped keeps its meaning or gets a new ID. Dropping one is fine."""
    return [f"question {i}: prompt, options or key differ from the released ones. Give the question the passage's next unused number"
            for i, q in by_id(files).items() if i in released and record(q)["fingerprint"] != released[i]["fingerprint"]]


def git(repo, *command):
    """What git prints, or None if it fails or isn't there."""
    try:
        return subprocess.run(["git", *command], cwd=repo, check=True, capture_output=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None


def shipped(commit, repo=root):
    """The records of a commit's passage questions, or None if this clone doesn't have it."""
    archive = git(repo, "archive", "--format=tar", commit, "curriculum/passages")
    if archive is None:
        return None
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        files = {m.name: strict_json.parse(tar.extractfile(m).read()) for m in tar if m.name.endswith(".json")}
    return {i: record(q) for i, q in by_id(files).items()}


def changed_since(released, questions):
    return [f"question {i}: it was released with another prompt, options or key. Nothing was recorded" for i, q in questions.items()
            if i in released and q["fingerprint"] != released[i]["fingerprint"]]


def manifest_problems(manifest, releases):
    """Compares the file with the commits it names. `releases` maps each to what `shipped` gives."""
    questions, commits = manifest["questions"], manifest["releases"]
    if commits[:1] != [FIRST_RELEASE] or len(set(commits)) != len(commits):
        return [f"passages_released.json: the releases must start with {FIRST_RELEASE}, each once"]
    first = {}
    for commit in commits:
        for i, q in (releases[commit] or {}).items():
            first.setdefault(i, q)
    isWhole = all(releases[c] is not None for c in commits)
    # An entry stays as the first release had it. If that one can't be read, a later one can have another topic.
    fields = ("topic", "key", "fingerprint") if isWhole else ("key", "fingerprint")
    out = [f"passages_released.json: question {i} was released, but its entry is missing or changed. Restore it"
           for i, q in first.items() if i not in questions or any(questions[i].get(f) != q[f] for f in fields)]
    return out + [f"passages_released.json: question {i} is in none of the releases" for i in questions if isWhole and i not in first]


def write_manifest(manifest, path=RELEASED):
    questions = manifest["questions"]
    lines = [f"  {json.dumps(i)}: {json.dumps(questions[i])}" for i in sorted(questions, key=lambda i: (i.rsplit(".q", 1)[0], int(i.rsplit(".q", 1)[1])))]
    path.write_text(f'{{"releases": {json.dumps(manifest["releases"])},\n "questions": {{\n' + ",\n".join(lines) + "\n}}\n")


def record_release(name, path=RELEASED, repo=root):
    """Adds the questions a commit shipped. It never reads the working tree, and never changes or drops an entry."""
    commit = (git(repo, "rev-parse", "--verify", "--end-of-options", f"{name}^{{commit}}") or b"").decode().strip()
    questions, manifest = shipped(commit, repo) if commit else None, strict_json.load(path)
    if not questions:
        return [f"No commit {name} with passages in this clone. Nothing was recorded"]
    found = changed_since(manifest["questions"], questions)
    if not found:
        releases = manifest["releases"] + [c for c in [commit] if c not in manifest["releases"]]
        write_manifest(dict(releases=releases, questions=questions | manifest["questions"]), path)
    return found


def out_of_order(options):
    """Number options that share a unit should go up."""
    parts = [NUMBER.fullmatch(options[o]) for o in "abcd"]
    if not all(parts) or len({p[2] for p in parts}) != 1:
        return False
    values = [float(p[1].replace("−", "-").replace(",", "")) for p in parts]
    return values != sorted(values)


def warnings(files):
    """Soft limits. Call it only on files without problems."""
    out, keys = [], Counter()
    for name, file in files.items():
        count, most = words(file), MAX_WORDS[file["section"]]
        if not 250 <= count <= most:
            out.append(f"{name}: {count} words of text, aim for 250 to {most}")
        if len(file["title"].split()) > 8:
            out.append(f"{name}: title is over 8 words")
        asked = [" ".join([q["prompt"], q["explanation"], q["hint"], *q["options"].values()]) for q in file["questions"]]
        for block in file["blocks"]:
            if block["kind"] == "text":
                continue
            if not any(block["label"] in exhibits_named(text) for text in asked):
                out.append(f"{name}: no question names {block['label']}. Check that one needs it")
            short = [c for r in [block["columns"]] + block["rows"] for c in r] if block["kind"] == "table" else [s["name"] for s in block["series"]]
            out += [f"{name}: {block['label']}: “{text}” is long for a cell or series name" for text in short if len(text) > 40]
        here = Counter(q["key"] for q in file["questions"])
        keys += here
        if max(here.values()) > len(file["questions"]) / 2:
            out.append(f"{name}: over half the answers are {here.most_common(1)[0][0]}")
        for q in file["questions"]:
            if out_of_order(q["options"]):
                out.append(f"question {q['id']}: number options should go up")
            if len({unpunctuated(o).lower() for o in q["options"].values()}) != 4:
                out.append(f"question {q['id']}: two options differ only by case. Check that this is meant")
            if not q["needs_passage"] and (exhibits_named(q["prompt"]) or re.search(r"\bpassage\b", q["prompt"], re.I)):
                out.append(f"question {q['id']}: marked as not needing the passage, but the prompt refers to it")
    if keys.total() >= 24 and max(keys.values()) > keys.total() * 0.4:
        out.append(f"{max(keys.values())} of {keys.total()} answers are {keys.most_common(1)[0][0]}")
    if files and 2 * sum(any(b["kind"] != "text" for b in f["blocks"]) for f in files.values()) < len(files):
        out.append("fewer than half of the passages have a chart or table")
    return out


def self_test(syllabus):
    sections = {c["id"]: c["section"] for c in syllabus["categories"]}
    broad = [t for t in syllabus["topics"] if t["parent"] in sections]
    topic = next(t["id"] for t in broad if t["category"] == "1D")
    other = next(t["id"] for t in broad if t["category"] == "6A" and not t.get("also_in"))
    narrow = next(t["id"] for t in syllabus["topics"] if t["category"] == "1D" and t["parent"] not in sections)
    shared = next(t["id"] for t in broad if sections[t["category"]] == "BB" and any(sections[c] == "CP" for c in t.get("also_in", [])))

    def question(n, key):
        return dict(id=f"bb.p.sums.q{n}", topic=topic, subtopic="Adding", needs_passage=n > 1, prompt=f"What is {n} + 4?", key=key,
                    options={o: str(n + 4 + i - "abcd".index(key)) for i, o in enumerate("abcd")}, hint="Count up.",
                    explanation=f"Table 1 and Figure 1 show that it is {n + 4}.", sources=["s", "w"])
    axis = dict(label="Dose", unit="µM", scale="linear")
    text = " ".join(["word"] * 300) + " as Table 1 and Figure 1 show."
    good = dict(schema_version=1, content_status="source-checked", id="bb.p.sums", section="BB", title="Made-up sums", data="invented", sources=[
        dict(id="s", title="Made up", url="https://openstax.org/books/made-up/pages/1"),
        dict(id="w", title="Addition", url="https://en.wikipedia.org/wiki/Addition")], blocks=[
        dict(kind="text", text=text),
        dict(kind="table", label="Table 1", caption="Sums", columns=["Group", "Rate (µM/s)"], rows=[["Control", "12"]]),
        dict(kind="chart", label="Figure 1", caption="Sums", style="line", x=axis, y=dict(axis, label="pH", unit=""),
             series=[dict(name="Control", points=[dict(x=0, y=0), dict(x=5, y=10, error=1)])])],
        questions=[question(n, key) for n, key in enumerate("abcd", 1)])

    def changed(change):
        file = copy.deepcopy(good)
        change(file, file["questions"][0], *file["blocks"])
        return file

    def check(file, bank=()):
        return problems(syllabus, {"bb.p.sums": file}, bank)

    def broken(expected, change, bank=()):
        found = check(changed(change), bank)
        assert any(expected in p for p in found), (expected, found)

    def accepted(change, warning=None):
        file = changed(change)
        assert check(file) == [], check(file)
        found = warnings({"bb.p.sums": file})
        assert any(warning in w for w in found) if warning else found == [], (warning, found)

    def bars(f, q, t, table, chart):
        chart.update(style="bar", x=dict(label="Group"), series=[
            dict(name=n, points=[dict(category="Control", y=12, error=1), dict(category="Treated", y=5)]) for n in ("Day 1", "Day 2")])

    def bars_with(change):
        def apply(f, q, t, table, chart):
            bars(f, q, t, table, chart)
            change(chart)
        return apply

    assert problems(syllabus, {}) == [] and warnings({}) == []
    accepted(lambda *_: None)
    accepted(bars)
    chemical = json.loads(json.dumps(good).replace("bb.p.", "cp.p.").replace('"BB"', '"CP"'))
    assert "not a broad topic" in " ".join(problems(syllabus, {"cp.p.sums": dict(chemical, questions=[dict(q, topic=narrow) for q in chemical["questions"]])}))
    assert problems(syllabus, {"cp.p.sums": dict(chemical, questions=[dict(q, topic=shared) for q in chemical["questions"]])}) == []
    accepted(lambda f, q, t, *_: t.update(text=text.replace("Table 1 and Figure 1 show", "it cost $5 to $9 (Table 1, Figure 1), p < 0.05")))
    accepted(lambda f, q, t, *_: t.update(text=text + " Option A paid more than option B."))

    broken("unknown fields", lambda f, *_: f.update(note="x"))
    broken("section must be", lambda f, *_: f.update(section="CARS"))
    broken("look like", lambda f, *_: f.update(section="CP"))
    broken("look like", lambda f, *_: f.update(id="bb.p.more"))
    broken("schema_version", lambda f, *_: f.update(schema_version=2))
    broken("only source-checked", lambda f, *_: f.update(content_status="draft"))
    broken("must be invented", lambda f, *_: f.update(data="real"))
    broken("plain title", lambda f, *_: f.update(title=" "))
    broken("far from", lambda f, q, t, *_: t.update(text="Short. Table 1 and Figure 1."))

    broken("unknown kind", lambda f, q, t, *_: t.update(kind="image"))
    broken("text block has missing", lambda f, q, t, *_: t.update(note="x"))
    broken("one trimmed paragraph", lambda f, q, t, *_: t.update(text=text + "\nMore."))
    broken("needs text", lambda f, *_: f["blocks"].pop(0))
    broken("never mentions Table 1", lambda f, q, t, *_: t.update(text=text.replace("Table 1 and ", "")))
    broken("mentions Figure 2", lambda f, q, t, *_: t.update(text=text + " See Figures 1 and 2."))
    broken("in order", lambda f, q, t, table, chart: table.update(label="Table 2"))
    broken("in order", lambda f, q, t, table, chart: chart.update(label="Chart"))
    broken("at most 2", lambda f, q, t, table, chart: f["blocks"].append(dict(table, label="Table 2")))
    broken("needs a caption", lambda f, q, t, table, chart: table.update(caption=""))
    for mark in ("**bold**", "$K_m$", "\\alpha", "10^3", "A -> B", "`x`", "x_{2}"):
        broken("real symbols", lambda f, q, t, *_: t.update(text=f"{text} {mark}"))
        broken("real symbols", lambda f, q, *_: q.update(explanation=mark))
    broken("describes a color", lambda f, q, t, *_: t.update(text=text + " The red line rises."))
    broken("describes a color", lambda f, q, *_: q.update(prompt="What does the blue curve show?"))

    broken("2 to 5 columns", lambda f, q, t, table, chart: table.update(columns=list("abcdef")))
    broken("1 to 7 rows", lambda f, q, t, table, chart: table.update(rows=[["a", "b"]] * 8))
    broken("one cell for each", lambda f, q, t, table, chart: table["rows"].append(["a"]))
    broken("cell is blank", lambda f, q, t, table, chart: table["rows"].append(["a", ""]))
    broken("cell is blank", lambda f, q, t, table, chart: table["rows"].append(["a", 3]))
    broken("columns share", lambda f, q, t, table, chart: table.update(columns=["A", "a"]))

    broken("style must be", lambda f, q, t, table, chart: chart.update(style="pie"))
    broken("x axis needs exactly", lambda f, q, t, table, chart: chart.update(x=dict(label="Dose")))
    broken("x axis needs exactly", lambda f, q, t, table, chart: chart.update(style="bar"))
    broken("needs a label", lambda f, q, t, table, chart: chart["y"].update(label=""))
    broken("bad unit", lambda f, q, t, table, chart: chart["y"].update(unit=" "))
    broken("linear or log", lambda f, q, t, table, chart: chart["y"].update(scale="ln"))
    broken("1 to 4 series", lambda f, q, t, table, chart: chart.update(series=chart["series"] * 5))
    broken("exactly a name", lambda f, q, t, table, chart: chart["series"][0].update(color="red"))
    broken("share a name", lambda f, q, t, table, chart: chart["series"].append(chart["series"][0]))
    broken("2 to 12 points", lambda f, q, t, table, chart: chart["series"][0].update(points=[dict(x=n, y=n) for n in range(13)]))
    broken("2 to 12 points", lambda f, q, t, table, chart: chart["series"][0]["points"].pop())
    broken("optional error", lambda f, q, t, table, chart: chart["series"][0]["points"][0].update(category="A"))
    for point in (dict(y="1"), dict(y=True), dict(error=-1)):
        broken("not a number", lambda f, q, t, table, chart: chart["series"][0]["points"][0].update(point))
    broken("above 0", lambda f, q, t, table, chart: chart["x"].update(scale="log"))
    broken("above 0", bars_with(lambda chart: (chart["y"].update(scale="log"), chart["series"][0]["points"][0].update(error=12))))
    broken("need a linear scale", bars_with(lambda chart: chart["y"].update(scale="log")))
    broken("go up in x", lambda f, q, t, table, chart: chart["series"][0]["points"].reverse())
    broken("repeated category", bars_with(lambda chart: chart["series"][0]["points"][1].update(category="Control")))
    broken("same categories", bars_with(lambda chart: chart["series"][0]["points"].reverse()))
    broken("compares nothing", bars_with(lambda chart: chart.update(series=[dict(name="Day 1", points=[dict(category="Control", y=1)])])))

    broken("4 to 7 questions", lambda f, *_: f["questions"].pop())
    broken("more than a third", lambda f, *_: f["questions"][1].update(needs_passage=False))
    broken("unknown fields", lambda f, q, *_: q.pop("needs_passage"))
    broken("true or false", lambda f, q, *_: q.update(needs_passage="no"))
    for bad in ("q0", "q05", "q+5", "x5", "q", "q5.q1", "q5\n"):
        broken("and a number", lambda f, q, *_: q.update(id=f"bb.p.sums.{bad}"))
    broken("and a number", lambda f, q, *_: q.update(id="bb.p.more.q1"))
    # A replacement takes the next unused number, in the place of the old question.
    accepted(lambda f, q, *_: q.update(id="bb.p.sums.q9"))
    broken("used 2 times", lambda f, q, *_: q.update(id="bb.p.sums.q2"))
    broken("used 2 times", lambda *_: None, {"bb.p.sums.q1": dict(prompt="x")})
    broken("not a broad topic", lambda f, q, *_: q.update(topic=narrow))
    broken("not a broad topic", lambda f, q, *_: q.update(topic=other))
    broken("options a to d", lambda f, q, *_: q["options"].pop("d"))
    broken("options a to d", lambda f, q, *_: q.update(key="e"))
    broken("read the same", lambda f, q, *_: q["options"].update(b="5."))
    broken("blank", lambda f, q, *_: q.update(explanation=" "))
    broken("link in the text", lambda f, q, *_: q.update(explanation="See https://example.org."))
    broken("not its letter", lambda f, q, *_: q.update(explanation="The answer is C."))
    broken("not its letter", lambda f, q, *_: q["options"].update(d="None of the above"))
    broken("another question", lambda f, q, *_: q.update(prompt="Given the previous question, what is 1 + 4?"))
    broken("mentions Table 2", lambda f, q, *_: q.update(prompt="What does Table 2 show?"))
    broken("gives the answer away", lambda f, q, *_: q.update(hint="It is 5."))
    broken("same prompt", lambda f, *_: f["questions"][2].update(prompt="what is  2 + 4?"))
    broken("same prompt as 1d.q.sum", lambda *_: None, {"1d.q.sum": dict(prompt="What is 1 + 4?")})
    broken("undefined source", lambda f, q, *_: q.update(sources=["x"]))
    broken("needs a source from", lambda f, q, *_: q.update(sources=["w"]))
    broken("never used", lambda f, *_: [q.update(sources=["s"]) for q in f["questions"]])
    broken("listed twice", lambda f, *_: f["sources"].append(f["sources"][0]))
    broken("allowed site", lambda f, *_: f["sources"][0].update(url="https://openstax.org/"))
    broken("needs a title", lambda f, *_: f["sources"][0].update(title=" "))

    def after_release(change):
        return release_problems({q["id"]: record(q) for q in good["questions"]}, {"bb.p.sums": changed(change)})
    for change in (dict(prompt="What is 5 + 4?"), dict(key="b"), dict(options=dict(a="5", b="6", c="7", d="9")), dict(options=dict(a="6", b="5", c="7", d="8"))):
        found = after_release(lambda f, q, *_: q.update(change))
        assert len(found) == 1 and "q1: prompt, options or key differ" in found[0], (change, found)
    # Dropped, and its ID given to another question.
    assert len(after_release(lambda f, *_: (f["questions"].pop(0), f["questions"][0].update(id="bb.p.sums.q1")))) == 1
    for change in (dict(needs_passage=True), dict(hint="Add."), dict(explanation="Sums."), dict(id="bb.p.sums.q5", prompt="What is 5 + 4?"),
                   dict(options=dict(reversed(good["questions"][0]["options"].items())))):
        assert after_release(lambda f, q, *_: q.update(change)) == [], change
    assert after_release(lambda f, *_: f["questions"].pop(0)) == []

    # The file of released questions against the commits it names.
    was, later = {q["id"]: record(q) for q in good["questions"]}, {"bb.p.sums.q5": record(question(5, "a"))}
    one, two = dict(releases=[FIRST_RELEASE], questions=was), dict(releases=[FIRST_RELEASE, "b"], questions=was | later)
    assert manifest_problems(one, {FIRST_RELEASE: was}) == [] and manifest_problems(two, {FIRST_RELEASE: was, "b": was | later}) == []
    gone = {i: q for i, q in was.items() if i != "bb.p.sums.q1"}
    other = was | {"bb.p.sums.q1": record(dict(question(1, "a"), prompt="What is 9 + 4?"))}
    for questions in (gone, other, was | {"bb.p.sums.q1": dict(was["bb.p.sums.q1"], topic=other["bb.p.sums.q1"]["topic"] + "x")}):
        assert "missing or changed" in manifest_problems(dict(one, questions=questions), {FIRST_RELEASE: was})[0]
    # What a shallow clone lacks can't be compared, but the rest still is.
    assert manifest_problems(two, {FIRST_RELEASE: None, "b": was | later}) == [] and manifest_problems(one, {FIRST_RELEASE: None}) == []
    assert "missing or changed" in manifest_problems(dict(two, questions=was), {FIRST_RELEASE: None, "b": was | later})[0]
    assert "in none of" in manifest_problems(dict(one, questions=was | later), {FIRST_RELEASE: was})[0]
    for releases in ([], ["b"], [FIRST_RELEASE, FIRST_RELEASE]):
        assert "must start with" in manifest_problems(dict(one, releases=releases), {})[0]

    # Recording, in a repository of its own.
    with tempfile.TemporaryDirectory() as folder:
        repo, path = Path(folder) / "repo", Path(folder) / "released.json"
        source = repo / "curriculum/passages/bb.p.sums.json"
        source.parent.mkdir(parents=True)

        def commit(file):
            source.write_text(json.dumps(file))
            done = [git(repo, *c) for c in (["init", "-q"], ["add", "."], ["-c", "user.name=Test", "-c", "user.email=test@example.org", "-c", "commit.gpgsign=false", "commit", "-qm", "Made up"])]
            assert None not in done
            return git(repo, "rev-parse", "HEAD").decode().strip()
        write_manifest(dict(releases=[], questions={}), path)
        start = commit(good)
        source.write_text("not read")
        assert record_release(start, path, repo) == [] and strict_json.load(path) == dict(releases=[start], questions=was)
        # q1 is replaced by q5. Its entry stays.
        new = commit(changed(lambda f, *_: f["questions"].__setitem__(0, question(5, "a"))))
        assert record_release("HEAD", path, repo) == [] and record_release(new, path, repo) == []
        both = dict(releases=[start, new], questions=was | later)
        assert strict_json.load(path) == both
        bad = commit(changed(lambda f, q, *_: q.update(prompt="What is 9 + 4?")))
        assert "another prompt" in record_release(bad, path, repo)[0] and strict_json.load(path) == both
        assert "No commit" in record_release("nowhere", path, repo)[0] and strict_json.load(path) == both
        assert git(folder, "clone", "-q", "--depth", "1", repo.as_uri(), "shallow") is not None
        assert shipped(start, Path(folder) / "shallow") is None and shipped(bad, Path(folder) / "shallow") == other

    # The same passage three times under new names, with every answer moved to b.
    many = {}
    for name in ("bb.p.one", "bb.p.two", "bb.p.three"):
        many[name] = file = copy.deepcopy(good)
        file["id"] = name
        for n, q in enumerate(file["questions"], 1):
            q.update(id=f"{name}.q{n}", key="b", needs_passage=True, hint="Think.")
    assert problems(syllabus, many) == ["over half of all answers are b. Spread them out"]

    accepted(lambda f, q, t, *_: t.update(text=" ".join(text.split()[-230:])), "230 words")
    accepted(lambda f, *_: f.update(title="One two three four five six seven eight nine"), "over 8 words")
    accepted(lambda f, *_: [q.update(explanation="Table 1 shows it.") for q in f["questions"]], "no question names Figure 1")
    accepted(lambda f, q, t, table, chart: table["rows"].append(["a" * 41, "b"]), "is long")
    accepted(lambda f, *_: [q.update(key="a", hint="Think.") for q in f["questions"]], "over half")
    accepted(lambda f, q, *_: q["options"].update(c="9", d="7"), "should go up")
    accepted(lambda f, q, *_: q["options"].update(b="Bb", c="bb"), "only by case")
    accepted(lambda f, q, *_: q.update(prompt="What does the passage show?"), "refers to it")
    accepted(lambda f, *_: (f.update(blocks=[dict(kind="text", text=" ".join(["word"] * 300))]), [q.update(explanation="Sums.") for q in f["questions"]]), "fewer than half")
    strict_json.self_test()
    print("Self-test passed: every broken file was caught")


if __name__ == "__main__":
    syllabus = strict_json.load(root / "curriculum/syllabus.json")
    if "--self-test" in sys.argv[1:]:
        self_test(syllabus)
        sys.exit()
    if "--record-release" in sys.argv[1:]:
        if len(sys.argv) != 3 or sys.argv[1] != "--record-release":
            sys.exit("Name the commit the release was built from: --record-release COMMIT")
        sys.exit("\n".join(record_release(sys.argv[2])) or 0)
    paths = [Path(p) for p in sys.argv[1:]] or sorted((root / "curriculum/passages").glob("*.json"))
    files = {p.stem: strict_json.load(p) for p in paths}
    bank = by_id({p.stem: strict_json.load(p) for p in sorted((root / "curriculum/questions").glob("*.json"))})
    found = problems(syllabus, files, bank)
    manifest = strict_json.load(RELEASED)
    releases = {commit: shipped(commit) for commit in manifest["releases"]}
    if not found:
        found = release_problems(manifest["questions"], files)
    found += manifest_problems(manifest, releases)
    if found:
        sys.exit("\n".join(found + [f"{len(found)} problems"]))
    for commit in [c for c, questions in releases.items() if questions is None]:
        print(f"NOT CHECKED: passages_released.json against release {commit}, which this clone doesn't have. Run: git fetch --unshallow")
    for warning in warnings(files):
        print(f"Warning: {warning}")
    questions = [q for f in files.values() for q in f["questions"]]
    for topic, count in sorted(Counter(q["topic"] for q in questions).items()):
        print(f"{topic}: {count}")
    kinds = Counter(b["kind"] for f in files.values() for b in f["blocks"])
    print(f"Passage checks passed: {len(files)} passages, {len(questions)} questions, {sum(not q['needs_passage'] for q in questions)} without need "
          f"of the passage, {kinds['chart']} charts, {kinds['table']} tables. Answers: {dict(sorted(Counter(q['key'] for q in questions).items()))}")
