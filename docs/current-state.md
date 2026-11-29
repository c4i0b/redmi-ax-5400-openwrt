# Current device state (last verified 2026-11-29)

Source of truth for device values. Restore procedure after any flash:
`docs/post-flash-restore.md`.

| Item | Value |
|---|---|
| Firmware | OpenWrt SNAPSHOT r38612-8cad97a221, kernel 6.18.64, qualcommax/ipq50xx |
| Image | ECC-patched sysupgrade (ECC=4) — see esmt-ecc-bug.md |
| LAN | 192.168.0.1/24, DHCP on, dnsmasq |
| Wi-Fi 2.4G | SSID `ctOS 2.4G`, channel auto, HE20, WPA2/WPA3 (sae-mixed) |
| Wi-Fi 5G | SSID `ctOS`, channel auto (picked 64), HE160, WPA2/WPA3 |
| regdom | US (max power) |
| Upstream DNS | 9.9.9.9 (primary) → 185.228.168.16 (fallback), strictorder |
| Installed plugins | sqm, adblock, nlbwmon, statistics, luci-theme-material (tailscale REMOVED 2026-11-29, owner's choice — frees ~27 MB; it ran unlogged) |
| Custom service | netcheck-led: yellow power LED steady ON when no internet, 15 s loop (procd, respawn) |
| WAN | connected: DHCP from ISP router 192.168.10.1 (lease 192.168.10.x) |
| WAN bug workaround | qca8k rebind, 2 layers: hotplug `/etc/hotplug.d/iface/09-wan-fix` (primary) + `/etc/rc.local` (fallback) — see wan-phy-bug.md; internet ~30 s after power-on (was ~73 s with v1). Check if still needed on every upgrade |
| Flow offloading | ENABLED 2026-11-29 (`firewall.@defaults[0].flow_offloading=1`, A/B-tested): software NAT capped single-stream at ~410-480 Mbps; with offload, ~640-720 Mbps sustained (peak 790, CacheFly), CPU ~0% under load, ping 3.9 ms / 0% loss. Incompatible with SQM — decide SQM-vs-offload when/if setting SQM (see TODO). Lost on `sysupgrade -n`: re-apply via `post-flash-restore.md` step 3 |
| LuCI | http://192.168.0.1, user root — password: see owner's password manager |
| SSH | root@192.168.0.1:22 (dropbear). Key auth from the host PC (id_ed25519 in /etc/dropbear/authorized_keys, 2026-11-29) — use it. Password only via owner (password manager), never written anywhere |

Pending/TODO:

- [ ] Set up SQM on WAN (limits ~85-90% of real speed — measured
      ~640-720 Mbps with offload; SQM requires DISABLING flow offloading
      and will cap throughput lower — decide latency vs raw speed first)
- [x] Activate AdBlock — done 2026-11-29: feeds adguard + adguard_tracking
      + certpl (~379k domains). `adb_trigger='wan'` — MANDATORY on this
      router (re-applied after manual removal; empty or 'lan' both start
      adblock before the WAN exists → empty blocklist at every cold
      boot, proven in boot log). Cost: dnsmasq ~30 MB RSS (the 8.6 MB
      aggregated adb_list.overall). If memory gets tight, dropping
      adguard_tracking is the big lever (~20 MB).
      Blocking covers ALL clients using the router DNS (wired + both
      SSIDs). Kept vanilla: no firewall DNS-redirect — devices with
      hardcoded DNS (e.g. 8.8.8.8) simply bypass the blocking, by
      owner's choice
- [x] Copy `backups/` off this machine (done: private GitHub Release
      `stock-backup-2026-11-28` — dump bundle + patched images, hashes in
      release notes; repo MUST stay private, bdata/0ART are inside)
