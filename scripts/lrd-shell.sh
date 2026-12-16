#!/usr/bin/env bash
set -euo pipefail
# Quick 1-click interactive shell into LibreDroid OS on the connected tablet
ADB_HOME="${ANDROID_USER_HOME:-${HOME}/.adb}"
export ANDROID_USER_HOME="$ADB_HOME"
export ANDROID_SDK_HOME="$ADB_HOME"
adb shell -t "su -c 'chroot /data/lrd_root /usr/bin/env -i HOME=/root PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin TERM=xterm-256color /bin/bash -l'"
