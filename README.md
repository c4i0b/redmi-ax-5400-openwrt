# Redmi AX5400 (RA74) running OpenWrt on ESMT NAND

Operational knowledge base for a Xiaomi Redmi AX5400 (RA74) router running
OpenWrt SNAPSHOT (qualcommax/ipq50xx) with ESMT NAND. This hardware variant
requires an ECC patch on every image before flashing (OpenWrt issue
[#26663](https://github.com/openwrt/openwrt/issues/26663):
`nand-ecc-strength` hardcoded to 8, incompatible with this unit's OOB 64).

**Core rule: never flash an official OpenWrt image on this device. sysupgrade
reports success and the router boot loops. Every image must be ECC-patched
first as described in [docs/esmt-ecc-bug.md](docs/esmt-ecc-bug.md).**

## Development

The host needs only `just` + `podman` + `ssh`. Every toolchain command
runs in the ephemeral tooling container (`compose.yml` + `Containerfile`,
model: agent-skills ephemeral-tooling). [docs/tooling.md](docs/tooling.md)
has the full picture. Common recipes:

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
pinned in `build/openwrt-base` plus the commits exported in
`build/patches/`. Verify with `just tree-check`; never
`git pull`/`reset` it (AGENTS.md). Firmware upgrades follow
[docs/firmware-upgrade.md](docs/firmware-upgrade.md) only.

## Hardware (static facts)

- SoC: Qualcomm IPQ5018 (2x Cortex-A53 @ 1.0 GHz, arm64), 512 MB DDR3
- MAC: device-specific (stock), board_name `xiaomi,redmi-ax5400`
- NAND: **ESMT F50D1G41LB, Manufacturer ID 0xc8, OOB 64** (see
  [docs/esmt-ecc-bug.md](docs/esmt-ecc-bug.md))
- Radios: radio0 = 2.4 GHz (HE20), radio1 = 5 GHz (QCN9024, HE160);
  regdom `US` (deliberate owner choice). No NSS wifi offload on ipq50xx
  in OpenWrt: wifi throughput much lower than stock (issue
  [#23798](https://github.com/openwrt/openwrt/issues/23798)),
  not fixable by config
- LEDs: all GPIO, binary on/off; 2 physical LEDs (Power, Internet), each
  bicolor blue/yellow = 4 sysfs nodes. `yellow:wan` = netcheck indicator
  (ON = no internet); power LED left to boot diag (`diag.sh`), all off
  when healthy
- Resources: 461 MB RAM (≈200 used at idle); SQM `cake` shaping above
  ~300-400 Mbps becomes CPU-bound (dual-core)
- Ethernet: WAN jack → QCA8337 port1/PHY0 → port5/PHY4 → IPQ5018 GE PHY →
  eth0; LAN jacks → QCA8337 ports 2–4 → port6/SGMII → eth1
- MDIO topology (for `mdio-tools` debugging): `90000.mdio-1:11` qca8k
  switch, `:00..04` QCA8337 internal PHYs (`:04` = CPU-link side),
  `88000.mdio-1:07` IPQ5018 GE PHY
- Partitions (OpenWrt view): mtd18 `ubi_kernel` (0x00A80000, 36 MB) ·
  mtd19 `rootfs` (0x02E80000, 81 MB) · mtd13 `art` (read-only calibration,
  never touch)

The running firmware revision is on the router (`ubus call system board`),
never transcribed here. Release tags are generic and mutable, see
[docs/release-policy.md](docs/release-policy.md).

## TODOs

- Decide SQM vs flow offloading on WAN: SQM `cake` caps at ~85-90% of
  the measured speed and requires disabling flow offloading, which
  measured ~640-720 Mbps sustained vs ~410-480 without. Latency vs raw
  speed is an owner decision (`docs/post-flash-restore.md` step 3).

## Versioned content

- `AGENTS.md`: instructions for AI agents working on this repo
- `docs/`: procedures, ESMT ECC bug analysis, ISP ONU reference
  (`isp-router.md`)
- `tools/ecc/`: image patchers (`_fitpatch.py` and `_ubipatch.py`)
- `tools/`: other scripts used on the router (LED, WiFi, apk proxy)
- `logs/`: device info captured from stock firmware (curated text)
- `MANIFEST.sha256`: hashes of the NAND dump and patched images

## Content outside git

- `backups/`: full NAND dump of the stock firmware
- `firmware/`: ECC-patched OpenWrt images
- `dist/`: bundle prepared for GitHub Release upload

Binaries stay out of git history. The firmware images live in the
[releases](https://github.com/c4i0b/redmi-ax-5400-openwrt/releases) — one
per build (`openwrt-<rev>`, newest is "Latest"; `releases/latest` is the
stable download link) — and the stock ROM in the
[stock release](https://github.com/c4i0b/redmi-ax-5400-openwrt/releases/tag/stock)
(see [docs/release-policy.md](docs/release-policy.md)). The stock dump is
local only (never published: it contains `bdata`/`0ART`), and the ROM is
re-obtainable from the web
([docs/flash-procedure.md](docs/flash-procedure.md) "Returning to
stock"). `MANIFEST.sha256` covers the dump and the local images; each
release asset carries its own sha256 in the notes. The dump contains
sensitive device data (WiFi calibration in `0ART` and the Xiaomi cloud
token in `bdata`): never publish it.

## Flash

1. Download the `*-ecc-patched.bin` asset from
   [releases/latest](https://github.com/c4i0b/redmi-ax-5400-openwrt/releases/latest).
2. Verify its sha256 against the release notes.
3. Save it as `firmware/<date>/patched.bin`.
4. Run `just flash firmware/<date>/patched.bin`.
5. After boot, run the §5 checks in
   [docs/firmware-upgrade.md](docs/firmware-upgrade.md) and follow
   [docs/post-flash-restore.md](docs/post-flash-restore.md).

Never use the LuCI flash dialog or attended sysupgrade.

## Returning to stock

1. Download the ROM from the
   [stock release](https://github.com/c4i0b/redmi-ax-5400-openwrt/releases/tag/stock).
2. Follow [docs/flash-procedure.md](docs/flash-procedure.md) "Returning to
   stock".
3. Keep `backups/` local: the stock dump must never be published.

## Emergency recovery

1. On boot loop, hold Reset while powering on for about 20 seconds until
   `detect button pressed 5 secs` appears in U-Boot.
2. Follow [docs/flash-procedure.md](docs/flash-procedure.md) "Recovery from
   brick" (TFTP + `nand write` to slot 0 at 0xA80000), or reflash from
   `backups/`.
