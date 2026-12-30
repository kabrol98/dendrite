"""Smoke check synthetic references and the two pilot selections."""
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
graph = json.loads((root / "curriculum/sample.json").read_text())
session = json.loads((root / "fixtures/session.json").read_text())
topics = set(graph["topics"])
assert all(a in topics and b in topics for a, _, b in graph["edges"])
neighbors = {b for a, _, b in graph["edges"] if a == session["topic"]}
events = session["events"]
assert all(e["topic"] in topics for e in events)
assert len({e["id"] for e in events}) == len(events)
assert [e["id"] for e in events if e["topic"] in neighbors] == session["expected_context"]
assert [e["id"] for e in events if e.get("correct") is False] == session["expected_review"]
print("Pilot context and review fixtures passed")
