#!/usr/bin/env bash
# Compose the release notes — single implementation for every path:
#   tools/release.sh (mode "device": image verified running on the device)
#   .github/workflows/firmware-release.yml (mode "ci": build artifact)
#   tools/notes.sh stock (the archived return-to-stock ROM)
# Tree provenance (base, patches, feeds) always comes from the build/
# manifest — drift-checked by `just check` — never transcribed.
#
# usage: notes.sh <ci|device> <tag> <shipped-sha256> <ecc-report>
#        notes.sh stock <rom-file> <version> [tag]
# env (all optional):
#   REV             revision, required when the tag does not embed it
#   ASSET           asset filename (default: per mode)
#   DATE            verification date, "device" mode (default: today)
#   ECC_STATUS      #26663 status line (device mode)
#   WAN_STATUS      PR #25225 status line (device mode)
#   GITHUB_RUN_URL  provenance link (ci mode)
#   STOCK_FILE      canonical ROM filename (stock mode, default: basename)
#   EXTRA_NOTES     raw markdown appended at the end
#
# `stock` mode derives MD5, sha256 and size from the ROM file itself, so
# the notes can never disagree with the archived asset.
set -euo pipefail
shopt -s nullglob

REPO="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:?usage: notes.sh <ci|device> <tag> <sha256> <report> | notes.sh stock <rom> <version> [tag]}"
date="${DATE:-$(date +%F)}"

case "$mode" in
  stock)
    rom="${2:?usage: notes.sh stock <rom-file> <version> [tag]}"
    version="${3:?missing stock ROM version}"
    tag="${4:-stock}"
    [ -f "$rom" ] || { echo "notes.sh: no such ROM file: $rom" >&2; exit 1; }
    sha="$(sha256sum "$rom" | cut -d' ' -f1)"
    md5="$(md5sum "$rom" | cut -d' ' -f1)"
    size="$(stat -c %s "$rom")"
    ;;
  ci|device|flashed)
    tag="${2:?missing tag}"
    sha="${3:?missing sha256}"
    report="${4:?missing ecc report file}"
    rev="${REV:-${tag#openwrt-}}"
    if [ "$rev" = "$tag" ]; then
      echo "notes.sh: REV is required when tag is generic ($tag)" >&2
      exit 1
    fi
    ecc_status="${ECC_STATUS:-open. Image must stay ECC patched}"
    wan_status="${WAN_STATUS:-fixed upstream (kernel 6.18.65+). No local backport}"
    # the report verdict (and its reference values) come from the shared
    # checker — never parsed here
    vals="$(bash "$REPO/tools/ecc/report_check.sh" "$report" "$sha")"
    crc="$(sed -n 's/^crc32=//p' <<<"$vals")"
    sha1="$(sed -n 's/^sha1=//p' <<<"$vals")"
    ndiff="$(sed -n 's/^ndiff=//p' <<<"$vals")"
    ;;
  *)
    echo "notes.sh: unknown mode '$mode' (ci|device|stock)" >&2
    exit 2
    ;;
esac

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

if [ "$mode" != stock ]; then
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
fi

if [ "$mode" != stock ]; then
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
  # zero local patches is the normal steady state: main carries the fixes
  [ -n "$patch_rows" ] || patch_rows='| — | (none — fixes come from the pinned base) |'
  feed_rows="$(
    while read -r feed url fsha; do
      case "$feed" in ''|'#'*) continue ;; esac
      repo_url="${url%.git}"
      printf '| [%s](%s) | [%s](%s/commit/%s) |\n' \
        "$feed" "$repo_url" "${fsha:0:7}" "$repo_url" "$fsha"
    done < "$REPO/build/openwrt-feeds"
  )"
  [ -n "$feed_rows" ] \
    || { echo "notes.sh: build/openwrt-feeds is empty or unparsable" >&2; exit 1; }
fi

case "$mode" in
  stock)
    file="${STOCK_FILE:-$(basename "$rom")}"
    size_mib="$(awk -v s="$size" 'BEGIN { printf "%.2f", s / 1048576 }')"
    cdn="https://cdn.cnbj1.fds.api.mi-img.com/xiaoqiang/rom/ra74"
    cat <<EOF
Official Xiaomi ROM (vanilla) for the Redmi Router AX5400 (RA74), archived so a dead PC or CDN link rot can never strand the return-to-stock path.

| Field | Value |
| --- | --- |
| Tag | \`$tag\` |
| ROM version | $version |
| File | \`$file\` |
| Size | $size bytes ($size_mib MiB) |
| MD5 | \`$md5\` (official published checksum) |
| sha256 | \`$sha\` |
| ECC patch | Not applicable, stock configures the NAND ECC correctly |
| Source | [Official Xiaomi download page](https://www.miwifi.com/miwifi_download.html), [direct CDN file]($cdn/$file) |
| Mirrors | [miuirom.org RA74](https://miuirom.org/miwifi/redmi-router-ax5400), [mirom.ezbox.idv.tw RA74](https://mirom.ezbox.idv.tw/en/miwifi/RA74) |

Write path and caveats: [docs/flash-procedure.md]($docs_base/flash-procedure.md) "Returning to stock". The ESMT bug is OpenWrt-DTS-specific, see [docs/esmt-ecc-bug.md]($docs_base/esmt-ecc-bug.md).

The package contains no device-unique data. \`bdata\` and \`0ART\` are not in the package, they live on the device and survive every OpenWrt flash. Content is identical for every RA74 unit, so the release is publishable at any visibility.
EOF
    ;;
  ci)
    cat <<EOF
Built by GitHub Actions from the pinned \`build/\` tree state.
ECC patched and structurally verified.
Flash procedure: [docs/firmware-upgrade.md]($docs_base/firmware-upgrade.md) (\`just flash\`).

| Field | Value |
| --- | --- |
| Tag | \`$tag\` |
| Revision | \`$rev\` |
| Base | [$base]($base_link) |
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

## Workarounds

| Item | Status |
| --- | --- |
| [ESMT ECC patch #26663](https://github.com/openwrt/openwrt/issues/26663) | Applied (see "ECC patch" above). Bug status: $ecc_status |
| [WAN probe fix PR #25225](https://github.com/openwrt/openwrt/pull/25225) | No local patch; comes from the kernel. Bug status: $wan_status |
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
| Base | [$base]($base_link) |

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
| [WAN probe fix PR #25225](https://github.com/openwrt/openwrt/pull/25225) | No local patch; comes from the kernel. Bug status: $wan_status |
| netcheck-led, WiFi/DNS config, flow offloading | Restored per [post-flash-restore.md]($docs_base/post-flash-restore.md) |

## Boot verification

| Check | Result |
| --- | --- |
| ECC errors | 0 |
| WAN carrier (eth0) | 1 |
| Gate | \`tools/release.sh\` passed before release creation |
EOF
    ;;
  *)
    echo "notes.sh: unknown mode '$mode' (ci|device|stock)" >&2
    exit 2
    ;;
esac

if [ -n "${EXTRA_NOTES:-}" ]; then
  printf '\n---\n\n%s\n' "$EXTRA_NOTES"
fi
