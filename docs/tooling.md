# Tooling container (distrobox) workflow

The whole router workflow runs inside a distrobox container built from the
repo's `Containerfile`. The image owns the complete toolchain; the container
is disposable cache, not state.

## Why distrobox (not plain podman / compose)

The workflow needs the **host network namespace**:

- the SSH reverse tunnel (`ssh -R 8001:127.0.0.1:8000`) must bind a
  loopback the HOST also reaches
- router LAN access (192.168.0.1) must behave exactly like from the host

Distrobox containers share the host network; rootless podman's default
networking (pasta/slirp4tans NAT) does not. The agent-skills
`ephemeral-tooling` model (podman compose, ephemeral runs) is therefore
adapted: same "image owns the toolchain" principle, distrobox as the
runner because of host-net.

## Base image choice

`debian:stable-slim` (currently trixie, Python 3.13), per the
agent-skills base-images decision rules:

- **glibc required**: `ssh2-python` (xmir-patcher dep) is a C extension;
  Alpine/musl is a trap here
- apt to bake the toolchain; official distrobox support (wolfi is not
  validated with distrobox)
- `build-essential` is baked so `ssh2-python` **builds from source** even
  when no wheel exists for the current Python (validated: builds clean
  on 3.13; the old ad-hoc ubuntu:22.04/py3.10 approach depended on luck)

Baked in: python3 + pip, requests, pyftpdlib, ssh2-python,
openssh-client, sshpass, git, curl, wget, ping, iproute2, procps, quilt,
gawk, libncurses-dev (the OpenWrt image build prereqs, needed for every
firmware build since 2026-12-01).

NOT baked (bind-mounted from host home at use time): xmir-patcher
checkout, this repo, the ESMT patch scripts.

## Commands

```bash
# build (or rebuild after editing the Containerfile)
cd ~/Projects/redmi-ax-5400-openwrt
podman build -t redmi-ax5400/tooling:latest -f Containerfile .

# (re)create the distrobox — safe to rm anytime, everything is in the image
distrobox rm --force xmir
distrobox create --yes -n xmir -i localhost/redmi-ax5400/tooling:latest

# validate the box after (re)creation
distrobox enter xmir -- bash -lc '
  python3 -c "import ssh2, requests, pyftpdlib; print(\"deps ok\")"
  ping -c 1 -W 2 192.168.0.1 >/dev/null && echo ROUTER_REACHABLE
'

# everyday use (non-interactive)
distrobox enter xmir -- bash -lc 'cd ~/Projects/redmi-ax-5400-openwrt && <cmd>'

# interactive shell
distrobox enter xmir
```

## Invariants

- After ANY edit to `Containerfile`: rebuild, rm + create the box, run the
  validation line. The box and image must never drift apart.
- Never `apt`/`pip` install inside the box to "fix" something permanently —
  that state dies with the container. Add it to the Containerfile, rebuild.
- One-off installs for an experiment are fine (they are the ephemerality
  working as intended).
- The ECC patchers were validated on Python 3.13 in this image: patched
  DTB hashes match the reference values (`docs/esmt-ecc-bug.md`).
