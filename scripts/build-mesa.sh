#!/usr/bin/env bash
# Builds the nxd-mesa package: the Mesa release of config/mesa/source.conf with
# L4S's patches, installed under its own prefix so it sits next to Debian's
# Mesa. Run it on Debian
# trixie arm64 (the CI runs it in a debian:trixie container on an arm64
# runner): the package links against the libraries of the system it is built
# on. No root needed, except to install the build dependencies.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "${SCRIPT_DIR}/lib/common.sh"
load_config
# shellcheck source=../config/mesa/source.conf
# shellcheck source-path=SCRIPTDIR
. "${NXD_CONFIG_DIR}/mesa/source.conf"

OUTPUT="${NXD_OUTPUT_DIR}/mesa"
SOURCE=""
JOBS="$(nproc)"

usage() {
    cat << USAGE
Usage: nxd mesa [options]

  --output DIR     where nxd-mesa_*.deb goes (default: ${OUTPUT})
  --source DIR     the Mesa tree: cloned and patched there when it does not
                   exist, used as it is when it does
                   (default: ${NXD_DOWNLOADS_DIR}/mesa-<tag>)
  --jobs N         parallel jobs (default: ${JOBS})
  -h, --help       this text

Mesa ${NXD_MESA_TAG} with the patches of ${NXD_MESA_PATCHES_GIT}
(${NXD_MESA_PATCHES_COMMIT:0:12}), prefix ${NXD_MESA_PREFIX}.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output) OUTPUT="${2:?missing value}"; shift 2 ;;
        --source) SOURCE="${2:?missing value}"; shift 2 ;;
        --jobs) JOBS="${2:?missing value}"; shift 2 ;;
        -h | --help) usage; exit 0 ;;
        *) die "unknown option: $1" ;;
    esac
done

SOURCE="${SOURCE:-${NXD_DOWNLOADS_DIR}/${NXD_MESA_TAG}}"
# Later steps change directory, so a relative --output must be resolved now.
OUTPUT="$(realpath -m "${OUTPUT}")"
[[ "$(dpkg --print-architecture)" == "${NXD_ARCH}" ]] ||
    die "build nxd-mesa on ${NXD_ARCH} (it links against the system's libraries)"
for cmd in git meson ninja dpkg-deb dpkg-shlibdeps; do
    need_cmd "${cmd}" "see the build dependencies in .github/workflows/mesa.yml"
done

# fetch_tree: the release at its tag, checked against the pinned commit, with
# L4S's patches applied. A tree that already exists is used as it is.
fetch_tree() {
    local patches patch found=0
    if [[ -d "${SOURCE}/.git" ]]; then
        log "using the tree in ${SOURCE}"
        return
    fi
    log "cloning ${NXD_MESA_GIT} (${NXD_MESA_TAG})"
    git clone -q --depth 1 --branch "${NXD_MESA_TAG}" "${NXD_MESA_GIT}" "${SOURCE}"
    [[ "$(git -C "${SOURCE}" rev-parse HEAD)" == "${NXD_MESA_COMMIT}" ]] ||
        die "${NXD_MESA_TAG} is not ${NXD_MESA_COMMIT}: the tag moved"

    patches="$(mktemp -d)"
    git -C "${patches}" init -q
    git -C "${patches}" fetch -q --depth 1 "${NXD_MESA_PATCHES_GIT}" "${NXD_MESA_PATCHES_COMMIT}"
    git -C "${patches}" checkout -q --detach FETCH_HEAD
    for patch in "${patches}"/0*.patch; do
        [[ -f "${patch}" ]] || continue
        found=1
        git -C "${SOURCE}" apply "${patch}" ||
            die "$(basename "${patch}") does not apply on ${NXD_MESA_TAG}"
    done
    rm -rf "${patches}"
    [[ "${found}" -eq 1 ]] || die "no patches found in ${NXD_MESA_PATCHES_GIT}"
}

fetch_tree
commit="$(git -C "${SOURCE}" rev-parse --short=12 HEAD)"
mesa_version="$(cat "${SOURCE}/VERSION")"
# Debian versions take no '-': 27.0.0-devel becomes 27.0.0~devel.
version="${mesa_version//-/\~}+l4s.${NXD_MESA_PATCHES_COMMIT:0:12}"

build="${OUTPUT}/build"
stage="${OUTPUT}/stage"
rm -rf "${build}" "${stage}"
mkdir -p "${OUTPUT}"

log "configuring Mesa ${mesa_version} (${commit})"
# shellcheck disable=SC2086 # a list of meson options
meson setup "${build}" "${SOURCE}" --prefix="${NXD_MESA_PREFIX}" --libdir=lib \
    ${NXD_MESA_MESON_OPTIONS}
ninja -C "${build}" -j"${JOBS}"
DESTDIR="${stage}" meson install -C "${build}" --no-rebuild --quiet

# Debian's Mesa stays installed: the loader must find these libraries first,
# and the Vulkan loader must know where NVK is (it only reads
# /usr/share/vulkan/icd.d).
mkdir -p "${stage}/etc/ld.so.conf.d" "${stage}/usr/share/vulkan/icd.d"
printf '%s/lib\n' "${NXD_MESA_PREFIX}" > "${stage}/etc/ld.so.conf.d/00-nxd-mesa.conf"
icd="$(find "${stage}${NXD_MESA_PREFIX}/share/vulkan/icd.d" -name 'nouveau_icd*.json' | head -n 1)"
[[ -n "${icd}" ]] || die "Mesa installed no NVK ICD file"
mv "${icd}" "${stage}/usr/share/vulkan/icd.d/nxd_nouveau_icd.json"

# The package's dependencies: the shared libraries the files link against.
fake="$(mktemp -d)"
mkdir -p "${fake}/debian"
printf 'Source: nxd-mesa\n\nPackage: nxd-mesa\nArchitecture: any\n' > "${fake}/debian/control"
mapfile -t elves < <(find "${stage}" -type f -name '*.so*')
depends="$(cd "${fake}" && dpkg-shlibdeps -O --ignore-missing-info \
    -l"${stage}${NXD_MESA_PREFIX}/lib" "${elves[@]}" 2> /dev/null |
    sed -n 's/^shlibs:Depends=//p')"
rm -rf "${fake}"

mkdir -p "${stage}/DEBIAN"
cat > "${stage}/DEBIAN/control" << CONTROL
Package: nxd-mesa
Version: ${version}
Architecture: ${NXD_ARCH}
Maintainer: nx-debian <https://github.com/manu-romero-411/nx-debian>
Depends: ${depends}
Section: libs
Priority: optional
Description: Mesa for the Tegra X1 (nouveau, tegra, NVK) for nx-debian
 Mesa ${NXD_MESA_TAG} with the patches of L4S (${NXD_MESA_PATCHES_COMMIT:0:12}), installed in
 ${NXD_MESA_PREFIX} and found before Debian's Mesa. Removing it gives
 Debian's Mesa back.
CONTROL
printf '#!/bin/sh\nset -e\nldconfig\n' > "${stage}/DEBIAN/postinst"
printf '#!/bin/sh\nset -e\nldconfig\n' > "${stage}/DEBIAN/postrm"
chmod 0755 "${stage}/DEBIAN/postinst" "${stage}/DEBIAN/postrm"

deb="${OUTPUT}/nxd-mesa_${version}_${NXD_ARCH}.deb"
dpkg-deb --root-owner-group --build "${stage}" "${deb}" > /dev/null
log "built ${deb}"
