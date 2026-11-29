# AGENTS.md

Operational knowledge base for a Xiaomi Redmi AX5400 (RA74) running OpenWrt
on an **ESMT NAND**. This is not a software repo — it documents a device.
Most work happens on the router via SSH, not in this tree.

## The one rule that cannot be broken

**Never flash or sysupgrade this router with an official OpenWrt image.**
The device has ESMT NAND (OOB 64); OpenWrt hardcodes `nand-ecc-strength=8`
(openwrt/openwrt#26663). Official images brick it — `sysupgrade` reports
success, then it boot loops. Every image must be ECC-patched first, and
upgrades follow `docs/firmware-upgrade.md` (never LuCI's flash dialog or
attended sysupgrade).

## Read these before acting

- `docs/esmt-ecc-bug.md` — the brick bug, NAND detection, image patching
  (with verification hashes), partition layout
- `docs/flash-procedure.md` — full flash runbook + brick recovery
  (U-Boot: hold Reset + power ~20 s; write to slot 0 at 0xA80000)
- `docs/firmware-upgrade.md` — the ONLY safe way to upgrade firmware
  (download → ECC patch → verify 25 bytes + DTB hashes → sysupgrade -n -F)
- `docs/current-state.md` — device config, deliberate choices, TODOs
- `docs/wan-phy-bug.md` — WAN port CPU-link bug (openwrt#24696/#26157):
  symptom, qca8k rebind workaround in /etc/rc.local, removal test
- `docs/apk-tunnel.md` — installing packages without WAN internet

## Environment gotchas (host PC)

- All work runs in the distrobox container `xmir`, built from this repo's
  `Containerfile` (image `redmi-ax5400/tooling:latest`, base
  `debian:stable-slim`, toolchain baked in). Rebuild/recreate/validate
  commands: `docs/tooling.md`. Host Python is too new — do not use it.
- No passwordless sudo on the host, and container sudo is not real root
  over the host network stack. Anything needing host root: hand it to
  the owner to run.
- The host firewall blocks router→PC connections. Package installs on the
  router without WAN go through an SSH reverse tunnel — see
  `docs/apk-tunnel.md` for the pattern and the stale-proxy gotcha.
- For non-trivial remote commands, write a script file, `sshpass scp` it
  to the router, then execute it. Nested distrobox→bash→ssh quoting
  corrupts anything with spaces/special chars.

## Hard verification values (stable)

- Patched DTB: `crc32 0xc0eb1050`,
  `sha1 8eef57820bf27220c4e1bddfcf84a4f974a96094`
- A correct image patch changes exactly 25 bytes
- Healthy boot: `dmesg | grep -ci "ecc error"` returns 0
- `backups/` (137 MB NAND dump) and `firmware/` (30 MB) are gitignored
  on purpose — record sha256 + procedure, never commit binaries
