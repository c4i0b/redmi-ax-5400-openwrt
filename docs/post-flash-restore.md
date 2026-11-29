# Post-flash restore runbook

The single ordered checklist for everything a flash wipes. Applies to BOTH
paths: firmware upgrade (`firmware-upgrade.md`, `sysupgrade -n -F`) and
fresh install/reinstall (`flash-procedure.md` step 6). Walk it top to
bottom; order matters (WAN first, so packages can download).

All restore values are inlined in the steps below (single source). For
the current state, the router itself is the truth: `ubus call system
board` (firmware), `uci export` (config), `apk list --installed`
(packages). Bug-specific background and *should we still carry this
workaround* reasoning: `esmt-ecc-bug.md`, `wan-phy-bug.md`, and
`firmware-upgrade.md` §1/§6.

## What a `sysupgrade -n` (or fresh install) actually wipes

| Lost | Restored in step |
|---|---|
| Root password (becomes empty) | 1 |
| SSH key registration (authorized_keys wiped — OWNER re-registers it; the agent never touches it) | 1 |
| `/etc/rc.local` + `/etc/hotplug.d/iface/09-wan-fix` (WAN PHY fix, 2 layers) | 2 |
| All UCI config (firewall flow offload, network/WiFi/DNS) | 3, 5 |
| Custom services (`/usr/bin/netcheck-led`, `/etc/init.d/netcheck-led`) | 4 |
| Installed packages (LuCI, plugins) | 6 |
| `/tmp` contents (always volatile) | — |
| ECC-patched image itself | — (pre-flash concern, §2 of firmware-upgrade.md — never a post-flash item) |

## 0. Boot sanity (firmware-upgrade.md §5)

```sh
ssh root@192.168.0.1     # or 192.168.1.1 if step 5 not done yet
dmesg | grep -ci "ecc error"     # 0
mount | head -1                   # /dev/root on /rom type squashfs
```

## 1. Root password + SSH key registration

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

## 2. WAN PHY fix — test FIRST, install only if the bug persists

Removal test (full detail: `wan-phy-bug.md` "Workaround removal"):
```sh
cat /sys/class/net/eth0/carrier        # 1 = fixed upstream, skip install
grep -E "^ *eth0:" /proc/net/dev       # RX packets > 0 = fixed
```
If carrier 0 / RX 0 (bug still present), install BOTH layers:

```sh
scp -O scripts/wan/09-wan-fix.hotplug root@192.168.0.1:/etc/hotplug.d/iface/09-wan-fix
scp -O scripts/wan/qca8k-wan-fix.rclocal root@192.168.0.1:/etc/rc.local
ssh root@192.168.0.1 'chmod +x /etc/hotplug.d/iface/09-wan-fix /etc/rc.local'
```

Hotplug is the primary (~+30 s to internet); rc.local only acts if the
hotplug path fails. Then either reboot or run the rebind manually
(commands in `wan-phy-bug.md`) and confirm the lease:
internet roughly 30 s after power-on (pre-fix: ~73 s).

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
- WiFi: SSIDs `ctOS` (5G, HE160, auto channel) / `ctOS 2.4G` (HE20),
  WPA2/WPA3 sae-mixed, regdom US (deliberate, max power)
- DNS: upstream 9.9.9.9 primary → 185.228.168.16 fallback, `strictorder`
  (dnsmasq)

## 6. Packages

With WAN working, direct:
```sh
ssh root@192.168.0.1 'apk add luci uhttpd uhttpd-mod-ubus sqm-scripts \
  luci-app-sqm adblock luci-app-adblock nlbwmon luci-app-nlbwmon \
  luci-app-statistics luci-lib-chartjs luci-theme-material'
```
(exact names verified against the running image 2026-11-29; the LuCI
frontends are separate packages from the services — `sqm` alone installs
no UI. Tailscale was removed on purpose 2026-11-29, do not reinstall.)
No WAN (fix failed)? Fallback pattern: `apk-tunnel.md`.

**After installing adblock, set its startup trigger (required here):**

```sh
uci set adblock.global.adb_trigger='wan'
uci commit adblock
```

Not empty and not 'lan': with no trigger adblock starts at boot+5 s —
before this router's WAN exists (~35-40 s, qca8k fix); with 'lan' it
triggers on br-lan ifup, also pre-internet. Both load an EMPTY
blocklist at every cold boot. 'wan' fires exactly at DHCP completion
(when internet actually exists) — and it is the package default.

## 7. Final verification (in this order)

1. Reboot test — the WAN fix must fire by itself if installed:
   `logread | grep qca8k-wan-fix` (a rebind line = bug still present,
   fix worked; no line AND internet OK = consider removing it)
2. Internet + LED: ping 9.9.9.9, yellow Internet LED off
3. LuCI: http://192.168.0.1 reachable
4. Speed: step 3 spot-check

Then archive the flashed image: `firmware-upgrade.md` §7 (`release-policy.md`).

## Why a separate doc

`firmware-upgrade.md` §6 answers "is each bug workaround still needed?"
(an upstream-state decision). This doc answers "what does a flash destroy
and how do I put it back?" (a mechanical restore). Keep them separate:
the answer to the first question changes with upstream releases; the
second only changes when the device config does.
