#!/bin/sh
# Xcode Cloud post-clone hook: validates curriculum and fixture invariants before building or testing.
set -eu

REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$REPO_ROOT"

# check_questions.py compares released questions against v* git tags; fetch tags if Xcode Cloud cloned shallowly.
if [ -z "$(git tag --list 'v*' 2>/dev/null || true)" ]; then
    git fetch --tags --quiet 2>/dev/null || true
fi

echo "Running Dendrite curriculum and fixture checks..."
python3 fixtures/check.py
python3 fixtures/check_amino_acids.py
python3 fixtures/check_functional_groups.py
python3 fixtures/check_cards.py
python3 fixtures/check_questions.py
python3 fixtures/check_questions.py --self-test
python3 fixtures/check_lessons.py
python3 fixtures/check_lessons.py --self-test
python3 fixtures/check_equations.py
python3 fixtures/check_equations.py --self-test
python3 fixtures/check_pathways.py
python3 fixtures/check_pathways.py --self-test
python3 fixtures/check_passages.py
python3 fixtures/check_passages.py --self-test
python3 fixtures/check_ideas.py
python3 fixtures/check_ideas.py --self-test
python3 fixtures/check_search_words.py
python3 fixtures/check_search_words.py --self-test
python3 fixtures/check_evidence.py --self-test
echo "All Dendrite curriculum and fixture checks passed."
