#!/usr/bin/env bash
# Tests of scripts/mkdtimg.py: the header, the entries and the blobs of an
# image made from fake device trees, read back field by field, then compared
# with tests/data/aosp.dtimg, what AOSP's mkdtboimg.py writes for the same
# input. To make that file again (libufdt, utils/src/mkdtboimg.py):
#   mkdtboimg.py create tests/data/aosp.dtimg --page_size=1000 \
#       a.dtb --id=0x4F44494E b.dtb --id=0x56414C49 --rev=0xb01
# with a.dtb and b.dtb the fake blobs below.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="${ROOT}/scripts/mkdtimg.py"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

passed=0
failed=0
check() {
    local name="$1" want="$2" got="$3"
    if [[ "${want}" == "${got}" ]]; then
        printf 'ok   %s\n' "${name}"
        passed=$((passed + 1))
    else
        printf 'FAIL %s: wanted %s, got %s\n' "${name}" "${want}" "${got}"
        failed=$((failed + 1))
    fi
}

# u32 FILE OFFSET: the big-endian u32 at OFFSET, in hex.
u32() {
    od -An -tx1 -j "$2" -N4 "$1" | tr -d ' \n'
}

# Fake blobs: the FDT magic, then different lengths of filler.
printf '\xd0\x0d\xfe\xed%s' "odin-erista" > "${work}/a.dtb"
printf '\xd0\x0d\xfe\xed%s' "vali-lite-blob" > "${work}/b.dtb"
size_a="$(stat -c %s "${work}/a.dtb")"
size_b="$(stat -c %s "${work}/b.dtb")"

python3 "${TOOL}" "${work}/out.dtimg" \
    "${work}/a.dtb:0x4F44494E" "${work}/b.dtb:0x56414C49:0xb01"
img="${work}/out.dtimg"
total=$((32 + 2 * 32 + size_a + size_b))

check "magic" "d7b7ab1e" "$(u32 "${img}" 0)"
check "total size" "$(printf '%08x' "${total}")" "$(u32 "${img}" 4)"
check "file size" "${total}" "$(stat -c %s "${img}")"
check "header size" "00000020" "$(u32 "${img}" 8)"
check "entry size" "00000020" "$(u32 "${img}" 12)"
check "entry count" "00000002" "$(u32 "${img}" 16)"
check "entries offset" "00000020" "$(u32 "${img}" 20)"
check "page size" "000003e8" "$(u32 "${img}" 24)"
check "version" "00000000" "$(u32 "${img}" 28)"
check "first size" "$(printf '%08x' "${size_a}")" "$(u32 "${img}" 32)"
check "first offset" "00000060" "$(u32 "${img}" 36)"
check "first id" "4f44494e" "$(u32 "${img}" 40)"
check "first rev" "00000000" "$(u32 "${img}" 44)"
check "second offset" "$(printf '%08x' $((96 + size_a)))" "$(u32 "${img}" 68)"
check "second id" "56414c49" "$(u32 "${img}" 72)"
check "second rev" "00000b01" "$(u32 "${img}" 76)"
check "first blob" "$(od -An -tx1 "${work}/a.dtb")" "$(od -An -tx1 -j 96 -N "${size_a}" "${img}")"
check "second blob" "$(od -An -tx1 "${work}/b.dtb")" \
    "$(od -An -tx1 -j $((96 + size_a)) -N "${size_b}" "${img}")"

printf 'not a dtb' > "${work}/bad.dtb"
if python3 "${TOOL}" "${work}/bad.dtimg" "${work}/bad.dtb:0x1" 2> /dev/null; then
    check "refuses a file that is not a dtb" "error" "accepted"
else
    check "refuses a file that is not a dtb" "error" "error"
fi
if python3 "${TOOL}" "${work}/bad.dtimg" "${work}/a.dtb" 2> /dev/null; then
    check "refuses an entry without an id" "error" "accepted"
else
    check "refuses an entry without an id" "error" "error"
fi

if cmp -s "${ROOT}/tests/data/aosp.dtimg" "${img}"; then
    check "same bytes as AOSP's mkdtboimg.py" "same" "same"
else
    check "same bytes as AOSP's mkdtboimg.py" "same" "different"
fi

printf '\n%d passed, %d failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
