/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Crash-Safe POSIX Atomic Monotonic Coordinator Epoch Ledger:
 *   Format (24 bytes): "KONTEP01" (8B) || le64(epoch) (8B) || le64(~epoch) (8B).
 *   Writes atomically via unique `.tmp.<pid>.<seq>` + `fsync(fd)` + `rename()`
 *   + parent-directory `fsync()`, failing closed on corruption (`-1`) or
 *   monotonic epoch regression (`-2`).
 */

#include "kont_internal.h"

#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_EPOCH_LEDGER_BYTES    24u
#define KONT_EPOCH_LEDGER_PATH_MAX 1024u

static _Atomic uint64_t g_epoch_tmp_seq = 0ULL;

static int ledger_write_all_fd(int fd, const uint8_t *buf, size_t len) {
    size_t off = 0u;
    while (off < len) {
        ssize_t n = write(fd, buf + off, len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        off += (size_t)n;
    }
    return 1;
}

static int ledger_read_all_fd(int fd, uint8_t *buf, size_t len) {
    size_t off = 0u;
    while (off < len) {
        ssize_t n = read(fd, buf + off, len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        if (n == 0) return 0;
        off += (size_t)n;
    }
    return 1;
}

static void ledger_put_le64(uint8_t *dst, uint64_t v) {
    for (int i = 0; i < 8; ++i) dst[i] = (uint8_t)((v >> (i * 8)) & 0xFFu);
}

static uint64_t ledger_get_le64(const uint8_t *src) {
    uint64_t v = 0ULL;
    for (int i = 0; i < 8; ++i) v |= ((uint64_t)src[i]) << (i * 8);
    return v;
}

static void ledger_fsync_parent_dir(const char *path) {
    const char *slash = strrchr(path, '/');
    char dir_buf[KONT_EPOCH_LEDGER_PATH_MAX];
    if (!slash) {
        dir_buf[0] = '.';
        dir_buf[1] = '\0';
    } else if (slash == path) {
        dir_buf[0] = '/';
        dir_buf[1] = '\0';
    } else {
        size_t len = (size_t)(slash - path);
        if (len >= sizeof(dir_buf)) return;
        memcpy(dir_buf, path, len);
        dir_buf[len] = '\0';
    }
    int dfd = open(dir_buf, O_RDONLY);
    if (dfd >= 0) {
        (void)fsync(dfd);
        close(dfd);
    }
}

int64_t kont_epoch_ledger_read(const char *path) {
    if (!path || path[0] == '\0') return -1;
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        return (errno == ENOENT) ? 0 : -1;
    }
    struct stat st;
    uint8_t buf[KONT_EPOCH_LEDGER_BYTES];
    int ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) &&
              (uint64_t)st.st_size == (uint64_t)KONT_EPOCH_LEDGER_BYTES &&
              ledger_read_all_fd(fd, buf, KONT_EPOCH_LEDGER_BYTES));
    close(fd);
    if (!ok || memcmp(buf, "KONTEP01", 8u) != 0) return -1;
    uint64_t ep  = ledger_get_le64(buf + 8u);
    uint64_t inv = ledger_get_le64(buf + 16u);
    if (ep == 0ULL || inv != ~ep || ep > (uint64_t)INT64_MAX) return -1;
    return (int64_t)ep;
}

int64_t kont_epoch_ledger_persist(const char *path, uint64_t new_epoch) {
    if (!path || path[0] == '\0' || new_epoch == 0ULL || new_epoch > (uint64_t)INT64_MAX) {
        return -1;
    }
    int64_t cur = kont_epoch_ledger_read(path);
    if (cur < 0) return -1;                      /* Fail-closed on corrupt ledger */
    if (cur > 0 && new_epoch <= (uint64_t)cur) { /* Refuse monotonic regression */
        return -2;
    }
    char tmp_path[KONT_EPOCH_LEDGER_PATH_MAX];
    uint64_t seq = atomic_fetch_add_explicit(&g_epoch_tmp_seq, 1ULL, memory_order_relaxed);
    int n = snprintf(tmp_path, sizeof(tmp_path), "%s.tmp.%ld.%llu",
                     path, (long)getpid(), (unsigned long long)seq);
    if (n <= 0 || (size_t)n >= sizeof(tmp_path)) return -1;

    uint8_t buf[KONT_EPOCH_LEDGER_BYTES];
    memcpy(buf, "KONTEP01", 8u);
    ledger_put_le64(buf + 8u, new_epoch);
    ledger_put_le64(buf + 16u, ~new_epoch);

    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return -1;
    int ok = ledger_write_all_fd(fd, buf, KONT_EPOCH_LEDGER_BYTES) && (fsync(fd) == 0);
    if (close(fd) != 0) ok = 0;
    if (!ok) {
        (void)unlink(tmp_path);
        return -1;
    }
    if (rename(tmp_path, path) != 0) {
        (void)unlink(tmp_path);
        return -1;
    }
    ledger_fsync_parent_dir(path);
    return (int64_t)new_epoch;
}
