#define _GNU_SOURCE
#include "sap_storage.h"

#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>
#include <time.h>
#include <unistd.h>

static double get_time_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1000000.0;
}

static size_t get_peak_rss_kb(void) {
    FILE *fp = fopen("/proc/self/status", "r");
    if (!fp) return 0;
    char line[256];
    size_t peak_rss = 0;
    while (fgets(line, sizeof(line), fp)) {
        if (strncmp(line, "VmHWM:", 6) == 0) {
            sscanf(line + 6, "%zu", &peak_rss);
            break;
        }
    }
    fclose(fp);
    return peak_rss;
}

int main(void) {
    printf("========================================================\n");
    printf("SAP Hardware fscrypt Storage & Vault Invariant Bench\n");
    printf("========================================================\n");

    /* 0. Verify RFC 9106 Argon2id (t=2, m=64KiB, p=1) deterministic KDF */
    const uint8_t kdf_pwd[] = "user-sovereign-passphrase";
    const uint8_t kdf_salt[16] = {1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16};
    uint8_t d1[32], d2[32], d3[32];
    assert(sap_storage_argon2id(kdf_pwd, sizeof(kdf_pwd) - 1, kdf_salt, sizeof(kdf_salt), 2, 64, 1, d1, 32) == SAP_STORAGE_OK);
    assert(sap_storage_argon2id(kdf_pwd, sizeof(kdf_pwd) - 1, kdf_salt, sizeof(kdf_salt), 2, 64, 1, d2, 32) == SAP_STORAGE_OK);
    assert(memcmp(d1, d2, 32) == 0);
    assert(sap_storage_argon2id((const uint8_t *)"wrong-passphrase", 16, kdf_salt, sizeof(kdf_salt), 2, 64, 1, d3, 32) == SAP_STORAGE_OK);
    assert(memcmp(d1, d3, 32) != 0);
    printf("[PASS] Argon2id KDF produces deterministic, secret-dependent keys\n");

    const char *env_root = getenv("SAP_STORAGE_TEST_ROOT");
    const char *test_root = (env_root && *env_root) ? env_root : "/tmp/sap_storage_test_vaults";
    char salt_path[512];
    snprintf(salt_path, sizeof(salt_path), "%s/.vault_salt", test_root);
    unlink(salt_path);

    /* 0b. Fail-closed check: init without user secret MUST fail */
    unsetenv("SAP_STORAGE_USER_SECRET");
    unsetenv("LRD_USER_SECRET");
    int rc = sap_storage_init(test_root);
    assert(rc == SAP_STORAGE_ERR_POLICY_FAILED);
    printf("[PASS] sap_storage_init fails closed when no user secret is supplied\n");

    /* 1. Initialize with runtime CSPRNG user secret (no hardcoded literals) */
    uint8_t user_secret[32];
    ssize_t r = getrandom(user_secret, sizeof(user_secret), 0);
    assert(r == (ssize_t)sizeof(user_secret));
    rc = sap_storage_init_with_secret(test_root, user_secret, sizeof(user_secret));
    assert(rc == SAP_STORAGE_OK);
    printf("[PASS] sap_storage_init_with_secret succeeded via Argon2id at %s\n", test_root);

    /* 2. Provision Vault & probe kernel fscrypt ioctl */
    sap_app_vault_t vault_a;
    double t0 = get_time_ms();
    rc = sap_storage_provision_vault("org.sovereign.notes", 100 * 1024 * 1024, &vault_a);
    double t_prov = get_time_ms() - t0;
    assert(rc == SAP_STORAGE_OK);
    printf("[PASS] Vault provisioned in %.3f ms (Path: %s, Kernel fscrypt: %s)\n",
           t_prov, vault_a.vault_path, vault_a.fscrypt_kernel_enforced ? "ACTIVE" : "HOST_EXT4_NO_ENCRYPT_FLAG");

    /* 3. Write Authenticated Encrypted Private File */
    const char *secret_payload = "SOVEREIGN_PRIVATE_JOURNAL_DATABASE_AES_256_AUTHENTICATED";
    size_t payload_len = strlen(secret_payload);

    t0 = get_time_ms();
    rc = sap_storage_write_encrypted("org.sovereign.notes", "journal.db", (const uint8_t *)secret_payload, payload_len);
    double t_write = get_time_ms() - t0;
    assert(rc == SAP_STORAGE_OK);
    printf("[PASS] Encrypted file written in %.3f ms (Payload: %zu bytes)\n", t_write, payload_len);

    /* 4. Read & Authenticate Encrypted File */
    uint8_t read_buf[256];
    size_t read_len = 0;
    t0 = get_time_ms();
    rc = sap_storage_read_encrypted("org.sovereign.notes", "journal.db", read_buf, sizeof(read_buf), &read_len);
    double t_read = get_time_ms() - t0;
    assert(rc == SAP_STORAGE_OK);
    assert(read_len == payload_len);
    assert(memcmp(read_buf, secret_payload, payload_len) == 0);
    printf("[PASS] Encrypted file read & authenticated in %.3f ms: \"%.*s\"\n", t_read, (int)read_len, read_buf);

    /* 5. Negative Isolation Gate: Cross-App Reading must fail */
    rc = sap_storage_read_encrypted("org.hostile.app", "journal.db", read_buf, sizeof(read_buf), &read_len);
    assert(rc != SAP_STORAGE_OK);
    printf("[PASS] Cross-app read rejected (rc = %d)\n", rc);

    /* 6. Negative Wrong-User-Secret Gate */
    uint8_t wrong_secret[32];
    memset(wrong_secret, 0x42, sizeof(wrong_secret));
    assert(sap_storage_init_with_secret(test_root, wrong_secret, sizeof(wrong_secret)) == SAP_STORAGE_OK);
    rc = sap_storage_read_encrypted("org.sovereign.notes", "journal.db", read_buf, sizeof(read_buf), &read_len);
    assert(rc == SAP_STORAGE_ERR_TAMPERED);
    printf("[PASS] Wrong user secret rejected (rc = %d, SAP_STORAGE_ERR_TAMPERED)\n", rc);

    /* Restore original secret for tamper test */
    assert(sap_storage_init_with_secret(test_root, user_secret, sizeof(user_secret)) == SAP_STORAGE_OK);

    /* 7. Negative Tamper Gate: 1-byte file corruption on disk */
    char filepath[768];
    snprintf(filepath, sizeof(filepath), "%s/org.sovereign.notes/journal.db", test_root);
    int fd = open(filepath, O_RDWR);
    assert(fd >= 0);
    lseek(fd, 30, SEEK_SET);
    uint8_t byte = 0;
    assert(read(fd, &byte, 1) == 1);
    byte ^= 0x55;
    lseek(fd, 30, SEEK_SET);
    assert(write(fd, &byte, 1) == 1);
    close(fd);

    rc = sap_storage_read_encrypted("org.sovereign.notes", "journal.db", read_buf, sizeof(read_buf), &read_len);
    assert(rc == SAP_STORAGE_ERR_TAMPERED);
    printf("[PASS] Tampered ciphertext rejected (rc = %d, SAP_STORAGE_ERR_TAMPERED)\n", rc);

    /* Clean up */
    sap_storage_destroy_vault("org.sovereign.notes");
    unlink(salt_path);
    rmdir(test_root);

    size_t peak_rss = get_peak_rss_kb();
    printf("--> Peak Storage RSS: %zu KB\n", peak_rss);
    printf("========================================================\n");
    printf("ALL HARDWARE STORAGE INVARIANTS VERIFIED 100%% GREEN\n");
    printf("========================================================\n");
    return 0;
}
