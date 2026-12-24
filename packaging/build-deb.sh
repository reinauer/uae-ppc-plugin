#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd "${script_dir}/.." && pwd)"

plugin_file=""
qemu_version="${QEMU_UAE_QEMU_VERSION:-11.2.0}"
pkg_version=""
work_dir="${QEMU_UAE_DEB_WORK_DIR:-${repo_dir}/build/deb}"
output_dir="${QEMU_UAE_DEB_OUTPUT_DIR:-${repo_dir}/artifacts/deb}"
jobs="${QEMU_UAE_JOBS:-}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Build a Debian binary package (winuae-ppc-plugin) containing qemu-uae.so
installed under /usr/lib/<multiarch>/winuae/plugins/qemu-uae.so.

Options:
  --plugin FILE        Use an already-built qemu-uae.so (skips QEMU build)
  --qemu-version VER   QEMU version when building from source (default: ${qemu_version})
  --version VER        Debian package version (default: <qemu-version>-1)
  --work-dir DIR       Staging/build directory (default: ${work_dir})
  --output-dir DIR     Directory to write .deb into (default: ${output_dir})
  -j, --jobs N         Parallel build jobs when building from source
  -h, --help           Show this help
EOF
}

die() {
    echo "error: $*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --plugin)
            [[ $# -ge 2 ]] || die "--plugin requires an argument"
            plugin_file="$2"
            shift 2
            ;;
        --qemu-version)
            [[ $# -ge 2 ]] || die "--qemu-version requires an argument"
            qemu_version="$2"
            shift 2
            ;;
        --version)
            [[ $# -ge 2 ]] || die "--version requires an argument"
            pkg_version="$2"
            shift 2
            ;;
        --work-dir)
            [[ $# -ge 2 ]] || die "--work-dir requires an argument"
            work_dir="$2"
            shift 2
            ;;
        --output-dir)
            [[ $# -ge 2 ]] || die "--output-dir requires an argument"
            output_dir="$2"
            shift 2
            ;;
        -j|--jobs)
            [[ $# -ge 2 ]] || die "$1 requires an argument"
            jobs="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1"
            ;;
    esac
done

[[ "$(uname -s)" == "Linux" ]] || die "Debian packages can only be built on Linux"
for tool in dpkg dpkg-architecture dpkg-deb dpkg-shlibdeps strip; do
    command -v "${tool}" >/dev/null 2>&1 || die "required tool not found: ${tool}"
done

if [[ -z "${pkg_version}" ]]; then
    pkg_version="${qemu_version}-1"
fi

mkdir -p "${work_dir}" "${output_dir}"
work_dir="$(cd "${work_dir}" && pwd)"
output_dir="$(cd "${output_dir}" && pwd)"

if [[ -z "${plugin_file}" ]]; then
    plugin_file="${work_dir}/qemu-uae.so"
    build_args=(
        --work-dir "${work_dir}/qemu-build"
        --output "${plugin_file}"
    )
    if [[ -n "${jobs}" ]]; then
        build_args+=(--jobs "${jobs}")
    fi
    QEMU_UAE_QEMU_VERSION="${qemu_version}" \
        "${repo_dir}/build-qemu-uae-plugin.sh" "${build_args[@]}"
else
    [[ -f "${plugin_file}" ]] || die "plugin file not found: ${plugin_file}"
    plugin_file="$(cd "$(dirname "${plugin_file}")" && pwd)/$(basename "${plugin_file}")"
fi

[[ -f "${plugin_file}" ]] || die "plugin file not found: ${plugin_file}"

arch="$(dpkg --print-architecture)"
multiarch="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
plugin_rel="usr/lib/${multiarch}/winuae/plugins"

stage_dir="${work_dir}/stage"
rm -rf "${stage_dir}"
mkdir -p \
    "${stage_dir}/DEBIAN" \
    "${stage_dir}/${plugin_rel}" \
    "${stage_dir}/usr/share/doc/winuae-ppc-plugin"

install -m 0755 "${plugin_file}" "${stage_dir}/${plugin_rel}/qemu-uae.so"
strip --strip-unneeded "${stage_dir}/${plugin_rel}/qemu-uae.so"
install -m 0644 "${repo_dir}/README.md" \
    "${stage_dir}/usr/share/doc/winuae-ppc-plugin/README.md"

cat > "${stage_dir}/usr/share/doc/winuae-ppc-plugin/copyright" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: uae-ppc-plugin
Source: https://github.com/reinauer/uae-ppc-plugin

Files: uae/*
Copyright: 2014 Frode Solheim <frode@fs-uae.net>
           2026 Stefan Reinauer <stefan.reinauer@coreboot.org>
License: LGPL-2.1+
 This library is free software; you can redistribute it and/or modify it
 under the terms of the GNU Lesser General Public License as published by
 the Free Software Foundation; either version 2.1 of the License, or (at
 your option) any later version.
 .
 On Debian systems, the complete text of the GNU Lesser General Public
 License version 2.1 can be found in /usr/share/common-licenses/LGPL-2.1.

Files: *
Copyright: QEMU contributors
License: GPL-2
 QEMU as a whole is released under the GNU General Public License,
 version 2.
 .
 On Debian systems, the complete text of the GNU General Public License
 version 2 can be found in /usr/share/common-licenses/GPL-2.
EOF

shlib_dir="${work_dir}/shlibdeps"
rm -rf "${shlib_dir}"
mkdir -p "${shlib_dir}/debian"
cat > "${shlib_dir}/debian/control" <<'EOF'
Source: winuae-ppc-plugin
Section: emulators
Priority: optional
Maintainer: Stefan Reinauer <stefan.reinauer@coreboot.org>

Package: winuae-ppc-plugin
Architecture: any
Description: QEMU-UAE PowerPC CPU plugin for WinUAE
EOF

shlib_depends="$(
    cd "${shlib_dir}"
    dpkg-shlibdeps -O "${stage_dir}/${plugin_rel}/qemu-uae.so" |
        sed -n 's/^shlibs:Depends=//p'
)"
[[ -n "${shlib_depends}" ]] || die "dpkg-shlibdeps produced empty Depends"

installed_size="$(du -sk --exclude=DEBIAN "${stage_dir}" | awk '{print $1}')"

cat > "${stage_dir}/DEBIAN/control" <<EOF
Package: winuae-ppc-plugin
Version: ${pkg_version}
Architecture: ${arch}
Section: emulators
Priority: optional
Maintainer: Stefan Reinauer <stefan.reinauer@coreboot.org>
Homepage: https://github.com/reinauer/uae-ppc-plugin
Enhances: winuae
Depends: ${shlib_depends}
Installed-Size: ${installed_size}
Description: QEMU-UAE PowerPC CPU plugin for WinUAE
 PowerPC CPU emulation plugin (qemu-uae.so) built from QEMU ${qemu_version}
 with UAE integration, PowerPC speed-ups, and CyberStorm PPC / BlizzardPPC
 6xx compatibility fixes.
 .
 Installs qemu-uae.so under /${plugin_rel}/ for WinUAE builds configured
 with external QEMU-UAE plugin support.
EOF

deb_name="winuae-ppc-plugin_${pkg_version}_${arch}.deb"
deb_path="${output_dir}/${deb_name}"
dpkg-deb --root-owner-group --build "${stage_dir}" "${deb_path}"

echo "=== Inspecting ${deb_name} ==="
dpkg-deb --field "${deb_path}" Package Version Architecture Depends Enhances
contents="$(dpkg-deb --contents "${deb_path}")"
printf '%s\n' "${contents}"
grep -Eq " \./${plugin_rel}/qemu-uae\.so$" <<<"${contents}" ||
    die "DEB does not contain /${plugin_rel}/qemu-uae.so"
echo "Wrote ${deb_path}"
