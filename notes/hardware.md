# Hardware notes — Xiaomi Redmi AX5400 (RA74), this unit

## Identity

- SoC: Qualcomm IPQ5018 (2x Cortex-A53 @ 1.0 GHz, arm64), 512 MB DDR3
- MAC: c8:7f:54:c7:35:35 (stock), board_name `xiaomi,redmi-ax5400`
- NAND: **ESMT F50D1G41LB, Manufacturer ID 0xc8, OOB 64** (see esmt-ecc-bug.md)
- Stock firmware: 1.0.63 (kernel 4.4.60) — exploit-friendly

## LEDs (all GPIO, binary on/off — max_brightness=1, no dimming, no RGB)

```
/sys/class/leds/blue:power     -> netcheck-led OFF target (forced dark)
/sys/class/leds/yellow:power   -> netcheck-led indicator: ON steady = no internet
/sys/class/leds/blue:wan       -> stock: netdev link_1000 (now disabled)
/sys/class/leds/yellow:wan     -> stock: netdev link_10/100 (now disabled)
```

Available triggers include `timer`, `heartbeat`, `netdev`, and per-radio
wifi activity (`phy0rx/tx`, `phy1rx/tx`).

## Radios

- radio0 = 2.4 GHz (HE20), radio1 = 5 GHz (QCN9024, HE160 capable)
- regdom set to `US` (most permissive; technically non-compliant locally —
  deliberate choice by owner). Measured: 27 dBm @2.4G, 24 dBm @5G.
- No NSS wifi offload on ipq50xx in OpenWrt: wifi throughput is much lower
  than stock firmware (issue #23798). Known limitation, not fixable by config.

## Resource usage (idle, all plugins loaded)

~202 MB RAM used / 180 MB free of 461 MB; CPU 95% idle. `tailscaled` is the
heaviest single process (~36 MB). SQM `cake` above ~300-400 Mbps shaping
becomes CPU-bound on this dual-core.

## Partitions (OpenWrt runtime view)

mtd18 `ubi_kernel` (0x00A80000, 36 MB) · mtd19 `rootfs` (0x02E80000, 81 MB)
· mtd13 `art` (read-only, calibration — never touch)
