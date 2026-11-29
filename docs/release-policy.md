# Release policy: archiving firmware binaries (private, never git)

Operational rules for GitHub Releases on `c4i0b/redmi-ax-5400-openwrt`.
Binaries never enter git (`.gitignore`: `backups/`, `firmware/`, `dist/`);
releases are the archive. This doc is the runbook — AGENTS.md keeps only
the summary. Run everything from the repo root in the `xmir` distrobox
(gh auth lives on the host; `gh` works from inside the box).

## Release taxonomy

| Tag | When | Contents | Mutable? |
|---|---|---|---|
| `stock-backup-YYYY-MM-DD` | ONCE, pre-flash NAND dump (exists: 2026-11-28) | full dump tar.zst + patched factory/sysupgrade images | **immutable — never recreate/overwrite** |
| `openwrt-<rev>` (e.g. `openwrt-r38612-8cad97a221`) | after every **successful** upgrade, once §1–§7 of `firmware-upgrade.md` all pass | the exact image that was flashed (+ patches applied or "none") | immutable; a re-flash attempt of the same rev reuses the tag |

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
|---|---|---|---|
| ESMT ECC patch (image) | openwrt/openwrt#26663 closed AND DTS derives ECC from OOB size (verify the DTB in the image, `firmware-upgrade.md` §1) | flash the official image unpatched; release notes say "no patch applied, #26663 fixed" | patch with `scripts/ecc/_fitpatch.py` (25 bytes, DTB hashes), release the **patched** image |
| WAN PHY fix (`/etc/rc.local`) | openwrt/openwrt#25225 merged / `eth0` carrier=1 with RX>0 at first boot WITHOUT the fix (`wan-phy-bug.md` removal test) | do NOT reinstall rc.local; delete `scripts/wan/qca8k-wan-fix.rclocal` + doc sections; release notes say "WAN fix dropped, #25225 in" | re-copy `scripts/wan/qca8k-wan-fix.rclocal` to `/etc/rc.local` after flash (`sysupgrade -n` wipes it) |

## Creating an `openwrt-<rev>` release

After §1–§6b pass (flash succeeded, boot verified, restore runbook
`post-flash-restore.md` completed, workarounds re-checked and re-applied
or dropped):

```sh
REV=$(sshpass -p '<root pw>' ssh root@192.168.0.1 \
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
- netcheck-led, WiFi/DNS config, flow offloading: restored from
  current-state.md

Boot verification: ecc errors 0, WAN up, internet OK.
```

Adjust the "25 bytes / DTB hashes" line to "identical to official image"
when the ECC patch is eventually dropped.

## Local hygiene

- The image file staged for upload lives in `firmware/` (gitignored).
  After the release exists, it can be deleted locally and re-downloaded
  from the release (verify sha256 after download).
- `dist/` is scratch for bundles; never commit it.
- `MANIFEST.sha256` covers only the stock dump. Upgraded-image hashes
  live in each release's notes; there is intentionally no rolling
  manifest to keep the stock one immutable.
