#!/usr/bin/env bash
# bash -n every shell script in the repo (syntax gate, wired into
# `just check` / the pre-commit hook). Catches the broken-quoting /
# typo class of errors before they reach CI.
set -euo pipefail
cd "$(dirname "$0")/../.."
shopt -s nullglob
files=(tools/*.sh tools/checks/*.sh .githooks/*)
[ "${#files[@]}" -gt 0 ] || { echo "no shell scripts found?"; exit 1; }
for f in "${files[@]}"; do
  bash -n "$f" || { echo "syntax error: $f"; exit 1; }
done
echo "shell syntax OK (${#files[@]} files)"
