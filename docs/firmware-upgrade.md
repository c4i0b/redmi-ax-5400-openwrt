# Upgrading the firmware WITHOUT bricking (ESMT-safe procedure)

The only safe upgrade path for this device. Do this instead of
`luci-app-attendedsysupgrade`, LuCI's flash dialog, or plain `sysupgrade`
with a downloaded image — all of those brick this router
(see `esmt-ecc-bug.md` for why).

## 1. Check whether upstream fixed the bug

If openwrt/openwrt#26663 is closed AND the shipped DTS derives ECC from
OOB size (not hardcoded), official images become safe — verify first:

```bash
# download official sysupgrade.bin, extract kernel from tar, then:
python3 - <<'EOF'
# quick check: find nand-ecc-strength in the DTB inside the FIT
# (reuse the FDT walker from scripts/ecc/_fitpatch.py)
EOF
# hardcoded=8 -> still broken, continue below
```

Until then: patch everything.

## 2. Download and patch the new image

```bash
cd <workdir>
# current snapshot images:
wget https://downloads.openwrt.org/snapshots/targets/qualcommax/ipq50xx/openwrt-qualcommax-ipq50xx-xiaomi_redmi-ax5400-squashfs-sysupgrade.bin

# 2a. extract the kernel from the tar
python3 - <<'EOF'
import tarfile
src = 'openwrt-qualcommax-ipq50xx-xiaomi_redmi-ax5400-squashfs-sysupgrade.bin'
d = open(src, 'rb').read()
tf = tarfile.open(src)
m = [x for x in tf.getmembers() if x.name.endswith('/kernel')][0]
open('kernel.itb', 'wb').write(d[m.offset_data:m.offset_data + m.size])
print('kernel extracted:', m.size)
EOF

# 2b. patch it
python3 scripts/ecc/_fitpatch.py kernel.itb kernel-p4.itb 4

# 2c. overwrite in place (equal length, preserves FWx0 metadata)
python3 - <<'EOF'
import tarfile
src = 'openwrt-qualcommax-ipq50xx-xiaomi_redmi-ax5400-squashfs-sysupgrade.bin'
dst = 'sysupgrade-patched.bin'
d = bytearray(open(src, 'rb').read())
tf = tarfile.open(src)
m = [x for x in tf.getmembers() if x.name.endswith('/kernel')][0]
kern = open('kernel-p4.itb', 'rb').read()
assert len(kern) == m.size, 'kernel size changed - cannot in-place patch'
d[m.offset_data:m.offset_data + m.size] = kern
open(dst, 'wb').write(d)
print('patched image written:', dst)
EOF
```

## 3. Verify BEFORE flashing (mandatory)

```bash
# exactly 25 bytes differ from the original
cmp -l original.bin sysupgrade-patched.bin | wc -l    # must be 25

# and the DTB hashes inside kernel-p4.itb:
#   crc32 0xc0eb1050
#   sha1  8eef57820bf27220c4e1bddfcf84a4f974a96094
# (re-walk the FDT with the _fitpatch.py walker to read them)
```

If byte count differs or hashes mismatch: STOP. Do not flash.
If kernel size differs from the previous release (assert fails), the
overwrite method needs adjusting — study `esmt-ecc-bug.md` first.

## 4. Flash

```sh
scp -O sysupgrade-patched.bin root@192.168.0.1:/tmp/fw.bin
ssh root@192.168.0.1
sha256sum /tmp/fw.bin        # confirm integrity, compare with PC-side hash
sysupgrade -n -F /tmp/fw.bin
```

Notes:
- `-n` keeps settings reset (cleanest; settings also may not survive a
  snapshot jump anyway). To attempt settings preservation, use plain
  `sysupgrade -F` — but snapshot-to-snapshot config migration is not
  guaranteed.
- The `mtd erase ubi_kernel/rootfs` step from the *initial install*
  (`flash-procedure.md`) is only needed when the partitions contain
  data written with a DIFFERENT ECC setting than the running kernel.
  Upgrades with patched images keep ECC=4 everywhere, so it is normally
  unnecessary — but if `sysupgrade` aborts during `ubiattach`, erase both
  partitions and retry.

## 5. Verify the new boot

```sh
ssh root@192.168.0.1
dmesg | grep -ci "ecc error"        # must be 0
mount | head -1                      # /dev/root on /rom type squashfs
fw_printenv flag_boot_rootfs         # 0
```

## 6. Re-check the carried workarounds (every upgrade)

Two bug workarounds ride on top of upstream bugs. After every flash,
verify whether each is still needed — both are documented with their
upstream tracking and removal tests:

- **ESMT ECC patch**: if openwrt/openwrt#26663 is fixed in the flashed
  revision (§1 above), official images become safe and patching stops.
  Health check regardless: `dmesg | grep -ci "ecc error"` must be 0.
- **WAN PHY fix** (`wan-phy-bug.md`, openwrt/openwrt#25225): boot WITHOUT
  re-installing the rc.local fix first and check
  `cat /sys/class/net/eth0/carrier` (1 = fixed) and RX packets on eth0
  (`/proc/net/dev`). If still broken, re-install:

  ```sh
  scp -O scripts/wan/qca8k-wan-fix.rclocal root@192.168.0.1:/etc/rc.local
  ssh root@192.168.0.1 chmod +x /etc/rc.local
  ```

Plus one performance setting (not a bug workaround, but easy to miss
because nothing breaks — speed just silently drops to ~410-480 Mbps):

- **Flow offloading** (`firewall.@defaults[0].flow_offloading=1`, see
  current-state.md): re-apply after a `-n` flash
  (`uci set ...; uci commit firewall; fw4 reload`) and spot-check with a
  single-stream download (expect ≥600 Mbps where the link allows).

(`-n` wipes ALL settings — WiFi/DNS/netcheck-led/flow-offloading come
back from current-state.md; only the bug workarounds get their own
verify-then-reapply procedure here.)

When both are fixed upstream, delete the workaround files and the
corresponding doc sections — they exist only for as long as the bugs do.

## 7. Archive the flashed image in a release

After §1–§6 pass, create the `openwrt-<rev>` private release with the
exact image that was flashed and the workaround outcomes (applied or
dropped, with upstream bug status). Commands and notes template:
`docs/release-policy.md` — this also records the decision matrix filled
during §1 and §6, so each release documents whether the next upgrade can
drop a workaround.

## 7. Archive the flashed image as a private release (every upgrade)

After §5 and §6 pass, publish the exact image that is now running as
`openwrt-<rev>` (rev from `ubus call system board`), so there is always a
remotely downloadable last-known-good (see "Release policy" in AGENTS.md):

```sh
sha256sum sysupgrade-patched.bin          # put this in the release notes
gh release create "openwrt-<rev>" --title "OpenWrt <rev> (ECC-patched)" \
  --notes "Image actually flashed on 2026-XX-XX. sha256: <hash>.
  Workarounds carried: <ECC patch / WAN rc.local fix / none — fixed upstream>." \
  sysupgrade-patched.bin
```

If the upgrade fixed a carried bug (§6), say so in the notes and delete
the corresponding workaround from the repo — future agents should not
re-apply it blindly. The stock-backup release is immutable and must
never be touched.

Boot loop instead? Do not keep power-cycling; the router may flip
`flag_boot_rootfs` on failed boots. Boot into U-Boot (hold Reset + power
~20 s) and follow recovery in `flash-procedure.md` / `esmt-evidence.md` §8.

## Before you start, always

- Confirm `backups/` exists and is intact (the way back to stock).
- Record the sha256 of the running firmware before upgrading
  (`sha256sum /dev/mtd18` is not stable — instead save the image file
  you flashed last time, or note the revision from
  `ubus call system board`).
