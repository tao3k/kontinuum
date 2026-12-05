/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H17 (Single-Flight Continuation Forest & Cross-Tenant `<think>` Sub-Tree
 * Memoization — Bit-30 opcode 14, 64B envelope) & Lever H16a (Pluggable
 * Kernel-Bypass Off-Heap Transport ABI `kont_oh_transport_ops_t` with Mandatory
 * Single-Image Provenance & Boot-Time KAT Admission)
 * (`csrc/include/kont_single_flight.h`).
 *
 * Pure POSIX C11 — zero `-lcrypto` / `-luring` / `-libverbs` static link deps.
 * Grounded in `ActorSingleFlightAndTransportAbiSafety.lean` (10/10, 0 sorryAx)
 * and CBMC `single-flight-and-transport-abi-c11/harness.c` (8/8 mutants).
 */

#ifndef KONT_SINGLE_FLIGHT_H
#define KONT_SINGLE_FLIGHT_H

#include "kont_offheap_session.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* --- Lever H17: Single-Flight Continuation Forest --- */

#define KONT_SF_KEY_BYTES         32u
#define KONT_SF_WIRE_BYTES        64u  /* opcode 14 FLIGHT_JOIN, fits 64x in 4 KiB scratch */

/* Flight lifecycle states. */
#define KONT_SF_ST_IDLE           0u
#define KONT_SF_ST_IN_FLIGHT      1u
#define KONT_SF_ST_COMPLETED      2u
#define KONT_SF_ST_FAILED         3u
#define KONT_SF_ST_POISONED       4u

/* Join roles returned by `kont_sf_step_join`. */
#define KONT_SF_ROLE_LEADER       0
#define KONT_SF_ROLE_FOLLOWER     1
#define KONT_SF_ROLE_MEMO_HIT     2
#define KONT_SF_ROLE_BYPASS       3

/* Wire verbs (opcode 14). */
#define KONT_SF_VERB_JOIN         0u
#define KONT_SF_VERB_PUBLISH      1u
#define KONT_SF_VERB_RETRACT      2u

/* Wire statuses (opcode 14). */
#define KONT_SF_WIRE_LEADER       0u
#define KONT_SF_WIRE_HIT          1u
#define KONT_SF_WIRE_ABORTED      2u
#define KONT_SF_WIRE_POISONED     3u
#define KONT_SF_WIRE_BYPASS       4u

/* `decode_flags` bit assignments (enforces strict C4 x C2 mode isolation). */
#define KONT_SF_FLAG_AUDIT_0ULP   1u
#define KONT_SF_FLAG_DETERMINISTIC 2u

static inline uint32_t kont_sf_make_decode_flags(int32_t audit_0ulp, int32_t deterministic,
                                                 uint32_t temp_bits16) {
    return (audit_0ulp ? KONT_SF_FLAG_AUDIT_0ULP : 0u)
         | (deterministic ? KONT_SF_FLAG_DETERMINISTIC : 0u)
         | ((temp_bits16 & 0xFFFFu) << 16);
}

static inline int32_t kont_sf_eligible(int32_t opaque_top, int32_t deterministic) {
#ifndef MUTANT_SF_ALLOW_OPAQUE
    if (opaque_top) {
        return 0;
    }
#else
    (void)opaque_top;
#endif
#ifndef MUTANT_SF_ALLOW_NONDET
    if (!deterministic) {
        return 0;
    }
#else
    (void)deterministic;
#endif
    return 1;
}

static inline int32_t kont_sf_valid_under_retraction(uint64_t zone_mask, uint64_t fact_kt,
                                                     uint64_t dirty_zone_mask,
                                                     uint64_t max_valid_kt) {
    if (fact_kt > max_valid_kt) {
        return 0;
    }
    if ((zone_mask & dirty_zone_mask) != 0ULL) {
        return 0;
    }
    return 1;
}

static inline int32_t kont_sf_step_join(uint32_t cur_state, int32_t eligible, int32_t valid,
                                        uint32_t *out_next_state) {
    if (!eligible) {
        if (out_next_state) *out_next_state = cur_state;
        return KONT_SF_ROLE_BYPASS;
    }
    if (cur_state == KONT_SF_ST_IN_FLIGHT) {
        if (out_next_state) *out_next_state = KONT_SF_ST_IN_FLIGHT;
#ifdef MUTANT_SF_ALLOW_TWO_LEADERS
        return KONT_SF_ROLE_LEADER;
#else
        return KONT_SF_ROLE_FOLLOWER;
#endif
    }
    if (cur_state == KONT_SF_ST_COMPLETED) {
#ifdef MUTANT_SF_SERVE_POISONED_MEMO
        if (out_next_state) *out_next_state = KONT_SF_ST_COMPLETED;
        return KONT_SF_ROLE_MEMO_HIT;
#else
        if (valid) {
            if (out_next_state) *out_next_state = KONT_SF_ST_COMPLETED;
            return KONT_SF_ROLE_MEMO_HIT;
        }
#endif
    }
    if (out_next_state) *out_next_state = KONT_SF_ST_IN_FLIGHT;
    return KONT_SF_ROLE_LEADER;
}

/* Compute domain-separated 32-byte composite single-flight key:
 * SHA256("kont-sf-v1" | zone_bpe_root32 | edb_digest64 | model_digest64
 *        | u32(quant_mode) | u32(decode_flags) | u64(seed) | u64(fact_kt)). */
int32_t kont_sf_compute_key(const uint8_t zone_root32[32], uint64_t edb_digest,
                            uint64_t model_digest, uint32_t quant_mode,
                            uint32_t decode_flags, uint64_t seed, uint64_t fact_kt,
                            uint8_t out_key32[32]);

/* --- Lever H16a: Pluggable Kernel-Bypass Off-Heap Transport ABI --- */

#define KONT_TP_REJECT_NO_AEAD    0
#define KONT_TP_SHM_BATCH         1
#define KONT_TP_RDMA_TB5          2
#define KONT_TP_IO_URING_KTLS     3
#define KONT_TP_POSIX_TCP_AEAD    4
#define KONT_TP_MTLS_BIT31        5

#define KONT_TP_BYPASS_MIN_BYTES  65536u /* 64 KiB anti-negative-ROI threshold */
#define KONT_TP_ABI_VERSION       1u

typedef struct {
    int32_t present;
    int32_t provenance_ok; /* single-image dladdr.dli_fbase, NO RTLD_DEFAULT */
    int32_t kat_ok;        /* boot-time Known-Answer Self-Test + bad-tag reject */
    int32_t aead_ok;       /* hardware/kernel AES-256-GCM available */
} kont_tp_caps_t;

/* Portable function-pointer vtable for future Linux io_uring+kTLS & macOS TB5
 * RDMA off-heap transport plugins over 4096B-aligned `kont_shm_slab_ring_t`. */
typedef struct {
    uint32_t    abi_version;
    int32_t     driver_id;
    const char *name;
    int32_t (*probe_caps)(kont_tp_caps_t *out_caps);
    int32_t (*register_ring)(kont_shm_ring_t *ring, void **out_mr_handle);
    void    (*unregister_ring)(void *mr_handle);
    int32_t (*send_batch)(void *conn, uint32_t count, const uint64_t *in_4n,
                          uint32_t stream_id, int32_t unpin_mode);
    int32_t (*flush)(void *conn, uint32_t timeout_ms);
} kont_oh_transport_ops_t;

static inline int32_t kont_tp_bypass_admissible(kont_tp_caps_t c, int32_t require_aead,
                                                uint32_t payload_bytes) {
    if (!c.present) return 0;
#ifndef MUTANT_TP_SKIP_PROVENANCE
    if (!c.provenance_ok) return 0;
#endif
#ifndef MUTANT_TP_SKIP_KAT
    if (!c.kat_ok) return 0;
#endif
#ifndef MUTANT_TP_ALLOW_UNENCRYPTED_BYPASS
    if (require_aead && !c.aead_ok) return 0;
#endif
#ifndef MUTANT_TP_BYPASS_TINY_PAYLOAD
    if (payload_bytes < KONT_TP_BYPASS_MIN_BYTES) return 0;
#endif
    return 1;
}

static inline int32_t kont_tp_select_driver(int32_t shm_eligible, int32_t require_aead,
                                            kont_tp_caps_t rdma, kont_tp_caps_t iou,
                                            kont_tp_caps_t tcp, int32_t mtls_eligible,
                                            uint32_t payload_bytes, uint32_t slab_count) {
    if (shm_eligible) {
        return KONT_TP_SHM_BATCH;
    }
    if (kont_tp_bypass_admissible(rdma, require_aead, payload_bytes)) {
        return KONT_TP_RDMA_TB5;
    }
    if (kont_tp_bypass_admissible(iou, require_aead, payload_bytes)) {
        return KONT_TP_IO_URING_KTLS;
    }
    if (tcp.present && tcp.provenance_ok && tcp.kat_ok && (!require_aead || tcp.aead_ok) &&
        (payload_bytes >= KONT_OH_MIN_BULK_BYTES || slab_count >= 2u)) {
        return KONT_TP_POSIX_TCP_AEAD;
    }
    if (mtls_eligible) {
        return KONT_TP_MTLS_BIT31;
    }
    return KONT_TP_REJECT_NO_AEAD;
}

/* Runtime driver descriptor & live host capability probe (zero RTLD_DEFAULT!). */
const kont_oh_transport_ops_t *kont_tp_posix_tcp_ops(void);
/* out12 = [rdma(4), iou(4), tcp(4)] of (present, provenance_ok, kat_ok, aead_ok). */
int32_t kont_tp_probe_host_caps(int32_t out12[12]);
const char *kont_tp_driver_name(int32_t driver_id);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SINGLE_FLIGHT_H */
