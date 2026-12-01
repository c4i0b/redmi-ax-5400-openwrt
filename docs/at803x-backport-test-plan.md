# TEMPORARY — at803x probe-fix backport test (PR #25225)

> Working plan, not a permanent doc. **Delete this file** once the test
> report is posted on the PR and the outcome is folded into
> `docs/wan-phy-bug.md`. It exists only because the owner asked for a
> written plan while the test is pending.

## Context — PR #25225 timeline (what we said, what came back)

Device bug behind all of this: the RA74 WAN port is dead at every
unpatched boot (openwrt/openwrt#24696, same failure on #26157) — the
QCA8337 PHY4 ↔ IPQ5018 GE PHY CPU link never negotiates. Local
authority for diagnosis and the v4 workaround: `docs/wan-phy-bug.md`.

- **2026-09-16** — Yongzhaooo (PR author) opens #25225, "kernel: qca8k:
  restore QCA8337 PHY-to-PHY CPU links": disable SmartSpeed on PHY CPU
  links, plus a generic DSA change passing PHY flags to shared ports
  (`709`). Fixes #24696.
- **2026-09-17** — robimarko (maintainer): "The generic DSA patch needs
  to go upstream." PR restructured; `709` sent to netdev as RFC — the
  PR stays open, blocked on upstream review.
- **2026-10-02 / 10-20** — Yongzhaooo's status updates: the SmartSpeed
  patch is only a workaround. Real cause: the at803x driver wrote the
  IPQ5018 GE PHY analog settings only at MAC attach (~39 s post-probe),
  so the first autoneg ran on reset defaults and SmartSpeed downshifted
  both ends. Two fixes accepted upstream; the PR will drop the
  SmartSpeed patch and backport the probe fix instead.
- **2026-11-29 — us (c4i0b)**, register-level confirmation
  ([comment](https://github.com/openwrt/openwrt/pull/25225#issuecomment-7256911557)):
  in the broken boot the QCA8337 PHY4 loses its 1000BASE-T advertisement
  (reg 0x09 `0x0600`→`0x0400`) while the IPQ5018 GE side keeps its own
  (`0x0200`) — autoneg never completes. From the settled broken state,
  the patch's register writes (clear SmartSpeed, restore adv, restart
  autoneg) brought the link up in ~4 s with no rebind; but the same
  writes from userspace at boot worked only ~1 in 4 boots (PHYs still
  mid downshift) — which supports a driver-level fix. Also noted: the
  failure hits target/qualcommax too (worth a label), and the GE side
  has SmartSpeed enabled as well (reg 0x14 = `0x282c`). Closed with:
  "I plan to build an image with this patch and report back with a
  Tested-by."
- **2026-11-30 — Yongzhaooo's reply**
  ([comment 7291675706](https://github.com/openwrt/openwrt/pull/25225#issuecomment-7291675706)):
  confirms our dumps match his board's; redirects our planned build —
  don't spend it on the SmartSpeed patch (it will be dropped), test
  **main + only the 17baf30a0e64 backport** instead (next section). On
  #26157 he reads our data as pointing at PHY initialization rather
  than conduit ordering (#26511 takes that route), since our GE PHY
  keeps advertising 1000BASE-T in the broken state.

## The ask

Yongzhaooo's reply to our register-level confirmation
([openwrt/openwrt#25225 comment 7291675706](https://github.com/openwrt/openwrt/pull/25225#issuecomment-7291675706)):

> please test current main plus only that backport in
> `target/linux/qualcommax/patches-6.18/` (no SmartSpeed patch, no 709).
> It applies to 6.18.64 with offsets only. I can't vouch for that exact
> combination myself, because all my hardware runs also had 709, so a
> Tested-by on it would help more than one on the SmartSpeed patch.

Root cause per his analysis: the at803x driver wrote the IPQ5018 GE PHY
analog settings only at MAC attach (~39 s after probe), so the first
autoneg ran with reset defaults and SmartSpeed downshifted both PHYs.
Upstream fixes:

- `20f3599d85b4` — short-cable DAC values (FIELD_PREP): in main since
  6.18.56 → **already in the 6.18.64 tarball** (verified in source).
- `17baf30a0e64` — analog settings at probe: net-next for v7.4 →
  **needs the local backport** (this test).

So the test image = OpenWrt main (kernel 6.18.64) + ONLY the backport of
`17baf30a0e64`. No SmartSpeed patch, no 709 shared-port PHY flags.

## Preparation — DONE (2026-11-30)

- Tree: `~/Projects/openwrt`, main @ `43276866f7fd` (shallow clone).
- Kernel: **6.18.64** (`target/linux/generic/kernel-6.18`).
- DAC fix present in the pristine tarball:
  `FIELD_PREP(IPQ5018_PHY_DAC_MASK` in `drivers/net/phy/qcom/at803x.c`
  (before any OpenWrt patch).
- Backport created and committed **locally** (`53a1499`, never pushed):
  `target/linux/qualcommax/patches-6.18/0092-v7.4-net-phy-qcom-at803x-Apply-IPQ5018-analog-settings-at-probe.patch`
  - Upstream commit message preserved verbatim (mbox headers, `Fixes:`,
    sign-offs, Link, diffstat — git-am compatible, formality-check clean).
  - Refreshed with quilt against the 6.18.64 + OpenWrt stack: the +14
    line offset vs 0089 (at803x clock management) is gone.
  - Verified end-to-end: `make target/linux/clean` → `make
    target/linux/prepare QUILT=1` → `quilt push -a` = 693 patches, rc=0,
    ours applies clean (no offset, no fuzz) at its sorted series position.
- `.config`: qualcommax/ipq50xx, `xiaomi_redmi-ax5400`, `make defconfig`.
- Kernel build_dir left in the fully-pushed quilt state (ready for
  `make target/linux/compile`).
- Upstream commits archived: `dist/upstream/{17baf30a0e64.patch,
  20f3599d85b4.patch}` (+ `dist/upstream/netnext.git` fetch cache).
- One-off container installs (NOT yet in `Containerfile`): `quilt`,
  `gawk`, `libncurses-dev`. If the build proceeds, move them into the
  `Containerfile` and rebuild the box per `docs/tooling.md` invariants.

## Remaining steps — NOT started

### 0. Resume check (run this first in a fresh session)

```sh
distrobox enter xmir -- bash -lc 'cd ~/Projects/openwrt && git log --oneline -2 && quilt --version && which gawk'
```

- `git log --oneline -2` must show exactly `53a1499` (backport) on top of
  `4327686` (main @ 2026-12-01). **Never `git pull`/`reset` this tree** —
  the Tested-by is only valid for this exact `main + 0092` state.
- If `quilt`/`gawk` are missing (box was recreated since 2026-11-30),
  re-install one-off: `sudo apt-get install -y quilt gawk libncurses-dev`.
  `make`'s prereq check fails without them.
- `ethtool` is NOT installed after a `-n` flash — use sysfs for the
  speed/carrier checks above; install `mdio-tools` (and `ethtool`) only
  for the register reads, via WAN or the reverse tunnel.

### 1. Build the image

```sh
distrobox enter xmir -- bash -lc 'cd ~/Projects/openwrt && make -j$(nproc)'
```

- First build compiles the toolchain (expect 30–60+ min; subsequent
  builds are incremental).
- Output: `bin/targets/qualcommax/ipq50xx/openwrt-qualcommax-ipq50xx-
  xiaomi_redmi-ax5400-squashfs-sysupgrade.bin`.
- The tree must stay exactly `main + 0092`. Do NOT merge the PR branch,
  do NOT add 709/SmartSpeed patches — anything else invalidates the
  Tested-by. If Yongzhaooo updates the PR before we flash, re-read his
  latest instructions.

### 2. ECC patch + verification (MANDATORY)

`docs/firmware-upgrade.md` §1 (re-check openwrt/openwrt#26663 status —
expected still open) and §2–§3 (extract kernel.itb → `_fitpatch.py` →
25 bytes changed, DTB crc32 `0xc0eb1050`, sha1
`8eef57820bf27220c4e1bddfcf84a4f974a96094`). No exceptions.

### 3. Flash + clean test

- Flash with `sysupgrade -n -F` (§4). First-boot access per
  `docs/post-flash-restore.md` step 1 (owner registers the SSH key or
  provides the password transiently).
- **Do NOT run step 2 of the restore runbook (WAN fix install) before
  testing** — that step is already "test first, install only if the bug
  persists" and this IS the test. The image must resolve the WAN link
  by the kernel patch alone.
- Install `mdio-tools` for register reads: if the fix works, WAN/internet
  is up → normal `apk`; if it fails, use the reverse tunnel
  (`docs/apk-tunnel.md`).

### 4. Test matrix (log to `logs/wan-phy-at803x-backport-test-<date>.txt`)

Boots: the sysupgrade boot itself + at least 3–5 cold power cycles
(20 s, **owner's hands**) + 1 warm reboot. Per boot, record:

| check | pass condition |
|---|---|
| `/sys/class/net/eth0/carrier` | 1 (early — before netifd opens wan, not ~+39 s) |
| `grep eth0 /proc/net/dev` | RX packets > 0 |
| WAN DHCP / internet | lease obtained |
| `cat /sys/class/net/eth0/speed` | 1000 (and `/duplex` = full) |
| `dmesg` link-up timing | GE/CPU link up at probe time, not at MAC attach |
| PHY4 `90000.mdio-1:04` regs | 0x01 = `0x796d`, 0x09 = `0x0600`, 0x14 = `0x082c` |
| GE PHY `88000.mdio-1:07` regs | 0x09 = `0x0200`, 0x14 = `0x282c` |
| ecc errors in `dmesg` | 0 |

Key differentiator: **SmartSpeed stays enabled** (PHY4 `0x082c`, GE
`0x282c`) while the link negotiates 1000BASE-T — that proves the
root-cause fix works, as opposed to the SmartSpeed workaround which
disables it. Include boot count (e.g. "5/5 boots clean") in the report.

### 5. Report (owner writes the comment, not the agent)

- `Tested-by` for qualcommax/ipq5018 (Redmi AX5400 RA74) on PR #25225,
  with the register table and boot counts.
- Owner decision: whether to mention the local ESMT ECC DTB patch in
  the comment (DTB-only, does not touch the driver under test — pure
  transparency question, not correctness).

### 6. Aftermath

- **Pass** → fold the confirmation into `docs/wan-phy-bug.md`; the
  workaround-removal criterion there shifts from "PR #25225 merged" to
  "this at803x backport lands in OpenWrt main"; archive the flashed
  image as a release per `docs/release-policy.md`; delete this doc.
- **Fail** → restore the v4 workaround (`docs/post-flash-restore.md`
  step 2), and still report the failure data to the PR — a clean
  main+backport-only failure would falsify the root-cause theory and is
  exactly the signal Yongzhaooo lacks.

## Guardrails

- Never flash an unverified image (AGENTS.md; ECC patch + hashes).
- Owner performs power cycles; agent never writes PR comments or
  handles passwords/keys.
- If anything in §2/§3 fails the verification: STOP, no flash.
