#!/usr/bin/env bash
# Publish a firmware GitHub Release — APPEND-ONLY, the standard model:
# one versioned tag per build (e.g. openwrt-r0-a396f38), created once and
# never altered; GitHub marks the newest as "Latest" automatically and
# /releases/latest is the stable pointer (release-policy.md taxonomy).
# Shared by tools/release.sh (host) and the CI firmware-release workflow
# so the create/verify logic exists only once.
#
# usage: tools/publish-release.sh <tag> <title> <notes-file> <asset-file>
# env (optional):
#   REPO    owner/repo (default: git origin, or GITHUB_REPOSITORY in CI)
#   TARGET  git ref the tag points at (default: master)
#   LATEST  mark as GitHub "Latest" (default: false for `stock`, true otherwise)
#
# The `stock` release is the one exception to append-only: it is a mutable
# channel by policy (replaced when the official ROM version changes), so
# an existing `stock` release is updated in place. Firmware tags are never
# updated.
set -euo pipefail

die() { echo "publish-release: $*" >&2; exit 1; }

tag="${1:?usage: publish-release.sh <tag> <title> <notes> <asset>}"
title="${2:?missing title}"
notes="${3:?missing notes file}"
asset="${4:?missing asset file}"

[ -f "$notes" ] || die "no such notes file: $notes"
[ -f "$asset" ] || die "no such asset: $asset"

if [ -n "${REPO:-}" ]; then
  repo="$REPO"
elif [ -n "${GITHUB_REPOSITORY:-}" ]; then
  repo="$GITHUB_REPOSITORY"
else
  repo="$(git remote get-url origin \
    | sed -E 's#^git@github.com:##; s#^https://github.com/##; s#\.git$##')"
fi
target="${TARGET:-master}"
latest="${LATEST:-true}"
[ "$tag" = "stock" ] && latest="${LATEST:-false}"
asset_name="$(basename "$asset")"
sum="$(sha256sum "$asset" | cut -d' ' -f1)"

if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  if [ "$tag" = "stock" ]; then
    echo "== updating the stock channel release ($repo) =="
    # the ROM channel: same asset name is replaced, notes refreshed
    gh release upload "$tag" "$asset" --repo "$repo" --clobber
    gh release edit "$tag" --repo "$repo" --title "$title" \
      --notes-file "$notes" --draft=false --prerelease=false \
      --latest=false
    echo "stock channel updated: $tag"
  else
    # a firmware tag is immutable history: the same revision tag only
    # legitimately exists if THIS build is the bytes already published
    # (retry after a release-job failure). Anything else is a mistake.
    published="$(gh release view "$tag" --repo "$repo" \
      --json assets --jq '.assets[0].digest // "none"')"
    if [ "$published" = "sha256:$sum" ]; then
      echo "release $tag already exists with these exact bytes — nothing to do"
      exit 0
    fi
    die "release $tag exists with different bytes ($published != sha256:$sum) — firmware releases are append-only; use a new tag"
  fi
else
  echo "== creating release $tag ($repo) =="
  gh release create "$tag" \
    --repo "$repo" \
    --target "$target" \
    --title "$title" \
    --notes-file "$notes" \
    --latest="$latest" \
    "$asset"
fi

# verify-after-publish: exit code is not the end. The release must be
# published, have exactly one asset, and that asset must be these bytes.
# jq is the gh-bundled expression engine, also available on the runner.
verify="$(gh release view "$tag" --repo "$repo" \
  --json isDraft,assets \
  --jq '.isDraft, (.assets | length), .assets[0].name, .assets[0].digest')"
mapfile -t v <<< "$verify"
[ "${v[0]}" = false ] || die "release $tag is not published"
[ "${v[1]}" = 1 ] || die "expected exactly 1 asset on $tag, got ${v[1]}"
[ "${v[2]}" = "$asset_name" ] \
  || die "asset name mismatch on $tag (expected $asset_name, got ${v[2]})"
[ "${v[3]}" = "sha256:$sum" ] \
  || die "asset digest does not match local sha256 $sum (got ${v[3]})"
echo "release verified: $tag, asset $asset_name, sha256 $sum"
