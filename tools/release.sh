#!/usr/bin/env bash
# Update the generic `openwrt` release with the image RUNNING on the
# router (release-policy.md, "Creating an `openwrt` release"). Automates
# §7 of docs/firmware-upgrade.md. HOST-SIDE on purpose: gh and ssh are
# credentials and stay off the container (docs/tooling.md); the ECC
# re-verification is delegated to `just ecc-patch` (container).
#
# Gates (all must pass before gh is called):
#   1. image must be */patched.bin with a sibling original.bin (§3 layout)
#   2. router healthy NOW: ecc errors 0 + eth0 carrier 1 (§5 signature)
#   3. REV read from the router itself (ubus board release.revision), kept
#      in the notes while the tag stays generic
#   4. ECC patch re-run is deterministic: just ecc-patch(original) must
#      produce bytes identical to the image being released (catches any
#      post-flash modification of the file)
#   5. publishing is delegated to tools/publish-release.sh (one shared
#      create/update/verify implementation for host and CI)
#
# Usage:
#   tools/release.sh firmware/<date>/patched.bin [flags]
#   (via: just release firmware/<date>/patched.bin [flags])
#
# Flags:
#   --tag TAG             override the `openwrt` default (rare)
#   --asset-name NAME     release asset filename (default derived from REV)
#   --ecc-bug-status TEXT #26663 status for the notes — CHECK the release-
#                         policy.md decision matrix BEFORE running;
#                         default assumes it is still open
#   --wan-bug-status TEXT PR #25225 status for the notes — CHECK the release-
#                         policy.md decision matrix BEFORE running;
#                         default assumes it is fixed upstream
#   --notes-file FILE     markdown appended to the generated notes
#   --dry-run             do everything except the gh release create
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
ROUTER="${ROUTER:-root@192.168.0.1}"
SSH="ssh -o BatchMode=yes"

die() { echo "refusing: $*" >&2; exit 1; }

image="" tag="" asset="" notes_extra="" dry=0
ecc_status="open. Image must stay ECC patched"
wan_status="fixed upstream (kernel 6.18.65+). No local backport"
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)             tag="${2:?}"; shift 2 ;;
    --asset-name)      asset="${2:?}"; shift 2 ;;
    --ecc-bug-status)  ecc_status="${2:?}"; shift 2 ;;
    --wan-bug-status)  wan_status="${2:?}"; shift 2 ;;
    --notes-file)      notes_extra="${2:?}"; shift 2 ;;
    --dry-run)         dry=1; shift ;;
    -*) die "unknown flag: $1 (see header comment for usage)" ;;
    *)  [ -z "$image" ] || die "unexpected extra argument: $1"
        image="$1"; shift ;;
  esac
done
[ -n "$image" ] || die "usage: tools/release.sh firmware/<date>/patched.bin [flags]"

# --- gate 1: §3 layout -----------------------------------------------------
case "$image" in
  */patched.bin) ;;
  *) die "release only takes ecc-patch outputs (*/patched.bin), like 'just flash'" ;;
esac
image="$(readlink -f "$image")"
dir="$(dirname "$image")"
orig="$dir/original.bin"
[ -f "$image" ] || die "no such file: $image"
[ -f "$orig" ]  || die "missing sibling $orig (the §3 unpatched build)"

# --- gates 2+3: router health + revision from the device ------------------
echo "== router health gate (§5) =="
mapfile -t hw < <($SSH "$ROUTER" '
  ubus call system board | jsonfilter -e "@.release.revision"
  dmesg | grep -ci "ecc error" || true
  cat /sys/class/net/eth0/carrier')
[ "${#hw[@]}" -eq 3 ] || die "unexpected output from the router (got ${#hw[@]} lines)"
rev="${hw[0]}" ecc="${hw[1]}" carrier="${hw[2]}"
echo "rev=$rev ecc_errors=$ecc carrier=$carrier"
[ "$ecc" = 0 ]     || die "router reports $ecc ecc errors — not a healthy boot, no release"
[ "$carrier" = 1 ] || die "eth0 carrier is $carrier — WAN not up, no release"
[[ "$rev" =~ ^r[0-9]+-[0-9a-f]+$ ]] || die "unexpected revision from the router: '$rev'"

tag="${tag:-openwrt}"
asset="${asset:-openwrt-${rev}-sysupgrade-ecc-patched.bin}"

# --- gate 4: deterministic ECC re-verification -----------------------------
echo "== ECC re-verification (just ecc-patch $orig) =="
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT
before="$(sha256sum "$image" | cut -d' ' -f1)"
( cd "$REPO" && just ecc-patch "$orig" ) > "$tmpdir/ecc-report.txt" 2>&1 \
  || { cat "$tmpdir/ecc-report.txt"; die "ECC re-verification failed"; }
# shared verdict (with the deterministic re-run compare) — same checker
# as the CI release job, one implementation (tools/ecc/report_check.sh)
if ! bash "$REPO/tools/ecc/report_check.sh" \
     "$tmpdir/ecc-report.txt" "$before" "$image" \
     > "$tmpdir/report-vals.txt"; then
  cat "$tmpdir/ecc-report.txt"
  die "ECC re-verification failed (report or determinism)"
fi

# --- notes: shared generator (tools/notes.sh, also used by CI) -----
sum="$before"
notes="$tmpdir/notes.md"
REV="$rev" ECC_STATUS="$ecc_status" WAN_STATUS="$wan_status" \
  bash "$REPO/tools/notes.sh" device "$tag" "$sum" \
    "$tmpdir/ecc-report.txt" > "$notes"
if [ -n "$notes_extra" ]; then
  { echo; echo '---'; echo; cat "$notes_extra"; } >> "$notes"
fi

# history twin: same asset at a revision tag (release-policy.md taxonomy)
hist_tag="openwrt-$rev"
hist_notes="$tmpdir/notes-hist.md"
REV="$rev" ECC_STATUS="$ecc_status" WAN_STATUS="$wan_status" \
  bash "$REPO/tools/notes.sh" device "$hist_tag" "$sum" \
    "$tmpdir/ecc-report.txt" > "$hist_notes"
if [ -n "$notes_extra" ]; then
  { echo; echo '---'; echo; cat "$notes_extra"; } >> "$hist_notes"
fi

if [ "$dry" = 1 ]; then
  echo
  echo "DRY RUN — would publish release '$tag' (+ history '$hist_tag')"
  echo "with asset '$asset'"
  echo "===== notes ====="
  cat "$notes"
  exit 0
fi

upload="$tmpdir/$asset"
cp "$image" "$upload"
HIST_TAG="$hist_tag" HIST_NOTES="$hist_notes" \
  bash "$REPO/tools/publish-release.sh" "$tag" \
    "OpenWrt $rev (ECC-patched)" "$notes" "$upload"
