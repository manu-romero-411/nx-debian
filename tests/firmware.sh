#!/usr/bin/env bash
# Test of the out-of-Debian firmware of nxd rootfs (config/firmware/<variant>.list):
# the file is taken from a pinned package and copied into the rootfs, and a
# wrong hash or a malformed line stops the build. mmdebstrap is a stub that
# extracts what its firmware hook would copy in.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NXD_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"
NXD="${NXD_ROOT}/nxd"

for tool in curl dpkg-deb; do
    command -v "${tool}" > /dev/null 2>&1 || { echo "skipped: no ${tool}"; exit 0; }
done

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; }
check() {
    local description="$1"
    shift
    if "$@" > /dev/null 2>&1; then ok "${description}"; else bad "${description}"; fi
}
check_not() {
    local description="$1"
    shift
    if "$@" > /dev/null 2>&1; then bad "${description}"; else ok "${description}"; fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

# A one-file package, as NVIDIA's firmware packages are.
mkdir -p "${tmp}/pkg/DEBIAN" "${tmp}/pkg/lib/firmware"
printf 'Package: fake-firmware\nVersion: 1\nArchitecture: arm64\nMaintainer: nxd <nxd@example.org>\nDescription: test\n' \
    > "${tmp}/pkg/DEBIAN/control"
printf 'xusb blob\n' > "${tmp}/pkg/lib/firmware/tegra21x_xusb_firmware"
# And a file inside a tarball of the package, as switch-bsp has its firmware.
mkdir -p "${tmp}/inner/firmware/brcm" "${tmp}/pkg/opt"
printf 'nvram\n' > "${tmp}/inner/firmware/brcm/nvram.txt"
tar -czf "${tmp}/pkg/opt/modules.tar.gz" -C "${tmp}/inner" ./firmware
dpkg-deb --build "${tmp}/pkg" "${tmp}/fw.deb" > /dev/null
SUM="$(sha256sum "${tmp}/fw.deb" | cut -d ' ' -f 1)"
TARGET="usr/lib/firmware/nvidia/tegra210b01/xusb.bin"

# The stub mmdebstrap unpacks the firmware's tarball (copy_in_root's, for /usr)
# into ROOTFS_COPY.
mkdir -p "${tmp}/bin"
cat > "${tmp}/bin/mmdebstrap" << 'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
    case "${arg}" in
        --customize-hook=tar-in\ */nxd-root-*-usr.tar\ /)
            src="${arg#--customize-hook=tar-in }"
            tar -xf "${src% /}" -C "${ROOTFS_COPY}"
            ;;
    esac
done
EOF
chmod +x "${tmp}/bin/mmdebstrap"
export PATH="${tmp}/bin:${PATH}"

CONFIG="${tmp}/config"
cp -r "${NXD_ROOT}/config" "${CONFIG}"
printf 'NXD_VARIANT_DESCRIPTION="fake"\nNXD_VARIANT_LISTS="base"\n' > "${CONFIG}/variants/fakefw.conf"
export NXD_CONFIG_DIR="${CONFIG}"
export NXD_DOWNLOADS_DIR="${tmp}/downloads"
LIST="${CONFIG}/firmware/fakefw.list"
build() {
    rm -rf "${tmp}/root" && mkdir -p "${tmp}/root"
    ROOTFS_COPY="${tmp}/root" "${NXD}" rootfs --variant fakefw --output "${tmp}/out"
}

printf '# comment\n\nfile://%s %s lib/firmware/tegra21x_xusb_firmware %s\n' "${tmp}/fw.deb" "${SUM}" "${TARGET}" > "${LIST}"
check "a pinned package builds" build
check "the file is copied to its target" cmp -s "${tmp}/root/${TARGET}" "${tmp}/pkg/lib/firmware/tegra21x_xusb_firmware"
check "the package is kept in the download cache" test -f "${NXD_DOWNLOADS_DIR}/firmware/${SUM}.deb"

NESTED="usr/lib/firmware/brcm/brcmfmac4356-pcie.txt"
printf 'file://%s %s opt/modules.tar.gz::firmware/brcm/nvram.txt %s\n' "${tmp}/fw.deb" "${SUM}" "${NESTED}" > "${LIST}"
check "a file inside a tarball of the package builds" build
check "the file inside the tarball is copied to its target" cmp -s "${tmp}/root/${NESTED}" "${tmp}/inner/firmware/brcm/nvram.txt"
printf 'file://%s %s opt/modules.tar.gz::firmware/missing %s\n' "${tmp}/fw.deb" "${SUM}" "${NESTED}" > "${LIST}"
check_not "a file the tarball lacks is refused" build

printf 'file://%s %s lib/firmware/tegra21x_xusb_firmware %s\n' "${tmp}/fw.deb" "${SUM}" "${TARGET}" > "${LIST}"
rm -f "${tmp}/fw.deb"
check "the cached package is used again" build

rm -rf "${NXD_DOWNLOADS_DIR}"
dpkg-deb --build "${tmp}/pkg" "${tmp}/fw.deb" > /dev/null
printf 'file://%s %064d lib/firmware/tegra21x_xusb_firmware %s\n' "${tmp}/fw.deb" 0 "${TARGET}" > "${LIST}"
check_not "a package with another hash is refused" build
check_not "the refused package is not cached" test -f "${NXD_DOWNLOADS_DIR}/firmware/$(printf '%064d' 0).deb"

printf 'file://%s %s lib/firmware/missing %s\n' "${tmp}/fw.deb" "${SUM}" "${TARGET}" > "${LIST}"
check_not "a member the package lacks is refused" build
printf 'file://%s %s lib/firmware/tegra21x_xusb_firmware lib/firmware/x.bin\n' "${tmp}/fw.deb" "${SUM}" > "${LIST}"
check_not "a target outside usr/ is refused" build
printf 'file://%s %s lib/firmware/tegra21x_xusb_firmware usr/../etc/x\n' "${tmp}/fw.deb" "${SUM}" > "${LIST}"
check_not "a target with .. is refused" build
printf 'file://%s lib/firmware/tegra21x_xusb_firmware %s\n' "${tmp}/fw.deb" "${TARGET}" > "${LIST}"
check_not "a line without a hash is refused" build

printf '\n%d passed, %d failed\n' "${PASS}" "${FAIL}"
[[ "${FAIL}" -eq 0 ]]
