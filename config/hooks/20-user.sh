#!/bin/sh
# Runs inside the rootfs. Creates the first user (uid 1000) when
# `nxd rootfs --user NAME` asked for one; the name and the password hash come
# in /tmp/nxd-user (name, password hash, autologin session: one per line,
# the last two may be empty), which is deleted here. Without --user the
# image has no user, and the setup of the first boot has to create it.
set -eu

spec=/tmp/nxd-user
[ -f "${spec}" ] || exit 0
name="$(sed -n 1p "${spec}")"
hash="$(sed -n 2p "${spec}")"
session="$(sed -n 3p "${spec}")"
rm -f "${spec}"

# The user's own group, unless a package made one of that name already
# (retrobox-console-settings' postinst makes the system group retrobox, the
# name of the Retrobox image's user): then that one is its group.
if getent group "${name}" > /dev/null; then
    useradd --create-home --uid 1000 --gid "${name}" --shell /bin/bash "${name}"
else
    useradd --create-home --uid 1000 --user-group --shell /bin/bash "${name}"
fi
# No hash: the account stays locked for password logins (autologin still works).
if [ -n "${hash}" ]; then
    usermod --password "${hash}" "${name}"
fi
for group in sudo adm systemd-journal audio video input render plugdev netdev bluetooth dialout; do
    if getent group "${group}" > /dev/null; then
        usermod --append --groups "${group}" "${name}"
    fi
done

# The group whose members sudo lets update the system and install packages
# without a password (retrobox-console-settings' sudoers.d/retrobox-nopasswd).
groupadd --system --force retrobox
usermod --append --groups retrobox "${name}"
# The same for nxd-update (nxd-common's sudoers.d/nxd-update and its polkit
# rule); nxd-common made the group already.
groupadd --system --force nxd
usermod --append --groups nxd "${name}"

# Straight into the session of the variant, when there is a display manager:
# lightdm takes the name of a session (X11 or Wayland), greetd the command
# that starts one.
if [ -n "${session}" ] && [ -d /etc/greetd ] && [ ! -d /etc/lightdm ]; then
    if ! command -v "${session}" > /dev/null 2>&1; then
        echo "20-user: warning: no ${session} command for greetd" >&2
    fi
    cat > /etc/greetd/config.toml << EOF
# Written by config/hooks/20-user.sh.
[terminal]
vt = 7

# At boot, the user goes straight into the session.
[initial_session]
command = "${session}"
user = "${name}"

# After a logout, a login prompt on the same terminal.
[default_session]
command = "/usr/sbin/agreety --cmd ${session}"
user = "_greetd"
EOF
elif [ -n "${session}" ] && [ -d /etc/lightdm ]; then
    if [ ! -e "/usr/share/xsessions/${session}.desktop" ] \
        && [ ! -e "/usr/share/wayland-sessions/${session}.desktop" ]; then
        echo "20-user: warning: no ${session}.desktop in /usr/share/xsessions or /usr/share/wayland-sessions" >&2
    fi
    mkdir -p /etc/lightdm/lightdm.conf.d
    cat > /etc/lightdm/lightdm.conf.d/50-nxd-autologin.conf << EOF
[Seat:*]
autologin-user=${name}
autologin-user-timeout=0
autologin-session=${session}
EOF
fi
