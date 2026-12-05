#!/usr/bin/env bash
# Shared helpers for the nxd scripts. Sourced, never executed.

NXD_ROOT="${NXD_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
NXD_CONFIG_DIR="${NXD_CONFIG_DIR:-${NXD_ROOT}/config}"

log() { printf '[nxd] %s\n' "$*" >&2; }
warn() { printf '[nxd] WARNING: %s\n' "$*" >&2; }
die() {
    printf '[nxd] ERROR: %s\n' "$*" >&2
    exit 1
}

# need_cmd COMMAND HINT
need_cmd() {
    command -v "$1" > /dev/null 2>&1 || die "missing command '$1': $2"
}

# Load config/nxd.conf. Every setting there is "${NXD_X:-default}", so an
# environment variable of the same name always wins.
load_config() {
    [[ -f "${NXD_CONFIG_DIR}/nxd.conf" ]] || die "no config at ${NXD_CONFIG_DIR}/nxd.conf"
    # shellcheck source=/dev/null
    . "${NXD_CONFIG_DIR}/nxd.conf"
}

# read_list FILE: the package names of a list, one per line. '#' starts a
# comment; blank lines are ignored.
read_list() {
    local file="$1" line
    [[ -f "${file}" ]] || die "package list not found: ${file}"
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line%%#*}"
        line="${line//[[:space:]]/}"
        if [[ -n "${line}" ]]; then
            printf '%s\n' "${line}"
        fi
    done < "${file}"
}

# list_variants [--all]: the names of the variants (files of config/variants).
# Experimental variants (NXD_EXPERIMENTAL=1) are left out unless --all is
# given: `nxd build` and the CI build the others only.
list_variants() {
    local conf name
    for conf in "${NXD_CONFIG_DIR}"/variants/*.conf; do
        [[ -f "${conf}" ]] || continue
        name="$(basename "${conf}" .conf)"
        if [[ "${1:-}" != "--all" && "$(variant_setting "${name}" NXD_EXPERIMENTAL)" == 1 ]]; then
            continue
        fi
        printf '%s\n' "${name}"
    done
}

# variant_uses_l4t VARIANT: 1 when the variant is built with the L4T
# repository (the default), 0 when it sets NXD_L4T=0.
variant_uses_l4t() {
    if [[ "$(variant_setting "$1" NXD_L4T)" == 0 ]]; then
        printf '0'
    else
        printf '1'
    fi
}

# variant_lists VARIANT: the package lists of a variant, in order.
variant_lists() {
    local variant="$1" conf lists
    conf="${NXD_CONFIG_DIR}/variants/${variant}.conf"
    [[ -f "${conf}" ]] || die "unknown variant '${variant}' (known: $(list_variants --all | tr '\n' ' '))"
    lists="$(
        NXD_VARIANT_LISTS=""
        # shellcheck source=/dev/null
        . "${conf}"
        printf '%s' "${NXD_VARIANT_LISTS}"
    )"
    [[ -n "${lists}" ]] || die "variant '${variant}' sets no NXD_VARIANT_LISTS"
    printf '%s\n' "${lists}" | tr -s '[:space:]' '\n'
}

# variant_packages VARIANT: every package of a variant, once, in list order,
# without the ones its NXD_DROP_PACKAGES names (a variant that shares a list
# with another but must not have some package of it).
variant_packages() {
    local list drop
    drop="$(variant_setting "$1" NXD_DROP_PACKAGES)"
    while IFS= read -r list; do
        [[ -n "${list}" ]] || continue
        read_list "${NXD_CONFIG_DIR}/packages/${list}.list"
    done < <(variant_lists "$1") | awk '!seen[$0]++' |
        grep -vxF -f <(printf '%s\n' "${drop}" | tr -s '[:space:]' '\n') || true
}

# variant_layers VARIANT: the names under which the variant's own files are
# found, in order: config/overlay/NAME, config/firmware/NAME.list,
# config/hooks/NAME/ and packages/nxd-NAME. NXD_LAYERS in the variant's file,
# else the variant's name alone (a variant made of two others, such as
# retrobox-mainline, lists both).
variant_layers() {
    local layers
    layers="$(variant_setting "$1" NXD_LAYERS)"
    printf '%s\n' "${layers:-$1}" | tr -s '[:space:]' '\n' | sed '/^$/d'
}

# url_host URL: the host an apt "origin" pin matches ("" for file: URLs).
url_host() {
    local url="$1" host
    case "${url}" in
        file:*) host="" ;;
        *)
            host="${url#*://}"
            host="${host%%/*}"
            host="${host%%:*}"
            ;;
    esac
    printf '%s' "${host}"
}

# render_pins HOST: config/apt/l4t.pref with the repository's host filled in.
render_pins() {
    sed "s|@L4T_HOST@|$1|g" "${NXD_CONFIG_DIR}/apt/l4t.pref"
}

# key_fingerprint FILE: fingerprint of the first (primary) key of a key file.
key_fingerprint() {
    need_cmd gpg "install gnupg"
    gpg --batch --show-keys --with-colons "$1" 2> /dev/null |
        awk -F: '$1 == "fpr" { print toupper($10); exit }'
}

# verify_key FILE FINGERPRINT: abort unless the key file is the expected key.
verify_key() {
    local file="$1" expected="${2^^}" found
    [[ -f "${file}" ]] || die "key file not found: ${file}"
    found="$(key_fingerprint "${file}")"
    [[ "${found}" == "${expected}" ]] ||
        die "${file}: fingerprint ${found:-<none>} is not the expected ${expected}"
}

# l4t_source_line ARCH KEYFILE_IN_TARGET COMPONENT: the apt line of the L4T repo.
l4t_source_line() {
    printf 'deb [arch=%s signed-by=%s] %s %s %s\n' \
        "$1" "$2" "${NXD_L4T_URL}" "${NXD_L4T_SUITE}" "$3"
}

# l4t_sources_file ARCH KEYFILE_IN_TARGET COMPONENT: the L4T repository as a
# deb822 file, for the rootfs (where apt resolves the key path itself).
l4t_sources_file() {
    cat << EOF
Types: deb
URIs: ${NXD_L4T_URL}
Suites: ${NXD_L4T_SUITE}
Components: $3
Architectures: $1
Signed-By: $2
EOF
}

# Extra apt repositories (config/apt/repos/NAME.conf), added to the variants
# that name them in NXD_APT_REPOS. A repository's file sets REPO_URL,
# REPO_SUITE, REPO_COMPONENTS, REPO_KEY (a file of config/keys, kept in git
# like the L4T key), REPO_KEY_FPR, REPO_KEY_URL (where the key was taken
# from, for whoever refreshes it), REPO_LIST (the package list of what it
# brings, which `nxd spike` does not look for in Debian) and REPO_NEEDS (the
# packages of nx-debian, packages/, that those need: built and installed with
# them).

# repo_setting NAME VAR: the value of VAR in config/apt/repos/NAME.conf.
repo_setting() {
    local file="${NXD_CONFIG_DIR}/apt/repos/$1.conf"
    [[ -f "${file}" ]] || die "unknown apt repository: $1 (no ${file})"
    (
        # shellcheck source=/dev/null
        . "${file}"
        printf '%s' "${!2:-}"
    )
}

# repo_key_file NAME: the path of the repository's key in the checkout.
repo_key_file() {
    printf '%s/keys/%s' "${NXD_CONFIG_DIR}" "$(repo_setting "$1" REPO_KEY)"
}

# verify_repo_key NAME: abort unless the repository's key is there and is the
# expected one (the message says where to get it).
verify_repo_key() {
    local file
    file="$(repo_key_file "$1")"
    [[ -f "${file}" ]] ||
        die "$1: no key at ${file}; fetch it with: curl -1sLf '$(repo_setting "$1" REPO_KEY_URL)' -o '${file}'"
    verify_key "${file}" "$(repo_setting "$1" REPO_KEY_FPR)"
}

# repo_sources_file NAME ARCH: the repository as a deb822 file for the rootfs,
# with its key in /etc/apt/keyrings.
repo_sources_file() {
    cat << EOF
Types: deb
URIs: $(repo_setting "$1" REPO_URL)
Suites: $(repo_setting "$1" REPO_SUITE)
Components: $(repo_setting "$1" REPO_COMPONENTS)
Architectures: $2
Signed-By: /etc/apt/keyrings/$(repo_setting "$1" REPO_KEY)
EOF
}

# repo_pins NAME: what may come from the repository: only what Debian and the
# L4T repository do not have (it is built for Ubuntu).
repo_pins() {
    printf 'Package: *\nPin: origin "%s"\nPin-Priority: 100\n' "$(url_host "$(repo_setting "$1" REPO_URL)")"
}

# render_compat_pins: pins of the compat suite. The listed packages may be
# installed from it, everything else in it never is. Prints nothing when the
# compat suite is off.
render_compat_pins() {
    [[ -n "${NXD_COMPAT_SUITE}" ]] || return 0
    if [[ -n "${NXD_COMPAT_PACKAGES}" ]]; then
        printf 'Package: %s\nPin: release n=%s\nPin-Priority: 100\n\n' \
            "${NXD_COMPAT_PACKAGES}" "${NXD_COMPAT_SUITE}"
    fi
    printf 'Package: *\nPin: release n=%s\nPin-Priority: -1\n' "${NXD_COMPAT_SUITE}"
}

# compat_sources_file ARCH: the compat suite as a deb822 file (verified with
# the archive keyring installed in the rootfs).
compat_sources_file() {
    [[ -n "${NXD_COMPAT_SUITE}" ]] || return 0
    cat << EOF
Types: deb
URIs: ${NXD_MIRROR}
Suites: ${NXD_COMPAT_SUITE}
Components: ${NXD_COMPONENTS}
Architectures: $1
EOF
}

# variant_setting VARIANT NAME: the value of NXD_NAME set by the variant's conf
# file, empty when it does not set it.
variant_setting() {
    local file="${NXD_CONFIG_DIR}/variants/$1.conf"
    [[ -f "${file}" ]] || die "unknown variant: $1"
    (
        # shellcheck source=/dev/null
        . "${file}"
        printf '%s' "${!2:-}"
    )
}

# dpkg_excludes_file VARIANT: the dpkg.cfg.d file that keeps the variant's
# NXD_PATH_EXCLUDES out of the image (docs, man pages, kernel headers...).
# Nothing is printed when the variant excludes nothing.
dpkg_excludes_file() {
    local excludes includes pattern
    local -a patterns
    excludes="$(variant_setting "$1" NXD_PATH_EXCLUDES)"
    includes="$(variant_setting "$1" NXD_PATH_INCLUDES)"
    [[ -n "${excludes}" ]] || return 0
    printf '# Written by nxd: paths this variant does not ship.\n'
    # read -a splits on spaces without expanding the globs of the patterns.
    read -r -a patterns <<< "${excludes}"
    for pattern in "${patterns[@]}"; do
        printf 'path-exclude=%s\n' "${pattern}"
    done
    read -r -a patterns <<< "${includes}"
    for pattern in "${patterns[@]}"; do
        printf 'path-include=%s\n' "${pattern}"
    done
}

# hand_back_ownership DIR: when running as root, give DIR to the owner of the
# directory it lives in, so it can be read and written without sudo.
hand_back_ownership() {
    local dir="$1" owner
    [[ "${EUID}" -eq 0 ]] || return 0
    owner="$(stat -c '%u:%g' "$(dirname "${dir}")")"
    [[ "${owner}" == "0:0" ]] || chown -R "${owner}" "${dir}"
}
