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
#   sleep hook             -> runs the helper at "post" and only then
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="${ROOT}/packages/nxd-retrobox/root/usr/lib/nxd/cpu-governor"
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

# the sleep hook: the helper at post, nothing at pre or at anything else
printf '#!/bin/sh\necho ran >> "%s"\n' "${tmp}/ran.log" > "${tmp}/helper"
chmod +x "${tmp}/helper"
export NXD_GOVERNOR_HELPER="${tmp}/helper"
"${HOOK}" pre suspend
"${HOOK}" hibernate
[ ! -e "${tmp}/ran.log" ] || fail "the hook ran the helper before the suspend"
"${HOOK}" post suspend
[ "$(wc -l < "${tmp}/ran.log")" = 1 ] || fail "the hook should run the helper once at the resume"

echo "ok: governor"
