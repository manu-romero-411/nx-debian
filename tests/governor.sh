#!/usr/bin/env bash
# Test of the CPU governor (nxd-retrobox): the helper against a fake
# /sys/devices/system/cpu, and the sleep hook against a stand-in helper. No
# root, no network.
#
#   no conf                -> performance on every CPU that has cpufreq
#   NXD_GOVERNOR=schedutil -> that one
#   NXD_GOVERNOR=no / ""   -> nothing is written
#   a CPU with it already  -> not written again
#   a CPU that is offline  -> (no cpufreq folder) skipped, no error
#   GPU: no conf           -> performance, when available_governors has it
#   GPU: no conf, no performance -> userspace at the highest frequency
#   GPU: NXD_GPU_GOVERNOR=simple_ondemand -> that one
#   GPU: NXD_GPU_GOVERNOR=no -> nothing is written
#   GPU: not offered       -> reported, nothing written, exit 1
#   GPU: no devfreq folder -> nothing to do, exit 0
#   sleep hook             -> runs both helpers at "post" and only then
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="${ROOT}/packages/nxd-retrobox/root/usr/lib/nxd/cpu-governor"
GPU_HELPER="${ROOT}/packages/nxd-retrobox/root/usr/lib/nxd/gpu-governor"
HOOK="${ROOT}/packages/nxd-retrobox/root/usr/lib/systemd/system-sleep/nxd-governor"

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT
cpu="${tmp}/cpu"

fail() { echo "FAIL $1" >&2; exit 1; }
governor() { cat "${cpu}/cpu$1/cpufreq/scaling_governor"; }

# cpu0-cpu2 online with schedutil; cpu3 offline (no cpufreq folder); and the
# folders the real sysfs has next to them (cpufreq, cpuidle), which are not CPUs
reset() {
    rm -rf "${cpu}"
    for n in 0 1 2; do
        mkdir -p "${cpu}/cpu${n}/cpufreq"
        echo schedutil > "${cpu}/cpu${n}/cpufreq/scaling_governor"
    done
    mkdir -p "${cpu}/cpu3" "${cpu}/cpufreq/policy0" "${cpu}/cpuidle"
    echo schedutil > "${cpu}/cpufreq/policy0/scaling_governor"
}
run() { NXD_CPU_DIR="${cpu}" NXD_GOVERNOR_CONF="$1" "${HELPER}"; }

reset
run "${tmp}/none"
for n in 0 1 2; do [ "$(governor "${n}")" = performance ] || fail "cpu${n} is not in performance without a conf"; done
[ ! -e "${cpu}/cpu3/cpufreq" ] || fail "an offline CPU was given a cpufreq folder"
[ "$(cat "${cpu}/cpufreq/policy0/scaling_governor")" = schedutil ] || fail "what is not a CPU was written"

reset
echo 'NXD_GOVERNOR=conservative' > "${tmp}/conf"
run "${tmp}/conf"
[ "$(governor 1)" = conservative ] || fail "the governor of the conf was not set"

for value in no ''; do
    reset
    echo "NXD_GOVERNOR=${value}" > "${tmp}/conf"
    run "${tmp}/conf"
    for n in 0 1 2; do [ "$(governor "${n}")" = schedutil ] || fail "NXD_GOVERNOR='${value}' still wrote cpu${n}"; done
done

# idempotent: a CPU that has it already is left alone (nanosecond mtime)
reset
echo performance > "${cpu}/cpu1/cpufreq/scaling_governor"
before="$(stat -c %y "${cpu}/cpu1/cpufreq/scaling_governor")"
sleep 0.05
run "${tmp}/none"
[ "$(stat -c %y "${cpu}/cpu1/cpufreq/scaling_governor")" = "${before}" ] || fail "a CPU that had the governor was written again"
[ "$(governor 0)" = performance ] || fail "the others were not set in the same run"

# the GPU: a fake devfreq folder with L4T's governor
gpu="${tmp}/gpu"
gpu_reset() {
    rm -rf "${gpu}"
    mkdir -p "${gpu}"
    echo nvhost_podgov > "${gpu}/governor"
    echo "wmark_active nvhost_podgov userspace performance" > "${gpu}/available_governors"
    echo "76800000 844800000 460800000" > "${gpu}/available_frequencies"
    # the real one appears with the userspace governor; here it is always there
    echo undefined > "${gpu}/set_freq"
}
gpu_run() { NXD_GPU_DEVFREQ="${gpu}" NXD_GOVERNOR_CONF="$1" "${GPU_HELPER}"; }

gpu_reset
gpu_run "${tmp}/none"
[ "$(cat "${gpu}/governor")" = performance ] || fail "the GPU is not in performance without a conf"

# the Switch's L4T kernel: no performance, so userspace at the top
gpu_reset
echo "wmark_active nvhost_podgov userspace simple_ondemand" > "${gpu}/available_governors"
gpu_run "${tmp}/none"
[ "$(cat "${gpu}/governor")" = userspace ] || fail "without performance the GPU is not in userspace"
[ "$(cat "${gpu}/set_freq")" = 844800000 ] || fail "userspace was not asked for the highest frequency"
before="$(stat -c %y "${gpu}/set_freq")"
sleep 0.05
gpu_run "${tmp}/none"
[ "$(stat -c %y "${gpu}/set_freq")" = "${before}" ] || fail "a GPU held at the top was written again"

gpu_reset
echo 'NXD_GPU_GOVERNOR=userspace' > "${tmp}/conf"
gpu_run "${tmp}/conf"
[ "$(cat "${gpu}/set_freq")" = undefined ] || fail "a governor named by the conf was given a frequency"

gpu_reset
echo "wmark_active nvhost_podgov" > "${gpu}/available_governors"
if gpu_run "${tmp}/none" 2> /dev/null; then fail "max without performance nor userspace did not fail"; fi
[ "$(cat "${gpu}/governor")" = nvhost_podgov ] || fail "max without performance nor userspace wrote the governor"

gpu_reset
echo 'NXD_GPU_GOVERNOR=no' > "${tmp}/conf"
gpu_run "${tmp}/conf"
[ "$(cat "${gpu}/governor")" = nvhost_podgov ] || fail "NXD_GPU_GOVERNOR=no still wrote the GPU"

gpu_reset
echo "wmark_active nvhost_podgov" > "${gpu}/available_governors"
echo 'NXD_GPU_GOVERNOR=performance' > "${tmp}/conf"
if gpu_run "${tmp}/conf" 2> /dev/null; then fail "a governor the GPU does not offer did not fail"; fi
[ "$(cat "${gpu}/governor")" = nvhost_podgov ] || fail "a governor the GPU does not offer was written"

NXD_GPU_DEVFREQ="${tmp}/nothing" NXD_GOVERNOR_CONF="${tmp}/none" "${GPU_HELPER}" || fail "no GPU devfreq should be nothing to do"

# the sleep hook: both helpers at post, nothing at pre or at anything else
printf '#!/bin/sh\necho ran >> "%s"\n' "${tmp}/ran.log" > "${tmp}/helper"
printf '#!/bin/sh\necho gpu >> "%s"\n' "${tmp}/ran.log" > "${tmp}/gpu-helper"
chmod +x "${tmp}/helper" "${tmp}/gpu-helper"
export NXD_GOVERNOR_HELPER="${tmp}/helper" NXD_GPU_GOVERNOR_HELPER="${tmp}/gpu-helper"
"${HOOK}" pre suspend
"${HOOK}" hibernate
[ ! -e "${tmp}/ran.log" ] || fail "the hook ran the helper before the suspend"
"${HOOK}" post suspend
[ "$(cat "${tmp}/ran.log")" = "$(printf 'ran\ngpu')" ] || fail "the hook should run each helper once at the resume"
# one that fails does not stop the other, and the hook reports it
: > "${tmp}/ran.log"
printf '#!/bin/sh\nexit 1\n' > "${tmp}/helper"
if "${HOOK}" post suspend; then fail "a failing helper was not reported"; fi
[ "$(cat "${tmp}/ran.log")" = gpu ] || fail "a failing CPU helper stopped the GPU's"

echo "ok: governor"
