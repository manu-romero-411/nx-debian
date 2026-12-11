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

# A capture, on a fake tracefs
trace="${tmp}/trace"
mkdir -p "${trace}/sys/kernel/tracing/events/dma_fence" \
    "${trace}/sys/kernel/tracing/events/drm" "${trace}/sys/kernel/tracing/events/gpu_scheduler"
touch "${trace}/sys/kernel/tracing/"{tracing_on,trace,trace_clock,buffer_size_kb} \
    "${trace}/sys/kernel/tracing/events/enable"
for group in dma_fence drm gpu_scheduler; do touch "${trace}/sys/kernel/tracing/events/${group}/enable"; done
set +e
NXD_TRACE_ROOT="${trace}" "${TOOL}" capture 0 -o "${tmp}/out.txt" > /dev/null 2>&1
status=$?
set -e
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
check "without tracefs it fails" \
    bash -c "! NXD_TRACE_ROOT='${tmp}/none' '${TOOL}' capture 0 > /dev/null 2>&1"

printf '\n%d passed, %d failed\n' "${PASS}" "${FAIL}"
[[ "${FAIL}" -eq 0 ]]
