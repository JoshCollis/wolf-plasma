ARG BASE_IMAGE=ghcr.io/games-on-whales/base-app:fedora@sha256:5720379cbb0bd503d53e2501b09b209fb2c5ced2bc3024b5a512f090dde47631
# hadolint ignore=DL3006
FROM ${BASE_IMAGE} AS dependencies
USER root
# Fedora's current dependency closure provides the toolchain for the pinned KWin source.
# hadolint ignore=DL3041
RUN grep -qx 'ID=fedora' /etc/os-release && grep -qx 'VERSION_ID=45' /etc/os-release && \
    dnf -y --setopt=install_weak_deps=False install \
        'dnf5-command(builddep)' gcc-c++ cmake ninja-build git patch \
        dbus-daemon wayland-devel wayland-protocols-devel \
        mesa-dri-drivers mesa-libEGL mesa-vulkan-drivers && \
    dnf -y --setopt=install_weak_deps=False builddep kwin && dnf clean all
USER 1000:1000
