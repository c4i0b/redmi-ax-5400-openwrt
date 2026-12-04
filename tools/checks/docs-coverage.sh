#!/usr/bin/env bash
# Docs coverage: every docs/*.md must be referenced from README.md (the
# repo's index) or AGENTS.md — a doc nobody links is dead by definition.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fail=0

while IFS= read -r doc; do
    name="$(basename "$doc" .md)"
    grep -q -- "$name" "$root/README.md" "$root/AGENTS.md" \
        || { echo "FAIL: $doc not referenced from README.md or AGENTS.md"; fail=1; }
done < <(find "$root/docs" -maxdepth 1 -name '*.md' | sort)

[ "$fail" -eq 0 ] && echo "docs coverage: ALL DOCS LINKED"
exit "$fail"
