# Upgrading the firmware WITHOUT bricking (ESMT-safe procedure)

The only safe upgrade path for this device. Not `luci-app-attendedsysupgrade`,
not LuCI's flash dialog, not plain `sysupgrade` with a downloaded image: all
of those brick this router (`esmt-ecc-bug.md` explains why). Every image
must satisfy BOTH:

1. **ESMT ECC patch** — while openwrt/openwrt#26663 is open (§1).
2. **The at803x probe-fix backport** (`17baf30a0e64`) — until it lands in
   OpenWrt main, a downloaded snapshot brings the WAN CPU-link bug back
   (`wan-phy-bug.md`, "Firmware upgrade criterion"). Upgrades therefore
   BUILD the image from our own tree.

## 1. Check upstream bug status (both, every upgrade)

- openwrt/openwrt#26663 (ECC): closed AND the shipped DTS derives ECC from
  OOB size instead of hardcoding 8 → official images become safe and this
  doc shrinks to a download + flash.
- `17baf30a0e64` present in OpenWrt main (target/linux patches or kernel
  tarball) → same, for the WAN bug.

Both still open as of 2026-12-01 → build:

## 2. Build the image

Tree: `~/Projects/openwrt` = main + exactly two local commits: the
backport of `17baf30a0e64` and the one-line ipq50xx config fix
(`wan-phy-bug.md` "Current state"). `git log --oneline -3` must show
exactly main plus those two. Bumping main: fetch, reset, re-apply them,
then re-verify the quilt stack
(`make target/linux/clean && make target/linux/prepare QUILT=1`, then
`quilt push -a` must reach the top patch with rc=0).

Config gotchas: the device symbol uses a DASH
(`CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_xiaomi_redmi-ax5400`), an
underscore is silently dropped by defconfig and the build falls back to
another device; current main also needs the committed one-line ipq50xx
config fix (kernel syncconfig prompts otherwise).

```sh
just tree-check          # expect: config fix on top of the backport on top of main
just build               # foreground; on failure rerun with -j1 V=s to see the real error
```

Output: `bin/targets/qualcommax/ipq50xx/openwrt-qualcommax-ipq50xx-
xiaomi_redmi-ax5400-squashfs-sysupgrade.bin`. Record its sha256 in the
log before moving on. Tools needed in the box are baked into the tooling
image (quilt, gawk, libncurses-dev) since the 2026-12-01 image rebuild.

## 3. ECC patch + structural verification (MANDATORY)

One tool, run in the box from the repo root (shortcut: `just ecc-patch
firmware/<date>/original.bin`):

```sh
mkdir -p firmware/<date> && cd firmware/<date>
cp <built image> original.bin
python3 tools/ecc/ecc_patch_selfbuilt.py original.bin patched.bin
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

Keep-settings (no `-n`) is the standard since 2026-12-01: user config
survives; see `post-flash-restore.md` for what still gets wiped. Use
`-n -F` only when a config reset is deliberately wanted.

## 5. Verify the new boot

```sh
ssh root@192.168.0.1 'dmesg | grep -ci "ecc error"'   # 0
cat /sys/class/net/eth0/carrier                        # 1, WAN by itself
grep eth0 /proc/net/dev                                # RX packets > 0
```

The positive signature for the WAN fix is the CPU-link coming up at probe
time (qca8k `Link is Up - 1Gbps/Full` a few seconds into the kernel log,
before netifd opens wan). Boot loop instead: `flash-procedure.md`
"Recovery from brick".

## 6. Re-check the carried workarounds (every upgrade)

- **ESMT ECC**: still needed while #26663 is open (§1); health check is
  the `ecc error` count in §5.
- **WAN PHY**: fixed by the backport in the built image — the §5 checks
  ARE the test. Carrier 0 means the image lacks the backport: rebuild.
- When both close upstream: stop building, use official images, and
  delete the workaround sections, scripts and doc parts in the same
  change (`esmt-ecc-bug.md`, `wan-phy-bug.md`, this flow).

## 6b. Restore what the flash wiped

`docs/post-flash-restore.md` (on keep-settings: mostly verifications,
plus packages and netcheck-led).

## 7. Archive the flashed image as a private release

After §5–§6b pass, publish the exact image now running:

```sh
just release firmware/<date>/patched.bin
```

`tools/release.sh` gates (healthy boot, deterministic ECC re-verification),
assembles the notes and updates the generic `openwrt` release — runbook
and template in `docs/release-policy.md`. Notes record the revision, the
sha256 and the state of both workarounds (applied/dropped, with reasons).
§2–§3 can alternatively run in CI (the firmware-release workflow,
`release-policy.md` "CI build path") — §4–§6b are always local.

Before starting any of this: `backups/` exists and is intact — together
with the web ROM (`flash-procedure.md` "Returning to stock") it is the
way back to stock.
