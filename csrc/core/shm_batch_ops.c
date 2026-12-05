/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H10a: Single-FFI-crossing batch SHM slab operations
 * (`csrc/core/shm_batch_ops.c`). Zero stuck `WRITING` slots on partial acquire
 * rollback (`ActorOffheapBioAndShmBatchSafety.lean` Thm 3).
 */

#include "kont_shm_offheap_io.h"

static void rollback_batch(kont_shm_ring_t *ring, const uint64_t *out_4n, uint32_t m) {
    for (uint32_t j = 0u; j < m; ++j) {
        uint64_t ep = out_4n[4u * j];
        uint32_t sl = (uint32_t)(out_4n[4u * j + 1u] >> 32);
        kont_shm_ring_abort_write(ring, sl, ep);
    }
}

int32_t kont_shm_ring_acquire_seal_raw_batch(kont_shm_ring_t *ring, uint32_t count,
                                             uint32_t byte_len, uint32_t stream_id,
                                             uint32_t base_block_idx, int32_t compute_digest,
                                             uint64_t *out_4n) {
    if (!ring || !out_4n || count == 0u || count > KONT_SHM_MAX_BATCH ||
        byte_len > kont_shm_ring_slot_bytes(ring)) {
        return 0;
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint32_t sl = 0u;
        uint64_t ep = 0ULL;
        if (!kont_shm_ring_acquire_write(ring, &sl, &ep)) {
            rollback_batch(ring, out_4n, i);
            return 0;
        }
        out_4n[4u * i] = ep;
        out_4n[4u * i + 1u] = (((uint64_t)sl) << 32) | (uint64_t)byte_len;
        out_4n[4u * i + 2u] = 0ULL;
        out_4n[4u * i + 3u] = (uint64_t)(base_block_idx + i);
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = out_4n[4u * i];
        uint32_t sl = (uint32_t)(out_4n[4u * i + 1u] >> 32);
        uint32_t bidx = (uint32_t)out_4n[4u * i + 3u];
        uint64_t dig = 0ULL;
        if (!kont_shm_ring_seal_raw(ring, sl, ep, byte_len, stream_id, bidx,
                                    compute_digest, &dig)) {
            for (uint32_t j = i; j < count; ++j) {
                kont_shm_ring_abort_write(ring, (uint32_t)(out_4n[4u * j + 1u] >> 32), out_4n[4u * j]);
            }
            return 0;
        }
        out_4n[4u * i + 2u] = dig;
    }
    return 1;
}

int32_t kont_shm_ring_fill_seal_batch(kont_shm_ring_t *ring, uint32_t count,
                                      uint32_t seed_base, uint32_t byte_len,
                                      uint32_t stream_id, uint32_t base_block_idx,
                                      int32_t compute_digest, uint64_t *out_4n) {
    if (!ring || !out_4n || count == 0u || count > KONT_SHM_MAX_BATCH ||
        byte_len > kont_shm_ring_slot_bytes(ring)) {
        return 0;
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint32_t sl = 0u;
        uint64_t ep = 0ULL;
        if (!kont_shm_ring_acquire_write(ring, &sl, &ep)) {
            rollback_batch(ring, out_4n, i);
            return 0;
        }
        out_4n[4u * i] = ep;
        out_4n[4u * i + 1u] = (((uint64_t)sl) << 32) | (uint64_t)byte_len;
        out_4n[4u * i + 3u] = (uint64_t)(base_block_idx + i);
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = out_4n[4u * i];
        uint32_t sl = (uint32_t)(out_4n[4u * i + 1u] >> 32);
        uint32_t bidx = (uint32_t)out_4n[4u * i + 3u];
        uint64_t dig = 0ULL;
        if (!kont_shm_ring_fill_pattern_and_seal(ring, sl, ep, (seed_base + i) & 0xFFu,
                                                 byte_len, stream_id, bidx,
                                                 compute_digest, &dig)) {
            for (uint32_t j = i; j < count; ++j) {
                kont_shm_ring_abort_write(ring, (uint32_t)(out_4n[4u * j + 1u] >> 32), out_4n[4u * j]);
            }
            return 0;
        }
        out_4n[4u * i + 2u] = dig;
    }
    return 1;
}

uint32_t kont_shm_ring_pin_verify_unpin_batch(kont_shm_ring_t *ring, uint32_t count,
                                              const uint64_t *in_4n, int32_t require_0ulp,
                                              int32_t unpin_mode) {
    if (!ring || !in_4n || count == 0u || count > KONT_SHM_MAX_BATCH) {
        return 0u;
    }
    uint32_t ok_n = 0u;
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = in_4n[4u * i];
        uint32_t sl = (uint32_t)(in_4n[4u * i + 1u] >> 32);
        uint64_t dig = in_4n[4u * i + 2u];
        if (kont_shm_ring_try_pin(ring, sl, ep)) {
            int32_t good = require_0ulp
                               ? kont_shm_ring_verify_digest64(ring, sl, ep, dig, 1)
                               : 1;
            if (good) {
                ++ok_n;
            }
            kont_shm_ring_unpin(ring, sl, good ? unpin_mode : KONT_SHM_UNPIN_RECYCLE);
        }
    }
    return ok_n;
}
