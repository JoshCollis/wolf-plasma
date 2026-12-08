#!/usr/bin/env bash
# Rebuild Fedora's matching KWin runtime subpackages with the nested capture patch.
set -euo pipefail

srpm=$(realpath -- "${1:?usage: $0 SOURCE_RPM OUTPUT_DIRECTORY}")
output=$(realpath -m -- "${2:?missing output directory}")
root=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT

test "$(rpm -qp --qf '%{NAME}-%{VERSION}-%{RELEASE}' "$srpm")" = kwin-6.8.3-1.fc45
rpm -i --define "_topdir $work" "$srpm"
install -m 0644 "$root/kwin-v6.8.3-pointer-capture.patch" "$work/SOURCES/"
spec="$work/SPECS/kwin.spec"
sed -i -e '/^Release:/s/$/.wolf1/' \
    -e '/^Source10:/a Patch9001: kwin-v6.8.3-pointer-capture.patch' "$spec"

rpmbuild -bb --define "_topdir $work" --define "_smp_build_ncpus ${KWIN_BUILD_JOBS:-4}" "$spec"
mkdir -p "$output"
for package in kwin kwin-common kwin-libs; do
    install -m 0644 "$work/RPMS/x86_64/$package-6.8.3-1.fc45.wolf1.x86_64.rpm" "$output/"
done
