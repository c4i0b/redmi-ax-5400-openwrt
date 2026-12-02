# Tooling image for the Redmi AX5400 (RA74) OpenWrt workflow.
# Model: agent-skills/project-setup/ephemeral-tooling (image owns the whole
# toolchain; nothing installs at runtime).
#
# Used via compose.yml (podman compose run --rm tooling, dispatched by
# the justfile): the workflow needs the host network namespace (SSH
# reverse tunnel + apk proxy reach 127.0.0.1 of the host, router LAN
# access). compose sets network_mode: host for that.
#
# Base: debian:stable-slim per the base-images decision rules — glibc
# (ssh2-python is a C extension), apt to bake the toolchain. ssh2-python
# is source-built, hence build-essential.

FROM debian:stable-slim

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 \
        python3-pip \
        python3-dev \
        build-essential \
        openssh-client \
        sshpass \
        git \
        curl \
        wget \
        ca-certificates \
        iputils-ping \
        iproute2 \
        procps \
        quilt \
        gawk \
        libncurses-dev \
        unzip \
        file \
        rsync \
        bzip2 \
        xz-utils \
    && pip3 install --break-system-packages --no-cache-dir \
        requests pyftpdlib ssh2-python \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# xmir-patcher and the ESMT patch scripts are bind-mounted from the repo
# at use time; nothing else is baked in.
WORKDIR /src

CMD ["/bin/bash"]
