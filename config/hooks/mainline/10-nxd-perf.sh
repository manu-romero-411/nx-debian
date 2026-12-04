#!/bin/sh
# Runs inside the rootfs of the mainline variant. Starts nxd-perf at boot: the
# performance profile and the battery guard (config/overlay/mainline).
set -eu

systemctl enable nxd-perf.service
