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

- Tree: `~/Projects/openwrt`, main @ `eb9e4148d4e9` (shallow clone;
  bumped 2026-12-01 from 43276866f7fd — newer tip available, kernel
  6.18.64 unchanged, no at803x/qca8k changes).
- Kernel: **6.18.64** (`target/linux/generic/kernel-6.18`).
- DAC fix present in the pristine tarball:
  `FIELD_PREP(IPQ5018_PHY_DAC_MASK` in `drivers/net/phy/qcom/at803x.c`
  (before any OpenWrt patch).
- Backport created and committed **locally** (`de6d19a`, re-applied on
  the bumped base; never pushed):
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

## Owner checkpoints (the ONLY points this run needs you)

The agent drives everything else autonomously, start to finish. Plan
the day around these three:

1. **Power cycles** — each cold boot is a 20 s hold, owner's hands.
   The agent asks, waits, then measures. (Config preservation removed
   the post-flash SSH checkpoint — the key survives the flash.)
2. **The PR reply** — the agent registers a complete suggested reply
   in `logs/`; posting it is yours.

## Remaining steps — NOT started

### 0. Resume check (run this first in a fresh session)

```sh
distrobox enter xmir -- bash -lc 'cd ~/Projects/openwrt && git log --oneline -2 && quilt --version && which gawk && grep -E "^CONFIG_TARGET_qualcommax" .config'
```

- `git log --oneline -2` must show exactly `de6d19a` (backport) on top of
  `eb9e414` (main @ 2026-12-01, bumped from 43276866f7fd the same day —
  kernel still 6.18.64, nothing in at803x/qca8k changed, quilt stack
  re-verified clean). **Never `git pull`/`reset` this tree** —
  the Tested-by is only valid for this exact `main + 0092` state.
  On any mismatch (or a missing tree/`.config`): STOP and report to the
  owner; do not repair or re-clone autonomously. The backport is
  re-derivable from `dist/upstream/17baf30a0e64.patch` + the recipe in
  the Preparation section, but that is the owner's call.
- **Check the PR thread first** (`gh pr view 25225 --repo openwrt/openwrt
  --comments`): if Yongzhaooo or a maintainer posted after 2026-11-30,
  re-read before building — the scope may have moved (he may carry the
  backport in the PR himself by then).
- If `quilt`/`gawk` are missing (box was recreated since 2026-11-30),
  re-install one-off: `sudo apt-get install -y quilt gawk libncurses-dev`.
  `make`'s prereq check fails without them.
- `.config` must show `CONFIG_TARGET_qualcommax=y`,
  `CONFIG_TARGET_qualcommax_ipq50xx=y`,
  `CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_xiaomi_redmi-ax5400=y`
  — **dash, not underscore**: an underscored symbol is silently
  dropped by defconfig and the build falls back to another device
  (bit us on 2026-12-01). If missing, write those three lines into
  `.config`, run `make defconfig`, re-grep to confirm.
- `ethtool` is NOT installed after a `-n` flash — use sysfs for the §4
  speed/carrier checks; install `mdio-tools` (and `ethtool`) only for
  the register reads, via WAN or the reverse tunnel.

### 1. Build the image

Background run with a log — the first build compiles the toolchain
(30–60+ min; subsequent builds are incremental):

```sh
distrobox enter xmir -- bash -lc 'cat > ~/build-test-image.sh <<"EOF"
cd ~/Projects/openwrt
df -h . | tail -1
make -j"$(nproc)"
echo "BUILD_RC=$?"
EOF
rm -f /tmp/build.log; nohup bash ~/build-test-image.sh > /tmp/build.log 2>&1 & disown; echo started'
# poll: distrobox enter xmir -- bash -lc 'tail -2 /tmp/build.log; grep BUILD_RC /tmp/build.log && echo BUILD_DONE'
```

- Sanity first: the build needs ~15–20 GB free (the df line above).
- If `make` fails on a missing host tool (the prereq check does not
  cover everything — rsync/unzip and friends): one-off
  `sudo apt-get install -y <tool>` inside the box and rerun. Do not
  edit the `Containerfile` mid-run.
- If it fails on a missing feed package:
  `./scripts/feeds update -a && ./scripts/feeds install -a`, then rerun.
- Output: `bin/targets/qualcommax/ipq50xx/openwrt-qualcommax-ipq50xx-
  xiaomi_redmi-ax5400-squashfs-sysupgrade.bin`. Record its sha256 in
  the test log before moving on.
- The tree must stay exactly `main + 0092`. Do NOT merge the PR branch,
  do NOT add 709/SmartSpeed patches — anything else invalidates the
  Tested-by.

### 2. ECC patch + verification (MANDATORY — adapted for a self-built image)

The reference hashes (crc32 `0xc0eb1050`, sha1
`8eef57820bf27220c4e1bddfcf84a4f974a96094`) pin the **snapshot's**
DTB. This image is self-built, so its DTB can differ byte-wise —
verify structurally, not against those constants:

1. Check openwrt/openwrt#26663 is still unfixed (firmware-upgrade.md §1).
2. Stage in `firmware/` (gitignored): copy the built sysupgrade.bin
   there, extract `kernel.itb` from the tar (firmware-upgrade.md §2a).
3. `python3 scripts/ecc/_fitpatch.py kernel.itb kernel-p4.itb 4` — the
   output MUST contain at least one `nand-ecc-strength 8 -> 4` line
   (one occurrence expected — count and log them).
4. In-place overwrite into the staged tar copy (§2c; the script keeps
   lengths equal — the assert must hold).
5. Verification:
   - `cmp -l` original vs patched: every differing byte must be a DTB
     `nand-ecc-strength` byte or sit inside the fdt-1 hash-1/hash-2
     values the script printed offsets for. ~25 bytes expected
     (1 DTB + 4 crc + 20 sha1); fewer is legitimate (a recomputed hash
     byte can coincide unchanged); anything outside those offsets =
     STOP.
   - Re-walk the patched `kernel-p4.itb` with the `_fitpatch.py` FDT
     walker: every `nand-ecc-strength` node reads 4, and fdt-1
     hash-1/hash-2 match the recomputed DTB hashes.
   - Record the printed new crc32/sha1 in the test log — these are THE
     reference values for this image (also into the release notes).
     Equal to the snapshot values = DTB unchanged; note it, not
     required.
6. Any mismatch: STOP, do not flash, report to the owner.

### 3. Flash + clean test (REVISED 2026-12-01: keep user config)

Owner preference: do NOT wipe the router (`-n` dropped). Flash with
plain `sysupgrade -F` so the overlay survives (wifi, root password,
SSH key, installed packages incl. `mdio-tools`). Consequences:

- The v4 workaround files also survive → they would mask the test.
  Boot 1 (the sysupgrade boot) is therefore NOT a test boot. After it:
  verify health, then DISABLE both workaround layers (backup first) and
  run the clean matrix from boot 2 on (warm reboot + power cycles).
- SSH key auth works right after the flash (key is in the overlay) —
  the original checkpoint 1 disappears; the power cycles and the
  reply posting remain as checkpoints.
- Extra insurance for the snapshot jump: `sysupgrade -b` backup
  downloaded to the PC BEFORE flashing.

Flow:

1. Pre-flash: router reachable (`ssh -o BatchMode=yes root@192.168.0.1`),
   `sysupgrade -b /tmp/backup.tar` → scp to `backups/` on the PC.
   Record current revision (`ubus call system board`).
2. Flash the patched image (`scp` to `/tmp/fw.bin`, sha256 both sides,
   `sysupgrade -F /tmp/fw.bin` — NO `-n`).
3. Boot 1 (not a test boot): wait for SSH, then verify: ECC health
   (`dmesg | grep -ci "ecc error"` = 0), mount/rootfs sane, user config
   intact (wifi SSIDs present, `uci show wireless` non-empty, packages
   list unchanged), WAN/internet up. Any breakage → stop and report.
4. Disable the workaround (script it, scp, run — per AGENTS.md quoting
   rules):
   - `mv /etc/hotplug.d/iface/09-wan-fix /root/disabled-09-wan-fix`
   - back up `/etc/rc.local` → strip the WAN-fix block (keep the rest)
   - `/root/wan-rebind.sh` stays (manual rescue only, never runs alone)
   - check watchcat: if it reboots on WAN ping loss, disable that
     instance for the test window (it would inject fake reboots)
5. Boot 2 = warm reboot (agent-run) — first CLEAN test boot.
   Boots 3..N = cold power cycles (OWNER CHECKPOINT — 20 s hold),
   then poll `ssh -o BatchMode=yes root@192.168.0.1` every ~10 s
   (up to 3 min) until the router answers, wait ~60 s for netifd/DHCP
   to settle, run the §4 checks, log as the next boot number. Reading
   dmesg after the fact loses nothing — the ring buffer keeps the whole
   boot.
6. After the matrix: re-enable the workaround only if the test FAILED
   (§6); on PASS leave it disabled and fold the outcome into
   `wan-phy-bug.md` (removal criteria there).

`mdio-tools` survives the flash (overlay) — no apk/tunnel needed for
register reads. Exact mdio syntax: `logs/wan-phy-live-validation-
2026-11-29.txt` (`mdio 90000.mdio-1 0x04 raw ...`).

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

Decision rule: **PASS** = every row green on every boot. One single red
row (carrier 0, RX 0, no lease, sub-gigabit) = **FAIL** → §6 fail
branch, even if every other boot is clean. Timing evidence must use
`dmesg` timestamps (monotonic from kernel start), never `logread`
wall-clock — no RTC on this router, ntpd jumps the clock mid-boot
(`wan-phy-bug.md`).

### 4b. Piggyback checks (near-zero extra cost, high value to the PR)

- **Full `dmesg` + `logread` capture per boot** into the log file. The
timestamped sequence probe → PHY link → netifd/udhcpc is the direct
evidence for Yongzhaooo's mechanism: with the fix, the CPU link must
come up at probe time, not ~+39 s at MAC attach. A plain "works" does
not distinguish the two.
- **WAN throughput sanity** once internet is up (owner's usual
speedtest/transfer): no regression vs. the daily-driver baseline.
Analog settings applied earlier should cost nothing, but this is the
first time this board runs the DAC + probe fixes together.
- **Soak**: keep the test image running for a few hours (ideally
overnight) before posting the Tested-by. Best combined with running
the rest of the restore runbook (minus step 2) so the router is the
actual daily driver — realistic traffic. `netcheck-led` (restore step
4) doubles as the soak watchdog: yellow Internet LED = WAN down.
Re-check carrier, error counters and the `ecc error` count at the end.

### 5. Suggested reply — agent registers it, never posts

When §4/§4b are done, fill the template below **completely**: every
slot, every boot, every register value, every timing — detail beyond
what seems necessary is fine. Write the result to
`logs/pr25225-suggested-reply-<date>.md` and reference it from the test
log. The agent NEVER posts it to GitHub — posting is owner checkpoint 3.
On FAIL, fill the failure block instead, same completeness.

```text
Environment and build:
- Device: Xiaomi Redmi AX5400 (RA74), qualcommax/ipq5018. eth0 = WAN via
  the QCA8337 PHY4 (port 5) to IPQ5018 GE PHY CPU link (no cable between
  them); eth1 = LAN via QCA8337 port 6 SGMII.
- OpenWrt current main eb9e4148d4e9 (2026-12-01), kernel 6.18.64,
  self-built (aarch64_cortex-a53/musl), built <build-date>.
- On top of main: exactly one patch — the backport of 17baf30a0e64 as
  target/linux/qualcommax/patches-6.18/0092-v7.4-net-phy-qcom-at803x-
  Apply-IPQ5018-analog-settings-at-probe.patch, produced by quilt-import
  of the upstream mbox + quilt refresh against the 6.18.64 OpenWrt stack
  (removes the +14-line offset vs the 0089 at803x clock backport; applies
  clean in series order, no fuzz). No SmartSpeed patch, no 709.
  20f3599d85b4 is already in 6.18.64, so this is exactly the
  main + backport-only combination you could not vouch for.
- Local board note: the image carries a DTB-only nand-ecc-strength 8->4
  binary patch for this unit's ESMT NAND (openwrt#26663); it touches no
  driver under test.

Test: <N> boots — 1 sysupgrade boot, <n> cold power cycles (20 s off,
owner-performed), 1 warm reboot. Result: <all clean / failure on boot(s)
<k>>.

Per-boot results:
| boot | type | carrier | RX>0 | DHCP | eth0 speed | PHY4 r0x09 | GE r0x09 | link-up (dmesg s) |
|------|------|---------|------|------|------------|------------|----------|-------------------|
| 1    | sysupgrade | <fill> | <fill> | <fill> | <fill> | <fill> | <fill> | <fill> |
<one row per boot, all filled>

Registers after boot, mdio-tools (identical across all boots):
  QCA8337 PHY4  90000.mdio-1:04: r0x00 <v>, r0x01 <0x796d>, r0x04 <v>,
  r0x05 <v>, r0x09 <0x0600>, r0x0a <v>, r0x14 <0x082c>
  IPQ5018 GE    88000.mdio-1:07: r0x00 <v>, r0x01 <v>, r0x04 <v>,
  r0x05 <v>, r0x09 <0x0200>, r0x0a <v>, r0x14 <0x282c>
SmartSpeed stays enabled on both ends (0x082c / 0x282c) with the link
at 1000BASE-T — the root-cause fix, not the workaround (the SmartSpeed
patch in the PR disables it instead).

Timing (dmesg timestamps, monotonic from kernel start):
- at803x / IPQ5018 GE PHY probe: ~<t0> s
- eth0 carrier / CPU link up:    ~<t1> s
  (previously: only at MAC attach ~+39 s — and it never completed,
  carrier 0 forever)
- netifd opens wan / udhcpc:     ~<t2> s
- DHCP lease:                    ~<t3> s
dmesg excerpts:
<relevant lines pasted>

Throughput and stability:
- WAN transfer: <down>/<up> Mbps (<method>) vs <baseline> on the
  previous snapshot — no regression.
- packet loss 0 %, eth0 RX/TX errors 0 (`ip -s link`, `ethtool -S`).
- soak: <h> h uptime under normal traffic; carrier stable;
  dmesg ecc errors: 0.

<FAIL block — only on failure: what happened on which boot, the same
register table read in the broken state, what the live MDIO experiment
(2026-11-29 comment) did on this image, plus full dmesg/logread in the
linked log>

Happy to re-test with your updated PR branch, or the #26511 ordering
route, if that would help.

Tested-by: <name> <email> (Xiaomi Redmi AX5400 / RA74,
qualcommax/ipq5018, kernel 6.18.64)
```

### 6. Aftermath

- **Pass** → fold the confirmation into `docs/wan-phy-bug.md`; the
  workaround-removal criterion there shifts from "PR #25225 merged" to
  "this at803x backport lands in OpenWrt main"; archive the flashed
  image as a release per `docs/release-policy.md`; delete this doc.
  A pass also settles the ordering question for RA74: the backport
  alone, with no conduit-ordering change (#26511), fixes the board —
  confirming Yongzhaooo's "PHY initialization, not ordering" reading.
- **Fail** (any broken boot) → BEFORE restoring anything, from the
  broken state on the test image:
  1. capture full `dmesg`, `logread` and eth0 counters to the log file;
  2. re-run the live MDIO experiment from `wan-phy-bug.md` (clear
     SmartSpeed + restore adv + restart autoneg on PHY4) — if it still
     brings the link up, the mechanism holds on current main and the
     backport alone is insufficient;
  3. optional phase 2 (owner's call, costs a second build+flash):
     main + #26511 only, or main + #26511 + backport, to split
     initialization vs ordering — only worth it if the upstream thread
     still needs that answer after seeing the failure data.
  Then restore the v4 workaround (`docs/post-flash-restore.md` step 2)
  and still report the failure data to the PR — a clean
  main+backport-only failure would falsify the root-cause theory and is
  exactly the signal Yongzhaooo lacks.
- Either way, commit `logs/wan-phy-at803x-backport-test-<date>.txt` and
  `logs/pr25225-suggested-reply-<date>.md` to the repo (raw evidence
  lives in `logs/`, in git) — they back the posted reply.

## Guardrails

- Never flash an unverified image (AGENTS.md; §2 structural checks).
- The agent runs autonomously BETWEEN the three owner checkpoints; at a
  checkpoint it asks and waits. It never writes PR comments, never
  handles passwords/keys, never registers the SSH key itself.
- If anything in §0/§2/§3 fails its verification: STOP, no flash, no
  improvised repair — report to the owner and wait.
