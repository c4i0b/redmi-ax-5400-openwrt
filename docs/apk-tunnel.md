# Installing packages on the router without WAN internet

The router had no internet during setup (PC had internet via phone hotspot
on `wlp10s0u2`, router on ethernet `eno1`). Two obstacles and their fixes:

## Obstacle 1: PC firewall blocks router → PC connections

`firewalld` on the host is active, `eno1` in zone `public`: the router
cannot open TCP connections to a server on the PC (EPERM on connect).

## Obstacle 2: host has no passwordless sudo

sudo on the host requires the user's password (unknown to the agent), so
`iptables`/`sysctl` forwarding cannot be set up from the host session.
The tooling container runs rootless (user 0:0 maps to the unprivileged
host user), so it has NO real host privileges
(net.ipv4.ip_forward and iptables fail with permission denied).

## The workaround: SSH reverse tunnel + tiny reverse proxy

Outbound PC → router SSH works fine. So make the router reach the internet
through the *existing* SSH connection:

1. Run a reverse proxy on the PC (container-oriented: `just apk-proxy`, or
   plain host python — stdlib only, so the host interpreter is fine here):
   ```sh
   just apk-proxy            # or: python3 tools/apkproxy.py 8000
   ```
   (copy of `843901020/RedMi-AX5400-openwrt-esmt/tools/_apkproxy.py`, listens
   on 127.0.0.1 only — the router reaches it through the tunnel)
2. Open a reverse tunnel from the PC (plain `ssh` — key auth, see AGENTS.md "SSH auth order"; ask the owner for the password only if key auth fails, and use `sshpass -p` transiently, never in a file):
   ```sh
   ssh -N -R 8001:127.0.0.1:8000 root@192.168.0.1
   ```
   The router now has `127.0.0.1:8001` → back through the tunnel → proxy.
3. Point apk at the tunnel:
   ```sh
   sed -i 's|https://downloads.openwrt.org|http://127.0.0.1:8001|' \
       /etc/apk/repositories.d/distfeeds.list
   apk update && apk add <pkg>
   ```
4. **Restore the repos afterwards** (sed back to https) and kill the
   tunnel/proxy. Note: leftover proxy processes on port 8000 cause
   "I/O error" on every package fetch — check `ss -tlnp | grep 8000`
   and kill stale instances before starting a new one.

## WiFi config note

UCI values containing spaces (e.g. SSID `ctOS 2.4G`) are painful through
nested just→bash→ssh quoting. Write a script to
`/tmp`, `scp` it, and execute — see `tools/wifi/`. Plain `ssh`/`scp`
now work via key auth; if you ever need password auth, `sshpass` must
wrap **scp too** (without it scp silently falls back to askpass and
fails).
