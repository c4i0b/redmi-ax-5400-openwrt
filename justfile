set shell := ["bash", "-cu"]

router := env_var_or_default("ROUTER", "root@192.168.0.1")
box := "~/Projects/redmi-ax-5400-openwrt"
tree := "~/Projects/openwrt"

# Everything that needs the toolchain runs in the ephemeral tooling
# container (podman compose run --rm tooling; model: agent-skills
# ephemeral-tooling, see docs/tooling.md). No direct/bypass mode on
# purpose: the host python is too new for the tooling (AGENTS.md) — the
# image is the contract. Router ssh and gh stay host-side (credentials).
run := "podman compose run --rm tooling"

@default:
    just --list

# Repo self-checks: md links resolve, no orphan docs (invariant-as-recipe
# for the docs policy), build/ manifest mirrors the local tree. Read-only
# (the manifest check uses a temp git worktree, removed on exit).
check:
    bash tools/checks/links-check.sh
    bash tools/checks/docs-coverage.sh
    bash tools/checks/build-manifest-check.sh
    bash tools/checks/shell-syntax.sh

# Build (or rebuild) the tooling image from the Containerfile. Also does
# the one-time host setup (git hooks path, model pattern) — idempotent.
image:
    podman compose build tooling
    git config core.hooksPath .githooks

# Validate the container contract (docs/tooling.md validation line).
validate:
    {{ run }} bash -lc 'python3 -c "import ssh2, requests, pyftpdlib; print(\"deps ok\")"'
    {{ run }} bash -lc 'quilt --version && which gawk'
    {{ run }} bash -lc 'ping -c 1 -W 2 192.168.0.1 >/dev/null && echo ROUTER_REACHABLE'

# Interactive shell in the tooling container.
shell:
    {{ run }} bash

# Router state snapshot (the docs' state source). Read-only, host ssh.
board:
    ssh -o BatchMode=yes {{ router }} 'ubus call system board'

# WAN + ECC health checks (firmware-upgrade.md §5). Read-only, host ssh.
wan-check:
    ssh -o BatchMode=yes {{ router }} 'echo "carrier=$(cat /sys/class/net/eth0/carrier) speed=$(cat /sys/class/net/eth0/speed) duplex=$(cat /sys/class/net/eth0/duplex)"; grep eth0 /proc/net/dev; echo "ecc_errors=$(dmesg | grep -ci "ecc error")"; ubus call network.interface.wan status | grep -E "\"up\"|\"uptime\"" | head -2'

# Build-tree invariant (AGENTS.md: main pinned in build/openwrt-base plus
# the build/patches/ series, possibly empty).
tree-check:
    {{ run }} bash -lc 'cd {{ tree }} && git log --oneline -3'

# Build the firmware image (firmware-upgrade.md §2).
build:
    {{ run }} bash -lc 'cd {{ tree }} && make -j"$(nproc)"'

# ECC patch + structural verification (firmware-upgrade.md §3):
# <image> -> <its dir>/patched.bin. Exits non-zero on ANY failure.
ecc-patch image:
    {{ run }} bash -lc 'python3 {{ box }}/tools/ecc/ecc_patch_selfbuilt.py "{{ image }}" "$(dirname "{{ image }}")/patched.bin"'

# Flash an ecc-patch output (firmware-upgrade.md §4, keep-settings).
# Refuses anything that is not */patched.bin and verifies sha256 on both
# sides before sysupgrade.
flash image:
    #!/usr/bin/env bash
    set -euo pipefail
    case "{{ image }}" in
        */patched.bin) ;;
        *) echo "refusing: flash only takes ecc-patch outputs (*/patched.bin)"; exit 1 ;;
    esac
    local_sum=$(sha256sum "{{ image }}" | cut -d' ' -f1)
    scp -O "{{ image }}" {{ router }}:/tmp/fw.bin
    remote_sum=$(ssh -o BatchMode=yes {{ router }} 'sha256sum /tmp/fw.bin' | cut -d' ' -f1)
    if [ "$local_sum" != "$remote_sum" ]; then
        echo "sha256 mismatch, aborting"
        exit 1
    fi
    ssh -o BatchMode=yes {{ router }} 'sysupgrade -F /tmp/fw.bin'

# Publish the flashed image to the generic openwrt release
# (release-policy.md, firmware-upgrade.md §7). Host-side (gh + ssh are
# credentials): gates router health, re-verifies the ECC patch, composes
# the notes, then calls the shared publish script.
release image *args:
    bash tools/release.sh "{{ image }}" {{ args }}

# Restore netcheck-led (post-flash-restore.md step 4).
install-netcheck-led:
    scp -O {{ box }}/tools/netcheck-led.sh {{ router }}:/tmp/netcheck-led.sh
    scp -O {{ box }}/tools/netcheck-led.init {{ router }}:/tmp/netcheck-led.init
    ssh -o BatchMode=yes {{ router }} 'mv /tmp/netcheck-led.sh /usr/bin/netcheck-led && mv /tmp/netcheck-led.init /etc/init.d/netcheck-led && chmod +x /usr/bin/netcheck-led /etc/init.d/netcheck-led && /etc/init.d/netcheck-led enable && /etc/init.d/netcheck-led start && echo NETCHECK_LED_OK'

# Process the adblock DNS report now (the hourly cron does this too).
adblock-report:
    ssh -o BatchMode=yes {{ router }} '/etc/init.d/adblock report | head -12'

# Reverse apk proxy for the router (docs/apk-tunnel.md), loopback only.
# Pair it host-side with: ssh -N -R 8001:127.0.0.1:8000 root@192.168.0.1
apk-proxy port="8000":
    {{ run }} bash -lc 'python3 {{ box }}/tools/apkproxy.py {{ port }}'
