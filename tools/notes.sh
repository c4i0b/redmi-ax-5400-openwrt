#!/usr/bin/env bash
# Compose the release notes — single implementation for both paths:
#   tools/release.sh (mode "flashed": the image running on the device)
#   .github/workflows/firmware-release.yml (mode "ci": build artifact)
# Tree provenance (base, patches, feeds) always comes from the build/
# manifest — drift-checked by `just check` — never transcribed.
#
# usage: notes.sh <ci|flashed> <tag> <shipped-sha256> <ecc-report>
# env (all optional):
#   ASSET           asset filename (default: per mode)
#   DATE            flashed date, "flashed" mode (default: today)
#   ECC_STATUS      #26663 status line (flashed mode)
#   WAN_STATUS      PR #25225 status line (flashed mode)
#   GITHUB_RUN_URL  provenance link (ci mode)
#   EXTRA_NOTES     raw markdown appended at the end
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:?usage: notes.sh <ci|flashed> <tag> <sha256> <report>}"
tag="${2:?missing tag}"
sha="${3:?missing sha256}"
report="${4:?missing ecc report file}"
rev="${tag#openwrt-}"
date="${DATE:-$(date +%F)}"
ecc_status="${ECC_STATUS:-open (openwrt/openwrt#26663 — image must stay
ECC-patched)}"
wan_status="${WAN_STATUS:-not merged (openwrt/openwrt PR #25225 open;
backport carried in the build tree)}"

# the report verdict (and its reference values) come from the shared
# checker — never parsed here
vals="$(bash "$REPO/tools/ecc/report_check.sh" "$report" "$sha")"
crc="$(sed -n 's/^crc32=//p' <<<"$vals")"
sha1="$(sed -n 's/^sha1=//p' <<<"$vals")"
ndiff="$(sed -n 's/^ndiff=//p' <<<"$vals")"

base="$(tr -d '[:space:]' < "$REPO/build/openwrt-base")"
# format-patch wraps long subjects (RFC822 continuation lines) — join
patch_list="$(
  for p in "$REPO"/build/patches/*.patch; do
    awk '/^Subject: / {
      sub(/^Subject: (\[PATCH [0-9]+(\/[0-9]+)?\] )?/, "")
      line = $0
      getline
      while ($0 ~ /^ /) { sub(/^ /, ""); line = line " " $0; getline }
      print "- " line
      exit
    }' "$p"
  done
)"
feeds_list="$(
  while read -r feed _url fsha; do
    case "$feed" in ''|'#'*) continue ;; esac
    echo "- $feed @ $fsha"
  done < "$REPO/build/openwrt-feeds"
)"
[ -n "$patch_list" ] && [ -n "$feeds_list" ] \
  || { echo "notes.sh: build/ manifest is empty or unparsable" >&2; exit 1; }

if [ -z "${ASSET:-}" ]; then
  case "$mode" in
    ci)
      ASSET="openwrt-qualcommax-ipq50xx"
      ASSET="${ASSET}-xiaomi_redmi-ax5400-squashfs-sysupgrade"
      ASSET="${ASSET}-ecc-patched.bin"
      ;;
    flashed) ASSET="openwrt-${rev}-sysupgrade-ecc-patched.bin" ;;
  esac
fi

case "$mode" in
  ci)
    cat <<EOF
# OpenWrt $rev — CI build, ready to download and flash

Built by GitHub Actions from the pinned tree state (\`build/\`) — the
same tree the local runbook builds. ECC-patched and structurally
verified. Flash per firmware-upgrade.md §4-§6b (\`just flash\`).

Built from OpenWrt main \`$base\` plus the pinned local patches:
$patch_list

Feeds (pinned):
$feeds_list

ECC patch: APPLIED — DTB-only, nand-ecc-strength 8->4: $ndiff bytes
differ from the unpatched build, DTB crc32 $crc, sha1 $sha1 (structural
verification passed; see the run's ecc-report).

sha256 (\`$ASSET\`): \`$sha\`
EOF
    if [ -n "${GITHUB_RUN_URL:-}" ]; then
      cat <<EOF

Build provenance: $GITHUB_RUN_URL — the release job re-verified the
artifact: the ECC patcher reproduces the shipped bytes exactly.
EOF
    fi
    cat <<EOF

Flash checklist (owner):
1. Download the asset, verify the sha256 above.
2. \`mkdir -p firmware/<date> && cp <asset> firmware/<date>/patched.bin\`,
   then \`just flash firmware/<date>/patched.bin\` (§4).
3. §5 health checks + §6b restore runbook.
4. Flash failed or rolled back? \`gh release delete $tag\` — no release
   for an image that never ran on the device.
EOF
    ;;
  flashed)
    cat <<EOF
# OpenWrt $rev, flashed $date

Image flashed and running on the device: $ASSET (content: the §3
patched.bin), sha256: $sha ($ndiff bytes differ from the unpatched
build; DTB hashes crc32 $crc / sha1 $sha1).

Built from OpenWrt main \`$base\` plus the pinned local patches:
$patch_list

Feeds (pinned):
$feeds_list

Workarounds evaluated:
- ECC patch: APPLIED (#26663 status: $ecc_status)
- WAN probe-fix backport: APPLIED — image built from our tree
  (PR #25225 status: $wan_status)
- netcheck-led, WiFi/DNS config, flow offloading: restored per
  post-flash-restore.md runbook

Boot verification at release time: ecc errors 0, WAN carrier 1 (both
gated by tools/release.sh before this release was created).
EOF
    ;;
  *)
    echo "notes.sh: unknown mode '$mode' (ci|flashed)" >&2
    exit 2
    ;;
esac

if [ -n "${EXTRA_NOTES:-}" ]; then
  printf '\n---\n\n%s\n' "$EXTRA_NOTES"
fi
