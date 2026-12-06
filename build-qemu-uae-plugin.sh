#!/usr/bin/env bash
set -euo pipefail

qemu_version="${QEMU_UAE_QEMU_VERSION:-11.1.4}"
qemu_archive="qemu-${qemu_version}.tar.xz"
qemu_url_default="https://download.qemu.org/${qemu_archive}"

case "${qemu_version}" in
    9.2.4)
        qemu_sha256_default="f3cc1c4eabfdb288218ac3e33763dbe9e276d8bc890b867a2335d58de2ddd39a"
        ;;
    11.0.1)
        qemu_sha256_default="0d235f5820278d914a3155ec27af8e4258d697ea892895570807d69c0cb8cd64"
        ;;
    11.1.3)
        qemu_sha256_default="5a8289c7940dc77d3873c81a6c29ba3afe1446fc9d36e77fa1658cdbecb84b22"
        ;;
    11.1.4)
        qemu_sha256_default="2ec793f6eb71425797906837e05f7539df2ba580810d5bcfcbb06f2dc9b07458"
        ;;
    11.2.0-rc3)
        qemu_sha256_default="cd4012189d3c678b7a6780961a581fe2eb0f9afc28cae3b971ead9d91aca0bec"
        ;;
    *)
        qemu_sha256_default=""
        ;;
esac
qemu_sha256="${QEMU_UAE_QEMU_SHA256:-${qemu_sha256_default}}"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "${qemu_version}" in
    9.2.4) patch_dir_default="${script_dir}/patches-qemu-9.2.4" ;;
    11.0.1) patch_dir_default="${script_dir}/patches-qemu-11.0.1" ;;
    11.1.3) patch_dir_default="${script_dir}/patches-qemu-11.1.3" ;;
    11.2.0-rc3) patch_dir_default="${script_dir}/patches-qemu-11.2.0-rc3" ;;
    *) patch_dir_default="${script_dir}/patches" ;;
esac
patch_dir="${QEMU_UAE_PATCH_DIR:-${patch_dir_default}}"
extra_patch_dir="${QEMU_UAE_EXTRA_PATCH_DIR:-}"
patch_file="${QEMU_UAE_PATCH:-}"
work_dir="${QEMU_UAE_WORK_DIR:-${script_dir}/build}"
qemu_url="${QEMU_UAE_QEMU_URL:-${qemu_url_default}}"
tarball="${QEMU_UAE_TARBALL:-}"
source_dir="${QEMU_UAE_SOURCE_DIR:-}"
output_plugin="${QEMU_UAE_OUTPUT_PLUGIN:-}"
output_pdb="${QEMU_UAE_OUTPUT_PDB:-}"
plugin_name="${QEMU_UAE_PLUGIN_NAME:-}"
deps_prefix="${QEMU_UAE_DEPS_PREFIX:-${WINUAE_QEMU_UAE_DEPS_PREFIX:-}}"
jobs="${QEMU_UAE_JOBS:-}"
clean=0
verify=1
configure_args=()

host_plugin_name() {
    case "$(uname -s)" in
        MINGW*|MSYS*|CLANG*|UCRT*|CYGWIN*)
            echo "qemu-uae.dll"
            ;;
        *)
            echo "qemu-uae.so"
            ;;
    esac
}

host_needs_tar_symlink_excludes() {
    case "$(uname -s)" in
        MINGW*|MSYS*|CLANG*|UCRT*|CYGWIN*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

usage() {
    cat <<EOF
Usage: $0 [options] [-- configure-arg ...]

Download QEMU ${qemu_version}, apply the QEMU-UAE patch deck, and build
qemu-uae.so or qemu-uae.dll.

Options:
  --work-dir DIR       Working directory. Default: ./build next to script.
  --source-dir DIR     Patched QEMU source directory.
  --tarball FILE       Use an existing QEMU ${qemu_version} tarball.
  --url URL            Download URL. Default: ${qemu_url_default}
  --output FILE        Copy the built plugin to FILE.
  --patch-dir DIR      Directory containing ordered *.patch files.
  -jN, -j, --jobs N    Ninja parallelism.
  --clean              Remove the source directory before extracting.
  --no-verify          Skip tarball SHA-256 verification.
  -h, --help           Show this help.

Environment:
  QEMU_UAE_PATCH       Single patch file override.
  QEMU_UAE_PATCH_DIR   Directory containing ordered *.patch files.
  QEMU_UAE_EXTRA_PATCH_DIR
                       Optional ordered *.patch directory applied after
                       QEMU_UAE_PATCH_DIR.
  QEMU_UAE_QEMU_VERSION QEMU version to download. Default: 11.1.4.
  QEMU_UAE_QEMU_SHA256 Expected QEMU archive SHA-256.
  QEMU_UAE_PLUGIN_NAME  Built plugin file name. Defaults to host suffix.
  QEMU_UAE_PDB          Generate Windows PDB symbols when supported by clang/lld.
  QEMU_UAE_OUTPUT_PDB   Output path for qemu-uae.pdb. Defaults next to the plugin.
  QEMU_UAE_DEPS_PREFIX  Prefix containing glib-2.0 and slirp pkg-config files.
  QEMU_UAE_NINJA        Ninja executable. Defaults to ninja in PATH.
  QEMU_UAE_LINUX_LTO    Set to 1 to try Linux LTO and local symbol binding.
  MACOSX_DEPLOYMENT_TARGET or WINUAE_MACOS_DEPLOYMENT_TARGET
                         macOS deployment target. Default on Darwin: 13.0.
EOF
}

die() {
    echo "error: $*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --work-dir)
            [[ $# -ge 2 ]] || die "--work-dir requires an argument"
            work_dir="$2"
            shift 2
            ;;
        --source-dir)
            [[ $# -ge 2 ]] || die "--source-dir requires an argument"
            source_dir="$2"
            shift 2
            ;;
        --tarball)
            [[ $# -ge 2 ]] || die "--tarball requires an argument"
            tarball="$2"
            shift 2
            ;;
        --url)
            [[ $# -ge 2 ]] || die "--url requires an argument"
            qemu_url="$2"
            shift 2
            ;;
        --output)
            [[ $# -ge 2 ]] || die "--output requires an argument"
            output_plugin="$2"
            shift 2
            ;;
        --patch-dir)
            [[ $# -ge 2 ]] || die "--patch-dir requires an argument"
            patch_dir="$2"
            shift 2
            ;;
        -j|--jobs)
            [[ $# -ge 2 ]] || die "$1 requires an argument"
            jobs="$2"
            shift 2
            ;;
        -j[0-9]*)
            jobs="${1#-j}"
            shift
            ;;
        --clean)
            clean=1
            shift
            ;;
        --no-verify)
            verify=0
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            configure_args=("$@")
            break
            ;;
        *)
            die "unknown option: $1"
            ;;
    esac
done

case "${QEMU_UAE_LINUX_LTO:-0}" in
    0) ;;
    1)
        [[ "$(uname -s)" == "Linux" ]] || die "QEMU_UAE_LINUX_LTO requires Linux"
        configure_args=(--enable-lto --extra-cflags=-fno-semantic-interposition
                        ${configure_args[@]+"${configure_args[@]}"})
        ;;
    *) die "QEMU_UAE_LINUX_LTO must be 0 or 1" ;;
esac

patch_files=()
if [[ -n "${patch_file}" ]]; then
    [[ -f "${patch_file}" ]] || die "patch not found: ${patch_file}"
    patch_files=("${patch_file}")
else
    [[ -d "${patch_dir}" ]] || die "patch directory not found: ${patch_dir}"
    while IFS= read -r patch; do
        patch_files+=("${patch}")
    done < <(find "${patch_dir}" -maxdepth 1 -type f -name '*.patch' | sort)
    [[ "${#patch_files[@]}" -gt 0 ]] || die "no patch files found in ${patch_dir}"
    if [[ -n "${extra_patch_dir}" ]]; then
        [[ -d "${extra_patch_dir}" ]] ||
            die "extra patch directory not found: ${extra_patch_dir}"
        while IFS= read -r patch; do
            patch_files+=("${patch}")
        done < <(find "${extra_patch_dir}" -maxdepth 1 -type f -name '*.patch' | sort)
    fi
fi

download_dir="${work_dir}/downloads"
if [[ -z "${tarball}" ]]; then
    tarball="${download_dir}/${qemu_archive}"
fi
if [[ -z "${source_dir}" ]]; then
    source_dir="${work_dir}/qemu-${qemu_version}-uae"
fi
if [[ -z "${plugin_name}" ]]; then
    plugin_name="$(host_plugin_name)"
fi
if [[ -z "${output_plugin}" ]]; then
    output_plugin="${work_dir}/${plugin_name}"
fi

if [[ -z "${jobs}" ]]; then
    if command -v sysctl >/dev/null 2>&1; then
        jobs="$(sysctl -n hw.ncpu 2>/dev/null || true)"
    fi
    if [[ -z "${jobs}" ]] && command -v nproc >/dev/null 2>&1; then
        jobs="$(nproc)"
    fi
    jobs="${jobs:-4}"
fi

if [[ -z "${deps_prefix}" && -f "${script_dir}/../winuae-macos-deps/lib/pkgconfig/slirp.pc" ]]; then
    deps_prefix="$(cd "${script_dir}/../winuae-macos-deps" && pwd)"
fi

if [[ -n "${deps_prefix}" ]]; then
    [[ -d "${deps_prefix}" ]] || die "dependency prefix does not exist: ${deps_prefix}"
    deps_prefix="$(cd "${deps_prefix}" && pwd)"
    export PATH="${deps_prefix}/bin:${PATH}"
    export PKG_CONFIG_LIBDIR="${deps_prefix}/lib/pkgconfig:${deps_prefix}/share/pkgconfig${PKG_CONFIG_LIBDIR:+:${PKG_CONFIG_LIBDIR}}"
fi

if [[ "$(uname -s)" == "Darwin" ]]; then
    export MACOSX_DEPLOYMENT_TARGET="${WINUAE_MACOS_DEPLOYMENT_TARGET:-${MACOSX_DEPLOYMENT_TARGET:-13.0}}"
fi

download_qemu() {
    if [[ -f "${tarball}" ]]; then
        return
    fi

    mkdir -p "$(dirname "${tarball}")"
    local tmp="${tarball}.tmp"
    rm -f "${tmp}"

    if command -v curl >/dev/null 2>&1; then
        curl -L --fail -o "${tmp}" "${qemu_url}"
    elif command -v wget >/dev/null 2>&1; then
        wget -O "${tmp}" "${qemu_url}"
    else
        die "curl or wget is required to download ${qemu_url}"
    fi

    mv "${tmp}" "${tarball}"
}

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        return 1
    fi
}

verify_qemu() {
    [[ "${verify}" == "1" ]] || return
    [[ -n "${qemu_sha256}" ]] || die "no SHA-256 known for QEMU ${qemu_version}; set QEMU_UAE_QEMU_SHA256 or use --no-verify"

    local actual
    actual="$(sha256_file "${tarball}")" || die "no SHA-256 tool found; use --no-verify to skip"
    [[ "${actual}" == "${qemu_sha256}" ]] || die "SHA-256 mismatch for ${tarball}"
}

extract_qemu() {
    if [[ "${clean}" == "1" ]]; then
        rm -rf "${source_dir}"
    fi
    if [[ -d "${source_dir}" ]]; then
        return
    fi

    mkdir -p "${work_dir}" "$(dirname "${source_dir}")"
    local extract_dir="${work_dir}/.extract.$$"
    rm -rf "${extract_dir}"
    mkdir -p "${extract_dir}"
    if host_needs_tar_symlink_excludes; then
        tar \
            "--exclude=qemu-${qemu_version}/roms" \
            "--exclude=qemu-${qemu_version}/tests/lcitool" \
            -xf "${tarball}" -C "${extract_dir}"
    else
        tar -xf "${tarball}" -C "${extract_dir}"
    fi
    mv "${extract_dir}/qemu-${qemu_version}" "${source_dir}"
    rm -rf "${extract_dir}"
}

apply_qemu_patch_file() {
    local patch_file="$1"
    local patch_name
    patch_name="$(basename "${patch_file}")"
    local forward_output
    local reverse_output
    forward_output="$(mktemp)"
    reverse_output="$(mktemp)"

    if (cd "${source_dir}" && patch -p1 --fuzz=0 --dry-run -f < "${patch_file}" >"${forward_output}" 2>&1); then
        rm -f "${forward_output}" "${reverse_output}"
        echo "applying ${patch_name}"
        (cd "${source_dir}" && patch -p1 --fuzz=0 -f < "${patch_file}")
    elif (cd "${source_dir}" && patch -p1 -R --fuzz=0 --dry-run -f < "${patch_file}" >"${reverse_output}" 2>&1); then
        rm -f "${forward_output}" "${reverse_output}"
        echo "${patch_name} already applied"
    else
        echo "${patch_name} forward dry-run failed:" >&2
        cat "${forward_output}" >&2
        echo "${patch_name} reverse dry-run failed:" >&2
        cat "${reverse_output}" >&2
        rm -f "${forward_output}" "${reverse_output}"
        die "${patch_name} does not apply cleanly to ${source_dir}"
    fi
}

apply_qemu_patches() {
    local patch_file
    local check_dir path i

    # Later patches can change files created by earlier ones. Check the
    # complete deck in reverse order on copies, not one patch at a time.
    mkdir -p "${work_dir}"
    check_dir="$(mktemp -d "${work_dir}/patch-check.XXXXXX")"
    while IFS= read -r path; do
        if [[ -f "${source_dir}/${path}" ]]; then
            mkdir -p "${check_dir}/$(dirname "${path}")"
            cp "${source_dir}/${path}" "${check_dir}/${path}"
        fi
    done < <(awk '/^(--- a\/|\+\+\+ b\/)/ { print substr($2, 3) }' "${patch_files[@]}" | sort -u)
    for ((i=${#patch_files[@]}-1; i>=0; i--)); do
        if ! (cd "${check_dir}" && patch -p1 -R --fuzz=0 -f < "${patch_files[i]}" >/dev/null 2>&1); then
            break
        fi
    done
    rm -rf "${check_dir}"
    if [[ "${i}" == "-1" ]]; then
        echo "QEMU-UAE patch deck already applied"
        chmod +x "${source_dir}/configure-qemu-uae"
        return
    fi

    for patch_file in "${patch_files[@]}"; do
        apply_qemu_patch_file "${patch_file}"
    done

    chmod +x "${source_dir}/configure-qemu-uae"
}

find_ninja() {
    if [[ -n "${QEMU_UAE_NINJA:-}" ]]; then
        echo "${QEMU_UAE_NINJA}"
    elif command -v ninja >/dev/null 2>&1; then
        command -v ninja
    elif command -v ninja-build >/dev/null 2>&1; then
        command -v ninja-build
    else
        return 1
    fi
}

build_qemu_uae() {
    local ninja
    ninja="$(find_ninja)" || die "ninja not found; set QEMU_UAE_NINJA"

    (
        cd "${source_dir}"
        ./configure-qemu-uae \
            --ninja="${ninja}" \
            ${configure_args[@]+"${configure_args[@]}"}
    )
    "${ninja}" -C "${source_dir}/build" -j "${jobs}" "${plugin_name}"

    [[ -f "${source_dir}/build/${plugin_name}" ]] || die "${plugin_name} was not produced"
    mkdir -p "$(dirname "${output_plugin}")"
    cp "${source_dir}/build/${plugin_name}" "${output_plugin}"

    if [[ -n "${QEMU_UAE_PDB:-}" ]]; then
        local pdb="${source_dir}/build/qemu-uae.pdb"
        [[ -f "${pdb}" ]] || die "qemu-uae.pdb was not produced"
        if [[ -z "${output_pdb}" ]]; then
            output_pdb="${output_plugin%.*}.pdb"
        fi
        mkdir -p "$(dirname "${output_pdb}")"
        cp "${pdb}" "${output_pdb}"
    fi
}

download_qemu
verify_qemu
extract_qemu
apply_qemu_patches
build_qemu_uae

echo "${output_plugin}"
