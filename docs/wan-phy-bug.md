# WAN port PHY CPU-link bug (qca8k / ipq50xx)

Second known hardware-driver bug this device carries on top of the ESMT ECC
issue (`esmt-ecc-bug.md`). Diagnosed and worked around 2026-11-29.

## Symptom

No internet even though the upstream router is fine: yellow power LED on
(netcheck-led doing its job), `wan` port reports link up at 1Gbps, but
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

### Current implementation (v3, 2026-11-29 — time-to-internet ~30 s)

Two layers, both installed on the router:

1. **Primary: `/etc/hotplug.d/iface/09-wan-fix`**
   (`scripts/wan/09-wan-fix.hotplug`) — fires on the FIRST interface
   ifup event (~+23 s: procd finishes device coldplug and starts
   networking; nothing network-related can run earlier), polls until
   netifd has opened wan (`/var/run/udhcpc-wan.pid` exists = eth0
   opened = rebind precondition), then unbind/sleep 1/bind and
   `ifup wan` immediately. Leaves `/tmp/wanfix.hotplug-done` (EXIT trap)
   and logs with uptime for measurement.
2. **Fallback: `/etc/rc.local`** (`scripts/wan/qca8k-wan-fix.rclocal`)
   — waits up to 45 s for the hotplug done-marker or eth0 carrier; only
   rebinds itself if the hotplug path never completed.

Measured timeline (uptime values logged by the scripts — wall-clock
logread timestamps are NOT comparable across boots because the router
has no RTC and ntpd jumps the clock ~+35 s in):

| Event | v1 (rc.local only) | v3 (hotplug+fallback) |
|---|---|---|
| netifd opens wan (udhcpc) | +27 s | +26 s |
| rebind | +67 s | +26 s |
| DHCP lease / internet | **~+73 s** | **~+30 s** |

Boot-order facts established while testing (all measured, twice):

- Userspace networking cannot start before ~+23 s (procd coldplug) —
  this is the hard floor; a hotplug.d/net early-rebind attempt at
  kernel-time is impossible (hotplugd itself starts with userspace).
- The running udhcpc NEVER recovers alone after the rebind (tested
  7 s and 3 s recovery windows, both required `ifup wan`): during the
  unbind, netifd tears the interface down and kills it. `ifup`
  immediately after bind is correct.
- The old 30 s carrier-wait was pure waste: carrier never comes
  without the rebind, and the udhcpc pid is the actual precondition.
- An `/etc/init.d` + rc.d S99 symlink still does NOT execute on this
  snapshot's init; hotplug.d and rc.local (via S95done) are the
  reliable hooks.

### Older notes (v1)

`ip link set eth0 down/up` does NOT fix it (only a full qca8k rebind
does). An init script with S99 symlink does not run (see above).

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
