"""Check the words that topic search knows, and the searches it is tested with.

python3 fixtures/check_search_words.py              check the real files
python3 fixtures/check_search_words.py --self-test  prove each rule catches a broken file

What each word and each search finds is tested in TopicSearchTests.swift.
"""
import copy
import re
import sys
import unicodedata
from collections import defaultdict
from pathlib import Path

import strict_json

root = Path(__file__).resolve().parents[1]


FILLERS = set("a an and are by does for how in is of on the to versus vs what with".split())
GREEK = {"α": "alpha", "β": "beta", "γ": "gamma", "δ": "delta", "λ": "lambda", "π": "pi", "σ": "sigma"}
IRREGULAR = {"lenses": "lens", "gases": "gas", "biases": "bias", "axes": "axis", "women": "woman", "men": "man", "children": "child"}


def form(word):
    """A word without its plural or Latin ending, as SearchWord.form."""
    if word in IRREGULAR:
        word = IRREGULAR[word]
    elif len(word) > 3 and word.endswith("s") and not word.endswith(("ss", "us", "is")) and word not in {"lens", "bias", "gas", "physics"}:
        if len(word) > 4 and word.endswith("ies"):
            word = word[:-3] + "y"
        else:
            word = word[:-2] if len(word) > 5 and word.endswith(("xes", "ches", "shes", "sses", "uses")) else word[:-1]
    if len(word) > 5 or word in {"ova", "ovum"}:
        for endings, mark in ((("um", "on", "a"), "+a"), (("us", "i"), "+i")):
            for ending in endings:
                if word.endswith(ending):
                    return word[:-len(ending)] + mark
    return word


def plain(text):
    """What the app compares: SearchWord.split and then form, in TopicSearch.swift. TopicSearchTests has the app's own rules
    agree with these on every real word."""
    text = unicodedata.normalize("NFKD", unicodedata.normalize("NFKC", re.sub("[’‘`´ʼ]", "'", text))).casefold()
    text = "".join(c for c in text if not unicodedata.combining(c))
    for letter, name in GREEK.items():
        text = text.replace(letter, f" {name} ")
    words = [re.sub("'", "", re.sub("'s$", "", word)) for word in re.findall(r"(?:[^\W_]|')+", text)]
    words = [word for word in words if word]
    telling = [word for i, word in enumerate(words) if word not in FILLERS or (word == "a" and i and i == len(words) - 1)]
    return "".join(map(form, telling or words))


def broad_topics(syllabus):
    categories = {c["id"] for c in syllabus["categories"]}
    parents = {t["id"]: t["parent"] for t in syllabus["topics"]}

    def broad(topic):
        while parents[topic] not in categories:
            topic = parents[topic]
        return topic

    return {topic: broad(topic) for topic in parents}


def problems(syllabus, file):
    if set(file) != {"schema_version", "about", "courses", "shared", "topics"}:
        return ["search words: missing or unknown fields"]
    out = [] if file["schema_version"] == 1 else ["search words: unsupported schema_version"]
    broad, names = broad_topics(syllabus), {t["id"]: t["name"] for t in syllabus["topics"]}
    for course in set(file["courses"]) ^ {d["id"] for d in syllabus["disciplines"]}:
        out.append(f"{course}: courses must be the syllabus disciplines")
    on = defaultdict(set)
    for topic, name in names.items():
        on[plain(name)].add(broad[topic])
    for group in ("courses", "topics"):
        for topic, words in file[group].items():
            if group == "topics" and topic not in broad:
                out.append(f"{topic}: no such topic")
                continue
            if not words:
                out.append(f"{topic}: no words")
            seen = {}
            for word in words:
                if not isinstance(word, str) or not plain(word) or word != word.strip() or len(word) > 60:
                    out.append(f"{topic}: blank, untrimmed or oversized word {word!r}")
                    continue
                if word.casefold() in seen:
                    out.append(f"{topic}: {word} is listed twice")
                seen[word.casefold()] = word
                if group == "topics":
                    on[plain(word)].add(broad[topic])
    shared = {plain(word): word for word in file["shared"]}
    if len(shared) != len(file["shared"]):
        out.append("shared: a word is listed twice")
    for word, topics in sorted(on.items()):
        if len(topics) > 1 and word not in shared:
            out.append(f"{word} is on {', '.join(sorted(topics))}: keep it on one, or add it to shared if it really means both")
        if len(topics) > 3:
            out.append(f"{word} is on {len(topics)} broad topics, so one of them is not in the first three results")
    out += [f"shared: {word} is not on two broad topics" for key, word in shared.items() if len(on[key]) < 2]
    return out


def search_problems(syllabus, file):
    if set(file) != {"schema_version", "about", "searches", "nonsense"}:
        return ["searches: missing or unknown fields"]
    broad = set(broad_topics(syllabus).values())
    out = [f"searches: {topic} is not a broad topic" for topic in file["searches"] if topic not in broad]
    out += [f"searches: {topic} has fewer than 2" for topic in sorted(broad) if len(file["searches"].get(topic, [])) < 2]
    every = [text for texts in file["searches"].values() for text in texts]
    if len(every) < 300:
        out.append("searches: fewer than 300")
    if len(file["nonsense"]) < 10 or set(every) & set(file["nonsense"]):
        out.append("searches: too little nonsense, or nonsense that should find something")
    return out


def blind_problems(syllabus, file):
    topics = broad_topics(syllabus)
    out = [f"blind searches: {topic} is not a topic" for ids in file.values() for topic in ids if topic not in topics]
    return out + ([] if sum(map(bool, file.values())) >= 250 else ["blind searches: fewer than 250"])


def self_test(syllabus, words, searches, blind):
    def broken(expected, change, source=words, check=problems):
        file = copy.deepcopy(source)
        change(file)
        found = check(syllabus, file)
        assert any(expected in p for p in found), (expected, found[:5])

    assert plain("Hess’s law") == plain("hess law") and plain("Hückel") == "huckel" and plain("T cells") == "tcell" and plain("virus") == "virus"
    # The same as in TopicSearchTests.
    assert plain("the Krebs cycle") == plain("Krebs cycles") and plain("mitochondria") == "mitochondri+a" and plain("Vitamin A") == "vitamina" and plain("β-lenses") == "betalens"
    broken("unknown fields", lambda f: f.update(note="x"))
    broken("schema_version", lambda f: f.update(schema_version=2))
    broken("disciplines", lambda f: f["courses"].update(ART=["art"]))
    broken("no such topic", lambda f: f["topics"].update(gone=["word"]))
    broken("no words", lambda f: f["topics"].update(motion=[]))
    broken("blank", lambda f: f["topics"]["motion"].append(" "))
    broken("blank", lambda f: f["topics"]["motion"].append("!"))
    broken("listed twice", lambda f: f["topics"]["motion"].append(f["topics"]["motion"][0].upper()))
    broken("keep it on one", lambda f: f["topics"]["motion"].append("Krebs cycle"))
    broken("keep it on one", lambda f: f["topics"]["motion"].append("lipids"))
    broken("keep it on one", lambda f: f["topics"]["skin"].append("the Krebs cycle"))
    broken("keep it on one", lambda f: f["shared"].pop())
    broken("not on two", lambda f: f["shared"].append("Krebs cycle"))
    broken("first three", lambda f: [f["topics"][t].append("same") for t in ("motion", "forces", "work", "skin")])
    for expected, change in (("unknown fields", lambda f: f.pop("about")), ("not a broad", lambda f: f["searches"].update(glycolysis=["a", "b"])),
                             ("fewer than 2", lambda f: f["searches"].pop("motion")), ("fewer than 300", lambda f: f["searches"].clear()),
                             ("nonsense", lambda f: f["nonsense"].append("DNA"))):
        broken(expected, change, searches, search_problems)
    broken("not a topic", lambda f: f.update(x=["gone"]), blind, blind_problems)
    broken("fewer than 250", lambda f: f.clear(), blind, blind_problems)
    print("Self-test passed: every broken file was caught")


if __name__ == "__main__":
    syllabus = strict_json.load(root / "curriculum/syllabus.json")
    words = strict_json.load(root / "curriculum/search_words.json")
    searches = strict_json.load(root / "fixtures/topic_searches.json")
    blind = strict_json.load(root / "fixtures/blind_searches.json")
    if "--self-test" in sys.argv[1:]:
        self_test(syllabus, words, searches, blind)
        sys.exit()
    found = problems(syllabus, words) + search_problems(syllabus, searches) + blind_problems(syllabus, blind)
    print("\n".join(found) or f"{sum(map(len, words['topics'].values()))} search words on {len(words['topics'])} topics, {sum(map(len, searches['searches'].values()))} searches, no problems")
    sys.exit(bool(found))
