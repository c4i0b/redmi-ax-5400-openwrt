#!/usr/bin/env bash
# Compose the release notes — single implementation for both paths:
#   tools/release.sh (mode "device": image verified running on the device)
#   .github/workflows/firmware-release.yml (mode "ci": build artifact)
# Tree provenance (base, patches, feeds) always comes from the build/
# manifest — drift-checked by `just check` — never transcribed.
#
# usage: notes.sh <ci|device> <tag> <shipped-sha256> <ecc-report>
# env (all optional):
#   REV             revision, required with a generic tag (`openwrt`)
#   ASSET           asset filename (default: per mode)
#   DATE            verification date, "device" mode (default: today)
#   ECC_STATUS      #26663 status line (device mode)
#   WAN_STATUS      PR #25225 status line (device mode)
#   GITHUB_RUN_URL  provenance link (ci mode)
#   EXTRA_NOTES     raw markdown appended at the end
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:?usage: notes.sh <ci|device> <tag> <sha256> <report>}"
tag="${2:?missing tag}"
sha="${3:?missing sha256}"
report="${4:?missing ecc report file}"
rev="${REV:-${tag#openwrt-}}"
if [ "$rev" = "$tag" ]; then
  echo "notes.sh: REV is required when tag is generic ($tag)" >&2
  exit 1
fi
date="${DATE:-$(date +%F)}"
ecc_status="${ECC_STATUS:-open. Image must stay ECC patched}"
wan_status="${WAN_STATUS:-not merged. Backport carried in the build tree}"

# the report verdict (and its reference values) come from the shared
# checker — never parsed here
vals="$(bash "$REPO/tools/ecc/report_check.sh" "$report" "$sha")"
crc="$(sed -n 's/^crc32=//p' <<<"$vals")"
sha1="$(sed -n 's/^sha1=//p' <<<"$vals")"
ndiff="$(sed -n 's/^ndiff=//p' <<<"$vals")"

base="$(tr -d '[:space:]' < "$REPO/build/openwrt-base")"
base_link="https://github.com/openwrt/openwrt/commit/$base"
if [ -n "${GITHUB_REPOSITORY:-}" ]; then
  repo_slug="$GITHUB_REPOSITORY"
else
  repo_slug="$(git -C "$REPO" remote get-url origin \
    | sed -E 's#^git@github.com:##; s#^https://github.com/##; s#\.git$##')"
fi
patch_base="https://github.com/$repo_slug/blob/master/build/patches"
docs_base="https://github.com/$repo_slug/blob/master/docs"
# format-patch wraps long subjects (RFC822 continuation lines) - join

if [ -z "${ASSET:-}" ]; then
  case "$mode" in
    ci)
      ASSET="openwrt-qualcommax-ipq50xx"
      ASSET="${ASSET}-xiaomi_redmi-ax5400-squashfs-sysupgrade"
      ASSET="${ASSET}-ecc-patched.bin"
      ;;
    device|flashed) ASSET="openwrt-${rev}-sysupgrade-ecc-patched.bin" ;;
  esac
fi
pub_asset="$ASSET"
if [ "$mode" = "ci" ] && [[ $pub_asset != *-ecc-patched.bin ]]; then
  pub_asset="${pub_asset}-ecc-patched.bin"
fi

patch_rows="$(
  i=1
  for p in "$REPO"/build/patches/*.patch; do
    subj="$(awk '/^Subject: / {
      sub(/^Subject: (\[PATCH [0-9]+(\/[0-9]+)?\] )?/, "")
      line = $0
      getline
      while ($0 ~ /^ /) { sub(/^ /, ""); line = line " " $0; getline }
      gsub(/\|/, "\\|", line)
      print line
      exit
    }' "$p")"
    printf '| %s | [%s](%s/%s) |\n' \
      "$i" "$subj" "$patch_base" "$(basename "$p")"
    i=$((i + 1))
  done
)"
feed_rows="$(
  while read -r feed url fsha; do
    case "$feed" in ''|'#'*) continue ;; esac
    repo_url="${url%.git}"
    printf '| [%s](%s) | [%s](%s/commit/%s) |\n' \
      "$feed" "$repo_url" "${fsha:0:7}" "$repo_url" "$fsha"
  done < "$REPO/build/openwrt-feeds"
)"
[ -n "$patch_rows" ] && [ -n "$feed_rows" ] \
  || { echo "notes.sh: build/ manifest is empty or unparsable" >&2; exit 1; }

case "$mode" in
  ci)
    cat <<EOF
Built by GitHub Actions from the pinned \`build/\` tree state.
ECC patched and structurally verified.
Flash procedure: [\`docs/firmware-upgrade.md\`]($docs_base/firmware-upgrade.md) (\`just flash\`).

| Field | Value |
| --- | --- |
| Tag | \`$tag\` |
| Revision | \`$rev\` |
| Base | [\`$base\`]($base_link) |
| Asset | \`$pub_asset\` |
| sha256 | \`$sha\` |

## Patches

| # | Subject |
| --- | --- |
$patch_rows

## Feeds

| Feed | Commit |
| --- | --- |
$feed_rows

## ECC patch

| Field | Value |
| --- | --- |
| Status | Applied (DTB only, nand-ecc-strength 8 to 4). [openwrt/openwrt#26663](https://github.com/openwrt/openwrt/issues/26663) |
| Bytes differing | $ndiff |
| DTB crc32 | \`$crc\` |
| DTB sha1 | \`$sha1\` |
| Verification | Passed (see ecc-report artifact) |
EOF
    if [ -n "${GITHUB_RUN_URL:-}" ]; then
      cat <<EOF

## Provenance

| Field | Value |
| --- | --- |
| Build run | $GITHUB_RUN_URL |
| Artifact check | Release job re-ran the ECC patcher and confirmed the shipped bytes |
EOF
    fi
    ;;
  device|flashed)
    cat <<EOF
| Field | Value |
| --- | --- |
| Tag | \`$tag\` |
| Revision | \`$rev\` |
| Verified on device | $date |
| Asset | \`$pub_asset\` |
| sha256 | \`$sha\` |
| Base | [\`$base\`]($base_link) |

## Patches

| # | Subject |
| --- | --- |
$patch_rows

## Feeds

| Feed | Commit |
| --- | --- |
$feed_rows

## ECC patch

| Field | Value |
| --- | --- |
| Status | Applied (DTB only, nand-ecc-strength 8 to 4). [openwrt/openwrt#26663](https://github.com/openwrt/openwrt/issues/26663) |
| Bytes differing | $ndiff |
| DTB crc32 | \`$crc\` |
| DTB sha1 | \`$sha1\` |

## Workarounds

| Item | Status |
| --- | --- |
| [ECC patch #26663](https://github.com/openwrt/openwrt/issues/26663) | Applied. Bug status: $ecc_status |
| [WAN probe fix backport PR #25225](https://github.com/openwrt/openwrt/pull/25225) | Applied, built from our tree. Bug status: $wan_status |
| netcheck-led, WiFi/DNS config, flow offloading | Restored per [\`post-flash-restore.md\`]($docs_base/post-flash-restore.md) |

## Boot verification

| Check | Result |
| --- | --- |
| ECC errors | 0 |
| WAN carrier (eth0) | 1 |
| Gate | \`tools/release.sh\` passed before release creation |
EOF
    ;;
  *)
    echo "notes.sh: unknown mode '$mode' (ci|device)" >&2
    exit 2
    ;;
esac

if [ -n "${EXTRA_NOTES:-}" ]; then
  printf '\n---\n\n%s\n' "$EXTRA_NOTES"
fi
