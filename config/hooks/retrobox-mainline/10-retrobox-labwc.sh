#!/bin/sh
# Runs inside the rootfs of the retrobox-mainline variant, once the user
# exists (20-user.sh) and nx-debian's packages are in.
#
# retrobox-session-labwc set nothing up when it was installed: there was no
# user yet. Reconfigured now, it reads /etc/retrobox/retrobox.ini.d
# (nxd-retrobox-mainline: labwc_start = display-manager) and puts in the polkit
# rule and the settings helper of that user, with no TTY service: LightDM
# starts the session.
#
# The CPU and GPU governors stay the kernel's: nxd-perf (the mainline layer)
# sets the performance profile, and nxd-retrobox's nxd-governor (L4T's
# "performance" and "max") is told to leave them alone. The file stays the
# administrator's: an update of nxd-retrobox keeps it.
set -eu

if dpkg-query -W -f='${db:Status-Status}' retrobox-session-labwc 2> /dev/null | grep -qx installed; then
    DEBIAN_FRONTEND=noninteractive dpkg-reconfigure retrobox-session-labwc
else
    echo "10-retrobox-labwc: warning: retrobox-session-labwc is not installed: no Retrobox session" >&2
fi

governor=/etc/default/nxd-governor
if [ -f "${governor}" ]; then
    sed -i -e 's/^NXD_GOVERNOR=.*/NXD_GOVERNOR=no/' \
        -e 's/^NXD_GPU_GOVERNOR=.*/NXD_GPU_GOVERNOR=no/' "${governor}"
fi
