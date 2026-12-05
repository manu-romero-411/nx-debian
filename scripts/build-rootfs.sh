#!/usr/bin/env bash
# Builds the root filesystem of a variant with mmdebstrap: Debian plus the
# L4T repository, every package installed by apt (so dpkg knows all of them,
# and maintainer scripts and SUID bits are the packages' own).
#
# Output: <output dir>/<variant>/rootfs.tar (or rootfs/ with --format dir) and
# manifest.txt, the package list of the result.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "${SCRIPT_DIR}/lib/common.sh"
load_config

VARIANT="xfce"
FORMAT="tar"
DRY_RUN=0
USER_NAME=""
USER_HASH=""
NO_PASSWORD=0
NO_USER=0
NO_RELEASES=0
NO_PRELOAD=0
PRERELEASES=0
RELEASES_DIR=""
DEBS_DIR=""

usage() {
    cat << EOF
Usage: build-rootfs.sh [options]

  --variant NAME    variant to build (default: ${VARIANT}; see: nxd variants)
  --output DIR      output directory (default: ${NXD_OUTPUT_DIR})
  --format tar|dir  tarball or plain directory (default: ${FORMAT})
  --component NAME  L4T component (default: ${NXD_L4T_COMPONENT})
  --user NAME       create this user (uid 1000) in the image; the password comes
                    from --password-hash, from \$NXD_PASSWORD or from a prompt
  --password-hash H crypt(3) hash of the password (openssl passwd -6)
  --no-password     with --user: leave the account without a password
  --no-user         no user, even when the variant has a default one
  --no-releases     skip the release packages the variant installs (offline)
  --releases-dir D  use the .deb files in D instead of downloading the releases
  --prereleases     use the newest release of each package even if it is a
                    pre-release (by default, only releases that are not)
  --debs DIR        also install the .deb files in DIR (the kernel and Mesa
                    that nxd kernel and nxd mesa build, for the mainline variant)
  --no-preload      do not put in the image what the variant downloads or
                    installs at its first start (themes, bezels, shaders and
                    the emulators: big, slow, online)
  --dry-run         print the mmdebstrap command and stop
  -h, --help        this text

Needs root, or a kernel that lets mmdebstrap use user namespaces.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --variant) VARIANT="${2:?--variant needs a value}"; shift 2 ;;
        --output) NXD_OUTPUT_DIR="${2:?--output needs a value}"; shift 2 ;;
        --format) FORMAT="${2:?--format needs a value}"; shift 2 ;;
        --component) NXD_L4T_COMPONENT="${2:?--component needs a value}"; shift 2 ;;
        --user) USER_NAME="${2:?--user needs a value}"; shift 2 ;;
        --password-hash) USER_HASH="${2:?--password-hash needs a value}"; shift 2 ;;
        --no-password) NO_PASSWORD=1; shift ;;
        --no-user) NO_USER=1; shift ;;
        --no-releases) NO_RELEASES=1; shift ;;
        --releases-dir) RELEASES_DIR="${2:?--releases-dir needs a value}"; shift 2 ;;
        --prereleases) PRERELEASES=1; shift ;;
        --debs) DEBS_DIR="${2:?--debs needs a value}"; shift 2 ;;
        --no-preload) NO_PRELOAD=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

case "${FORMAT}" in
    tar | dir) ;;
    *) die "--format must be tar or dir" ;;
esac

# A variant can ship a default user (a public account of a console image):
# --user replaces it, --no-user drops it, $NXD_PASSWORD overrides its password.
if [[ -z "${USER_NAME}" && "${NO_USER}" -eq 0 ]]; then
    USER_NAME="$(variant_setting "${VARIANT}" NXD_DEFAULT_USER)"
    PASSWORD_GIVEN="${NXD_PASSWORD:-}"
    if [[ -n "${USER_NAME}" && -z "${USER_HASH}" ]]; then
        NXD_PASSWORD="${NXD_PASSWORD:-$(variant_setting "${VARIANT}" NXD_DEFAULT_PASSWORD)}"
        [[ -n "${NXD_PASSWORD}" ]] || NO_PASSWORD=1
    fi
    # A variant for people (the desktop) lets the one who builds choose the
    # account when there is a terminal to ask at; Enter keeps the default.
    # The CI has none, and gets the default.
    if [[ -n "${USER_NAME}" && -z "${USER_HASH}" && -t 0 && "$(variant_setting "${VARIANT}" NXD_PROMPT_USER)" == 1 ]]; then
        read -rp "User name [${USER_NAME}]: " answer
        USER_NAME="${answer:-${USER_NAME}}"
        if [[ -z "${PASSWORD_GIVEN}" ]]; then
            read -rsp "Password for ${USER_NAME} [Enter for the default]: " answer
            printf '\n'
            if [[ -n "${answer}" ]]; then
                read -rsp "Again: " again
                printf '\n'
                [[ "${answer}" == "${again}" ]] || die "the passwords differ"
                NXD_PASSWORD="${answer}"
                NO_PASSWORD=0
            fi
        fi
    fi
fi
if [[ -n "${USER_NAME}" ]]; then
    [[ "${USER_NAME}" =~ ^[a-z_][a-z0-9_-]{0,30}$ ]] ||
        die "--user: '${USER_NAME}' is not a valid login name"
    if [[ -z "${USER_HASH}" && "${NO_PASSWORD}" -eq 0 ]]; then
        if [[ -z "${NXD_PASSWORD:-}" && "${DRY_RUN}" -eq 0 ]]; then
            [[ -t 0 ]] || die "--user needs a password: set NXD_PASSWORD, pass --password-hash or --no-password"
            read -rsp "Password for ${USER_NAME}: " NXD_PASSWORD
            printf '\n'
            read -rsp "Again: " again
            printf '\n'
            [[ "${NXD_PASSWORD}" == "${again}" ]] || die "the passwords differ"
        fi
        if [[ "${DRY_RUN}" -eq 1 ]]; then
            USER_HASH="(hash)"
        else
            need_cmd openssl "install openssl"
            USER_HASH="$(printf '%s' "${NXD_PASSWORD}" | openssl passwd -6 -stdin)"
        fi
    fi
elif [[ -n "${USER_HASH}" || "${NO_PASSWORD}" -eq 1 ]]; then
    die "--password-hash and --no-password need --user"
fi

# A variant may build without the L4T repository (NXD_L4T=0) and ask for
# other Debian components (NXD_COMPONENTS, e.g. non-free-firmware).
USE_L4T="$(variant_uses_l4t "${VARIANT}")"
NXD_COMPONENTS="$(variant_setting "${VARIANT}" NXD_COMPONENTS)"
if [[ "${USE_L4T}" -eq 1 ]]; then
    verify_key "${NXD_L4T_KEY}" "${NXD_L4T_KEY_FPR}"
fi
# The extra apt repositories of the variant (config/apt/repos), checked as
# early as the L4T key.
read -r -a APT_REPOS <<< "$(variant_setting "${VARIANT}" NXD_APT_REPOS)"
for repo in "${APT_REPOS[@]}"; do
    verify_repo_key "${repo}"
done
# The names under which the variant's own files are (variant_layers):
# overlays, firmware lists, hooks and nx-debian's packages.
mapfile -t LAYERS < <(variant_layers "${VARIANT}")
mapfile -t PACKAGES < <(variant_packages "${VARIANT}")
[[ ${#PACKAGES[@]} -gt 0 ]] || die "variant '${VARIANT}' has no packages"

OUT_DIR="${NXD_OUTPUT_DIR}/${VARIANT}"
if [[ "${FORMAT}" == "tar" ]]; then
    TARGET="${OUT_DIR}/rootfs.tar"
else
    TARGET="${OUT_DIR}/rootfs"
fi
export NXD_MANIFEST="${OUT_DIR}/manifest.txt"

# What goes into the rootfs besides the packages: the L4T key, source and pins
# and those of the extra repositories (they stay in the image, so apt keeps
# working with every repository after the first boot), the package list and
# the hooks of config/hooks.
STAGE="${OUT_DIR}/stage"
KEY_NAME="$(basename "${NXD_L4T_KEY}")"
rm -rf "${STAGE}"
mkdir -p "${STAGE}"
if [[ "${USE_L4T}" -eq 1 ]]; then
    cp "${NXD_L4T_KEY}" "${STAGE}/${KEY_NAME}"
    {
        render_compat_pins
        printf '\n'
        render_pins "$(url_host "${NXD_L4T_URL}")"
    } > "${STAGE}/10-nxd-l4t.pref"
    # The compat suite only exists for the L4T packages' old dependencies.
    compat_sources_file "${NXD_ARCH}" > "${STAGE}/nxd-compat.sources"
    l4t_sources_file "${NXD_ARCH}" "/etc/apt/keyrings/${KEY_NAME}" "${NXD_L4T_COMPONENT}" \
        > "${STAGE}/nxd-l4t.sources"
fi
for repo in "${APT_REPOS[@]}"; do
    cp "$(repo_key_file "${repo}")" "${STAGE}/$(repo_setting "${repo}" REPO_KEY)"
    repo_sources_file "${repo}" "${NXD_ARCH}" > "${STAGE}/nxd-${repo}.sources"
    repo_pins "${repo}" > "${STAGE}/20-nxd-${repo}.pref"
done
# What the extra repositories bring (their REPO_LIST) is installed with
# nx-debian's packages, not before them: it may need one of them
# (moonlight-qt, built for Ubuntu, needs nxd-qt6-compat's names: REPO_NEEDS).
LATE=()
for repo in "${APT_REPOS[@]}"; do
    list="$(repo_setting "${repo}" REPO_LIST)"
    [[ -z "${list}" ]] || mapfile -t -O "${#LATE[@]}" LATE < <(read_list "${NXD_CONFIG_DIR}/packages/${list}.list")
done
for pkg in "${PACKAGES[@]}"; do
    printf '%s\n' "${pkg}"
done | grep -vxF -f <(printf '%s\n' "${LATE[@]}") > "${STAGE}/nxd-packages" || true
printf '%s\n' "${LATE[@]}" | sed '/^$/d' > "${STAGE}/nxd-late-packages"
dpkg_excludes_file "${VARIANT}" > "${STAGE}/nxd-excludes"
# One unit name per line, for config/hooks/30-services.sh.
variant_setting "${VARIANT}" NXD_MASK_UNITS | tr -s '[:space:]' '\n' | sed '/^$/d' > "${STAGE}/nxd-mask"
variant_setting "${VARIANT}" NXD_DISABLE_UNITS | tr -s '[:space:]' '\n' | sed '/^$/d' > "${STAGE}/nxd-disable"

# The packages of the variant that come from GitHub releases, not from apt.
# Before anything is downloaded: no point in fetching packages for a build
# that cannot run.
if [[ "${DRY_RUN}" -eq 0 ]]; then
    need_cmd mmdebstrap "apt install mmdebstrap, or run it in a container: sudo ./nxd container build"
fi
RELEASE_LIST="$(variant_setting "${VARIANT}" NXD_RELEASE_LIST)"
HAVE_DEBS=0
if [[ -n "${RELEASE_LIST}" && "${NO_RELEASES}" -eq 0 ]]; then
    HAVE_DEBS=1
    if [[ -n "${RELEASES_DIR}" ]]; then
        [[ -d "${RELEASES_DIR}" ]] || die "no such directory: ${RELEASES_DIR}"
        compgen -G "${RELEASES_DIR}/*.deb" > /dev/null || die "no .deb files in ${RELEASES_DIR}"
        mkdir -p "${STAGE}/nxd-debs"
        cp "${RELEASES_DIR}"/*.deb "${STAGE}/nxd-debs/"
        chmod 644 "${STAGE}/nxd-debs"/*.deb
    elif [[ "${DRY_RUN}" -eq 0 ]]; then
        FETCH_ARGS=()
        [[ "${PRERELEASES}" -eq 0 ]] || FETCH_ARGS+=(--prereleases)
        "${SCRIPT_DIR}/fetch-releases.sh" "${FETCH_ARGS[@]}" "${RELEASE_LIST}" "${STAGE}/nxd-debs"
    fi
fi
# Local packages (--debs): installed with the release ones. A variant can
# require some of them (NXD_REQUIRED_DEBS, package name globs).
REQUIRED_DEBS="$(variant_setting "${VARIANT}" NXD_REQUIRED_DEBS)"
if [[ -n "${DEBS_DIR}" ]]; then
    [[ -d "${DEBS_DIR}" ]] || die "no such directory: ${DEBS_DIR}"
    compgen -G "${DEBS_DIR}/*.deb" > /dev/null || die "no .deb files in ${DEBS_DIR}"
    need_cmd dpkg-deb "install dpkg"
    mkdir -p "${STAGE}/nxd-debs"
    for deb in "${DEBS_DIR}"/*.deb; do
        name="$(dpkg-deb -f "${deb}" Package)" || die "not a .deb package: ${deb}"
        # Debug symbols and headers are not wanted in the image.
        case "${name}" in
            *-dbg | *-dbgsym | linux-headers-* | linux-libc-dev) continue ;;
        esac
        cp "${deb}" "${STAGE}/nxd-debs/"
    done
    chmod 644 "${STAGE}/nxd-debs"/*.deb
    HAVE_DEBS=1
fi
if [[ -n "${REQUIRED_DEBS}" ]]; then
    read -r -a required <<< "${REQUIRED_DEBS}"
    for pattern in "${required[@]}"; do
        found=0
        for deb in "${STAGE}"/nxd-debs/*.deb; do
            [[ -f "${deb}" ]] || continue
            # shellcheck disable=SC2053 # the pattern is a glob on purpose
            if [[ "$(dpkg-deb -f "${deb}" Package)" == ${pattern} ]]; then
                found=1
                break
            fi
        done
        [[ "${found}" -eq 1 || "${DRY_RUN}" -eq 1 ]] ||
            die "variant '${VARIANT}' needs a package '${pattern}' (build it and pass --debs DIR)"
    done
fi
# Firmware from outside Debian (config/firmware/<layer>.list, for each layer of
# the variant): files taken from .deb packages at a pinned hash. One line per file:
#   URL SHA256 MEMBER TARGET
# MEMBER is the path in the package, TARGET the one in the rootfs, under usr/
# (copying a top-level lib/ in would replace the merged-/usr symlink). A file
# inside a tarball of the package is named ARCHIVE::PATH (switch-bsp keeps
# the Switch's firmware in opt/switchroot/modules.tar.gz).
for layer in "${LAYERS[@]}"; do
    FIRMWARE_LIST="${NXD_CONFIG_DIR}/firmware/${layer}.list"
    [[ -f "${FIRMWARE_LIST}" ]] || continue
    for tool in curl dpkg-deb sha256sum; do
        need_cmd "${tool}" "install curl, dpkg and coreutils"
    done
    mkdir -p "${STAGE}/nxd-firmware" "${NXD_DOWNLOADS_DIR}/firmware"
    while read -r url sum member target extra; do
        [[ -z "${url}" || "${url}" == \#* ]] && continue
        [[ -n "${target}" && -z "${extra}" && "${sum}" =~ ^[0-9a-f]{64}$ ]] ||
            die "${FIRMWARE_LIST}: want 'URL SHA256 MEMBER TARGET', got: ${url} ${sum} ${member} ${target} ${extra}"
        target="${target#/}"
        [[ "${target}" == usr/* && "${target}" != *..* ]] ||
            die "${FIRMWARE_LIST}: ${target} must be a path under usr/"
        [[ "${DRY_RUN}" -eq 1 ]] && continue
        deb="${NXD_DOWNLOADS_DIR}/firmware/${sum}.deb"
        if [[ ! -f "${deb}" ]]; then
            log "downloading ${url##*/}..."
            curl -fsSL --retry 3 -o "${deb}.part" "${url}" ||
                { rm -f "${deb}.part"; die "could not download ${url}"; }
            mv "${deb}.part" "${deb}"
        fi
        got="$(sha256sum "${deb}" | cut -d ' ' -f 1)"
        if [[ "${got}" != "${sum}" ]]; then
            rm -f "${deb}"
            die "${url##*/} has sha256 ${got}, not ${sum}"
        fi
        install -d "$(dirname "${STAGE}/nxd-firmware/${target}")"
        outer="${member%%::*}"
        dpkg-deb --fsys-tarfile "${deb}" | tar -xO "./${outer#./}" > "${STAGE}/nxd-firmware/${target}" ||
            die "${url##*/} has no ${outer}"
        if [[ "${member}" == *::* ]]; then
            inner="${member#*::}"
            mv "${STAGE}/nxd-firmware/${target}" "${STAGE}/nxd-firmware.tar"
            tar -xOf "${STAGE}/nxd-firmware.tar" "./${inner#./}" > "${STAGE}/nxd-firmware/${target}" ||
                die "${outer} in ${url##*/} has no ${inner}"
            rm -f "${STAGE}/nxd-firmware.tar"
        fi
        chmod 644 "${STAGE}/nxd-firmware/${target}"
        log "firmware: /${target} (from ${url##*/})"
    done < "${FIRMWARE_LIST}"
done
# nx-debian's own packages (packages/): nxd-common and nxd-<layer> of each
# layer that has one, built from this checkout, so the image has the files of
# the commit it is built from.
HAVE_DEBS=1
if [[ "${DRY_RUN}" -eq 0 ]]; then
    PACKAGE_ARGS=(--variant "${VARIANT}")
    for layer in "${LAYERS[@]}"; do
        [[ "${layer}" != "${VARIANT}" && -d "${NXD_ROOT}/packages/nxd-${layer}" ]] ||
            continue
        PACKAGE_ARGS+=(--with "nxd-${layer}")
    done
    # what the variant's extra repositories need of nx-debian's packages
    for repo in "${APT_REPOS[@]}"; do
        for need in $(repo_setting "${repo}" REPO_NEEDS); do
            PACKAGE_ARGS+=(--with "${need}")
        done
    done
    [[ -z "${NXD_PACKAGE_VERSION:-}" ]] || PACKAGE_ARGS+=(--version "${NXD_PACKAGE_VERSION}")
    "${SCRIPT_DIR}/build-packages.sh" "${PACKAGE_ARGS[@]}" "${STAGE}/nxd-debs"
fi
# What the variant downloads at its first start, done here instead.
PRELOAD="$(variant_setting "${VARIANT}" NXD_PRELOAD)"
if [[ -n "${PRELOAD}" && "${NO_PRELOAD}" -eq 0 ]]; then
    printf '%s\n' "${PRELOAD}" | tr -s '[:space:]' '\n' | sed '/^$/d' > "${STAGE}/nxd-preload"
fi
# The emulators the variant installs with their own installers, done here too.
EMULATORS="$(variant_setting "${VARIANT}" NXD_EMULATORS)"
if [[ -n "${EMULATORS}" && "${NO_PRELOAD}" -eq 0 ]]; then
    printf '%s\n' "${EMULATORS}" | tr -s '[:space:]' '\n' | sed '/^$/d' > "${STAGE}/nxd-emulators"
fi
if [[ -n "${USER_NAME}" ]]; then
    (umask 077; printf '%s\n%s\n%s\n' "${USER_NAME}" "${USER_HASH}" \
        "$(variant_setting "${VARIANT}" NXD_AUTOLOGIN_SESSION)" > "${STAGE}/nxd-user")
fi

# add_hooks DIR: run every DIR/*.sh inside the rootfs, in name order.
add_hooks() {
    local hook base
    for hook in "$1"/*.sh; do
        [[ -f "${hook}" ]] || continue
        base="$(basename "${hook}")"
        CMD+=(
            --customize-hook="copy-in ${hook} /tmp"
            --customize-hook="chroot \"\$1\" sh /tmp/${base}"
            --customize-hook="rm -f \"\$1/tmp/${base}\""
        )
    done
}

# copy_in_root SRC DESTDIR: copy SRC (a file or a tree) into DESTDIR of the
# rootfs, owned by root and without group or other write. copy-in keeps the
# numeric owner of the build tree, which put the builder's uid (1000, the
# console user) on system files such as the root-run nxd-perf.
ROOT_TARS=0
copy_in_root() {
    local src="$1" dest="${2#/}" tarball
    local -a transform=()
    ROOT_TARS=$((ROOT_TARS + 1))
    # Named after where it goes, so a dry run shows it.
    tarball="${dest//\//_}"
    tarball="${STAGE}/nxd-root-${ROOT_TARS}-${tarball:+${tarball}-}$(basename "${src}").tar"
    [[ -n "${dest}" ]] && transform=(--transform "flags=rh;s|^|${dest}/|")
    tar --create --file "${tarball}" --directory "$(dirname "${src}")" \
        --owner=0 --group=0 --numeric-owner --mode=go-w "${transform[@]}" \
        -- "$(basename "${src}")"
    CMD+=(--customize-hook="tar-in ${tarball} /")
}

# Two phases. mmdebstrap only bootstraps Debian (minbase plus apt and the certificates
# needed for https). The L4T repository is then added and everything is
# installed by apt *inside* the rootfs: the same apt, with the same pins, as
# the one the console will run, and no key path has to make sense on the host
# (during the bootstrap apt runs on the host side, where /etc/apt/keyrings of
# the target does not exist).
#
# The $1 in the hooks is expanded by mmdebstrap's shell (the rootfs path),
# not by this script: hence the single quotes.
# shellcheck disable=SC2016
CMD=(
    mmdebstrap
    --variant=minbase
    --architectures="${NXD_ARCH}"
    --components="${NXD_COMPONENTS}"
    --aptopt='APT::Install-Recommends "false"'
    --include="${NXD_BOOTSTRAP_PACKAGES// /,}"
    --customize-hook='mkdir -p "$1/etc/apt/keyrings" "$1/etc/apt/preferences.d" "$1/etc/apt/sources.list.d"'
)
if [[ "${USE_L4T}" -eq 1 ]]; then
    copy_in_root "${STAGE}/${KEY_NAME}" /etc/apt/keyrings
    copy_in_root "${STAGE}/10-nxd-l4t.pref" /etc/apt/preferences.d
    copy_in_root "${STAGE}/nxd-l4t.sources" /etc/apt/sources.list.d
fi
if [[ -s "${STAGE}/nxd-compat.sources" ]]; then
    copy_in_root "${STAGE}/nxd-compat.sources" /etc/apt/sources.list.d
fi
for repo in "${APT_REPOS[@]}"; do
    copy_in_root "${STAGE}/$(repo_setting "${repo}" REPO_KEY)" /etc/apt/keyrings
    copy_in_root "${STAGE}/20-nxd-${repo}.pref" /etc/apt/preferences.d
    copy_in_root "${STAGE}/nxd-${repo}.sources" /etc/apt/sources.list.d
done
if [[ -s "${STAGE}/nxd-excludes" ]]; then
    # The bootstrap (apt and the essential set) goes in before any hook can
    # write a dpkg config file, so it gets the excludes as options; the file
    # stays in the image for what is installed later with apt.
    while IFS= read -r line; do
        [[ "${line}" == path-* ]] && CMD+=("--dpkgopt=${line}")
    done < "${STAGE}/nxd-excludes"
    copy_in_root "${STAGE}/nxd-excludes" /etc/dpkg/dpkg.cfg.d
fi
# shellcheck disable=SC2016
CMD+=(
    --customize-hook="copy-in ${STAGE}/nxd-packages /tmp"
    --customize-hook='chroot "$1" apt-get update'
)
add_hooks "${NXD_CONFIG_DIR}/pre-hooks"
# shellcheck disable=SC2016
CMD+=(
    --customize-hook='chroot "$1" env DEBIAN_FRONTEND=noninteractive sh -c "apt-get install -y --no-install-recommends \$(cat /tmp/nxd-packages)"'
    --customize-hook='rm -f "$1/tmp/nxd-packages"'
)
# The files that make this image this image (hostname, fstab...):
# config/overlay/common, then config/overlay/<layer> of each layer of the
# variant that has one, copied into /. Every other file is in nx-debian's
# packages (packages/), installed below. They go in as root's: copy-in keeps
# the owner of the checkout (uid 1000, the image's user), which made /etc and
# these files the user's, and systemd's timedated and localed (root, but with
# no CAP_DAC_OVERRIDE) could not write to /etc. The directories that are
# already there (/etc...) keep their owner and mode.
for overlay in "${NXD_CONFIG_DIR}/overlay/common" "${LAYERS[@]/#/${NXD_CONFIG_DIR}/overlay/}"; do
    [[ -d "${overlay}" ]] || continue
    CMD+=(--customize-hook="tar -C $(printf '%q' "${overlay}") --owner=0 --group=0 --numeric-owner -cf - . | tar -C \"\$1\" --no-overwrite-dir -xpf -")
done
if [[ -d "${STAGE}/nxd-firmware/usr" ]]; then
    copy_in_root "${STAGE}/nxd-firmware/usr" /
fi
if [[ "${HAVE_DEBS}" -eq 1 ]]; then
    # shellcheck disable=SC2016
    CMD+=(
        --customize-hook="copy-in ${STAGE}/nxd-debs /tmp"
        --customize-hook="copy-in ${STAGE}/nxd-late-packages /tmp"
        --customize-hook='chroot "$1" env DEBIAN_FRONTEND=noninteractive sh -c "apt-get install -y --no-install-recommends /tmp/nxd-debs/*.deb \$(cat /tmp/nxd-late-packages)"'
        --customize-hook='rm -rf "$1/tmp/nxd-debs" "$1/tmp/nxd-late-packages"'
    )
fi
if [[ -s "${STAGE}/nxd-mask" ]]; then
    CMD+=(--customize-hook="copy-in ${STAGE}/nxd-mask /tmp")
fi
if [[ -s "${STAGE}/nxd-disable" ]]; then
    CMD+=(--customize-hook="copy-in ${STAGE}/nxd-disable /tmp")
fi
if [[ -s "${STAGE}/nxd-user" ]]; then
    CMD+=(--customize-hook="copy-in ${STAGE}/nxd-user /tmp")
fi
if [[ -s "${STAGE}/nxd-preload" ]]; then
    CMD+=(--customize-hook="copy-in ${STAGE}/nxd-preload /tmp")
fi
if [[ -s "${STAGE}/nxd-emulators" ]]; then
    CMD+=(--customize-hook="copy-in ${STAGE}/nxd-emulators /tmp")
fi
# The hooks of every variant, then the ones of the variant's layers
# (config/hooks/<layer>/), which run once the user and the services are set.
add_hooks "${NXD_CONFIG_DIR}/hooks"
for layer in "${LAYERS[@]}"; do
    add_hooks "${NXD_CONFIG_DIR}/hooks/${layer}"
done
# shellcheck disable=SC2016
CMD+=(
    --customize-hook='chroot "$1" dpkg-query -W -f "\${binary:Package}\t\${Version}\n" > "$NXD_MANIFEST"'
    --customize-hook='chroot "$1" apt-get clean'
    "${NXD_SUITE}"
    "${TARGET}"
    "deb ${NXD_MIRROR} ${NXD_SUITE} ${NXD_COMPONENTS}"
)

if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '%q ' "${CMD[@]}"
    printf '\n'
    exit 0
fi

rm -rf "${TARGET}"
mkdir -p "${OUT_DIR}"
if [[ "${USE_L4T}" -eq 1 ]]; then
    log "building ${VARIANT}: ${#PACKAGES[@]} packages, ${NXD_SUITE}/${NXD_ARCH} + L4T ${NXD_L4T_COMPONENT}"
else
    log "building ${VARIANT}: ${#PACKAGES[@]} packages, ${NXD_SUITE}/${NXD_ARCH} (${NXD_COMPONENTS}), no L4T"
fi
BUILD_LOG="${OUT_DIR}/build.log"
status=0
"${CMD[@]}" > >(tee "${BUILD_LOG}") 2>&1 || status=$?
wait
rm -rf "${STAGE}"
# Built as root (sudo, or a container): hand the output back to whoever owns
# the directory it lives in, so it can be read and written without sudo.
hand_back_ownership "${NXD_OUTPUT_DIR}"
if [[ "${status}" -ne 0 ]]; then
    warn "last lines of the log:"
    tail -n 25 "${BUILD_LOG}" >&2
    die "the build failed (exit ${status}); full log: ${BUILD_LOG}"
fi
log "log: ${BUILD_LOG}"
log "rootfs: ${TARGET}"
log "manifest: ${NXD_MANIFEST}"
