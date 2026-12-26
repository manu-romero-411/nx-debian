#!/bin/sh
# Runs inside the rootfs, for the retrobox variant only, once the user exists
# and the Retrobox packages are installed.
#
# Puts in the home of the user what Retrobox leaves to download by hand (the
# names are in /tmp/nxd-preload): the theme, and the packages of its content
# downloader (bezels, shaders). ROMs, BIOS and saves are not here: they are in
# the SD card (nxd-sdcard).
set -eu

list=/tmp/nxd-preload

name="$(getent passwd 1000 | cut -d: -f1 || true)"
if [ -z "${name}" ]; then
    echo "10-retrobox-data: warning: no user with uid 1000 (--no-user?): nothing preloaded" >&2
    rm -f "${list}"
    exit 0
fi
group="$(id -gn "${name}")"
home="$(getent passwd "${name}" | cut -d: -f6)"

# As the user it is for: the files end up with the right owner and in the
# directories that Retrobox really uses.
as_user() { runuser -u "${name}" -- env HOME="${home}" "$@"; }

if [ -s "${list}" ]; then
    while read -r content; do
        case "${content}" in
            es-theme-*)
                theme="${home}/.local/share/retrobox/themes/${content}"
                as_user mkdir -p "${theme}"
                wget -q -O /tmp/theme.tar.gz \
                    "https://github.com/manu-creative-411/${content}/archive/HEAD.tar.gz"
                as_user tar -xzf /tmp/theme.tar.gz -C "${theme}" --strip-components=1
                rm -f /tmp/theme.tar.gz
                ;;
            *) as_user /opt/retrobox/bin/retrobox-store install "${content}" ;;
        esac
    done < "${list}"
fi
rm -f "${list}"
chown -R "${name}:${group}" "${home}"
