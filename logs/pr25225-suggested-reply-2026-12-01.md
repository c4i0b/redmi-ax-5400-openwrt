# Suggested reply to PR #25225 (direct version, to post)

Tested as requested: current main at build time `eb9e4148d4e9` (2026-12-01, kernel 6.18.64, self-built) plus only the backport of `17baf30a0e64` in `target/linux/qualcommax/patches-6.18/`, quilt-refreshed against the 6.18.64 stack so it applies clean with no offsets. No SmartSpeed patch, no 709. `20f3599d85b4` is already in 6.18.64. The only other change is a one-line, no-op config fragment fix that current main needs to build ipq50xx at all (note 1).

Boot matrix. eth0 is the WAN interface, reached through the QCA8337 PHY4 (port 5) to IPQ5018 GE PHY CPU link, with no cable between the PHYs:

| boot | type | eth0 carrier | eth0 RX packets | WAN DHCP lease | eth0 link | ECC errors |
|---|---|---|---|---|---|---|
| 1 | sysupgrade | 1 | 224571 | +29 s | 1000/Full | 0 |
| 2 | warm reboot | 1 | 6242 | +30 s | 1000/Full | 0 |
| 3 | cold, 20 s powered off | 1 | 7280 | +31 s | 1000/Full | 0 |
| 4 | cold, 20 s powered off | 1 | 7204 | +30 s | 1000/Full | 0 |
| 5 | cold, 20 s powered off | 1 | 5291 | +30 s | 1000/Full | 0 |

RX counts at collection time, about 90 s into each boot (boot 1 at 8 min). No boot showed the #24696 signature of carrier 0 with RX stuck at 0.

Registers after boot, read with mdio-tools, byte-identical on all five boots:

| register | PHY4 `90000.mdio-1:04` | GE `88000.mdio-1:07` |
|---|---|---|
| r0x01 (BMSR) | `0x796d` | `0x796d` |
| r0x04 (autoneg advertisement) | `0x1de1` | `0x1de1` |
| r0x05 (link partner advertisement) | `0xdde1` | `0xdde1` |
| r0x09 (1000BASE-T advertisement) | `0x0600` | `0x0200` |
| r0x0a (link partner 1000 status) | `0x7800` | `0x3800` |
| r0x14 (SmartSpeed) | `0x082c` | `0x282c` |

SmartSpeed remains enabled on both ends with the link at 1000BASE-T. The SmartSpeed patch in this PR clears those bits, so this is the root-cause fix working, not a workaround effect.

Timing, from dmesg timestamps (monotonic, measured from kernel start):

| event | with the backport | unpatched boot, #24696 state |
|---|---|---|
| CPU-link 1000BASE-T autoneg | up at +2.3 s, flow control at +4.4 s | never completes |
| MAC attach, netifd opens wan | +23.4 s | +26 to +28 s, measured on this board |
| eth0 link up | +25.6 s | never, carrier stays 0 |
| WAN DHCP lease | +29 to +31 s | no lease |

The CPU link completes autoneg about 21 s before the MAC attaches, the behavior this fix is meant to produce. In the unpatched settled state PHY4 r0x09 read `0x0400` (1000FD advertisement cleared by the downshift) while the GE side kept `0x0200`.

No userspace fix ran on any boot. The hotplug rebind script did not survive the flash, and the rc.local fallback that came back on boot 1 provably did nothing: it exits once eth0 carrier is 1, which happened at +25.6 s, and the log shows no rebind and no MDIO writes. It was removed after boot 1, so boots 2 to 5 ran with the kernel fix alone.

A few observations from the test run:

- The +2.3 s and +4.4 s events are the CPU link reporting before any userspace runs: the first autoneg succeeds and SmartSpeed never engages, which matches your causal chain end to end.
- There is a short renegotiation burst at MAC attach (qca8k drops at +24.2 s, back at 1Gbps by +25.6 s). Harmless, but visible in dmesg if anyone chases link flaps.
- Main already carries the PHY-to-PHY CPU link support, so the RA74 WAN case is fully resolved by the at803x backports alone: neither the SmartSpeed patch nor the shared-port PHY flags are needed for it.
- Since the CPU link now completes at probe time, the conduit-ordering question from #26511/#26157 does not arise for the fixed case on this board.

Two notes:

1. Current main fails non-interactive ipq50xx builds. The CPR4 rework updated the ipq60xx and ipq807x config fragments but not ipq50xx's, so kernel syncconfig stops with a prompt on `QCOM_CPR4`. A one-line `# CONFIG_QCOM_CPR4 is not set` (the kconfig default) in `ipq50xx/config-default` fixes it. No functional change, but you will hit this when you build ipq50xx.
2. This unit has an ESMT NAND, so the image carries a DTB-only `nand-ecc-strength 8->4` binary patch (openwrt#26663). It touches no driver under test.

Happy to re-test with your updated PR branch, or with the #26511 ordering route, if that would help.

Tested-by: c4i0b <email> (Xiaomi Redmi AX5400 / RA74, qualcommax/ipq5018, kernel 6.18.64)

---

# FULL DETAIL VERSION (backing record, not for posting)

Tested as requested: current main plus only the backport of 17baf30a0e64, no
SmartSpeed patch, no 709 — the exact combination you could not vouch for.

Build and environment:

- Device: Xiaomi Redmi AX5400 (RA74), qualcommax/ipq5018. eth0 = WAN via the
  QCA8337 PHY4 (port 5) to IPQ5018 GE PHY CPU link (no cable between them);
  eth1 = LAN via QCA8337 port 6 SGMII.
- OpenWrt current main `eb9e4148d4e9` (2026-12-01), kernel 6.18.64,
  self-built (aarch64_cortex-a53/musl).
- On top of main: the backport of `17baf30a0e64` as
  `target/linux/qualcommax/patches-6.18/0092-v7.4-net-phy-qcom-at803x-Apply-IPQ5018-analog-settings-at-probe.patch`,
  produced by quilt-import of the upstream mbox + quilt refresh against the
  6.18.64 OpenWrt stack (removes the +14-line offset vs the 0089 at803x
  clock backport; applies clean in series order, no fuzz). No SmartSpeed
  patch, no 709. `20f3599d85b4` is already in 6.18.64.
- Unrelated one-liner you will probably hit too: current main adds the CPR4
  pmdomain patches and updates the ipq60xx/ipq807x config fragments, but the
  ipq50xx fragment has no `QCOM_CPR4` line, so kernel syncconfig prompts and
  any non-interactive full build of ipq50xx fails. I added
  `# CONFIG_QCOM_CPR4 is not set` (the kconfig default) to
  `ipq50xx/config-default` to build. No functional change.
- Local board note: this unit has an ESMT NAND, so the image carries a
  DTB-only `nand-ecc-strength 8->4` binary patch (openwrt/openwrt#26663).
  It touches no driver under test.

Results: 5/5 clean boots (1 sysupgrade boot, 1 warm reboot, 3 cold power
cycles — 20 s off, owner-performed). Every boot: eth0 carrier 1 with RX
traffic, WAN DHCP lease, 1000/Full on eth0, 0 ECC errors.

Registers after boot (mdio-tools; identical across all boots):

| register | value |
|---|---|
| PHY4 `90000.mdio-1:04` r0x01 (BMSR) | `0x796d` |
| PHY4 r0x09 (1000BASE-T adv) | `0x0600` |
| PHY4 r0x0a (LP 1000 status) | `0x7800` |
| PHY4 r0x14 (SmartSpeed) | `0x082c` |
| GE `88000.mdio-1:07` r0x01 (BMSR) | `0x796d` |
| GE r0x09 (1000BASE-T adv) | `0x0200` |
| GE r0x0a (LP 1000 status) | `0x3800` |
| GE r0x14 (SmartSpeed) | `0x282c` |

SmartSpeed stays enabled on both ends with the link at 1000BASE-T — the
root-cause fix, not the workaround (the SmartSpeed patch in this PR disables
it instead).

Timing (dmesg, monotonic from kernel start) — this is the part that directly
confirms your mechanism:

- qca8k CPU-link side reports `Link is Up - 1Gbps/Full` at **kernel +2.3 s**
  and again (flow control negotiated) at **+4.4 s** — the PHYs complete
  1000BASE-T autoneg at probe time, before any MAC attach;
- netifd opens wan / eth0 MAC attaches at **+23.4 s**;
- eth0 `Link is Up - 1Gbps/Full` at **+25.6 s**;
- DHCP lease at ~**+30 s**.

Previously, on every unpatched boot of this board, the same sequence ended in
the #24696 state: front PHY link up, eth0 carrier 0, RX 0 forever, no DHCP,
and the settled broken state read PHY4 r0x09 as `0x0400` with the GE side
still advertising `0x0200`.

```
[    2.375590] qca8k 90000.mdio-1:11: Link is Up - 1Gbps/Full - flow control off
[    4.477604] qca8k 90000.mdio-1:11: Link is Up - 1Gbps/Full - flow control rx/tx
[   23.469022] ipq5018-gmac-dwmac 39c00000.ethernet eth0: PHY [88000.mdio-1:07] driver [Qualcomm Atheros IPQ5018 internal PHY] (irq=POLL)
[   25.598177] ipq5018-gmac-dwmac 39c00000.ethernet eth0: Link is Up - 1Gbps/Full - flow control rx/tx
[   26.639768] qca8k 90000.mdio-1:11 wan: Link is Up - 1Gbps/Full - flow control off
```

[PENDING: WAN throughput from a LAN client, <down>/<up> Mbps, vs. baseline —
no regression]

[PENDING: soak — <h> h uptime as the daily driver after the matrix, carrier
stable, 0 ECC errors]

Happy to re-test with your updated PR branch, or with the #26511 ordering
route, if that would help.

Tested-by: c4i0b <email> (Xiaomi Redmi AX5400 / RA74, qualcommax/ipq5018,
kernel 6.18.64)
