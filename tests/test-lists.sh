#!/usr/bin/env bash
# Offline tests of the package lists, the config and the mmdebstrap command.
# No network, no root, no mmdebstrap needed.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NXD_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"
export NXD_ROOT
NXD="${NXD_ROOT}/nxd"
# shellcheck source=../scripts/lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "${NXD_ROOT}/scripts/lib/common.sh"
load_config

# Nothing here may wait for a person at a terminal.
exec < /dev/null

PASS=0
FAIL=0

ok() {
    PASS=$((PASS + 1))
    printf 'ok   %s\n' "$1"
}
bad() {
    FAIL=$((FAIL + 1))
    printf 'FAIL %s\n' "$1"
}
# check DESCRIPTION COMMAND...: passes when the command succeeds.
check() {
    local description="$1"
    shift
    if "$@" > /dev/null 2>&1; then
        ok "${description}"
    else
        bad "${description}"
    fi
}
# check_not DESCRIPTION COMMAND...: passes when the command fails.
check_not() {
    local description="$1"
    shift
    if "$@" > /dev/null 2>&1; then
        bad "${description}"
    else
        ok "${description}"
    fi
}

has_line() { grep -qxF -- "$2" <<< "$1"; }

XFCE="$("${NXD}" packages xfce)"
RETROBOX="$("${NXD}" packages retrobox)"

check "xfce has the desktop" has_line "${XFCE}" "xfce4-session"
check "xfce has the pinned Xorg" has_line "${XFCE}" "xserver-xorg-core"
check "retrobox has openbox" has_line "${RETROBOX}" "openbox"
check "retrobox has lightdm" has_line "${RETROBOX}" "lightdm"
check_not "retrobox has no XFCE" has_line "${RETROBOX}" "xfce4-session"
check "retrobox logs into Openbox" test "$(variant_setting retrobox NXD_AUTOLOGIN_SESSION)" = "openbox"
check "xfce logs into XFCE" test "$(variant_setting xfce NXD_AUTOLOGIN_SESSION)" = "xfce"
check "retrobox has a default user" test "$(variant_setting retrobox NXD_DEFAULT_USER)" = "retrobox"
check "retrobox has a default password" test "$(variant_setting retrobox NXD_DEFAULT_PASSWORD)" = "retrobox"
check "retrobox installs the retrobox releases" test "$(variant_setting retrobox NXD_RELEASE_LIST)" = "retrobox"
check "the retrobox release list names the four components" test "$(grep -c '^RetroboxProject/' "${NXD_ROOT}/config/releases/retrobox.list")" -eq 4
check "retrobox starts retrobox with Openbox" grep -qx 'retrobox &' "${NXD_ROOT}/config/overlay/retrobox/etc/skel/.config/openbox/autostart"
check "retrobox keeps ssh off" grep -q 'ssh.service' <(variant_setting retrobox NXD_DISABLE_UNITS)
check "xfce has a default user" test "$(variant_setting xfce NXD_DEFAULT_USER)" = "switch"
check "xfce keeps ssh off" grep -q 'ssh.service' <(variant_setting xfce NXD_DISABLE_UNITS)
check "xfce has no release list" test -z "$(variant_setting xfce NXD_RELEASE_LIST)"
check "the hostname is nintendo-switch" grep -qx 'nintendo-switch' "${NXD_ROOT}/config/overlay/common/etc/hostname"
check "ssh is in every variant" has_line "${RETROBOX}" "openssh-server"
check_not "xfce has no openbox" has_line "${XFCE}" "openbox"
check "both variants have the L4T BSP" has_line "${RETROBOX}" "switch-bsp"

MAINLINE="$("${NXD}" packages mainline)"
LABWC_OVERLAY="${NXD_ROOT}/config/overlay/mainline"
for pkg in labwc greetd foot wlr-randr network-manager; do
    check "mainline has ${pkg}" has_line "${MAINLINE}" "${pkg}"
done
check_not "mainline has no XFCE" has_line "${MAINLINE}" "xfce4-session"
check_not "mainline has no lightdm" has_line "${MAINLINE}" "lightdm"
check "mainline logs into labwc" test "$(variant_setting mainline NXD_AUTOLOGIN_SESSION)" = "nxd-labwc"
check "the labwc session is executable" test -x "${LABWC_OVERLAY}/usr/local/bin/nxd-labwc"
check "the labwc session renders on nouveau" grep -q '^export DRI_PRIME=platform-57000000_gpu$' "${LABWC_OVERLAY}/usr/local/bin/nxd-labwc"
check "the labwc session scans out on tegra-drm" grep -q '^export WLR_DRM_DEVICES=/dev/dri/by-path/platform-50000000.host1x-card$' "${LABWC_OVERLAY}/usr/local/bin/nxd-labwc"
check "nouveau devices get zink" grep -q '<option name="dri_driver" value="zink"/>' "${LABWC_OVERLAY}/opt/nxd-mesa/share/drirc.d/50-nxd-nouveau-zink.conf"
check_not "the session leaves NOUVEAU_USE_ZINK alone" grep -q NOUVEAU_USE_ZINK "${LABWC_OVERLAY}/usr/local/bin/nxd-labwc"
check "labwc turns the panel" grep -qx 'wlr-randr --output DSI-1 --transform 90' "${LABWC_OVERLAY}/etc/xdg/labwc/autostart"
check "the labwc menu opens nmtui" grep -q 'command="foot nmtui"' "${LABWC_OVERLAY}/etc/xdg/labwc/menu.xml"
check_not "mainline has no Xorg config" test -e "${LABWC_OVERLAY}/etc/X11"
check_not "the build copies nothing but temporary files with the builder's uid" grep -qE 'copy-in [^" ]+ /([^t]|")' "${NXD_ROOT}/scripts/build-rootfs.sh"
check "overlays go in owned by root" grep -q -- '--owner=0 --group=0 --numeric-owner --mode=go-w' "${NXD_ROOT}/scripts/build-rootfs.sh"
L2_PATCH="${NXD_ROOT}/config/kernel/patches/0008-nouveau-tegra-l2-cache.patch"
check "the GPU L2 caches system memory by default" grep -q '^+int nouveau_tegra_l2 = 1;$' "${L2_PATCH}"
check "coherent buffers stay volatile" grep -q 'mem->coherent' "${L2_PATCH}"
DFLL_PATCH="${NXD_ROOT}/config/kernel/patches/0009-tegra-dfll-keep-running-on-resume.patch"
check "the DFLL resume leaves a running DFLL alone" grep -q 'DFLL_CTRL_MODE_MASK) == td->mode - 1' "${DFLL_PATCH}"
JACK_PATCH="${NXD_ROOT}/config/kernel/patches/0010-tegra-audio-graph-headset-jack.patch"
check "the Lite detects the jack on PV6" grep -q 'nvidia,hp-det-gpios = <&gpio TEGRA_GPIO(V, 6) GPIO_ACTIVE_HIGH>;' "${NXD_ROOT}/config/kernel/patches/0011-vali-headphone-detect.patch"
check "the sound card gives the codec a jack" grep -q 'snd_soc_component_set_jack(component, &priv->jack, jack_data)' "${JACK_PATCH}"
check "suspend is to idle" grep -qx 'MemorySleepMode=s2idle' "${LABWC_OVERLAY}/etc/systemd/sleep.conf.d/nxd-sleep.conf"
check "the Wi-Fi sleep hook is executable" test -x "${LABWC_OVERLAY}/usr/lib/systemd/system-sleep/nxd-wifi"
check "the Wi-Fi sleep hook unloads brcmfmac" grep -q 'modprobe -r brcmfmac' "${LABWC_OVERLAY}/usr/lib/systemd/system-sleep/nxd-wifi"
check "labwc renders on the nouveau render node" grep -q '^export WLR_RENDER_DRM_DEVICE=/dev/dri/by-path/platform-57000000.gpu-render$' "${LABWC_OVERLAY}/usr/local/bin/nxd-labwc"
UCM_DIR="${LABWC_OVERLAY}/usr/share/alsa/ucm2"
check "the headphones follow the jack" grep -q 'JackControl "Headphone Jack"' "${UCM_DIR}/Tegra/nintendo-switch/HiFi.conf"
check "the headset mic follows the jack" grep -q 'JackControl "Headset Mic Jack"' "${UCM_DIR}/Tegra/nintendo-switch/HiFi.conf"
check "the tegra-ape card has a UCM profile" grep -q 'File "/Tegra/nintendo-switch/HiFi.conf"' "${UCM_DIR}/conf.d/tegra-ape/tegra-ape.conf"
check "the UCM profile routes ADMAIF1 to I2S1" grep -q "cset \"name='I2S1 Mux' ADMAIF1\"" "${UCM_DIR}/Tegra/nintendo-switch/HiFi.conf"
check "mainline has python3 for nxd-perf" has_line "${MAINLINE}" "python3"
check "nxd-perf is executable" test -x "${LABWC_OVERLAY}/usr/local/bin/nxd-perf"
check "the mainline hook enables nxd-perf" grep -qx 'systemctl enable nxd-perf.service' "${NXD_ROOT}/config/hooks/mainline/10-nxd-perf.sh"
check "nxd-perf.service runs the daemon" grep -qx 'ExecStart=/usr/local/bin/nxd-perf daemon' "${LABWC_OVERLAY}/etc/systemd/system/nxd-perf.service"
check "polkit lets the console user run nxd-perf" grep -q 'exec.path">/usr/local/bin/nxd-perf<' "${LABWC_OVERLAY}/usr/share/polkit-1/actions/org.nxdebian.perf.policy"
check "the labwc menu switches profiles" grep -q 'pkexec /usr/local/bin/nxd-perf set gobrrr' "${LABWC_OVERLAY}/etc/xdg/labwc/menu.xml"
check "the default profile is stock" grep -qx "default = stock" "${LABWC_OVERLAY}/usr/local/share/nxd-perf/nxd-perf.conf"
check_not "no model overrides the default" grep -qx "default = .*" <(sed -n "/^\\[model:/,\$p" "${LABWC_OVERLAY}/usr/local/share/nxd-perf/nxd-perf.conf")

duplicates="$(sort <<< "${XFCE}" | uniq -d)"
if [[ -z "${duplicates}" ]]; then
    ok "xfce has no duplicate packages"
else
    bad "xfce has duplicates: ${duplicates}"
fi

# Every package of a list is a plain name.
bad_names="$(grep -vE '^[a-z0-9][a-z0-9+.-]*$' <<< "${XFCE}${RETROBOX:+$'\n'}${RETROBOX}" || true)"
if [[ -z "${bad_names}" ]]; then
    ok "package names are plain"
else
    bad "odd package names: ${bad_names}"
fi

# read_list: comments and blank lines
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT
printf 'a\n# comment\n\n  b  # trailing\nc' > "${tmp}/t.list"
if [[ "$(read_list "${tmp}/t.list" | tr '\n' ' ')" == "a b c " ]]; then
    ok "read_list skips comments and blanks"
else
    bad "read_list skips comments and blanks"
fi

# The pinned key matches its fingerprint, and a wrong one is refused.
check "L4T key matches its fingerprint" verify_key "${NXD_L4T_KEY}" "${NXD_L4T_KEY_FPR}"
check_not "a wrong fingerprint is refused" \
    bash -c ". '${NXD_ROOT}/scripts/lib/common.sh'; verify_key '${NXD_L4T_KEY}' 0000000000000000000000000000000000000000"

# Pins carry the repository's host.
check "pins name the L4T host" \
    grep -q 'Pin: origin "theofficialgman.github.io"' <(render_pins "$(url_host "${NXD_L4T_URL}")")
check "file: URLs pin the empty origin" \
    grep -q 'Pin: origin ""' <(render_pins "$(url_host file:///tmp/repo)")

# The compat suite
check "compat pins allow the listed packages" \
    grep -q -A2 '^Package: libpcre3$' <(render_compat_pins)
check "compat pins never pick anything else" \
    grep -q 'Pin-Priority: -1' <(render_compat_pins)
check "compat source file names the suite" \
    grep -q 'Suites: bookworm' <(compat_sources_file arm64)
check "compat off prints nothing" \
    test -z "$(NXD_COMPAT_SUITE="" render_compat_pins)$(NXD_COMPAT_SUITE="" compat_sources_file arm64)"
check "joystick is pinned to L4T" grep -q 'xserver-xorg-input-joystick' "${NXD_CONFIG_DIR}/apt/l4t.pref"

# The rootfs report, on a hand-made tarball
mkdir -p "${tmp}/fake/var/lib/dpkg" "${tmp}/fake/etc" "${tmp}/out/xfce"
printf 'Package: heavy\nStatus: install ok installed\nInstalled-Size: 2048\nDepends: lib (>= 1)\n\nPackage: lib\nStatus: install ok installed\nInstalled-Size: 10\n\nPackage: xserver-xorg-core\nStatus: install ok installed\nInstalled-Size: 1\nDepends: heavy\n' \
    > "${tmp}/fake/var/lib/dpkg/status"
mkdir -p "${tmp}/fake/usr/lib/modules/4.9.140-l4t"
# shellcheck disable=SC2016
printf 'root:!:1:0:99999:7:::\nmanu:%s:1:0:99999:7:::\n' '$6$x' > "${tmp}/fake/etc/shadow"
printf 'root:x:0:0:root:/root:/bin/bash\nmanu:x:1000:1000::/home/manu:/bin/bash\n' > "${tmp}/fake/etc/passwd"
: > "${tmp}/fake/etc/machine-id"
tar -C "${tmp}/fake" -cf "${tmp}/out/xfce/rootfs.tar" .
REPORT="$("${NXD}" inspect --variant xfce --output "${tmp}/out" --why lib)"
check "report lists the heaviest package" grep -q '2.0 MiB  heavy' <<< "${REPORT}"
check "report explains who pulls a package in" grep -q 'lib (pulled in): heavy' <<< "${REPORT}"
check "report sees the empty machine-id" grep -q 'machine-id empty: True' <<< "${REPORT}"
check "report names the chain that brought a package in" grep -q 'lib <- heavy <- xserver-xorg-core' <<< "${REPORT}"
check "report reads the kernel version" grep -q 'kernel versions: 4.9.140-l4t' <<< "${REPORT}"
check "report shows the password state" grep -q 'root uid=0 .*(locked)' <<< "${REPORT}"
check "report sees a set password" grep -q 'manu uid=1000 .*(password set)' <<< "${REPORT}"
chmod 555 "${tmp}/out/xfce"
check "report survives an unwritable output dir" "${NXD}" inspect --variant xfce --output "${tmp}/out"
chmod 755 "${tmp}/out/xfce"
check_not "report refuses a missing rootfs" "${NXD}" inspect --variant retrobox --output "${tmp}/out"

# The mmdebstrap command
DRY="$("${NXD}" rootfs --variant retrobox --dry-run --output "${tmp}/out")"
check "dry run builds a minbase" grep -q -- '--variant=minbase' <<< "${DRY}"
check "dry run targets arm64" grep -q -- '--architectures=arm64' <<< "${DRY}"
check "dry run skips Recommends" grep -q 'Install-Recommends' <<< "${DRY}"
check "dry run installs the L4T source and its key" \
    grep -q 'nxd-l4t.sources' <<< "${DRY}"
check "dry run installs the L4T key" grep -q 'theofficialgman-L4T.asc' <<< "${DRY}"
check "L4T source file has the key and the component" \
    grep -q 'Signed-By: /etc/apt/keyrings/k.asc' <(l4t_sources_file arm64 /etc/apt/keyrings/k.asc noble)
check "L4T source file honours the component" \
    grep -q 'Components: jammy' <(l4t_sources_file arm64 /etc/apt/keyrings/k.asc jammy)
check "dry run runs the hooks" grep -q '10-machine-id.sh' <<< "${DRY}"
check "retrobox does not ship docs or kernel headers" grep -q 'dpkg.cfg.d' <<< "${DRY}"
check "dpkg excludes list the headers" grep -q 'path-exclude=/usr/src/linux-headers-\*' <(dpkg_excludes_file retrobox)
check "retrobox masks the apt timers" grep -q 'apt-daily.timer' <(variant_setting retrobox NXD_MASK_UNITS)
check "retrobox keeps NetworkManager" test -z "$(variant_setting retrobox NXD_MASK_UNITS | grep -i 'networkmanager\|bluetooth\|pulse' || true)"
check "dpkg excludes are not expanded as globs" test "$(dpkg_excludes_file retrobox | wc -l)" -le 8
check "dpkg excludes keep the copyright files" grep -q 'path-include=/usr/share/doc/\*/copyright' <(dpkg_excludes_file retrobox)
check "xfce has no dpkg excludes" test -z "$(dpkg_excludes_file xfce)"
check "a user is staged by --user" grep -q 'nxd-user' <("${NXD}" rootfs --variant xfce --user manu --no-password --dry-run --output "${tmp}/out")
check_not "a bad login name is refused" "${NXD}" rootfs --variant xfce --user 'Bad Name' --no-password --dry-run --output "${tmp}/out"
check_not "--no-password needs a user" "${NXD}" rootfs --variant xfce --no-user --no-password --dry-run --output "${tmp}/out"
check "retrobox dry run needs no prompt for its user" "${NXD}" rootfs --variant retrobox --dry-run --output "${tmp}/out" < /dev/null
check_not "an empty --releases-dir is refused" "${NXD}" rootfs --variant retrobox --dry-run --releases-dir "${tmp}" --output "${tmp}/out"
check "retrobox has no gamepad-as-mouse packages" test -z "$(grep -E 'joystick' <<< "${RETROBOX}" || true)"
check "xfce has the gamepad-as-mouse packages" has_line "${XFCE}" "switch-joystick-mouse"
check "xfce has the joystick driver" has_line "${XFCE}" "xserver-xorg-input-joystick"
check "retrobox drops the joystick Xorg config whatever package brings it" \
    grep -q 'path-exclude=/usr/share/X11/xorg.conf.d/\*joystick\*.conf' <(dpkg_excludes_file retrobox)
check "retrobox keeps its data in /retrobox" grep -qx 'data_dir = /retrobox' \
    "${NXD_ROOT}/config/overlay/retrobox/etc/retrobox/retrobox.ini.d/50-nxd.ini"
check "retrobox preloads the theme, the bezels and the shaders" \
    test "$(variant_setting retrobox NXD_PRELOAD)" = "theme bezels shaders"
check "retrobox runs in console mode" grep -qx 'console_mode = true' \
    "${NXD_ROOT}/config/overlay/retrobox/etc/retrobox/retrobox.ini.d/50-nxd.ini"
# shellcheck disable=SC2016
check "console_mode is in the [core] section" \
    awk '/^\[/{section=$0} /^console_mode = true/{found=(section=="[core]")} END{exit !found}' \
    "${NXD_ROOT}/config/overlay/retrobox/etc/retrobox/retrobox.ini.d/50-nxd.ini"
check "the data dir is still in [paths]" bash -c "awk '/^\\[/{s=\$0} /^data_dir = \\/retrobox/{f=(s==\"[paths]\")} END{exit !f}' '${NXD_ROOT}/config/overlay/retrobox/etc/retrobox/retrobox.ini.d/50-nxd.ini'"
check "retrobox confirms with the east button, as Nintendo pads do" grep -q 'name="InvertButtons" value="true"' \
    "${NXD_ROOT}/config/overlay/retrobox/etc/skel/.config/retrobox/frontend/.emulationstation/es_settings.cfg"
ESIN="${NXD_ROOT}/config/overlay/retrobox/etc/skel/.config/retrobox/frontend/.emulationstation/es_input.cfg"
check "retrobox ships a configured keyboard, so ES never asks for one" grep -q 'deviceName="Keyboard" deviceGUID="-1"' "${ESIN}"
check "retrobox ships the Switch Lite pad with Home as the hotkey" \
    grep -q 'deviceGUID="06004c277e05000023f1000000000000"' "${ESIN}"
check "the pad has its hotkey" grep -q 'name="hotkey" type="button" id="11"' "${ESIN}"
OBRC="${NXD_ROOT}/config/overlay/retrobox/etc/skel/.config/openbox/rc.xml"
for key in XF86AudioRaiseVolume XF86AudioLowerVolume XF86AudioMute XF86PowerOff; do
    check "Openbox takes ${key}" grep -q "keybind key=\"${key}\"" "${OBRC}"
done
check "the volume script is executable" test -x "${NXD_ROOT}/config/overlay/retrobox/usr/local/bin/nxd-volume"
check "the power button suspends the console" grep -qx 'HandlePowerKey=suspend' \
    "${NXD_ROOT}/config/overlay/retrobox/etc/systemd/logind.conf.d/10-nxd-power.conf"
check "the retrobox data hook is executable" test -x "${NXD_ROOT}/config/hooks/retrobox/10-retrobox-data.sh"
check "lightdm starts X without asking logind" \
    grep -qx 'logind-check-graphical=false' "${NXD_ROOT}/config/overlay/common/etc/lightdm/lightdm.conf.d/10-nxd-seat.conf"
# shellcheck disable=SC2016
check "that option is in the [LightDM] section" \
    awk '/^\[/{section=$0} /^logind-check-graphical=false/{found=(section=="[LightDM]")} END{exit !found}' \
    "${NXD_ROOT}/config/overlay/common/etc/lightdm/lightdm.conf.d/10-nxd-seat.conf"
check "the console has killall and chvt" bash -c "grep -qx psmisc '${NXD_ROOT}/config/packages/base.list' && grep -qx kbd '${NXD_ROOT}/config/packages/base.list'"
"${NXD}" rootfs --variant retrobox --dry-run --output "${tmp}/out1" > /dev/null 2>&1 || true
check "the preload list is staged for retrobox" grep -qx shaders "${tmp}/out1/retrobox/stage/nxd-preload"
"${NXD}" rootfs --variant retrobox --no-preload --dry-run --output "${tmp}/out2" > /dev/null 2>&1 || true
check "--no-preload stages nothing" test ! -s "${tmp}/out2/retrobox/stage/nxd-preload"
check "xfce has nothing to preload" test -z "$(variant_setting xfce NXD_PRELOAD)"
check "retrobox installs RetroArch in the image" test "$(variant_setting retrobox NXD_EMULATORS)" = "retroarch"
check "xfce installs no emulators" test -z "$(variant_setting xfce NXD_EMULATORS)"
check "the emulators hook is executable" test -x "${NXD_ROOT}/config/hooks/retrobox/20-retrobox-emulators.sh"
check "the emulator list is staged for retrobox" grep -qx retroarch "${tmp}/out1/retrobox/stage/nxd-emulators"
check "--no-preload stages no emulators" test ! -s "${tmp}/out2/retrobox/stage/nxd-emulators"
check "the emulator list is copied into the image" grep -q 'nxd-emulators' <("${NXD}" rootfs --variant retrobox --dry-run --output "${tmp}/out3" 2>&1)
for lib in libasound2t64 libpulse0 libgl1 libegl1 libsdl2-2.0-0 libxkbcommon0 libgbm1; do
    check "retrobox has ${lib} for the RetroArch binary" has_line "${RETROBOX}" "${lib}"
done
check "--no-releases is accepted" "${NXD}" rootfs --variant retrobox --no-releases --dry-run --output "${tmp}/out" < /dev/null
check "--no-user is accepted" "${NXD}" rootfs --variant retrobox --no-user --no-releases --dry-run --output "${tmp}/out" < /dev/null
check "--user takes the password from NXD_PASSWORD" env NXD_PASSWORD=x "${NXD}" rootfs --variant xfce --user manu --dry-run --output "${tmp}/out"
check_not "unknown variant is refused" "${NXD}" rootfs --variant nope --dry-run --output "${tmp}/out"
check "--prereleases is accepted by rootfs" "${NXD}" rootfs --variant retrobox --prereleases --dry-run --output "${tmp}/out" < /dev/null
check "rootfs documents --prereleases" grep -q -- '--prereleases' <("${NXD}" rootfs --help)
check "build documents --prereleases" grep -q -- '--prereleases' <("${NXD}" build --help)
check "the container forwards NXD_PRERELEASES" grep -q 'NXD_PRERELEASES' "${NXD_ROOT}/scripts/in-container.sh"
check "the workflow has a prereleases input" grep -q 'prereleases:' "${NXD_ROOT}/.github/workflows/build.yml"
check "build has a help text" grep -q "Usage: sudo nxd build" <("${NXD}" build --help)
check_not "unknown command is refused" "${NXD}" frobnicate


# The desktop build asks for the user and the password at a terminal. The dry
# run writes the answer into the stage, which is what is read back here.
ask() {
    python3 -I - "$@" << 'PY'
import os, pty, sys, time
nxd, out, answers = sys.argv[1], sys.argv[2], sys.argv[3:]
pid, fd = pty.fork()
if pid == 0:
    os.execv(nxd, [nxd, "rootfs", "--variant", "xfce", "--dry-run", "--output", out])
for answer in answers:
    time.sleep(1.0)
    os.write(fd, answer.encode() + b"\n")
try:
    while os.read(fd, 4096):
        pass
except OSError:
    pass
_, status = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(status))
PY
}
check "at a terminal the desktop build asks for the user name" bash -c "$(declare -f ask); ask '${NXD}' '${tmp}/ask1' bob pw pw && [[ \"\$(sed -n 1p '${tmp}/ask1/xfce/stage/nxd-user')\" == bob ]]"
check "Enter keeps the default user" bash -c "$(declare -f ask); ask '${NXD}' '${tmp}/ask2' '' '' && [[ \"\$(sed -n 1p '${tmp}/ask2/xfce/stage/nxd-user')\" == switch ]]"
check_not "different passwords are refused" bash -c "$(declare -f ask); ask '${NXD}' '${tmp}/ask3' bob one two"

printf '\n%d passed, %d failed\n' "${PASS}" "${FAIL}"
[[ "${FAIL}" -eq 0 ]]
