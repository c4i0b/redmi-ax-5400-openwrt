# Post-flash restore runbook

The single ordered checklist for everything a flash wipes. Applies to BOTH
paths: firmware upgrade (`firmware-upgrade.md`) and fresh install/reinstall
(`flash-procedure.md` step 6). Walk it top to bottom; order matters (WAN
first, so packages can download).

Two flash modes, two wipe profiles:

- `sysupgrade -n` (reset) or fresh install: everything below applies.
- `sysupgrade -F` keep-settings (the standard since 2026-12-01, owner
  preference: user config survives): the /etc selections survive (root
  password, SSH key, uci configs, rc.local, cron, adblock/watchcat
  settings, LuCI theme), so steps 1 and 5 and the uci parts of 7/8/9 are
  usually just verifications. Still wiped: /usr files (netcheck-led),
  custom /etc/init.d entries, /etc/hotplug.d files, installed packages
  and the apk world pins (gotcha in step 6).

All restore values are inlined in the steps below (single source). For
the current state, the router itself is the truth: `ubus call system
board` (firmware), `uci export` (config), `apk list --installed`
(packages). Bug-specific background and *should we still carry this
workaround* reasoning: `esmt-ecc-bug.md`, `wan-phy-bug.md`, and
`firmware-upgrade.md` §1/§6.

## What a `sysupgrade -n` (or fresh install) actually wipes

| Lost | Restored in step |
| --- | --- |
| Root password (only with `-n`; keep-settings preserves it) | 1 |
| SSH key registration (only with `-n`; keep-settings preserves it — OWNER re-registers it when lost; the agent never touches it) | 1 |
| All UCI config (only with `-n`; keep-settings preserves it) | 3, 5 |
| Custom services (`/usr/bin/netcheck-led`, `/etc/init.d/netcheck-led`) | 4 |
| Installed packages + stale apk world pins | 6 |
| Service config (LuCI theme, collectd, watchcat) + adblock (feeds, report, trigger) | 7, 8 |
| apk auto-update cron line (`/etc/crontabs/root`) | 9 |
| `/tmp` contents (always volatile) | — |
| ECC-patched image itself | — (pre-flash concern, §2 of firmware-upgrade.md — never a post-flash item) |

## 0. Boot sanity (firmware-upgrade.md §5)

```sh
ssh root@192.168.0.1     # or 192.168.1.1 if step 5 not done yet
dmesg | grep -ci "ecc error"     # 0
mount | head -1                   # /dev/root on /rom type squashfs
```

## 1. Root password + SSH key registration

Skip entirely on keep-settings (both survive). On `-n`/fresh install:

Right after the flash, key auth is broken (authorized_keys wiped) and
the root password is empty. Ask the owner to choose ONE of:

- **(a) they register the public key themselves** using the snippet
  below (owner's hands on the keyboard; no password ever exposed to
  the agent), or
- **(b) they provide the root password** for the agent to use
  transiently with `sshpass -p` (never written to any file, command or
  log) — the agent then proceeds with the restore steps using that
  password, but does NOT register the key: key registration is
  exclusively the owner's action.

Either way, the root password itself must be set first (owner's
password manager; the owner runs this or dictates the value
interactively):

```sh
ssh root@192.168.0.1 passwd    # value from the owner's password manager
```

Owner key-registration snippet (for the owner to run — not the agent):

```sh
scp -O ~/.ssh/id_ed25519.pub root@192.168.0.1:/tmp/
ssh root@192.168.0.1 'cat /tmp/id_ed25519.pub >> /etc/dropbear/authorized_keys \
  && chmod 600 /etc/dropbear/authorized_keys && rm /tmp/id_ed25519.pub'
ssh -o BatchMode=yes root@192.168.0.1 'echo KEY_AUTH_OK'   # must succeed
```

The agent verifies key auth before relying on it for later steps;
while it is unavailable, keep asking the owner for the password each
session (transient `sshpass -p`) — do not cache or store it.

## 2. WAN PHY check (bug is FIXED on the current firmware)

The flashed image carries the at803x probe-fix backport (`wan-phy-bug.md`
"Current state"), so expect the link up by itself:

```sh
cat /sys/class/net/eth0/carrier      # 1
grep -E "^ *eth0:" /proc/net/dev     # RX packets > 0
```

If carrier 0 / RX 0, the flashed image does not carry the backport: see
`wan-phy-bug.md` "Firmware upgrade criterion" before anything else. The
v4 workaround scripts in `scripts/wan/` are contingency only.

## 3. Flow offloading (performance; nothing breaks if forgotten, speed just drops)

```sh
uci set firewall.@defaults[0].flow_offloading=1
uci commit firewall && fw4 reload
```

A/B measured on this device (2026-11-29): software NAT ~410-480 Mbps
single-stream; with offload ~640-720 Mbps sustained (peak 790), CPU ~0%
under load, ping 3.9 ms / 0% loss. Spot-check: single-stream download
≥600 Mbps (e.g.
`curl -o /dev/null -w '%{speed_download}' http://cachefly.cachefly.net/100mb.test`).
~410-480 Mbps means it was forgotten. Incompatible with SQM: enabling
SQM means turning offloading off (see README TODOs).

## 4. netcheck-led (custom service, not in any feed)

```sh
scp -O scripts/netcheck-led.sh   root@192.168.0.1:/usr/bin/netcheck-led
scp -O scripts/netcheck-led.init root@192.168.0.1:/etc/init.d/netcheck-led
ssh root@192.168.0.1 'chmod +x /usr/bin/netcheck-led /etc/init.d/netcheck-led \
  && /etc/init.d/netcheck-led enable && /etc/init.d/netcheck-led start'
```

Verify: with internet up, `cat /sys/class/leds/yellow:wan/brightness` = 0
(allow one 15 s cycle).

## 5. Base network config

- LAN: 192.168.0.1/24 (OpenWrt default is 192.168.1.1 — change it, then
  re-config the PC interface; the docs assume 192.168.0.1)
- WiFi: SSIDs `ctOS` (5G, HE160, **fixed channel 149** — 160 MHz without
  DFS/CAC under country US; AP comes up in ~1 s instead of ~85 s) /
  `ctOS 2.4G` (HE20, auto),
  WPA2/WPA3 sae-mixed, regdom US (deliberate, max power)
- DNS: upstream 9.9.9.9 primary → 185.228.168.16 fallback, `strictorder`
  (dnsmasq). `noresolv` on dnsmasq + `peerdns=0` + fixed `dns` on wan/wan6,
  otherwise the ISP ONU's DHCP DNS (192.168.10.1, 114.114.114.114, 8.8.8.8)
  leaks in as a fallback and the router's own lookups bypass the pair:

  ```sh
  uci set dhcp.@dnsmasq[0].noresolv='1'      # dnsmasq: ONLY the server pair
  uci set network.wan.peerdns='0'
  uci add_list network.wan.dns='9.9.9.9'
  uci add_list network.wan.dns='185.228.168.16'   # router's own resolv.conf.auto
  uci set network.wan6.peerdns='0'
  uci add_list network.wan6.dns='2620:fe::fe'     # Quad9 IPv6
  uci commit dhcp network && /etc/init.d/dnsmasq restart && ifup wan wan6
  ```

  Verify: `/tmp/resolv.conf.d/resolv.conf.auto` lists only the fixed pair
  (+ `2620:fe::fe`), no 192.168.10.1/114.114.114.114.

## 6. Packages

On a self-built image, first make the feeds available (the auto-generated
distfeeds only has base + target):

```sh
printf "https://downloads.openwrt.org/snapshots/packages/aarch64_cortex-a53/%s/packages.adb\n" packages luci routing telephony >> /etc/apk/repositories.d/customfeeds.list
apk update
```

Keep-settings only: strip the stale version pins the old image left in
`/etc/apk/world` first, or apk aborts with `breaks world[...]`:

```sh
sed -i '/></d' /etc/apk/world
```

With WAN working, direct (only the deliberate choices are explicit;
everything else comes as a dependency):

```sh
ssh root@192.168.0.1 'apk add luci luci-theme-material luci-app-adblock \
  luci-app-statistics collectd-mod-ping collectd-mod-conntrack \
  collectd-mod-uptime luci-app-watchcat luci-app-filemanager tcpdump-mini'
```

Pulled automatically, do NOT list: `uhttpd` + `uhttpd-mod-ubus` (via luci),
`adblock` (via luci-app-adblock), `watchcat` (via luci-app-watchcat),
`collectd` and its default mods (via luci-app-statistics). Explicit
because nothing pulls them: the three collectd mods above (chosen
monitors), the theme, filemanager, and `tcpdump-mini` (required by the
adblock DNS Report, otherwise the tab shows nothing).

Not installable on the self-built kernel (verified 2026-12-01, do not
retry): `sqm-scripts`/`luci-app-sqm` (needs `kmod-sched-cake`) and
`nlbwmon`/`luci-app-nlbwmon` (needs `kmod-nf-conntrack-netlink`). Neither
kmod exists in the current feeds because the kernel config carries
neither symbol. SQM was disabled anyway (incompatible with flow
offloading) and `luci-lib-chartjs` was only nlbwmon's dependency.

No WAN? Fallback pattern: `apk-tunnel.md`.

## 7. System services (LuCI theme, collectd, watchcat)

On keep-settings the uci below is already in place: just (re)start the
services. Full config for the `-n` path:

```sh
ssh root@192.168.0.1 "uci set luci.main.mediaurlbase='/luci-static/material-dark' \
  && uci commit luci \
  && uci set luci_statistics.collectd_ping.enable='1' \
  && uci add_list luci_statistics.collectd_ping.Hosts='8.8.8.8' \
  && uci add_list luci_statistics.collectd_ping.Hosts='1.1.1.1' \
  && uci set luci_statistics.collectd_ping.TTL='60' \
  && uci set luci_statistics.collectd_conntrack.enable='1' \
  && uci set luci_statistics.collectd_uptime.enable='1' \
  && uci commit luci_statistics \
  && /etc/init.d/collectd restart"
```

luci-app-watchcat instance — everything is default except the failure
period: reboot after 2 h of continuous unreachability:

```sh
uci add watchcat watchcat
uci set watchcat.@watchcat[-1].period='2h'
uci commit watchcat && /etc/init.d/watchcat restart
```

## 8. adblock

### Startup trigger (required here)

```sh
uci set adblock.global.adb_trigger='wan'
uci commit adblock
```

Not empty and not 'lan': with no trigger adblock starts at boot+5 s —
before this router's WAN exists (~35-40 s, qca8k fix); with 'lan' it
triggers on br-lan ifup, also pre-internet. Both load an EMPTY
blocklist at every cold boot. 'wan' fires exactly at DHCP completion
(when internet actually exists) — and it is the package default.

### Feed set (optimized 2026-11-29, keep exactly this)

```sh
ssh root@192.168.0.1 "uci add_list adblock.global.adb_feed='adguard'; \
  uci add_list adblock.global.adb_feed='adguard_tracking'; \
  uci add_list adblock.global.adb_feed='certpl'; \
  uci add_list adblock.global.adb_feed='winspy'; \
  uci add_list adblock.global.adb_feed='hagezi'; \
  uci add_list adblock.global.adb_feed='doh_blocklist'; \
  uci add_list adblock.global.adb_hag_feed='wildcard/pro-onlydomains.txt'; \
  uci set adblock.global.adb_report='1'; \
  uci commit adblock && /etc/init.d/adblock restart"
```

GOTCHA: `adb_hag_feed` takes the **file suffix** from
`/etc/adblock/adblock.categories` (3rd field, e.g.
`wildcard/pro-onlydomains.txt`), NOT the human label (`multi-pro`) —
the label fails with `rc: 8` (404) and the feed silently loads without
its domains. Result: ~517k domains, ~42 MB dnsmasq, ~48 s load, ~90 MB
RAM free after — fits the 461 MB device.

Why these six (measured against overlap/recall/false positives, Tranco
top-1M + EasyList as ground truth): `hagezi` multi-PRO is the curated
ads/tracking core (HaGeZi's own "recommended, low breakage" tier);
`adguard` + `adguard_tracking` are the EasyList-style ads and CNAME
trackers (~unique, only 4–5% covered by hagezi); `certpl` daily
phishing; `winspy` MS telemetry; `doh_blocklist` stops clients from
bypassing router DNS via DoH (dns.google/cloudflare-dns.com = blocked
by design). Combined EasyList recall 99.4%. Deliberately NOT used:
oisd, stevenblack, hblock, stopforumspam (redundant / out of ads scope
/ worst novelty-per-MB).

### DNS Report

`adb_report='1'` (already in the feed-set command above) enables the
DNS Report tab (LuCI → Services → Adblock → DNS Report): it
tcpdump-captures DNS queries on br-lan:53 into `/tmp/adblock-report`
(interface auto-detected; no repiface needed). Why it "never worked"
before: it is OFF by default AND requires `tcpdump-mini`, which was
never installed — with either missing, the tab simply shows nothing
(no error anywhere). The pcap lives in RAM and resets whenever the
capture restarts; re-process anytime with
`/etc/init.d/adblock report` (prints top clients/domains and writes
`adb_report.jsn` for LuCI).

Third gotcha, found 2026-12-01: the tab does NOT auto-generate. Its
initial load only reads the last generated `adb_report.jsn` (init
`report json`), and nothing generates it except the tab's Refresh button
(`report gen`) or a manual run. After a restore the tab is therefore
empty. Feed it hourly with a cron entry (installed on the router
2026-12-01):

```sh
ssh root@192.168.0.1 'grep -q adblock /etc/crontabs/root || echo "23 * * * * /etc/init.d/adblock report >/dev/null 2>&1" >> /etc/crontabs/root && /etc/init.d/cron restart'
```

## 9. Weekly package updates (userspace only, unattended)

On keep-settings the cron line survives (verify with
`logread | grep apk-upgrade`). For the `-n` path:

```sh
ssh root@192.168.0.1 'echo "17 4 * * 0 { apk update; apk upgrade; } 2>&1 | logger -t apk-upgrade" > /etc/crontabs/root && /etc/init.d/cron restart'
```

Sundays 04:17; check with `logread | grep apk-upgrade` (both apk update
and upgrade output land there — the "OK:" lines prove the run happened).
Safe on this device: apk writes only the overlay, and `kernel`/`libc`/
`base-files` are pinned in `/etc/apk/world`, so this never touches the
boot path. Never run `apk upgrade --latest`/`--available` here (they
override pins). This is NOT a firmware updater — `owut`/attended
sysupgrade stay forbidden (ESMT ECC); firmware follows
`firmware-upgrade.md`.

## 10. Final verification (in this order)

1. Reboot test: with the backport firmware the internet must come up by
   itself. `logread | grep qca8k-wan-fix` must show NO lines (a rebind line
   would mean the v4 workaround got reinstalled: remove it)
2. Internet + LED: ping 9.9.9.9, yellow Internet LED off
3. LuCI: <http://192.168.0.1> reachable
4. Speed: step 3 spot-check

Then archive the flashed image: `firmware-upgrade.md` §7 (`release-policy.md`).

## Why a separate doc

`firmware-upgrade.md` §6 answers "is each bug workaround still needed?"
(an upstream-state decision). This doc answers "what does a flash destroy
and how do I put it back?" (a mechanical restore). Keep them separate:
the answer to the first question changes with upstream releases; the
second only changes when the device config does.
