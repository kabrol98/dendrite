#!/usr/bin/env python3
"""Comprehensive unittest suite for scripts/content_pipeline.py."""
from __future__ import annotations

import copy
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import content_pipeline as cp  # noqa: E402

CLI_PATH = SCRIPTS_DIR / "content_pipeline.py"


def _write_json(path: Path, data: object) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return path


def _sample_questions(keys: list[str] | None = None) -> dict:
    if keys is None:
        keys = ["a", "b", "c", "d", "a", "b", "c", "d"]
    option_sets = [
        {"a": "Alpha helix", "b": "Beta sheet", "c": "Random coil", "d": "Beta turn"},
        {"a": "Hexokinase", "b": "PFK-1", "c": "Pyruvate kinase", "d": "Aldolase"},
        {"a": "Mitochondrial matrix", "b": "Cytosol", "c": "Intermembrane space", "d": "Nucleus"},
        {"a": "Competitive inhibitor", "b": "Uncompetitive inhibitor", "c": "Mixed inhibitor", "d": "Cofactor"},
    ]
    questions = []
    for idx, key in enumerate(keys, 1):
        opts = copy.deepcopy(option_sets[(idx - 1) % len(option_sets)])
        questions.append(
            {
                "id": f"1a.q.item_{idx}",
                "topic": "enzymes",
                "subtopic": "Kinetics",
                "prompt": f"Synthetic MCAT question #{idx}?",
                "options": opts,
                "key": key,
                "hint": f"Secret hint for item {idx}: look at {opts[key]}.",
                "explanation": f"Secret explanation for item {idx} proving {opts[key]}.",
                "sources": ["os_bio_6_5"],
                "supporting_quotes": [f"Textbook quote #{idx} naming {opts[key]}."],
                "writer_doubt": f"Writer doubt note #{idx}: unsure about distractor wording.",
            }
        )
    return {
        "schema_version": 1,
        "content_status": "source-checked",
        "category": "1A",
        "sources": [
            {
                "id": "os_bio_6_5",
                "title": "Biology 2e, 6.5 Enzymes",
                "url": "https://openstax.org/books/biology-2e/pages/6-5-enzymes",
            }
        ],
        "questions": questions,
    }


def _sample_cards() -> dict:
    return {
        "schema_version": 1,
        "content_status": "pending human review",
        "category": "1D",
        "conventions": ["Use standard physiological pH 7.4."],
        "sources": [
            {
                "id": "wp_Oxygen",
                "title": "Oxygen (Wikipedia)",
                "url": "https://en.wikipedia.org/wiki/Oxygen",
            }
        ],
        "cards": [
            {
                "id": "1d.final_acceptor",
                "topic": "cellular_respiration",
                "kind": "typed",
                "core": True,
                "prompt": "What is the terminal electron acceptor in aerobic oxidative phosphorylation?",
                "answer": "Oxygen",
                "accepted_answers": ["Oxygen", "O2", "Molecular oxygen"],
                "explanation": "Complex IV transfers electrons to O2 to form water.",
                "sources": ["wp_Oxygen"],
                "writer_doubt": "Check if dioxygen should also be accepted.",
                "supporting_quotes": ["Oxygen serves as the terminal electron acceptor."],
            },
            {
                "id": "1d.proton_motive",
                "topic": "cellular_respiration",
                "kind": "reveal",
                "prompt": "Why does DNP uncouple ATP synthesis from electron transport?",
                "answer": "It carries protons across the inner mitochondrial membrane.",
                "explanation": "Dissipating the proton gradient removes the driving force for ATP synthase.",
                "sources": ["wp_Oxygen"],
                "review_notes": "Keep wording crisp.",
            },
        ],
        "drawings_needed": [
            {
                "id": "1d.etc_diagram",
                "topic": "cellular_respiration",
                "description": "Inner membrane complexes I-IV.",
            }
        ],
    }


def _sample_passage() -> dict:
    return {
        "schema_version": 1,
        "content_status": "source-checked",
        "id": "bb.p.enzyme_x",
        "section": "BB",
        "title": "Kinetics of Invented Enzyme X",
        "data": "invented",
        "sources": [
            {
                "id": "os_bio_6_5",
                "title": "Biology 2e, 6.5 Enzymes",
                "url": "https://openstax.org/books/biology-2e/pages/6-5-enzymes",
            }
        ],
        "blocks": [
            {
                "kind": "text",
                "text": "Investigators measured the initial velocity of invented enzyme X with compound Q (Table 1, Figure 1).",
            },
            {
                "kind": "table",
                "label": "Table 1",
                "caption": "Kinetic parameters of enzyme X",
                "columns": ["Condition", "Vmax (µM/s)", "Km (µM)"],
                "rows": [["Control", "120", "15"], ["With Q", "120", "45"]],
            },
            {
                "kind": "chart",
                "label": "Figure 1",
                "caption": "Velocity versus substrate concentration",
                "style": "line",
                "x": {"label": "Substrate", "unit": "µM", "scale": "linear"},
                "y": {"label": "Velocity", "unit": "µM/s", "scale": "linear"},
                "series": [
                    {"name": "Control", "points": [{"x": 0, "y": 0}, {"x": 50, "y": 90}]}
                ],
            },
        ],
        "questions": [
            {
                "id": "bb.p.enzyme_x.q1",
                "topic": "enzymes",
                "subtopic": "Inhibition",
                "needs_passage": True,
                "prompt": "Based on Table 1, compound Q acts as what type of inhibitor?",
                "options": {
                    "a": "Competitive inhibitor",
                    "b": "Uncompetitive inhibitor",
                    "c": "Noncompetitive inhibitor",
                    "d": "Irreversible inactivator",
                },
                "key": "a",
                "hint": "Compare Vmax and Km in Table 1.",
                "explanation": "Vmax is unchanged while Km increases threefold, indicating competitive inhibition.",
                "sources": ["os_bio_6_5"],
                "supporting_quotes": ["Competitive inhibitors raise apparent Km without changing Vmax."],
                "writer_doubt": "Make sure Q is clearly reversible.",
            },
            {
                "id": "bb.p.enzyme_x.q2",
                "topic": "enzymes",
                "subtopic": "Active site",
                "needs_passage": False,
                "prompt": "Which amino acid contains a thiol side chain capable of forming disulfide bonds?",
                "options": {
                    "a": "Serine",
                    "b": "Cysteine",
                    "c": "Methionine",
                    "d": "Threonine",
                },
                "key": "b",
                "hint": "Look for a free -SH group.",
                "explanation": "Cysteine has a sulfhydryl group that oxidizes to form a disulfide bridge.",
                "sources": ["os_bio_6_5"],
            },
            {
                "id": "bb.p.enzyme_x.q3",
                "topic": "enzymes",
                "subtopic": "Substrate saturation",
                "needs_passage": True,
                "prompt": "At saturating substrate concentration in Figure 1, adding Q causes Vmax to:",
                "options": {
                    "a": "Triple",
                    "b": "Drop to one-third",
                    "c": "Remain unchanged",
                    "d": "Drop to zero",
                },
                "key": "c",
                "hint": "Recall Table 1's Vmax column.",
                "explanation": "Excess substrate outcompetes Q, leaving Vmax at 120 µM/s.",
                "sources": ["os_bio_6_5"],
            },
            {
                "id": "bb.p.enzyme_x.q4",
                "topic": "enzymes",
                "subtopic": "Km calculation",
                "needs_passage": True,
                "prompt": "What substrate concentration gives half-maximal velocity in the presence of Q?",
                "options": {
                    "a": "15 µM",
                    "b": "30 µM",
                    "c": "45 µM",
                    "d": "120 µM",
                },
                "key": "c",
                "hint": "Use the definition of Km.",
                "explanation": "By definition, Km is the substrate concentration at half Vmax (45 µM).",
                "sources": ["os_bio_6_5"],
            },
        ],
    }


def _sample_lesson(keys: list[str] | None = None) -> dict:
    if keys is None:
        keys = ["a", "a", "a", "a", "b", "c"]

    def _q(idx: int, key: str) -> dict:
        opts = {
            "a": f"Alpha mechanism {idx}",
            "b": f"Beta mechanism {idx}",
            "c": f"Gamma mechanism {idx}",
            "d": f"Delta mechanism {idx}",
        }
        replies = {
            letter: (
                f"Yes. {opts[letter]} is right for step {idx}."
                if letter == key
                else f"Not quite. {opts[letter]} misses the main point in step {idx}."
            )
            for letter in "abcd"
        }
        return {
            "id": f"lesson.enzymes.q{idx}",
            "prompt": f"Lesson question {idx}?",
            "options": opts,
            "key": key,
            "hint": f"Secret hint {idx}.",
            "replies": replies,
            "writer_doubt": f"Doubt {idx}",
        }

    step1 = {
        "kind": "concept",
        "title": "Step 1",
        "teach": ["Enzymes lower activation energy."],
        "claims": ["lesson.enzymes.claim.ea"],
        "picture": {
            "name": "enzymes_curve",
            "alt": "A pre-answer diagram of reaction progress.",
            "after_answer": False,
        },
        "question": _q(1, keys[0]),
    }
    step2 = {
        "kind": "worked_example",
        "title": "Step 2",
        "teach": ["Worked kinetics step."],
        "worked_example": ["Set v = Vmax/2."],
        "claims": ["lesson.enzymes.claim.ea"],
        "picture": {
            "name": "enzymes_reveal",
            "alt": "AFTER_ANSWER_SECRET_REVEAL showing Alpha mechanism 2.",
            "after_answer": True,
        },
        "question": _q(2, keys[1]),
    }
    step3 = {
        "kind": "data",
        "title": "Step 3",
        "teach": ["Read the table."],
        "claims": ["lesson.enzymes.claim.ea"],
        "question": {
            **_q(3, keys[2]),
            "scenario": "A student runs two trials.",
            "table": {"columns": ["Trial", "Rate"], "rows": [["1", "10"], ["2", "20"]]},
        },
    }
    step4 = {
        "kind": "concept",
        "title": "Step 4",
        "teach": ["Cofactors assist catalysis."],
        "claims": ["lesson.enzymes.claim.ea"],
        "question": _q(4, keys[3]),
    }
    return {
        "schema_version": 1,
        "content_status": "awaiting-blind-check",
        "id": "lesson.enzymes",
        "category": "1A",
        "topic": "enzymes",
        "title": "How enzymes speed reactions",
        "minutes": 6,
        "goal": "Distinguish kinetics from thermodynamics.",
        "mix_up": "SECRET_MIX_UP: thinking enzymes change delta G.",
        "conventions": ["All reactions occur at 37 °C."],
        "sources": [
            {
                "id": "os_bio_6_5",
                "title": "Biology 2e, 6.5 Enzymes",
                "url": "https://openstax.org/books/biology-2e/pages/6-5-enzymes",
            }
        ],
        "claims": [
            {
                "id": "lesson.enzymes.claim.ea",
                "text": "SECRET_CLAIM: Enzymes lower activation energy without changing delta G.",
                "sources": ["os_bio_6_5"],
            }
        ],
        "steps": [step1, step2, step3, step4],
        "summary": ["SECRET_SUMMARY: Enzymes change kinetics only."],
        "transfer": [
            {"claims": ["lesson.enzymes.claim.ea"], "question": _q(5, keys[4])},
            {"claims": ["lesson.enzymes.claim.ea"], "question": _q(6, keys[5])},
        ],
        "next_cards": ["1a.c1", "1a.c2", "1a.c3"],
    }


class StripBlindTests(unittest.TestCase):
    def test_strip_questions_zero_leaks_and_sealed_manifest(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_json(root / "1A.json", _sample_questions(["a", "c"]))
            out = root / "blind" / "1A.blind.json"
            manifest = root / "sealed" / "1A.manifest.json"

            summary = cp.run_strip_blind(src, out, manifest_path=manifest, kind="auto")
            self.assertEqual(summary["kind"], "questions")
            self.assertEqual(summary["item_count"], 2)
            self.assertTrue(out.exists())
            self.assertTrue(manifest.exists())

            blind_text = out.read_text(encoding="utf-8")
            blind_data = json.loads(blind_text)
            cp.assert_no_blind_leaks(blind_data)

            # Verify zero secret strings leaked into the serialized blind file.
            for forbidden in (
                "Secret hint",
                "Secret explanation",
                "Textbook quote",
                "Writer doubt note",
                "os_bio_6_5",
                "openstax.org",
                '"key"',
                '"hint"',
                '"explanation"',
                '"supporting_quotes"',
                '"writer_doubt"',
                '"sources"',
            ):
                self.assertNotIn(forbidden, blind_text)

            self.assertEqual(len(blind_data["questions"]), 2)
            self.assertEqual(
                set(blind_data["questions"][0].keys()),
                {"id", "topic", "subtopic", "prompt", "options"},
            )

            sealed = json.loads(manifest.read_text(encoding="utf-8"))
            self.assertEqual(sealed["kind"], "questions")
            self.assertEqual(sealed["item_count"], 2)
            self.assertEqual(sealed["items"]["1a.q.item_1"]["key"], "a")
            self.assertEqual(sealed["items"]["1a.q.item_2"]["key"], "c")
            self.assertEqual(len(sealed["items"]["1a.q.item_1"]["key_sha256"]), 64)
            self.assertEqual(sealed["blind_sha256"], cp.sha256_file(out))

    def test_strip_cards_zero_leaks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_json(root / "1D.json", _sample_cards())
            out = root / "1D.blind.json"
            manifest = root / "1D.manifest.json"

            cp.run_strip_blind(src, out, manifest_path=manifest, kind="cards")
            blind_text = out.read_text(encoding="utf-8")
            blind_data = json.loads(blind_text)
            cp.assert_no_blind_leaks(blind_data)

            for secret in (
                "Oxygen",
                "O2",
                "Complex IV",
                "Dissipating the proton",
                "dioxygen",
                "wp_Oxygen",
                "Keep wording crisp",
                "accepted_answers",
            ):
                self.assertNotIn(secret, blind_text)

            self.assertEqual(blind_data["conventions"], ["Use standard physiological pH 7.4."])
            self.assertEqual(len(blind_data["cards"]), 2)

            sealed = json.loads(manifest.read_text(encoding="utf-8"))
            self.assertEqual(
                sealed["items"]["1d.final_acceptor"]["accepted_answers"],
                ["Oxygen", "O2", "Molecular oxygen"],
            )
            self.assertEqual(
                sealed["items"]["1d.proton_motive"]["answer"],
                "It carries protons across the inner mitochondrial membrane.",
            )

    def test_strip_passages_normal_and_no_passage_mode(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_json(root / "bb.p.enzyme_x.json", _sample_passage())
            out_normal = root / "normal.blind.json"
            man_normal = root / "normal.manifest.json"
            out_np = root / "nopassage.blind.json"
            man_np = root / "nopassage.manifest.json"

            # Normal mode keeps passage text & exhibits, strips keys/hints/explanations/quotes/needs_passage.
            cp.run_strip_blind(src, out_normal, manifest_path=man_normal, kind="auto", no_passage=False)
            normal_text = out_normal.read_text(encoding="utf-8")
            normal_data = json.loads(normal_text)
            cp.assert_no_blind_leaks(normal_data)
            self.assertEqual(len(normal_data["blocks"]), 3)
            self.assertEqual(normal_data["title"], "Kinetics of Invented Enzyme X")
            self.assertNotIn("needs_passage", normal_text)
            self.assertNotIn("Competitive inhibitors raise", normal_text)
            self.assertNotIn("clearly reversible", normal_text)

            # --no-passage mode strips passage text, tables, charts, and title too.
            cp.run_strip_blind(src, out_np, manifest_path=man_np, kind="passages", no_passage=True)
            np_text = out_np.read_text(encoding="utf-8")
            np_data = json.loads(np_text)
            cp.assert_no_blind_leaks(np_data)
            self.assertTrue(np_data["no_passage"])
            self.assertNotIn("blocks", np_data)
            self.assertNotIn("title", np_data)
            self.assertNotIn("Investigators measured", np_text)
            self.assertNotIn("Kinetic parameters", np_text)
            self.assertNotIn("Velocity versus substrate", np_text)
            self.assertEqual(len(np_data["questions"]), 4)

            sealed_np = json.loads(man_np.read_text(encoding="utf-8"))
            self.assertTrue(sealed_np["no_passage"])
            self.assertTrue(sealed_np["items"]["bb.p.enzyme_x.q1"]["needs_passage"])
            self.assertFalse(sealed_np["items"]["bb.p.enzyme_x.q2"]["needs_passage"])

            # --no-passage on non-passages must fail.
            q_src = _write_json(root / "q.json", _sample_questions(["a", "b"]))
            with self.assertRaises(ValueError):
                cp.run_strip_blind(q_src, root / "bad.json", no_passage=True)

    def test_strip_lessons_strips_replies_claims_and_after_answer_pictures(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_json(root / "enzymes.json", _sample_lesson())
            out = root / "enzymes.blind.json"
            manifest = root / "enzymes.manifest.json"

            cp.run_strip_blind(src, out, manifest_path=manifest, kind="auto")
            blind_text = out.read_text(encoding="utf-8")
            blind_data = json.loads(blind_text)
            cp.assert_no_blind_leaks(blind_data)

            # Pre-answer picture stays; after_answer=True picture is stripped.
            self.assertIn("picture", blind_data["steps"][0])
            self.assertNotIn("picture", blind_data["steps"][1])
            for secret in (
                "AFTER_ANSWER_SECRET_REVEAL",
                "SECRET_MIX_UP",
                "SECRET_CLAIM",
                "SECRET_SUMMARY",
                "Secret hint",
                "Not quite.",
                "Yes.",
                "Doubt 1",
                "next_cards",
            ):
                self.assertNotIn(secret, blind_text)

            # Data step table & scenario preserved.
            self.assertIn("table", blind_data["steps"][2]["question"])
            self.assertIn("scenario", blind_data["steps"][2]["question"])

            sealed = json.loads(manifest.read_text(encoding="utf-8"))
            self.assertEqual(sealed["item_count"], 6)
            self.assertEqual(sealed["items"]["lesson.enzymes.q6"]["key"], "c")

    def test_atomic_write_uses_same_dir_temp_and_os_replace(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target = root / "output.json"
            replace_calls: list[tuple[Path, Path]] = []
            real_replace = os.replace

            def spy_replace(src_p: os.PathLike | str, dst_p: os.PathLike | str) -> None:
                s, d = Path(src_p), Path(dst_p)
                replace_calls.append((s, d))
                self.assertEqual(s.parent.resolve(), d.parent.resolve())
                self.assertTrue(s.exists())
                real_replace(src_p, dst_p)

            with mock.patch("content_pipeline.os.replace", side_effect=spy_replace):
                cp.atomic_write_json(target, {"ok": True})

            self.assertEqual(len(replace_calls), 1)
            self.assertEqual(replace_calls[0][1], target)
            # No temp files left behind.
            leftovers = [p for p in root.iterdir() if p.suffix == ".tmp"]
            self.assertEqual(leftovers, [])

    def test_strip_directory_bundle(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            qdir = root / "questions"
            _write_json(qdir / "1A.json", _sample_questions(["a", "b"]))
            q2 = _sample_questions(["c", "d"])
            q2["category"] = "1B"
            for q in q2["questions"]:
                q["id"] = q["id"].replace("1a.", "1b.")
            _write_json(qdir / "1B.json", q2)

            out = root / "bundle.blind.json"
            manifest = root / "bundle.manifest.json"
            res = cp.run_strip_blind(qdir, out, manifest_path=manifest)
            self.assertEqual(res["item_count"], 4)
            blind = json.loads(out.read_text(encoding="utf-8"))
            cp.assert_no_blind_leaks(blind)
            self.assertEqual(sorted(blind["files"].keys()), ["1A.json", "1B.json"])


class CompareBlindTests(unittest.TestCase):
    def test_compare_multi_model_agreement_and_disagreements(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_json(root / "1A.json", _sample_questions(["a", "b", "c", "d"]))
            blind_out = root / "1A.blind.json"
            manifest = root / "1A.manifest.json"
            cp.run_strip_blind(src, blind_out, manifest_path=manifest)

            # Claude gets 4/4 (using uppercase & parens normalization)
            claude = _write_json(
                root / "claude.json",
                {"1a.q.item_1": "A", "1a.q.item_2": "(b)", "1a.q.item_3": "c", "1a.q.item_4": "d"},
            )
            # Astra disagrees on item_3 and misses item_4, plus emits an unknown ID
            astra = _write_json(
                root / "astra.json",
                {
                    "model": "codex-astra",
                    "answers": {
                        "1a.q.item_1": "a",
                        "1a.q.item_2": {"answer": "b"},
                        "1a.q.item_3": "a",
                        "1a.q.ghost": "d",
                    },
                },
            )
            report_path = root / "report.json"
            report = cp.compare_blind(manifest, [claude, astra], output_path=report_path)

            self.assertTrue(report_path.exists())
            self.assertEqual(report["total_items"], 4)
            self.assertEqual(report["models_compared"], 2)
            self.assertEqual(report["unanimous_correct"], 2)
            self.assertAlmostEqual(report["exact_agreement_rate"], 0.5)
            self.assertAlmostEqual(report["inter_model_agreement_rate"], 0.5)

            per_model = {m["model"]: m for m in report["per_model"]}
            self.assertEqual(per_model["claude"]["correct"], 4)
            self.assertAlmostEqual(per_model["claude"]["agreement_rate"], 1.0)
            self.assertEqual(per_model["codex-astra"]["correct"], 2)
            self.assertEqual(per_model["codex-astra"]["incorrect"], 1)
            self.assertEqual(per_model["codex-astra"]["missing"], 1)
            self.assertEqual(per_model["codex-astra"]["unknown_ids"], ["1a.q.ghost"])

            dis_ids = [d["id"] for d in report["disagreements"]]
            self.assertEqual(dis_ids, ["1a.q.item_3", "1a.q.item_4"])
            self.assertEqual(report["disagreements"][1]["missing_models"], ["codex-astra"])

    def test_compare_blind_cards_accepted_answers(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_json(root / "1D.json", _sample_cards())
            manifest = root / "1D.manifest.json"
            cp.run_strip_blind(src, root / "1D.blind.json", manifest_path=manifest)

            ans = _write_json(
                root / "model.json",
                {
                    "1d.final_acceptor": "  o2 ",
                    "1d.proton_motive": "It carries protons across the inner mitochondrial membrane.",
                },
            )
            report = cp.compare_blind(manifest, [ans])
            self.assertAlmostEqual(report["exact_agreement_rate"], 1.0)
            self.assertEqual(report["disagreements"], [])

    def test_compare_blind_no_passage_flags_needs_passage_leaks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = _write_json(root / "bb.p.enzyme_x.json", _sample_passage())
            manifest = root / "passage.manifest.json"
            cp.run_strip_blind(src, root / "passage.blind.json", manifest_path=manifest)

            full_ans = _write_json(
                root / "claude_full.json",
                {
                    "bb.p.enzyme_x.q1": "a",
                    "bb.p.enzyme_x.q2": "b",
                    "bb.p.enzyme_x.q3": "c",
                    "bb.p.enzyme_x.q4": "c",
                },
            )
            # Without the passage: gets q2 right (expected: needs_passage=False),
            # AND gets q3 right (LEAK: marked needs_passage=True!).
            np_ans = _write_json(
                root / "claude_no_passage.json",
                {
                    "bb.p.enzyme_x.q1": "d",
                    "bb.p.enzyme_x.q2": "b",
                    "bb.p.enzyme_x.q3": "c",
                    "bb.p.enzyme_x.q4": "a",
                },
            )
            report = cp.compare_blind(
                manifest,
                [full_ans],
                no_passage_paths=[np_ans],
            )
            self.assertAlmostEqual(report["exact_agreement_rate"], 1.0)
            npa = report["no_passage_analysis"]
            self.assertEqual(npa["needs_passage_count"], 3)
            self.assertEqual(npa["answerable_without_passage_count"], 2)
            self.assertEqual(npa["flagged_needs_passage_count"], 1)
            self.assertEqual(
                [x["id"] for x in npa["flagged_needs_passage_leaks"]],
                ["bb.p.enzyme_x.q3"],
            )


class CheckBalanceTests(unittest.TestCase):
    def test_detects_repeating_abcd_cycle_and_severe_skew(self) -> None:
        cycle_analysis = cp.analyze_key_sequence(list("abcdabcd"), kind="questions")
        issue_types = {i["type"] for i in cycle_analysis["issues"]}
        self.assertIn("repeating_cycle", issue_types)

        period2 = cp.analyze_key_sequence(list("ababab"), kind="questions")
        self.assertIn("repeating_cycle", {i["type"] for i in period2["issues"]})

        exact4 = cp.analyze_key_sequence(list("abcd"), kind="passages")
        self.assertIn("sequential_cycle", {i["type"] for i in exact4["issues"]})

        skewed = cp.analyze_key_sequence(list("aaaaaaaaabbcdef"[:12]), kind="questions")
        self.assertIn("severe_skew", {i["type"] for i in skewed["issues"]})

        lesson_run = cp.analyze_key_sequence(list("aaabcd"), kind="lessons")
        self.assertIn("same_letter_run", {i["type"] for i in lesson_run["issues"]})

        balanced = cp.analyze_key_sequence(list("cbdacdbacbdcadba"), kind="questions")
        self.assertEqual(balanced["issues"], [])

    def test_ordered_numeric_detection(self) -> None:
        self.assertTrue(
            cp.is_ordered_numeric_options({"a": "5", "b": "10", "c": "15", "d": "20"})
        )
        self.assertTrue(
            cp.is_ordered_numeric_options(
                {"a": "20 W", "b": "200 W", "c": "720 W", "d": "7,200 W"}
            )
        )
        self.assertTrue(
            cp.is_ordered_numeric_options(
                {"a": "−2.5 mV", "b": "−1.0 mV", "c": "+1.0 mV", "d": "+2.5 mV"}
            )
        )
        self.assertTrue(
            cp.is_ordered_numeric_options(
                {
                    "a": "1.0 × 10⁻³ M",
                    "b": "1.0 × 10⁻² M",
                    "c": "1.0 × 10⁻¹ M",
                    "d": "1.0 × 10⁰ M",
                }
            )
        )
        self.assertTrue(
            cp.is_ordered_numeric_options({"a": "1/8", "b": "1/4", "c": "1/2", "d": "1"})
        )
        self.assertTrue(
            cp.is_ordered_numeric_options({"a": "75%", "b": "50%", "c": "25%", "d": "10%"})
        )
        self.assertTrue(
            cp.is_ordered_numeric_options({"a": "1st", "b": "2nd", "c": "3rd", "d": "4th"})
        )
        # Non-ordered or non-numeric should return False.
        self.assertFalse(
            cp.is_ordered_numeric_options({"a": "10 W", "b": "5 W", "c": "20 W", "d": "15 W"})
        )
        self.assertFalse(
            cp.is_ordered_numeric_options(
                {"a": "Alpha helix", "b": "Beta sheet", "c": "Random coil", "d": "Beta turn"}
            )
        )
        self.assertFalse(
            cp.is_ordered_numeric_options(
                {
                    "a": "1 ATP is made during substrate phosphorylation",
                    "b": "2 ATP are made during substrate phosphorylation",
                    "c": "3 ATP are made during substrate phosphorylation",
                    "d": "4 ATP are made during substrate phosphorylation",
                }
            )
        )

    def test_remap_letter_references_single_pass_and_domain_safe(self) -> None:
        perm = {"a": "c", "b": "d", "c": "a", "d": "b"}
        text = (
            "Option A is too low, Choice (B) matches, Answer: C. "
            "A is correct, while B and D are wrong. "
            "Meanwhile vitamin C is correct and B cells stay B cells with A-form DNA."
        )
        remapped = cp.remap_letter_references(text, perm)
        self.assertIn("Option C is too low", remapped)
        self.assertIn("Choice (D) matches", remapped)
        self.assertIn("Answer: A.", remapped)
        self.assertIn("C is correct, while D and B are wrong.", remapped)
        # Domain terms untouched!
        self.assertIn("vitamin C is correct", remapped)
        self.assertIn("B cells stay B cells", remapped)
        self.assertIn("A-form DNA", remapped)

    def test_fix_preserves_ordered_numeric_syncs_keys_and_is_deterministic(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = _sample_questions(["a"] * 12)
            # Make items 2 and 5 ordered numeric questions (locked).
            doc["questions"][1]["options"] = {"a": "5 mL", "b": "10 mL", "c": "15 mL", "d": "20 mL"}
            doc["questions"][1]["key"] = "b"
            doc["questions"][4]["options"] = {
                "a": "1.0 × 10⁻⁴ M",
                "b": "1.0 × 10⁻³ M",
                "c": "1.0 × 10⁻² M",
                "d": "1.0 × 10⁻¹ M",
            }
            doc["questions"][4]["key"] = "c"
            # Put an explicit letter reference in item 1's explanation to verify sync.
            doc["questions"][0]["explanation"] = "Option A is correct because Alpha helix is stabilized by H-bonds."

            p1 = _write_json(root / "q1.json", doc)
            p2 = _write_json(root / "q2.json", doc)

            # Before fix: flagged for severe skew & same-letter run.
            before = cp.run_check_balance([p1], fix=False)
            self.assertGreater(before["total_issues"], 0)

            orig_answers = {q["id"]: q["options"][q["key"]] for q in doc["questions"]}

            # Fix with seed=123 on two identical files (note file_seed depends on filename; use same name in two dirs).
            d_a = root / "run_a"
            d_b = root / "run_b"
            f_a = _write_json(d_a / "1A.json", doc)
            f_b = _write_json(d_b / "1A.json", doc)

            rep_a = cp.run_check_balance([f_a], fix=True, seed=123)
            rep_b = cp.run_check_balance([f_b], fix=True, seed=123)

            self.assertEqual(rep_a["total_issues"], 0)
            self.assertEqual(rep_a["total_skipped_numeric"], 2)
            self.assertEqual(rep_a["total_shuffled"], 10)
            # Byte-for-byte identical deterministic output!
            self.assertEqual(f_a.read_text(encoding="utf-8"), f_b.read_text(encoding="utf-8"))

            fixed = json.loads(f_a.read_text(encoding="utf-8"))
            # Ordered numeric questions untouched!
            self.assertEqual(
                fixed["questions"][1]["options"],
                {"a": "5 mL", "b": "10 mL", "c": "15 mL", "d": "20 mL"},
            )
            self.assertEqual(fixed["questions"][1]["key"], "b")
            self.assertEqual(
                fixed["questions"][4]["options"],
                {
                    "a": "1.0 × 10⁻⁴ M",
                    "b": "1.0 × 10⁻³ M",
                    "c": "1.0 × 10⁻² M",
                    "d": "1.0 × 10⁻¹ M",
                },
            )
            self.assertEqual(fixed["questions"][4]["key"], "c")

            # Every question's key still points to its exact original answer text!
            for q in fixed["questions"]:
                self.assertEqual(list(q["options"].keys()), ["a", "b", "c", "d"])
                self.assertEqual(q["options"][q["key"]], orig_answers[q["id"]])

            # Letter reference in item 1 explanation stayed in sync with item 1's new key!
            new_k0 = fixed["questions"][0]["key"].upper()
            self.assertIn(f"Option {new_k0} is correct", fixed["questions"][0]["explanation"])

            # Re-check without --fix now passes with zero issues.
            recheck = cp.run_check_balance([f_a], fix=False)
            self.assertEqual(recheck["total_issues"], 0)

    def test_fix_lesson_syncs_replies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            lesson = _sample_lesson(["a", "a", "a", "a", "a", "a"])
            fp = _write_json(root / "enzymes.json", lesson)

            orig = {
                q["id"]: q["options"][q["key"]]
                for q in cp._extract_mc_questions(lesson, "lessons")
            }
            rep = cp.run_check_balance([fp], fix=True, seed=7)
            self.assertEqual(rep["total_issues"], 0)

            fixed = json.loads(fp.read_text(encoding="utf-8"))
            for q in cp._extract_mc_questions(fixed, "lessons"):
                self.assertEqual(q["options"][q["key"]], orig[q["id"]])
                for letter, reply in q["replies"].items():
                    if letter == q["key"]:
                        self.assertTrue(reply.startswith("Yes. "), (q["id"], letter, reply))
                    else:
                        self.assertTrue(reply.startswith("Not quite. "), (q["id"], letter, reply))


class MergeVerdictsTests(unittest.TestCase):
    def test_merge_deduplicates_upgrades_severity_and_sorts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            claude_v = _write_json(
                root / "claude.json",
                {
                    "reviewer": "claude",
                    "findings": [
                        {
                            "item_id": "1a.q.02",
                            "issue_type": "wording",
                            "severity": "minor",
                            "summary": "Slight typo in stem.",
                            "suggested_fix": "Fix typo.",
                        },
                        {
                            "item_id": "1a.q.01",
                            "issue_type": "wrong_key",
                            "severity": "ambiguous",
                            "summary": "Key may be wrong under physiological pH.",
                            "suggested_fix": "Verify pKa.",
                        },
                        {
                            "item_id": "1a.q.03",
                            "issue_type": "distractor_leak",
                            "severity": "misleading",
                            "summary": "Option B wording contradicts stem.",
                        },
                    ],
                },
            )
            astra_v = _write_json(
                root / "astra.json",
                [
                    {
                        "id": "1a.q.01",
                        "type": "WRONG_KEY",
                        "severity": "wrong",
                        "description": "Key is factually wrong; C is correct.",
                        "fix": "Change key to c.",
                    },
                    {
                        "id": "1a.q.04",
                        "type": "dual_answer",
                        "severity": "ambiguous",
                        "description": "Both A and D can be defended.",
                    },
                    {
                        "id": "1a.q.05",
                        "type": "bad_math",
                        "severity": "wrong",
                        "description": "Sign error in delta G.",
                    },
                ],
            )
            out = root / "merged.json"
            merged = cp.merge_verdicts([claude_v, astra_v], out)

            self.assertTrue(out.exists())
            self.assertEqual(merged["total_raw_findings"], 6)
            self.assertEqual(merged["total_merged_findings"], 5)
            self.assertEqual(merged["duplicates_merged"], 1)
            self.assertEqual(
                merged["counts_by_severity"],
                {"wrong": 2, "ambiguous": 1, "misleading": 1, "minor": 1},
            )

            checklist = merged["checklist"]
            # Order: wrong (agreement 2 first -> 1a.q.01, then agreement 1 -> 1a.q.05),
            # then ambiguous (1a.q.04), misleading (1a.q.03), minor (1a.q.02).
            self.assertEqual(
                [(c["item_id"], c["severity"], c["agreement_count"]) for c in checklist],
                [
                    ("1a.q.01", "wrong", 2),
                    ("1a.q.05", "wrong", 1),
                    ("1a.q.04", "ambiguous", 1),
                    ("1a.q.03", "misleading", 1),
                    ("1a.q.02", "minor", 1),
                ],
            )
            self.assertEqual(checklist[0]["reviewers"], ["astra", "claude"])
            self.assertEqual(checklist[0]["rank"], 1)
            self.assertFalse(checklist[0]["done"])
            self.assertEqual(len(checklist[0]["details"]), 2)
            self.assertEqual(checklist[0]["suggested_fix"], "Change key to c.")


class RunChecksTests(unittest.TestCase):
    def test_run_checks_parallel_pass_and_self_test(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fdir = Path(tmp)
            (fdir / "check_alpha.py").write_text(
                'import sys\n'
                'if "--self-test" in sys.argv:\n'
                '    print("Alpha self-test ok")\n'
                'else:\n'
                '    print("Alpha check ok")\n',
                encoding="utf-8",
            )
            (fdir / "check_beta.py").write_text(
                'print("Beta check ok (no self-test)")\n',
                encoding="utf-8",
            )
            (fdir / "check_evidence_mock.py").write_text(
                'import argparse, sys\n'
                'p = argparse.ArgumentParser()\n'
                'p.add_argument("--library")\n'
                'p.add_argument("--evidence")\n'
                'p.add_argument("--self-test", action="store_true")\n'
                'a = p.parse_args()\n'
                'if a.self_test:\n'
                '    print("Evidence self-test ok")\n'
                '    sys.exit(0)\n'
                'p.error("need --library and --evidence")\n',
                encoding="utf-8",
            )

            # Normal mode: alpha & beta pass, evidence_mock skipped.
            rep = cp.run_checks(fixtures_dir=fdir, self_test=False, cwd=fdir)
            self.assertEqual(rep["passed"], 2)
            self.assertEqual(rep["failed"], 0)
            self.assertEqual(rep["skipped"], 1)
            table = cp.format_run_checks_table(rep)
            self.assertIn("check_alpha.py", table)
            self.assertIn("PASS", table)
            self.assertIn("SKIP", table)

            # --self-test mode: alpha & evidence_mock pass, beta skipped.
            rep_st = cp.run_checks(fixtures_dir=fdir, self_test=True, cwd=fdir)
            self.assertEqual(rep_st["passed"], 2)
            self.assertEqual(rep_st["failed"], 0)
            self.assertEqual(rep_st["skipped"], 1)

    def test_run_checks_exits_nonzero_on_failure(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fdir = Path(tmp)
            (fdir / "check_ok.py").write_text('print("ok")\n', encoding="utf-8")
            (fdir / "check_bad.py").write_text(
                'import sys\nprint("broken item", file=sys.stderr)\nsys.exit(1)\n',
                encoding="utf-8",
            )
            proc = subprocess.run(
                [sys.executable, str(CLI_PATH), "run-checks", "--fixtures-dir", str(fdir)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(proc.returncode, 1)
            self.assertIn("FAIL", proc.stdout)
            self.assertIn("broken item", proc.stdout)


class CliEndToEndTests(unittest.TestCase):
    def test_cli_subcommands_end_to_end(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            p_src = _write_json(root / "bb.p.enzyme_x.json", _sample_passage())
            blind_out = root / "blind.json"
            manifest_out = root / "manifest.json"

            # 1. strip-blind via CLI
            r1 = subprocess.run(
                [
                    sys.executable,
                    str(CLI_PATH),
                    "strip-blind",
                    str(p_src),
                    "--output",
                    str(blind_out),
                    "--manifest",
                    str(manifest_out),
                    "--no-passage",
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(r1.returncode, 0, r1.stderr)
            self.assertNotIn("blocks", json.loads(blind_out.read_text(encoding="utf-8")))

            # 2. compare-blind via CLI
            ans_path = _write_json(
                root / "ans.json",
                {
                    "bb.p.enzyme_x.q1": "a",
                    "bb.p.enzyme_x.q2": "b",
                    "bb.p.enzyme_x.q3": "d",
                    "bb.p.enzyme_x.q4": "c",
                },
            )
            cmp_out = root / "cmp.json"
            r2 = subprocess.run(
                [
                    sys.executable,
                    str(CLI_PATH),
                    "compare-blind",
                    str(manifest_out),
                    str(ans_path),
                    "--output",
                    str(cmp_out),
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(r2.returncode, 0, r2.stderr)
            cmp_data = json.loads(cmp_out.read_text(encoding="utf-8"))
            self.assertEqual(cmp_data["no_passage_analysis"]["flagged_needs_passage_count"], 2)

            # 3. check-balance & --fix via CLI
            q_src = _write_json(root / "1A.json", _sample_questions(list("abcdabcd")))
            r3_fail = subprocess.run(
                [sys.executable, str(CLI_PATH), "check-balance", str(q_src)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(r3_fail.returncode, 1)

            r3_fix = subprocess.run(
                [
                    sys.executable,
                    str(CLI_PATH),
                    "check-balance",
                    str(q_src),
                    "--fix",
                    "--seed",
                    "99",
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(r3_fix.returncode, 0, r3_fix.stdout + r3_fix.stderr)

            # 4. merge-verdicts via CLI
            v1 = _write_json(
                root / "v1.json",
                [{"item_id": "1a.q.1", "issue_type": "wrong_key", "severity": "wrong", "summary": "Wrong."}],
            )
            v2 = _write_json(
                root / "v2.json",
                [{"item_id": "1a.q.1", "issue_type": "wrong_key", "severity": "minor", "summary": "Minor."}],
            )
            merged_out = root / "merged.json"
            r4 = subprocess.run(
                [
                    sys.executable,
                    str(CLI_PATH),
                    "merge-verdicts",
                    str(v1),
                    str(v2),
                    "--output",
                    str(merged_out),
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(r4.returncode, 0, r4.stderr)
            self.assertEqual(json.loads(merged_out.read_text(encoding="utf-8"))["total_merged_findings"], 1)


if __name__ == "__main__":
    unittest.main()
