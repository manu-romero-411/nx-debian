#!/usr/bin/env bash
# Rebuild the Retrobox mainline image (variant retrobox-mainline) from scratch
# on a developer machine: scripts/rebuild-mainline.sh for that variant. Its
# Retrobox packages are the pre-releases (--prereleases), unless
# NXD_RELEASES=stable.
#
# Usage: scripts/rebuild-retrobox-mainline.sh [DEBS_DIR]

set -euo pipefail

args=(--variant retrobox-mainline)
[[ "${NXD_RELEASES:-prereleases}" == stable ]] || args+=(--prereleases)
exec "$(dirname "${BASH_SOURCE[0]}")/rebuild-mainline.sh" "${args[@]}" "$@"
