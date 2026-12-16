#define _GNU_SOURCE
#include <sys/types.h>
#include <sys/stat.h>
#include <time.h>
#include <sys/time.h>
#include <dlfcn.h>
#include <stdlib.h>

static time_t get_fixed_time(void) {
    const char *e = getenv("SOURCE_DATE_EPOCH");
    return e ? (time_t)atol(e) : 1700000000;
}

time_t time(time_t *tloc) {
    time_t t = get_fixed_time();
    if (tloc) *tloc = t;
    return t;
}

int gettimeofday(struct timeval *tv, void *tz) {
    if (tv) {
        tv->tv_sec = get_fixed_time();
        tv->tv_usec = 0;
    }
    return 0;
}

int clock_gettime(clockid_t clk_id, struct timespec *tp) {
    if (tp) {
        tp->tv_sec = get_fixed_time();
        tp->tv_nsec = 0;
    }
    return 0;
}

static int want_root_owner(void) {
    const char *e = getenv("LRD_ROOT_OWNER");
    return e && e[0] == '1';
}

#define CLAMP_STATBUF(sb) do { \
    (sb)->st_ctime = (sb)->st_mtime; \
    (sb)->st_ctim.tv_sec = (sb)->st_mtim.tv_sec; \
    (sb)->st_ctim.tv_nsec = 0; \
    (sb)->st_mtim.tv_nsec = 0; \
    (sb)->st_atim.tv_nsec = 0; \
    if (want_root_owner()) { \
        (sb)->st_uid = 0; \
        (sb)->st_gid = 0; \
    } \
} while (0)

int lstat64(const char *pathname, struct stat64 *statbuf) {
    static int (*orig)(const char *, struct stat64 *) = NULL;
    if (!orig) orig = dlsym(RTLD_NEXT, "lstat64");
    int ret = orig(pathname, statbuf);
    if (ret == 0 && statbuf) CLAMP_STATBUF(statbuf);
    return ret;
}

int stat(const char *pathname, struct stat *statbuf) {
    static int (*orig)(const char *, struct stat *) = NULL;
    if (!orig) orig = dlsym(RTLD_NEXT, "stat");
    int ret = orig(pathname, statbuf);
    if (ret == 0 && statbuf) CLAMP_STATBUF(statbuf);
    return ret;
}

int fstat64(int fd, struct stat64 *statbuf) {
    static int (*orig)(int, struct stat64 *) = NULL;
    if (!orig) orig = dlsym(RTLD_NEXT, "fstat64");
    int ret = orig(fd, statbuf);
    if (ret == 0 && statbuf) CLAMP_STATBUF(statbuf);
    return ret;
}
