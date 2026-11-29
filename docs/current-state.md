# Current device state (last verified 2026-11-28)

| Item | Value |
|---|---|
| Firmware | OpenWrt SNAPSHOT r38612-8cad97a221, kernel 6.18.64, qualcommax/ipq50xx |
| Image | ECC-patched sysupgrade (ECC=4) — see esmt-ecc-bug.md |
| LAN | 192.168.0.1/24, DHCP on, dnsmasq |
| Wi-Fi 2.4G | SSID `ctOS 2.4G`, channel auto, HE20, WPA2/WPA3 (sae-mixed) |
| Wi-Fi 5G | SSID `ctOS`, channel auto (picked 64), HE160, WPA2/WPA3 |
| regdom | US (max power) |
| Upstream DNS | 9.9.9.9 (primary) → 185.228.168.16 (fallback), strictorder |
| Installed plugins | sqm, adblock, tailscale(-community), nlbwmon, statistics, luci-theme-material |
| Custom service | netcheck-led: yellow power LED steady ON when no internet, 15 s loop (procd, respawn) |
| WAN | connected: DHCP from ISP router 192.168.10.1 (lease 192.168.10.x) |
| WAN bug workaround | qca8k rebind in `/etc/rc.local` (see wan-phy-bug.md) — check if still needed on every upgrade |
| Flow offloading | ENABLED 2026-11-29 (`firewall.@defaults[0].flow_offloading=1`): software NAT capped single-stream at ~410 Mbps; with offload, 665-790 Mbps (CacheFly 790), CPU ~0% during transfers. NOTE: incompatible with SQM — decide SQM-vs-offload when/if setting SQM (see TODO) |
| LuCI | http://192.168.0.1, user root — password: see owner's password manager |
| SSH | root@192.168.0.1:22 (dropbear) |

Pending/TODO:

- [ ] Set up SQM on WAN (limits ~85-90% of real speed — measured 790 Mbps
      with offload; SQM requires DISABLING flow offloading and will cap
      throughput lower — decide latency vs raw speed first)
- [ ] Activate AdBlock (WAN now available to download lists)
- [ ] Tailscale login (needs account)
- [x] Copy `backups/` off this machine (done: private GitHub Release
      `stock-backup-2026-11-28` — dump bundle + patched images, hashes in
      release notes; repo MUST stay private, bdata/0ART are inside)
