# Redmi AX5400 (RA74) running OpenWrt on ESMT NAND

Operational knowledge base for a Xiaomi Redmi AX5400 (RA74) router running
OpenWrt SNAPSHOT (qualcommax/ipq50xx) with ESMT NAND. This hardware variant
requires an ECC patch on every image before flashing (OpenWrt issue #26663:
`nand-ecc-strength` hardcoded to 8, incompatible with this unit's OOB 64).

**Core rule: never flash an official OpenWrt image on this device. sysupgrade
reports success and the router boot loops. Every image must be ECC-patched
first as described in `docs/esmt-ecc-bug.md`.**

## Versioned content

- `AGENTS.md`: instructions for AI agents working on this repo
- `docs/`: procedures, ESMT ECC bug analysis and current device state
- `scripts/ecc/`: image patchers (`_fitpatch.py` and `_ubipatch.py`)
- `scripts/`: other scripts used on the router (LED, WiFi, apk proxy)
- `notes/`: hardware measurements
- `logs/`: device info captured from stock firmware (curated text)
- `MANIFEST.sha256`: hashes of the NAND dump and patched images

## Content outside git

- `backups/`: full NAND dump of the stock firmware
- `firmware/`: ECC-patched OpenWrt images
- `dist/`: bundle prepared for GitHub Release upload

These binaries stay out of git history. They are published as Release assets
in a private repository, verified with `MANIFEST.sha256`. The dump contains
sensitive device data (WiFi calibration in `0ART` and the Xiaomi cloud token
in `bdata`). The repository must remain private.

## Firmware upgrade

Use only the procedure in `docs/firmware-upgrade.md`. Do not use the LuCI
flash dialog or attended sysupgrade.

## Emergency recovery

On boot loop, hold Reset while powering on for about 20 seconds until
`detect button pressed 5 secs` appears in U-Boot. Then follow
`docs/esmt-evidence.md` section 8 (TFTP with `nand write` to slot 0 at
0xA80000) or reflash from `backups/`. Details in `docs/flash-procedure.md`.
