#!/usr/bin/env python3
"""Patch nand-ecc-strength inside the kernel volume of an OpenWrt UBI image.

The AX5400 DTB hardcodes nand-ecc-strength = <8> (needs 128-byte OOB); units
with an ESMT F50D1G41LB have only 64 bytes of OOB and need <4>.

UBI kernel volumes are *dynamic* (vol_type=1), so data_size/data_crc are unused
and only the 64-byte VID header is CRC-protected.  Patching bytes inside the
data area therefore needs no UBI metadata fixup - only the FIT hash nodes.

usage: python _ubipatch.py <in.ubi> <out.ubi> [strength]

SHA-1 is not a security choice here: it is the algorithm of the FIT hash-2
node that the bootloader itself verifies (hence usedforsecurity=False).
"""
import hashlib
import struct
import sys
import zlib

PEB = 131072
try:
    STRENGTH = int(sys.argv[3]) if len(sys.argv) > 3 else 4
except ValueError:
    print('strength must be an integer')
    sys.exit(1)


def be32(b, o):
    return struct.unpack('>I', b[o:o + 4])[0]


def walk(b, off):
    f = struct.unpack('>10I', b[off:off + 40])
    if f[0] != 0xd00dfeed:
        raise ValueError(f'not an FDT at 0x{off:x}')
    p = off + f[2]
    end = p + f[9]
    path = []
    while p < end:
        tok = be32(b, p)
        p += 4
        if tok == 1:
            e = b.index(b'\x00', p)
            path.append(b[p:e].decode(errors='replace'))
            p = (e + 1 + 3) & ~3
        elif tok == 2:
            if path:
                path.pop()
        elif tok == 3:
            ln = be32(b, p)
            noff = be32(b, p + 4)
            p += 8
            vabs = p
            val = b[p:p + ln]
            p = (p + ln + 3) & ~3
            s = off + f[3] + noff
            e = b.index(b'\x00', s)
            yield '/'.join(path), b[s:e].decode(errors='replace'), vabs, ln, val
        elif tok == 9:
            break


def main():
    src, dst = sys.argv[1], sys.argv[2]
    try:
        with open(src, 'rb') as f:
            d = bytearray(f.read())
    except OSError as e:
        print(f'cannot read {src}: {e}')
        return 1
    print(f'输入: {src} ({len(d)} 字节, {len(d) // PEB} PEB)')

    # 1) 收集内核卷 (vol_id == 0) 的 LEB，按 lnum 排序
    lebs = []
    for i in range(len(d) // PEB):
        p = i * PEB
        if d[p:p + 4] != b'UBI#':
            continue
        vid_off = be32(d, p + 16)
        data_off = be32(d, p + 20)
        if d[p + vid_off:p + vid_off + 4] != b'UBI!':
            continue
        vol_id = be32(d, p + vid_off + 8)
        lnum = be32(d, p + vid_off + 12)
        if vol_id != 0:
            continue
        lebs.append((lnum, p + data_off))
    lebs.sort()
    if not lebs:
        print('!! 没找到 vol_id=0 的卷')
        return 1
    first_off = lebs[0][1]
    leb_size = PEB - (first_off % PEB)
    print(f'  内核卷: {len(lebs)} 个 LEB, LEB 大小 {leb_size}')

    # 2) 拼出卷数据
    vol = bytearray()
    for _lnum, off in lebs:
        vol += d[off:off + leb_size]
    if vol[:4] != b'\xd0\x0d\xfe\xed':
        print(f'!! 卷起始不是 FDT (得到 {bytes(vol[:4])!r})')
        return 1
    print(f'  卷数据 {len(vol)} 字节, FIT magic OK')

    # 3) 找 flat_dt 子镜像
    dtb_off = dtb_len = None
    types = {}
    for path, name, _vabs, _ln, val in walk(vol, 0):
        if name == 'type':
            types[path] = val.rstrip(b'\x00').decode()
    for path, name, vabs, ln, _val in walk(vol, 0):
        if name == 'data' and types.get(path) == 'flat_dt':
            dtb_off, dtb_len = vabs, ln
            print(f'  flat_dt: {path}  off=0x{vabs:x} len={ln}')
    if dtb_off is None or dtb_len is None:
        print('!! 没找到 flat_dt')
        return 1

    # 4) 改 nand-ecc-strength
    n = 0
    for path, name, vabs, ln, _val in walk(vol, dtb_off):
        if name == 'nand-ecc-strength' and ln == 4:
            old = be32(vol, vabs)
            struct.pack_into('>I', vol, vabs, STRENGTH)
            print(f'  补丁 {path}: {old} -> {STRENGTH}')
            n += 1
    if not n:
        print('!! 没找到 nand-ecc-strength')
        return 1

    # 5) 重算 fdt-1 的哈希
    blob = bytes(vol[dtb_off:dtb_off + dtb_len])
    crc = zlib.crc32(blob) & 0xffffffff
    sha = hashlib.new('sha1', blob, usedforsecurity=False).digest()
    fixed = 0
    for path, name, vabs, ln, _val in walk(vol, 0):
        if name != 'value' or '/fdt-1/hash-' not in path:
            continue
        algo = None
        for p2, n2, _a2, _l2, v2 in walk(vol, 0):
            if p2 == path and n2 == 'algo':
                algo = v2.rstrip(b'\x00').decode()
        if algo == 'crc32' and ln == 4:
            struct.pack_into('>I', vol, vabs, crc)
            print(f'  更新 {path} (crc32) = 0x{crc:08x}')
            fixed += 1
        elif algo == 'sha1' and ln == 20:
            vol[vabs:vabs + 20] = sha
            print(f'  更新 {path} (sha1) = {sha.hex()}')
            fixed += 1

    # 6) 写回各个 LEB
    for idx, (_lnum, off) in enumerate(lebs):
        d[off:off + leb_size] = vol[idx * leb_size:(idx + 1) * leb_size]
    try:
        with open(dst, 'wb') as f:
            f.write(d)
    except OSError as e:
        print(f'cannot write {dst}: {e}')
        return 1
    print(f'输出: {dst} ({len(d)} 字节)  哈希更新 {fixed} 处')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, struct.error) as e:
        print(f'FAILED: {type(e).__name__}: {e}')
        sys.exit(1)
