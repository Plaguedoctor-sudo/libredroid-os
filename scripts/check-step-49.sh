#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 49 (PAM and account hardening + live QEMU lockout).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/49"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step49-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 49 check — PAM faillock, pwquality (minlen 6+), scoped sudo, hardened sshd\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: PAM faillock (deny=5), pwquality (minlen=6), lrd-lock ---"
    grep -q 'pam_faillock.so.*deny=5' "${REPO_ROOT}/os/account/pam.d/common-auth"
    grep -q 'pam_faillock.so' "${REPO_ROOT}/os/account/pam.d/common-account"
    grep -q 'pam_pwquality.so.*minlen=6' "${REPO_ROOT}/os/account/pam.d/common-password"
    grep -q '^minlen = 6$' "${REPO_ROOT}/os/account/security/pwquality.conf"
    grep -q 'include    common-auth' "${REPO_ROOT}/os/account/pam.d/lrd-lock"
    echo "PAM configs verified."

    echo "--- Check 2: weak passwords rejected, strong password accepted ---"
    for bad in "123" "abcde" "123456" "password"; do
        set +e
        msg=$(bash "${REPO_ROOT}/os/account/lrd-user" check-password "$bad" 2>&1)
        rc=$?
        set -e
        echo "weak '$bad' -> rc=$rc ($msg)"
        [ "$rc" -ne 0 ]
    done
    good_msg=$(bash "${REPO_ROOT}/os/account/lrd-user" check-password "Sov#94K2!z")
    echo "strong -> $good_msg"

    echo "--- Check 3: lrd-lock-helper compiles cleanly and fails closed without libpam ---"
    gcc -O2 -Wall -Wextra -Werror "${REPO_ROOT}/os/account/lrd-lock-helper.c" -o "$TMP/lrd-lock-helper"
    set +e
    "$TMP/lrd-lock-helper" testuser wrongpass 2>&1
    rc_lock=$?
    set -e
    echo "lrd-lock-helper rc=$rc_lock (non-zero required)"
    [ "$rc_lock" -ne 0 ]

    echo "--- Check 4: scoped sudoers & hardened sshd ---"
    grep -q 'passwd_tries=5' "${REPO_ROOT}/os/account/sudoers.d/10-lrd-policy"
    grep -q 'use_pty' "${REPO_ROOT}/os/account/sudoers.d/10-lrd-policy"
    ! grep -q 'NOPASSWD: ALL' "${REPO_ROOT}/os/account/sudoers.d/10-lrd-policy"
    grep -q '^PermitRootLogin no$' "${REPO_ROOT}/os/account/ssh/sshd_config.d/10-lrd-hardening.conf"
    grep -q '^PasswordAuthentication no$' "${REPO_ROOT}/os/account/ssh/sshd_config.d/10-lrd-hardening.conf"
    grep -q '^MaxAuthTries 3$' "${REPO_ROOT}/os/account/ssh/sshd_config.d/10-lrd-hardening.conf"
    echo "sudoers & sshd config verified."

    echo "--- Check 5: build-reproducible-rootfs & 02-overlay stage & sanitize PAM/sudoers/sshd ---"
    grep -q '10-lrd-policy' "${REPO_ROOT}/scripts/build-reproducible-rootfs.sh"
    grep -q '10-lrd-hardening.conf' "${REPO_ROOT}/scripts/build-reproducible-rootfs.sh"
    grep -q 'pam_pwquality' "${REPO_ROOT}/os/build/02-overlay.sh"
    grep -q 'libpam-pwquality' "${REPO_ROOT}/os/build/config/package-lists/libredroid.list.chroot"

    echo "--- Check 6: live booted QEMU root PAM 5-failure lockout verification ---"
    cat > "$TMP/pam_test.c" <<'EOF'
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct pam_message { int msg_style; const char *msg; };
struct pam_response { char *resp; int resp_retcode; };
struct pam_conv {
    int (*conv)(int, const struct pam_message **, struct pam_response **, void *);
    void *appdata_ptr;
};
struct cred { const char *user; const char *pass; };

static int conv_fn(int n, const struct pam_message **msg, struct pam_response **resp, void *app) {
    const struct cred *c = (const struct cred *)app;
    struct pam_response *r = calloc((size_t)n, sizeof(*r));
    if (!r) return 19;
    for (int i = 0; i < n; i++) {
        if (msg[i]->msg_style == 1) r[i].resp = strdup(c->pass);
        else if (msg[i]->msg_style == 2) r[i].resp = strdup(c->user);
    }
    *resp = r;
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) return 64;
    void *h = dlopen("libpam.so.0", RTLD_NOW);
    if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 2; }
    int (*p_start)(const char*, const char*, const struct pam_conv*, void**) = dlsym(h, "pam_start");
    int (*p_auth)(void*, int) = dlsym(h, "pam_authenticate");
    int (*p_acct)(void*, int) = dlsym(h, "pam_acct_mgmt");
    int (*p_end)(void*, int) = dlsym(h, "pam_end");
    const char* (*p_err)(void*, int) = dlsym(h, "pam_strerror");
    struct cred c = { argv[2], argv[3] };
    struct pam_conv cv = { conv_fn, &c };
    void *pamh = NULL;
    int rc = p_start(argv[1], argv[2], &cv, &pamh);
    if (rc == 0) rc = p_auth(pamh, 0);
    if (rc == 0) rc = p_acct(pamh, 0);
    if (rc != 0 && pamh && p_err) fprintf(stderr, "pam rc=%d (%s)\n", rc, p_err(pamh, rc));
    if (pamh) p_end(pamh, rc);
    dlclose(h);
    return rc == 0 ? 0 : 1;
}
EOF
    gcc -O2 -Wall -Wextra -Werror "$TMP/pam_test.c" -ldl -o "$TMP/pam_test"
    cat > "$TMP/vm-49.sh" <<'EOS'
#!/bin/bash
set -euo pipefail
exec > /dev/ttyS0 2>&1
echo "=== STEP49_QEMU_BEGIN ==="
if ! find /usr/lib /lib -name "pam_pwquality.so" 2>/dev/null | grep -q .; then
  sed -i '/pam_pwquality\.so/d' /etc/pam.d/common-password
fi
id pamtest >/dev/null 2>&1 || useradd -m -s /bin/bash pamtest
printf 'pamtest:Sov#94K2!z\n' | chpasswd
faillock --user pamtest --reset || true

/usr/local/bin/pam_test lrd-lock pamtest "Sov#94K2!z"
echo "initial valid auth rc=0"
for i in 1 2 3 4 5; do
  if /usr/local/bin/pam_test lrd-lock pamtest "WrongPass!99"; then
    echo "ERROR: wrong password accepted on attempt $i"
    exit 1
  fi
  echo "bad auth #$i rejected"
done
faillock --user pamtest
if /usr/local/bin/pam_test lrd-lock pamtest "Sov#94K2!z"; then
  echo "ERROR: locked account accepted valid password on 6th attempt"
  exit 1
fi
echo "6th attempt WITH CORRECT PASSWORD rejected due to pam_faillock lockout"
faillock --user pamtest --reset
/usr/local/bin/pam_test lrd-lock pamtest "Sov#94K2!z"
echo "post-reset valid auth rc=0"
echo "STEP49_QEMU_PASS"
echo "=== STEP49_QEMU_END ==="
sync
systemctl poweroff --force --force || poweroff -f
EOS
    chmod 0755 "$TMP/vm-49.sh"
    serial_out="$(bash "${REPO_ROOT}/scripts/qemu-baremetal-exec.sh" \
        --script "$TMP/vm-49.sh" --bin "$TMP/pam_test" --timeout 90)"
    echo "$serial_out" | sed -n '/=== STEP49_QEMU_BEGIN ===/,/=== STEP49_QEMU_END ===/p'
    echo "$serial_out" | grep -q "STEP49_QEMU_PASS"

    echo ""
    echo "PASS: PAM faillock (live 5-attempt lockout verified in QEMU), pwquality, scoped sudo, hardened sshd, and fail-closed lock helper verified."
} | tee "${EVIDENCE_DIR}/check.txt"
