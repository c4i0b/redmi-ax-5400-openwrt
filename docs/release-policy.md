# Release policy: GitHub Releases (firmware + ROM assets)

Operational rules for GitHub Releases on `c4i0b/redmi-ax-5400-openwrt`.
Binaries never enter git (`.gitignore`: `backups/`, `firmware/`, `dist/`);
releases are the archive. This doc is the runbook — AGENTS.md keeps only
the summary. Run gh host-side (credentials rule of the tooling model:
  pushes and gh stay host-side); recipes run via `just`.

## Release taxonomy

| Tag | When | Contents | Mutable? |
| --- | --- | --- | --- |
| `stock-backup-*` | the pre-flash NAND dump — **release deleted 2026-12-02** (rationale below) | (local copies: `backups/`, `dist/`) | never publish; never re-dump |
| `stock` | always the archived return-to-stock ROM | the official Xiaomi ROM, vanilla (MD5-verified against the published checksum); version and MD5 in the notes | mutable: replaced when the ROM version changes; publishable at any visibility (no device-unique data) |
| `openwrt` | after every **successful** upgrade (or CI build) | the current firmware image; revision, sha256, patches and workaround state in the notes | mutable: each publication replaces the asset and notes in place |
| `<name>-YYYY-MM-DD` | OPTIONAL, rare: project milestones (bug fixed/validated, major restructure) — source tag, no assets, changelog as notes. The only one ever created (`wan-fix-2026-12-01`) was deleted 2026-12-02: its changelog lives in git history + upstream links, so the page stays focused on the two recovery families. Re-creatable manually if ever wanted. |

Tags stay generic so links never rot. The revision/version lives in the
release title and notes, never in the tag. `openwrt` is the repository's
"Latest" release, `stock` is set `--latest=false`.

## Privacy (hard rule)

The repo and ALL releases stay **private** unless every asset is clean:
no release asset may carry device-identifying or credential data. That
criterion (not a blanket rule) drove the 2026-12-02 deletion of
`stock-backup-2026-11-28`: its dump tar contained `bdata` (serial
number, `miot_key`) and `0ART`, which exist nowhere else — the
firmware-image releases are clean and stayed. The dump itself is
NEVER published in any repo that is or becomes public; local copies
live in `backups/` and `dist/` (sha256 in `MANIFEST.sha256`).

The dump was declared redundant for the owner's recovery requirement
("return to stock when wanted"): that needs only the web ROM + the
device's own untouched bdata/0ART — see `flash-procedure.md`
"Returning to stock". The deep-catastrophe fallback (bdata/0ART
corrupted AND this PC dead) was consciously waived; byte-identical
local copies were verified before deleting the release.

## Per-upgrade decision matrix (fill this BEFORE creating the release)

For each carried workaround, check upstream state and decide. Record the
outcome in the release notes — this is what makes a future reader able to
drop them safely.

| Workaround | Check if fixed | If fixed | If not fixed |
| --- | --- | --- | --- |
| ESMT ECC patch (image) | openwrt/openwrt#26663 closed AND DTS derives ECC from OOB size (verify the DTB in the image, `firmware-upgrade.md` §1) | flash the official image unpatched; release notes say "no patch applied, #26663 fixed" | patch with `tools/ecc/_fitpatch.py` (25 bytes, DTB hashes), release the **patched** image |
| WAN PHY (was: rc.local rebind) | `17baf30a0e64` in the flashed kernel: `eth0` carrier 1 + RX > 0 at first boot with NO fix installed (`wan-phy-bug.md` upgrade criterion) | drop the local backport commit + the `tools/wan/` contingency files + doc sections in the same change; notes say "WAN fix in main" | the image MUST be built with the backport (`firmware-upgrade.md` §2); the v4 scripts are last-resort contingency only |

## Creating or updating the `openwrt` release (automated)

After §5–§6b pass (flash succeeded, boot verified, restore runbook
`post-flash-restore.md` completed, workarounds re-checked and re-applied
or dropped):

```sh
just release firmware/<date>/patched.bin
# first run / after an upstream status change: pass the decision-matrix
# outcome explicitly, e.g.
just release firmware/<date>/patched.bin \
  --ecc-bug-status "closed and DTS fixed. Patch dropped" \
  --wan-bug-status "merged in main (PR #25225)"
```

`tools/release.sh` (host-side: gh + ssh are credentials, tooling model)
gates before publishing:

1. the image must be `*/patched.bin` with its sibling `original.bin`;
2. the router is healthy RIGHT NOW: ecc errors 0 + eth0 carrier 1
   (§5 signature — no release for an unverified boot);
3. `<rev>` is read from the router (`ubus call system board`) and kept in
   the notes/title; publication targets the generic `openwrt` tag. An
   existing release is UPDATED in place and stale assets are pruned, so
   the tag always has exactly one downloadable image;
4. `just ecc-patch original.bin` is re-run and must reproduce the exact
   bytes of the image being released — verified by the shared checker
   `tools/ecc/report_check.sh` (one implementation, also the CI release
   job's gate);
5. notes are generated by the shared `tools/notes.sh` (`device` and `ci`
   variants) with the sha256, the DTB reference values from the report,
   and the bug-status flags (defaults assume both bugs still open — pass
   the flags when the matrix says otherwise);
6. publishing is delegated to `tools/publish-release.sh`, shared with
   CI: it creates or updates the release and verifies it is published,
   has exactly one asset, and that the asset digest matches the local
   sha256.

`--dry-run` prints the notes without publishing anything. The local asset
is named `openwrt-<rev>-sysupgrade-ecc-patched.bin` (explicitly marked
patched — never the official artifact name); the CI asset carries the
build target name. Each publication replaces the previous asset.

### Notes template

Generated by the shared `tools/notes.sh` (single implementation for every
release path: `ci`, `device` and `stock`). For the OpenWrt image the
content is data-driven from the `build/` manifest and the ECC report, so
notes do not drift from the tree. The OpenWrt base commit, patch files,
feed repository and feed commit are hyperlinks.

```markdown
| Field | Value |
| --- | --- |
| Tag | `openwrt` |
| Revision | `<rev>` |
| Verified on device | <YYYY-MM-DD> |
| Asset | `<asset>.bin` |
| sha256 | `<sha256>` |
| Base | [<openwrt-base>](https://github.com/openwrt/openwrt/commit/<openwrt-base>) |

## Patches / Feeds / ECC patch / Workarounds / Boot verification

Tables record patch subjects from `build/patches`, feed pins from
`build/openwrt-feeds`, ECC DTB reference values, workaround status, and
boot checks.
```

The CI variant omits device verification date and boot checks until the
image is flashed and verified on the device.

## Updating the `stock` release (rare)

The tag is fixed; the release is replaced in place only when the ROM
version changes. Re-download from the official CDN when it is reachable
(the archived asset is the fallback for link rot):

```sh
file=miwifi_ra74_firmware_7937d_1.0.63.bin
curl -fLo "/tmp/$file" \
  "https://cdn.cnbj1.fds.api.mi-img.com/xiaoqiang/rom/ra74/$file"
md5sum "/tmp/$file"   # must equal the official published checksum
bash tools/notes.sh stock "/tmp/$file" 1.0.63 > /tmp/stock-notes.md
tools/publish-release.sh stock "Stock ROM 1.0.63 (official, vanilla)" \
  /tmp/stock-notes.md "/tmp/$file"
```

`notes.sh stock` derives MD5, sha256 and size from the file itself, links
the official page/CDN and the two mirrors, and never mentions ECC (the
ESMT bug is OpenWrt-DTS-specific). `publish-release.sh` verifies the
uploaded digest. `stock` is never the repository's "Latest" release.

## CI build path (GitHub Actions, `.github/workflows/firmware-release.yml`)

The workflow reproduces the EXACT local tree state in CI and posts a
**published, download-and-flash** release; `build/` is the manifest
of that tree state:

- `build/openwrt-base` — the pinned OpenWrt main commit
- `build/patches/` — format-patch exports of the two local commits
- `build/openwrt-feeds` — the pinned packages feed commit
- `build/config-ra74` — the tree's `scripts/diffconfig.sh` fragment

`just check` (build-manifest-check.sh) refuses any drift between the
local tree and `build/`, so CI always rebuilds what the runbook builds.
The run updates the generic `openwrt` release in place and fails on any
defconfig guard (the dash device symbol, feed packages lost).

Sequence for an upgrade via CI (replaces §2–§3 of the runbook, §4–§6b
stay local and unchanged):

1. fill the decision matrix; run the workflow (Actions → firmware-release)
   — on a private repo it burns ~55 min of the monthly Actions
   quota, on a public repo it is free/unlimited;
2. it builds, ECC-patches, verifies structurally and PUBLISHES the
   release (asset + sha256 + DTB values in the notes); the build is
   also a run artifact as backup; two jobs: the build never fails
   because of a release hiccup, and `gh run rerun <id> --failed`
   recovers the cheap release job in minutes without rebuilding;
3. owner downloads the asset, verifies the sha256, flashes
   (`firmware/<date>/patched.bin`, `just flash`), §5 + §6b;
4. after the image is flashed and passes §5 and §6b, the release is the
   verified device image anchor; until then, it is a build artifact ready
   to flash.

Timing (4-vCPU runner): first run at a new base ~1.5–2.5 h (toolchain
from scratch); same base+patches again ~30–60 min (toolchain + dl/
cache). The cache is exact-key only on purpose — a different base is a
full rebuild, never a stale toolchain.

Manifest bump = the deliberate §2 procedure, mirrored: after re-applying
the two commits on the new main in `~/Projects/openwrt`, regenerate
`build/` (base sha, `format-patch`, diffconfig, feed sha) and re-run
`just check`.

## Creating a milestone release (if ever needed; the only one, 2026-12-01, was deleted 2026-12-02)

At a real project milestone — a bug fixed and validated upstream, a major
repo restructure — tag the master HEAD and write the changelog as the
release notes. No binary assets: the tag is the source.

```sh
# notes: write to a file first (gh --notes-file; avoids shell quoting)
gh release create "<name>-YYYY-MM-DD" \
  --repo c4i0b/redmi-ax-5400-openwrt \
  --target master \
  --latest=false \
  --title "<milestone title>" \
  --notes-file /tmp/<name>-notes.md
git fetch --tags origin   # gh creates the remote tag only; sync local
```

Learnings from the first one (`wan-fix-2026-12-01`):

- `--latest=false` matters: the **firmware** release must stay the
  "Latest" pointer (it is the last-known-good image anchor), a source
  tag is not.
- `--notes-file`, never inline `--notes` — multi-line changelogs with
  links and backticks do not survive shell quoting.
- `git fetch --tags` afterwards: `gh` creates the tag on the remote only,
  the local repo stays tagless without it.
- Notes format = same as firmware releases: what/why prose, highlight
  bullets, a "Workaround status" line (both bugs), links to the evidence
  logs at the tag and to any upstream thread.
- Changelog material: `git log --oneline` since the last milestone + the
  session's test logs. Do not transcribe state (hashes) — link or
  describe by rule (AGENTS.md policy).

## Local hygiene

- The image file staged for upload lives in `firmware/` (gitignored).
  After the release exists, it can be deleted locally and re-downloaded
  from the release (verify sha256 after download).
- `dist/` is scratch for bundles; never commit it.
- `MANIFEST.sha256` covers the local dump and the images kept in
  `firmware/`. The published asset hash lives in the `openwrt` release
  notes; there is no rolling manifest.
