# WAN port PHY CPU-link bug (qca8k / ipq50xx)

Second known hardware-driver bug this device carries on top of the ESMT ECC
issue (`esmt-ecc-bug.md`). Diagnosed 2026-11-29, **fixed on this device
2026-12-01** with a local backport. The upstream fix is accepted but not yet
in OpenWrt main, so firmware upgrades still need care (see the upgrade
criterion below).

## Symptom

No internet although the upstream router is fine: Internet LED yellow
(netcheck-led doing its job), `wan` port link up at 1Gbps, but DHCP gets no
answer and static-IP ARP also fails.

Topology: WAN jack → QCA8337 port1/PHY0 → port5/PHY4 → IPQ5018 GE PHY →
eth0. LAN jacks → QCA8337 ports 2–4 → port6/SGMII → eth1.

## Diagnosis signature (every unpatched boot)

- `qca8k 90000.mdio-1:11 wan: Link is Up - 1Gbps/Full` in dmesg: that is
  only the front PHY (RJ45) link to the upstream router.
- `/sys/class/net/eth0/carrier` = 0 and eth0 RX = 0 packets forever.
- QCA8337 PHY4 loses its 1000BASE-T advertisement (reg 0x09 `0x0600` →
  `0x0400`, BMSR `0x7949`) while the IPQ5018 GE side keeps its own
  (`0x0200`): autoneg never completes.

## Cause (confirmed)

The at803x driver wrote the IPQ5018 GE PHY analog settings only when the
MAC attached the PHY, about 39 s after probe. The first autoneg therefore
ran with reset defaults, 1000BASE-T did not come up, SmartSpeed downshifted
both PHYs, and only the IPQ5018 side restored its advertisement at attach.
With the settings applied at probe, the CPU link negotiates 1000BASE-T at
kernel +2.3 s and nothing ever downshifts.

Upstream fixes (both by the PR #25225 author):

- `20f3599d85b4` (DAC values): in main, shipped since 6.18.56
- `17baf30a0e64` (analog settings at probe): net-next for v7.4, not yet in
  OpenWrt main

## Current state (2026-12-01)

The device runs a self-built image: OpenWrt main + the backport of
`17baf30a0e64` (quilt-refreshed, applies clean) + a one-line
`# CONFIG_QCOM_CPR4 is not set` fix in `ipq50xx/config-default` (current
main's ipq50xx config fragment is incomplete and non-interactive builds
stop with a kconfig prompt). The v4 userspace workaround is removed from
the router. Build tree: `~/Projects/openwrt` = main + exactly two local
commits (the backport and the config line), never pushed; verify with
`git log --oneline -3`. Exact running revision: `ubus call system board`
(renders as `r0-<main-hash>`); the stack's hashes are recorded in the test
log.

Validated: 5/5 clean boots (sysupgrade, warm reboot, 3x 20 s cold power
cycles), working register values with SmartSpeed still enabled on both
ends, CPU-link autoneg at probe time, 0 ECC errors. Evidence:
`logs/wan-phy-at803x-backport-test-2026-12-01.txt`. Posted as a Tested-by
on PR #25225:
<https://github.com/openwrt/openwrt/pull/25225#issuecomment-7330691847>.

`scripts/wan/09-wan-fix.hotplug` and `scripts/wan/qca8k-wan-fix.rclocal`
stay in the repo only as contingency until `17baf30a0e64` reaches OpenWrt
main. `/root/wan-rebind.sh` remains on the router as a manual rescue helper.

## Firmware upgrade criterion

While `17baf30a0e64` is not in official main, every upgrade must carry the
backport again (rebuild from the tree, or an image that includes it) or the
bug returns. After any flash, check first without installing anything:
`cat /sys/class/net/eth0/carrier` (expect 1) and `grep eth0 /proc/net/dev`
(RX > 0). When the flashed kernel already has the fix (probe-time CPU-link
in dmesg, or the patch present in the target tree), delete the
`scripts/wan/` contingency files in the same change.

## Durable device facts

- busybox `sleep` rejects fractional args (`sleep 0.2` fails and sleeps 0).
- Userspace cannot start before ~+23 s (procd coldplug): the hard floor for
  any boot-time fix from userspace.
- An `/etc/init.d` script with an rc.d S99 symlink does not execute on this
  init; hotplug.d and rc.local (via S95done) are the reliable hooks.
- `sysupgrade -F` (keep settings) preserves the selected /etc files
  (rc.local, dropbear, uci) but NOT /etc/hotplug.d files and NOT installed
  packages: those always need reinstalling (`post-flash-restore.md` step 6).
- MDIO debug access: `mdio-tools`. On a self-built kernel the apk install
  fails on a missing `kmod-libphy` placeholder (PHYLIB is built-in). The
  working path: build `mdio-tools` in the OpenWrt tree, copy `/usr/bin/mdio`
  and `mdio-netlink.ko` to the router, then
  `insmod /lib/modules/6.18.64/mdio-netlink.ko`. Survives reboots, not
  sysupgrade.

MDIO topology: `90000.mdio-1:11` qca8k switch, `90000.mdio-1:00..04`
QCA8337 internal PHYs (`:04` = CPU-link side), `88000.mdio-1:07` IPQ5018
GE PHY.

## History

- 2026-11-29: register-level confirmation, live MDIO fix, v4 workaround
  (PR comment 7256911557, log
  `logs/wan-phy-live-validation-2026-11-29.txt`)
- 2026-12-01: build + flash validation, Tested-by, workaround removed
  (PR comment 7330691847, log
  `logs/wan-phy-at803x-backport-test-2026-12-01.txt`)
