# Tooling container workflow

The whole router workflow runs in a throwaway container built from this
repo's `Containerfile` (the image owns the complete toolchain). Model:
`~/Projects/agent-skills` ephemeral-tooling — the host provides only
`just` + `podman` + `ssh`; every toolchain command goes through the
justfile dispatcher (`podman compose run --rm tooling`). Recipe logic
lives under `tools/`, simple checks inline in the justfile.

## Why compose + host network

The workflow needs the HOST network namespace:

- the SSH reverse tunnel (`ssh -R 8001:127.0.0.1:8000`) must bind a
  loopback the HOST also reaches
- router LAN access (192.168.0.1) must behave exactly like from the host

Rootless podman's default networking (pasta/slirp NAT) does not; the
compose `tooling` service therefore sets `network_mode: host`. Under
rootless podman, host mode shares the host network stack without gaining
any host privilege (`user: "0:0"` maps to the unprivileged host user).
Router ssh and gh stay host-side (credentials rule of the model).
Canonical write-ups (from the agent-skills model): `references/host-network.md`
and `references/build-trees.md` under
`~/Projects/agent-skills/skills/project-setup/ephemeral-tooling/model/`.

## Layout

- `compose.yml` — the single `tooling` service: host network, user 0:0,
  the repo and `~/Projects/openwrt` bind-mounted at their host paths
  (`:z` for SELinux). `HOME` is the host path too, so the tools'
  self-locating paths keep working; session caches still die with each
  run because only the two bind mounts persist.
- `justfile` — the dispatcher. Durable state lives in the bind mounts
  (the openwrt tree keeps `dl/` and `build_dir/` for incremental builds);
  everything else is ephemeral.
- `tools/publish-release.sh` — shared GitHub Release create/update/verify
  logic, used by `tools/release.sh`, the stock ROM runbook and the CI
  workflow at the `openwrt-<rev>` (append-only) and `stock` (channel)
  tags.
- `tools/notes.sh` — shared release-notes generator (`ci`, `device`,
  `stock`); tree provenance comes from `build/`, never transcribed.

## Commands

```sh
just image                 # build the image + one-time host setup
                           # (git hooks path, .githooks/pre-commit)
just validate              # deps + router reachable FROM the container
just shell                 # interactive container shell
just tree-check            # build-tree invariant (AGENTS.md rule)
just build                 # firmware image build
just ecc-patch <image>     # ECC patch + structural verification
just flash <patched.bin>   # gated flash (firmware-upgrade.md)
just check                 # links + doc coverage + build/ manifest mirror
just board                 # router state snapshot
just wan-check             # WAN + ECC health (read-only)
just release <patched.bin> # archive as GitHub Release (release-policy.md)
just install-netcheck-led  # post-flash-restore step 4
just adblock-report        # process the DNS report now
just apk-proxy             # reverse apk proxy (docs/apk-tunnel.md)
```

## Base image choice

`debian:stable-slim`, per the agent-skills base-images decision rules:

- **glibc required**: `ssh2-python` (xmir-patcher dep) is a C extension;
  Alpine/musl is a trap here

Baked in: python3 + pip, requests, pyftpdlib, ssh2-python,
openssh-client, sshpass, git, curl, wget, ping, iproute2, procps, quilt,
gawk, libncurses-dev, unzip, file, rsync, bzip2, xz-utils (the OpenWrt
build prereqs). The GitHub workflow installs the same set on its runner
— keep the two lists in sync (it cross-references this file).

NOT baked (bind-mounted at use time): this repo's tools, the openwrt
tree, xmir-patcher checkout.

## Invariants

- After ANY edit to `Containerfile`: `just image` + `just validate`. The
  image the docs describe and the image built must never drift apart.
  Never install-at-runtime to fix something — add it to the Containerfile
  and rebuild.
- No direct/bypass mode, on purpose: host Python is too new for the
  tooling (AGENTS.md). The image is the contract.
