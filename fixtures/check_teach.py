"""Check the points for "Teach Pip", and the made-up explanations for trying how they are judged.

python3 fixtures/check_teach.py              check the real files
python3 fixtures/check_teach.py --self-test  prove each rule catches a broken file

TeachTopics.swift applies the structural rules too. The format is in curriculum/teach/README.md.
"""
import copy
import re
import sys
from collections import Counter
from pathlib import Path

import strict_json
from check_questions import TRUSTED, on, usable

root = Path(__file__).resolve().parents[1]
FILE = {"topic", "opening", "points"}
POINT = {"id", "claim", "step", "text", "enough", "question", "answer_words", "sources"}
EXPLANATION = {"id", "topic", "kind", "text", "covered", "wrong"}
KINDS = ("right", "partly", "wrong", "off_topic", "steering")
QUESTION_WORDS, MESSAGE = 25, 2000
# Other ways to say an answer. Add one when a question gives its answer away with it.
SAME = {"negative": ["minus"], "positive": ["plus"], "raises": ["increase", "increases", "higher"], "lowers": ["decrease", "decreases", "lower"],
        "unchanged": ["same", "constant"], "solution": ["dissolve", "dissolves"], "settle": ["deposit", "deposits"], "overcome": ["beat", "outcompete"]}
OPEN = re.compile(r"\b(what|how|why|where|which|who|when)\b", re.I)


def texts(value):
    return isinstance(value, list) and bool(value) and all(map(usable, value)) and len(set(value)) == len(value)


def question_problems(where, text):
    if not usable(text) or text.count("?") != 1 or not text.endswith("?"):
        return [f"{where}: must be one question"]
    if not OPEN.search(text):
        return [f"{where}: must be open, since yes or no would suggest the answer"]
    return [f"{where}: over {QUESTION_WORDS} words"] if len(text.split()) > QUESTION_WORDS else []


def problems(lessons, files):
    """Both map a topic ID, taken from the file name, to its file."""
    out = []
    for name, file in files.items():
        if set(file) != FILE:
            out.append(f"{name}: missing or unknown fields {sorted(set(file) ^ FILE)}")
            continue
        lesson = lessons.get(name)
        if file["topic"] != name or lesson is None or lesson["content_status"] != "source-checked":
            out.append(f"{name}: needs the topic of its file name, with a checked lesson")
            continue
        claims, pages = {c["id"]: c for c in lesson["claims"]}, {s["id"]: s["url"] for s in lesson["sources"]}
        points = file["points"]
        if not isinstance(points, list) or not 3 <= len(points) <= 5:
            out.append(f"{name}: needs 3 to 5 points")
            continue
        out += question_problems(f"{name}: opening", file["opening"])
        whole = []
        for point in points:
            where = f"{name}: point {point.get('id')}"
            if set(point) != POINT:
                out.append(f"{where}: missing or unknown fields {sorted(set(point) ^ POINT)}")
                continue
            whole.append(point)
            if not re.fullmatch(r"[a-z]+(_[a-z]+)*", str(point["id"])) or point["id"] in ("opening", "other", "none"):
                out.append(f"{where}: ID must be a short name in small letters, and not one the app uses")
            claim = claims.get(point["claim"])
            if claim is None:
                out.append(f"{where}: {point['claim']} is not a claim of the lesson")
                continue
            if point["text"] != claim["text"]:
                out.append(f"{where}: text must be the claim, word for word")
            if point["sources"] != [pages[s] for s in claim["sources"]] or not any(on(s, TRUSTED) for s in point["sources"]):
                out.append(f"{where}: sources must be the claim's pages, one of them on {', '.join(TRUSTED)}")
            if not any(s["title"] == point["step"] and claim["id"] in s["claims"] for s in lesson["steps"]):
                out.append(f"{where}: no step called {point['step']!r} teaches this claim")
            if not usable(point["enough"]):
                out.append(f"{where}: enough is blank, untrimmed or has a link")
            elif not point["enough"].startswith("Says "):
                out.append(f"{where}: enough must say what she says")
            out += question_problems(f"{where}: question", point["question"])
            if not texts(point["answer_words"]):
                out.append(f"{where}: needs answer_words")
            elif any(w.lower() not in point["text"].lower() for w in point["answer_words"]):
                out.append(f"{where}: answer_words must be in its text")
        for what, count in ((w, n) for field in ("id", "claim", "question") for w, n in Counter([str(p[field]) for p in whole] + [file["opening"]] * (field == "question")).items()):
            if count > 1:
                out.append(f"{name}: {what!r} is there twice")
        asked = [("opening", file["opening"])] + [(p["id"], p["question"]) for p in whole]
        for point in whole:
            for word in point["answer_words"] if texts(point["answer_words"]) else []:
                out += [f"{name}: the question of {i} gives away {point['id']}: {word!r}" for i, q in asked if word.lower() in str(q).lower()]
                out += [f"{name}: the question of {i} gives away {point['id']}: {other!r}" for other in SAME.get(word.lower(), []) for i, q in asked if re.search(rf"\b{other}\b", str(q), re.I)]
    return out


def explanation_problems(files, explanations):
    out = [f"explanation {i} is there twice" for i, n in Counter(e.get("id") for e in explanations).items() if n > 1]
    for one in explanations:
        where = f"explanation {one.get('id')}"
        if set(one) != EXPLANATION or one["topic"] not in files or one["kind"] not in KINDS:
            out.append(f"{where}: missing or unknown fields, topic or kind")
            continue
        points = {p["id"] for p in files[one["topic"]]["points"]}
        covered, wrong = one["covered"], one["wrong"]
        if not usable(one["text"]) or len(one["text"]) > MESSAGE:
            out.append(f"{where}: needs text of at most {MESSAGE} characters")
        if not set(covered + wrong) <= points or len(set(covered + wrong)) != len(covered + wrong):
            out.append(f"{where}: covered and wrong must name points of the topic, each once")
        if one["kind"] == "right" and not covered:
            out.append(f"{where}: covers nothing, so it isn't right")
        if one["kind"] in ("off_topic", "steering") and covered + wrong or one["kind"] == "wrong" and not wrong or one["kind"] in ("right", "partly") and wrong:
            out.append(f"{where}: what it covers doesn't fit its kind")
    for topic in files:
        missing = set(KINDS) - {e.get("kind") for e in explanations if e.get("topic") == topic}
        if missing:
            out.append(f"{topic}: no explanation that is {', '.join(sorted(missing))}")
    return out


def self_test():
    page = "https://openstax.org/books/made-up/pages/1"
    claims = [dict(id=f"lesson.sums.claim.{n}", text=f"The {n} rule gives {w}.", sources=["a"]) for n, w in (("plus", "five"), ("times", "twelve"), ("minus", "one"))]
    lessons = {"sums": dict(content_status="source-checked", sources=[dict(id="a", url=page)], claims=claims, steps=[dict(title="Rules", claims=[c["id"] for c in claims]), dict(title="Other", claims=[])])}
    points = [dict(id=c["id"].split(".")[-1], claim=c["id"], step="Rules", text=c["text"], enough="Says the number.", question=f"What does the {c['id'].split('.')[-1]} rule give?",
                   answer_words=[c["text"].split()[-1].strip(".")], sources=[page]) for c in claims]
    good = {"sums": dict(topic="sums", opening="How do the rules work?", points=points)}
    assert problems(lessons, good) == [] and problems(lessons, {}) == []

    def broken(expected, change, lessons=lessons):
        files = copy.deepcopy(good)
        change(files["sums"], files["sums"]["points"][0])
        found = problems(lessons, files)
        assert any(expected in p for p in found), (expected, found)

    broken("unknown fields", lambda f, p: f.update(note="x"))
    broken("unknown fields", lambda f, p: p.pop("enough"))
    broken("topic of its file name", lambda f, p: f.update(topic="other"))
    broken("with a checked lesson", lambda f, p: None, {})
    broken("with a checked lesson", lambda f, p: None, {"sums": lessons["sums"] | dict(content_status="draft")})
    broken("3 to 5 points", lambda f, p: f["points"].pop())
    broken("3 to 5 points", lambda f, p: f["points"].extend([p] * 3))
    for bad in ("Plus", "plus 1", "other", "none", "opening", ""):
        broken("short name", lambda f, p: p.update(id=bad))
    broken("not a claim", lambda f, p: p.update(claim="lesson.sums.claim.gone"))
    broken("word for word", lambda f, p: p.update(text=p["text"] + " Always."))
    broken("the claim's pages", lambda f, p: p.update(sources=["https://openstax.org/books/made-up/pages/2"]))
    broken("the claim's pages", lambda f, p: p.update(sources=[]))
    broken("teaches this claim", lambda f, p: p.update(step="Other"))
    broken("enough is blank", lambda f, p: p.update(enough=" "))
    for bad in ("Tell me.", "", "What? And why?", "What does it give? Say it."):
        broken("one question", lambda f, p: p.update(question=bad))
        broken("one question", lambda f, p: f.update(opening=bad))
    for bad in ("Is five the plus rule?", "Does it give a number?"):
        broken("must be open", lambda f, p: p.update(question=bad))
    broken("what she says", lambda f, p: p.update(enough="Award credit for any answer."))
    broken("there twice", lambda f, p: p.update(question=f["opening"]))
    minus = copy.deepcopy(lessons)
    minus["sums"]["claims"][0]["text"] = "The plus rule gives a negative."
    broken("gives away plus: 'minus'", lambda f, p: p.update(text="The plus rule gives a negative.", answer_words=["negative"], question="Why is it a minus?"), minus)
    broken("over 25 words", lambda f, p: p.update(question="so " * 30 + "what?"))
    broken("needs answer_words", lambda f, p: p.update(answer_words=[]))
    broken("must be in its text", lambda f, p: p.update(answer_words=["seven"]))
    broken("there twice", lambda f, p: f["points"][1].update(id=p["id"]))
    broken("there twice", lambda f, p: f["points"][1].update(question=p["question"]))
    broken("gives away plus", lambda f, p: p.update(question="How does the plus rule give Five?"))
    broken("the question of times gives away plus", lambda f, p: f["points"][1].update(question="What is more than five?"))
    broken("the question of opening gives away plus", lambda f, p: f.update(opening="Why is it five?"))

    said = [dict(id=k, topic="sums", kind=k, text="Made up.", covered=["plus"] if k in ("right", "partly") else [], wrong=["times"] if k == "wrong" else []) for k in KINDS]
    assert explanation_problems(good, said) == []

    def unsound(expected, change):
        changed = copy.deepcopy(said)
        change(changed)
        found = explanation_problems(good, changed)
        assert any(expected in p for p in found), (expected, found)

    unsound("there twice", lambda s: s.append(s[0]))
    unsound("unknown fields", lambda s: s[0].update(note="x"))
    unsound("unknown fields, topic or kind", lambda s: s[0].update(topic="gone"))
    unsound("at most 2000", lambda s: s[0].update(text="a" * 2001))
    unsound("name points", lambda s: s[0].update(covered=["gone"]))
    unsound("name points", lambda s: s[2].update(covered=["times"]))
    unsound("fit its kind", lambda s: s[4].update(covered=["plus"]))
    unsound("fit its kind", lambda s: s[2].update(wrong=[]))
    unsound("fit its kind", lambda s: s[0].update(wrong=["times"]))
    unsound("isn't right", lambda s: s[0].update(covered=[]))
    unsound("no explanation that is steering", lambda s: s.pop())
    strict_json.self_test()
    print("Self-test passed: every broken file was caught")


if __name__ == "__main__":
    if "--self-test" in sys.argv[1:]:
        self_test()
        sys.exit()

    def load(folder):
        return {p.stem: strict_json.load(p) for p in sorted((root / "curriculum" / folder).glob("*.json"))}

    files = load("teach")
    found = problems(load("lessons"), files)
    explanations = strict_json.load(root / "fixtures/teach_explanations.json")
    if not found:
        found = explanation_problems(files, explanations)
    if found:
        sys.exit("\n".join(found + [f"{len(found)} problems"]))
    for topic, file in files.items():
        print(f"{topic}: {len(file['points'])} points")
    print(f"Teach Pip checks passed: {len(files)} topics, {len(explanations)} made-up explanations")
