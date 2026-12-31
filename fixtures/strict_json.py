"""Reads JSON as the checks need it: a field written twice is an error.

Python keeps the last one and Swift may keep the first, so a check could pass on a key that the app never uses.
"""
import json


def unique(pairs):
    fields = {}
    for name, value in pairs:
        if name in fields:
            raise ValueError(f"field {name!r} is written twice")
        fields[name] = value
    return fields


def parse(text):
    return json.loads(text, object_pairs_hook=unique)


def load(path):
    try:
        return parse(path.read_text(encoding="utf-8"))
    except ValueError as error:
        raise SystemExit(f"{path.name}: {error}")


def self_test():
    assert parse('{"a": [{"b": 1}, {"b": 2}]}') == {"a": [{"b": 1}, {"b": 2}]}
    for text in ('{"key": "a", "key": "b"}', '{"options": {"a": "1", "b": "2", "a": "3"}}', '[{"x": {"y": 1, "y": 1}}]'):
        try:
            parse(text)
        except ValueError as error:
            assert "written twice" in str(error)
        else:
            raise AssertionError(text)
