# ISP router (Cianet/CDATA GW24AC)

NOT the Redmi AX5400/OpenWrt — this is the ISP's GPON ONU/router, connected
via LAN to the OpenWrt router and also broadcasting its own Wi-Fi. This doc
exists because it is a device distinct from everything else covered by the
repo (at the owner's request).

## Device facts (read on 2026-11-29)

- Model: ONU GW24AC (Cianet/CDATA, ZTE-style `.gch` firmware)
- HW `Z710.1A`, SW `V1.0.9_149`, boot `V1.0.4`, GPON
- SN `GW24AC-0698505770`, MAC `00:19:46:a7:a5:c5`, IP `192.168.10.1`
- Open ports: **21** (FTP, rejects admin/admin), **80/443** (web),
  **445** (SMB), **52869** (UPnP `miniigd` — `gatedesc.xml`)
- **There is no SSH or telnet** (full 1-65535 scan; no admin page allows
  enabling them)

## How to access the web admin (credentials: admin/admin)

The session is **tied to the source IP, no cookie**, and expires fast
(minutes). The login has two gotchas:

1. The POST must go to the root `/` (not to `/login.cgi` — that one always
   rejects). Success = `302` to `/start.ghtml`.
2. **3 wrong attempts = 60 s lockout** (and the POST's `Frm_Logintoken` is a
   dynamic counter embedded in the served page — extract it before each
   POST).

Working sequence:

```bash
curl -sc jar http://192.168.10.1/login.cgi -o lp.html
T=$(grep -oE 'Frm_Logintoken"\).value = "[0-9]+"' lp.html | grep -oE '[0-9]+')
curl -sb jar -X POST http://192.168.10.1/ \
  -d "action=login&Username=admin&Password=admin&Frm_Logintoken=$T&frashnum=0"
# 302 = logged in; then GET/POST to getpage.gch?pid=1002&nextpage=<pg>.gch
```

Ready-made script (re-logs and warns if the session dropped):
`/tmp/opencode/cdata/req.sh` (executable; the cookie jar is disposable).

## Useful pages (`getpage.gch?pid=1002&nextpage=…`)

- `status_dev_info_t.gch` — versions, SN, MAC
- `net_user_wan_conf_t.gch` — WAN connections (read: POST
  `IF_INDEX=1&IF_ACTION=wanctype`; apply: `IF_ACTION=apply&IF_IDLE=edit`,
  unchanged fields = `NULL`)
- `status_ponlan_info_t.gch` — DHCP clients and port status
- WLAN, MAC filter, URL filter, change admin password, reboot, FTP/Samba/USB

The menu is at **Right=2** level (the `admin` account); LAN/DHCP/DNS pages do
not exist at that level (not even hidden — name fuzzing found nothing).

## WAN connection (PPPoE, read on 2026-11-29)

- Name `2_INTERNET_R_VID_201`, VLAN 201, CGNAT IP `100.64.101.53`,
  GW `100.64.96.1`, PPPoE user: account identifier — ask the owner when
  needed (it is in the ONU's `net_user_wan_conf_t.gch` page)
- **DNS: `200.52.231.35` (ISP), `8.8.8.8`, `0.0.0.0`**
- There is also `1_TR069_R_VID_46` — the ISP provisions via TR-069 and can
  revert changes

### Editing the DNS: NOT possible (tried and documented)

- An apply POST with new `DNS11/DNS21` returns `SUCC`, but re-reading the
  values shows them unchanged — the fields are **read-only** (the PPPoE DNS
  comes from the ISP via IPCP / blocked for the Right=2 account). Also
  tested with `DNS31` (`0.0.0.0` → `9.9.9.9`): does not change either.
- Actually editing it would require: a Right=1 account (from the ISP),
  going through TR-069/ACS, or switching the WAN mode — out of our reach.

### DNS the ONU hands out via DHCP on its LAN

The ONU's DHCP hands out `192.168.10.1` + `114.114.114.114` (Chinese DNS,
ZTE default) + `8.8.8.8` — also **not editable** in the Right=2 panel.
Anyone connecting to the ONU's Wi-Fi/LAN who wants clean DNS must configure
it on the client (e.g.: NetworkManager → connection "ONU" → IPv4 → manual
DNS `9.9.9.9`, `185.228.168.16`) — or simply use the OpenWrt network
(192.168.0.1), which already does its own DNS and is unaffected by the ONU.
