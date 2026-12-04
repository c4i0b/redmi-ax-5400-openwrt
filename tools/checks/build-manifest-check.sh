#!/usr/bin/env bash
# Keep the CI build manifest (build/) in sync with the local build tree
# (AGENTS.md rule: OpenWrt main + the local commits exported in
# build/patches/, possibly none). Any drift fails `just check`. Checks:
#   1. tree HEAD~N == build/openwrt-base (the pinned main commit)
#   2. patch count in build/patches/ == local commit count on the base
#   3. applying build/patches/ to the base reproduces the tree's diff
#      exactly (temp git worktree, cleaned up on exit)
#   4. build/config-ra74 == scripts/diffconfig.sh of the tree's .config
#   5. every feed in build/openwrt-feeds == that feed's checkout in the
#      tree's feeds/
set -euo pipefail

# When run from .githooks/pre-commit, git exports repo-scoped vars
# (GIT_INDEX_FILE, GIT_DIR...) that break git operations in OTHER
# repos — this script drives git in the openwrt tree. Scrub them.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX GIT_QUARANTINE_PATH \
  GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
  GIT_CONFIG_PARAMETERS GIT_COMMON_DIR 2>/dev/null || true

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TREE="${OPENWRT_TREE:-$HOME/Projects/openwrt}"

fail() { echo "build-manifest-check: $*" >&2; exit 1; }

[ -d "$TREE/.git" ] || fail "no build tree at $TREE (set OPENWRT_TREE)"
[ -f "$REPO/build/openwrt-base" ] || fail "build/openwrt-base missing"

base="$(tr -d '[:space:]' < "$REPO/build/openwrt-base")"
n_commits="$(git -C "$TREE" rev-list --count "$base"..HEAD 2>/dev/null)" \
  || fail "tree does not contain the pinned base $base — bump needed (deliberate procedure, AGENTS.md)"
n_patches="$(find "$REPO/build/patches" -name '*.patch' -type f | wc -l)"
[ "$n_commits" -eq "$n_patches" ] \
  || fail "tree has $n_commits commit(s) on the base, build/patches/ has $n_patches patch file(s)"

tmp="$(mktemp -d)"
trap 'git -C "$TREE" worktree remove --force "$tmp/wt" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
git -C "$TREE" worktree add --detach "$tmp/wt" "$base" >/dev/null 2>&1 \
  || fail "cannot create a temp worktree at $base"
if [ "$n_patches" -gt 0 ]; then
  git -C "$tmp/wt" apply "$REPO"/build/patches/*.patch \
    || fail "build/patches/ no longer apply to the pinned base"
fi
git -C "$tmp/wt" add -A   # new files must appear in the diff too
if ! diff -q <(git -C "$TREE" diff "$base" HEAD) \
              <(git -C "$tmp/wt" diff --cached) >/dev/null; then
  fail "build/patches/ do not reproduce the tree's local commits — regenerate: git -C $TREE format-patch $base..HEAD -o build/patches/"
fi

diff -q <((cd "$TREE" && scripts/diffconfig.sh)) "$REPO/build/config-ra74" >/dev/null \
  || fail "build/config-ra74 drifted from the tree's .config — regenerate: (cd $TREE && scripts/diffconfig.sh) > build/config-ra74"

while read -r feed _url sha; do
  case "$feed" in ''|'#'*) continue ;; esac
  cur="$(git -C "$TREE/feeds/$feed" rev-parse HEAD)" \
    || fail "tree has no checkout for feed '$feed'"
  [ "$cur" = "$sha" ] \
    || fail "feed '$feed' drifted: tree $cur, build/openwrt-feeds $sha"
done < "$REPO/build/openwrt-feeds"

echo "build manifest OK: base $base + $n_patches patch(es) == $TREE"
