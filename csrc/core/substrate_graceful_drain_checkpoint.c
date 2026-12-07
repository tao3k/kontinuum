/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Pure C11 Implementation for ADR-0133:
 * Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff Engine.
 *
 * Reuses repository's zero-OpenSSL pure-C11 FIPS 180-4 SHA-256 (`kont_sha256.h`)
 * and POSIX kernel `flock(LOCK_EX | LOCK_NB)` single-writer locking.
 * Zero env-var reads, zero Objective-C/Metal headers, `policy_bits == 0`.
 */

#include "kont_emmu_graceful_drain_checkpoint.h"
#include "kont_sha256.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <unistd.h>

static uint64_t gdc_le64(const uint8_t *p) {
    return ((uint64_t)p[0])       |
           ((uint64_t)p[1] << 8)  |
           ((uint64_t)p[2] << 16) |
           ((uint64_t)p[3] << 24) |
           ((uint64_t)p[4] << 32) |
           ((uint64_t)p[5] << 40) |
           ((uint64_t)p[6] << 48) |
           ((uint64_t)p[7] << 56);
}

static void gdc_bytes_to_hex(const uint8_t in[32], char out[65]) {
    static const char hex[] = "0123456789abcdef";
    for (size_t i = 0; i < 32; ++i) {
        out[i * 2]     = hex[(in[i] >> 4) & 0x0FU];
        out[i * 2 + 1] = hex[in[i] & 0x0FU];
    }
    out[64] = '\0';
}

static int gdc_hex_nibble(char c) {
    if (c >= '0' && c <= '9') return (int)(c - '0');
    if (c >= 'a' && c <= 'f') return 10 + (int)(c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (int)(c - 'A');
    return -1;
}

static int gdc_hex_to_bytes(const char *hex, uint8_t out[32]) {
    if (hex == NULL) return 0;
    for (size_t i = 0; i < 32; ++i) {
        int hi = gdc_hex_nibble(hex[i * 2]);
        int lo = gdc_hex_nibble(hex[i * 2 + 1]);
        if (hi < 0 || lo < 0) return 0;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    if (hex[64] != '\0') return 0;
    return 1;
}

uint32_t kont_substrate_gdc_caps(void) {
    return KONT_GDC_CAPS_ALL;
}

int kont_substrate_gdc_try_acquire_lock(const char *lock_path) {
    if (lock_path == NULL || lock_path[0] == '\0') {
        return -2;
    }
    int fd = open(lock_path, O_CREAT | O_RDWR, 0600);
    if (fd < 0) {
        return -2;
    }
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        int saved = errno;
        close(fd);
        if (saved == EWOULDBLOCK || saved == EAGAIN) {
            return -1; /* contended by active single-writer daemon */
        }
        return -2;
    }
    /* Stamp current PID into the lock file for operator diagnostics. */
    if (ftruncate(fd, 0) == 0) {
        char buf[64];
        int n = snprintf(buf, sizeof(buf), "pid=%lu\n", (unsigned long)getpid());
        if (n > 0) {
            ssize_t w = write(fd, buf, (size_t)n);
            (void)w;
        }
    }
    return fd;
}

int kont_substrate_gdc_release_lock(int fd) {
    if (fd < 0) {
        return -1;
    }
    (void)flock(fd, LOCK_UN);
    return (close(fd) == 0) ? 0 : -1;
}

uint32_t kont_substrate_gdc_current_pid(void) {
    pid_t p = getpid();
    return (p > 0) ? (uint32_t)p : 1U;
}

uint64_t kont_substrate_gdc_directory_digest(const char *dir_path) {
    static const uint8_t domain_tag[] = "KONTINUUM_EMMU_GDC_DIR_V1:";
    kont_sha256_ctx_t ctx;
    uint8_t digest[32];
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, domain_tag, sizeof(domain_tag) - 1U);
    if (dir_path != NULL) {
        kont_sha256_update(&ctx, (const uint8_t *)dir_path, strlen(dir_path));
    }
    kont_sha256_final(&ctx, digest);
    uint64_t v = gdc_le64(digest);
    return (v == 0ULL) ? 1ULL : v;
}

static void gdc_hash_ticket(
    const kont_gdc_handoff_ticket_t *t,
    uint8_t out_digest[32]
) {
    static const uint8_t domain_tag[] = "KONTINUUM_EMMU_GDC_TICKET_V1:";
    uint8_t payload[KONT_GDC_TICKET_PAYLOAD_BYTES];
    kont_gdc_canonical_ticket_serialize(t, payload);
    kont_sha256_ctx_t ctx;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, domain_tag, sizeof(domain_tag) - 1U);
    kont_sha256_update(&ctx, payload, sizeof(payload));
    kont_sha256_final(&ctx, out_digest);
}

int kont_substrate_gdc_seal_handoff_ticket(
    uint32_t source_pid,
    uint32_t source_drain_state,
    uint64_t source_fence_epoch,
    uint64_t target_min_epoch,
    uint32_t sealed_sessions_count,
    uint32_t quarantined_sessions_count,
    uint32_t remaining_active_slots,
    uint32_t remaining_open_handles,
    uint32_t remaining_inflight_waves,
    uint64_t directory_digest,
    uint64_t sessions_merkle_root,
    char *out_hex_65
) {
    if (out_hex_65 == NULL) return -1;

    kont_gdc_handoff_ticket_t t;
    memset(&t, 0, sizeof(t));
    t.magic                      = KONT_GDC_TICKET_MAGIC;
    t.format_version             = KONT_GDC_TICKET_VERSION;
    t.source_pid                 = source_pid;
    t.source_drain_state         = source_drain_state;
    t.source_fence_epoch         = source_fence_epoch;
    t.target_min_epoch           = target_min_epoch;
    t.sealed_sessions_count      = sealed_sessions_count;
    t.quarantined_sessions_count = quarantined_sessions_count;
    t.remaining_active_slots     = remaining_active_slots;
    t.remaining_open_handles     = remaining_open_handles;
    t.remaining_inflight_waves   = remaining_inflight_waves;
    t.directory_digest           = directory_digest;
    t.sessions_merkle_root       = sessions_merkle_root;

    uint8_t digest[32];
    gdc_hash_ticket(&t, digest);
    gdc_bytes_to_hex(digest, out_hex_65);
    return 0;
}

uint32_t kont_substrate_gdc_verify_handoff_ticket(
    uint32_t source_pid,
    uint32_t source_drain_state,
    uint64_t source_fence_epoch,
    uint64_t target_min_epoch,
    uint32_t sealed_sessions_count,
    uint32_t quarantined_sessions_count,
    uint32_t remaining_active_slots,
    uint32_t remaining_open_handles,
    uint32_t remaining_inflight_waves,
    uint64_t directory_digest,
    uint64_t sessions_merkle_root,
    const char *seal_hex,
    uint32_t target_lock_held,
    uint64_t target_fence_epoch,
    uint64_t expected_directory_digest,
    uint32_t rehydrated_sessions_count
) {
    kont_gdc_handoff_ticket_t t;
    memset(&t, 0, sizeof(t));
    t.magic                      = KONT_GDC_TICKET_MAGIC;
    t.format_version             = KONT_GDC_TICKET_VERSION;
    t.source_pid                 = source_pid;
    t.source_drain_state         = source_drain_state;
    t.source_fence_epoch         = source_fence_epoch;
    t.target_min_epoch           = target_min_epoch;
    t.sealed_sessions_count      = sealed_sessions_count;
    t.quarantined_sessions_count = quarantined_sessions_count;
    t.remaining_active_slots     = remaining_active_slots;
    t.remaining_open_handles     = remaining_open_handles;
    t.remaining_inflight_waves   = remaining_inflight_waves;
    t.directory_digest           = directory_digest;
    t.sessions_merkle_root       = sessions_merkle_root;

    if (!gdc_hex_to_bytes(seal_hex, t.seal_sha256)) {
        return (0U) | ((uint32_t)KONT_GDC_HANDOFF_SEAL_MISMATCH << 8) | (422U << 16);
    }

    uint8_t computed[32];
    gdc_hash_ticket(&t, computed);
    kont_gdc_handoff_verify_result_t r = kont_gdc_verify_handoff_ticket(
        &t,
        computed,
        target_lock_held,
        target_fence_epoch,
        expected_directory_digest,
        rehydrated_sessions_count
    );
    return (r.admitted & 0xFFU) |
           ((r.status & 0xFFU) << 8) |
           ((r.http_status & 0xFFFU) << 16);
}

uint32_t kont_substrate_gdc_admit_request(
    uint32_t drain_state,
    uint32_t lock_held,
    uint64_t writer_fence_epoch,
    uint32_t is_new_start,
    uint64_t req_fence_epoch
) {
    kont_gdc_lifecycle_state_t st;
    memset(&st, 0, sizeof(st));
    st.drain_state        = drain_state;
    st.lock_held          = lock_held;
    st.writer_fence_epoch = writer_fence_epoch;
    kont_gdc_transition_result_t r = kont_gdc_admit_request(&st, is_new_start, req_fence_epoch);
    return (r.admitted & 0xFFU) |
           ((r.code & 0xFFU) << 8) |
           ((r.http_status & 0xFFFU) << 16);
}

uint32_t kont_substrate_gdc_step_drain_fsm(
    uint32_t drain_state,
    uint32_t lock_held,
    uint64_t writer_fence_epoch,
    uint32_t inflight_waves,
    uint32_t active_bank_slots,
    uint32_t open_silicon_handles,
    uint32_t target_state
) {
    kont_gdc_lifecycle_state_t st;
    memset(&st, 0, sizeof(st));
    st.drain_state          = drain_state;
    st.lock_held            = lock_held;
    st.writer_fence_epoch   = writer_fence_epoch;
    st.inflight_waves       = inflight_waves;
    st.active_bank_slots    = active_bank_slots;
    st.open_silicon_handles = open_silicon_handles;
    kont_gdc_transition_result_t r = kont_gdc_step_drain_fsm(&st, target_state);
    return (r.admitted & 0xFFU) |
           ((r.next_state & 0xFFU) << 8) |
           ((r.http_status & 0xFFFU) << 16);
}

uint32_t kont_substrate_gdc_allow_fenced_write(
    uint32_t lock_held,
    uint64_t writer_fence_epoch,
    uint64_t committed_dir_epoch
) {
    return kont_gdc_allow_fenced_write(lock_held, writer_fence_epoch, committed_dir_epoch);
}
