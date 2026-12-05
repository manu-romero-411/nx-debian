#!/usr/bin/env bash
# Rebuild the Retrobox mainline image (variant retrobox-mainline) from scratch
# on a developer machine: scripts/rebuild-mainline.sh for that variant. Its
# Retrobox packages are taken from pre-releases too (--prereleases), as
# retrobox-session-labwc's display-manager start and machine environment are
# not in a release yet; NXD_RELEASES=stable leaves them out.
#
# Usage: scripts/rebuild-retrobox-mainline.sh [DEBS_DIR]

set -euo pipefail

args=(--variant retrobox-mainline)
[[ "${NXD_RELEASES:-prereleases}" == stable ]] || args+=(--prereleases)
exec "$(dirname "${BASH_SOURCE[0]}")/rebuild-mainline.sh" "${args[@]}" "$@"
