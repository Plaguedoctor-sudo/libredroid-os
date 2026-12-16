/* lrd-lock-helper — verify a password against PAM for the shell's lock screen.
 * The shell POSTs the password to the bridge; the bridge runs this.
 * Usage: lrd-lock-helper <user> <password>   -> exit 0 on success
 * Build: gcc -O2 -o lrd-lock-helper lrd-lock-helper.c -lpam
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__has_include) && __has_include(<security/pam_appl.h>)
#include <security/pam_appl.h>
#define LRD_HAVE_PAM 1
#else
#define LRD_HAVE_PAM 0
#endif

#if LRD_HAVE_PAM
struct lrd_conv_ctx {
    const char *user;
    const char *pass;
};

static int lrd_pam_conv(int num_msg, const struct pam_message **msg,
                        struct pam_response **resp, void *appdata_ptr) {
    if (num_msg <= 0 || !msg || !resp || !appdata_ptr) return PAM_CONV_ERR;
    const struct lrd_conv_ctx *ctx = (const struct lrd_conv_ctx *)appdata_ptr;
    struct pam_response *r = calloc((size_t)num_msg, sizeof(struct pam_response));
    if (!r) return PAM_BUF_ERR;

    for (int i = 0; i < num_msg; i++) {
        switch (msg[i]->msg_style) {
            case PAM_PROMPT_ECHO_OFF:
                r[i].resp = strdup(ctx->pass ? ctx->pass : "");
                break;
            case PAM_PROMPT_ECHO_ON:
                r[i].resp = strdup(ctx->user ? ctx->user : "");
                break;
            case PAM_ERROR_MSG:
            case PAM_TEXT_INFO:
                break;
            default:
                for (int j = 0; j < i; j++) free(r[j].resp);
                free(r);
                return PAM_CONV_ERR;
        }
        if ((msg[i]->msg_style == PAM_PROMPT_ECHO_OFF || msg[i]->msg_style == PAM_PROMPT_ECHO_ON) && !r[i].resp) {
            for (int j = 0; j < i; j++) free(r[j].resp);
            free(r);
            return PAM_BUF_ERR;
        }
    }
    *resp = r;
    return PAM_SUCCESS;
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "usage: lrd-lock-helper <user> <password>\n");
        return 64;
    }
    struct lrd_conv_ctx ctx = { argv[1], argv[2] };
    struct pam_conv conv = { lrd_pam_conv, &ctx };
    pam_handle_t *pamh = NULL;

    int rc = pam_start("lrd-lock", argv[1], &conv, &pamh);
    if (rc != PAM_SUCCESS) {
        fprintf(stderr, "pam_start: %s\n", pam_strerror(pamh, rc));
        return 1;
    }

    rc = pam_authenticate(pamh, PAM_SILENT);
    if (rc == PAM_SUCCESS) rc = pam_acct_mgmt(pamh, PAM_SILENT);
    pam_end(pamh, rc);
    return rc == PAM_SUCCESS ? 0 : 1;
}
#else
int main(int argc, char **argv) {
    (void)argc;
    (void)argv;
    /* Fail closed when built without libpam headers; never allow dummy auth. */
    fprintf(stderr, "lrd-lock-helper: compiled without libpam (<security/pam_appl.h>); refusing auth\n");
    return 1;
}
#endif
