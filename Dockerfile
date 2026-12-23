# syntax=docker/dockerfile:1.7
ARG BASE_IMAGE=ghcr.io/games-on-whales/base-app:fedora
FROM ${BASE_IMAGE} AS kwin-capture
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# Match the distro's KWin package layout and private library/plug-in ABI.
RUN source /etc/os-release && test "$ID:$VERSION_ID" = fedora:45 && \
    curl -fsSL --retry 3 --max-time 180 \
      https://kojipkgs.fedoraproject.org/packages/kwin/6.8.4/3.fc45/src/kwin-6.8.4-3.fc45.src.rpm \
      -o /tmp/kwin.src.rpm && \
    echo 'a7aa02e28d3cce710d0e31a83190f47af61eb223023d58949715bcd8fbebc905  /tmp/kwin.src.rpm' | sha256sum -c - && \
    dnf upgrade -y --refresh --setopt=install_weak_deps=False && \
    dnf -y --setopt=install_weak_deps=False install 'dnf5-command(builddep)' rpm-build gcc-c++ patch && \
    dnf -y --setopt=install_weak_deps=False builddep /tmp/kwin.src.rpm && dnf clean all
COPY build/kwin-capture-rpm.sh build/kwin-v6.8.4-pointer-capture.patch /tmp/kwin-capture/
ARG KWIN_BUILD_JOBS=4
USER 1000:1000
ENV HOME=/tmp
RUN bash /tmp/kwin-capture/kwin-capture-rpm.sh /tmp/kwin.src.rpm /tmp/kwin-rpms

FROM ${BASE_IMAGE} AS themes
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
RUN dnf install -y --setopt=install_weak_deps=False python3 tar gzip && dnf clean all
COPY build/install-themes.py /tmp/install-themes.py
RUN curl -fSL --retry 3 --max-time 180 \
      https://codeload.github.com/dracula/gtk/tar.gz/71640b9456110f3bac2130d0b387a3154a9fb4d2 -o /tmp/dracula.tar.gz && \
    echo '434013c854e82b509e633a03270b755f2d4b098c49d46680cafd4959502f3543  /tmp/dracula.tar.gz' | sha256sum -c - && \
    python3 /tmp/install-themes.py /tmp/dracula.tar.gz /assets
# Native package: clipboard support must be validated on the Wayland desktop.
# Keep the matching source and licence alongside the unmodified GPLv3 binary.
RUN curl -fSL --retry 3 --max-time 180 \
      https://github.com/keithvassallomt/ClusterCut/releases/download/v0.4.4/ClusterCut-0.4.4-1.x86_64.rpm -o /tmp/clustercut.rpm && \
    echo '30779025277a9de199eb5328e978164d5da8151729d1d5adeca5d1c301f59872  /tmp/clustercut.rpm' | sha256sum -c - && \
    mkdir -p /assets/doc/wolf-plasma/clustercut && \
    curl -fSL --retry 3 --max-time 180 \
      https://codeload.github.com/keithvassallomt/ClusterCut/tar.gz/refs/tags/v0.4.4 \
      -o /assets/doc/wolf-plasma/clustercut/source-v0.4.4.tar.gz && \
    echo '7fa0a6bc869c2cc6ce9e6b5d720457df3f4fe20d1c909b1b0bdcbc1ec3878e31  /assets/doc/wolf-plasma/clustercut/source-v0.4.4.tar.gz' | sha256sum -c - && \
    tar -xOf /assets/doc/wolf-plasma/clustercut/source-v0.4.4.tar.gz ClusterCut-0.4.4/LICENSE \
      > /assets/doc/wolf-plasma/clustercut/LICENSE

FROM ${BASE_IMAGE} AS runtime
ARG BASE_IMAGE
ARG BASE_DIGEST=unrecorded-local-build
ARG IMAGE_SOURCE
ARG IMAGE_REVISION=local
LABEL org.opencontainers.image.title="wolf-plasma" \
      org.opencontainers.image.description="Native Wayland Plasma 6 desktop for Games-on-Whales Wolf" \
      org.opencontainers.image.source=${IMAGE_SOURCE} \
      org.opencontainers.image.revision=${IMAGE_REVISION} \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.base.name=${BASE_IMAGE} \
      org.opencontainers.image.base.digest=${BASE_DIGEST}
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# Use only this base's release repositories. Fail closed at its declared EOL.
# PySide6 is required by the mandatory Qt/KDE rendered-icon regression.
RUN --mount=from=kwin-capture,source=/tmp/kwin-rpms,target=/tmp/kwin-rpms \
    --mount=from=kwin-capture,source=/tmp/kwin.src.rpm,target=/tmp/kwin.src.rpm \
    --mount=from=kwin-capture,source=/tmp/kwin-capture,target=/tmp/kwin-capture \
    source /etc/os-release && test "$ID" = fedora && \
    test -n "$SUPPORT_END" && test "$(date -u +%F)" '<' "$SUPPORT_END" && \
    dnf upgrade -y --refresh --setopt=install_weak_deps=False && \
    dnf install -y --setopt=install_weak_deps=False \
      /tmp/kwin-rpms/*.rpm plasma-desktop plasma-workspace \
      plasma-discover plasma-discover-flatpak plasma-systemsettings plasma-pa \
      konsole dolphin kate ark kde-gtk-config \
      xdg-desktop-portal-kde xdg-desktop-portal-gtk \
      kvantum kvantum-qt5 papirus-icon-theme papirus-icon-theme-dark breeze-cursor-theme \
      flatpak bubblewrap fuse fuse-libs dbus-daemon dbus-tools xdg-utils desktop-file-utils \
      shared-mime-info glibc-langpack-en at-spi2-core gtk3 gtk4 \
      libglvnd-glx libglvnd-egl vulkan-loader pulseaudio-utils \
      util-linux tini libcap wayland-utils \
      ncdu iputils traceroute openssh-clients git curl wget jq ripgrep tmux nano less \
      rsync bind-utils iproute procps-ng lsof strace file diffutils patch \
      tar gzip bzip2 xz zstd unzip zip 7zip \
      python3 python3-pip python3-pyside6 nodejs npm gcc gcc-c++ make cmake pkgconf-pkg-config gdb \
      wayland-devel wayland-protocols-devel plasma-wayland-protocols-devel && \
    dnf clean all && \
    test "$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' kwin kwin-common kwin-libs | sort -u)" = 6.8.4-3.fc45.wolf1 && \
    setcap -r /usr/bin/kwin_wayland && \
    test -z "$(getcap /usr/bin/kwin_wayland)" && \
    chmod 0755 /usr/bin/bwrap && \
    mkdir -p /usr/share/wolf-plasma && \
    install -Dm0644 /tmp/kwin.src.rpm /usr/share/doc/wolf-plasma/kwin/kwin-6.8.4-3.fc45.src.rpm && \
    install -m 0644 /tmp/kwin-capture/* /usr/share/doc/wolf-plasma/kwin/ && \
    cp /etc/os-release /usr/share/wolf-plasma/base-os-release && \
    rpm -qa | sort > /usr/share/wolf-plasma/packages.txt
COPY --from=themes /assets/ /usr/share/
COPY overlay/ /
COPY LICENSE THIRD-PARTY.md /usr/share/doc/wolf-plasma/
# Mission Center's full setup probes hardware and reloads udev. Only give
# Nethogs container-local capture, not its broader optional upstream caps.
RUN --mount=from=themes,source=/tmp/clustercut.rpm,target=/tmp/clustercut.rpm \
    dnf install -y --setopt=install_weak_deps=False ostree bash-completion fastfetch fira-code-fonts gnupg2 pinentry-qt kwalletmanager5 kleopatra \
      plasma-systemmonitor kinfocenter nethogs lm_sensors /tmp/clustercut.rpm && dnf clean all && \
    setcap cap_net_raw=ep /usr/bin/nethogs && \
    ostree --repo=/var/lib/flatpak/repo init --mode=bare-user-only && \
    chmod 0755 /opt/gow/startup.sh /opt/wolf-plasma/*.sh /opt/wolf-plasma/*.py \
      /usr/local/bin/wolf-plasma-brave /usr/local/bin/wolf-plasma-refresh-apps \
      /usr/local/bin/kwin_wayland* /etc/cont-init.d/05-plasma-runtime.sh \
      /etc/cont-init.d/40-plasma-dbus.sh /etc/cont-init.d/45-plasma-shell.sh && \
    chmod 0644 /opt/wolf-plasma/Dracula.colorscheme /opt/wolf-plasma/Dracula.profile && \
    desktop-file-validate /usr/share/applications/wolf-plasma-brave.desktop && \
    desktop-file-validate /etc/xdg/autostart/ClusterCut.desktop && \
    desktop-file-validate /usr/share/applications/ClusterCut.desktop && \
    rm -rf /home/retro/.local && \
    rpm -qa | sort > /usr/share/wolf-plasma/packages.txt
ENV UNAME=desktop UMASK=022 TZ=UTC LANG=en_US.UTF-8
# Retain the official GoW /entrypoint.sh and its identity/device/NVIDIA hooks.
WORKDIR /home/retro
