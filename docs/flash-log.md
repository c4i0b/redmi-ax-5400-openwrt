# Redmi AX5400 (RA74) OpenWrt Flash: State and Procedure

Date: 2026-11-28

## Device info

- Model: Xiaomi Redmi AX5400 (RA74), Qualcomm IPQ5018 SoC
- MAC: c8:7f:54:c7:35:35. Stock firmware: 1.0.63 release (kernel 4.4.60, arm64)
- Router IP on stock: 192.168.0.1 (PC LAN interface: eno1)
- Stock web password: see `logs/nvram.txt` (local only, not versioned)
- Root SSH unlocked via xmir-patcher (smartcontroller exploit). Port 22.
- Warning: **NAND is ESMT (Manufacturer ID 0xc8, OOB 64 bytes)**, the variant
  affected by OpenWrt issue #26663.

## The ECC bug (issue openwrt/openwrt#26663)

The OpenWrt device tree for this device hardcodes `nand-ecc-strength = <8>`,
which requires 128 bytes of OOB. Units with ESMT NAND (OOB 64) enter a
**boot loop** after flashing (`sysupgrade` reports success and the device
never comes up). GigaDevice units work with the official image.

**Fix**: patch `nand-ecc-strength` from 8 to 4 inside the image DTBs and
recompute the FIT hashes (crc32/sha1). Done with the tools from
https://github.com/843901020/RedMi-AX5400-openwrt-esmt (`_ubipatch.py`
and `_fitpatch.py`).

Verification: after patching, fdt crc32 = 0xc0eb1050 and
sha1 = 8eef57820bf27220c4e1bddfcf84a4f974a96094, matching the values
documented in that repo's README (same DTB, correct patch).

## Files

- `backups/`: dump of all stock firmware MTD partitions (xmir-patcher
  option 4). **KEEP AT ALL COSTS**, it is the way back to Xiaomi firmware.
  (Only mtd24 "data" failed and came as 0 bytes, user data partition,
  non-essential. Contents validated in `docs/flash-procedure.md`
  section "What the backup actually contains".)
  Active partition on stock: rootfs_1 (mtd19), `flag_boot_rootfs=1`.
- `firmware/openwrt-initramfs-factory.ubi`: OpenWrt snapshot initramfs
  **WITH ECC PATCH**
  (sha256 e35536949f9c3b841db0d776905cc6c6dcbb40a47e137c061db1a0f170518bbb)
- `firmware/openwrt-sysupgrade.bin`: snapshot sysupgrade **WITH ECC PATCH**
  (sha256 2e90e6e34919fa5befb3d3c7fd5a9b0acf2e33fefb6026265a795d66730bde55,
  kernel overlaid in-place inside the tar, metadata preserved)
- `logs/`: full_info, dmesg, nvram and mtd_list captured from stock.
- Unpatched originals: /tmp/opencode/xmir-patcher/firmware/ (never use on
  this device).

## Tools (on the PC)

- xmir-patcher: /tmp/opencode/xmir-patcher (run inside the `xmir` distrobox)
- distrobox: `distrobox enter xmir`
- ESMT patch repo: /tmp/opencode/ax5400-esmt

## Steps performed

1. Inside the distrobox, in /tmp/opencode/xmir-patcher, run `python3 menu.py`:
   - Option 7 (Install firmware). Copy the **patched** image to `firmware/`
     first: `cp firmware-esmt/openwrt-initramfs-factory.ubi firmware/`
     (keep only that file in the directory).
   - This writes the initramfs to the inactive rootfs partition (mtd18),
     sets `flag_boot_rootfs` to 0 and reboots.
2. If it does not come up (boot loop): enter U-Boot (hold Reset plus power
   for 20 s, until "detect button pressed 5 secs") and follow the ESMT repo
   procedure (tftpboot plus nand write at 0xA80000, see README section 8.3).
3. Once the initramfs is up at 192.168.1.1 (PC:
   `sudo ip addr add 192.168.1.100/24 dev eno1`):
   ```sh
   ssh root@192.168.1.1        # password: root
   mtd erase ubi_kernel        # ESMT: must erase first (see README 8.4)
   mtd erase rootfs
   # scp firmware/openwrt-sysupgrade.bin (patched) to /tmp/fw.bin
   sysupgrade -n -F /tmp/fw.bin
   ```
4. LuCI (snapshots ship without a web UI):
   ```sh
   apk update && apk add uhttpd luci
   /etc/init.d/uhttpd enable && /etc/init.d/uhttpd start
   ```
5. Post-install check: `mount | head -1` must show squashfs on /rom
   (not tmpfs).

## Notes

- OpenWrt for ipq50xx has **no NSS Wi-Fi offload**: Wi-Fi throughput is
  much lower than on stock firmware. Known limitation (issue #23798).
- Only SNAPSHOT builds exist for this model (no stable release yet).
- Sources: OpenWrt PR #23374, issues #26663 and #23798, repo
  843901020/RedMi-AX5400-openwrt-esmt.
