# WAN port PHY CPU-link bug (qca8k / ipq50xx)

Second known hardware-driver bug this device carries on top of the ESMT ECC
issue (`esmt-ecc-bug.md`). Diagnosed and worked around 2026-11-29.

## Symptom

No internet even though the upstream router is fine: yellow Internet LED
on (netcheck-led doing its job), `wan` port reports link up at 1Gbps, but
DHCP gets no answer and static-IP ARP also fails.

## Diagnosis signature (reproducible at every boot)

- `qca8k 90000.mdio-1:11 wan: Link is Up - 1Gbps/Full` in dmesg — this is
  only the front PHY (RJ45) link to the upstream router.
- `/sys/class/net/eth0/carrier` = 0; `ip -s link show eth0` shows
  TX ok, **RX = 0 packets forever**. Everything sent is dropped at eth0.
- `ubus call network.interface.wan status`: `up: false`, `pending: true`
  (udhcpc broadcasting discover, never answered).

## Cause

The RA74 WAN jack reaches the SoC through a dedicated PHY-to-PHY CPU link:

```
WAN jack → QCA8337 port1 (PHY0) → port5/PHY4 → IPQ5018 GE PHY → eth0
LAN jacks → QCA8337 ports 2–4    → port6/SGMII               → eth1
```

At boot qca8k initializes before eth0 is opened; PHY4 (or the IPQ5018 GE
PHY) drops its 1000BASE-T advertisement and the internal link never comes
up. Frames from the WAN jack never reach eth0. Upstream tracking:

- openwrt/openwrt#24696 (this exact device, closed without a mainline fix)
- openwrt/openwrt#26157 (same failure, CR8806/M79, root-cause analysis)
- openwrt/openwrt#25225 — the pending fix ("qca8k: restore QCA8337
  PHY-to-PHY CPU links", disables SmartSpeed on PHY CPU links)

## Workaround (installed and verified)

Rebinding qca8k after the network is up resets the PHYs and the link
negotiates within seconds:

```sh
echo 90000.mdio-1:11 > /sys/bus/mdio_bus/drivers/qca8k/unbind
sleep 1
echo 90000.mdio-1:11 > /sys/bus/mdio_bus/drivers/qca8k/bind
ifup wan
```

### Current implementation (v4, 2026-11-29 — time-to-internet ~35 s)

Two layers, both installed on the router:

1. **Primary: `/etc/hotplug.d/iface/09-wan-fix`**
   (`scripts/wan/09-wan-fix.hotplug`) — fires on the FIRST interface
   ifup event (~+23 s), waits until netifd has opened wan
   (`/var/run/udhcpc-wan.pid` exists = eth0 opened), then attempts the
   **MDIO fix validated for PR #25225** (clear SmartSpeed + restore
   1000BASE-T adv on PHY4 + restart autoneg on both ends) with a 5 s
   stability window, and falls back to the qca8k unbind/bind rebind if
   the link does not come up. Leaves `/tmp/wanfix.hotplug-done` (EXIT
   trap) and a carrier trace in `/tmp/wanfix-trace.log`.
2. **Fallback: `/etc/rc.local`** (`scripts/wan/qca8k-wan-fix.rclocal`)
   — waits up to 45 s for the hotplug done-marker or eth0 carrier; only
   rebinds itself if the hotplug path never completed.

Measured timeline (uptime values logged by the scripts — wall-clock
logread timestamps are NOT comparable across boots because the router
has no RTC and ntpd jumps the clock ~+35 s in):

| Event | v1 (rc.local only) | v3 (hotplug+fallback) | v4 (mdio-first+rebind) |
|---|---|---|---|
| netifd opens wan (udhcpc) | +27 s | +26 s | +28 s |
| fix attempt | +67 s | +26 s (rebind) | +28 s (mdio) |
| DHCP lease / internet | **~+73 s** | **~+30 s** | **~+33-35 s** (rebind path; ~+32 s if mdio wins) |

Boot-order facts established while testing (all measured):

- Userspace networking cannot start before ~+23 s (procd coldplug) —
  this is the hard floor; a hotplug.d/net early-rebind attempt at
  kernel-time is impossible (hotplugd itself starts with userspace).
- The running udhcpc NEVER recovers alone after the rebind (tested
  7 s and 3 s recovery windows, both required `ifup wan`): during the
  unbind, netifd tears the interface down and kills it. `ifup`
  immediately after bind is correct. (Exception: after the MDIO fix
  without rebind the running udhcpc DOES recover alone, because the
  interface is never torn down.)
- **busybox `sleep` on this build rejects fractional args** (`sleep 0.2`
  → "invalid number", rc=1, sleeps 0). The v3 loops used `sleep 0.2/0.5`
  and were busy-spins that capped at their iteration counters (~3 s at
  boot CPU), which coincidentally matched the netifd +26 s timing. v4
  uses integer `sleep 1` only. Always verify `sleep 0.2` works before
  relying on fractional sleeps in router scripts.
- The **MDIO fix is racy at boot** (~1 success in 4 boots, observed):
  at +28 s the PHYs are still mid SmartSpeed downshift cycle and the
  restored advertisement gets dropped again (the SmartSpeed-enable bit
  in PHY4 reg 0x14 was observed self-clearing and re-latching during
  failed autoneg cycles). From the settled broken state (≥+81 s) the
  same writes always work. This is evidence the fix must live in the
  driver, applied before the initial PHY reset — exactly what PR #25225
  does (evidence posted:
  https://github.com/openwrt/openwrt/pull/25225#issuecomment-7256911557).
- An `/etc/init.d` + rc.d S99 symlink still does NOT execute on this
  snapshot's init; hotplug.d and rc.local (via S95done) are the
  reliable hooks.

### Older notes (v1)

`ip link set eth0 down/up` does NOT fix it (only a full qca8k rebind
does). An init script with S99 symlink does not run (see above).

## Root-cause validation (2026-11-29, live MDIO test — no flash)

The PR #25225 hypothesis was validated on this hardware at register level,
without flashing anything (owner's no-brick-risk condition). Full log:
`logs/wan-phy-live-validation-2026-11-29.txt`.

Method: booted with both workaround layers disabled (bug state confirmed:
carrier 0, RX 0), then read the QCA8337 PHY4 registers (the CPU-link port-5
side — the exact PHY the PR targets) via `mdio-tools`:

- **Smoking gun:** PHY4 reg 0x09 (1000BASE-T advertisement) drops
  `0x0600 → 0x0400` — bit 9 (1000FDX) cleared by the time userspace is up;
  autoneg never completes, BMSR link bit clear. The IPQ5018 GE PHY (other
  end) keeps its advertisement intact. Matches the patch message ("QCA8337
  SmartSpeed clears Gigabit advertisement during boot") exactly.
- **Live fix, no rebind:** clearing SmartSpeed bits (reg 0x14), restoring
  reg 0x09 and restarting autoneg (reg 0x00 bit 9) brought the link up in
  ~4 s; the still-running udhcpc got its lease ~20 s later — no `ifup`,
  no driver unbind, no interface teardown.

The evidence above was posted on PR #25225 on 2026-11-29:
https://github.com/openwrt/openwrt/pull/25225#issuecomment-7256911557.
It is NOT a formal `Tested-by`: the patch's dev-flags plumbing was not
exercised. A Tested-by requires a build with the two PR patches + the
standard ECC-patched flash flow. Pending actions: when the PR merges,
remove the workaround (section below); if a build+flash test happens,
post the real Tested-by.

MDIO topology reference (for future diagnostics):

```
90000.mdio-1:11    QCA8337 switch (qca8k driver)
90000.mdio-1:00..04 QCA8337 internal PHYs (0x004dd036); :04 = CPU-link side
88000.mdio-1:07    IPQ5018 internal GE PHY (0x004dd0c0) — other end of CPU link
```

`mdio-tools` (1.3.2-r1) is installed on the router for this purpose;
`/root/wan-rebind.sh` is a permanent rescue helper (manual rebind).

## Workaround removal — check on every firmware upgrade

Before re-installing the workaround after an upgrade (and to decide
whether to stop carrying it), test whether upstream fixed it:

1. After flashing + first boot, WITHOUT the fix: check
   `cat /sys/class/net/eth0/carrier` (expect 1) and
   `grep -E "^ *eth0:" /proc/net/dev` (RX packets > 0).
2. `logread | grep qca8k-wan-fix` — if the fix script ran, it means the
   bug is still there.
3. Check upstream state: openwrt/openwrt#25225 merged into the kernel /
   the release notes of the flashed revision.

If fixed: delete the block from `/etc/rc.local` on the router and remove
`scripts/wan/qca8k-wan-fix.rclocal` from this repo. Until then, rc.local
survives `sysupgrade` only if settings are kept (`sysupgrade -F` without
`-n`); with `-n` (our standard), it must be re-copied after every flash —
add it to the restore runbook: `docs/post-flash-restore.md` (step 2).
