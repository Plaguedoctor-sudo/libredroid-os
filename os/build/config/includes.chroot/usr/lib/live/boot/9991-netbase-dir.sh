#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Ensure /root/etc/network directory exists for Debian network configuration.
# Note: sourced directly into PID 1 /init by /usr/bin/live-boot; do NOT enable set -e.
if [ -d "${rootmnt:-/root}/etc" ] && [ ! -d "${rootmnt:-/root}/etc/network" ]; then
	mkdir -p "${rootmnt:-/root}/etc/network" || true
fi
