/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H8b (RFC 5869 HKDF-SHA256 Authenticated Session Keys, Monotonic Rekey
 * Epoch, 3-Tier Transport Priority) & Lever H5b-par (Multi-Core Persistent
 * C11 Worker Pool Parallel Batch Fill / Hardware CRC32C-64 `Audit0ULP`)
 * (`csrc/include/kont_offheap_session.h`).
 *
 * Pure POSIX C11 — zero `-lcrypto` link dependency (`verify-portable-c11`).
 * Grounded in `ActorOffheapSessionAndParallelAuditSafety.lean` (10/10) and
 * CBMC `dev/proofs/cbmc/offheap-session-and-par-batch-c11/harness.c` (7/7).
 */

#ifndef KONT_OFFHEAP_SESSION_H
#define KONT_OFFHEAP_SESSION_H

#include "kont_shm_offheap_io.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_OH_TIER_REJECT_NO_AEAD 0
#define KONT_OH_TIER_SHM_BATCH      1
#define KONT_OH_TIER_OFFHEAP_AEAD   2
#define KONT_OH_TIER_MTLS_BIT31     3
#define KONT_OH_TIER_OFFHEAP_RAW    4

#define KONT_OH_MIN_BULK_BYTES      16384u    /* 16 KiB anti-negative-ROI gate */
#define KONT_OH_PAR_MIN_BYTES       1048576u  /* 1 MiB parallel pool threshold */
#define KONT_OH_PAR_MAX_WORKERS     16u
#define KONT_OH_SHA256_BYTES        32u
#define KONT_OH_HELLO_NONCE_BYTES   32u

/* --- Pure CBMC-verified policy & partition helpers (Lean 4 Thms 2-7, 9) --- */

static inline int32_t kont_oh_accept_rekey_epoch(uint64_t *cur_epoch, uint64_t cand_epoch) {
    if (!cur_epoch) {
        return 0;
    }
#ifdef MUTANT_REKEY_SATURATE_WRAP
    if (cand_epoch > *cur_epoch) {
        *cur_epoch = cand_epoch;
        return 1;
    }
    return 0;
#elif defined(MUTANT_REKEY_ALLOW_STALE)
    if (cand_epoch >= *cur_epoch && cand_epoch < UINT64_MAX) {
        *cur_epoch = cand_epoch;
        return 1;
    }
    return 0;
#else
    if (cand_epoch <= *cur_epoch || cand_epoch == UINT64_MAX) {
        return 0;
    }
    *cur_epoch = cand_epoch;
    return 1;
#endif
}

static inline int32_t kont_oh_select_tier(int32_t shm_ok, int32_t oh_ok,
                                          int32_t oh_aead_ready, int32_t mtls_ok,
                                          int32_t require_aead, uint32_t payload_bytes,
                                          uint32_t slab_count) {
#ifdef MUTANT_TIER_PREFER_MTLS_OVER_SHM
    if (mtls_ok) {
        return KONT_OH_TIER_MTLS_BIT31;
    }
#endif
    if (shm_ok) {
        return KONT_OH_TIER_SHM_BATCH;
    }
    int32_t bulk_ok = (payload_bytes >= KONT_OH_MIN_BULK_BYTES || slab_count >= 2u) ? 1 : 0;
    if (oh_ok && bulk_ok) {
        if (oh_aead_ready) {
            return KONT_OH_TIER_OFFHEAP_AEAD;
        }
#ifdef MUTANT_TIER_ALLOW_PLAINTEXT
        return KONT_OH_TIER_OFFHEAP_RAW;
#else
        if (!require_aead) {
            return KONT_OH_TIER_OFFHEAP_RAW;
        }
#endif
        if (mtls_ok) {
            return KONT_OH_TIER_MTLS_BIT31;
        }
        return KONT_OH_TIER_REJECT_NO_AEAD;
    }
    if (mtls_ok) {
        return KONT_OH_TIER_MTLS_BIT31;
    }
    if (oh_ok && oh_aead_ready) {
        return KONT_OH_TIER_OFFHEAP_AEAD;
    }
    if (oh_ok && !require_aead) {
        return KONT_OH_TIER_OFFHEAP_RAW;
    }
    return KONT_OH_TIER_REJECT_NO_AEAD;
}

static inline void kont_oh_par_slice_bounds(uint32_t count, uint32_t workers, uint32_t wid,
                                            uint32_t *out_lo, uint32_t *out_hi) {
    if (!out_lo || !out_hi || workers == 0u || wid >= workers) {
        if (out_lo) *out_lo = 0u;
        if (out_hi) *out_hi = 0u;
        return;
    }
    uint64_t lo = ((uint64_t)count * (uint64_t)wid) / (uint64_t)workers;
    uint64_t hi = ((uint64_t)count * (uint64_t)(wid + 1u)) / (uint64_t)workers;
#ifdef MUTANT_PAR_SLICE_GAP
    if (wid == 0u && hi > lo) {
        hi -= 1ULL;
    }
#endif
#ifdef MUTANT_PAR_SLICE_OVERLAP
    if (wid == 1u && lo > 0ULL) {
        lo -= 1ULL;
    }
#endif
    *out_lo = (uint32_t)lo;
    *out_hi = (uint32_t)hi;
}

static inline int32_t kont_oh_par_should_fanout(uint32_t count, uint32_t byte_len,
                                                uint32_t workers) {
#ifdef MUTANT_PAR_ALWAYS_FANOUT
    (void)count; (void)byte_len; (void)workers;
    return 1;
#else
    if (count < 2u || workers < 2u) {
        return 0;
    }
    uint64_t total = (uint64_t)count * (uint64_t)byte_len;
    return (total >= (uint64_t)KONT_OH_PAR_MIN_BYTES) ? 1 : 0;
#endif
}

/* --- Standalone FIPS 180-4 SHA-256 & RFC 5869 HKDF-SHA256 + CSPRNG --- */

int32_t kont_oh_random_bytes(uint8_t *out, size_t len);
void    kont_oh_sha256(const uint8_t *msg, size_t len, uint8_t out32[KONT_OH_SHA256_BYTES]);
void    kont_oh_hmac_sha256(const uint8_t *key, size_t key_len,
                            const uint8_t *msg, size_t msg_len,
                            uint8_t out32[KONT_OH_SHA256_BYTES]);
int32_t kont_oh_hkdf_sha256(const uint8_t *salt, size_t salt_len,
                            const uint8_t *ikm, size_t ikm_len,
                            const uint8_t *info, size_t info_len,
                            uint8_t *okm, size_t okm_len);

/* Derive domain-separated 32-byte AES-256-GCM session key binding:
 *   "kontinuum-offheap-h8-v1" | epoch_be64 | client_did | server_did | nc32 | ns32. */
int32_t kont_oh_derive_session_key(const uint8_t *shared_secret, size_t secret_len,
                                   uint64_t rekey_epoch,
                                   const char *client_did, const char *server_did,
                                   const uint8_t client_nonce[KONT_OH_HELLO_NONCE_BYTES],
                                   const uint8_t server_nonce[KONT_OH_HELLO_NONCE_BYTES],
                                   uint8_t out_key32[KONT_OH_KEY_BYTES]);

/* RFC 5869 Appendix A.1 Test Case 1 Known-Answer Self-Test (`1` = exact pass). */
int32_t kont_oh_hkdf_selftest(void);

/* --- Lever H5b-par: Persistent Multi-Core Parallel Batch SHM Ops --- */

int32_t  kont_shm_ring_fill_seal_batch_par(kont_shm_ring_t *ring, uint32_t count,
                                           uint32_t seed_base, uint32_t byte_len,
                                           uint32_t stream_id, uint32_t base_block_idx,
                                           int32_t compute_digest, uint32_t n_workers,
                                           uint64_t *out_4n);
uint32_t kont_shm_ring_pin_verify_unpin_batch_par(kont_shm_ring_t *ring, uint32_t count,
                                                  const uint64_t *in_4n, int32_t require_0ulp,
                                                  int32_t unpin_mode, uint32_t n_workers);

/* Direct off-heap raw address copy helpers for zero-GC expert / KV slab bridge. */
int32_t kont_shm_ring_copy_from_addr_seal(kont_shm_ring_t *ring, uint32_t slot_idx,
                                          uint64_t epoch, uint64_t src_addr,
                                          uint32_t len, uint32_t stream_id,
                                          uint32_t block_idx, int32_t compute_digest,
                                          uint64_t *out_digest64);
int32_t kont_shm_ring_copy_to_addr(kont_shm_ring_t *ring, uint32_t slot_idx,
                                   uint64_t epoch, uint64_t dst_addr, uint32_t max_len);

#ifdef __cplusplus
}
#endif

#endif /* KONT_OFFHEAP_SESSION_H */
