# Upgrading the firmware WITHOUT bricking (ESMT-safe procedure)

The only safe upgrade path for this device. Not `luci-app-attendedsysupgrade`,
not LuCI's flash dialog, not plain `sysupgrade` with a downloaded image: all
of those brick this router (`esmt-ecc-bug.md` explains why). Every image
must be ECC-patched while openwrt/openwrt#26663 is open (§1).

The WAN CPU-link bug this device used to have is fixed in main's kernel
since 6.18.65 (`17baf30a0e64`), so no PHY backport is carried
(`release-policy.md`, per-upgrade matrix).

## 1. Check upstream bug status (every upgrade)

- openwrt/openwrt#26663 (ECC): closed AND the shipped DTS derives ECC from
  OOB size instead of hardcoding 8 → official images become safe and this
  doc shrinks to a download + flash.

Still open (last checked 2026-12-04) → build:

## 2. Build the image

Tree: `~/Projects/openwrt` = the `build/openwrt-base` commit plus the
local commits exported in `build/patches/` (possibly none). Describe it
by that rule, not by transcribing hashes. Bumping main: fetch, reset,
re-apply the `build/patches/` series — dropping any patch main already
carries — then re-verify the quilt stack
(`make target/linux/clean && make target/linux/prepare QUILT=1`, then
`quilt push -a` must reach the top patch with rc=0).

Config gotchas: the device symbol uses a DASH
(`CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_xiaomi_redmi-ax5400`), an
underscore is silently dropped by defconfig and the build falls back to
another device.

```sh
just tree-check          # tree HEAD == pin + the build/patches/ series
just build               # foreground; on failure rerun with -j1 V=s to see the real error
```

Output: `bin/targets/qualcommax/ipq50xx/openwrt-qualcommax-ipq50xx-
xiaomi_redmi-ax5400-squashfs-sysupgrade.bin`. Record its sha256 in the
log before moving on. The toolchain (quilt, gawk, libncurses-dev) is
baked into the tooling image.

## 3. ECC patch + structural verification (MANDATORY)

One tool, run from the repo root (shortcut: `just ecc-patch
firmware/<date>/original.bin`):

```sh
mkdir -p firmware/<date>
cp <built image> firmware/<date>/original.bin
just ecc-patch firmware/<date>/original.bin   # writes patched.bin beside it
# equivalent without just:
# python3 tools/ecc/ecc_patch_selfbuilt.py firmware/<date>/original.bin firmware/<date>/patched.bin
```

It extracts the kernel from the sysupgrade tar, patches every
`nand-ecc-strength` 8→4, recomputes and fixes the fdt-1 hash nodes,
splices the kernel back in place (equal length: the tar must never be
repacked, it loses the `FWx0` metadata — `esmt-ecc-bug.md`), and verifies
structurally: every differing byte must be an ECC node byte or inside the
fdt-1 hash values, all nodes must read 4, and the hash nodes must match
the recomputed DTB hashes. It prints the new DTB crc32/sha1 — those are
the reference values FOR THIS IMAGE (equal to the historical fixed values
only if the DTB is unchanged; the tool notes the match when it happens).

The tool exits non-zero on ANY verification failure: STOP, do not flash.
Expect roughly 25 differing bytes (1 ECC node byte + 4 crc + 20 sha1; a
recomputed hash byte can coincide unchanged, so slightly fewer is fine).

## 4. Flash (keep settings)

```sh
just flash firmware/<date>/patched.bin
```

Keep-settings (no `-n`) is the standard: user config survives; see
`post-flash-restore.md` for what still gets wiped. Use
`-n -F` only when a config reset is deliberately wanted.

## 5. Verify the new boot

```sh
ssh root@192.168.0.1 'dmesg | grep -ci "ecc error"'   # 0
cat /sys/class/net/eth0/carrier                        # 1, WAN by itself
grep eth0 /proc/net/dev                                # RX packets > 0
```

The positive signature that the WAN PHY initializes correctly is the
CPU-link coming up at probe time (qca8k `Link is Up - 1Gbps/Full` a few
seconds into the kernel log, before netifd opens wan). Boot loop instead:
`flash-procedure.md` "Recovery from brick".

## 6. Re-check the carried workaround (every upgrade)

- **ESMT ECC**: still needed while #26663 is open (§1); health check is
  the `ecc error` count in §5.
- When #26663 closes upstream: stop building, use official images, and
  delete the workaround sections, scripts and doc parts in the same
  change (`esmt-ecc-bug.md`, this flow).
- **WAN PHY**: already in the kernel (6.18.65+), nothing carried. §5's
  carrier/RX check is its only remaining test — carrier 0 means the
  base predates 6.18.65.

## 6b. Restore what the flash wiped

`docs/post-flash-restore.md` (on keep-settings: mostly verifications,
plus packages and netcheck-led).

## 7. Archive the flashed image as a release

After §5–§6b pass, publish the exact image now running:

```sh
just release firmware/<date>/patched.bin
```

`tools/release.sh` gates (healthy boot, deterministic ECC re-verification),
assembles the notes and updates the generic `openwrt` release — runbook
and template in `docs/release-policy.md`. Notes record the revision, the
sha256 and the workaround status (applied/dropped, with reasons).
§2–§3 can alternatively run in CI (the firmware-release workflow,
`release-policy.md` "CI build path") — §4–§6b are always local.

Before starting any of this: `backups/` exists and is intact — together
with the web ROM (`flash-procedure.md` "Returning to stock") it is the
way back to stock.
