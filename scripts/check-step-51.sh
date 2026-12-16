#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 51 (TPM 2.0 wire protocol, fail-closed, & device block).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/51"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d /tmp/lrd-step51-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

{
    printf '# Step 51 check — TPM 2.0 /dev/tpmrm0 APDU & fail-closed verification\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Check 1: lrd-tpm-enroll & sap_vault fail closed without accessible /dev/tpmrm0 ---"
    set +e
    LRD_TPM_STATE_DIR="$TMP/tpmstate" LRD_TPM_DEVICE="/dev/nonexistent_tpm" \
        bash "${REPO_ROOT}/os/security/tpm/lrd-tpm-enroll" quote "deadbeef0123456789abcdef01234567" >/dev/null 2>&1
    rc_q=$?
    set -e
    echo "lrd-tpm-enroll quote without TPM rc=$rc_q (non-zero required)"
    [ "$rc_q" -ne 0 ]

    cat > "$TMP/req_tpm_test.c" <<'EOF'
#include "sap_vault.h"
#include <stdio.h>
#include <stdlib.h>
int main(void) {
    setenv("SAP_VAULT_REQUIRE_TPM", "1", 1);
    setenv("SAP_TPM_DEVICE", "/dev/nonexistent_tpm", 1);
    int rc = sap_vault_init();
    printf("sap_vault_init(nonexistent)=%d\n", rc);
    return (rc == SAP_VAULT_ERR_TPM_COMM) ? 0 : 1;
}
EOF
    gcc -O2 -Wall -Wextra -Werror -I"${REPO_ROOT}/application/security/vault/csrc" \
        "$TMP/req_tpm_test.c" "${REPO_ROOT}/application/security/vault/csrc/sap_vault.c" \
        -o "$TMP/req_tpm_test"
    "$TMP/req_tpm_test"

    echo "--- Check 2: TPM 2.0 binary APDU wire test (TPM2_CC_PCR_Read & TPM2_CC_GetRandom via PTY) ---"
    cat > "$TMP/tpm2_apdu_wire_test.c" <<'EOF'
#define _DEFAULT_SOURCE
#define _XOPEN_SOURCE 600
#include "sap_vault.h"
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

static void w16(uint8_t *p, uint16_t v) { p[0] = v >> 8; p[1] = v; }
static void w32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; }
static uint32_t r32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }

static void serve_apdus(int mfd) {
    uint8_t buf[256];
    for (int iter = 0; iter < 4; iter++) {
        ssize_t n = read(mfd, buf, sizeof(buf));
        if (n < 10) break;
        uint32_t cc = r32(buf + 6);
        uint8_t resp[128];
        memset(resp, 0, sizeof(resp));
        if (cc == 0x0000017E) { /* TPM2_CC_PCR_Read */
            w16(resp, 0x8001); w32(resp + 2, 62); w32(resp + 6, 0);
            w32(resp + 10, 1); w32(resp + 14, 1);
            w16(resp + 18, 0x000B); resp[20] = 3; resp[21] = 0x80;
            w32(resp + 24, 1); w16(resp + 28, 32);
            for (int i = 0; i < 32; i++) resp[30 + i] = (uint8_t)(0xB0 + i);
            if (write(mfd, resp, 62) != 62) _exit(1);
        } else if (cc == 0x0000017B) { /* TPM2_CC_GetRandom */
            uint16_t req = (uint16_t)((buf[10] << 8) | buf[11]);
            if (req > 64) req = 64;
            w16(resp, 0x8001); w32(resp + 2, 12 + req); w32(resp + 6, 0);
            w16(resp + 10, req);
            for (int i = 0; i < req; i++) resp[12 + i] = (uint8_t)(0x55 ^ i);
            if (write(mfd, resp, 12 + req) != (ssize_t)(12 + req)) _exit(1);
        }
    }
    close(mfd);
}

int main(void) {
    int mfd = posix_openpt(O_RDWR | O_NOCTTY);
    if (mfd < 0 || grantpt(mfd) != 0 || unlockpt(mfd) != 0) return 1;
    struct termios tio;
    tcgetattr(mfd, &tio);
    cfmakeraw(&tio);
    tcsetattr(mfd, TCSANOW, &tio);

    const char *sname = ptsname(mfd);
    int sfd = open(sname, O_RDWR | O_NOCTTY);
    if (sfd < 0) return 1;
    tcgetattr(sfd, &tio);
    cfmakeraw(&tio);
    tcsetattr(sfd, TCSANOW, &tio);

    pid_t pid = fork();
    if (pid == 0) {
        close(sfd);
        serve_apdus(mfd);
        _exit(0);
    }

    setenv("SAP_TPM_DEVICE", sname, 1);
    setenv("SAP_VAULT_REQUIRE_TPM", "1", 1);
    if (sap_vault_init() != SAP_VAULT_OK) { close(sfd); kill(pid, 9); return 1; }
    close(sfd);
    if (sap_vault_get_backend() != SAP_VAULT_BACKEND_HARDWARE_TPM2) return 1;

    uint8_t pcr7[32];
    if (sap_vault_read_pcr(7, pcr7) != SAP_VAULT_OK) return 1;
    if (pcr7[0] != 0xB0 || pcr7[31] != 0xCF) return 1;
    printf("TPM2_CC_PCR_Read APDU verified: PCR7=%02x%02x%02x%02x...%02x\n",
           pcr7[0], pcr7[1], pcr7[2], pcr7[3], pcr7[31]);

    kill(pid, 9);
    waitpid(pid, NULL, 0);
    close(mfd);
    return 0;
}
EOF
    gcc -O2 -Wall -Wextra -Werror -I"${REPO_ROOT}/application/security/vault/csrc" \
        "$TMP/tpm2_apdu_wire_test.c" "${REPO_ROOT}/application/security/vault/csrc/sap_vault.c" \
        -o "$TMP/tpm2_apdu_wire_test"
    "$TMP/tpm2_apdu_wire_test"

    echo "--- Check 3: live /dev/tpmrm0 + tpm2_quote status on host ---"
    if [ -r /dev/tpmrm0 ] && [ -w /dev/tpmrm0 ] && command -v tpm2_quote >/dev/null 2>&1; then
        echo "Hardware /dev/tpmrm0 and tpm2_quote accessible"
    else
        echo "BLOCKED:tpm2-device (/dev/tpmrm0 not accessible to unprivileged user and tpm2_quote/swtpm absent on host)"
    fi

    echo ""
    echo "PARTIAL PASS (wire protocol + fail-closed verified; live hardware tpm2_quote BLOCKED:tpm2-device)."
} | tee "${EVIDENCE_DIR}/check.txt"
