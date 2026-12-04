#!/usr/bin/env bash
# Rebuild the mainline images from scratch on a developer machine.
#
# Waits for the kernel workflow of the last commit that changed the kernel
# (its patches, config or build), downloads its
# packages into debs/ (keeping the nxd-mesa package already there), wipes
# the build output directory and builds the rootfs and the image in the
# container.
#
# Usage: scripts/rebuild-mainline.sh [DEBS_DIR]

set -euo pipefail

readonly REPO="manu-romero-411/nx-debian"
readonly VARIANT="mainline"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${root}"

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
sudo ./nxd container rootfs --variant "${VARIANT}" --debs "${debs}"
sudo ./nxd container image --variant "${VARIANT}"

echo "==> Done: ${output}"
