#!/bin/sh
# Runs inside the rootfs of the retrobox-mainline variant. Makes sure sshd
# starts at boot: the image is still being brought up, and the console is
# worked on from a computer (nxd-flip-trace, logs, the graphics tests).
#
# TEMPORARY. The account has a known password (retrobox): once the console
# is steady, take this hook out and give the variant NXD_DISABLE_UNITS="ssh.service
# ssh.socket", as xfce has, before it joins a network you do not trust.
set -eu

systemctl enable ssh.service
