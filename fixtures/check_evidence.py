"""Prove that every supporting quote really is in the private reference library.

python3 -I fixtures/check_evidence.py --library DIR --evidence FILE --items FILE [FILE ...]
python3 -I fixtures/check_evidence.py --self-test

This shows a quote is real. It can't show that the item reads it correctly.

Library: one .txt file per section, in any folders under DIR. Four header lines, a blank
line, then the text:
    Book: Made-up Biology
    Section: 1.2 Example title
    ID: made-up-biology:1-2
    URL: https://example.org/1-2

Evidence: {"evidence": [{"item": "1a.x", "section": "made-up-biology:1-2", "quote": "..."}]}
An item may have several entries, and every one must hold.
Items: JSON files with a "cards" or "questions" list, such as curriculum/cards/1A.json, or
lessons, such as curriculum/lessons/fluids.json. In a lesson, the items are the claims that
cite an OpenStax page. The library holds only those books, so check_lessons.py asks for two
other sources when a claim cites none of them. The same goes for curriculum/equations.json and
for the steps in curriculum/pathways.json.

Keep the library and the evidence out of git. Messages name items and sections but never
print the quoted text.
"""
import argparse
import json
import re
import sys
import tempfile
from collections import Counter
from pathlib import Path

HEADERS = ("Book", "Section", "ID", "URL")
# Shorter quotes match by chance and support nothing.
MIN_WORDS = 5
# Only punctuation that differs by typesetting. Superscripts, Greek letters and case all
# carry meaning, so they must match: 10² is not 102.
TYPOGRAPHY = str.maketrans({
    **dict.fromkeys("\u2018\u2019\u201a\u201b\u2032", "'"),
    **dict.fromkeys("\u201c\u201d\u201e\u201f\u2033", '"'),
    **dict.fromkeys("\u2010\u2011\u2012\u2013\u2014\u2015\u2212", "-"),
    **dict.fromkeys("\u00ad\u200b\u2060\ufeff", None),
    "\u2026": "...",
})


def normal(text):
    return " ".join(text.translate(TYPOGRAPHY).split())


def quoted(quote, text):
    """Both already normal. A quote can't start or stop inside a word, number or hyphenated
    term, so "able to bind" is not found in "unable to bind", nor "5 mL" in "1.5 mL"."""
    return re.search(r"(?<![^\s(\[\"'])" + re.escape(quote) + r"(?=$|\s|[.,;:!?)\]\"']+(?!\w))", text) is not None


def text(value):
    return isinstance(value, str) and bool(value.strip())


def read_library(folder):
    """Returns section texts by ID, and any problems."""
    sections, out = {}, []
    for path in sorted(Path(folder).rglob("*.txt")):
        head, _, body = path.read_text(encoding="utf-8").partition("\n\n")
        fields = dict(line.split(": ", 1) for line in head.splitlines() if ": " in line)
        missing = [h for h in HEADERS if not text(fields.get(h))]
        if missing or not body.strip():
            out.append(f"library file {path.name}: missing {', '.join(missing) or 'text'}")
        elif fields["ID"] in sections:
            out.append(f"library: section {fields['ID']} appears twice")
        else:
            sections[fields["ID"]] = normal(body)
    if not sections:
        out.append(f"library: no sections found in {folder}")
    return sections, out


def read_items(files):
    ids = []
    for path in files:
        content = json.loads(Path(path).read_text(encoding="utf-8"))
        cited = content.get("claims") or content.get("equations") or [s for p in content.get("pathways", []) for s in p["steps"]]
        if cited:
            books = {s["id"] for s in content["sources"] if s["url"].startswith("https://openstax.org/")}
            found = [c.get("id") for c in cited if books & set(c["sources"])]
        else:
            found = [i.get("id") for key in ("cards", "questions") for i in content.get(key, [])]
        if not found or not all(map(text, found)):
            raise ValueError(f"{path}: needs cards, questions, equations or pathways, or a lesson, with an ID on every item")
        ids += found
    return ids


def evidence_problems(sections, evidence, items):
    out = [f"item {i}: listed {n} times" for i, n in Counter(items).items() if n > 1]
    seen = set()
    for number, entry in enumerate(evidence, 1):
        item, section, quote = (entry.get(k) for k in ("item", "section", "quote"))
        if not text(item):
            out.append(f"evidence entry {number}: no item ID")
            continue
        seen.add(item)
        if item not in items:
            out.append(f"item {item}: has evidence but is not in the item files")
        if not text(section):
            out.append(f"item {item}: no section ID")
        elif section not in sections:
            out.append(f"item {item}: section {section} is not in the library")
        if not text(quote):
            out.append(f"item {item}: empty quote")
        elif len(normal(quote).split()) < MIN_WORDS:
            out.append(f"item {item}: quote is under {MIN_WORDS} words")
        elif text(section) and section in sections and not quoted(normal(quote), sections[section]):
            out.append(f"item {item}: quote not found in section {section}")
    return out + [f"item {i}: no evidence" for i in dict.fromkeys(items) if i not in seen]


def check(library, evidence_file, item_files):
    sections, out = read_library(library)
    evidence = json.loads(Path(evidence_file).read_text(encoding="utf-8"))["evidence"]
    items = read_items(item_files)
    return out + evidence_problems(sections, evidence, items), len(items), len(evidence)


def self_test():
    """Every sentence here is made up."""
    page = ("Book: Made-up Biology\nSection: 1.2 Zorbs\nID: made:1-2\nURL: https://example.org/1-2\n\n"
            "The zorb\u2019s inner shell \u2014 a \u201cfizzy\u201d layer \u2014 is\n   unable to bind blue light at night. "
            "It holds 1.5 mL of non\u2011polar goo, or 10\u00b2 drops.\n")
    good = "The zorb's inner shell - a \"fizzy\" layer - is unable to bind blue light"
    with tempfile.TemporaryDirectory() as name:
        root = Path(name)
        (root / "library/made").mkdir(parents=True)
        (root / "library/made/1-2.txt").write_text(page, encoding="utf-8")
        (root / "items.json").write_text(json.dumps({"cards": [{"id": "a"}]}))

        def problems(*entries):
            (root / "evidence.json").write_text(json.dumps({"evidence": list(entries)}))
            return check(root / "library", root / "evidence.json", [root / "items.json"])[0]

        def entry(**change):
            return {"item": "a", "section": "made:1-2", "quote": good, **change}

        for quote in (good, good.replace(" ", " \n "), "It holds 1.5 mL of non-polar goo, or 10\u00b2 drops",
                      "It holds 1.5 mL of non-polar goo"):
            assert problems(entry(quote=quote)) == [], quote
        for quote in ("The zorb's outer shell is unable to bind", "able to bind blue light at night",
                      "5 mL of non-polar goo, or", "polar goo, or 10\u00b2 drops.", "of non-polar goo, or 102 drops",
                      "the zorb's inner shell - a", "The zorbs inner shell - a", "blue light at night. It hold"):
            assert problems(entry(quote=quote)) == ["item a: quote not found in section made:1-2"], quote

        def broken(expected, *entries):
            found = problems(*entries)
            assert any(expected in p for p in found), (expected, found)

        broken("section made:9 is not in the library", entry(section="made:9"))
        broken("no section ID", entry(section=None))
        broken("empty quote", entry(quote=" "))
        broken("under 5 words", entry(quote="The zorb's inner shell"))
        broken("item a: no evidence")
        broken("item b: has evidence but is not", entry(), entry(item="b"))
        broken("no item ID", entry(item=""))
        # One good quote doesn't excuse a bad one.
        broken("quote not found", entry(), entry(quote="Zorbs are made of old cheese"))

        # A lesson's claims need evidence only when they cite a book that is in the library.
        (root / "items.json").write_text(json.dumps({
            "steps": [], "sources": [{"id": "book", "url": "https://openstax.org/books/made"}, {"id": "site", "url": "https://example.org/a"}],
            "claims": [{"id": "a", "sources": ["book", "site"]}, {"id": "b", "sources": ["site"]}]}))
        assert problems(entry()) == []
        broken("item a: no evidence")
        broken("item b: has evidence but is not", entry(), entry(item="b"))
        book = {"id": "book", "url": "https://openstax.org/books/made"}
        for content in ({"equations": [{"id": "a", "sources": ["book"]}, {"id": "b", "sources": []}]},
                        {"pathways": [{"id": "p", "steps": [{"id": "a", "sources": ["book"]}, {"id": "b", "sources": []}]}]}):
            (root / "items.json").write_text(json.dumps({"sources": [book], **content}))
            assert problems(entry()) == []
            broken("item a: no evidence")

        copy = root / "library/copy.txt"
        copy.write_text(page, encoding="utf-8")
        broken("appears twice", entry())
        copy.write_text(page.replace("ID: made:1-2\n", ""), encoding="utf-8")
        broken("missing ID", entry())
        copy.unlink()
        (root / "library/made/1-2.txt").unlink()
        broken("no sections found", entry())
    assert evidence_problems({}, [], ["a", "a"])[0] == "item a: listed 2 times"
    print("Self-test passed: every bad quote and broken file was caught")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Check supporting quotes against the private library.")
    parser.add_argument("--library")
    parser.add_argument("--evidence")
    parser.add_argument("--items", nargs="+")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        sys.exit()
    if not (args.library and args.evidence and args.items):
        parser.error("--library, --evidence and --items are all needed")
    try:
        problems, items, entries = check(args.library, args.evidence, args.items)
    except (OSError, ValueError, KeyError, AttributeError, TypeError) as error:
        sys.exit(f"Could not read the input: {type(error).__name__}: {error}")
    if problems:
        sys.exit("\n".join(problems + [f"{len(problems)} problems"]))
    print(f"Evidence check passed: {items} items, {entries} quotes")
