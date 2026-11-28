#!/usr/bin/env bash
# End-to-end test of the overlay as a lock screen (nxd-retrobox), with a fake
# input daemon (a process the kernel calls retrobox-inputd, which counts
# SIGUSR1), a fake picom and a systemd-run stub. No root, no network.
#
#   pre hook   -> records the daemon's user and environment, and that picom ran
#   post hook  -> starts the helper in a transient unit (--unit, --uid)
#   helper     -> waits for picom, then SIGUSR1 to the daemon: exactly once
#   overlay already open (its lock held) -> nothing is sent (SIGUSR1 toggles)
#   NXD_LOCKSCREEN=no, or no daemon -> nothing is recorded
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="${ROOT}/packages/nxd-retrobox/root/usr/lib/systemd/system-sleep/nxd-lockscreen"
HELP="${ROOT}/packages/nxd-retrobox/root/usr/share/nxd/retrobox/lock-screen"

tmp="$(mktemp -d)"
trap 'kill $(jobs -p) 2> /dev/null || true; rm -rf "${tmp}"' EXIT
mkdir -p "${tmp}/bin" "${tmp}/state" "${tmp}/xdg/retrobox"
rt="${tmp}/xdg/retrobox"

fail() { echo "FAIL $1" >&2; exit 1; }
usr1() { if [ -s "${tmp}/usr1.log" ]; then wc -l < "${tmp}/usr1.log"; else echo 0; fi; }

cat > "${tmp}/bin/retrobox-inputd" << EOS
#!/bin/bash
trap 'echo usr1 >> "${tmp}/usr1.log"' USR1
echo \$\$ > "${rt}/inputd.lock"
while :; do sleep 0.1; done
EOS
printf '#!/bin/sh\nwhile :; do sleep 1; done\n' > "${tmp}/bin/picom"
cat > "${tmp}/bin/systemd-run" << EOS
#!/bin/bash
echo "\$*" > "${tmp}/run.log"
while [ "\$1" != -- ]; do shift; done; shift
"\$@" &
EOS
printf '#!/bin/sh\nexit 0\n' > "${tmp}/bin/systemctl"
chmod +x "${tmp}/bin/"*

# as Retrobox starts it: the helper finds the runtime directory in its environment
env -i PATH=/usr/bin:/bin XDG_RUNTIME_DIR="${tmp}/xdg" "${tmp}/bin/retrobox-inputd" &
env -i PATH=/usr/bin:/bin "${tmp}/bin/picom" &
picom=$!
for _ in $(seq 1 40); do [ -s "${rt}/inputd.lock" ] && break; sleep 0.1; done
for _ in $(seq 1 40); do grep -qx picom "/proc/${picom}/comm" 2> /dev/null && break; sleep 0.1; done

export PATH="${tmp}/bin:${PATH}" NXD_LOCKSCREEN_STATE_DIR="${tmp}/state" NXD_LOCKSCREEN_CONF="${tmp}/none" \
    NXD_LOCKSCREEN_HELPER="${HELP}" NXD_LOCK_SETTLE=0.2

"${HOOK}" pre
[ -e "${tmp}/state/nxd-lockscreen.picom" ] || fail "the hook did not record that picom ran"
grep -qx "$(id -u)" "${tmp}/state/nxd-lockscreen.user" || fail "the hook did not record the daemon's user"

# nxd-picom kills picom before the suspend and reopens it a second after the resume
kill -KILL "${picom}" 2> /dev/null || true
( sleep 1; env -i PATH=/usr/bin:/bin "${tmp}/bin/picom" ) &
"${HOOK}" post
grep -q -- --unit=nxd-lockscreen-resume "${tmp}/run.log" || fail "not started in a unit of its own"
grep -q -- "--uid=$(id -u)[[:space:]]" "${tmp}/run.log" || fail "not started as the daemon's user"
grep -q NXD_LOCK_PICOM=1 "${tmp}/run.log" || fail "the helper was not told to wait for picom"
[ -z "$(ls "${tmp}/state")" ] || fail "markers left behind"
for _ in $(seq 1 60); do [ "$(usr1)" -ge 1 ] && break; sleep 0.1; done
[ "$(usr1)" = 1 ] || fail "the daemon should get exactly one SIGUSR1, got $(usr1)"

# the overlay is open (its lock is held): the helper must not toggle it closed
( exec 9> "${rt}/overlay.lock"; flock -x 9; sleep 4 ) &
sleep 0.3
"${HOOK}" pre
"${HOOK}" post
sleep 2
[ "$(usr1)" = 1 ] || fail "an open overlay was toggled"

# switched off, or no daemon: nothing is recorded
echo NXD_LOCKSCREEN=no > "${tmp}/conf"
NXD_LOCKSCREEN_CONF="${tmp}/conf" "${HOOK}" pre
[ -z "$(ls "${tmp}/state")" ] || fail "recorded while turned off"
kill "$(cat "${rt}/inputd.lock")"
sleep 0.3
"${HOOK}" pre
[ -z "$(ls "${tmp}/state")" ] || fail "recorded without a daemon"
echo "lockscreen: ok"
