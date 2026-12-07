/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Pure C11 Single-Source Contract for ADR-0133:
 * Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff Engine
 * (`Runtime.emmu +graceful-drain-checkpoint`).
 *
 * Extreme Separation of Gerbil-Scheme and C Frameworks:
 *   - Pure C11 contract header with ZERO policy overrides (`policy_bits == 0`),
 *     ZERO env-var reads, ZERO OpenSSL/libcrypto dependencies, ZERO Objective-C/Metal
 *     headers, and ZERO hardcoded model names or layer counts.
 *   - Composes directly with `kont_emmu_durable_streaming_checkpoint.h` (`ADR-0132`):
 *     adds POSIX `flock(LOCK_EX | LOCK_NB)` single-writer fencing, monotonic
 *     `writer_fence_epoch`, 4-state Drain Lifecycle FSM (`ACTIVE -> DRAINING ->
 *     SEALED -> STOPPED`), zombie old-writer rejection, and FIPS 180-4 SHA-256
 *     sealed live checkpoint handoff tickets.
 */

#ifndef KONT_EMMU_GRACEFUL_DRAIN_CHECKPOINT_H
#define KONT_EMMU_GRACEFUL_DRAIN_CHECKPOINT_H

#include <stdint.h>
#include <stddef.h>

#include "kont_emmu_durable_streaming_checkpoint.h"

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Wire Magic, Format Version & Capability Bitmask
 * ========================================================================= */

#define KONT_GDC_TICKET_MAGIC           0x4B474443U /* "KGDC" */
#define KONT_GDC_TICKET_VERSION         1U
#define KONT_GDC_TICKET_PAYLOAD_BYTES   72U
#define KONT_GDC_SEAL_BYTES             32U
#define KONT_GDC_SEAL_HEX_BYTES         64U

#define KONT_GDC_CAP_KERNEL_FLOCK       (1U << 0)
#define KONT_GDC_CAP_FENCE_EPOCH        (1U << 1)
#define KONT_GDC_CAP_DRAIN_FSM          (1U << 2)
#define KONT_GDC_CAP_HANDOFF_SEAL       (1U << 3)
#define KONT_GDC_CAP_ZOMBIE_GUARD       (1U << 4)
#define KONT_GDC_CAPS_ALL               (KONT_GDC_CAP_KERNEL_FLOCK | \
                                         KONT_GDC_CAP_FENCE_EPOCH  | \
                                         KONT_GDC_CAP_DRAIN_FSM    | \
                                         KONT_GDC_CAP_HANDOFF_SEAL | \
                                         KONT_GDC_CAP_ZOMBIE_GUARD) /* 31 */

/* =========================================================================
 * 2. Explicit Lifecycle, Lock, Admission & Handoff Enums
 * ========================================================================= */

typedef enum kont_gdc_drain_state {
    KONT_GDC_STATE_ACTIVE   = 0,
    KONT_GDC_STATE_DRAINING = 1,
    KONT_GDC_STATE_SEALED   = 2,
    KONT_GDC_STATE_STOPPED  = 3
} kont_gdc_drain_state_t;

typedef enum kont_gdc_lock_status {
    KONT_GDC_LOCK_ACQUIRED     = 0,
    KONT_GDC_LOCK_CONTENDED    = 1,
    KONT_GDC_LOCK_INVALID_PATH = 2,
    KONT_GDC_LOCK_IO_ERROR     = 3,
    KONT_GDC_LOCK_STALE_EPOCH  = 4
} kont_gdc_lock_status_t;

typedef enum kont_gdc_admission {
    KONT_GDC_ADMIT_OK              = 0,
    KONT_GDC_REJECT_DRAINING       = 1,
    KONT_GDC_REJECT_STOPPED        = 2,
    KONT_GDC_REJECT_LOCK_NOT_HELD  = 3,
    KONT_GDC_REJECT_STALE_EPOCH    = 4,
    KONT_GDC_REJECT_INVALID_STATE  = 5
} kont_gdc_admission_t;

typedef enum kont_gdc_handoff_status {
    KONT_GDC_HANDOFF_OK                = 0,
    KONT_GDC_HANDOFF_SEAL_MISMATCH     = 1,
    KONT_GDC_HANDOFF_STALE_EPOCH       = 2,
    KONT_GDC_HANDOFF_STATE_NOT_SEALED  = 3,
    KONT_GDC_HANDOFF_UNSEALED_SESSIONS = 4,
    KONT_GDC_HANDOFF_LEAKED_HANDLES    = 5,
    KONT_GDC_HANDOFF_DIR_MISMATCH      = 6,
    KONT_GDC_HANDOFF_INVALID           = 7
} kont_gdc_handoff_status_t;

/* =========================================================================
 * 3. Deterministic State, Ticket & Result Structs
 * ========================================================================= */

typedef struct kont_gdc_lifecycle_state {
    uint32_t drain_state;
    uint32_t lock_held;            /* 1 iff POSIX flock(LOCK_EX|LOCK_NB) held */
    uint32_t owner_pid;
    uint32_t _pad0;
    uint64_t writer_fence_epoch;   /* strictly monotonic >= 1 while locked */
    uint32_t inflight_waves;
    uint32_t active_bank_slots;
    uint32_t open_silicon_handles;
    uint32_t sealed_sessions_count;
} kont_gdc_lifecycle_state_t;

typedef struct kont_gdc_handoff_ticket {
    uint32_t magic;
    uint32_t format_version;
    uint32_t source_pid;
    uint32_t source_drain_state;        /* must be KONT_GDC_STATE_SEALED */
    uint64_t source_fence_epoch;        /* >= 1 */
    uint64_t target_min_epoch;          /* >= source_fence_epoch + 1 */
    uint32_t sealed_sessions_count;
    uint32_t quarantined_sessions_count;/* <= sealed_sessions_count */
    uint32_t remaining_active_slots;    /* must be 0 */
    uint32_t remaining_open_handles;    /* must be 0 */
    uint32_t remaining_inflight_waves;  /* must be 0 */
    uint32_t _reserved;
    uint64_t directory_digest;          /* SHA-256 LE64 of checkpoint dir */
    uint64_t sessions_merkle_root;      /* canonical digest of sealed sessions */
    uint8_t  seal_sha256[KONT_GDC_SEAL_BYTES];
} kont_gdc_handoff_ticket_t;

typedef struct kont_gdc_transition_result {
    uint32_t admitted;      /* 1 = allowed, 0 = rejected fail-closed */
    uint32_t next_state;    /* kont_gdc_drain_state_t */
    uint32_t http_status;   /* 200, 409, 503, 400 */
    uint32_t code;          /* kont_gdc_admission_t */
    uint32_t policy_bits;   /* ALWAYS 0 */
} kont_gdc_transition_result_t;

typedef struct kont_gdc_handoff_verify_result {
    uint32_t admitted;           /* 1 = handoff accepted, 0 = fail-closed */
    uint32_t status;             /* kont_gdc_handoff_status_t */
    uint32_t http_status;        /* 200, 409, 422 */
    uint32_t _pad0;
    uint64_t target_fence_epoch;
    uint32_t policy_bits;        /* ALWAYS 0 */
} kont_gdc_handoff_verify_result_t;

/* =========================================================================
 * 4. Deterministic 72-Byte Little-Endian Ticket Serialization
 * ========================================================================= */

static inline void kont_gdc_put_le32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xFFU);
    dst[1] = (uint8_t)((v >> 8) & 0xFFU);
    dst[2] = (uint8_t)((v >> 16) & 0xFFU);
    dst[3] = (uint8_t)((v >> 24) & 0xFFU);
}

static inline void kont_gdc_put_le64(uint8_t *dst, uint64_t v) {
    dst[0] = (uint8_t)(v & 0xFFU);
    dst[1] = (uint8_t)((v >> 8) & 0xFFU);
    dst[2] = (uint8_t)((v >> 16) & 0xFFU);
    dst[3] = (uint8_t)((v >> 24) & 0xFFU);
    dst[4] = (uint8_t)((v >> 32) & 0xFFU);
    dst[5] = (uint8_t)((v >> 40) & 0xFFU);
    dst[6] = (uint8_t)((v >> 48) & 0xFFU);
    dst[7] = (uint8_t)((v >> 56) & 0xFFU);
}

static inline void kont_gdc_canonical_ticket_serialize(
    const kont_gdc_handoff_ticket_t *t,
    uint8_t out[KONT_GDC_TICKET_PAYLOAD_BYTES]
) {
    kont_gdc_put_le32(out +  0, t->magic);
    kont_gdc_put_le32(out +  4, t->format_version);
    kont_gdc_put_le32(out +  8, t->source_pid);
    kont_gdc_put_le32(out + 12, t->source_drain_state);
    kont_gdc_put_le64(out + 16, t->source_fence_epoch);
    kont_gdc_put_le64(out + 24, t->target_min_epoch);
    kont_gdc_put_le32(out + 32, t->sealed_sessions_count);
    kont_gdc_put_le32(out + 36, t->quarantined_sessions_count);
    kont_gdc_put_le32(out + 40, t->remaining_active_slots);
    kont_gdc_put_le32(out + 44, t->remaining_open_handles);
    kont_gdc_put_le32(out + 48, t->remaining_inflight_waves);
    kont_gdc_put_le32(out + 52, 0U);
    kont_gdc_put_le64(out + 56, t->directory_digest);
    kont_gdc_put_le64(out + 64, t->sessions_merkle_root);
}

/* =========================================================================
 * 5. Pure Single-Source Request Admission, Drain FSM & Zombie Write Guard
 * ========================================================================= */

/*
 * Request admission under kernel lock & Drain FSM:
 *   - Fails closed 409 if lock_held == 0.
 *   - Fails closed 409 if writer_fence_epoch == 0 or req_fence_epoch != writer_fence_epoch
 *     (when req_fence_epoch > 0; req_fence_epoch == 0 uses current daemon epoch).
 *   - ACTIVE: admits both new starts and in-flight resumes (200).
 *   - DRAINING: rejects new starts fail-closed 503; admits resumes (200) so
 *     live SSE sessions finish cleanly and seal to Dual-Slot A/B storage.
 *   - SEALED / STOPPED: rejects all requests fail-closed 503.
 */
static inline kont_gdc_transition_result_t kont_gdc_admit_request(
    const kont_gdc_lifecycle_state_t *st,
    uint32_t is_new_start,
    uint64_t req_fence_epoch
) {
    kont_gdc_transition_result_t r;
    r.admitted    = 0U;
    r.next_state  = st->drain_state;
    r.http_status = 503U;
    r.code        = KONT_GDC_REJECT_INVALID_STATE;
    r.policy_bits = 0U;

    if (st->drain_state > KONT_GDC_STATE_STOPPED) {
        r.http_status = 400U;
        r.code        = KONT_GDC_REJECT_INVALID_STATE;
        return r;
    }
    if (st->drain_state == KONT_GDC_STATE_SEALED ||
        st->drain_state == KONT_GDC_STATE_STOPPED) {
        r.http_status = 503U;
        r.code        = KONT_GDC_REJECT_STOPPED;
        return r;
    }
    if (st->lock_held == 0U) {
        r.http_status = 409U;
        r.code        = KONT_GDC_REJECT_LOCK_NOT_HELD;
        return r;
    }
    if (st->writer_fence_epoch == 0U ||
        (req_fence_epoch != 0U && req_fence_epoch != st->writer_fence_epoch)) {
        r.http_status = 409U;
        r.code        = KONT_GDC_REJECT_STALE_EPOCH;
        return r;
    }
    if (st->drain_state == KONT_GDC_STATE_DRAINING) {
        if (is_new_start != 0U) {
            r.http_status = 503U;
            r.code        = KONT_GDC_REJECT_DRAINING;
            return r;
        }
        r.admitted    = 1U;
        r.http_status = 200U;
        r.code        = KONT_GDC_ADMIT_OK;
        return r;
    }
    /* KONT_GDC_STATE_ACTIVE */
    r.admitted    = 1U;
    r.http_status = 200U;
    r.code        = KONT_GDC_ADMIT_OK;
    return r;
}

/*
 * Strictly Monotone Drain Lifecycle FSM:
 *   ACTIVE   -> DRAINING (requires lock_held == 1 && writer_fence_epoch >= 1)
 *   DRAINING -> SEALED   (requires lock_held == 1 && inflight_waves == 0 &&
 *                         active_bank_slots == 0 && open_silicon_handles == 0)
 *   SEALED   -> STOPPED  (requires lock_held == 0 — kernel flock MUST be released!)
 * All other transitions (including any backward resurrection) fail closed 409.
 */
static inline kont_gdc_transition_result_t kont_gdc_step_drain_fsm(
    const kont_gdc_lifecycle_state_t *st,
    uint32_t target_state
) {
    kont_gdc_transition_result_t r;
    r.admitted    = 0U;
    r.next_state  = st->drain_state;
    r.http_status = 409U;
    r.code        = KONT_GDC_REJECT_INVALID_STATE;
    r.policy_bits = 0U;

    if (st->drain_state > KONT_GDC_STATE_STOPPED ||
        target_state > KONT_GDC_STATE_STOPPED) {
        r.http_status = 400U;
        return r;
    }

    if (st->drain_state == KONT_GDC_STATE_ACTIVE &&
        target_state == KONT_GDC_STATE_DRAINING) {
        if (st->lock_held == 0U) {
            r.code = KONT_GDC_REJECT_LOCK_NOT_HELD;
            return r;
        }
        if (st->writer_fence_epoch == 0U) {
            r.code = KONT_GDC_REJECT_STALE_EPOCH;
            return r;
        }
        r.admitted    = 1U;
        r.next_state  = KONT_GDC_STATE_DRAINING;
        r.http_status = 200U;
        r.code        = KONT_GDC_ADMIT_OK;
        return r;
    }

    if (st->drain_state == KONT_GDC_STATE_DRAINING &&
        target_state == KONT_GDC_STATE_SEALED) {
        if (st->lock_held == 0U) {
            r.code = KONT_GDC_REJECT_LOCK_NOT_HELD;
            return r;
        }
        if (st->writer_fence_epoch == 0U) {
            r.code = KONT_GDC_REJECT_STALE_EPOCH;
            return r;
        }
        if (st->inflight_waves != 0U ||
            st->active_bank_slots != 0U ||
            st->open_silicon_handles != 0U) {
            r.http_status = 409U;
            r.code        = KONT_GDC_REJECT_DRAINING;
            return r;
        }
        r.admitted    = 1U;
        r.next_state  = KONT_GDC_STATE_SEALED;
        r.http_status = 200U;
        r.code        = KONT_GDC_ADMIT_OK;
        return r;
    }

    if (st->drain_state == KONT_GDC_STATE_SEALED &&
        target_state == KONT_GDC_STATE_STOPPED) {
        if (st->lock_held != 0U) {
            r.http_status = 409U;
            r.code        = KONT_GDC_REJECT_INVALID_STATE;
            return r;
        }
        r.admitted    = 1U;
        r.next_state  = KONT_GDC_STATE_STOPPED;
        r.http_status = 200U;
        r.code        = KONT_GDC_ADMIT_OK;
        return r;
    }

    return r;
}

/*
 * Zombie old-writer fence guard:
 * Returns 1 iff writer holds the kernel lock and its fence epoch is >= the
 * latest committed directory epoch (and both are >= 1).
 */
static inline uint32_t kont_gdc_allow_fenced_write(
    uint32_t lock_held,
    uint64_t writer_fence_epoch,
    uint64_t committed_dir_epoch
) {
    if (lock_held == 0U) return 0U;
    if (writer_fence_epoch == 0U) return 0U;
    if (writer_fence_epoch < committed_dir_epoch) return 0U;
    return 1U;
}

/* =========================================================================
 * 6. Cryptographically-Sealed Live Handoff Ticket Verification
 * ========================================================================= */

static inline kont_gdc_handoff_verify_result_t kont_gdc_verify_handoff_ticket(
    const kont_gdc_handoff_ticket_t *t,
    const uint8_t computed_sha256[KONT_GDC_SEAL_BYTES],
    uint32_t target_lock_held,
    uint64_t target_fence_epoch,
    uint64_t expected_directory_digest,
    uint32_t rehydrated_sessions_count
) {
    kont_gdc_handoff_verify_result_t r;
    r.admitted           = 0U;
    r.status             = KONT_GDC_HANDOFF_INVALID;
    r.http_status        = 422U;
    r._pad0              = 0U;
    r.target_fence_epoch = target_fence_epoch;
    r.policy_bits        = 0U;

    if (t->magic != KONT_GDC_TICKET_MAGIC ||
        t->format_version != KONT_GDC_TICKET_VERSION) {
        r.status      = KONT_GDC_HANDOFF_INVALID;
        r.http_status = 422U;
        return r;
    }
    if (t->source_drain_state != KONT_GDC_STATE_SEALED) {
        r.status      = KONT_GDC_HANDOFF_STATE_NOT_SEALED;
        r.http_status = 409U;
        return r;
    }
    if (t->remaining_active_slots != 0U ||
        t->remaining_open_handles != 0U ||
        t->remaining_inflight_waves != 0U) {
        r.status      = KONT_GDC_HANDOFF_LEAKED_HANDLES;
        r.http_status = 409U;
        return r;
    }
    if (t->quarantined_sessions_count > t->sealed_sessions_count) {
        r.status      = KONT_GDC_HANDOFF_INVALID;
        r.http_status = 422U;
        return r;
    }
    if (t->directory_digest != expected_directory_digest) {
        r.status      = KONT_GDC_HANDOFF_DIR_MISMATCH;
        r.http_status = 409U;
        return r;
    }
    if (target_lock_held == 0U ||
        t->source_fence_epoch == 0U ||
        t->target_min_epoch <= t->source_fence_epoch ||
        target_fence_epoch <= t->source_fence_epoch ||
        target_fence_epoch < t->target_min_epoch) {
        r.status      = KONT_GDC_HANDOFF_STALE_EPOCH;
        r.http_status = 409U;
        return r;
    }
    /* Constant-time 32-byte FIPS 180-4 SHA-256 verification */
    if (kont_dsc_ct_eq_seal(t->seal_sha256, computed_sha256) == 0U) {
        r.status      = KONT_GDC_HANDOFF_SEAL_MISMATCH;
        r.http_status = 422U;
        return r;
    }
    if (rehydrated_sessions_count < t->sealed_sessions_count) {
        r.status      = KONT_GDC_HANDOFF_UNSEALED_SESSIONS;
        r.http_status = 409U;
        return r;
    }

    r.admitted           = 1U;
    r.status             = KONT_GDC_HANDOFF_OK;
    r.http_status        = 200U;
    r.target_fence_epoch = target_fence_epoch;
    r.policy_bits        = 0U;
    return r;
}

/* =========================================================================
 * 7. Plane-1 Native C11 Runtime Exports (implemented in
 *    `csrc/core/substrate_graceful_drain_checkpoint.c`, zero OpenSSL)
 * ========================================================================= */

uint32_t kont_substrate_gdc_caps(void);

/*
 * Acquire non-blocking exclusive POSIX kernel lock (`flock(LOCK_EX | LOCK_NB)`).
 * Returns fd >= 0 on success, -1 if contended (`EWOULDBLOCK`/`EAGAIN`), -2 on error.
 */
int kont_substrate_gdc_try_acquire_lock(const char *lock_path);

/* Release POSIX kernel lock and close fd. Returns 0 on success, -1 on invalid fd. */
int kont_substrate_gdc_release_lock(int fd);

/* Return current OS process ID. */
uint32_t kont_substrate_gdc_current_pid(void);

/* Deterministic LE64 directory digest via pure-C11 FIPS 180-4 SHA-256. */
uint64_t kont_substrate_gdc_directory_digest(const char *dir_path);

/* Seal 72B handoff ticket via pure-C11 FIPS 180-4 SHA-256 into 64-char hex. */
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
);

/*
 * Verify signed handoff ticket via pure-C11 FIPS 180-4 SHA-256 and
 * `kont_gdc_verify_handoff_ticket`.
 * Returns packed uint32_t:
 *   bits  0.. 7: admitted (0 or 1)
 *   bits  8..15: kont_gdc_handoff_status_t
 *   bits 16..27: http_status (200/409/422)
 */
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
);

/*
 * Packed admission check:
 *   bits  0.. 7: admitted (0 or 1)
 *   bits  8..15: kont_gdc_admission_t
 *   bits 16..27: http_status (200/409/503/400)
 */
uint32_t kont_substrate_gdc_admit_request(
    uint32_t drain_state,
    uint32_t lock_held,
    uint64_t writer_fence_epoch,
    uint32_t is_new_start,
    uint64_t req_fence_epoch
);

/*
 * Packed Drain FSM transition:
 *   bits  0.. 7: admitted (0 or 1)
 *   bits  8..15: next_state
 *   bits 16..27: http_status (200/409/400)
 */
uint32_t kont_substrate_gdc_step_drain_fsm(
    uint32_t drain_state,
    uint32_t lock_held,
    uint64_t writer_fence_epoch,
    uint32_t inflight_waves,
    uint32_t active_bank_slots,
    uint32_t open_silicon_handles,
    uint32_t target_state
);

uint32_t kont_substrate_gdc_allow_fenced_write(
    uint32_t lock_held,
    uint64_t writer_fence_epoch,
    uint64_t committed_dir_epoch
);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GRACEFUL_DRAIN_CHECKPOINT_H */
