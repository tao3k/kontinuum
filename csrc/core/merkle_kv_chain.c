/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H14a: Bi-Temporal Causal Merkle KV-Prefix SHA-256 Chain
 * (`csrc/core/merkle_kv_chain.c`).
 *
 * Each step compresses exactly 44 bytes (`prev32 | u32(zone_id) | u64(digest64)`)
 * — a single FIPS 180-4 SHA-256 compression block (`44 < 56` padding cutoff) —
 * reusing `kont_oh_sha256` with zero `-lcrypto` link dependency.
 * Grounded in `ActorWorkStealAndMerkleKvSafety.lean` (Thms 4-10) & CBMC (7/7).
 */

#include "kont_merkle_kv.h"

#include <string.h>

int32_t kont_merkle_kv_compute_chain(uint64_t model_digest, uint32_t quant_mode,
                                     uint32_t count, const uint32_t *zone_ids,
                                     const uint64_t *block_digests, uint8_t *out_32n) {
    if (count == 0u) {
        return 1;
    }
    if (count > KONT_MKV_MAX_BLOCKS || !zone_ids || !block_digests || !out_32n) {
        return 0;
    }
    /* Domain seed: SHA256("kont-mkv-v1" | u64_be(model_digest) | u32_be(quant_mode)). */
    static const uint8_t dom[11] = {
        'k', 'o', 'n', 't', '-', 'm', 'k', 'v', '-', 'v', '1'
    };
    uint8_t seed_buf[23];
    memcpy(seed_buf, dom, 11u);
    kont_oh_write_u64_be(seed_buf + 11u, model_digest);
    kont_oh_write_u32_be(seed_buf + 19u, quant_mode);
    uint8_t prev[KONT_MKV_HASH_BYTES];
    kont_oh_sha256(seed_buf, sizeof(seed_buf), prev);

    uint8_t step[44];
    for (uint32_t i = 0u; i < count; ++i) {
        memcpy(step, prev, KONT_MKV_HASH_BYTES);
        kont_oh_write_u32_be(step + 32u, zone_ids[i]);
        kont_oh_write_u64_be(step + 36u, block_digests[i]);
        uint8_t *dst = out_32n + (size_t)i * KONT_MKV_HASH_BYTES;
        kont_oh_sha256(step, sizeof(step), dst);
        memcpy(prev, dst, KONT_MKV_HASH_BYTES);
    }
    return 1;
}
