#!/usr/bin/env python3
"""ESMT ECC patch + structural verification for a SELF-BUILT sysupgrade image.

Adapts docs/firmware-upgrade.md §3 to an image we compiled ourselves, where
the snapshot reference hashes do not apply: verification is structural
(which bytes changed, where) instead of against fixed constants.

Usage:  python3 ecc_patch_selfbuilt.py <built-sysupgrade.bin> <output.bin>
Run via `just ecc-patch <image>` (tooling container). Exits non-zero on
ANY verification failure.

SHA-1 is not a security choice here: it is the algorithm of the FIT hash-2
node that the bootloader itself verifies (hence usedforsecurity=False).
"""
import hashlib
import importlib.util
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zlib

# self-locating: works in the tooling-container bind mount and in a
# plain checkout (CI) alike
FITPATCH = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                        '_fitpatch.py')

# load the walker from the sibling module by path (no sys.path games)
_spec = importlib.util.spec_from_file_location('_fitpatch', FITPATCH)
if _spec is None or _spec.loader is None:
    raise RuntimeError(f'cannot load module spec from {FITPATCH}')
_fitpatch = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_fitpatch)
walk = _fitpatch.walk
be32 = _fitpatch.be32


def analyze(b):
    """Return (ecc_offsets, hash_ranges, dtb_span, dtb_blob) for a FIT image.

    ecc_offsets: [(abs_offset, value)] of every nand-ecc-strength in the DTB
    hash_ranges: [(abs_offset, len, algo)] of fdt-1 hash-1/hash-2 values
    """
    dtb = None
    for path, name, vabs, ln, _val in walk(b, 0):
        if path.startswith('/images/') and name == 'data' and '/hash' not in path:
            typ = None
            for p2, n2, _a2, _l2, v2 in walk(b, 0):
                if p2 == path and n2 == 'type':
                    typ = v2.rstrip(b'\x00').decode()
            if typ == 'flat_dt':
                dtb = (vabs, ln)
    if not dtb:
        raise ValueError('flat_dt subimage not found')
    ecc = []
    for _path, name, vabs, ln, _val in walk(b, dtb[0]):
        if name == 'nand-ecc-strength' and ln == 4:
            ecc.append((vabs, be32(b, vabs)))
    hashes = []
    for path, name, vabs, ln, _val in walk(b, 0):
        if name == 'value' and path.endswith(('/hash-1', '/hash-2')):
            parent = path.rsplit('/', 1)[0]
            if not parent.endswith('/fdt-1'):
                continue
            algo = None
            for p2, n2, _a2, _l2, v2 in walk(b, 0):
                if p2 == path and n2 == 'algo':
                    algo = v2.rstrip(b'\x00').decode()
            if algo:
                hashes.append((vabs, ln, algo))
    blob = b[dtb[0]:dtb[0] + dtb[1]]
    return ecc, hashes, dtb, blob


def main():
    src, dst = sys.argv[1], sys.argv[2]
    try:
        with open(src, 'rb') as f:
            data = f.read()
    except OSError as e:
        print(f'cannot read source image: {e}')
        return 1
    print(f'source image: {src} ({len(data)} bytes)')

    # 1. extract the kernel from the sysupgrade tar
    with tarfile.open(src) as tf:
        m = [x for x in tf.getmembers() if x.name.endswith('/kernel')][0]
    kern = data[m.offset_data:m.offset_data + m.size]
    print(f'kernel extracted: {m.name} ({m.size} bytes)')

    # 2. run the ECC patcher on a scratch copy
    tmpdir = tempfile.mkdtemp(prefix='eccpatch-')
    try:
        kern_in = os.path.join(tmpdir, 'kernel.itb')
        kern_out = os.path.join(tmpdir, 'kernel-p4.itb')
        try:
            with open(kern_in, 'wb') as f:
                f.write(kern)
        except OSError as e:
            print(f'cannot write scratch kernel: {e}')
            return 1
        r = subprocess.run([sys.executable, FITPATCH, kern_in, kern_out, '4'],
                           capture_output=True, text=True)
        sys.stdout.write(r.stdout)
        if r.returncode != 0 or 'nand-ecc-strength 8 -> 4' not in r.stdout:
            print('!! fitpatch failed or patched nothing')
            return 1
        try:
            with open(kern_out, 'rb') as f:
                patched_kern = f.read()
        except OSError as e:
            print(f'cannot read patched kernel: {e}')
            return 1
        if len(patched_kern) != m.size:
            raise ValueError('kernel size changed - cannot in-place patch')

        # 3. splice back into a copy
        buf = bytearray(data)
        buf[m.offset_data:m.offset_data + m.size] = patched_kern
        try:
            with open(dst, 'wb') as f:
                f.write(bytes(buf))
        except OSError as e:
            print(f'cannot write output image: {e}')
            return 1
        print(f'patched image written: {dst}')
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)

    # 4. structural verification (kernel-relative coordinates)
    orig, patched = kern, patched_kern
    ecc_o, hash_o, dtb_o, blob_o = analyze(orig)
    ecc_p, hash_p, dtb_p, blob_p = analyze(patched)

    # full image sanity: nothing changed outside the kernel span
    off, size = m.offset_data, m.size
    img_orig, img_patched = data, bytes(buf)
    if img_orig[:off] != img_patched[:off]:
        raise ValueError('image changed before kernel span')
    if img_orig[off + size:] != img_patched[off + size:]:
        raise ValueError('image changed after kernel span')

    n = len(ecc_o)
    if n < 1:
        raise ValueError('no nand-ecc-strength found in original')
    if len(ecc_p) != n:
        raise ValueError('ecc node count changed')
    print(f'nand-ecc-strength nodes: {n}')
    for off, val in ecc_o:
        if val != 8:
            raise ValueError(f'original node at 0x{off:x} is {val}, expected 8')
    for (off_o, _), (off_p, val_p) in zip(ecc_o, ecc_p, strict=True):
        if off_o != off_p or val_p != 4:
            raise ValueError(f'patched node mismatch at 0x{off_p:x}')
    print('all nodes: 8 -> 4 at identical offsets')

    crc = zlib.crc32(blob_p) & 0xffffffff
    # SHA-1 is the FIT hash-2 algorithm the bootloader itself verifies,
    # not a security choice (hence usedforsecurity=False).
    sha1_digest = hashlib.new('sha1', blob_p, usedforsecurity=False).digest()
    sha = sha1_digest.hex()
    ok_crc = ok_sha = False
    for off, _ln, algo in hash_p:
        if algo == 'crc32':
            ok_crc = (be32(patched, off) == crc)
        elif algo == 'sha1':
            ok_sha = (patched[off:off + 20] == sha1_digest)
    if not (ok_crc and ok_sha):
        raise ValueError('fdt-1 hash nodes do not match recomputed DTB hashes')
    print('fdt-1 hash nodes match recomputed DTB hashes')

    allowed = set()
    for off, ln, _algo in hash_p:
        allowed.update(range(off, off + ln))
    for off, _ in ecc_p:
        allowed.update(range(off, off + 4))
    diffs = [i for i in range(len(orig)) if orig[i] != patched[i]]
    bad = [i for i in diffs if i not in allowed]
    print(f'bytes differing: {len(diffs)} (allowed set: {len(allowed)} bytes) '
          f'bad: {len(bad)}')
    if bad:
        for i in bad[:10]:
            print(f'  UNEXPECTED diff at 0x{i:x}')
        return 1

    print('REFERENCE VALUES FOR THIS IMAGE (record in log + release notes):')
    print(f'  DTB crc32 = 0x{crc:08x}')
    print(f'  DTB sha1  = {sha}')
    if crc == 0xc0eb1050 and sha == '8eef57820bf27220c4e1bddfcf84a4f974a96094':
        print('  (equals the snapshot reference values - DTB unchanged from snapshot)')
    print('VERIFICATION PASSED')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, tarfile.TarError, AssertionError) as e:
        print(f'VERIFICATION FAILED: {type(e).__name__}: {e}')
        sys.exit(1)
