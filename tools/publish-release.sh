#!/usr/bin/env bash
# Publish a GitHub Release asset at a generic tag, creating the release if
# absent and UPDATING it in place if present. Shared by tools/release.sh
# (host) and the CI firmware-release workflow so the create/update/verify
# logic exists only once.
#
# usage: tools/publish-release.sh <tag> <title> <notes-file> <asset-file>
# env (optional):
#   REPO        owner/repo (default: git origin, or GITHUB_REPOSITORY in CI)
#   TARGET      git ref for a new release (default: master)
#   LATEST      mark as GitHub "Latest" (default: false for `stock`, true otherwise)
#   HIST_TAG    also publish the same asset at this revision tag
#               (e.g. openwrt-r0-a396f38), never marked Latest — the
#               generic tag stays the "Latest" pointer, the revision tags
#               are the downloadable history (release-policy.md taxonomy)
#   HIST_NOTES  notes file for HIST_TAG (required with HIST_TAG; its notes
#               name the revision tag, not the generic one)
#   HIST_TITLE  title for HIST_TAG (default: same as <title>)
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

publish() {
  # publishes one tag: create or update in place, then verify
  local ptag="$1" ptitle="$2" pnotes="$3" platest="$4"

  if gh release view "$ptag" --repo "$repo" >/dev/null 2>&1; then
    echo "== updating release $ptag ($repo) =="
    # Upload first (--clobber replaces a same-name asset), then prune any
    # stale names: generic tags keep exactly one asset, the image from the
    # current build.
    gh release upload "$ptag" "$asset" --repo "$repo" --clobber
    while IFS= read -r old; do
      [ -n "$old" ] && [ "$old" != "$asset_name" ] || continue
      echo "removing stale asset: $old"
      gh release delete-asset "$ptag" "$old" --repo "$repo" --yes
    done < <(gh release view "$ptag" --repo "$repo" \
      --json assets --jq '.assets[].name')
    gh release edit "$ptag" --repo "$repo" --title "$ptitle" \
      --notes-file "$pnotes" --draft=false --prerelease=false \
      --latest="$platest"
    # A generic tag is a moving pointer: re-point it at the current target
    # so /tags (and the release's commit context) reflects the LAST
    # publication, not the first one. Force is required to move a ref.
    tag_sha="$(gh api "repos/$repo/commits/$target" --jq .sha)"
    gh api -X PATCH "repos/$repo/git/refs/tags/$ptag" \
      -f sha="$tag_sha" -F force=true >/dev/null
    echo "tag $ptag moved to $target ($tag_sha)"
  else
    echo "== creating release $ptag ($repo) =="
    gh release create "$ptag" \
      --repo "$repo" \
      --target "$target" \
      --title "$ptitle" \
      --notes-file "$pnotes" \
      --latest="$platest" \
      "$asset"
  fi

  # verify-after-publish: exit code is not the end. The release must be
  # published, have exactly one asset, and that asset must be these bytes.
  # jq is the gh-bundled expression engine, also available on the runner.
  local verify
  verify="$(gh release view "$ptag" --repo "$repo" \
    --json isDraft,assets \
    --jq '.isDraft, (.assets | length), .assets[0].name, .assets[0].digest')"
  mapfile -t v <<< "$verify"
  [ "${v[0]}" = false ] || die "release $ptag is not published"
  [ "${v[1]}" = 1 ] || die "expected exactly 1 asset on $ptag, got ${v[1]}"
  [ "${v[2]}" = "$asset_name" ] \
    || die "asset name mismatch on $ptag (expected $asset_name, got ${v[2]})"
  [ "${v[3]}" = "sha256:$sum" ] \
    || die "asset digest does not match local sha256 $sum (got ${v[3]})"
  echo "release verified: $ptag, asset $asset_name, sha256 $sum"
}

publish "$tag" "$title" "$notes" "$latest"

# history twin: same bytes at a revision tag, never Latest
if [ -n "${HIST_TAG:-}" ] && [ "$HIST_TAG" != "$tag" ]; then
  [ -f "${HIST_NOTES:?HIST_TAG set but HIST_NOTES missing}" ] \
    || die "no such HIST_NOTES file: $HIST_NOTES"
  publish "$HIST_TAG" "${HIST_TITLE:-$title}" "$HIST_NOTES" false
fi
