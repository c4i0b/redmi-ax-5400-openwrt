# Flash procedure: stock Xiaomi 1.0.63 → OpenWrt (ESMT-safe)

Performed 2026-11-28. Host OS: Linux PC (`caio`), internet via phone hotspot
(wifi), router connected on ethernet (`eno1`).

## Why each tool exists

- **xmir-patcher** (<https://github.com/openwrt-xiaomi/xmir-patcher>):
  exploits stock firmware web API to enable SSH. Run it inside the repo's
  distrobox box (`docs/tooling.md`: `ssh2-python` builds on Python 3.13
  there; host Python is too new). The container shares the host network
  namespace.
- **ECC patchers**: see `esmt-ecc-bug.md` — mandatory for this NAND.

## Steps (condensed)

1. **Unlock SSH** — xmir-patcher menu: set IP, option 2 (exploit), enter web
   password when prompted. Works on stock 1.0.63. Router SSH: root/root,
   port 22.
2. **Read device info** (option 3) and **check NAND vendor in dmesg**
   (option 8 → 3). ESMT → patch all images first.
3. **Full NAND backup** (option 4) → `backups/` (all 25 MTD partitions;
   mtd24 `data` fails, it is user data only — non-essential).
4. **Flash initramfs**: put ONLY the patched `initramfs-factory.ubi` in
   xmir-patcher's `firmware/` dir, option 7. It writes to the inactive
   partition (mtd18/slot 0), flips `flag_boot_rootfs`, reboots.
5. **Network**: OpenWrt initramfs comes up at 192.168.1.1. On the host:
   `nmcli con mod "Wired connection 1" ipv4.method manual \
   ipv4.addresses 192.168.1.100/24` (no gateway).
6. **Permanent install** (via SSH root@192.168.1.1, password root):

   ```sh
   mtd erase ubi_kernel
   mtd erase rootfs
   # scp patched sysupgrade.bin → /tmp/fw.bin
   sysupgrade -n -F /tmp/fw.bin
   ```

   Boot loop at this point = ECC patch wrong or partitions not erased.
7. **Post-install**: follow **`docs/post-flash-restore.md`** top to bottom
   (root password, WAN check, flow offloading, netcheck-led, base
   config, LuCI + plugins, reboot test). Snapshot images ship without a
   web UI — step 6 of that runbook installs LuCI.
8. **Reboot test** before declaring success: config must survive.

## Recovery from brick

- U-Boot: hold Reset + power for ~20 s until `detect button pressed 5 secs`
  appears, press Enter for the `IPQ5018#` prompt.
- Load the ECC-patched initramfs via TFTP and write it to slot 0 (mtd18,
  0xA80000, 36 MB region). Writing to slot 0 boots regardless of
  `flag_boot_rootfs`: stock's `bootmiwifi` rewrites the U-Boot env at
  every boot and flips the flag, so setenv/saveenv never survives
  (measured; that is why the manual flag fix does not work).

  ```text
  IPQ5018# tftpboot 0x44000000 openwrt-...-initramfs-factory.ubi
  IPQ5018# nand erase 0xA80000 0x2400000
  IPQ5018# nand write 0x44000000 0xA80000 <image-size>
  IPQ5018# reset
  ```

  0x44000000 is the load address; image size is the byte count tftpboot
  reports (0xF80000 at the time of the original recovery).
- The initramfs must be ECC-patched first (`esmt-ecc-bug.md`): a boot
  loop after this means a wrong patch.
- From the booted initramfs, redo the permanent install (steps above).
  Stock slot (rootfs_1) survives until then; the full dump in `backups/`
  restores everything.

## Returning to stock (ROM is re-obtainable from the web)

Only the ROM is needed: every OpenWrt flash (sysupgrade and this
procedure) writes just the kernel/rootfs slots — `bdata`, `0ART` and
the bootloaders survive on the device itself, and stock configures the
NAND ECC correctly (the ESMT bug is OpenWrt-DTS-specific, so no patch
on the stock image).

- ROM 1.0.63 (same as the pre-flash unit): `miwifi_ra74_firmware_
  7937d_1.0.63.bin`, MD5 `9e219468394bcaf3ab5677b99697937d` — archived
  as the `stock-rom-1.0.63` release (origin: official download page
  miwifi.com/miwifi_download.html / CDN
  `cdn.cnbj1.fds.api.mi-img.com/xiaoqiang/rom/ra74/...`; mirrors:
  miuirom.org, mirom.ezbox.idv.tw).
- The `.bin` is an HDR1 upgrade package, NOT a raw UBI image: locate the
  UBI start offset in the file and write it via the OpenWrt-to-stock
  path (public reference: geekery.cn note "Redmi AX5400 从 OpenWrt 刷回
  官方固件"), or use Xiaomi's Mi Router repair tool flow.
- The full dump (`backups/`, plus the `dist/` bundle with the release
  sha256) stays local as the deep-catastrophe fallback; it is
  deliberately never published (bdata/0ART, release-policy.md).

## What the backup actually contains (validated 2026-11-28)

The dump was taken from **stock firmware before any flash** (xmir-patcher
option 4). Consequences, verified byte-level (see `MANIFEST.sha256`):

- `rootfs`/`rootfs_1` (mtd18/19), `kernel` (mtd22), `ubi_rootfs` (mtd23),
  `overlay` (mtd20) hold **stock content** — after the OpenWrt install
  (step 6 erased/overwrote them on the device) this content exists **only
  in the dump**. This is the return-to-stock path.
- Duplicate partitions, sha256 identical to their twin (write the same
  file to both to restore): `0BOOTCONFIG1`, `0QSEE_1`, `0DEVCFG_1`,
  `0CDT_1`, `0APPSBL_1`.
- Blank (100% 0xFF) — nothing to lose: `0TRAINING`, `crash`,
  `crash_syslog`, `rsvd0`. `mtd24 data` dumped as 0 bytes (user data,
  non-essential).
- Privacy: `bdata` holds SN, `miot_key` (Xiaomi cloud pairing token) and
  stock SSIDs; `0ART` holds per-device radio calibration. Irreplaceable,
  but this means the dump must never be made public.
- `firmware/` images are OpenWrt *snapshots* — upstream snapshot builds
  are pruned over time, so the exact booted images are not guaranteed
  re-downloadable. Keep them with the dump.

## Host-side helpers used during the flash

- APK installs without WAN: see `apk-tunnel.md`.
- The tooling container (`just shell`, `docs/tooling.md`) has all
  xmir-patcher deps installed.
