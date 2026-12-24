#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd "${script_dir}/.." && pwd)"

qemu_version="${QEMU_UAE_QEMU_VERSION:-11.2.0}"
pkg_release="${QEMU_UAE_RPM_RELEASE:-1}"
dist_tag="${QEMU_UAE_RPM_DIST:-}"
work_dir="${QEMU_UAE_RPM_WORK_DIR:-${repo_dir}/build/rpm}"
output_dir="${QEMU_UAE_RPM_OUTPUT_DIR:-${repo_dir}/artifacts/rpm}"
tarball="${QEMU_UAE_TARBALL:-}"
jobs="${QEMU_UAE_JOBS:-}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Build a binary RPM package (winuae-ppc-plugin) from this repository using
packaging/winuae-ppc-plugin.spec.

Options:
  --qemu-version VER   QEMU version to build (default: ${qemu_version})
  --release REL        RPM Release number (default: ${pkg_release})
  --dist TAG           Optional RPM %%dist override (e.g. .suse_tw)
  --tarball FILE       Existing qemu-<ver>.tar.xz archive
  --work-dir DIR       rpmbuild topdir (default: ${work_dir})
  --output-dir DIR     Directory to copy built .rpm into (default: ${output_dir})
  -j, --jobs N         Build parallelism
  -h, --help           Show this help
EOF
}

die() {
    echo "error: $*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --qemu-version)
            [[ $# -ge 2 ]] || die "--qemu-version requires an argument"
            qemu_version="$2"
            shift 2
            ;;
        --release)
            [[ $# -ge 2 ]] || die "--release requires an argument"
            pkg_release="$2"
            shift 2
            ;;
        --dist)
            [[ $# -ge 2 ]] || die "--dist requires an argument"
            dist_tag="$2"
            shift 2
            ;;
        --tarball)
            [[ $# -ge 2 ]] || die "--tarball requires an argument"
            tarball="$2"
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

[[ "$(uname -s)" == "Linux" ]] || die "RPM packages can only be built on Linux"
for tool in rpmbuild rpm tar; do
    command -v "${tool}" >/dev/null 2>&1 || die "required tool not found: ${tool}"
done

case "${qemu_version}" in
    11.2.0)
        qemu_sha256_default="baae6eac4a6dbeffaff194e23f0fe7f72514480071bb2d0f0e9b70c3b4aaded5"
        ;;
    9.2.4)
        qemu_sha256_default="f3cc1c4eabfdb288218ac3e33763dbe9e276d8bc890b867a2335d58de2ddd39a"
        ;;
    *)
        qemu_sha256_default=""
        ;;
esac
qemu_sha256="${QEMU_UAE_QEMU_SHA256:-${qemu_sha256_default}}"

mkdir -p "${work_dir}"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS} "${output_dir}"
work_dir="$(cd "${work_dir}" && pwd)"
output_dir="$(cd "${output_dir}" && pwd)"

qemu_archive="qemu-${qemu_version}.tar.xz"
sources_tarball="${work_dir}/SOURCES/${qemu_archive}"
if [[ -n "${tarball}" ]]; then
    [[ -f "${tarball}" ]] || die "tarball not found: ${tarball}"
    cp "${tarball}" "${sources_tarball}"
elif [[ ! -f "${sources_tarball}" ]]; then
    qemu_url="${QEMU_UAE_QEMU_URL:-https://download.qemu.org/${qemu_archive}}"
    tmp="${sources_tarball}.tmp"
    rm -f "${tmp}"
    if command -v curl >/dev/null 2>&1; then
        curl -L --fail -o "${tmp}" "${qemu_url}"
    elif command -v wget >/dev/null 2>&1; then
        wget -O "${tmp}" "${qemu_url}"
    else
        die "curl or wget is required to download ${qemu_url}"
    fi
    mv "${tmp}" "${sources_tarball}"
fi

if [[ -n "${qemu_sha256}" ]]; then
    actual_sha="$(sha256sum "${sources_tarball}" | awk '{print $1}')"
    [[ "${actual_sha}" == "${qemu_sha256}" ]] ||
        die "SHA-256 mismatch for ${sources_tarball}: got ${actual_sha}"
fi

builder_rev="$(git -C "${repo_dir}" rev-parse --short=12 HEAD 2>/dev/null || echo "${qemu_version}")"
source_dir_name="uae-ppc-plugin-${builder_rev}"
builder_tarball="${work_dir}/SOURCES/${source_dir_name}.tar.gz"

tar -C "${repo_dir}" \
    --exclude='./.git' \
    --exclude='./build' \
    --exclude='./artifacts' \
    --transform="s,^\.,${source_dir_name}," \
    -czf "${builder_tarball}" .

cp "${script_dir}/winuae-ppc-plugin.spec" "${work_dir}/SPECS/winuae-ppc-plugin.spec"

rpmbuild_args=(
    -bb
    --define "_topdir ${work_dir}"
    --define "qemu_version ${qemu_version}"
    --define "pkg_release ${pkg_release}"
    --define "builder_rev ${builder_rev}"
    --define "source_dir ${source_dir_name}"
)
if [[ -n "${dist_tag}" ]]; then
    rpmbuild_args+=(--define "dist ${dist_tag}")
fi
if [[ -n "${jobs}" ]]; then
    rpmbuild_args+=(--define "_smp_build_ncpus ${jobs}")
fi

# Skip debuginfo subpackages in standalone/CI builds (OBS builds them itself)
# and strip qemu-uae.so explicitly since openSUSE omits brp-strip without it.
rpmbuild_args+=(
    --define "debug_package %{nil}"
    --define "strip_plugin 1"
)

rpmbuild "${rpmbuild_args[@]}" "${work_dir}/SPECS/winuae-ppc-plugin.spec"

mapfile -t rpms < <(
    find "${work_dir}/RPMS" -type f -name 'winuae-ppc-plugin-*.rpm' \
        ! -name '*-debuginfo-*' ! -name '*-debugsource-*' | sort
)
((${#rpms[@]} > 0)) || die "rpmbuild succeeded but no binary RPM was found"

for rpm_file in "${rpms[@]}"; do
    echo "=== Inspecting $(basename "${rpm_file}") ==="
    rpm -qpi "${rpm_file}"
    echo "--- Provides ---"
    provides="$(rpm -qp --provides "${rpm_file}")"
    printf '%s\n' "${provides}"
    if grep -q 'qemu-uae\.so' <<<"${provides}"; then
        die "private plugin qemu-uae.so leaked into RPM Provides"
    fi
    echo "--- Requires ---"
    rpm -qp --requires "${rpm_file}"
    echo "--- Files ---"
    files="$(rpm -qpl "${rpm_file}")"
    printf '%s\n' "${files}"
    grep -Eq '^/usr/lib(64)?/winuae/plugins/qemu-uae\.so$' <<<"${files}" ||
        die "RPM does not contain /usr/lib(64)/winuae/plugins/qemu-uae.so"
    cp "${rpm_file}" "${output_dir}/"
    echo "Wrote ${output_dir}/$(basename "${rpm_file}")"
done
