"""Check the guided lessons in curriculum/lessons, one file for each broad topic.

python3 fixtures/check_lessons.py                check the real files, then report each lesson's time and status
python3 fixtures/check_lessons.py --closest      also show the bank question that each lesson question is most like
python3 fixtures/check_lessons.py --self-test    prove each rule catches a broken file

It also compares the lesson pictures in the app's asset catalog with curriculum/make_pictures.py, which draws them.

The fields and the writing rules are in curriculum/lessons_guide.md. GuidedLessons.swift applies the rules that the app
depends on. Lengths, time, answer positions and likeness to the question bank are only checked here.

The likeness check compares words. It can't tell that two differently worded questions ask the same thing. A person has to.
"""
import copy
import math
import re
import sys
import tempfile
from collections import Counter
from pathlib import Path

import strict_json
from check_questions import BY_LETTER, LETTER_VERDICT, SUPPORTING, TRUSTED, fold, on, unpunctuated, usable

root = Path(__file__).resolve().parents[1]
sys.path.append(str(root / "curriculum"))
import make_pictures  # noqa: E402

STATUSES = ("awaiting-blind-check", "source-checked")
LESSON = {"schema_version", "content_status", "id", "category", "topic", "title", "minutes", "goal", "mix_up", "sources", "claims",
          "steps", "summary", "transfer", "next_cards"}
STEP = {"kind", "title", "teach", "claims", "question"}
QUESTION = {"id", "prompt", "options", "key", "hint", "replies"}
PICTURE = {"name", "alt", "after_answer"}
KINDS = ("concept", "worked_example", "data")
# The two lessons built into the app already use these item IDs.
TAKEN = ("lesson.gene_expression", "lesson.operons")
# The most words in one piece of text.
LIMITS = dict(title=10, goal=30, mix_up=30, paragraph=65, teach=110, worked_example=110, scenario=60, prompt=50, option=20, hint=35,
              reply=60, point=30, convention=40, alt=65)
# An estimate for careful reading. Nobody has timed a lesson yet.
WORDS_PER_MINUTE = 200
SECONDS_PER_QUESTION = 25
# Above this, a question reads like a bank question with its details changed. Real lessons stay under about 0.5.
LIKENESS = 0.6
SHARED_RUN = 8
# A topic with fewer cards than this has to offer all of them.
FEWEST_CARDS = 3
COMMON = set("a an and are as at be been but by can do does for from had has have how if in into is it its more most no not of on one or "
             "so than that the their them then there these they this to two up was were what when which while who why will with would you your".split())


def words(text):
    return len(re.findall(r"\S*\w\S*", text))


def tokens(text):
    return re.findall(r"[^\W_]+", str(text).lower())


def stem(word):
    for end in ("ing", "ed", "es", "s"):
        if word.endswith(end) and len(word) - len(end) >= 4:
            return word[:-len(end)]
    return word


def shown(question):
    """What the student reads before answering."""
    table = question.get("table", {"columns": [], "rows": []})
    return [question.get("scenario", ""), *table["columns"], *(c for r in table["rows"] for c in r), question["prompt"], *question["options"].values()]


class Bank:
    """Compares questions by their wording. Rare words count for more. Numbers, single letters and units like m/s don't count,
    so changing them hides nothing."""

    def __init__(self, questions):
        self.texts = {i: " ".join([q["prompt"], *q["options"].values()]) for i, q in questions.items()}
        found = {i: self.content(t) for i, t in self.texts.items()}
        self.spread = Counter(w for c in found.values() for w in c)
        self.vectors = {i: self.vector(c) for i, c in found.items()}
        self.runs = {}
        for i, question in questions.items():
            for run in self.run(question):
                self.runs.setdefault(run, i)

    @staticmethod
    def content(text):
        return Counter(stem(w) for w in tokens(text) if w not in COMMON and len(w) > 1 and not w.isdigit())

    @staticmethod
    def run(question):
        """Each text on its own, because four standard names, such as the types of reinforcement, can be the options of two questions."""
        parts = [tokens(t) for t in (question.get("scenario", ""), question["prompt"], *question["options"].values())]
        return {" ".join(t[i:i + SHARED_RUN]) for t in parts for i in range(len(t) - SHARED_RUN + 1)}

    def vector(self, content):
        v = {w: (1 + math.log(n)) * (1 + math.log((1 + len(self.texts)) / (1 + self.spread[w]))) for w, n in content.items()}
        size = math.sqrt(sum(x * x for x in v.values())) or 1
        return {w: x / size for w, x in v.items()}

    def closest(self, question):
        """The best of two comparisons: with the scenario and table, and with the prompt and options alone."""
        best = (0.0, None)
        for text in (" ".join(shown(question)), " ".join([question["prompt"], *question["options"].values()])):
            mine = self.vector(self.content(text))
            for i, other in self.vectors.items():
                best = max(best, (sum(x * other.get(w, 0) for w, x in mine.items()), i), key=lambda b: b[0])
        return best

    def copied(self, question):
        return sorted({self.runs[r] for r in self.run(question) if r in self.runs})


def questions_in(lesson):
    return [part["question"] for part in lesson["steps"] + lesson["transfer"]]


def minutes(lesson):
    """Reading everything once with the right answer's reply, plus thinking time for each question."""
    read = [lesson["goal"], lesson["mix_up"], *lesson.get("conventions", []), *lesson["summary"]]
    for step in lesson["steps"]:
        read += [step["title"], *step["teach"], *step.get("worked_example", [])]
    for question in questions_in(lesson):
        read += shown(question) + [question["replies"][question["key"]]]
    return sum(map(words, read)) / WORDS_PER_MINUTE + len(questions_in(lesson)) * SECONDS_PER_QUESTION / 60


def question_problems(question, lesson_id):
    where = f"question {question.get('id')}"
    if not QUESTION <= set(question) <= QUESTION | {"scenario", "table"}:
        return [f"{where}: missing or unknown fields {sorted(set(question) ^ QUESTION)}"]
    out = []
    if not re.fullmatch(re.escape(lesson_id) + r"\.(?!claim$)[0-9a-z]+(_[0-9a-z]+)*", str(question["id"])):
        out.append(f"{where}: ID must look like {lesson_id}.short_name")
    options, replies, key = question["options"], question["replies"], question["key"]
    if sorted(options) != list("abcd") or key not in options:
        return out + [f"{where}: needs options a to d and a key among them"]
    if sorted(replies) != list("abcd"):
        return out + [f"{where}: needs a reply for every option"]
    table = question.get("table")
    if table is not None and not (set(table) == {"columns", "rows"} and len(table["columns"]) >= 2 and len(table["rows"]) >= 2
                                  and all(len(r) == len(table["columns"]) for r in table["rows"])):
        return out + [f"{where}: the table needs two columns, two rows and a cell in every place"]
    texts = [t for t in shown(question)[1:]] + [question["hint"], *replies.values()] + ([question["scenario"]] if "scenario" in question else [])
    if not all(map(usable, texts)):
        return out + [f"{where}: blank, untrimmed or oversized text, or a link in the text"]
    if any(map(BY_LETTER.search, texts)) or any(map(LETTER_VERDICT.search, texts)):
        out.append(f"{where}: name an option by its content, not its letter")
    if len({unpunctuated(o).lower() for o in options.values()}) != 4:
        out.append(f"{where}: two options read the same")
    if len({unpunctuated(r).lower() for r in replies.values()}) != 4:
        out.append(f"{where}: two replies read the same")
    for letter, reply in replies.items():
        start = "Yes. " if letter == key else "Not quite. "
        if not reply.startswith(start):
            out.append(f"{where}: reply {letter} must start with “{start.strip()}”")
    answer = re.compile(r"(?<![\w.,])" + re.escape(fold(options[key]).lower().rstrip(".")) + r"(?!\w|[.,]\d)")
    if answer.search(fold(question["hint"]).lower()):
        out.append(f"{where}: the hint gives the answer away")
    out += [f"{where}: reply {letter} gives the answer away, and the student can still try again"
            for letter, reply in replies.items() if letter != key and answer.search(fold(reply).lower())]
    sizes = [("scenario", question.get("scenario", "")), ("prompt", question["prompt"]), ("hint", question["hint"])]
    sizes += [("option", o) for o in options.values()] + [("reply", r) for r in replies.values()]
    return out + too_long(where, sizes)


def too_long(where, sizes):
    return [f"{where}: {name} has {words(text)} words. The limit is {LIMITS[name]}" for name, text in sizes if words(text) > LIMITS[name]]


def picture_problems(where, topic, picture, question):
    if not isinstance(picture, dict) or set(picture) != PICTURE or not isinstance(picture["after_answer"], bool):
        return [f"{where}: a picture needs a name, an alt text and after_answer, which is true or false"]
    out, alt = [], picture["alt"]
    if not re.fullmatch(re.escape(topic) + r"(_[0-9a-z]+)+", str(picture["name"])):
        out.append(f"{where}: the picture's name must look like {topic}_short_name")
    if not usable(alt):
        return out + [f"{where}: the picture's alt is blank, untrimmed, oversized or holds a link"]
    if BY_LETTER.search(alt) or LETTER_VERDICT.search(alt):
        out.append(f"{where}: the picture's alt names an option by its letter")
    if not picture["after_answer"] and fold(question["options"][question["key"]]).lower().rstrip(".") in fold(alt).lower():
        out.append(f"{where}: the picture's alt gives the answer away")
    return out + too_long(where, [("alt", alt)])


def lesson_problems(name, lesson, syllabus, cards):
    """`cards` maps each card's ID to its topic."""
    if not LESSON <= set(lesson) <= LESSON | {"conventions"}:
        return [f"{name}: missing or unknown fields {sorted(set(lesson) ^ LESSON)}"]
    out = []
    categories = {c["id"] for c in syllabus["categories"]}
    parents = {t["id"]: t["parent"] for t in syllabus["topics"]}
    topic, lesson_id = lesson["topic"], lesson["id"]
    if topic != name or parents.get(topic) not in categories or parents[topic] != lesson["category"]:
        out.append(f"{name}: the file name must be the topic, and the topic must be a broad topic of its category")
    if lesson_id != f"lesson.{topic}" or lesson_id in TAKEN:
        out.append(f"{name}: ID must be lesson.{topic}, and not one of {', '.join(TAKEN)}")
    if lesson["schema_version"] != 1:
        out.append(f"{name}: unsupported schema_version")
    if lesson["content_status"] not in STATUSES:
        out.append(f"{name}: content_status must be one of {', '.join(STATUSES)}")

    # Sources and claims
    sources = {s.get("id"): s.get("url") for s in lesson["sources"]}
    if len(sources) != len(lesson["sources"]):
        out.append(f"{name}: a source is listed twice")
    for source in lesson["sources"]:
        if set(source) != {"id", "title", "url"} or not usable(source["title"]) or not on(source["url"], TRUSTED + SUPPORTING):
            out.append(f"{name}: source {source.get('id')} needs an ID, a title and an https page on an allowed site")
    claims = Counter(c.get("id") for c in lesson["claims"])
    out += [f"{name}: claim {c} is listed {n} times" for c, n in claims.items() if n > 1]
    for claim in lesson["claims"]:
        where = f"claim {claim.get('id')}"
        if set(claim) != {"id", "text", "sources"} or not usable(claim["text"]):
            out.append(f"{where}: needs an ID, a text and sources")
            continue
        if not re.fullmatch(re.escape(lesson_id) + r"\.claim\.[0-9a-z]+(_[0-9a-z]+)*", str(claim["id"])):
            out.append(f"{where}: ID must look like {lesson_id}.claim.short_name")
        cited = claim["sources"]
        if not cited or len(set(cited)) != len(cited) or not set(cited) <= set(sources):
            out.append(f"{where}: missing, repeated or undefined source")
        elif not any(on(sources[s], TRUSTED) for s in cited) and not all(any(on(sources[s], (site,)) for s in cited) for site in SUPPORTING):
            out.append(f"{where}: needs a source from {', '.join(TRUSTED)}, or one from each of {' and '.join(SUPPORTING)}")
    used = {s for c in lesson["claims"] for s in c.get("sources", [])}
    out += [f"{name}: source {s} is never used" for s in sources if s not in used]

    # Steps and transfer questions
    steps, transfer = lesson["steps"], lesson["transfer"]
    if not 4 <= len(steps) <= 7:
        out.append(f"{name}: needs 4 to 7 steps")
    if not 2 <= len(transfer) <= 3:
        out.append(f"{name}: needs 2 or 3 transfer questions")
    broken = False
    for number, part in enumerate(steps + transfer, 1):
        where = f"{name} step {number}" if number <= len(steps) else f"{name} transfer {number - len(steps)}"
        allowed = (STEP, STEP | {"worked_example", "picture"}) if number <= len(steps) else ({"claims", "question"},) * 2
        if not allowed[0] <= set(part) <= allowed[1]:
            out.append(f"{where}: missing or unknown fields {sorted(set(part) ^ allowed[0])}")
            broken = True
            continue
        if not part["claims"] or len(set(part["claims"])) != len(part["claims"]) or not set(part["claims"]) <= set(claims):
            out.append(f"{where}: missing, repeated or undefined claim")
        found = question_problems(part["question"], lesson_id)
        broken = broken or any("fields" in p or "needs" in p for p in found)
        out += found
    if broken:
        return out
    cited = {c for part in steps + transfer for c in part["claims"]}
    out += [f"{name}: claim {c} is never used" for c in claims if c not in cited]
    for number, step in enumerate(steps, 1):
        where = f"{name} step {number}"
        example = step.get("worked_example", [])
        texts = [step["title"], *step["teach"], *example]
        if step["kind"] not in KINDS:
            out.append(f"{where}: kind must be one of {', '.join(KINDS)}")
        if not step["teach"] or not all(map(usable, texts)):
            out.append(f"{where}: blank, untrimmed or oversized text, or a link in the text")
            continue
        if (step["kind"] == "worked_example") != bool(example):
            out.append(f"{where}: a worked_example step has a worked_example, and no other step does")
        if step["kind"] == "data" and not {"scenario", "table"} & set(step["question"]):
            out.append(f"{where}: a data step needs a scenario or a table to read")
        out += too_long(where, [("title", step["title"]), ("teach", " ".join(step["teach"])), ("worked_example", " ".join(example))] + [("paragraph", p) for p in step["teach"]])
        if "picture" in step:
            out += picture_problems(where, topic, step["picture"], step["question"])
    for kind in ("worked_example", "data"):
        if not any(s["kind"] == kind for s in steps):
            out.append(f"{name}: needs at least one {kind} step")

    # The lesson's own text
    texts = [("title", lesson["title"]), ("goal", lesson["goal"]), ("mix_up", lesson["mix_up"])]
    texts += [("point", p) for p in lesson["summary"]] + [("convention", c) for c in lesson.get("conventions", [])]
    if not all(usable(t) for _, t in texts):
        out.append(f"{name}: blank, untrimmed or oversized text, or a link in the text")
    else:
        out += too_long(name, texts)
    if not 3 <= len(lesson["summary"]) <= 6:
        out.append(f"{name}: the summary needs 3 to 6 points")

    # Cards to do next
    next_cards = lesson["next_cards"]
    available = sum(t == topic or parents.get(t) == topic for t in cards.values())
    if not min(FEWEST_CARDS, available) <= len(next_cards) <= 8 or len(set(next_cards)) != len(next_cards):
        out.append(f"{name}: needs 3 to 8 different next_cards" if available >= FEWEST_CARDS
                   else f"{name}: the topic has only {available} cards, so next_cards needs all of them, once each")
    for card in next_cards:
        if card not in cards:
            out.append(f"{name}: card {card} does not exist")
        elif cards[card] != topic and parents.get(cards[card]) != topic:
            out.append(f"{name}: card {card} belongs to {cards[card]}, not to this topic")

    # Patterns that give answers away
    asked = questions_in(lesson)
    keys = Counter(q["key"] for q in asked)
    if max(keys.values()) > 3 or len(keys) < 3:
        out.append(f"{name}: the right answer is {keys.most_common(1)[0][0]} too often. Use at least three letters, and none more than 3 times")
    if any(len({q["key"] for q in asked[i:i + 3]}) == 1 for i in range(len(asked) - 2)):
        out.append(f"{name}: three questions in a row have the same letter as the answer")
    longest = [q["id"] for q in asked if all(len(q["options"][q["key"]]) > len(o) for l, o in q["options"].items() if l != q["key"])]
    if len(longest) * 2 > len(asked):
        out.append(f"{name}: the right answer is the longest in {len(longest)} of {len(asked)} questions. Keep it to half or fewer")

    time = minutes(lesson)
    if not 5 <= round(time) <= 10:
        out.append(f"{name}: takes about {time:.1f} minutes. Keep it between 5 and 10")
    elif lesson["minutes"] != round(time):
        out.append(f"{name}: says {lesson['minutes']} minutes, but takes about {time:.1f}")
    return out


def problems(syllabus, cards, bank, lessons, pictures=()):
    """`lessons` maps a file name without its ending to that file's content. `pictures` names every picture in the app."""
    out, ids = [], Counter()
    named = [s["picture"].get("name") for f in lessons.values() for s in f.get("steps", []) if isinstance(s.get("picture"), dict)]
    out += [f"picture {n}: a lesson names it, but nobody has drawn it" for n in named if n not in pictures]
    out += [f"picture {n}: no lesson uses it" for n in pictures if n not in named]
    for name, lesson in lessons.items():
        found = lesson_problems(name, lesson, syllabus, cards)
        out += found
        if any("fields" in p or "needs options" in p or "needs a reply" in p or "the table" in p for p in found):
            continue
        for question in questions_in(lesson):
            ids[question["id"]] += 1
            score, other = bank.closest(question)
            if score > LIKENESS:
                out.append(f"question {question['id']}: too much like {other} in the question bank ({score:.2f})")
            out += [f"question {question['id']}: shares {SHARED_RUN} words in a row with {i} in the question bank" for i in bank.copied(question)]
    return out + [f"question ID {i} used {n} times" for i, n in ids.items() if n > 1]


def read(folder):
    return {p.stem: strict_json.load(p) for p in sorted((root / folder).glob("*.json"))}


def self_test(syllabus):
    categories = {c["id"] for c in syllabus["categories"]}
    topic = next(t["id"] for t in syllabus["topics"] if t["parent"] == "1D")
    narrow = next(t["id"] for t in syllabus["topics"] if t["category"] == "1D" and t["parent"] not in categories)
    other = next(t["id"] for t in syllabus["topics"] if t["parent"] == "1A")
    cards = {"1d.one": topic, "1d.two": topic, "1d.three": topic, "1a.far": other}
    parent_of = {t["id"]: t["parent"] for t in syllabus["topics"]}.get
    lid = f"lesson.{topic}"
    filler = ("zorb fizz quilt marsh bell crane dusk ember flint grove harp inlet jolt knoll lark mist " * 4).strip()

    def question(number, key):
        options = {l: f"{w} {number} boxes" for l, w in zip("abcd", ("Red", "Blue", "Green", "White"))}
        return dict(id=f"{lid}.q{number}", prompt=f"A made-up crate number {number} holds which boxes?", options=options, key=key,
                    hint="Look at the label.", replies={l: "Yes. The label says so." if l == key else f"Not quite. The {l} shelf is empty." for l in "abcd"})

    def step(number, key, kind="concept", **more):
        return dict(kind=kind, title="Crates", teach=[filler], claims=[f"{lid}.claim.crates"], question=question(number, key), **more)

    data = step(3, "c", "data")
    data["question"]["scenario"] = "A shelf was counted twice."
    data["question"]["table"] = dict(columns=["Shelf", "Count"], rows=[["Top", "3"], ["Low", "4"]])
    good = dict(schema_version=1, content_status="source-checked", id=lid, category="1D", topic=topic, title="Crates", minutes=5,
                goal="Read a crate label.", mix_up="Thinking that every crate is red.",
                sources=[dict(id="s", title="Made up", url="https://openstax.org/books/made-up/pages/1"),
                         dict(id="w", title="Crate", url="https://en.wikipedia.org/wiki/Crate"),
                         dict(id="l", title="Crates", url="https://bio.libretexts.org/Crates")],
                claims=[dict(id=f"{lid}.claim.crates", text="Crates have labels.", sources=["s"]),
                        dict(id=f"{lid}.claim.shelves", text="Shelves hold crates.", sources=["w", "l"])],
                steps=[step(1, "a"), step(2, "b", "worked_example", worked_example=["Read the label.", "Then open it."]), data, step(4, "d")],
                summary=["Read labels.", "Count twice.", "Open slowly."],
                transfer=[dict(claims=[f"{lid}.claim.shelves"], question=question(5, "a")), dict(claims=[f"{lid}.claim.crates"], question=question(6, "b"))],
                next_cards=["1d.one", "1d.two", "1d.three"])
    bank = Bank({"1d.q.crane": dict(prompt="A dock crane lifts 40 kg of copper by 3 m in 6 s. What is its average power output?",
                                    options=dict(a="20 W", b="200 W", c="720 W", d="7,200 W")),
                 "1d.q.moth": dict(prompt="Why does a moth circle a porch lamp at night?", options=dict(a="Heat", b="Glare", c="Hunger", d="Fear"))})
    good["minutes"] = round(minutes(good))

    def found(change=lambda f: None):
        file = copy.deepcopy(good)
        change(file)
        return problems(syllabus, cards, bank, {topic: file})

    assert problems(syllabus, cards, bank, {}) == [] and found() == [], found()
    assert found(lambda f: f.update(content_status="awaiting-blind-check", conventions=["Crates are made up."])) == []

    def broken(expected, change):
        out = found(change)
        assert any(expected in p for p in out), (expected, out)

    first = lambda f: f["steps"][0]["question"]

    # Pictures
    def drawn(change=lambda picture: None, pictures=(f"{topic}_crate",)):
        file = copy.deepcopy(good)
        file["steps"][0]["picture"] = dict(name=f"{topic}_crate", alt="A crate with a label.", after_answer=False)
        change(file["steps"][0]["picture"])
        return problems(syllabus, cards, bank, {topic: file}, pictures)

    assert drawn() == [], drawn()
    assert drawn(lambda p: p.update(alt="It holds red 1 boxes.", after_answer=True)) == []
    for expected, change in (("needs a name, an alt", lambda p: p.pop("alt")), ("needs a name, an alt", lambda p: p.update(note="x")),
                             ("needs a name, an alt", lambda p: p.update(after_answer="false")), ("name must look like", lambda p: p.update(name="crate")),
                             ("nobody has drawn it", lambda p: p.update(name=f"{topic}_shelf")), ("no lesson uses it", lambda p: p.update(name=f"{topic}_shelf")),
                             ("alt is blank", lambda p: p.update(alt=" ")), ("by its letter", lambda p: p.update(alt="A crate. The answer is A.")),
                             ("alt gives the answer away", lambda p: p.update(alt="It holds red 1 boxes.")), ("alt has", lambda p: p.update(alt=filler + " and more"))):
        out = drawn(change)
        assert any(expected in p for p in out), (expected, out)
    broken("unknown fields", lambda f: f["steps"][0].update(diagram_wanted="A crate."))
    broken("unknown fields", lambda f: f["transfer"][0].update(picture={}))
    with tempfile.TemporaryDirectory() as folder:
        folder, files = Path(folder), make_pictures.made()
        for path, text in files.items():
            (folder / path).parent.mkdir(exist_ok=True)
            (folder / path).write_text(text, encoding="utf-8")
        assert make_pictures.differences(folder) == []
        changed, missing = [path for path in files if path.endswith(".svg")][:2]
        (folder / changed).write_text("<svg/>", encoding="utf-8")
        (folder / missing).unlink()
        (folder / "left_over.svg").write_text("<svg/>", encoding="utf-8")
        assert make_pictures.differences(folder) == sorted([changed, missing, "left_over.svg"])

    broken("unknown fields", lambda f: f.update(note="x"))
    broken("unknown fields", lambda f: f.pop("summary"))
    broken("unknown fields", lambda f: f["steps"][0].update(note="x"))
    broken("unknown fields", lambda f: f["transfer"][0].update(title="x"))
    broken("unknown fields", lambda f: first(f).pop("hint"))
    broken("the file name must be the topic", lambda f: f.update(topic=other))
    broken("the file name must be the topic", lambda f: f.update(category="1A"))
    for wrong in (narrow, "no_such_topic"):
        file = dict(copy.deepcopy(good), topic=wrong)
        assert any("must be a broad topic" in p for p in problems(syllabus, cards, bank, {wrong: file})), wrong
    broken("ID must be", lambda f: f.update(id="lesson.operons"))
    broken("schema_version", lambda f: f.update(schema_version=2))
    broken("content_status", lambda f: f.update(content_status="draft"))
    broken("listed twice", lambda f: f["sources"].append(f["sources"][0]))
    broken("allowed site", lambda f: f["sources"][0].update(url="https://example.org/a"))
    broken("allowed site", lambda f: f["sources"][0].update(title=" "))
    broken("is listed 2 times", lambda f: f["claims"].append(f["claims"][0]))
    broken("needs an ID, a text", lambda f: f["claims"][0].update(text=" "))
    broken(".claim.short_name", lambda f: f["claims"][0].update(id=f"{lid}.crates"))
    broken("undefined source", lambda f: f["claims"][0].update(sources=["x"]))
    broken("undefined source", lambda f: f["claims"][0].update(sources=[]))
    broken("or one from each", lambda f: f["claims"][0].update(sources=["w"]))
    broken("source s is never used", lambda f: f["claims"][0].update(sources=["w", "l"]))
    broken("4 to 7 steps", lambda f: f["steps"].pop())
    broken("4 to 7 steps", lambda f: f["steps"].extend(f["steps"][:1] * 4))
    broken("2 or 3 transfer", lambda f: f["transfer"].pop())
    broken("undefined claim", lambda f: f["steps"][0].update(claims=[]))
    broken("undefined claim", lambda f: f["steps"][0].update(claims=[f"{lid}.claim.other"]))
    broken("claim.shelves is never used", lambda f: f["transfer"][0].update(claims=[f"{lid}.claim.crates"]))
    broken("kind must be", lambda f: f["steps"][0].update(kind="story"))
    broken("blank", lambda f: f["steps"][0].update(teach=[]))
    broken("blank", lambda f: f["steps"][0].update(teach=["See https://example.org."]))
    broken("no other step does", lambda f: f["steps"][1].pop("worked_example"))
    broken("no other step does", lambda f: f["steps"][0].update(worked_example=["Look."]))
    broken("scenario or a table", lambda f: [f["steps"][2]["question"].pop(k) for k in ("scenario", "table")])
    broken("at least one worked_example", lambda f: (f["steps"][1].update(kind="concept"), f["steps"][1].pop("worked_example")))
    broken("at least one data", lambda f: f["steps"][2].update(kind="concept"))
    broken("teach has", lambda f: f["steps"][0].update(teach=[filler, filler]))
    broken("paragraph has", lambda f: f["steps"][0].update(teach=[filler + " and more"]))
    broken("must look like", lambda f: first(f).update(id="lesson.other.q1"))
    broken("must look like", lambda f: first(f).update(id=f"{lid}.claim"))
    broken("used 2 times", lambda f: first(f).update(id=f"{lid}.q2"))
    broken("options a to d", lambda f: first(f)["options"].pop("d"))
    broken("options a to d", lambda f: first(f).update(key="e"))
    broken("reply for every option", lambda f: first(f)["replies"].pop("d"))
    broken("two options read the same", lambda f: first(f)["options"].update(b="red 1 boxes."))
    broken("two replies read the same", lambda f: first(f)["replies"].update(c=first(f)["replies"]["b"]))
    broken("must start with “Yes.”", lambda f: first(f)["replies"].update(a="Not quite. It is red."))
    broken("must start with “Not quite.”", lambda f: first(f)["replies"].update(b="Yes. It is blue."))
    broken("hint gives the answer away", lambda f: first(f).update(hint="Think of red 1 boxes."))
    broken("reply b gives the answer away", lambda f: first(f)["replies"].update(b="Not quite. It holds red 1 boxes."))
    broken("not its letter", lambda f: first(f)["replies"].update(b="Not quite. The answer is A."))
    broken("link in the text", lambda f: first(f).update(prompt="See www.example.org?"))
    broken("prompt has", lambda f: first(f).update(prompt=filler))
    broken("scenario has", lambda f: first(f).update(scenario=filler))
    broken("option has", lambda f: first(f)["options"].update(b=filler))
    broken("reply has", lambda f: first(f)["replies"].update(b="Not quite. " + filler))
    broken("hint has", lambda f: first(f).update(hint=filler))
    broken("the table needs", lambda f: f["steps"][2]["question"]["table"]["rows"].append(["Top"]))
    broken("point has", lambda f: f["summary"].append(filler))
    broken("goal has", lambda f: f.update(goal=filler))
    broken("3 to 6 points", lambda f: f["summary"].pop())
    broken("different next_cards", lambda f: f["next_cards"].pop())
    broken("different next_cards", lambda f: f["next_cards"].append("1d.one"))
    few = {"1d.one": topic, "1d.two": narrow if parent_of(narrow) == topic else topic, "1a.far": other}
    def with_few(next_cards):
        return problems(syllabus, few, bank, {topic: dict(copy.deepcopy(good), next_cards=next_cards)})
    assert with_few(["1d.one", "1d.two"]) == [] and problems(syllabus, {}, bank, {topic: dict(copy.deepcopy(good), next_cards=[])}) == []
    for wrong in ([], ["1d.one"], ["1d.one", "1d.one"]):
        assert any("has only 2 cards" in p for p in with_few(wrong)), wrong
    assert any("belongs to" in p for p in with_few(["1d.one", "1a.far"]))
    broken("does not exist", lambda f: f["next_cards"].append("1d.none"))
    broken("belongs to", lambda f: f["next_cards"].append("1a.far"))

    def rekey(file, letters):
        for question, letter in zip(questions_in(file), letters):
            question["key"] = letter
            question["replies"] = {l: "Yes. The label says so." if l == letter else f"Not quite. The {l} shelf is empty." for l in "abcd"}

    broken("too often", lambda f: rekey(f, "aabbab"))
    broken("too often", lambda f: rekey(f, "aabaca"))
    broken("three questions in a row", lambda f: rekey(f, "aaabcd"))
    broken("is the longest in 4 of 6", lambda f: [q["options"].update({q["key"]: q["options"][q["key"]] + " in a row"}) for q in questions_in(f)[:4]])
    broken("minutes, but takes", lambda f: f.update(minutes=f["minutes"] + 1))
    broken("between 5 and 10", lambda f: [s.update(teach=["Read."]) for s in f["steps"]])

    # A bank question with new numbers, a new object and a new order is still the same question.
    broken("too much like 1d.q.crane", lambda f: first(f).update(
        prompt="What is the average power output of a dock crane that lifts 90 kg of steel by 2 m in 4 s?", options=dict(a="45 W", b="441 W", c="720 kW", d="8 W")))
    broken("8 words in a row with 1d.q.moth", lambda f: first(f).update(
        scenario="Insects behave oddly. Someone asks: why does a moth circle a porch lamp at night? " + "Nobody in the village has a good answer yet, and the lamps stay lit."))
    assert bank.closest(first(good))[0] < 0.3
    print("Self-test passed: every broken lesson was caught")


if __name__ == "__main__":
    syllabus = strict_json.load(root / "curriculum/syllabus.json")
    if "--self-test" in sys.argv[1:]:
        self_test(syllabus)
        sys.exit()
    cards = {c["id"]: c["topic"] for f in read("curriculum/cards").values() for c in f["cards"]}
    bank = Bank({q["id"]: q for f in read("curriculum/questions").values() for q in f["questions"]})
    lessons = read("curriculum/lessons")
    if "--closest" in sys.argv[1:]:
        for lesson in lessons.values():
            for question in questions_in(lesson):
                score, other = bank.closest(question)
                print(f"{score:.2f}  {question['id']}\n      {other}: {bank.texts[other]}")
    found = problems(syllabus, cards, bank, lessons, make_pictures.PICTURES)
    found += [f"{path}: doesn't match curriculum/make_pictures.py. Run that script" for path in make_pictures.differences()]
    if found:
        sys.exit("\n".join(found + [f"{len(found)} problems"]))
    for name, lesson in lessons.items():
        print(f"{name}: about {minutes(lesson):.1f} minutes, {len(lesson['steps'])} steps, {len(lesson['transfer'])} transfer questions"
              + ("" if lesson["content_status"] == "source-checked" else " (awaiting its blind check, so the app won't load it)"))
    print(f"Lesson checks passed: {len(lessons)} lessons, {len(make_pictures.PICTURES)} pictures")
