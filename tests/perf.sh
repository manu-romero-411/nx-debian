#!/usr/bin/env bash
# Test of nxd-perf, the performance profiles and battery guard of the mainline
# variant, on a fake sysfs (NXD_PERF_ROOT): a Lite with the steps of Linux-NX,
# then a 2017 Switch with fewer.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NXD_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"
OVERLAY="${NXD_ROOT}/config/overlay/mainline"
PERF="${OVERLAY}/usr/local/bin/nxd-perf"

command -v python3 > /dev/null 2>&1 || { echo "skipped: no python3"; exit 0; }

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
daemon=""
cleanup() {
    [[ -z "${daemon}" ]] || kill "${daemon}" 2> /dev/null || true
    rm -rf "${tmp}"
}
trap cleanup EXIT

# fake_console DIR COMPATIBLE CPU_KHZ GPU_HZ EMC_HZ: the files nxd-perf reads.
fake_console() {
    local root="$1" cpu gpu
    mkdir -p "${root}/usr/local/share/nxd-perf" "${root}/proc/device-tree" \
        "${root}/sys/devices/system/cpu/cpufreq/policy0" \
        "${root}/sys/class/devfreq/57000000.gpu" \
        "${root}/sys/kernel/debug/emc" "${root}/sys/kernel/debug/clk/emc" \
        "${root}/sys/class/power_supply/max170xx_battery"
    cp "${OVERLAY}/usr/local/share/nxd-perf/nxd-perf.conf" "${root}/usr/local/share/nxd-perf/"
    printf '%s\0nintendo,nx\0nvidia,tegra210\0' "$2" > "${root}/proc/device-tree/compatible"
    cpu="${root}/sys/devices/system/cpu/cpufreq/policy0"
    echo "$3" > "${cpu}/scaling_available_frequencies"
    echo "${3%% *}" > "${cpu}/scaling_min_freq"
    echo "${3##* }" > "${cpu}/scaling_max_freq"
    echo "${3%% *}" > "${cpu}/scaling_cur_freq"
    gpu="${root}/sys/class/devfreq/57000000.gpu"
    echo "$4" > "${gpu}/available_frequencies"
    echo "${4%% *}" > "${gpu}/min_freq"
    echo "${4##* }" > "${gpu}/max_freq"
    echo "${4%% *}" > "${gpu}/cur_freq"
    echo "$5" > "${root}/sys/kernel/debug/emc/available_rates"
    echo "${5%% *}" > "${root}/sys/kernel/debug/emc/min_rate"
    echo "${5##* }" > "${root}/sys/kernel/debug/emc/max_rate"
    echo "${5##* }" > "${root}/sys/kernel/debug/clk/emc/clk_rate"
    battery 'Charging' 80 4100 500
    echo Battery > "${root}/sys/class/power_supply/max170xx_battery/type"
}

# battery STATUS CAPACITY MV MA (negative: discharging), in ${ROOT}.
battery() {
    local supply="${ROOT}/sys/class/power_supply/max170xx_battery"
    echo "$1" > "${supply}/status"
    echo "$2" > "${supply}/capacity"
    echo "$(($3 * 1000))" > "${supply}/voltage_now"
    echo "$(($4 * 1000))" > "${supply}/current_now"
}

perf() { NXD_PERF_ROOT="${ROOT}" python3 "${PERF}" "$@"; }
sysfs() { cat "${ROOT}/sys/$1"; }
cpu_max() { sysfs devices/system/cpu/cpufreq/policy0/scaling_max_freq; }
gpu_max() { sysfs class/devfreq/57000000.gpu/max_freq; }
emc_max() { sysfs kernel/debug/emc/max_rate; }

# Wait up to 5 s for the daemon's status file to say something.
wait_status() {
    local _
    for _ in $(seq 50); do
        grep -q "$1" "${ROOT}/run/nxd-perf/status.json" 2> /dev/null && return 0
        sleep 0.1
    done
    return 1
}

check "nxd-perf is executable" test -x "${PERF}"
if command -v pylint > /dev/null 2>&1; then
    check "nxd-perf passes pylint" pylint --score=n "${PERF}"
fi

# The Lite (B01): CPU to 2091 MHz with the dfll patch, GPU to 1267.2, and
# Hekate's 2133 MHz memory tables.
ROOT="${tmp}/vali"
LITE_CPU="204000 612000 1020000 1224000 1428000 1581000 1683000 1785000 1887000 1963500 2014500 2065500 2091000"
LITE_GPU="76800000 153600000 230400000 307200000 384000000 460800000 537600000 614400000 691200000 768000000 844800000 921600000 998400000 1075200000 1152000000 1228800000 1267200000"
LITE_EMC="204000000 800000000 1331200000 1600000000 2133000000"
fake_console "${ROOT}" "nintendo,hoag" "${LITE_CPU}" "${LITE_GPU}" "${LITE_EMC}"

check "the Lite is told apart" grep -qx 'model: hoag' <(perf info)
check "info lists the GPU steps" grep -q '^gpu: 76.8 .* 1267.2$' <(perf info)
check "the Lite defaults to stock" grep -qx 'stock' <(perf get)
check "stock is 1581 / 768 / 2133" \
    grep -q '^\* stock  *cpu   1581  gpu    768  emc   2133 ' <(perf list)
check "gobrrr is 1785 / 921.6 / 2133" \
    grep -q '^  gobrrr  *cpu   1785  gpu  921.6  emc   2133 ' <(perf list)
check "list --json is JSON" python3 -c 'import json, sys; json.load(sys.stdin)' < <(perf list --json)
check "max falls back to performance on battery" grep -q '^  max .*(battery: performance)' <(perf list)
check_not "an unknown profile is refused" perf set turbo

perf set max 2> /dev/null
check "set keeps the profile" grep -qx 'max' "${ROOT}/var/lib/nxd-perf/profile"
check "without the daemon, set applies the CPU cap" test "$(cpu_max)" = 2091000
check "without the daemon, set applies the GPU cap" test "$(gpu_max)" = 1267200000
perf set docked 2> /dev/null
check "a lower profile lowers the GPU" test "$(gpu_max)" = 768000000
check "the memory stays at the top" test "$(emc_max)" = 2133000000

# The interconnect requests hold the memory at 2133: the kernel refuses a
# lower maximum (ERANGE), and the cap is held at the lowest step it takes.
check "a refused memory cap is held, not an error" env NXD_PERF_ROOT="${ROOT}" python3 - "${PERF}" << 'PY'
import errno, importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("nxd_perf", sys.argv[1])
spec = importlib.util.spec_from_loader("nxd_perf", loader)
perf = importlib.util.module_from_spec(spec)
loader.exec_module(perf)
real = perf.write_text
def write_text(path, value):
    if path.endswith("/max_rate") and int(value) < 2133000000:
        raise OSError(errno.ERANGE, "Numerical result out of range")
    real(path, value)
perf.write_text = write_text
perf.log = lambda message: None
emc = perf.EmcDomain(perf.EMC_DEBUGFS)
applied = perf.apply_caps({"emc": (204000000, 1600000000)}, {"emc": emc}, {})
assert "emc" not in applied and emc.held == 2133000000, (applied, emc.held)
PY

# The daemon: on the charger, then on battery, then a battery that sags.
perf set max 2> /dev/null
NXD_PERF_ROOT="${ROOT}" python3 "${PERF}" daemon > "${tmp}/daemon.log" 2>&1 &
daemon=$!
check "the daemon publishes its status" wait_status '"source": "charger"'
check "on the charger, max is applied" test "$(gpu_max)" = 1267200000
check "status reads the daemon" grep -q '^profile: max' <(perf status)

# The Switch's gauge says "Unknown": the current tells.
battery 'Unknown' 60 3900 -1500
check "on battery, max gives way to performance" wait_status '"applied_profile": "performance"'
check "on battery, the GPU stops at 998.4" test "$(gpu_max)" = 998400000

battery 'Discharging' 55 3350 -3200
check "a sagging battery steps the guard down" wait_status '"level": [1-9]'
sleep 1
check "the guard lowers the GPU" test "$(gpu_max)" -lt 998400000
check "the guard never touches the memory" test "$(emc_max)" = 2133000000
check "status shows the guard" grep -q '^guard: ' <(perf status)

battery 'Discharging' 9 3700 -800
check "under 10% the low profile is used" wait_status '"applied_profile": "powersave"'

battery 'Charging' 50 4000 1000
check "back on the charger, max again" wait_status '"applied_profile": "max"'
check "back on the charger, no guard" wait_status '"level": 0'

battery 'Discharging' 2 3600 -600
check "an empty battery powers off" \
    bash -c "for _ in \$(seq 30); do grep -q 'powering off' '${tmp}/daemon.log' && exit 0; sleep 0.1; done; exit 1"

battery 'Charging' 50 4000 1000
perf set gobrrr 2> /dev/null
check "the daemon takes a new profile" wait_status '"applied_profile": "gobrrr"'
mkdir -p "${ROOT}/etc"
printf '[profile:gobrrr]\ngpu = 691.2\n' > "${ROOT}/etc/nxd-perf.conf"
check "/etc/nxd-perf.conf overrides a value" wait_status '"gpu": 691.2'
kill "${daemon}"
wait "${daemon}" 2> /dev/null || true
daemon=""
check "the daemon logged no traceback" bash -c "! grep -q Traceback '${tmp}/daemon.log'"
cp "${tmp}/daemon.log" "${NXD_PERF_LOG:-/dev/null}"

# The 2017 Switch: no CPU over 1785, GPU to 998.4, memory to 1600.
ROOT="${tmp}/icosa"
fake_console "${ROOT}" "nintendo,icosa" "204000 1020000 1428000 1785000" \
    "76800000 384000000 768000000 921600000 998400000" "204000000 1331200000 1600000000"
check "the 2017 Switch defaults to stock" grep -qx 'stock' <(perf get)
check "max is clamped to what Erista has" \
    grep -q '^  max  *cpu   1785  gpu  998.4  emc   1600 ' <(perf list)

# A user, with the daemon running as root: no debugfs, and the daemon's pid
# cannot be signalled (EPERM). pid 1 stands for it.
ROOT="${tmp}/user"
fake_console "${ROOT}" "nintendo,hoag" "${LITE_CPU}" "${LITE_GPU}" "${LITE_EMC}"
rm -rf "${ROOT}/sys/kernel/debug"
mkdir -p "${ROOT}/run/nxd-perf"
python3 - "${ROOT}/run/nxd-perf/status.json" << 'PY'
import json, sys, time
json.dump({"model": "hoag", "profile": "gobrrr", "applied_profile": "gobrrr",
           "source": "charger", "battery": None, "guard": {"level": 0, "reason": ""},
           "caps_mhz": {"emc": 2133.0}, "emc_mhz": 1600.0,
           "steps_hz": {"emc": [204000000, 1600000000, 2133000000]},
           "pid": 1, "time": time.time()}, open(sys.argv[1], "w"))
PY
check "a root daemon is seen as running" bash -c "! perf status | grep -q 'not running'"
check "a user gets the memory steps from the daemon" grep -q '^emc: 204 1600 2133$' <(perf info)
check "a user's list shows the memory cap" grep -q '^. gobrrr .* emc   2133 ' <(perf list)
check "no command prints the help" grep -q '^usage: nxd-perf' <(perf)

echo
echo "${PASS} passed, ${FAIL} failed"
[[ "${FAIL}" -eq 0 ]]
