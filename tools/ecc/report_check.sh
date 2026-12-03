#!/usr/bin/env bash
# Shared verdict for an ECC patcher report (tools/ecc/
# ecc_patch_selfbuilt.py stdout), used by BOTH release paths:
# tools/release.sh (local, flashed image) and the CI firmware-release
# workflow. One implementation, no gate drift.
#
# usage: report_check.sh <report-file> <shipped-sha256> [rerun-bin]
#   report-file     captured patcher stdout (CRLF tolerated)
#   shipped-sha256  sha256 of the image being released
#   rerun-bin       optional fresh patcher(original) output: when given,
#                   its sha256 must equal shipped-sha256 (deterministic
#                   re-verification — the fail-closed gate)
# stdout: crc32=... sha1=... ndiff=... (reference values for notes)
# exit 0 iff every check passes
set -euo pipefail

report="${1:?usage: report_check.sh <report> <shipped-sha256> [rerun]}"
shipped="${2:?missing shipped sha256}"
rerun="${3:-}"

clean="$(mktemp)"
trap 'rm -f "$clean"' EXIT
tr -d '\r' < "$report" > "$clean"

grep -q '^VERIFICATION PASSED$' "$clean" \
  || { echo "report_check: no VERIFICATION PASSED in $report" >&2; exit 1; }

crc="$(sed -n 's/^  DTB crc32 = //p' "$clean")"
sha1="$(sed -n 's/^  DTB sha1  = //p' "$clean")"
ndiff="$(sed -n 's/^bytes differing: \([0-9]*\).*/\1/p' "$clean")"
[ -n "$crc" ] && [ -n "$sha1" ] && [ -n "$ndiff" ] \
  || { echo "report_check: cannot parse the DTB reference values" >&2; exit 1; }

if [ -n "$rerun" ]; then
  got="$(sha256sum "$rerun" | cut -d' ' -f1)"
  [ "$got" = "$shipped" ] || {
    echo "report_check: ECC re-run $got != shipped $shipped" >&2
    exit 1
  }
fi

echo "crc32=$crc"
echo "sha1=$sha1"
echo "ndiff=$ndiff"
