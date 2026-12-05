#!/usr/bin/env bash
# Rebuild the image of a mainline variant from scratch on a developer machine.
#
# Waits for the kernel workflow of the last commit that changed the kernel
# (its patches, config or build), downloads its
# packages into debs/ (keeping the nxd-mesa package already there), wipes
# the build output directory and builds the rootfs and the image in the
# container.
#
# Usage: scripts/rebuild-mainline.sh [--variant NAME] [--prereleases] [DEBS_DIR]
#
#   --variant NAME   a variant on the mainline stack (mainline, the default,
#                    or retrobox-mainline: scripts/rebuild-retrobox-mainline.sh)
#   --prereleases    the newest release of each repository of the variant's
#                    release list, a pre-release or not (nxd rootfs --prereleases)

set -euo pipefail

readonly REPO="manu-romero-411/nx-debian"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${root}"

variant="mainline"
rootfs_args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --variant) variant="${2:?--variant needs a name}"; shift 2 ;;
        --prereleases) rootfs_args+=(--prereleases); shift ;;
        -h | --help) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
        -*) echo "error: unknown option $1" >&2; exit 2 ;;
        *) break ;;
    esac
done
readonly VARIANT="${variant}"
if [[ ! -f "config/variants/${VARIANT}.conf" ]]; then
    echo "error: no variant ${VARIANT} (config/variants/${VARIANT}.conf)" >&2
    exit 1
fi

debs="${1:-debs}"
output="${NXD_OUTPUT_DIR:-${root}/build_output}"
# The kernel workflow only runs for pushes that touch these paths: use the
# last commit that did, not HEAD.
commit="$(git log -1 --format=%H -- config/kernel scripts/build-kernel.sh \
    .github/workflows/kernel.yml)"

# gh runs into the API rate limit behind some VPNs without a token.
if [[ -z "${GITHUB_TOKEN:-}" ]]; then
    GITHUB_TOKEN="$(gh auth token)"
    export GITHUB_TOKEN
fi

if ! compgen -G "${debs}/nxd-mesa_*.deb" >/dev/null; then
    echo "error: no nxd-mesa_*.deb in ${debs}/" >&2
    exit 1
fi

echo "==> Kernel workflow for ${commit:0:12}"
run_id="$(gh run list -R "${REPO}" --workflow kernel.yml \
    --commit "${commit}" -L 1 --json databaseId --jq '.[0].databaseId')"
if [[ -z "${run_id}" ]]; then
    echo "error: no kernel workflow run for ${commit} (pushed?)" >&2
    exit 1
fi
gh run watch "${run_id}" -R "${REPO}" --exit-status

echo "==> Kernel packages into ${debs}/"
find "${debs}" -maxdepth 1 -type f ! -name 'nxd-mesa_*.deb' -delete
gh run download "${run_id}" -R "${REPO}" -n "kernel-${commit}" -D "${debs}"

echo "==> Wiping ${output}"
sudo rm -rf "${output}"

echo "==> Rootfs and image (${VARIANT})"
sudo ./nxd container rootfs --variant "${VARIANT}" --debs "${debs}" "${rootfs_args[@]}"
sudo ./nxd container image --variant "${VARIANT}"

echo "==> Done: ${output}"
