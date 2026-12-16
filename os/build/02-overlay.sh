#!/usr/bin/env bash
set -euo pipefail
ROOT="${ROOT:-out/rootfs}"
[ -d "$ROOT" ] || { echo "no rootfs"; exit 1; }
rsync -aHAX --numeric-ids os/build/config/includes.chroot/ "$ROOT/"
rsync -aHAX --numeric-ids dist/ "$ROOT"/opt/libredroid/dist/
ln -sfn dist "$ROOT"/opt/libredroid/shell
install -Dm644 server.js "$ROOT"/opt/libredroid/server.js
install -Dm644 server.js "$ROOT"/opt/libredroid/bridge/server.js

# Install backend modules into /opt/libredroid
mkdir -p "$ROOT"/opt/libredroid/os/termux/backends "$ROOT"/opt/libredroid/backends
rsync -aHAX os/termux/backends/ "$ROOT"/opt/libredroid/os/termux/backends/
rsync -aHAX os/termux/backends/ "$ROOT"/opt/libredroid/backends/

# Install verification, user management, and bare-metal installer tools into /usr/bin
install -Dm755 os/verify/lrd-verify "$ROOT"/usr/bin/lrd-verify
install -Dm755 os/desktop/lrd-doctor "$ROOT"/usr/bin/lrd-doctor
install -Dm755 os/install/lrd-install "$ROOT"/usr/bin/lrd-install
install -Dm755 os/install/lrd-mkdisk "$ROOT"/usr/bin/lrd-mkdisk
install -Dm755 os/install/lrd-installer "$ROOT"/usr/bin/lrd-installer
install -Dm755 os/install/lrd-provision "$ROOT"/usr/bin/lrd-provision
install -Dm755 os/install/lrd-deploy "$ROOT"/usr/bin/lrd-deploy
install -Dm755 os/account/lrd-user "$ROOT"/usr/bin/lrd-user
install -Dm755 os/security/harden/lrd-apparmor-enforce.sh "$ROOT"/usr/bin/lrd-apparmor-enforce
install -Dm755 os/security/harden/lrd-cgroup-enforce.sh "$ROOT"/usr/bin/lrd-cgroup-enforce
install -Dm755 os/crypt/lrd-crypt "$ROOT"/usr/sbin/lrd-crypt
install -Dm755 os/crypt/lrd-crypt-policy "$ROOT"/usr/sbin/lrd-crypt-policy
mkdir -p "$ROOT"/usr/share/lrd "$ROOT"/usr/lib/lrd "$ROOT"/etc/network "$ROOT"/etc/apparmor.d/libredroid "$ROOT"/var/cache/apparmor
install -Dm755 os/install/lrd-target-config.sh "$ROOT"/usr/lib/lrd/lrd-target-config.sh
install -Dm644 os/desktop/doctor-checks.tsv "$ROOT"/usr/share/lrd/doctor-checks.tsv
install -Dm644 os/systemd/system/lrd-installer.service "$ROOT"/etc/systemd/system/lrd-installer.service
install -Dm644 os/systemd/system/lrd-apparmor.service "$ROOT"/etc/systemd/system/lrd-apparmor.service
install -Dm644 os/systemd/system/lrd-cgroup.service "$ROOT"/etc/systemd/system/lrd-cgroup.service
LRD_APPARMOR_DIR="$ROOT/etc/apparmor.d/libredroid" bash os/security/harden/lrd-apparmor-enforce.sh --generate-only
LRD_SYSTEMD_DIR="$ROOT/etc/systemd/system" bash os/security/harden/lrd-cgroup-enforce.sh --write-only

# Ensure strict system directory permissions
chmod 0755 "$ROOT"/usr/sbin "$ROOT"/usr/local/bin "$ROOT"/usr/local/sbin 2>/dev/null || true
rm -f "$ROOT"/etc/systemd/system/lrd-bridge.service
cat > "$ROOT"/etc/systemd/system/lrd-bridge.service <<'EOF'
[Unit]
Description=LibreDroid bridge
After=network.target
[Service]
User=live
WorkingDirectory=/opt/libredroid
ExecStart=/usr/bin/node server.js
Restart=always
RestartSec=2
NoNewPrivileges=true
PrivateTmp=true
ProtectControlGroups=true
ProtectKernelModules=true
ProtectKernelTunables=true
RestrictRealtime=true
RestrictSUIDSGID=true
[Install]
WantedBy=multi-user.target
EOF

# Ensure lrd-shell-start is executable
chmod 0755 "$ROOT"/usr/local/bin/lrd-shell-start 2>/dev/null || true

# Autologin debug consoles on tty1 and serial ttyS0
mkdir -p "$ROOT"/etc/systemd/system/getty@tty1.service.d
cat > "$ROOT"/etc/systemd/system/getty@tty1.service.d/autologin.conf <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin live --noclear %I $TERM
EOF

mkdir -p "$ROOT"/etc/systemd/system/serial-getty@ttyS0.service.d
cat > "$ROOT"/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin live --noclear 115200 %I $TERM
EOF

# Ensure graphical.target is default
ln -sf /lib/systemd/system/graphical.target "$ROOT"/etc/systemd/system/default.target

# Default live hostname and hosts resolution
printf 'libredroid\n' > "$ROOT"/etc/hostname
cat > "$ROOT"/etc/hosts <<'EOF'
127.0.0.1 localhost
127.0.1.1 libredroid
::1 localhost ip6-localhost ip6-loopback
EOF

# Ensure live user is in required hardware and system groups (without duplicate entries)
for grp in audio video render input sudo systemd-journal adm plugdev netdev; do
  if ! grep -qE "^${grp}:[^:]*:[^:]*:([^:]*,)?live(,|$)" "$ROOT"/etc/group 2>/dev/null; then
    sed -i "s/^${grp}:x:\([0-9]*\):.*/&,live/; s/:,live/:live/" "$ROOT"/etc/group 2>/dev/null || true
  fi
done

# Ensure strict sudoers.d and system etc directory permissions
mkdir -p "$ROOT"/etc/sudoers.d "$ROOT"/var/lib/libredroid
chmod 0750 "$ROOT"/etc/sudoers.d
chmod 0440 "$ROOT"/etc/sudoers.d/* 2>/dev/null || true
chmod 0755 "$ROOT"/etc/ssh "$ROOT"/etc/ssh/sshd_config.d "$ROOT"/etc/security "$ROOT"/etc/pam.d 2>/dev/null || true

# Clean any deprecated pam_lastlog.so references precisely without touching comments or pam_lastlog2
sed -i '/^[[:space:]]*session[[:space:]].*pam_lastlog\.so/d' "$ROOT"/etc/pam.d/login "$ROOT"/etc/pam.d/common-session 2>/dev/null || true
# Only keep pam_pwquality.so in common-password when the module is actually installed in the target rootfs
if [ -f "$ROOT/etc/pam.d/common-password" ] && ! find "$ROOT/usr/lib" "$ROOT/lib" -name "pam_pwquality.so" 2>/dev/null | grep -q .; then
  sed -i '/pam_pwquality\.so/d' "$ROOT/etc/pam.d/common-password"
fi

# Ensure systemd and AppArmor directory/file permissions are strict (not world-writable)
find "$ROOT/etc/systemd/system" -type d -exec chmod 0755 {} + 2>/dev/null || true
find "$ROOT/etc/systemd/system" -type f -exec chmod 0644 {} + 2>/dev/null || true
find "$ROOT/etc/apparmor.d" -type d -exec chmod 0755 {} + 2>/dev/null || true
find "$ROOT/etc/apparmor.d" -type f -exec chmod 0644 {} + 2>/dev/null || true
chmod 0755 "$ROOT/var/cache/apparmor" 2>/dev/null || true

if [ ! -L "$ROOT/etc/systemd/system/multi-user.target.wants/lrd-installer.service" ]; then
  mkdir -p "$ROOT/etc/systemd/system/multi-user.target.wants" 2>/dev/null || true
  ln -sf /etc/systemd/system/lrd-installer.service "$ROOT/etc/systemd/system/multi-user.target.wants/lrd-installer.service" 2>/dev/null || true
fi
if [ ! -L "$ROOT/etc/systemd/system/multi-user.target.wants/lrd-bridge.service" ]; then
  mkdir -p "$ROOT/etc/systemd/system/multi-user.target.wants" 2>/dev/null || true
  ln -sf /etc/systemd/system/lrd-bridge.service "$ROOT/etc/systemd/system/multi-user.target.wants/lrd-bridge.service" 2>/dev/null || true
fi
if [ ! -L "$ROOT/etc/systemd/system/graphical.target.wants/lrd-shell.service" ]; then
  mkdir -p "$ROOT/etc/systemd/system/graphical.target.wants" 2>/dev/null || true
  ln -sf /etc/systemd/system/lrd-shell.service "$ROOT/etc/systemd/system/graphical.target.wants/lrd-shell.service" 2>/dev/null || true
fi
if [ "$(id -u)" -eq 0 ]; then
  chroot "$ROOT" systemctl enable lrd-bridge.service 2>/dev/null || true
fi
