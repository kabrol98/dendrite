#!/usr/bin/env python3
"""Deterministic content verification pipeline CLI for Dendrite's MCAT curriculum.

Subcommands:
  strip-blind     Atomically strip answer keys, explanations, hints, quotes, and
                  editorial metadata for blind review, plus write a sealed manifest.
  compare-blind   Compare one or more models' blind answers against a sealed manifest.
  check-balance   Check MCAT answer-letter balance/patterns and optionally --fix.
  merge-verdicts  Merge and deduplicate structured review verdicts into a checklist.
  run-checks      Run all fixtures/check_*.py validators in parallel with timings.

Python 3 standard library only.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import copy
import hashlib
import json
import math
import os
import random
import re
import subprocess
import sys
import tempfile
import time
from collections import Counter
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
LETTERS: tuple[str, ...] = ("a", "b", "c", "d")
LETTER_INDEX: dict[str, int] = {letter: idx for idx, letter in enumerate(LETTERS)}

SEVERITY_RANK: dict[str, int] = {
    "wrong": 0,
    "ambiguous": 1,
    "misleading": 2,
    "minor": 3,
}

# Defense-in-depth denylist verified after allowlist projection during strip-blind.
FORBIDDEN_BLIND_KEYS: frozenset[str] = frozenset(
    {
        "key",
        "keys",
        "answer",
        "answers",
        "accepted_answers",
        "correct_answer",
        "correct_option",
        "solution",
        "explanation",
        "explanations",
        "hint",
        "hints",
        "replies",
        "reply",
        "feedback",
        "rationale",
        "sources",
        "source_quotes",
        "supporting_quotes",
        "supporting_quote",
        "quotes",
        "quote",
        "evidence",
        "citations",
        "claims",
        "writer_doubt",
        "writer_doubts",
        "doubt",
        "doubts",
        "writer_note",
        "writer_notes",
        "author_note",
        "author_notes",
        "review_note",
        "review_notes",
        "editor_note",
        "editor_notes",
        "confidence",
        "uncertainty",
        "mix_up",
        "summary",
        "next_cards",
        "needs_passage",
    }
)

SUPERSCRIPT_MAP = str.maketrans("⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺", "0123456789-+")

# Regex patterns for safe, clause-aware option-letter reference remapping.
_EXPLICIT_LABEL_RE = re.compile(
    r"\b((?:[Oo]ption|[Cc]hoice|[Aa]nswer)s?\s+\(?)([A-D])(\)?\b)"
)
_LABEL_IS_RE = re.compile(
    r"\b((?:[Aa]nswer|[Oo]ption|[Cc]hoice)s?(?:\s+(?:is|are|(?:must|should|has to|have to|can only|could only|would)\s+be)|:)\s+[\(\"“]?)([A-Da-d])(?=\s*(?:$|[\)\"”.,;:!?]|\b(?:because|since)\b))"
)
_LETTER_TOKEN = r"\(?[A-D]\)?"
_CLAUSE_START = (
    r"(^|[.;:!?]\s+|,\s+(?:(?:and|but|or|so)\s+)?|"
    r"\b(?:[Ss]o|[Bb]ecause|[Ss]ince|[Tt]hat|[Ww]hy|[Bb]ut|[Ww]hile|[Ww]hereas|"
    r"[Oo]nly|[Bb]oth|[Tt]hus|[Tt]herefore|[Hh]ence|[Tt]hen|[Ii]f|[Ww]hether)\s+)"
)
_VERDICT_TAIL = (
    r"(\s+(?:(?:both|all|also|not|clearly|therefore|still|the)\s+)*"
    r"(?:correct|incorrect|right|wrong|true|false|best)\b)"
)
_SINGLE_VERDICT_RE = re.compile(
    _CLAUSE_START
    + r"(\(?)([A-D])(\)?\s+(?:is|was|must be|cannot be|can't be|can’t be))"
    + _VERDICT_TAIL
)
_MULTI_VERDICT_RE = re.compile(
    _CLAUSE_START
    + rf"((?:{_LETTER_TOKEN}(?:,\s+{_LETTER_TOKEN})*,?\s+(?:and|or|nor)\s+{_LETTER_TOKEN}))"
    + r"(\s+(?:are|were|is|must be|cannot be))"
    + _VERDICT_TAIL
)

# Numeric option parsing patterns.
_SCI_RE = re.compile(
    r"^(?P<prefix>[^0-9+\-−.]*?)"
    r"(?P<mantissa>[+\-−]?\d[\d,]*(?:\.\d+)?)\s*"
    r"(?:[×xX*]\s*10(?:\^(?P<exp1>[+\-−]?\d+)|(?P<exp2>[⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺]+))|[eE](?P<exp3>[+\-−]?\d+))"
    r"(?P<suffix>.*)$"
)
_POW10_RE = re.compile(
    r"^(?P<prefix>[^0-9+\-−.]*?)"
    r"(?P<sign>[+\-−]?)10(?:\^(?P<exp1>[+\-−]?\d+)|(?P<exp2>[⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺]+))"
    r"(?P<suffix>.*)$"
)
_FRAC_RE = re.compile(
    r"^(?P<prefix>[^0-9+\-−.]*?)"
    r"(?P<num>[+\-−]?\d+(?:\.\d+)?)\s*/\s*(?P<den>\d+(?:\.\d+)?)"
    r"(?P<suffix>.*)$"
)
_RANGE_RE = re.compile(
    r"^(?P<prefix>[^0-9+\-−.]*?)"
    r"(?P<lo>[+\-−]?\d[\d,]*(?:\.\d+)?)\s*[–\-−]\s*(?P<hi>[+\-−]?\d[\d,]*(?:\.\d+)?)"
    r"(?P<suffix>.*)$"
)
_PLAIN_NUM_RE = re.compile(
    r"^(?P<prefix>[^0-9+\-−.]*?)"
    r"(?P<num>[+\-−]?\d[\d,]*(?:\.\d+)?)"
    r"(?P<suffix>.*)$"
)
_ORDINAL_RE = re.compile(r"^(\d+)(?:st|nd|rd|th)\b(.*)$", re.I)
_ROMAN_ONLY_MAP: dict[str, int] = {
    "i": 1,
    "ii": 2,
    "iii": 3,
    "iv": 4,
    "v": 5,
}


# ---------------------------------------------------------------------------
# Core JSON, hashing, and atomic I/O helpers
# ---------------------------------------------------------------------------


def _unique_object_pairs(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for key, value in pairs:
        if key in out:
            raise ValueError(f"duplicate JSON key {key!r}")
        out[key] = value
    return out


def strict_load_json(path: Path) -> Any:
    """Load JSON strictly, rejecting duplicate object keys."""
    text = path.read_text(encoding="utf-8")
    return json.loads(text, object_pairs_hook=_unique_object_pairs)


def atomic_write_json(path: Path, payload: Any) -> None:
    """Write JSON to a temp file in the same directory, fsync, then os.replace."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    serialized = json.dumps(payload, indent=2, ensure_ascii=False) + "\n"
    tmp_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=path.parent,
            prefix=f".{path.name}.",
            suffix=".tmp",
            delete=False,
        ) as handle:
            tmp_path = Path(handle.name)
            handle.write(serialized)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_path, path)
        tmp_path = None
    finally:
        if tmp_path is not None and tmp_path.exists():
            try:
                tmp_path.unlink()
            except OSError:
                pass


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fold_text(text: str) -> str:
    return " ".join(str(text).lower().split())


def detect_kind(data: Any) -> str:
    """Infer Dendrite content kind from a parsed JSON document."""
    if not isinstance(data, dict):
        raise ValueError("Expected top-level JSON object")
    if isinstance(data.get("cards"), list):
        return "cards"
    if isinstance(data.get("blocks"), list) and isinstance(data.get("questions"), list):
        return "passages"
    if isinstance(data.get("steps"), list) and isinstance(data.get("transfer"), list):
        return "lessons"
    if isinstance(data.get("questions"), list):
        return "questions"
    raise ValueError(
        "Unable to detect content kind (expected questions, cards, passages, or lessons)"
    )


def assert_no_blind_leaks(obj: Any, path: str = "$") -> None:
    """Recursively verify that zero forbidden answer/hint/metadata keys remain."""
    if isinstance(obj, dict):
        for k, v in obj.items():
            if str(k).lower() in FORBIDDEN_BLIND_KEYS:
                raise ValueError(f"Blind-strip leak detected at {path}.{k}")
            assert_no_blind_leaks(v, f"{path}.{k}")
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            assert_no_blind_leaks(item, f"{path}[{idx}]")


# ---------------------------------------------------------------------------
# Subcommand 1: strip-blind
# ---------------------------------------------------------------------------


def _clean_options(options: Any) -> dict[str, str]:
    if not isinstance(options, dict):
        raise ValueError("Question options must be an object")
    cleaned: dict[str, str] = {}
    for letter in LETTERS:
        if letter in options:
            cleaned[letter] = str(options[letter])
    for k, v in options.items():
        if k not in cleaned and str(k).lower() not in FORBIDDEN_BLIND_KEYS:
            cleaned[str(k)] = str(v)
    return cleaned


def _strip_mc_question(q: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any]]:
    qid = str(q["id"])
    options = _clean_options(q["options"])
    key = str(q["key"]).strip().lower()
    blind_q: dict[str, Any] = {
        "id": qid,
        "prompt": q["prompt"],
        "options": options,
    }
    for optional_field in ("topic", "subtopic"):
        if optional_field in q:
            blind_q[optional_field] = q[optional_field]
    manifest_entry: dict[str, Any] = {
        "key": key,
        "key_sha256": sha256_text(f"{qid}:{key}"),
        "answer_text": options.get(key, ""),
    }
    if "needs_passage" in q:
        manifest_entry["needs_passage"] = bool(q["needs_passage"])
    return blind_q, manifest_entry


def _strip_passage_block(block: dict[str, Any]) -> dict[str, Any]:
    bkind = block.get("kind")
    if bkind == "text":
        return {"kind": "text", "text": block["text"]}
    if bkind == "table":
        return {
            "kind": "table",
            "label": block["label"],
            "caption": block["caption"],
            "columns": list(block["columns"]),
            "rows": [list(r) for r in block["rows"]],
        }
    if bkind == "chart":
        return {
            "kind": "chart",
            "label": block["label"],
            "caption": block["caption"],
            "style": block["style"],
            "x": copy.deepcopy(block["x"]),
            "y": copy.deepcopy(block["y"]),
            "series": copy.deepcopy(block["series"]),
        }
    raise ValueError(f"Unsupported passage block kind: {bkind!r}")


def _strip_lesson_question(q: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any]]:
    qid = str(q["id"])
    options = _clean_options(q["options"])
    key = str(q["key"]).strip().lower()
    blind_q: dict[str, Any] = {"id": qid}
    if "scenario" in q:
        blind_q["scenario"] = q["scenario"]
    if "table" in q and isinstance(q["table"], dict):
        blind_q["table"] = {
            "columns": list(q["table"]["columns"]),
            "rows": [list(r) for r in q["table"]["rows"]],
        }
    blind_q["prompt"] = q["prompt"]
    blind_q["options"] = options
    manifest_entry: dict[str, Any] = {
        "key": key,
        "key_sha256": sha256_text(f"{qid}:{key}"),
        "answer_text": options.get(key, ""),
    }
    return blind_q, manifest_entry


def strip_blind_document(
    data: dict[str, Any],
    kind: str = "auto",
    no_passage: bool = False,
) -> tuple[dict[str, Any], dict[str, dict[str, Any]], str]:
    """Return (blind_doc, manifest_items, resolved_kind)."""
    resolved = detect_kind(data) if kind == "auto" else kind
    if no_passage and resolved != "passages":
        raise ValueError(f"--no-passage is only valid for passages, not {resolved!r}")

    manifest_items: dict[str, dict[str, Any]] = {}

    if resolved == "questions":
        blind_questions = []
        for q in data["questions"]:
            bq, m = _strip_mc_question(q)
            blind_questions.append(bq)
            manifest_items[bq["id"]] = m
        blind_doc: dict[str, Any] = {
            "schema_version": data.get("schema_version", 1),
            "blind_mode": True,
            "kind": "questions",
            "questions": blind_questions,
        }
        if "category" in data:
            blind_doc["category"] = data["category"]

    elif resolved == "cards":
        blind_cards = []
        for card in data["cards"]:
            cid = str(card["id"])
            bcard: dict[str, Any] = {
                "id": cid,
                "topic": card["topic"],
                "kind": card["kind"],
                "prompt": card["prompt"],
            }
            if "core" in card:
                bcard["core"] = card["core"]
            blind_cards.append(bcard)
            entry: dict[str, Any] = {
                "kind": card["kind"],
                "answer": card["answer"],
                "key_sha256": sha256_text(f"{cid}:{fold_text(card['answer'])}"),
            }
            if "accepted_answers" in card and card["accepted_answers"] is not None:
                entry["accepted_answers"] = list(card["accepted_answers"])
            manifest_items[cid] = entry
        blind_doc = {
            "schema_version": data.get("schema_version", 1),
            "blind_mode": True,
            "kind": "cards",
            "cards": blind_cards,
        }
        if "category" in data:
            blind_doc["category"] = data["category"]
        if "conventions" in data:
            blind_doc["conventions"] = list(data["conventions"])

    elif resolved == "passages":
        blind_questions = []
        for q in data["questions"]:
            bq, m = _strip_mc_question(q)
            blind_questions.append(bq)
            manifest_items[bq["id"]] = m
        blind_doc = {
            "schema_version": data.get("schema_version", 1),
            "blind_mode": True,
            "kind": "passages",
            "id": data["id"],
            "section": data["section"],
            "no_passage": bool(no_passage),
            "questions": blind_questions,
        }
        if not no_passage:
            blind_doc["title"] = data["title"]
            blind_doc["blocks"] = [_strip_passage_block(b) for b in data["blocks"]]

    elif resolved == "lessons":
        blind_steps = []
        for step in data["steps"]:
            bq, m = _strip_lesson_question(step["question"])
            manifest_items[bq["id"]] = m
            bstep: dict[str, Any] = {
                "kind": step["kind"],
                "title": step["title"],
                "teach": list(step["teach"]),
                "question": bq,
            }
            if "worked_example" in step:
                bstep["worked_example"] = list(step["worked_example"])
            pic = step.get("picture")
            # Pictures with after_answer=True are allowed to reveal the answer, so strip them.
            if isinstance(pic, dict) and pic.get("after_answer") is False:
                bstep["picture"] = {
                    "name": pic["name"],
                    "alt": pic["alt"],
                    "after_answer": False,
                }
            blind_steps.append(bstep)

        blind_transfer = []
        for item in data["transfer"]:
            bq, m = _strip_lesson_question(item["question"])
            manifest_items[bq["id"]] = m
            blind_transfer.append({"question": bq})

        blind_doc = {
            "schema_version": data.get("schema_version", 1),
            "blind_mode": True,
            "kind": "lessons",
            "id": data["id"],
            "category": data["category"],
            "topic": data["topic"],
            "title": data["title"],
            "goal": data["goal"],
            "steps": blind_steps,
            "transfer": blind_transfer,
        }
        if "conventions" in data:
            blind_doc["conventions"] = list(data["conventions"])

    else:
        raise ValueError(f"Unsupported content kind: {resolved!r}")

    assert_no_blind_leaks(blind_doc)
    return blind_doc, manifest_items, resolved


def run_strip_blind(
    input_path: Path,
    output_path: Path,
    manifest_path: Path | None = None,
    kind: str = "auto",
    no_passage: bool = False,
) -> dict[str, Any]:
    """Strip input file (or directory of JSON files) and atomically write blind output + manifest."""
    input_path = Path(input_path)
    output_path = Path(output_path)
    if manifest_path is None:
        manifest_path = output_path.with_name(f"{output_path.stem}.manifest.json")
    else:
        manifest_path = Path(manifest_path)

    if input_path.is_dir():
        files = sorted(input_path.glob("*.json"))
        if not files:
            raise ValueError(f"No JSON files found in {input_path}")
        bundle_docs: dict[str, Any] = {}
        all_items: dict[str, dict[str, Any]] = {}
        resolved_kinds: set[str] = set()
        source_hashes: dict[str, str] = {}
        for fp in files:
            raw = strict_load_json(fp)
            bdoc, items, rkind = strip_blind_document(raw, kind=kind, no_passage=no_passage)
            resolved_kinds.add(rkind)
            bundle_docs[fp.name] = bdoc
            source_hashes[fp.name] = sha256_file(fp)
            for item_id, entry in items.items():
                if item_id in all_items:
                    raise ValueError(f"Duplicate item ID {item_id!r} across files in {input_path}")
                all_items[item_id] = entry
        resolved_kind = next(iter(resolved_kinds)) if len(resolved_kinds) == 1 else "mixed"
        blind_payload: dict[str, Any] = {
            "schema_version": 1,
            "blind_mode": True,
            "kind": resolved_kind,
            "no_passage": bool(no_passage),
            "files": bundle_docs,
        }
        assert_no_blind_leaks(blind_payload)
        source_sha = sha256_text(json.dumps(source_hashes, sort_keys=True))
    else:
        raw = strict_load_json(input_path)
        blind_payload, all_items, resolved_kind = strip_blind_document(
            raw, kind=kind, no_passage=no_passage
        )
        source_sha = sha256_file(input_path)

    # Atomic write of blind output FIRST before writing manifest.
    atomic_write_json(output_path, blind_payload)
    blind_sha = sha256_file(output_path)

    manifest: dict[str, Any] = {
        "schema_version": 1,
        "kind": resolved_kind,
        "source_path": str(input_path.resolve()),
        "source_sha256": source_sha,
        "blind_output_path": str(output_path.resolve()),
        "blind_sha256": blind_sha,
        "no_passage": bool(no_passage),
        "item_count": len(all_items),
        "items": all_items,
    }
    atomic_write_json(manifest_path, manifest)
    return {
        "kind": resolved_kind,
        "item_count": len(all_items),
        "output_path": str(output_path),
        "manifest_path": str(manifest_path),
        "no_passage": bool(no_passage),
        "blind_sha256": blind_sha,
    }


# ---------------------------------------------------------------------------
# Subcommand 2: compare-blind
# ---------------------------------------------------------------------------


def _normalize_answer_value(val: Any) -> str:
    if isinstance(val, dict) and "answer" in val:
        val = val["answer"]
    return str(val).strip()


def load_answers_file(path: Path) -> tuple[str, dict[str, str]]:
    """Load `{id: answer}` or `{"model": ..., "answers": {id: answer}}`."""
    raw = strict_load_json(path)
    if not isinstance(raw, dict):
        raise ValueError(f"Answers file {path} must contain a JSON object")
    if isinstance(raw.get("answers"), dict):
        model_name = str(raw.get("model") or raw.get("reviewer") or path.stem)
        answers_obj = raw["answers"]
    else:
        model_name = path.stem
        answers_obj = raw
    answers = {str(k): _normalize_answer_value(v) for k, v in answers_obj.items()}
    return model_name, answers


def _canonical_answer(kind: str, item: dict[str, Any], given: str) -> str:
    if kind == "cards" or ("answer" in item and "key" not in item):
        return fold_text(given)
    cleaned = given.strip().lower()
    if len(cleaned) == 3 and cleaned.startswith("(") and cleaned.endswith(")"):
        cleaned = cleaned[1]
    return cleaned


def _answer_matches(kind: str, item: dict[str, Any], given: str) -> bool:
    norm_given = _canonical_answer(kind, item, given)
    if kind == "cards" or ("answer" in item and "key" not in item):
        accepted = item.get("accepted_answers")
        if accepted:
            return norm_given in {fold_text(a) for a in accepted}
        return norm_given == fold_text(item["answer"])
    return norm_given == str(item["key"]).strip().lower()


def _expected_answer_display(kind: str, item: dict[str, Any]) -> Any:
    if kind == "cards" or ("answer" in item and "key" not in item):
        if item.get("accepted_answers"):
            return item["accepted_answers"]
        return item["answer"]
    return item["key"]


def _unique_model_names(paths: list[Path]) -> list[tuple[str, dict[str, str], Path]]:
    loaded: list[tuple[str, dict[str, str], Path]] = []
    seen: Counter[str] = Counter()
    for p in paths:
        name, answers = load_answers_file(p)
        seen[name] += 1
        unique_name = name if seen[name] == 1 else f"{name}#{seen[name]}"
        loaded.append((unique_name, answers, p))
    return loaded


def compare_blind(
    manifest_path: Path,
    answer_paths: list[Path],
    no_passage_paths: list[Path] | None = None,
    output_path: Path | None = None,
) -> dict[str, Any]:
    """Compare one or more blind answer sets against a sealed manifest."""
    manifest = strict_load_json(manifest_path)
    items: dict[str, dict[str, Any]] = manifest["items"]
    kind = str(manifest.get("kind", "questions"))
    total_items = len(items)

    models = _unique_model_names(answer_paths)
    per_model: list[dict[str, Any]] = []

    for model_name, answers, source_file in models:
        correct = 0
        incorrect = 0
        missing = 0
        unknown_ids = sorted(set(answers.keys()) - set(items.keys()))
        for item_id, item in items.items():
            if item_id not in answers:
                missing += 1
            elif _answer_matches(kind, item, answers[item_id]):
                correct += 1
            else:
                incorrect += 1
        rate = (correct / total_items) if total_items else 1.0
        per_model.append(
            {
                "model": model_name,
                "source_file": str(source_file),
                "answered": total_items - missing,
                "correct": correct,
                "incorrect": incorrect,
                "missing": missing,
                "unknown_ids": unknown_ids,
                "agreement_rate": round(rate, 4),
            }
        )

    disagreements: list[dict[str, Any]] = []
    unanimous_correct = 0
    inter_model_agree = 0

    for item_id, item in items.items():
        model_answers: dict[str, str | None] = {}
        disagreed_models: list[str] = []
        missing_models: list[str] = []
        normalized_for_consensus: set[str] = set()

        for model_name, answers, _ in models:
            if item_id not in answers:
                model_answers[model_name] = None
                missing_models.append(model_name)
                disagreed_models.append(model_name)
            else:
                ans = answers[item_id]
                model_answers[model_name] = ans
                normalized_for_consensus.add(_canonical_answer(kind, item, ans))
                if not _answer_matches(kind, item, ans):
                    disagreed_models.append(model_name)

        if not disagreed_models:
            unanimous_correct += 1
        else:
            entry: dict[str, Any] = {
                "id": item_id,
                "expected": _expected_answer_display(kind, item),
                "answers": model_answers,
                "disagreed_models": disagreed_models,
            }
            if missing_models:
                entry["missing_models"] = missing_models
            if "needs_passage" in item:
                entry["needs_passage"] = item["needs_passage"]
            disagreements.append(entry)

        if len(models) >= 2 and not missing_models and len(normalized_for_consensus) == 1:
            inter_model_agree += 1

    exact_agreement_rate = (unanimous_correct / total_items) if total_items else 1.0
    report: dict[str, Any] = {
        "schema_version": 1,
        "manifest_path": str(manifest_path),
        "kind": kind,
        "no_passage_manifest": bool(manifest.get("no_passage", False)),
        "total_items": total_items,
        "models_compared": len(models),
        "unanimous_correct": unanimous_correct,
        "exact_agreement_rate": round(exact_agreement_rate, 4),
        "per_model": per_model,
        "disagreements": disagreements,
    }
    if len(models) >= 2:
        report["inter_model_agreement_rate"] = round(
            (inter_model_agree / total_items) if total_items else 1.0, 4
        )

    # No-passage analysis: either explicit --no-passage answer files or a no-passage manifest.
    np_sources: list[tuple[str, dict[str, str], Path]] = []
    if no_passage_paths:
        np_sources = _unique_model_names(no_passage_paths)
    elif manifest.get("no_passage"):
        np_sources = models

    if np_sources:
        answerable_without_passage: list[dict[str, Any]] = []
        flagged_leaks: list[dict[str, Any]] = []
        needs_passage_ids = [
            iid for iid, it in items.items() if it.get("needs_passage") is True
        ]
        np_model_stats: list[dict[str, Any]] = []

        for model_name, answers, source_file in np_sources:
            correct_all = sum(
                1
                for iid, it in items.items()
                if iid in answers and _answer_matches(kind, it, answers[iid])
            )
            correct_needs_passage = sum(
                1
                for iid in needs_passage_ids
                if iid in answers and _answer_matches(kind, items[iid], answers[iid])
            )
            np_model_stats.append(
                {
                    "model": model_name,
                    "source_file": str(source_file),
                    "correct_without_passage": correct_all,
                    "accuracy_without_passage": round(
                        (correct_all / total_items) if total_items else 0.0, 4
                    ),
                    "needs_passage_solved": correct_needs_passage,
                    "needs_passage_total": len(needs_passage_ids),
                }
            )

        for item_id, item in items.items():
            solved_by = [
                model_name
                for model_name, answers, _ in np_sources
                if item_id in answers and _answer_matches(kind, item, answers[item_id])
            ]
            if solved_by:
                needs_p = item.get("needs_passage")
                rec = {
                    "id": item_id,
                    "expected": _expected_answer_display(kind, item),
                    "needs_passage": needs_p,
                    "solved_by": solved_by,
                    "flagged": needs_p is True,
                }
                answerable_without_passage.append(rec)
                if needs_p is True:
                    flagged_leaks.append(rec)

        report["no_passage_analysis"] = {
            "total_items": total_items,
            "needs_passage_count": len(needs_passage_ids),
            "answerable_without_passage_count": len(answerable_without_passage),
            "flagged_needs_passage_count": len(flagged_leaks),
            "per_model": np_model_stats,
            "answerable_without_passage": answerable_without_passage,
            "flagged_needs_passage_leaks": flagged_leaks,
        }

    if output_path is not None:
        atomic_write_json(output_path, report)

    return report


# ---------------------------------------------------------------------------
# Subcommand 3: check-balance
# ---------------------------------------------------------------------------


def _parse_number_str(raw: str) -> float:
    return float(raw.replace("−", "-").replace("–", "-").replace(",", ""))


def _parse_exponent(exp1: str | None, exp2: str | None, exp3: str | None = None) -> int:
    raw = exp1 or exp3 or (exp2.translate(SUPERSCRIPT_MAP) if exp2 else "0")
    return int(raw.replace("−", "-"))


def parse_numeric_option(text: str) -> tuple[str, float, str] | None:
    """Parse an option string into `(prefix, numeric_value, suffix)` if numeric, else None."""
    s = " ".join(str(text).strip().split())
    if not s:
        return None

    m = _SCI_RE.fullmatch(s)
    if m:
        mantissa = _parse_number_str(m.group("mantissa"))
        exp = _parse_exponent(m.group("exp1"), m.group("exp2"), m.group("exp3"))
        val = mantissa * (10.0**exp)
        return (m.group("prefix").strip(), val, m.group("suffix").strip())

    m = _POW10_RE.fullmatch(s)
    if m:
        sign = -1.0 if m.group("sign") in ("-", "−") else 1.0
        exp = _parse_exponent(m.group("exp1"), m.group("exp2"))
        val = sign * (10.0**exp)
        return (m.group("prefix").strip(), val, m.group("suffix").strip())

    m = _FRAC_RE.fullmatch(s)
    if m:
        num = _parse_number_str(m.group("num"))
        den = _parse_number_str(m.group("den"))
        if den != 0:
            return (m.group("prefix").strip(), num / den, m.group("suffix").strip())

    m = _RANGE_RE.fullmatch(s)
    if m:
        lo = _parse_number_str(m.group("lo"))
        hi = _parse_number_str(m.group("hi"))
        if lo <= hi:
            return (m.group("prefix").strip(), lo, m.group("suffix").strip())

    m = _ORDINAL_RE.fullmatch(s)
    if m:
        return ("__ordinal__", float(m.group(1)), m.group(2).strip().lower())

    m = _PLAIN_NUM_RE.fullmatch(s)
    if m:
        suffix = m.group("suffix").strip()
        # Reject long prose sentences that merely start with a number (e.g., "2 ATP are produced during glycolysis").
        if len(suffix.split()) <= 3:
            val = _parse_number_str(m.group("num"))
            return (m.group("prefix").strip(), val, suffix)

    # Simple Roman-numeral options like "I only", "II only", "III only", "IV only".
    parts = s.lower().split()
    if len(parts) <= 2 and parts[0] in _ROMAN_ONLY_MAP:
        suffix = " ".join(parts[1:])
        return ("__roman__", float(_ROMAN_ONLY_MAP[parts[0]]), suffix)

    return None


def is_ordered_numeric_options(options: dict[str, str]) -> bool:
    """Return True if options a..d are ordered numeric/ordinal choices sharing a unit/format."""
    if not isinstance(options, dict) or sorted(options.keys()) != list(LETTERS):
        return False
    parsed = [parse_numeric_option(options[letter]) for letter in LETTERS]
    if any(p is None for p in parsed):
        return False
    prefixes = {p[0] for p in parsed if p is not None}
    suffixes = {p[2] for p in parsed if p is not None}
    if len(prefixes) != 1 or len(suffixes) != 1:
        return False
    values = [p[1] for p in parsed if p is not None]
    ascending = all(a <= b for a, b in zip(values, values[1:])) and values[0] < values[-1]
    descending = all(a >= b for a, b in zip(values, values[1:])) and values[0] > values[-1]
    return ascending or descending


def remap_letter_references(text: str, old_to_new: dict[str, str]) -> str:
    """Single-pass remap of explicit option-letter references in text without clobbering."""
    if not text or all(k == v for k, v in old_to_new.items()):
        return text

    def _map_letter(ch: str) -> str:
        mapped = old_to_new.get(ch.lower(), ch.lower())
        return mapped.upper() if ch.isupper() else mapped

    def _replace_explicit(match: re.Match[str]) -> str:
        return f"{match.group(1)}{_map_letter(match.group(2))}{match.group(3)}"

    def _replace_label_is(match: re.Match[str]) -> str:
        return f"{match.group(1)}{_map_letter(match.group(2))}"

    def _replace_single_verdict(match: re.Match[str]) -> str:
        return (
            f"{match.group(1)}{match.group(2)}"
            f"{_map_letter(match.group(3))}"
            f"{match.group(4)}{match.group(5)}"
        )

    def _replace_multi_verdict(match: re.Match[str]) -> str:
        letters_span = re.sub(
            r"(\(?)([A-D])(\)?)",
            lambda m: f"{m.group(1)}{_map_letter(m.group(2))}{m.group(3)}",
            match.group(2),
        )
        return f"{match.group(1)}{letters_span}{match.group(3)}{match.group(4)}"

    out = _EXPLICIT_LABEL_RE.sub(_replace_explicit, text)
    out = _LABEL_IS_RE.sub(_replace_label_is, out)
    out = _SINGLE_VERDICT_RE.sub(_replace_single_verdict, out)
    out = _MULTI_VERDICT_RE.sub(_replace_multi_verdict, out)
    return out


def _extract_mc_questions(data: dict[str, Any], kind: str) -> list[dict[str, Any]]:
    if kind in ("questions", "passages"):
        return list(data["questions"])
    if kind == "lessons":
        return [s["question"] for s in data["steps"]] + [
            t["question"] for t in data["transfer"]
        ]
    return []


def analyze_key_sequence(
    keys: list[str],
    kind: str = "questions",
    max_skew: float = 0.40,
) -> dict[str, Any]:
    """Analyze letter counts, skew, runs, and cycling patterns for a sequence of MC keys."""
    n = len(keys)
    counts = {letter: 0 for letter in LETTERS}
    for k in keys:
        lk = k.lower()
        if lk in counts:
            counts[lk] += 1
    percentages = {
        letter: round((counts[letter] / n) if n else 0.0, 4) for letter in LETTERS
    }
    expected = n / 4.0 if n else 0.0
    chi2 = (
        round(sum(((counts[letter] - expected) ** 2) / expected for letter in LETTERS), 3)
        if expected > 0
        else 0.0
    )

    issues: list[dict[str, Any]] = []

    # 1. Skew checks
    if n >= 12:
        top_letter, top_count = max(counts.items(), key=lambda kv: kv[1])
        if top_count / n > max_skew:
            issues.append(
                {
                    "type": "severe_skew",
                    "detail": (
                        f"Letter '{top_letter}' accounts for {top_count}/{n} "
                        f"({top_count / n:.1%}), exceeding {max_skew:.0%} threshold"
                    ),
                }
            )
        missing_letters = [letter for letter in LETTERS if counts[letter] == 0]
        if missing_letters:
            issues.append(
                {
                    "type": "missing_letter",
                    "detail": f"Unused answer letter(s) across {n} items: {', '.join(missing_letters)}",
                }
            )
    elif n >= 4:
        top_letter, top_count = max(counts.items(), key=lambda kv: kv[1])
        used_letters = sum(1 for c in counts.values() if c > 0)
        if kind == "lessons":
            if top_count > 3 or used_letters < 3:
                issues.append(
                    {
                        "type": "severe_skew",
                        "detail": (
                            f"Lesson answer distribution is skewed: {counts} "
                            f"(max={top_count}, distinct={used_letters})"
                        ),
                    }
                )
        elif top_count > n / 2:
            issues.append(
                {
                    "type": "severe_skew",
                    "detail": f"Over half of answers ({top_count}/{n}) are '{top_letter}'",
                }
            )

    # 2. Same-letter consecutive runs
    run_limit = 3 if kind == "lessons" else 4
    i = 0
    while i < n:
        j = i + 1
        while j < n and keys[j] == keys[i]:
            j += 1
        run_len = j - i
        if run_len >= run_limit:
            issues.append(
                {
                    "type": "same_letter_run",
                    "detail": f"Letter '{keys[i]}' repeats {run_len} times in a row at index {i}..{j - 1}",
                }
            )
        i = j

    # 3. Periodic cycling patterns (period 2, 3, 4)
    found_cycle_spans: list[tuple[int, int]] = []
    for period in (2, 3, 4):
        min_len = max(6, period * 2)
        if n < min_len:
            continue
        start = 0
        while start <= n - min_len:
            end = start + period
            while end < n and keys[end] == keys[end - period]:
                end += 1
            span_len = end - start
            if span_len >= min_len:
                cycle = keys[start : start + period]
                # Ignore trivial constant run (already reported as same_letter_run)
                # and ignore period-4 that is actually period-2.
                is_constant = len(set(cycle)) == 1
                is_period2_dup = period == 4 and cycle[:2] == cycle[2:]
                if not is_constant and not is_period2_dup:
                    if not any(s <= start and end <= e for s, e in found_cycle_spans):
                        found_cycle_spans.append((start, end))
                        issues.append(
                            {
                                "type": "repeating_cycle",
                                "detail": (
                                    f"Repeating period-{period} cycle ({','.join(cycle)}) "
                                    f"for {span_len} items at index {start}..{end - 1}"
                                ),
                            }
                        )
                start = end
            else:
                start += 1

    # 4. Sequential stepping (a,b,c,d or d,c,b,a)
    for step_dir, label in ((1, "ascending a->b->c->d"), (-1, "descending d->c->b->a")):
        idx = 0
        while idx < n:
            end = idx + 1
            while (
                end < n
                and keys[end] in LETTER_INDEX
                and keys[end - 1] in LETTER_INDEX
                and (LETTER_INDEX[keys[end]] - LETTER_INDEX[keys[end - 1]]) % 4 == step_dir % 4
            ):
                end += 1
            run_len = end - idx
            # Flag exact 4-item full-file abcd/dcba, or >=5 consecutive cyclic steps in longer sequences.
            is_full_exact_four = (
                run_len == 4
                and n == 4
                and ("".join(keys[idx:end]) in ("abcd", "dcba"))
            )
            if run_len >= 5 or is_full_exact_four:
                if not any(s <= idx and end <= e for s, e in found_cycle_spans):
                    issues.append(
                        {
                            "type": "sequential_cycle",
                            "detail": (
                                f"Predictable {label} sequence of length {run_len} "
                                f"({','.join(keys[idx:end])}) at index {idx}..{end - 1}"
                            ),
                        }
                    )
            idx = end

    return {
        "total": n,
        "counts": counts,
        "percentages": percentages,
        "chi2": chi2,
        "sequence": "".join(keys),
        "issues": issues,
    }


def _plan_balanced_keys(
    total: int,
    locked: dict[int, str],
    rng: random.Random,
    kind: str,
) -> list[str]:
    """Deterministically plan a balanced, pattern-free key sequence respecting locked positions."""
    if total == 0:
        return []
    unlocked_indices = [i for i in range(total) if i not in locked]
    if not unlocked_indices:
        return [locked[i] for i in range(total)]

    # Compute target counts across all items as evenly as possible.
    base, rem = divmod(total, 4)
    letter_order = list(LETTERS)
    rng.shuffle(letter_order)
    target_counts = {
        letter: base + (1 if idx < rem else 0)
        for idx, letter in enumerate(letter_order)
    }

    locked_counts = Counter(locked.values())
    remaining_needed: dict[str, int] = {}
    for letter in LETTERS:
        remaining_needed[letter] = max(0, target_counts[letter] - locked_counts[letter])

    # Rebalance remaining pool so sum equals len(unlocked_indices).
    pool_sum = sum(remaining_needed.values())
    while pool_sum > len(unlocked_indices):
        heaviest = max(LETTERS, key=lambda l: (remaining_needed[l], rng.random()))
        remaining_needed[heaviest] -= 1
        pool_sum -= 1
    while pool_sum < len(unlocked_indices):
        lightest = min(
            LETTERS,
            key=lambda l: (locked_counts[l] + remaining_needed[l], rng.random()),
        )
        remaining_needed[lightest] += 1
        pool_sum += 1

    pool: list[str] = []
    for letter in LETTERS:
        pool.extend([letter] * remaining_needed[letter])

    # Try deterministic shuffles to find a sequence with zero balance/pattern issues.
    best_seq: list[str] | None = None
    best_score = math.inf
    attempts = 80
    for _ in range(attempts):
        candidate_pool = list(pool)
        rng.shuffle(candidate_pool)
        seq = [""] * total
        for idx, letter in locked.items():
            seq[idx] = letter
        for idx, letter in zip(unlocked_indices, candidate_pool):
            seq[idx] = letter
        analysis = analyze_key_sequence(seq, kind=kind)
        score = len(analysis["issues"])
        if score == 0:
            return seq
        if score < best_score:
            best_score = score
            best_seq = seq
    assert best_seq is not None
    return best_seq


def _apply_option_permutation(
    question: dict[str, Any],
    old_to_new: dict[str, str],
) -> None:
    """Permute options, key, replies (if present), and letter references in sync."""
    new_to_old = {new_l: old_l for old_l, new_l in old_to_new.items()}
    old_options = question["options"]
    question["options"] = {
        letter: old_options[new_to_old[letter]] for letter in LETTERS
    }
    question["key"] = old_to_new[question["key"].lower()]

    if "replies" in question and isinstance(question["replies"], dict):
        old_replies = question["replies"]
        question["replies"] = {
            letter: remap_letter_references(old_replies[new_to_old[letter]], old_to_new)
            for letter in LETTERS
        }

    for field in ("prompt", "hint", "explanation"):
        if field in question and isinstance(question[field], str):
            question[field] = remap_letter_references(question[field], old_to_new)


def fix_file_balance(
    data: dict[str, Any],
    kind: str,
    seed: int,
) -> tuple[dict[str, Any], int, int]:
    """Deterministically shuffle non-numeric MC questions to balance keys and break patterns.

    Returns `(updated_data, shuffled_count, skipped_numeric_count)`.
    """
    updated = copy.deepcopy(data)
    questions = _extract_mc_questions(updated, kind)
    rng = random.Random(seed)

    locked: dict[int, str] = {}
    for idx, q in enumerate(questions):
        if is_ordered_numeric_options(q["options"]):
            locked[idx] = q["key"].lower()

    target_keys = _plan_balanced_keys(len(questions), locked, rng, kind=kind)
    shuffled_count = 0
    for idx, q in enumerate(questions):
        if idx in locked:
            continue
        orig_key = q["key"].lower()
        target_key = target_keys[idx]
        other_old = [l for l in LETTERS if l != orig_key]
        other_new = [l for l in LETTERS if l != target_key]
        rng.shuffle(other_new)
        old_to_new = {orig_key: target_key}
        for o, n_l in zip(other_old, other_new):
            old_to_new[o] = n_l
        _apply_option_permutation(q, old_to_new)
        shuffled_count += 1

    return updated, shuffled_count, len(locked)


def _expand_json_paths(input_paths: list[Path]) -> list[Path]:
    expanded: list[Path] = []
    for p in input_paths:
        if p.is_dir():
            expanded.extend(sorted(p.glob("*.json")))
        else:
            expanded.append(p)
    return expanded


def run_check_balance(
    input_paths: list[Path],
    fix: bool = False,
    seed: int = 42,
    max_skew: float = 0.40,
    output_path: Path | None = None,
) -> dict[str, Any]:
    """Check (and optionally fix) MC answer-letter balance across files."""
    files = _expand_json_paths(input_paths)
    if not files:
        raise ValueError("No JSON files provided to check-balance")

    file_reports: list[dict[str, Any]] = []
    all_keys: list[str] = []
    total_issues = 0
    total_shuffled = 0
    total_skipped_numeric = 0

    for file_idx, fp in enumerate(files):
        data = strict_load_json(fp)
        kind = detect_kind(data)
        if kind == "cards":
            file_reports.append(
                {
                    "path": str(fp),
                    "kind": "cards",
                    "skipped": True,
                    "reason": "cards do not have A/B/C/D options",
                    "issues": [],
                }
            )
            continue

        questions = _extract_mc_questions(data, kind)
        before_keys = [q["key"].lower() for q in questions]
        before_analysis = analyze_key_sequence(before_keys, kind=kind, max_skew=max_skew)

        entry: dict[str, Any] = {
            "path": str(fp),
            "kind": kind,
            "question_count": len(questions),
            "numeric_ordered_count": sum(
                1 for q in questions if is_ordered_numeric_options(q["options"])
            ),
            "before": before_analysis,
        }

        if fix:
            # Derive a per-file deterministic seed from the user seed and file index/name.
            file_seed = int(
                hashlib.sha256(f"{seed}:{file_idx}:{fp.name}".encode("utf-8")).hexdigest()[:8],
                16,
            )
            updated, shuffled, skipped_num = fix_file_balance(data, kind, seed=file_seed)
            atomic_write_json(fp, updated)
            after_questions = _extract_mc_questions(updated, kind)
            after_keys = [q["key"].lower() for q in after_questions]
            after_analysis = analyze_key_sequence(after_keys, kind=kind, max_skew=max_skew)
            entry["fixed"] = True
            entry["shuffled_count"] = shuffled
            entry["skipped_numeric_count"] = skipped_num
            entry["after"] = after_analysis
            entry["issues"] = after_analysis["issues"]
            all_keys.extend(after_keys)
            total_shuffled += shuffled
            total_skipped_numeric += skipped_num
        else:
            entry["fixed"] = False
            entry["issues"] = before_analysis["issues"]
            all_keys.extend(before_keys)

        total_issues += len(entry["issues"])
        file_reports.append(entry)

    aggregate = analyze_key_sequence(all_keys, kind="questions", max_skew=max_skew)
    # Include aggregate skew issues when multiple files are checked together.
    aggregate_issues = [
        iss for iss in aggregate["issues"] if iss["type"] in ("severe_skew", "missing_letter")
    ]
    if len(files) > 1:
        total_issues += len(aggregate_issues)

    report: dict[str, Any] = {
        "schema_version": 1,
        "fix_applied": fix,
        "seed": seed if fix else None,
        "max_skew": max_skew,
        "files_checked": len(file_reports),
        "total_questions": len(all_keys),
        "total_shuffled": total_shuffled,
        "total_skipped_numeric": total_skipped_numeric,
        "total_issues": total_issues,
        "aggregate": {
            "counts": aggregate["counts"],
            "percentages": aggregate["percentages"],
            "chi2": aggregate["chi2"],
            "issues": aggregate_issues if len(files) > 1 else [],
        },
        "files": file_reports,
    }

    if output_path is not None:
        atomic_write_json(output_path, report)

    return report


# ---------------------------------------------------------------------------
# Subcommand 4: merge-verdicts
# ---------------------------------------------------------------------------


def _load_verdict_findings(path: Path) -> tuple[str, list[dict[str, Any]]]:
    raw = strict_load_json(path)
    default_reviewer = path.stem

    if isinstance(raw, list):
        findings = raw
        reviewer = default_reviewer
    elif isinstance(raw, dict):
        reviewer = str(
            raw.get("reviewer")
            or raw.get("checker")
            or raw.get("model")
            or default_reviewer
        )
        findings = None
        for key in ("findings", "issues", "verdicts", "items"):
            if isinstance(raw.get(key), list):
                findings = raw[key]
                break
        if findings is None:
            raise ValueError(
                f"Verdict file {path} must be a list or contain a 'findings'/'issues'/'verdicts' list"
            )
    else:
        raise ValueError(f"Verdict file {path} must contain a JSON array or object")

    normalized: list[dict[str, Any]] = []
    for idx, f in enumerate(findings):
        if not isinstance(f, dict):
            raise ValueError(f"Finding #{idx} in {path} is not a JSON object")
        item_id = str(f.get("item_id") or f.get("id") or "").strip()
        issue_type = str(
            f.get("issue_type") or f.get("type") or f.get("category") or ""
        ).strip().lower()
        if not item_id or not issue_type:
            raise ValueError(
                f"Finding #{idx} in {path} must specify both item_id and issue_type"
            )
        severity = str(f.get("severity") or "minor").strip().lower()
        summary = str(
            f.get("summary")
            or f.get("description")
            or f.get("message")
            or f.get("detail")
            or ""
        ).strip()
        suggested_fix = str(
            f.get("suggested_fix") or f.get("fix") or f.get("recommendation") or ""
        ).strip()
        entry_reviewer = str(f.get("reviewer") or f.get("checker") or reviewer).strip()
        normalized.append(
            {
                "item_id": item_id,
                "issue_type": issue_type,
                "severity": severity,
                "summary": summary,
                "suggested_fix": suggested_fix,
                "reviewer": entry_reviewer,
            }
        )
    return reviewer, normalized


def merge_verdicts(verdict_paths: list[Path], output_path: Path) -> dict[str, Any]:
    """Merge, deduplicate by (item_id, issue_type), and sort findings by severity."""
    if not verdict_paths:
        raise ValueError("At least one verdict JSON file is required")

    sources: list[dict[str, Any]] = []
    grouped: dict[tuple[str, str], list[dict[str, Any]]] = {}
    total_raw = 0

    for vp in verdict_paths:
        reviewer, findings = _load_verdict_findings(vp)
        sources.append(
            {"path": str(vp), "reviewer": reviewer, "finding_count": len(findings)}
        )
        total_raw += len(findings)
        for finding in findings:
            key = (finding["item_id"], finding["issue_type"])
            grouped.setdefault(key, []).append(finding)

    merged_entries: list[dict[str, Any]] = []
    for (item_id, issue_type), group in grouped.items():
        # Sort group entries by severity rank then reviewer name for determinism.
        group_sorted = sorted(
            group,
            key=lambda g: (SEVERITY_RANK.get(g["severity"], 99), g["reviewer"], g["summary"]),
        )
        top_severity = group_sorted[0]["severity"]
        reviewers = sorted({g["reviewer"] for g in group_sorted})
        unique_summaries: list[str] = []
        unique_fixes: list[str] = []
        for g in group_sorted:
            if g["summary"] and g["summary"] not in unique_summaries:
                unique_summaries.append(g["summary"])
            if g["suggested_fix"] and g["suggested_fix"] not in unique_fixes:
                unique_fixes.append(g["suggested_fix"])

        details = [
            {
                "reviewer": g["reviewer"],
                "severity": g["severity"],
                "summary": g["summary"],
                **({"suggested_fix": g["suggested_fix"]} if g["suggested_fix"] else {}),
            }
            for g in group_sorted
        ]

        entry: dict[str, Any] = {
            "item_id": item_id,
            "issue_type": issue_type,
            "severity": top_severity,
            "reviewers": reviewers,
            "agreement_count": len(reviewers),
            "summary": unique_summaries[0] if unique_summaries else "",
            "suggested_fix": unique_fixes[0] if unique_fixes else "",
            "details": details,
            "done": False,
        }
        if len(unique_summaries) > 1:
            entry["all_summaries"] = unique_summaries
        if len(unique_fixes) > 1:
            entry["all_suggested_fixes"] = unique_fixes
        merged_entries.append(entry)

    merged_entries.sort(
        key=lambda e: (
            SEVERITY_RANK.get(e["severity"], 99),
            -e["agreement_count"],
            e["item_id"],
            e["issue_type"],
        )
    )
    for rank, entry in enumerate(merged_entries, 1):
        entry["rank"] = rank

    counts_by_severity = {sev: 0 for sev in SEVERITY_RANK}
    for entry in merged_entries:
        sev = entry["severity"]
        counts_by_severity[sev] = counts_by_severity.get(sev, 0) + 1

    payload: dict[str, Any] = {
        "schema_version": 1,
        "sources": sources,
        "total_raw_findings": total_raw,
        "total_merged_findings": len(merged_entries),
        "duplicates_merged": total_raw - len(merged_entries),
        "counts_by_severity": counts_by_severity,
        "checklist": merged_entries,
    }
    atomic_write_json(output_path, payload)
    return payload


# ---------------------------------------------------------------------------
# Subcommand 5: run-checks
# ---------------------------------------------------------------------------


def _script_supports_self_test(script_path: Path) -> bool:
    try:
        text = script_path.read_text(encoding="utf-8")
    except OSError:
        return False
    return "--self-test" in text


def _script_requires_external_args(script_path: Path) -> bool:
    """Detect validators that require explicit external CLI flags when not in --self-test."""
    try:
        text = script_path.read_text(encoding="utf-8")
    except OSError:
        return False
    return "--library" in text and "--evidence" in text and ".error(" in text


def _run_single_check(task: tuple[str, list[str], str]) -> dict[str, Any]:
    """Top-level picklable worker for ProcessPoolExecutor."""
    script_str, extra_args, cwd_str = task
    script_path = Path(script_str)
    cmd = [sys.executable, str(script_path), *extra_args]
    t0 = time.perf_counter()
    proc = subprocess.run(
        cmd,
        cwd=cwd_str,
        capture_output=True,
        text=True,
    )
    elapsed = time.perf_counter() - t0
    stdout = proc.stdout.strip()
    stderr = proc.stderr.strip()
    combined_lines = [line.strip() for line in (stdout + "\n" + stderr).splitlines() if line.strip()]
    detail = combined_lines[-1] if combined_lines else ""
    return {
        "name": script_path.name,
        "args": extra_args,
        "status": "PASS" if proc.returncode == 0 else "FAIL",
        "returncode": proc.returncode,
        "elapsed": elapsed,
        "detail": detail,
        "stdout": stdout,
        "stderr": stderr,
    }


def run_checks(
    fixtures_dir: Path | None = None,
    self_test: bool = False,
    workers: int | None = None,
    cwd: Path | None = None,
) -> dict[str, Any]:
    """Run all fixtures/check_*.py validators in parallel and collect timings/results."""
    fixtures_path = Path(fixtures_dir) if fixtures_dir is not None else (REPO_ROOT / "fixtures")
    run_cwd = Path(cwd) if cwd is not None else REPO_ROOT
    scripts = sorted(fixtures_path.glob("check_*.py"))
    if not scripts:
        raise ValueError(f"No check_*.py scripts found in {fixtures_path}")

    tasks: list[tuple[str, list[str], str]] = []
    skipped: list[dict[str, Any]] = []

    for script in scripts:
        if self_test:
            if _script_supports_self_test(script):
                tasks.append((str(script), ["--self-test"], str(run_cwd)))
            else:
                skipped.append(
                    {
                        "name": script.name,
                        "args": ["--self-test"],
                        "status": "SKIP",
                        "returncode": 0,
                        "elapsed": 0.0,
                        "detail": "no --self-test mode",
                        "stdout": "",
                        "stderr": "",
                    }
                )
        else:
            if _script_requires_external_args(script):
                skipped.append(
                    {
                        "name": script.name,
                        "args": [],
                        "status": "SKIP",
                        "returncode": 0,
                        "elapsed": 0.0,
                        "detail": "requires --library/--evidence/--items (run with --self-test)",
                        "stdout": "",
                        "stderr": "",
                    }
                )
            else:
                tasks.append((str(script), [], str(run_cwd)))

    wall_start = time.perf_counter()
    results: list[dict[str, Any]] = list(skipped)

    if tasks:
        max_workers = workers or min(len(tasks), os.cpu_count() or 4)
        with concurrent.futures.ProcessPoolExecutor(max_workers=max_workers) as executor:
            futures = [executor.submit(_run_single_check, task) for task in tasks]
            for fut in concurrent.futures.as_completed(futures):
                results.append(fut.result())

    wall_elapsed = time.perf_counter() - wall_start
    results.sort(key=lambda r: r["name"])

    passed = sum(1 for r in results if r["status"] == "PASS")
    failed = sum(1 for r in results if r["status"] == "FAIL")
    skip_count = sum(1 for r in results if r["status"] == "SKIP")
    cpu_sum = sum(r["elapsed"] for r in results)

    return {
        "self_test": self_test,
        "fixtures_dir": str(fixtures_path),
        "passed": passed,
        "failed": failed,
        "skipped": skip_count,
        "wall_elapsed": wall_elapsed,
        "cpu_sum_elapsed": cpu_sum,
        "results": results,
    }


def format_run_checks_table(report: dict[str, Any]) -> str:
    rows = report["results"]
    name_w = max(len("Validator"), *(len(r["name"]) for r in rows))
    lines = [
        f"{'Validator':<{name_w}}  {'Status':<6}  {'Time':>7}  Detail",
        f"{'-' * name_w}  {'-' * 6}  {'-' * 7}  {'-' * 40}",
    ]
    for r in rows:
        time_str = f"{r['elapsed']:.2f}s" if r["status"] != "SKIP" else "-"
        detail = r["detail"]
        if len(detail) > 90:
            detail = detail[:87] + "..."
        lines.append(f"{r['name']:<{name_w}}  {r['status']:<6}  {time_str:>7}  {detail}")

    lines.append("")
    mode = " (self-test)" if report["self_test"] else ""
    lines.append(
        f"Summary{mode}: {report['passed']} passed, {report['failed']} failed, "
        f"{report['skipped']} skipped in {report['wall_elapsed']:.2f}s wall "
        f"({report['cpu_sum_elapsed']:.2f}s total CPU)"
    )

    failures = [r for r in rows if r["status"] == "FAIL"]
    if failures:
        lines.append("")
        lines.append("Failure details:")
        for f in failures:
            lines.append(f"--- {f['name']} (exit {f['returncode']}) ---")
            if f["stdout"]:
                lines.append(f["stdout"])
            if f["stderr"]:
                lines.append(f["stderr"])
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# CLI wiring
# ---------------------------------------------------------------------------


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="content_pipeline.py",
        description="Deterministic MCAT content verification pipeline CLI for Dendrite.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    # 1. strip-blind
    p_strip = sub.add_parser(
        "strip-blind",
        help="Atomically strip keys, explanations, hints, quotes, and metadata for blind checking.",
    )
    p_strip.add_argument("input_path", type=Path, help="Input JSON file or directory.")
    p_strip.add_argument("--output", required=True, type=Path, help="Output blind JSON path.")
    p_strip.add_argument(
        "--manifest",
        type=Path,
        default=None,
        help="Companion sealed manifest path (default: <output>.manifest.json).",
    )
    p_strip.add_argument(
        "--kind",
        choices=("questions", "cards", "passages", "lessons", "auto"),
        default="auto",
        help="Content kind (default: auto).",
    )
    p_strip.add_argument(
        "--no-passage",
        action="store_true",
        help="For passages: strip passage text and exhibits too.",
    )

    # 2. compare-blind
    p_cmp = sub.add_parser(
        "compare-blind",
        help="Compare one or more models' blind answers against a sealed manifest.",
    )
    p_cmp.add_argument("manifest_path", type=Path, help="Path to sealed manifest JSON.")
    p_cmp.add_argument(
        "answer_paths",
        nargs="+",
        type=Path,
        help="One or more model blind-answer JSON files ({id: answer}).",
    )
    p_cmp.add_argument(
        "--no-passage",
        dest="no_passage_paths",
        nargs="+",
        type=Path,
        default=None,
        help="Optional blind-answer JSON file(s) produced without reading the passage.",
    )
    p_cmp.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Optional path to write the JSON comparison report.",
    )

    # 3. check-balance
    p_bal = sub.add_parser(
        "check-balance",
        help="Check MC answer-letter distribution & patterns, optionally shuffling with --fix.",
    )
    p_bal.add_argument(
        "input_paths",
        nargs="+",
        type=Path,
        help="One or more JSON files or directories.",
    )
    p_bal.add_argument(
        "--fix",
        action="store_true",
        help="Deterministically shuffle non-numeric options to fix skew/patterns.",
    )
    p_bal.add_argument(
        "--seed",
        type=int,
        default=42,
        help="RNG seed for deterministic --fix shuffling (default: 42).",
    )
    p_bal.add_argument(
        "--max-skew",
        type=float,
        default=0.40,
        help="Max allowed share for any single letter on >=12 items (default: 0.40).",
    )
    p_bal.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Optional path to write the JSON balance report.",
    )

    # 4. merge-verdicts
    p_merge = sub.add_parser(
        "merge-verdicts",
        help="Merge, deduplicate, and severity-sort review findings into a fixer checklist.",
    )
    p_merge.add_argument(
        "verdict_paths",
        nargs="+",
        type=Path,
        help="One or more checker verdict JSON files.",
    )
    p_merge.add_argument(
        "--output",
        required=True,
        type=Path,
        help="Output path for the merged checklist JSON.",
    )

    # 5. run-checks
    p_run = sub.add_parser(
        "run-checks",
        help="Run all fixtures/check_*.py validators in parallel with timings.",
    )
    p_run.add_argument(
        "--self-test",
        action="store_true",
        help="Run --self-test on every check_*.py script that supports it.",
    )
    p_run.add_argument(
        "--fixtures-dir",
        type=Path,
        default=None,
        help="Override fixtures directory (default: <repo>/fixtures).",
    )
    p_run.add_argument(
        "--workers",
        type=int,
        default=None,
        help="Max parallel worker processes.",
    )

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    try:
        if args.command == "strip-blind":
            res = run_strip_blind(
                input_path=args.input_path,
                output_path=args.output,
                manifest_path=args.manifest,
                kind=args.kind,
                no_passage=args.no_passage,
            )
            mode = " [no-passage]" if res["no_passage"] else ""
            print(
                f"Stripped {res['item_count']} {res['kind']} item(s){mode}\n"
                f"  blind:    {res['output_path']}\n"
                f"  manifest: {res['manifest_path']}"
            )
            return 0

        if args.command == "compare-blind":
            report = compare_blind(
                manifest_path=args.manifest_path,
                answer_paths=args.answer_paths,
                no_passage_paths=args.no_passage_paths,
                output_path=args.output,
            )
            print(
                f"Blind comparison ({report['kind']}, {report['total_items']} items, "
                f"{report['models_compared']} model(s)):"
            )
            for m in report["per_model"]:
                print(
                    f"  {m['model']}: {m['correct']}/{report['total_items']} "
                    f"({m['agreement_rate']:.1%}) "
                    f"[incorrect={m['incorrect']}, missing={m['missing']}]"
                )
            print(
                f"  Unanimous exact agreement with key: "
                f"{report['unanimous_correct']}/{report['total_items']} "
                f"({report['exact_agreement_rate']:.1%})"
            )
            if "inter_model_agreement_rate" in report:
                print(
                    f"  Inter-model agreement: {report['inter_model_agreement_rate']:.1%}"
                )
            print(f"  Disagreements: {len(report['disagreements'])}")
            if "no_passage_analysis" in report:
                npa = report["no_passage_analysis"]
                print(
                    f"  No-passage check: {npa['answerable_without_passage_count']}/"
                    f"{npa['total_items']} solved without passage "
                    f"({npa['flagged_needs_passage_count']} marked needs_passage=true)"
                )
            if args.output:
                print(f"  Report written to {args.output}")
            return 0

        if args.command == "check-balance":
            report = run_check_balance(
                input_paths=args.input_paths,
                fix=args.fix,
                seed=args.seed,
                max_skew=args.max_skew,
                output_path=args.output,
            )
            for f in report["files"]:
                if f.get("skipped"):
                    print(f"SKIP {f['path']}: {f['reason']}")
                    continue
                active = f["after"] if f["fixed"] else f["before"]
                status = "OK" if not f["issues"] else f"FLAG ({len(f['issues'])})"
                fix_note = (
                    f" [shuffled={f['shuffled_count']}, locked_numeric={f['skipped_numeric_count']}]"
                    if f["fixed"]
                    else ""
                )
                print(
                    f"{status:<9} {f['path']} ({f['kind']}, n={f['question_count']}): "
                    f"{active['counts']}{fix_note}"
                )
                for iss in f["issues"]:
                    print(f"          - [{iss['type']}] {iss['detail']}")
            if report["files_checked"] > 1:
                agg = report["aggregate"]
                print(
                    f"Aggregate (n={report['total_questions']}): "
                    f"{agg['counts']} chi2={agg['chi2']}"
                )
                for iss in agg["issues"]:
                    print(f"          - [{iss['type']}] {iss['detail']}")
            if args.output:
                print(f"Report written to {args.output}")
            return 0 if report["total_issues"] == 0 else 1

        if args.command == "merge-verdicts":
            merged = merge_verdicts(
                verdict_paths=args.verdict_paths,
                output_path=args.output,
            )
            print(
                f"Merged {merged['total_raw_findings']} finding(s) -> "
                f"{merged['total_merged_findings']} unique item(s) "
                f"({merged['duplicates_merged']} duplicate(s) collapsed)"
            )
            print(f"Severity counts: {merged['counts_by_severity']}")
            for item in merged["checklist"]:
                reviewers = ",".join(item["reviewers"])
                print(
                    f"  {item['rank']:>2}. [{item['severity'].upper():<10}] "
                    f"{item['item_id']} ({item['issue_type']}) [{reviewers}] — {item['summary']}"
                )
            print(f"Checklist written to {args.output}")
            return 0

        if args.command == "run-checks":
            report = run_checks(
                fixtures_dir=args.fixtures_dir,
                self_test=args.self_test,
                workers=args.workers,
            )
            print(format_run_checks_table(report))
            return 0 if report["failed"] == 0 else 1

    except (ValueError, KeyError, OSError, json.JSONDecodeError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 2

    return 0


if __name__ == "__main__":
    sys.exit(main())
