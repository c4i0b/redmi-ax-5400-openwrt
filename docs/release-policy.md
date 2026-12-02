# Release policy: GitHub Releases (firmware binaries + milestone tags)

Operational rules for GitHub Releases on `c4i0b/redmi-ax-5400-openwrt`.
Binaries never enter git (`.gitignore`: `backups/`, `firmware/`, `dist/`);
releases are the archive. This doc is the runbook — AGENTS.md keeps only
the summary. Run everything from the repo root in the `xmir` distrobox
(gh auth lives on the host; `gh` works from inside the box).

## Release taxonomy

| Tag | When | Contents | Mutable? |
| --- | --- | --- | --- |
| `stock-backup-YYYY-MM-DD` | ONCE, pre-flash NAND dump (exists: 2026-11-28) | full dump tar.zst + patched factory/sysupgrade images | **immutable — never recreate/overwrite** |
| `openwrt-<rev>` (e.g. `openwrt-r38612-8cad97a221`) | after every **successful** upgrade, once §1–§7 of `firmware-upgrade.md` all pass | the exact image that was flashed (+ patches applied or "none") | immutable; a re-flash attempt of the same rev reuses the tag |
| `<name>-YYYY-MM-DD` (e.g. `wan-fix-2026-12-01`) | at project milestones only (bug fixed/validated, major restructure) | source tag on master, no assets; changelog as notes | immutable |

`<rev>` is the short revision from `ubus call system board`
(`release.revision`, e.g. `r38612-8cad97a221` — strip after the dash only
if OpenWrt changes format, keep it unambiguous).

## Privacy (hard rule)

The repo and ALL releases stay **private forever**. The stock dump
contains `bdata` (serial number, `miot_key`) and `0ART`. OpenWrt images
are not sensitive, but they live in the same private repo. If the repo is
ever made public: delete every release first (git history carries no
binaries, so the git side is already clean).

## Per-upgrade decision matrix (fill this BEFORE creating the release)

For each carried workaround, check upstream state and decide. Record the
outcome in the release notes — this is what makes a future reader able to
drop them safely.

| Workaround | Check if fixed | If fixed | If not fixed |
| --- | --- | --- | --- |
| ESMT ECC patch (image) | openwrt/openwrt#26663 closed AND DTS derives ECC from OOB size (verify the DTB in the image, `firmware-upgrade.md` §1) | flash the official image unpatched; release notes say "no patch applied, #26663 fixed" | patch with `scripts/ecc/_fitpatch.py` (25 bytes, DTB hashes), release the **patched** image |
| WAN PHY (was: rc.local rebind) | `17baf30a0e64` in the flashed kernel: `eth0` carrier 1 + RX > 0 at first boot with NO fix installed (`wan-phy-bug.md` upgrade criterion) | drop the local backport commit + the `scripts/wan/` contingency files + doc sections in the same change; notes say "WAN fix in main" | the image MUST be built with the backport (`firmware-upgrade.md` §2); the v4 scripts are last-resort contingency only |

## Creating an `openwrt-<rev>` release

After §1–§6b pass (flash succeeded, boot verified, restore runbook
`post-flash-restore.md` completed, workarounds re-checked and re-applied
or dropped):

```sh
REV=$(ssh root@192.168.0.1 \
  "ubus call system board | jsonfilter -e '@.release.revision'")
sha256sum <the exact image file that was flashed>   # goes into the notes

gh release create "openwrt-$REV" \
  --repo c4i0b/redmi-ax-5400-openwrt \
  --title "OpenWrt $REV (ECC-patched)" \
  --notes "<see template below>" \
  <image file>
```

### Notes template

```markdown
# OpenWrt <rev>, flashed <YYYY-MM-DD>

Image flashed on the device: <filename>, sha256:
<hash>  (25 bytes differ from the official image, DTB hashes
crc32 0xc0eb1050 / sha1 8eef57820... if patched)

Workarounds evaluated:
- ECC patch: APPLIED / NOT APPLIED (#26663 status: <open|closed>)
- WAN rc.local fix: REINSTALLED / DROPPED (#25225 status: <open|merged>)
- netcheck-led, WiFi/DNS config, flow offloading: restored per
  post-flash-restore.md runbook

Boot verification: ecc errors 0, WAN up, internet OK.
```

Adjust the "25 bytes / DTB hashes" line to "identical to official image"
when the ECC patch is eventually dropped.

## Creating a milestone release (first one: 2026-12-01)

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
- `MANIFEST.sha256` covers only the stock dump. Upgraded-image hashes
  live in each release's notes; there is intentionally no rolling
  manifest to keep the stock one immutable.
