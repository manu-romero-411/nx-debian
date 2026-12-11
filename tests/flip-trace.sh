#!/usr/bin/env bash
# Test of nxd-flip-trace, the tools to chase tearing on the mainline variant:
# the analysis of a real capture (a slice of one: three flips, two of them
# applied before the compositor's GPU job ended), the session's environment
# and a capture, on a fake /proc and tracefs (NXD_TRACE_ROOT).
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NXD_ROOT="$(cd "${TESTS_DIR}/.." && pwd)"
TOOL="${NXD_ROOT}/config/overlay/mainline/usr/local/bin/nxd-flip-trace"
FIXTURE="${TESTS_DIR}/data/flip-trace.txt"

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

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

check "the tool is executable" test -x "${TOOL}"

out="$("${TOOL}" flips "${FIXTURE}")"
check "the capture has three flips" grep -q '3 flips delivered' <<< "${out}"
check "...and finds two applied before their job ended" \
    grep -q 'ended: 2 of 3 (66%)' <<< "${out}"
check "...and reports the GPU time of the compositor's jobs" \
    grep -q 'GPU time of a labwc job: 3.1 ms' <<< "${out}"
check "another compositor's jobs are not matched" \
    bash -c "! '${TOOL}' flips '${FIXTURE}' --compositor sway > /dev/null"

# The pace: a synthetic trace with a flip every 50 ms, a client job of 13 ms
# and a compositor job of 10 ms for each
PACE_FIXTURE="${TESTS_DIR}/data/pace-trace.txt"
pace_out="$("${TOOL}" flips "${PACE_FIXTURE}")"
check "the pace is the rate of the flips" grep -q '^20.0 flips/s; 50.0 ms between flips (median)' <<< "${pace_out}"
check "...the GPU time of the client is found" grep -q 'emulation: 5 jobs, 13.0 ms of GPU (median)' <<< "${pace_out}"
check "...and the compositor's too" grep -q 'labwc: 5 jobs, 10.0 ms of GPU (median)' <<< "${pace_out}"
check "...a GPU that waits half of the time is not the limit" grep -q 'GPU busy 43% of the time (the GPU idles' <<< "${pace_out}"
check "...and the timeline puts each stage in the refresh cycle" grep -q \
    'client job queued 8.3, ended 21.8; compositor job queued 13.3, ended 32.3; flip 33.3' <<< "${pace_out}"

# The session's environment, from a fake /proc
fake="${tmp}/fake"
mkdir -p "${fake}/proc/123" "${fake}/proc/124"
printf '/opt/retrobox/frontend/emulationstation\0--fullscreen\0' > "${fake}/proc/123/cmdline"
printf 'HOME=/home/x\0WAYLAND_DISPLAY=wayland-0\0NVK_I_WANT_A_BROKEN_VULKAN_DRIVER=1\0DRI_PRIME=platform-57000000_gpu\0XDG_RUNTIME_DIR=/run/user/1000\0ODD=a b\0' > "${fake}/proc/123/environ"
printf '/usr/bin/other\0' > "${fake}/proc/124/cmdline"
printf 'WAYLAND_DISPLAY=wrong\0' > "${fake}/proc/124/environ"
env_out="$(NXD_TRACE_ROOT="${fake}" "${TOOL}" env)"
check "env takes the variables of the process" grep -qx 'export WAYLAND_DISPLAY=wayland-0' <<< "${env_out}"
check "...the NVK and DRI_PRIME ones too" grep -qx 'export NVK_I_WANT_A_BROKEN_VULKAN_DRIVER=1' <<< "${env_out}"
check "...but not the ones the clients do not need" bash -c "! grep -q HOME <<< '${env_out}'"
check "...and no other process's" bash -c "! grep -q wrong <<< '${env_out}'"
check "env without that process fails" \
    bash -c "! NXD_TRACE_ROOT='${fake}' '${TOOL}' env --process nothing 2> /dev/null"

# A capture, on a fake tracefs (with the programs' CPU use and the clocks)
trace="${tmp}/trace"
gpu_dir="${trace}/sys/class/devfreq/57000000.gpu"
mkdir -p "${trace}/proc/200" "${trace}/proc/201" "${trace}/sys/devices/system/cpu/cpu0/cpufreq" \
    "${trace}/sys/kernel/debug/clk/emc" "${gpu_dir}"
printf '/usr/bin/labwc\0' > "${trace}/proc/200/cmdline"
printf '200 (labwc) S 1 1 1 0 -1 0 0 0 0 0 40 10 0 0 20 0 1 0 1 1 1' > "${trace}/proc/200/stat"
printf '/opt/retrobox/frontend/emulationstation\0' > "${trace}/proc/201/cmdline"
printf '201 (emulationstatio) S 1 1 1 0 -1 0 0 0 0 0 70 5 0 0 20 0 1 0 1 1 1' > "${trace}/proc/201/stat"
printf '1785000\n' > "${trace}/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq"
printf 'schedutil\n' > "${trace}/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor"
printf '1866000000\n' > "${trace}/sys/kernel/debug/clk/emc/clk_rate"
printf '768000000\n' > "${gpu_dir}/cur_freq"
printf 'simple_ondemand\n' > "${gpu_dir}/governor"
printf '76800000\n' > "${gpu_dir}/min_freq"
printf '998400000\n' > "${gpu_dir}/max_freq"
printf '     From  :   To\n           :  307200000  768000000   time(ms)\n*  307200000:          0          3       600\n   768000000:          2          0       400\nTotal transition : 5\n' > "${gpu_dir}/trans_stat"
mkdir -p "${trace}/sys/kernel/tracing/events/dma_fence" \
    "${trace}/sys/kernel/tracing/events/drm" "${trace}/sys/kernel/tracing/events/gpu_scheduler"
touch "${trace}/sys/kernel/tracing/"{tracing_on,trace,trace_clock,buffer_size_kb} \
    "${trace}/sys/kernel/tracing/events/enable"
for group in dma_fence drm gpu_scheduler; do touch "${trace}/sys/kernel/tracing/events/${group}/enable"; done
set +e
NXD_TRACE_ROOT="${trace}" "${TOOL}" capture 0 -o "${tmp}/out.txt" > /dev/null 2>&1
status=$?
set -e
cap_out="$(NXD_TRACE_ROOT="${trace}" "${TOOL}" capture 0 -o "${tmp}/out2.txt" 2> /dev/null || true)"
check "a capture says the CPU use of the session's programs" grep -q '^CPU (of one core): es [0-9]*%, labwc [0-9]*%$' <<< "${cap_out}"
check "...and the clocks, the GPU's with its limits" grep -q \
    '^clocks: cpu0 1785 MHz (schedutil); gpu 768 MHz (simple_ondemand, 77-998 MHz allowed); emc 1866 MHz$' <<< "${cap_out}"

# The time the GPU spent at each clock, from devfreq's trans_stat before and after
share="$(NXD_TRACE_ROOT="${trace}" python3 -I - "${TOOL}" << 'PY'
import importlib.machinery
import importlib.util
import sys

loader = importlib.machinery.SourceFileLoader("nxd_flip_trace", sys.argv[1])
spec = importlib.util.spec_from_loader("nxd_flip_trace", loader)
module = importlib.util.module_from_spec(spec)
loader.exec_module(module)
before = module.gpu_times()
after = {freq: ms + (300 if freq == 307200000 else 100) for freq, ms in before.items()}
print(before)
print({freq: round(pct) for freq, pct in module.clock_share(before, after).items()})
print(round(module.Load(0, {}, [], module.clock_share(before, after)).gpu_mhz()))
PY
)"
check "trans_stat gives the time at each clock" grep -qx "{307200000: 600, 768000000: 400}" <<< "${share}"
check "...and the share of a window" grep -qx "{307200000: 75, 768000000: 25}" <<< "${share}"
check "...and the clock averaged over it" grep -qx '422' <<< "${share}"
check "a capture ends with tracing off" test "$(cat "${trace}/sys/kernel/tracing/tracing_on")" = 0
check "...with the events switched off again" test "$(cat "${trace}/sys/kernel/tracing/events/dma_fence/enable")" = 0
check "...writes the file" test -f "${tmp}/out.txt"
check "...and says there was nothing to analyse" test "${status}" -eq 1
# ...and one that also follows the functions
printf '%s\n' drm_mode_atomic_ioctl dma_buf_ioctl not_a_function > "${trace}/sys/kernel/tracing/available_filter_functions"
touch "${trace}/sys/kernel/tracing/"{set_ftrace_filter,current_tracer}
fn_out="$(NXD_TRACE_ROOT="${trace}" "${TOOL}" capture 0 --functions -o "${tmp}/fn.txt" 2> /dev/null || true)"
check "--functions says which calls it follows" grep -q 'tracing the calls of: drm_mode_atomic_ioctl dma_buf_ioctl$' <<< "${fn_out}"
check "...leaves the tracer at nop" test "$(cat "${trace}/sys/kernel/tracing/current_tracer")" = nop
check "...and the filter empty" test -z "$(cat "${trace}/sys/kernel/tracing/set_ftrace_filter")"
# The probe: one capture per scenario, then the table
probe_out="$(NXD_TRACE_ROOT="${trace}" "${TOOL}" probe idle scroll --seconds 0 --delay 0 -o "${tmp}/p" 2> /dev/null || true)"
check "probe captures each scenario" test -f "${tmp}/p-idle.txt" -a -f "${tmp}/p-scroll.txt"
check "...prints a row for each" bash -c "grep -q '^idle ' <<< '${probe_out}' && grep -q '^scroll ' <<< '${probe_out}'"
check "...and saves the table" grep -q '^scroll ' "${tmp}/p-summary.txt"
check "a scenario that does not exist is refused" \
    bash -c "! NXD_TRACE_ROOT='${trace}' '${TOOL}' probe nothing --delay 0 > /dev/null 2>&1"
check "without tracefs it fails" \
    bash -c "! NXD_TRACE_ROOT='${tmp}/none' '${TOOL}' capture 0 > /dev/null 2>&1"

printf '\n%d passed, %d failed\n' "${PASS}" "${FAIL}"
[[ "${FAIL}" -eq 0 ]]
