# Build svc-metrics Go binary
FROM golang:1.23-bullseye AS svc-metrics-builder
WORKDIR /build
COPY svc-metrics/go.mod svc-metrics/go.sum ./
RUN go mod download
COPY svc-metrics/ .
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o /svc-metrics .

# Build winecon.exe, the Windows console helper run under Wine (tools/winecon)
FROM golang:1.23-bullseye AS winecon-builder
WORKDIR /build
COPY tools/winecon/ .
RUN CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /winecon.exe .

# Build noterm.so, the LD_PRELOAD shim that keeps wineserver alive through a
# container stop (tools/noterm)
FROM gcc:13-bookworm AS noterm-builder
COPY tools/noterm/noterm.c /build/noterm.c
RUN gcc -O2 -Wall -Werror -shared -fPIC -o /noterm.so /build/noterm.c -ldl

# Build the Luanti (Minetest) server from the tagged upstream source (gameservers/luanti).
# Luanti publishes no plain Linux server download: its own image is Alpine (musl) and the
# Ubuntu package is years old. The tag is checked against its commit, so a moved tag fails
# the build. Server only (no client, no Irrlicht drivers), SQLite backends only.
FROM ubuntu:noble AS luanti-builder
ARG LUANTI_VERSION=5.18.1
ARG LUANTI_COMMIT=d4692a50d06084b2ad422a8c6b050693563225af
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates git g++ make cmake ninja-build \
  libcurl4-openssl-dev zlib1g-dev libzstd-dev libsqlite3-dev libluajit-5.1-dev
RUN git clone --depth 1 --branch "${LUANTI_VERSION}" https://github.com/luanti-org/luanti.git /src \
  && test "$(git -C /src rev-parse HEAD)" = "${LUANTI_COMMIT}"
RUN cmake -S /src -B /build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/luanti -DRUN_IN_PLACE=FALSE \
  -DBUILD_SERVER=TRUE -DBUILD_CLIENT=FALSE -DBUILD_UNITTESTS=FALSE -DBUILD_BENCHMARKS=FALSE \
  -DENABLE_LUAJIT=TRUE -DREQUIRE_LUAJIT=TRUE -DENABLE_CURL=TRUE -DENABLE_CURSES=FALSE \
  -DENABLE_GETTEXT=FALSE -DENABLE_POSTGRESQL=FALSE -DENABLE_LEVELDB=FALSE -DENABLE_REDIS=FALSE \
  -DENABLE_PROMETHEUS=FALSE -DENABLE_SPATIAL=FALSE -DENABLE_OPENSSL=FALSE \
  -DENABLE_SYSTEM_GMP=FALSE -DENABLE_SYSTEM_JSONCPP=FALSE \
  && cmake --build /build \
  && cmake --install /build \
  && strip /opt/luanti/bin/luantiserver \
  && rm -rf /opt/luanti/share/doc /opt/luanti/share/man /opt/luanti/share/metainfo \
    /opt/luanti/share/applications /opt/luanti/share/icons \
  && /opt/luanti/bin/luantiserver --version

# Build the Hurry Curry! server and its game data from the tagged upstream source
# (gameservers/hurrycurry). The project publishes no checksummed server download a script can
# fetch (Codeberg's release API answered 403 to curl; its own Docker setup builds from source
# too). The tag is
# checked against its commit, so a moved tag fails the build. Built without the mDNS, UPnP
# and public registry features. The recipe data is generated with node, as upstream's
# makefile does (data/recipes/*.yaml).
FROM rust:1.95.0-bookworm AS hurrycurry-builder
ARG HURRYCURRY_VERSION=v3.1.2
ARG HURRYCURRY_COMMIT=95c59556ac03c4bc8cc9f4c56a02c87c99a5bde3
RUN apt-get update && apt-get install -y --no-install-recommends nodejs && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch "${HURRYCURRY_VERSION}" https://codeberg.org/hurrycurry/hurrycurry.git /src \
  && test "$(git -C /src rev-parse HEAD)" = "${HURRYCURRY_COMMIT}"
WORKDIR /src
# BipOps change to the server (AGPL-3.0: the source is offered to players in the lobby,
# see gameservers/hurrycurry/README.md): the WebSocket handshake gets a time limit in the
# connection's own task, so one stalled connection no longer blocks every join.
COPY gameservers/hurrycurry/server.patch /tmp/server.patch
RUN git apply /tmp/server.patch
RUN HURRYCURRY_DISTRIBUTION=bipops cargo build --release --locked --no-default-features --bin hurrycurry-server
RUN mkdir -p /opt/hurrycurry/bin \
  && echo > data/recipes/none.yaml \
  && node data/recipes/default.js > data/recipes/default.yaml \
  && sed --file=data/recipes/anticurry.sed < data/recipes/default.yaml > data/recipes/anticurry.yaml \
  && cp -r data /opt/hurrycurry/data \
  && rm -f /opt/hurrycurry/data/recipes/*.js /opt/hurrycurry/data/recipes/*.sed \
  && cp COPYING /opt/hurrycurry/COPYING \
  && strip -o /opt/hurrycurry/bin/hurrycurry-server target/release/hurrycurry-server \
  && /opt/hurrycurry/bin/hurrycurry-server --version

FROM ubuntu:noble

RUN userdel -r ubuntu && useradd --create-home bipops

ENV DEBIAN_FRONTEND=noninteractive

# Install basic Apt Packages
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
  busybox \
  curl \
  tar \
  unzip \
  xz-utils \
  gnupg \
  locales \
  yq \
  rsnapshot \
  cabextract \
  cron \
  ca-certificates \
  lib32gcc-s1 lib32stdc++6 lib32z1 \
  && apt-get clean autoclean \
  && apt-get autoremove --yes \
  && rm -rf /var/lib/{apt,dpkg,cache,log}/

# Configure locale
RUN sed -i "s/# en_US.UTF-8/en_US.UTF-8/" /etc/locale.gen \
  && locale-gen

# Install wine and its dependencies
RUN dpkg --add-architecture i386 \
  && apt-get update \
  && apt-get install -y --no-install-recommends wine wine64 winbind xvfb wine32:i386 \
  && apt upgrade -y \
  && mkdir /usr/share/wine/mono \
  && curl -sfLo - https://dl.winehq.org/wine/wine-mono/8.1.0/wine-mono-8.1.0-x86.tar.xz | tar -Jxpf - -C /usr/share/wine/mono \
  && apt-get clean autoclean \
  && apt-get autoremove --yes \
  && rm -rf /var/lib/{apt,dpkg,cache,log}/

# Add winetricks
RUN curl -sfLo /usr/bin/winetricks https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks \
  && chmod a+x /usr/bin/winetricks

# Install GE-Proton for games that perform better under Proton than plain Wine (Enshrouded)
ENV GE_PROTON_VERSION="GE-Proton9-27"
RUN curl -sfLo - https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${GE_PROTON_VERSION}/${GE_PROTON_VERSION}.tar.gz \
  | tar -xzf - -C /opt

# Add Xpra
RUN apt-get update \
  && apt-get install -y wget gnupg xvfb x11-xserver-utils python3-pip \
  && mkdir -p /etc/apt/keyrings \
  && curl -fsSL https://xpra.org/gpg.asc -o /etc/apt/keyrings/xpra.asc \
  && chmod 644 /etc/apt/keyrings/xpra.asc \
  && echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/xpra.asc] https://xpra.org/ noble main" > /etc/apt/sources.list.d/xpra.list \
  && apt-get update \
  && apt-get install -y xpra \
  && mkdir -p /run/user/0/xpra \
  && apt-get clean autoclean \
  && apt-get autoremove --yes \
  && rm -rf /var/lib/{apt,dpkg,cache,log}/

# Install s6-overlay
ENV S6_OVERLAY_VERSION="3.2.1.0"
RUN curl -sfLo - https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-noarch.tar.xz | tar -Jxpf - -C /
RUN curl -sfLo - https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-x86_64.tar.xz | tar -Jxpf - -C /

# Create required directories
RUN mkdir -p /usr/lib/steamcmd /game /backups

# Install and update steamcmd
RUN curl -sfLo - http://media.steampowered.com/client/steamcmd_linux.tar.gz | tar -xzf - -C /usr/lib/steamcmd \
  && /usr/lib/steamcmd/steamcmd.sh \
  +login anonymous \
  +quit

# install confd
RUN curl -sfLo /usr/bin/gomplate https://github.com/hairyhenderson/gomplate/releases/download/v4.3.3/gomplate_linux-amd64 \
  && chmod +x /usr/bin/gomplate

# install ofelia
RUN curl -sfLo - https://github.com/mcuadros/ofelia/releases/download/v0.3.19/ofelia_0.3.19_linux_amd64.tar.gz | tar -xzf - -C /usr/bin ofelia

# Install devbox for per-game system dependencies
# The installer leaves the launcher script unreadable, and games run it as bipops.
RUN curl -fsSL https://get.jetify.com/devbox | bash -s -- -f \
    && chmod 0755 /usr/local/bin/devbox

# Shared libraries for native servers installed from distro packages without apt
# (warzone2100: the official Ubuntu 24.04 .deb is unpacked by install.sh; luanti: the
# server built in luanti-builder; tes3mp: the 0.8.1 release binary links libluajit-5.1.so.2
# and ships only its Boost libraries), and ssh-keygen for checking signed downloads (hypersomnia:
# the project signs its builds with an SSH key, `ssh-keygen -Y verify`)
RUN apt-get update \
  && apt-get install -y --no-install-recommends libzip4t64 libprotobuf32t64 libphysfs1 \
  libluajit-5.1-2 libsqlite3-0 libzstd1 libcurl4t64 zlib1g openssh-client \
  && apt-get clean autoclean \
  && rm -rf /var/lib/apt/lists/*

RUN rm -rf /var/log/*

# Copy s6-overlay configs
COPY s6-overlay /etc/s6-overlay

# COPY s6-rc.d/cron/cron.d /etc/cron.d
COPY gameservers /gameservers

# Copy bip-ops
COPY bip-ops.sh /usr/bin/bip-ops
COPY scripts/bip-restore.sh /usr/bin/bip-restore
COPY scripts/bip-stop-game.sh /usr/bin/bip-stop-game
COPY scripts/bip-backup.sh /usr/bin/bip-backup
COPY scripts/bip-init.sh /usr/bin/bip-init
RUN chmod +x /usr/bin/bip-restore /usr/bin/bip-stop-game /usr/bin/bip-backup /usr/bin/bip-init

# Copy svc-metrics binary from builder stage
COPY --from=svc-metrics-builder /svc-metrics /usr/bin/svc-metrics
COPY --from=winecon-builder /winecon.exe /usr/lib/bipops/winecon.exe
COPY --from=noterm-builder /noterm.so /usr/lib/bipops/noterm.so
COPY --from=luanti-builder /opt/luanti /opt/luanti
COPY --from=hurrycurry-builder /opt/hurrycurry /opt/hurrycurry

# S6 settings
# S6_CMD_RECEIVE_SIGNALS: docker stop's TERM goes to bip-ops, which saves the
# game before the stop backup (s6 alone would back up first, then TERM the game).
ENV S6_VERBOSITY=1 \
    S6_CMD_WAIT_FOR_SERVICES_MAXTIME=0 \
    S6_BEHAVIOUR_IF_STAGE2_FAILS=2 \
    S6_CMD_RECEIVE_SIGNALS=1

# Wine settings
ENV WINEARCH=win64 \
    DISPLAY=:99

# BipOps settings
ENV BIPOPS_GAMESERVER=NONE \
    BIPOPS_UID=1000 \
    BIPOPS_GID=1000 \
    BIPOPS_VALIDATE_SERVER_FILES=true \
    BIPOPS_XSERVER=xvfb

# Expose Xpra web server for games that require an X display
EXPOSE 7756

ENTRYPOINT ["/usr/bin/bip-init"]

CMD ["/usr/bin/bip-ops"]
