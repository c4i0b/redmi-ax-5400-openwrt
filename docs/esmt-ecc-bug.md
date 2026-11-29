# The ESMT NAND ECC bug (OpenWrt issue #26663)

## TL;DR

Two NAND vendors ship inside the Xiaomi Redmi AX5400 (RA74):

| NAND | OOB | OpenWrt official image | Why |
|---|---|---|---|
| GigaDevice | 128 B | **boots fine** | 8-bit ECC fits in 128 B OOB |
| **ESMT F50D1G41LB** (this unit) | 64 B | **boot loop** | 8-bit ECC needs 112 B OOB |

The RA74 device tree hardcodes `nand-ecc-strength = <8>` under
`/soc@0/spi@79b0000/nand@0`. The ESMT chip only supports 4-bit ECC
(U-Boot autodetects and uses 4). Result: whatever the OpenWrt kernel
writes (8-bit) is unreadable by U-Boot (4-bit) and vice versa.

**`sysupgrade` reports "successful" even when the device will never boot
again** — it verifies with the same kernel that wrote the data.

Upstream status (as of 2026-11): open, unfixed. The DTS property is still
hardcoded; official snapshot images still carry `nand-ecc-strength = <8>`.

## How to identify the NAND variant (before any flash)

SSH into stock firmware (or read `dmesg` after initramfs boots):

```
[    1.517533] nand: device found, Manufacturer ID: 0xc8, Chip ID: 0x11
[    1.528411] nand: 128 MiB, SLC, erase size: 128 KiB, page size: 2048, OOB size: 64
```

- `0xc8` + OOB 64 = **ESMT** → images must be patched
- `0xc8`... check OOB: 128 = GigaDevice → official images work

This unit: Manufacturer ID 0xc8, OOB 64 → ESMT (confirmed in `logs/`).

## The fix: binary patch, no recompile

Change `nand-ecc-strength` from 8 to 4 inside the DTB of the image
(`qcom,ipq5018` FDT), then recompute the FIT hash nodes
(`/images/fdt-1/hash-1` crc32 + `hash-2` sha1). 25 bytes change per image.

Verification values for this device's DTB (must match after patching):

```
crc32 = 0xc0eb1050
sha1  = 8eef57820bf27220c4e1bddfcf84a4f974a96094
```

These match the values documented by the original hardware investigation
(see `logs/esmt-evidence.md`), proving byte-identical patch output.

### Patching images

```bash
# initramfs-factory.ubi (UBI container: kernel volume holds the FIT)
python3 scripts/ecc/_ubipatch.py <in.ubi> <out.ubi> 4

# Bare FIT / kernel extracted from a sysupgrade tar
python3 scripts/ecc/_fitpatch.py <in.bin> <out.bin> 4
```

`sysupgrade.bin` is a **tar + trailing metadata (`FWx0` JSON)** — it cannot be
repacked without losing metadata. Patch it by equal-length overwrite of the
`kernel` member:

```python
import tarfile
d = bytearray(open(src, 'rb').read())
tf = tarfile.open(src)
m = [x for x in tf.getmembers() if x.name.endswith('/kernel')][0]
kern = open('kern_p4.itb', 'rb').read()   # patched via _fitpatch.py
assert len(kern) == m.size
d[m.offset_data:m.offset_data + m.size] = kern
open(dst, 'wb').write(d)
```

Flash with `sysupgrade -n -F` (the metadata may not be detected after
patching; `-F` forces). **Erase both partitions first** (sysupgrade's
`ubiattach` aborts on old ECC-incompatible data):

```sh
mtd erase ubi_kernel   # mtd18
mtd erase rootfs       # mtd19
```

Tools copied from https://github.com/843901020/RedMi-AX5400-openwrt-esmt
(Apache/unknown license, keep attribution). Original analysis: `logs/esmt-evidence.md`
(Chinese, machine-translatable); the full upstream README also lives in that
GitHub repo.

## Partition map on this unit (OpenWrt view)

```
mtd18  0x00A80000  0x02400000  "ubi_kernel"   <- U-Boot boots slot 0 from here
mtd19  0x02E80000  0x05180000  "rootfs"
```

U-Boot `bootmiwifi` rewrites `flag_boot_rootfs` on every *failed* boot;
once OpenWrt boots successfully the flag stays at 0 (slot 0).
Writing the patched image to slot 0 avoids flag-rewrite issues entirely
(the xmir-patcher flow does this automatically from stock firmware).
