#!/usr/bin/env bash
# Builds the kernel of the mainline variant as Debian packages: the tree and
# commit of config/kernel/source.conf, the patches of config/kernel/patches,
# arm64's defconfig with config/kernel/switch.config merged over it. Every
# option of the fragment is checked after the merge: one Kconfig dropped
# (a missing dependency) stops the build instead of giving a kernel without
# it. Cross-compiles when the host is not arm64. No root needed.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "${SCRIPT_DIR}/lib/common.sh"
load_config
# shellcheck source=../config/kernel/source.conf
# shellcheck source-path=SCRIPTDIR
. "${NXD_CONFIG_DIR}/kernel/source.conf"

OUTPUT="${NXD_OUTPUT_DIR}/kernel"
SOURCE=""
JOBS="$(nproc)"
CONFIG_ONLY=0

usage() {
    cat << USAGE
Usage: nxd kernel [options]

  --output DIR     where the packages and device trees go (default: ${OUTPUT})
  --source DIR     the kernel tree: fetched there at the pinned commit when it
                   does not exist, used as it is when it does
                   (default: ${NXD_DOWNLOADS_DIR}/linux-<commit>)
  --jobs N         parallel jobs (default: ${JOBS})
  --config-only    stop after writing and checking the .config
  -h, --help       this text

Tree: ${NXD_KERNEL_GIT} at ${NXD_KERNEL_COMMIT}
Writes linux-image-*.deb, linux-headers-*.deb, the device trees
(${NXD_KERNEL_DTBS}) and the .config to the output directory.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output) OUTPUT="${2:?missing value}"; shift 2 ;;
        --source) SOURCE="${2:?missing value}"; shift 2 ;;
        --jobs) JOBS="${2:?missing value}"; shift 2 ;;
        --config-only) CONFIG_ONLY=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) die "unknown option: $1" ;;
    esac
done

SOURCE="${SOURCE:-${NXD_DOWNLOADS_DIR}/linux-${NXD_KERNEL_COMMIT:0:12}}"
BUILD="${OUTPUT}/build"

need_cmd git "install git"
need_cmd make "install make"
need_cmd flex "install flex"
need_cmd bison "install bison"
need_cmd bc "install bc"

export ARCH=arm64
if [[ "$(uname -m)" != "aarch64" ]]; then
    need_cmd aarch64-linux-gnu-gcc "install gcc-aarch64-linux-gnu"
    export CROSS_COMPILE=aarch64-linux-gnu-
fi

# fetch_tree: a shallow clone of exactly the pinned commit. The patches go on
# a clean tree, so a tree that already exists is not touched here.
fetch_tree() {
    if [[ -d "${SOURCE}/.git" ]]; then
        log "using the tree in ${SOURCE}"
        return
    fi
    log "fetching ${NXD_KERNEL_GIT} at ${NXD_KERNEL_COMMIT}"
    mkdir -p "${SOURCE}"
    git -C "${SOURCE}" init -q
    git -C "${SOURCE}" remote add origin "${NXD_KERNEL_GIT}"
    git -C "${SOURCE}" fetch -q --depth 1 origin "${NXD_KERNEL_COMMIT}"
    git -C "${SOURCE}" checkout -q --detach FETCH_HEAD
    apply_patches
}

apply_patches() {
    local patch found=0
    for patch in "${NXD_KERNEL_PATCH_DIR}"/*.patch; do
        [[ -f "${patch}" ]] || continue
        found=1
        log "applying $(basename "${patch}")"
        git -C "${SOURCE}" apply --index "${patch}" ||
            die "$(basename "${patch}") does not apply on ${NXD_KERNEL_COMMIT}"
    done
    [[ "${found}" -eq 1 ]] || log "no patches in ${NXD_KERNEL_PATCH_DIR}"
}

# check_config: every CONFIG_X=v line of the fragment must be in the .config.
check_config() {
    local line key want got bad=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" =~ ^(CONFIG_[A-Za-z0-9_]+)=(.*)$ ]] || continue
        key="${BASH_REMATCH[1]}"
        want="${BASH_REMATCH[2]}"
        got="$(sed -n "s/^${key}=//p" "${BUILD}/.config")"
        if [[ "${got}" != "${want}" ]]; then
            warn "${key}: wanted ${want}, got ${got:-unset} (a dependency is missing)"
            bad=1
        fi
    done < "${NXD_KERNEL_FRAGMENT}"
    [[ "${bad}" -eq 0 ]] || die "the fragment did not take: add the missing dependencies to $(basename "${NXD_KERNEL_FRAGMENT}")"
}

kmake() {
    make -C "${SOURCE}" O="${BUILD}" LOCALVERSION="${NXD_KERNEL_LOCALVERSION}" "$@"
}

fetch_tree
mkdir -p "${BUILD}"

log "configuring: defconfig + $(basename "${NXD_KERNEL_FRAGMENT}")"
kmake -s defconfig
"${SOURCE}/scripts/kconfig/merge_config.sh" -m -O "${BUILD}" \
    "${BUILD}/.config" "${NXD_KERNEL_FRAGMENT}" > /dev/null
kmake -s olddefconfig
check_config
cp "${BUILD}/.config" "${OUTPUT}/config"
[[ "${CONFIG_ONLY}" -eq 0 ]] || { log "config written to ${OUTPUT}/config"; exit 0; }

need_cmd dpkg-buildpackage "install dpkg-dev"
log "building with ${JOBS} jobs"
# -d: the kernel's own debian/rules needs nothing dpkg can check for.
kmake -j"${JOBS}" DPKG_FLAGS=-d bindeb-pkg
# shellcheck disable=SC2086 # a list of device trees
kmake -j"${JOBS}" ${NXD_KERNEL_DTBS}

# bindeb-pkg writes the packages next to the build directory.
find "${OUTPUT}" -maxdepth 1 -name 'linux-*.deb' -newer "${OUTPUT}/config" -print
for dtb in ${NXD_KERNEL_DTBS}; do
    cp "${BUILD}/arch/arm64/boot/dts/${dtb}" "${OUTPUT}/"
done
release="$(kmake -s kernelrelease)"
printf '%s\n' "${release}" > "${OUTPUT}/kernelrelease"
log "kernel ${release}: packages and device trees in ${OUTPUT}"
