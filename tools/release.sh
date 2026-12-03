#!/usr/bin/env bash
# Create the openwrt-<rev> release for the image RUNNING on the router
# (release-policy.md, "Creating an openwrt-<rev> release"). Automates §7
# of docs/firmware-upgrade.md. HOST-SIDE on purpose: gh and ssh are
# credentials and stay off the container (docs/tooling.md); the ECC
# re-verification is delegated to `just ecc-patch` (container).
#
# Gates (all must pass before gh is called):
#   1. image must be */patched.bin with a sibling original.bin (§3 layout)
#   2. router healthy NOW: ecc errors 0 + eth0 carrier 1 (§5 signature)
#   3. REV read from the router itself (ubus board release.revision)
#   4. ECC patch re-run is deterministic: just ecc-patch(original) must
#      produce bytes identical to the image being released (catches any
#      post-flash modification of the file)
#   5. the tag must not exist yet (releases are immutable; re-flashing
#      the same rev reuses the existing release — no-op, exit 0)
#
# Usage:
#   tools/release.sh firmware/<date>/patched.bin [flags]
#   (via: just release firmware/<date>/patched.bin [flags])
#
# Flags:
#   --tag TAG             override the openwrt-<REV> default (rare)
#   --asset-name NAME     release asset filename (default derived from REV)
#   --ecc-bug-status TEXT #26663 status for the notes — CHECK the release-
#                         policy.md decision matrix BEFORE running;
#                         default assumes it is still open
#   --wan-bug-status TEXT PR #25225 status for the notes (default: open)
#   --notes-file FILE     markdown appended to the generated notes
#   --dry-run             do everything except the gh release create
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
ROUTER="${ROUTER:-root@192.168.0.1}"
SSH="ssh -o BatchMode=yes"

die() { echo "refusing: $*" >&2; exit 1; }

image="" tag="" asset="" notes_extra="" dry=0
ecc_status="open (openwrt/openwrt#26663 — image must stay ECC-patched)"
wan_status="not merged (openwrt/openwrt PR #25225 open; backport carried in the build tree)"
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

tag="${tag:-openwrt-$rev}"
asset="${asset:-openwrt-${rev}-sysupgrade-ecc-patched.bin}"
repo="$(git -C "$REPO" remote get-url origin \
  | sed -E 's#^git@github.com:##; s#^https://github.com/##; s#\.git$##')"

# --- gate 5: immutability ---------------------------------------------------
if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  echo "release $tag already exists (immutable) — re-flashing the same rev reuses it; nothing to do"
  exit 0
fi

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
ECC_STATUS="$ecc_status" WAN_STATUS="$wan_status" \
  bash "$REPO/tools/notes.sh" flashed "$tag" "$sum" \
    "$tmpdir/ecc-report.txt" > "$notes"
if [ -n "$notes_extra" ]; then
  { echo; echo '---'; echo; cat "$notes_extra"; } >> "$notes"
fi

if [ "$dry" = 1 ]; then
  echo
  echo "DRY RUN — would create release '$tag' (repo $repo) with asset '$asset'"
  echo "===== notes ====="
  cat "$notes"
  exit 0
fi

echo "== gh release create $tag =="
upload="$tmpdir/$asset"
cp "$image" "$upload"
gh release create "$tag" \
  --repo "$repo" \
  --title "OpenWrt $rev (ECC-patched)" \
  --notes-file "$notes" \
  "$upload"
# verify-after-publish: the create exit code is not the end (release
# skill, dev-discipline) — confirm the asset and its digest
gh release view "$tag" --repo "$repo" \
  --json assets --jq '.assets[0] | "\(.name) \(.digest)"' \
  > "$tmpdir/created.txt"
created_digest="$(cut -d' ' -f2 "$tmpdir/created.txt")"
expected_digest="sha256:$sum"
[ "$created_digest" = "$expected_digest" ] \
  || die "uploaded asset digest $created_digest != local sha256 $expected_digest"
echo "release verified: $tag, asset $(cat "$tmpdir/created.txt")"
git -C "$REPO" fetch --tags origin
echo "created $tag (asset: $asset)"
