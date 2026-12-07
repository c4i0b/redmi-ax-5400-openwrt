#!/usr/bin/env bash
# Publish a GitHub Release asset at a generic tag, creating the release if
# absent and UPDATING it in place if present. Shared by tools/release.sh
# (host) and the CI firmware-release workflow so the create/update/verify
# logic exists only once.
#
# usage: tools/publish-release.sh <tag> <title> <notes-file> <asset-file>
# env (optional):
#   REPO    owner/repo (default: git origin, or GITHUB_REPOSITORY in CI)
#   TARGET  git ref for a new release (default: master)
#   LATEST  mark as GitHub "Latest" (default: false for `stock`, true otherwise)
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
  echo "== updating release $tag ($repo) =="
  # Upload first (--clobber replaces a same-name asset), then prune any
  # stale names: generic tags keep exactly one asset, the image from the
  # current build.
  gh release upload "$tag" "$asset" --repo "$repo" --clobber
  while IFS= read -r old; do
    [ -n "$old" ] && [ "$old" != "$asset_name" ] || continue
    echo "removing stale asset: $old"
    gh release delete-asset "$tag" "$old" --repo "$repo" --yes
  done < <(gh release view "$tag" --repo "$repo" \
    --json assets --jq '.assets[].name')
  gh release edit "$tag" --repo "$repo" --title "$title" \
    --notes-file "$notes" --draft=false --prerelease=false \
    --latest="$latest"
  # A generic tag is a moving pointer: re-point it at the current target
  # so /tags (and the release's commit context) reflects the LAST
  # publication, not the first one. Force is required to move a ref.
  tag_sha="$(gh api "repos/$repo/commits/$target" --jq .sha)"
  gh api -X PATCH "repos/$repo/git/refs/tags/$tag" \
    -f sha="$tag_sha" -F force=true >/dev/null
  echo "tag $tag moved to $target ($tag_sha)"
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
