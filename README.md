# Redmi AX5400 (RA74) running OpenWrt on ESMT NAND

Operational knowledge base for a Xiaomi Redmi AX5400 (RA74) router running
OpenWrt SNAPSHOT (qualcommax/ipq50xx) with ESMT NAND. This hardware variant
requires an ECC patch on every image before flashing (OpenWrt issue #26663:
`nand-ecc-strength` hardcoded to 8, incompatible with this unit's OOB 64).

**Core rule: never flash an official OpenWrt image on this device. sysupgrade
reports success and the router boot loops. Every image must be ECC-patched
first as described in `docs/esmt-ecc-bug.md`.**

## Development

The host needs only `just` + `podman` + `ssh`. Every toolchain command
runs in the ephemeral tooling container (`compose.yml` + `Containerfile`,
model: agent-skills ephemeral-tooling — `docs/tooling.md` has the full
picture). Common recipes:

```sh
just                  # list all recipes
just validate         # container contract + router reachable from inside
just tree-check       # build-tree invariant (below)
just build            # firmware image build
just ecc-patch <img>  # ECC patch + structural verification
just flash firmware/<date>/patched.bin   # gated flash
just release firmware/<date>/patched.bin # archive as GitHub Release
just shell            # interactive container shell
just board            # router state snapshot
```

The build tree lives at `~/Projects/openwrt` (outside this repo): main
with exactly two local commits (the at803x backport and the ipq50xx
config fix). Verify with `just tree-check`; never `git pull`/`reset` it
(AGENTS.md). Firmware upgrades follow `docs/firmware-upgrade.md` only.

## Hardware (static facts)

- SoC: Qualcomm IPQ5018 (2x Cortex-A53 @ 1.0 GHz, arm64), 512 MB DDR3
- MAC: c8:7f:54:c7:35:35 (stock), board_name `xiaomi,redmi-ax5400`
- NAND: **ESMT F50D1G41LB, Manufacturer ID 0xc8, OOB 64** (see
  `docs/esmt-ecc-bug.md`)
- Radios: radio0 = 2.4 GHz (HE20), radio1 = 5 GHz (QCN9024, HE160);
  regdom `US` (deliberate owner choice). No NSS wifi offload on ipq50xx
  in OpenWrt: wifi throughput much lower than stock (issue #23798),
  not fixable by config
- LEDs: all GPIO, binary on/off; 2 physical LEDs (Power, Internet), each
  bicolor blue/yellow = 4 sysfs nodes. `yellow:wan` = netcheck indicator
  (ON = no internet); power LED left to boot diag (`diag.sh`), all off
  when healthy
- Resources: 461 MB RAM (≈200 used at idle); SQM `cake` shaping above
  ~300-400 Mbps becomes CPU-bound (dual-core)
- Partitions (OpenWrt view): mtd18 `ubi_kernel` (0x00A80000, 36 MB) ·
  mtd19 `rootfs` (0x02E80000, 81 MB) · mtd13 `art` (read-only calibration,
  never touch)

The running firmware revision is on the router (`ubus call system board`);
what ran historically is recorded in the private releases
(`docs/release-policy.md`).

## Versioned content

- `AGENTS.md`: instructions for AI agents working on this repo
- `docs/`: procedures, ESMT ECC bug analysis, WAN PHY bug, ISP ONU
  reference (`isp-router.md`)
- `tools/ecc/`: image patchers (`_fitpatch.py` and `_ubipatch.py`)
- `tools/`: other scripts used on the router (LED, WiFi, apk proxy)
- `logs/`: device info captured from stock firmware (curated text) and
  test evidence
- `MANIFEST.sha256`: hashes of the NAND dump and patched images

## Content outside git

- `backups/`: full NAND dump of the stock firmware
- `firmware/`: ECC-patched OpenWrt images
- `dist/`: bundle prepared for GitHub Release upload

These binaries stay out of git history. The current firmware images are
archived as private Release assets. The stock dump is local-only since
2026-12-02 (its release was deleted; the ROM is re-obtainable from the
web, `docs/flash-procedure.md` "Returning to stock"). Everything is
verified with `MANIFEST.sha256`. The dump contains sensitive device
data (WiFi calibration in `0ART` and the Xiaomi cloud token in
`bdata`): never publish it.

## Flash

Download the `*-ecc-patched.bin` asset from the
[`openwrt` release](https://github.com/c4i0b/redmi-ax-5400-openwrt/releases/tag/openwrt),
verify its sha256 against the release notes, save it as
`firmware/<date>/patched.bin`, then run
`just flash firmware/<date>/patched.bin`.
After boot, follow `docs/firmware-upgrade.md` §5 and
`docs/post-flash-restore.md`. Never use LuCI flash or attended sysupgrade.

## Returning to stock

For the original Xiaomi firmware, use the
[`stock` release](https://github.com/c4i0b/redmi-ax-5400-openwrt/releases/tag/stock)
and `docs/flash-procedure.md` "Returning to stock". The stock dump in
`backups/` is local only and must never be published.

## Emergency recovery

On boot loop, hold Reset while powering on for about 20 seconds until
`detect button pressed 5 secs` appears in U-Boot. Then follow
`docs/flash-procedure.md` "Recovery from brick" (TFTP + `nand write` to
slot 0 at 0xA80000) or reflash from `backups/`.
