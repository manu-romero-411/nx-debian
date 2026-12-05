#!/usr/bin/env bash
# Turns the rootfs.tar of a variant into what Hekate installs from an SD card:
# the ext4 image (label NXDEB) split in parts that fit FAT32, the boot files,
# the Hekate ini, and optionally Hekate itself. The boot files of an L4T
# variant come from the switch-bsp package; those of a mainline one
# (NXD_L4T=0) are L4S's (config/boot/mainline), the l4t-initramfs, and a
# uImage and nx-plat.dtimg made from the kernel installed in the rootfs.
# Needs root: the tree is unpacked as it is (ownership, setuid)
# and mke2fs copies it into the image.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "${SCRIPT_DIR}/lib/common.sh"
# Set in the environment (even empty), the extra command line wins over the
# variant's; otherwise the variant's wins over nxd.conf's.
CMDLINE_FROM_ENV="${NXD_KERNEL_CMDLINE_EXTRA+set}"
load_config

VARIANT="xfce"
OUTPUT="${NXD_OUTPUT_DIR}"
SIZE="${NXD_IMAGE_SIZE}"
HEKATE_ZIP=""
WITH_HEKATE=0
NO_HEKATE=0
REQUIRE_HEKATE=0
KEEP_STAGE=0
INITRAMFS=""
# Files Hekate asks for in the boot directory.
BOOT_FILES=(bl31.bin bl33.bin initramfs uImage nx-plat.dtimg)

usage() {
    cat << USAGE
Usage: sudo nxd image [options]

  --variant NAME   variant to package (default: ${VARIANT})
  --output DIR     directory given to nxd rootfs (default: ${OUTPUT})
  --size SIZE      size of the ext4 image, as mke2fs takes it (default: ${SIZE})
  --with-hekate    put Hekate in the installer: the latest release, cached in
                   ${NXD_DOWNLOADS_DIR} (by default it is not included: whoever
                   installs this already has Hekate, maybe from a hats pack
                   that updates it)
  --hekate ZIP     put this Hekate release in the installer (implies --with-hekate)
  --require-hekate with --with-hekate: fail instead of warning when Hekate
                   cannot be downloaded (implies --with-hekate)
  --no-hekate      the default: no Hekate (wins over the options above)
  --initramfs FILE mainline variants: use this initramfs (a u-boot ramdisk
                   image) instead of downloading the l4t-initramfs one
  --keep-stage     keep the unpacked tree and the staging directory
  -h, --help       this text

Writes <output>/<variant>/installer.zip and SHA256SUMS next to it. Copy the
contents of the zip to the root of the SD card and use Hekate's partition
manager (Nyx) to flash the l4t.* parts.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --variant) VARIANT="${2:?missing value}"; shift 2 ;;
        --output) OUTPUT="${2:?missing value}"; shift 2 ;;
        --size) SIZE="${2:?missing value}"; shift 2 ;;
        --hekate) HEKATE_ZIP="${2:?missing value}"; shift 2 ;;
        --with-hekate) WITH_HEKATE=1; shift ;;
        --no-hekate) NO_HEKATE=1; shift ;;
        --require-hekate) REQUIRE_HEKATE=1; shift ;;
        --initramfs) INITRAMFS="${2:?missing value}"; shift 2 ;;
        --keep-stage) KEEP_STAGE=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) die "unknown option: $1" ;;
    esac
done

USE_L4T="$(variant_uses_l4t "${VARIANT}")"
# A variant can boot from its own directory and Hekate entry.
variant_boot_name="$(variant_setting "${VARIANT}" NXD_BOOT_NAME)"
variant_boot_title="$(variant_setting "${VARIANT}" NXD_BOOT_TITLE)"
NXD_BOOT_NAME="${variant_boot_name:-${NXD_BOOT_NAME}}"
NXD_BOOT_TITLE="${variant_boot_title:-${NXD_BOOT_TITLE}}"
if [[ -z "${CMDLINE_FROM_ENV}" ]]; then
    variant_cmdline="$(variant_setting "${VARIANT}" NXD_KERNEL_CMDLINE_EXTRA)"
    NXD_KERNEL_CMDLINE_EXTRA="${variant_cmdline:-${NXD_KERNEL_CMDLINE_EXTRA}}"
fi

[[ "${EUID}" -eq 0 ]] || die "nxd image needs root (use sudo, or: sudo ./nxd container image ...)"
for tool in mke2fs e2fsck mkimage tar split zip unzip sha256sum; do
    need_cmd "${tool}" "install e2fsprogs, u-boot-tools, zip and unzip"
done
if [[ "${USE_L4T}" -eq 0 ]]; then
    need_cmd python3 "install python3"
    need_cmd gzip "install gzip"
    [[ -n "${INITRAMFS}" ]] || need_cmd curl "install curl"
elif [[ -n "${INITRAMFS}" ]]; then
    die "--initramfs is for variants without L4T: an L4T one takes switch-bsp's"
fi
[[ -z "${HEKATE_ZIP}" || -f "${HEKATE_ZIP}" ]] || die "no such file: ${HEKATE_ZIP}"
[[ -z "${INITRAMFS}" || -f "${INITRAMFS}" ]] || die "no such file: ${INITRAMFS}"

VARIANT_DIR="${OUTPUT}/${VARIANT}"
TARBALL="${VARIANT_DIR}/rootfs.tar"
[[ -f "${TARBALL}" ]] || die "no rootfs at ${TARBALL} (run: nxd rootfs --variant ${VARIANT})"

NAME="${NXD_BOOT_NAME}"
WORK="${VARIANT_DIR}/image-work"
TREE="${WORK}/tree"
STAGE="${WORK}/stage"
BOOT="${STAGE}/switchroot/${NAME}"
IMG="${WORK}/rootfs.img"

cleanup() {
    if [[ "${KEEP_STAGE}" -eq 0 ]]; then
        rm -rf "${WORK}"
    fi
    hand_back_ownership "${VARIANT_DIR}"
}
trap cleanup EXIT

rm -rf "${WORK}"
mkdir -p "${TREE}" "${BOOT}" "${STAGE}/bootloader/ini" "${STAGE}/switchroot/install"

log "unpacking ${TARBALL}..."
# Only file capabilities are kept as extended attributes: the build host's
# SELinux labels mean nothing on the Switch.
tar -C "${TREE}" --numeric-owner --same-permissions \
    --xattrs --xattrs-include='security.capability' -xf "${TARBALL}"

# The initramfs finds the root by the label that is the ini's id (rootlabel=),
# and fstab asks for the same label: keep them equal whatever NXD_BOOT_ID is.
if [[ -f "${TREE}/etc/fstab" ]]; then
    sed -i "s|^LABEL=[^[:space:]]*|LABEL=${NXD_BOOT_ID}|" "${TREE}/etc/fstab"
fi

# --- the boot files ---------------------------------------------------------
# add_cmdline TEXT_FILE ANCHOR: put NXD_KERNEL_CMDLINE_EXTRA right after ANCHOR,
# a string every boot.scr of that kind carries in its kernel command line.
add_cmdline() {
    local file="$1" anchor="$2" text
    [[ -n "${NXD_KERNEL_CMDLINE_EXTRA}" ]] || return 0
    grep -qF -- "${anchor}" "${file}" ||
        die "boot.scr has no '${anchor}' to add '${NXD_KERNEL_CMDLINE_EXTRA}' after (set NXD_KERNEL_CMDLINE_EXTRA= to skip)"
    text="$(cat "${file}")"
    printf '%s\n' "${text//"${anchor}"/"${anchor} ${NXD_KERNEL_CMDLINE_EXTRA}"}" > "${file}"
}

# The L4T boot files: all of them are in switch-bsp.
l4t_boot_files() {
    local file
    BOOTSTACK="${TREE}/opt/switchroot/bootstack"
    [[ -d "${BOOTSTACK}" ]] || die "the rootfs has no /opt/switchroot/bootstack: is switch-bsp installed?"
    for file in "${BOOT_FILES[@]}" boot.scr; do
        [[ -f "${BOOTSTACK}/${file}" ]] || die "switch-bsp does not ship ${file}"
    done
    for file in "${BOOT_FILES[@]}"; do
        cp "${BOOTSTACK}/${file}" "${BOOT}/${file}"
    done
    # boot.scr: a u-boot script image (64-byte header + 8 bytes of sizes) whose
    # text sets the kernel command line. Extra arguments go after the cgroup
    # flag, which every L4T boot.scr carries.
    tail -c +73 "${BOOTSTACK}/boot.scr" > "${WORK}/boot.txt"
    add_cmdline "${WORK}/boot.txt" "systemd.legacy_systemd_cgroup_controller=1"
}

# fetch_initramfs: the path of the l4t-initramfs, downloaded once into the
# download cache and checked against NXD_MAINLINE_INITRAMFS_SHA256.
fetch_initramfs() {
    local want="${NXD_MAINLINE_INITRAMFS_SHA256}" cache got
    cache="${NXD_DOWNLOADS_DIR}/l4t-initramfs${want:+-${want:0:12}}"
    if [[ ! -f "${cache}" ]]; then
        log "downloading the initramfs from ${NXD_MAINLINE_INITRAMFS_URL}..."
        mkdir -p "${NXD_DOWNLOADS_DIR}"
        curl -fsSL --retry 3 -o "${cache}.part" "${NXD_MAINLINE_INITRAMFS_URL}" ||
            { rm -f "${cache}.part"; die "could not download the initramfs (use --initramfs FILE)"; }
        mv "${cache}.part" "${cache}"
    fi
    got="$(sha256sum "${cache}" | cut -d ' ' -f 1)"
    if [[ -n "${want}" && "${got}" != "${want}" ]]; then
        rm -f "${cache}"
        die "the initramfs has sha256 ${got}, not ${want}: upstream rebuilt it? Check it and set NXD_MAINLINE_INITRAMFS_SHA256, or use --initramfs FILE"
    fi
    printf '%s' "${cache}"
}

# The mainline boot files: L4S's bl31, bl33 and boot.txt, the l4t-initramfs,
# and the kernel and device trees of the linux-image package in the rootfs.
mainline_boot_files() {
    local file kernels release dtb_dir entry initramfs
    local -a dtimg_args=()
    for file in bl31.bin bl33.bin boot.txt; do
        [[ -f "${NXD_MAINLINE_BOOT_DIR}/${file}" ]] || die "no ${file} in ${NXD_MAINLINE_BOOT_DIR}"
    done
    cp "${NXD_MAINLINE_BOOT_DIR}/bl31.bin" "${NXD_MAINLINE_BOOT_DIR}/bl33.bin" "${BOOT}/"

    mapfile -t kernels < <(find "${TREE}/boot" -maxdepth 1 -name 'vmlinuz-*' 2> /dev/null | sort)
    [[ ${#kernels[@]} -gt 0 ]] || die "the rootfs has no /boot/vmlinuz-*: was it built with --debs (the nxd kernel packages)?"
    [[ ${#kernels[@]} -eq 1 ]] || die "the rootfs has ${#kernels[@]} kernels, Hekate boots one: ${kernels[*]##*/}"
    release="${kernels[0]##*/vmlinuz-}"
    log "kernel ${release}"
    # The packaged kernel is Image.gz; the uImage holds it uncompressed, as
    # the one of nxd kernel does.
    if gzip -t "${kernels[0]}" 2> /dev/null; then
        gzip -dc "${kernels[0]}" > "${WORK}/Image"
    else
        cp "${kernels[0]}" "${WORK}/Image"
    fi
    mkimage -A arm64 -O linux -T kernel -C none \
        -a "${NXD_KERNEL_LOADADDR}" -e "${NXD_KERNEL_LOADADDR}" -n "nxd-${release}" \
        -d "${WORK}/Image" "${BOOT}/uImage" > /dev/null
    rm -f "${WORK}/Image"

    dtb_dir="${TREE}/usr/lib/linux-image-${release}"
    for entry in ${NXD_KERNEL_DTIMG}; do
        [[ -f "${dtb_dir}/${entry%%:*}" ]] || die "the kernel package has no ${entry%%:*}"
        dtimg_args+=("${dtb_dir}/${entry}")
    done
    python3 "${SCRIPT_DIR}/mkdtimg.py" "${BOOT}/nx-plat.dtimg" "${dtimg_args[@]}" > /dev/null

    initramfs="${INITRAMFS:-$(fetch_initramfs)}"
    cp "${initramfs}" "${BOOT}/initramfs"

    # The script's own default id is L4S's; the ini sets it anyway.
    sed "s|setenv id SWR-[A-Z]*|setenv id ${NXD_BOOT_ID}|" "${NXD_MAINLINE_BOOT_DIR}/boot.txt" > "${WORK}/boot.txt"
    add_cmdline "${WORK}/boot.txt" '"selinux=0'
}

if [[ "${USE_L4T}" -eq 1 ]]; then
    l4t_boot_files
    INI_TEMPLATE="${NXD_CONFIG_DIR}/boot/hekate.ini"
else
    # shellcheck source=../config/kernel/source.conf
    # shellcheck source-path=SCRIPTDIR
    . "${NXD_CONFIG_DIR}/kernel/source.conf"
    BOOTSTACK=""
    mainline_boot_files
    INI_TEMPLATE="${NXD_CONFIG_DIR}/boot/hekate-mainline.ini"
fi
mkimage -A arm64 -T script -C none -n boot.scr -d "${WORK}/boot.txt" "${BOOT}/boot.scr" > /dev/null

# Artwork: the repository's own (assets/), else the one of switch-bsp.
pick_asset() {
    local own="$1" fallback="$2" dest="$3"
    if [[ -f "${NXD_ROOT}/assets/${own}" ]]; then
        cp "${NXD_ROOT}/assets/${own}" "${dest}"
    elif [[ -n "${BOOTSTACK}" && -f "${BOOTSTACK}/${fallback}" ]]; then
        cp "${BOOTSTACK}/${fallback}" "${dest}"
    else
        warn "no assets/${own} (nor ${fallback} in switch-bsp): Hekate will show no ${own%%.*}"
    fi
}
pick_asset "bootlogo.bmp" "bootlogo_ubuntu.bmp" "${BOOT}/bootlogo_${NAME}.bmp"
pick_asset "icon.bmp" "icon_ubuntu_hue.bmp" "${BOOT}/icon_${NAME}.bmp"

sed -e "s|@TITLE@|${NXD_BOOT_TITLE}|g" -e "s|@NAME@|${NAME}|g" -e "s|@ID@|${NXD_BOOT_ID}|g" \
    "${INI_TEMPLATE}" > "${STAGE}/bootloader/ini/${NAME}.ini"

# --- the ext4 image ---------------------------------------------------------
if [[ -z "$(find "${TREE}/usr/lib/firmware/brcm" -name 'brcmfmac4356*' 2> /dev/null | head -n 1)" ]]; then
    warn "no brcmfmac4356 firmware in the rootfs: Wi-Fi will not work"
fi
log "creating the ${SIZE} ext4 image (label ${NXD_BOOT_ID})..."
# No orphan_file: mke2fs 1.47 (trixie) turns it on by default, and the
# e2fsprogs 1.45.6 of the switch-bsp initramfs refuses a filesystem with it
# ("unsupported feature(s): FEATURE_C12"): its fsck and its first-boot
# resize2fs would never run.
mke2fs -q -t ext4 -d "${TREE}" -L "${NXD_BOOT_ID}" -b 4096 \
    -O extents,uninit_bg,dir_index,^orphan_file -E root_owner=0:0 "${IMG}" "${SIZE}" ||
    die "mke2fs failed: the rootfs probably does not fit in ${SIZE} (try --size)"
# The image holds the tree now: free its disk before the parts are written.
if [[ "${KEEP_STAGE}" -eq 0 ]]; then
    rm -rf "${TREE}"
fi
e2fsck -fn "${IMG}" > "${WORK}/e2fsck.log" 2>&1 || {
    cat "${WORK}/e2fsck.log" >&2
    die "the filesystem image is not clean"
}

log "splitting it in parts of ${NXD_IMAGE_PART_SIZE} (FAT32 holds less than 4 GiB per file)..."
split -b "${NXD_IMAGE_PART_SIZE}" -d -a 2 "${IMG}" "${STAGE}/switchroot/install/l4t."
rm -f "${IMG}"

# --- Hekate -----------------------------------------------------------------
fetch_hekate() {
    local cache="${NXD_DOWNLOADS_DIR}/hekate_release.zip" url
    if [[ ! -f "${cache}" ]]; then
        need_cmd curl "install curl"
        # A token (the CI has one) lifts the rate limit of anonymous requests.
        local auth=()
        if [[ -n "${GITHUB_TOKEN:-}" ]]; then
            auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
        fi
        url="$(curl -fsSL "${auth[@]}" "${NXD_GITHUB_API}/repos/CTCaer/hekate/releases/latest" |
            grep 'browser_download_url.*hekate_ctcaer.*\.zip' | head -n 1 | cut -d '"' -f 4)" || true
        [[ -n "${url}" ]] || return 1
        mkdir -p "${NXD_DOWNLOADS_DIR}"
        curl -fsSL -o "${cache}" "${url}" || { rm -f "${cache}"; return 1; }
    fi
    printf '%s' "${cache}"
}

if [[ "${NO_HEKATE}" -eq 0 && ( "${WITH_HEKATE}" -eq 1 || "${REQUIRE_HEKATE}" -eq 1 || -n "${HEKATE_ZIP}" ) ]]; then
    if [[ -z "${HEKATE_ZIP}" ]]; then
        HEKATE_ZIP="$(fetch_hekate)" || {
            [[ "${REQUIRE_HEKATE}" -eq 0 ]] || die "could not download Hekate (use --hekate ZIP)"
            warn "could not download Hekate: the installer will not contain it (use --hekate ZIP)"
            HEKATE_ZIP=""
        }
    fi
    if [[ -n "${HEKATE_ZIP}" ]]; then
        log "adding Hekate from ${HEKATE_ZIP}..."
        unzip -q -o "${HEKATE_ZIP}" -d "${STAGE}"
        # Our ini wins over whatever the release ships under the same name.
        sed -e "s|@TITLE@|${NXD_BOOT_TITLE}|g" -e "s|@NAME@|${NAME}|g" -e "s|@ID@|${NXD_BOOT_ID}|g" \
            "${INI_TEMPLATE}" > "${STAGE}/bootloader/ini/${NAME}.ini"
    fi
fi

# --- the package ------------------------------------------------------------
ZIP="${VARIANT_DIR}/installer.zip"
rm -f "${ZIP}"
log "packing ${ZIP}..."
(cd "${STAGE}" && zip -q -r -1 "${ZIP}" .)
(cd "${STAGE}/switchroot/install" && sha256sum l4t.* > "${VARIANT_DIR}/SHA256SUMS")
(cd "${VARIANT_DIR}" && sha256sum installer.zip >> SHA256SUMS)

log "installer: ${ZIP}"
log "checksums: ${VARIANT_DIR}/SHA256SUMS"
