#!/usr/bin/env bash
set -euo pipefail
trap 'printf "Image assertion failed at %s:%s: %s (exit %s)\n" "${BASH_SOURCE[0]}" "$LINENO" "$BASH_COMMAND" "$?" >&2' ERR
test -x /entrypoint.sh
test ! -e /usr/local/libexec/wolf-plasma/Xwayland
test ! -e /usr/share/doc/wolf-plasma/xwayland
test -z "$(getcap /usr/bin/kwin_wayland)"
test "$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' kwin kwin-common kwin-libs | sort -u)" = 6.8.3-1.fc45.wolf1
test -r /usr/share/doc/wolf-plasma/kwin/kwin-6.8.3-1.fc45.src.rpm
test -r /usr/share/doc/wolf-plasma/kwin/kwin-v6.8.3-pointer-capture.patch
test "$(command -v kwin_wayland_wrapper)" = /usr/local/bin/kwin_wayland_wrapper
test "$(command -v kwin_wayland)" = /usr/local/bin/kwin_wayland
test ! -e /etc/dnf/versionlock.toml
# Older AppImage runtimes dlopen FUSE 2; the helper and FUSE 3 are insufficient.
rpm -q fuse fuse-libs
python3 -c 'import ctypes; ctypes.CDLL("libfuse.so.2")'
# The rendered-icon regression needs distro Qt bindings in the system Python.
rpm -q python3-pyside6
python3 -c 'from PySide6.QtGui import QGuiApplication, QIcon, QImage, QColor'
for hook in 10-setup_user 15-setup_devices 30-nvidia; do
    test -f "/etc/cont-init.d/$hook.sh" || { printf 'Missing inherited GoW hook: %s\n' "$hook" >&2; exit 1; }
done
for cmd in startplasma-wayland kwin_wayland plasmashell plasma-discover systemsettings dolphin konsole kate ark \
    plasma-systemmonitor kinfocenter nethogs sensors sensors-detect \
    flatpak bwrap wayland-info kscreen-doctor kwriteconfig6 kreadconfig6 clustercut \
    ncdu ping traceroute ssh git curl wget jq rg tmux nano less rsync dig ip ss ps lsof strace file diff patch \
    tar gzip xz zstd zip unzip 7z python3 pip3 node npm gcc g++ make cmake pkg-config gdb; do
    command -v "$cmd" || { printf 'Required image command not found: %s\n' "$cmd" >&2; exit 1; }
done
rpm -q nethogs lm_sensors plasma-systemmonitor kinfocenter
test "$(rpm -qf --qf '%{NAME}' /usr/bin/sensors-detect)" = lm_sensors
test "$(getcap /usr/bin/nethogs)" = '/usr/bin/nethogs cap_net_raw=ep'
nethogs -V
desktop-file-validate /usr/share/applications/org.kde.plasma-systemmonitor.desktop
desktop-file-validate /usr/share/applications/org.kde.kinfocenter.desktop
test "$(stat -c %a /usr/bin/bwrap)" = 755
test -f /usr/share/color-schemes/DraculaPurple.colors
test -f /usr/share/Kvantum/Dracula-purple/Dracula-purple.kvconfig
test -f /usr/share/themes/Dracula/gtk-3.0/gtk.css
test -f /usr/share/icons/Papirus-Dark/index.theme
python3 - <<'PY'
import json
from pathlib import Path
metadata = json.loads(Path('/usr/share/plasma/look-and-feel/Dracula/metadata.json').read_text())
assert metadata['KPlugin']['Id'] == 'Dracula'
assert not metadata.get('X-KPackage-Dependencies')
PY
for package in plasma-discover-packagekit sddm firefox chromium libreoffice-core; do
    if rpm -q "$package" >/dev/null 2>&1; then
        printf 'Unexpected desktop expansion: %s\n' "$package" >&2
        exit 1
    fi
done
python3 -m venv /tmp/wolf-plasma-test-venv
/tmp/wolf-plasma-test-venv/bin/python -m pip --version
test -z "$(flatpak remotes --system --columns=name)"
test -f /var/lib/flatpak/repo/config
grep -qx 'Command=/bin/bash' /opt/wolf-plasma/Dracula.profile
test -f /usr/share/aurorae/themes/Dracula/Dracularc
grep -qx 'library=org.kde.kwin.aurorae' /usr/share/plasma/look-and-feel/Dracula/contents/defaults
grep -qx 'theme=__aurorae__svg__Dracula' /usr/share/plasma/look-and-feel/Dracula/contents/defaults
rpm -q gnupg2 pinentry-qt kwalletmanager5 kleopatra
KDE_FULL_SESSION=true pinentry --version | grep -q '^pinentry-qt '
command -v kleopatra
test ! -d /home/retro/.gnupg/private-keys-v1.d
test "$(rpm -q --qf '%{VERSION}' cluster-cut)" = 0.4.4
desktop-file-validate /etc/xdg/autostart/ClusterCut.desktop
grep -qx 'Exec=/usr/bin/clustercut --minimized' /etc/xdg/autostart/ClusterCut.desktop
desktop-file-validate /usr/share/applications/ClusterCut.desktop
grep -qx 'Exec=clustercut' /usr/share/applications/ClusterCut.desktop
test -s /usr/share/doc/wolf-plasma/clustercut/LICENSE
test -s /usr/share/doc/wolf-plasma/clustercut/source-v0.4.4.tar.gz
test ! -d /home/retro/.config/app.clustercut.clustercut
printf '%s\n' 'Image assertions passed'
