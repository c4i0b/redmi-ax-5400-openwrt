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
| WAN | not yet connected (LED indicator will go dark when it is) |
| LuCI | http://192.168.0.1, user root — password: see owner's password manager |
| SSH | root@192.168.0.1:22 (dropbear) |

Pending/TODO:

- [ ] Set up SQM on WAN once internet is connected (limits ~85-90% of real speed)
- [ ] Activate AdBlock (needs WAN to download lists)
- [ ] Tailscale login (needs WAN + account)
- [ ] Copy `backups/` off this machine (external drive/cloud)
