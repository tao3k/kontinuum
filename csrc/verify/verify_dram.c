/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX C11 Verification Oracles & Micro-Benchmarks for Two-Tier
 * HBM<->Host-DRAM Slab Pool & COW-Deduplicated Re-Convergent Restore
 * (ADR-0011 Part II, ADR-0012, ADR-0013 Stage 1A).
 */

#include "kont_internal.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
    kont_seq_t               *dst_seq;
    const kont_offload_seq_t *off;
    int32_t                   rc;
} kont_pool_copy_args_t;

static void *kont_pool_copy_thread_fn(void *arg) {
    kont_pool_copy_args_t *a = (kont_pool_copy_args_t *)arg;
    a->rc = kont_seq_copy_dram_into_reserved(a->dst_seq, a->off);
    return NULL;
}

/* Portable C11 Phase P1 conformance oracle (Quint Spec #20 & Lean Thms 66--67). */
int32_t kont_verify_dram_pool_reuse_0ulp(uint32_t n_blocks, uint32_t block_bytes, uint32_t cycles) {
    if (n_blocks == 0u || block_bytes < 64u || cycles < 2u) return 0;
    kont_arena_t *arena = kont_arena_create(n_blocks * 2u + 8u, block_bytes);
    if (!arena) return 0;
    kont_arena_set_dram_pool_config(arena, 1, n_blocks + KONT_DRAM_POOL_CHUNK_SLABS);
    int ok = 1;
    uint8_t *ref_buf = (uint8_t *)malloc((size_t)n_blocks * (size_t)block_bytes);
    if (!ref_buf) { kont_arena_destroy(arena); return 0; }
    for (uint32_t cyc = 0u; cyc < cycles && ok; ++cyc) {
        kont_seq_t *seq = kont_seq_create(arena, n_blocks);
        if (!seq) { ok = 0; break; }
        for (uint32_t i = 0u; i < n_blocks; ++i) {
            int32_t bid = kont_seq_append_new_block(seq);
            if (bid < 0) { ok = 0; break; }
            uint8_t pat = (uint8_t)((cyc * 73u + i * 19u + 7u) & 0xFFu);
            memset(arena->slab_mem + (size_t)bid * (size_t)block_bytes, pat, (size_t)block_bytes);
            memset(ref_buf + (size_t)i * (size_t)block_bytes, pat, (size_t)block_bytes);
        }
        if (!ok) { kont_seq_release_all(seq); break; }
        kont_offload_seq_t *off = kont_seq_offload_to_dram(seq);
        if (!off || !off->from_pool || kont_arena_dram_live_blocks(arena) != n_blocks) {
            if (off) kont_offload_seq_destroy(off);
            ok = 0;
            break;
        }
        if (kont_arena_trim_dram_pool(arena) != 0u) {
            kont_offload_seq_destroy(off);
            ok = 0;
            break;
        }
        kont_seq_t *dst = kont_seq_reserve_for_restore(arena, off, n_blocks);
        if (!dst) { kont_offload_seq_destroy(off); ok = 0; break; }
        kont_pool_copy_args_t args = { dst, off, 0 };
        pthread_t th;
        if (pthread_create(&th, NULL, kont_pool_copy_thread_fn, &args) != 0) {
            kont_seq_release_all(dst);
            kont_offload_seq_destroy(off);
            ok = 0;
            break;
        }
        pthread_join(th, NULL);
        kont_offload_seq_destroy(off);
        if (args.rc != 1) { kont_seq_release_all(dst); ok = 0; break; }
        for (uint32_t i = 0u; i < n_blocks; ++i) {
            int32_t bid = kont_seq_block_at(dst, i);
            if (bid < 0 || memcmp(arena->slab_mem + (size_t)bid * (size_t)block_bytes,
                                  ref_buf + (size_t)i * (size_t)block_bytes,
                                  (size_t)block_bytes) != 0) {
                ok = 0;
                break;
            }
        }
        kont_seq_release_all(dst);
    }
    if (ok) {
        if (kont_arena_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_pool_hits(arena) < (uint64_t)(cycles - 1u) * (uint64_t)n_blocks) ok = 0;
        uint32_t before_alloc = kont_arena_dram_pool_alloc_blocks(arena);
        uint32_t trimmed = kont_arena_trim_dram_pool(arena);
        if (trimmed != before_alloc || kont_arena_dram_pool_alloc_blocks(arena) != 0u ||
            kont_arena_dram_pool_free_blocks(arena) != 0u) {
            ok = 0;
        }
    }
    free(ref_buf);
    kont_arena_destroy(arena);
    return ok ? 1 : 0;
}

uint64_t kont_bench_dram_pool_cycles(uint32_t n_blocks, uint32_t block_bytes, uint32_t cycles, int32_t pooled) {
    if (n_blocks == 0u || block_bytes == 0u || cycles == 0u) return 0ULL;
    kont_arena_t *arena = kont_arena_create(n_blocks + 8u, block_bytes);
    if (!arena) return 0ULL;
    kont_arena_set_dram_pool_config(arena, pooled ? 1 : 0, n_blocks + KONT_DRAM_POOL_CHUNK_SLABS);
    uint64_t checksum = 0ULL;
    kont_seq_t *seq = kont_seq_create(arena, n_blocks);
    if (!seq) { kont_arena_destroy(arena); return 0ULL; }
    for (uint32_t i = 0u; i < n_blocks; ++i) {
        int32_t bid = kont_seq_append_new_block(seq);
        if (bid < 0) { kont_seq_release_all(seq); kont_arena_destroy(arena); return 0ULL; }
        arena->slab_mem[(size_t)bid * (size_t)block_bytes] = (uint8_t)(i & 0xFFu);
    }
    for (uint32_t c = 0u; c < cycles; ++c) {
        kont_offload_seq_t *off = kont_seq_offload_to_dram(seq);
        if (!off) { kont_arena_destroy(arena); return 0ULL; }
        seq = kont_seq_restore_from_dram(arena, off, n_blocks);
        kont_offload_seq_destroy(off);
        if (!seq) { kont_arena_destroy(arena); return 0ULL; }
        int32_t b0 = kont_seq_block_at(seq, c % n_blocks);
        if (b0 >= 0) checksum += (uint64_t)arena->slab_mem[(size_t)b0 * (size_t)block_bytes] + 1ULL;
    }
    kont_seq_release_all(seq);
    kont_arena_destroy(arena);
    return checksum;
}

/* Portable C11 Phase Q1 conformance oracle (Quint Spec #21 & Lean Thms 69--70):
 * Verifies:
 *   1. Exact K-sibling COW-dedup offload: `dram_live == shared + K * priv` (0 duplicate DRAM copies!)
 *   2. Exact HBM drain to 0 once all K siblings offload
 *   3. Exact COW-reconvergent restore (both sync & concurrent POSIX pthread Stage-1/Stage-2!):
 *      `hbm_live == shared + K * priv`, `restore_new_hbm_blocks == priv`, shared HBM refcount == K!
 *   4. Write-split & sole-owner in-place mutation alias isolation (`kont_seq_ensure_writable_block`)
 *   5. Exact 0-ULP `memcmp == 0` byte parity across all K siblings & all cycles
 *   6. Exact zero-leak drain & OS pool trim (`hbm_live == 0 && dram_live == 0 && pool_alloc == 0`). */
int32_t kont_verify_cow_dram_dedup_0ulp(uint32_t n_siblings, uint32_t shared_blocks,
                                        uint32_t priv_blocks, uint32_t block_bytes, uint32_t cycles) {
    if (n_siblings < 2u || n_siblings > 16u || shared_blocks == 0u || block_bytes < 64u || cycles == 0u) {
        return 0;
    }
    uint32_t total_per_seq = shared_blocks + priv_blocks;
    uint32_t unique_slabs = shared_blocks + n_siblings * priv_blocks;
    /* Deliberately tight HBM arena: fits `unique_slabs` + small headroom, CANNOT fit `n_siblings * total_per_seq`! */
    uint32_t hbm_cap = unique_slabs + shared_blocks + 8u;
    kont_arena_t *arena = kont_arena_create(hbm_cap, block_bytes);
    if (!arena) return 0;
    kont_arena_set_dram_pool_config(arena, 1, unique_slabs + KONT_DRAM_POOL_CHUNK_SLABS);
    kont_arena_set_dram_cow_dedup(arena, 1);

    int ok = 1;
    uint8_t *ref_shared = (uint8_t *)malloc((size_t)shared_blocks * (size_t)block_bytes);
    uint8_t *ref_priv = (uint8_t *)malloc((size_t)n_siblings * (size_t)(priv_blocks > 0u ? priv_blocks : 1u) * (size_t)block_bytes);
    kont_seq_t *seqs[16] = {0};
    kont_offload_seq_t *offs[16] = {0};
    if (!ref_shared || !ref_priv) {
        free(ref_shared);
        free(ref_priv);
        kont_arena_destroy(arena);
        return 0;
    }

    /* Build root shared spine + K COW-forked sibling sequences with distinct private tails. */
    kont_seq_t *spine = kont_seq_create(arena, total_per_seq);
    if (!spine) ok = 0;
    for (uint32_t i = 0u; i < shared_blocks && ok; ++i) {
        int32_t bid = kont_seq_append_new_block(spine);
        if (bid < 0) { ok = 0; break; }
        uint8_t pat = (uint8_t)((i * 29u + 13u) & 0xFFu);
        memset(arena->slab_mem + (size_t)bid * (size_t)block_bytes, pat, (size_t)block_bytes);
        memset(ref_shared + (size_t)i * (size_t)block_bytes, pat, (size_t)block_bytes);
    }
    for (uint32_t k = 0u; k < n_siblings && ok; ++k) {
        seqs[k] = kont_seq_fork(spine);
        if (!seqs[k]) { ok = 0; break; }
        for (uint32_t p = 0u; p < priv_blocks; ++p) {
            int32_t bid = kont_seq_append_new_block(seqs[k]);
            if (bid < 0) { ok = 0; break; }
            uint8_t pat = (uint8_t)(((k + 1u) * 53u + p * 17u + 3u) & 0xFFu);
            memset(arena->slab_mem + (size_t)bid * (size_t)block_bytes, pat, (size_t)block_bytes);
            memset(ref_priv + ((size_t)k * (size_t)priv_blocks + (size_t)p) * (size_t)block_bytes,
                   pat, (size_t)block_bytes);
        }
    }
    if (spine) kont_seq_release_all(spine);

    for (uint32_t cyc = 0u; cyc < cycles && ok; ++cyc) {
        /* Step 1: Offload all K siblings -> verify exact COW-dedup DRAM footprint & 0 HBM live! */
        for (uint32_t k = 0u; k < n_siblings && ok; ++k) {
            offs[k] = kont_seq_offload_to_dram(seqs[k]);
            seqs[k] = NULL;
            if (!offs[k] || !offs[k]->from_pool) ok = 0;
        }
        if (!ok) break;
        if (kont_arena_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_live_blocks(arena) != unique_slabs) ok = 0;
        if (kont_arena_trim_dram_pool(arena) != 0u) ok = 0;
        if (!ok) break;

        /* Step 2: Restore sibling 0 synchronously (populates HBM + publishes dram_to_hbm link!). */
        seqs[0] = kont_seq_restore_from_dram(arena, offs[0], total_per_seq);
        if (!seqs[0]) { ok = 0; break; }
        kont_offload_seq_destroy(offs[0]);
        offs[0] = NULL;

        /* Step 3: Siblings 1..K-1 MUST report `restore_new_hbm_blocks == priv_blocks` and
         * COW-reconverge via concurrent POSIX pthread Stage-1/Stage-2 onto sibling 0's shared slabs! */
        for (uint32_t k = 1u; k < n_siblings && ok; ++k) {
            if (kont_offload_seq_restore_new_hbm_blocks(arena, offs[k]) != priv_blocks) {
                ok = 0;
                break;
            }
            kont_seq_t *dst = kont_seq_reserve_for_restore(arena, offs[k], total_per_seq);
            if (!dst) { ok = 0; break; }
            kont_pool_copy_args_t args = { dst, offs[k], 0 };
            pthread_t th;
            if (pthread_create(&th, NULL, kont_pool_copy_thread_fn, &args) != 0) {
                kont_seq_release_all(dst);
                ok = 0;
                break;
            }
            pthread_join(th, NULL);
            kont_offload_seq_destroy(offs[k]);
            offs[k] = NULL;
            if (args.rc != 1) { kont_seq_release_all(dst); ok = 0; break; }
            seqs[k] = dst;
        }
        if (!ok) break;

        /* Verify exact HBM COW re-convergence, DRAM drain to 0, shared slab identity, and 0-ULP bytes! */
        if (kont_arena_dram_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_live_blocks(arena) != unique_slabs) ok = 0;
        for (uint32_t i = 0u; i < shared_blocks && ok; ++i) {
            int32_t b0 = kont_seq_block_at(seqs[0], i);
            if (b0 < 0 || kont_slab_refcount(arena, b0) != n_siblings) { ok = 0; break; }
            if (memcmp(arena->slab_mem + (size_t)b0 * (size_t)block_bytes,
                       ref_shared + (size_t)i * (size_t)block_bytes, (size_t)block_bytes) != 0) {
                ok = 0;
                break;
            }
            for (uint32_t k = 1u; k < n_siblings; ++k) {
                if (kont_seq_block_at(seqs[k], i) != b0) { ok = 0; break; }
            }
        }
        for (uint32_t k = 0u; k < n_siblings && ok; ++k) {
            for (uint32_t p = 0u; p < priv_blocks; ++p) {
                int32_t bp = kont_seq_block_at(seqs[k], shared_blocks + p);
                if (bp < 0 || memcmp(arena->slab_mem + (size_t)bp * (size_t)block_bytes,
                                     ref_priv + ((size_t)k * (size_t)priv_blocks + (size_t)p) * (size_t)block_bytes,
                                     (size_t)block_bytes) != 0) {
                    ok = 0;
                    break;
                }
            }
        }
    }

    /* Step 4: Verify COW write-split + sole-owner mutation breaks stale DRAM alias cleanly! */
    if (ok) {
        int32_t orig_b0 = kont_seq_block_at(seqs[0], 0u);
        int32_t split_b0 = kont_seq_ensure_writable_block(seqs[0], 0u);
        if (split_b0 < 0 || split_b0 == orig_b0) {
            ok = 0;
        } else {
            memset(arena->slab_mem + (size_t)split_b0 * (size_t)block_bytes, 0xA5, (size_t)block_bytes);
            /* Sibling 1 must remain 100% uncontaminated! */
            if (kont_seq_block_at(seqs[1], 0u) != orig_b0 ||
                memcmp(arena->slab_mem + (size_t)orig_b0 * (size_t)block_bytes,
                       ref_shared, (size_t)block_bytes) != 0) {
                ok = 0;
            }
        }
    }

    for (uint32_t k = 0u; k < n_siblings; ++k) {
        if (seqs[k]) kont_seq_release_all(seqs[k]);
        if (offs[k]) kont_offload_seq_destroy(offs[k]);
    }
    if (ok) {
        uint64_t exp_dedup = (uint64_t)cycles * (uint64_t)(n_siblings - 1u) * (uint64_t)shared_blocks;
        if (kont_arena_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_dedup_offload_hits(arena) < exp_dedup) ok = 0;
        if (kont_arena_dram_reconverge_restore_hits(arena) < exp_dedup) ok = 0;
        uint32_t before_alloc = kont_arena_dram_pool_alloc_blocks(arena);
        uint32_t trimmed = kont_arena_trim_dram_pool(arena);
        if (trimmed != before_alloc || kont_arena_dram_pool_alloc_blocks(arena) != 0u) ok = 0;
    }
    free(ref_shared);
    free(ref_priv);
    kont_arena_destroy(arena);
    return ok ? 1 : 0;
}

/* Portable C11 micro-benchmark for ABBA COW-dedup vs flat K-sibling offload+restore! */
uint64_t kont_bench_cow_dram_dedup(uint32_t n_siblings, uint32_t shared_blocks,
                                   uint32_t priv_blocks, uint32_t block_bytes,
                                   uint32_t cycles, int32_t dedup_on) {
    if (n_siblings < 2u || n_siblings > 16u || shared_blocks == 0u || block_bytes == 0u || cycles == 0u) {
        return 0ULL;
    }
    uint32_t total_per_seq = shared_blocks + priv_blocks;
    uint32_t flat_slabs = n_siblings * total_per_seq;
    kont_arena_t *arena = kont_arena_create(flat_slabs + 16u, block_bytes);
    if (!arena) return 0ULL;
    kont_arena_set_dram_pool_config(arena, 1, flat_slabs + KONT_DRAM_POOL_CHUNK_SLABS);
    kont_arena_set_dram_cow_dedup(arena, dedup_on ? 1 : 0);

    kont_seq_t *seqs[16] = {0};
    kont_offload_seq_t *offs[16] = {0};
    kont_seq_t *spine = kont_seq_create(arena, total_per_seq);
    if (!spine) { kont_arena_destroy(arena); return 0ULL; }
    for (uint32_t i = 0u; i < shared_blocks; ++i) {
        int32_t bid = kont_seq_append_new_block(spine);
        if (bid < 0) { kont_seq_release_all(spine); kont_arena_destroy(arena); return 0ULL; }
        arena->slab_mem[(size_t)bid * (size_t)block_bytes] = (uint8_t)((i + 1u) & 0xFFu);
    }
    for (uint32_t k = 0u; k < n_siblings; ++k) {
        seqs[k] = kont_seq_fork(spine);
        if (!seqs[k]) {
            for (uint32_t j = 0u; j < k; ++j) kont_seq_release_all(seqs[j]);
            kont_seq_release_all(spine);
            kont_arena_destroy(arena);
            return 0ULL;
        }
        for (uint32_t p = 0u; p < priv_blocks; ++p) {
            int32_t bid = kont_seq_append_new_block(seqs[k]);
            if (bid < 0) {
                for (uint32_t j = 0u; j <= k; ++j) kont_seq_release_all(seqs[j]);
                kont_seq_release_all(spine);
                kont_arena_destroy(arena);
                return 0ULL;
            }
            arena->slab_mem[(size_t)bid * (size_t)block_bytes] = (uint8_t)((k * 31u + p + 7u) & 0xFFu);
        }
    }
    kont_seq_release_all(spine);

    uint64_t checksum = 0ULL;
    for (uint32_t c = 0u; c < cycles; ++c) {
        for (uint32_t k = 0u; k < n_siblings; ++k) {
            offs[k] = kont_seq_offload_to_dram(seqs[k]);
            seqs[k] = NULL;
            if (!offs[k]) {
                for (uint32_t j = 0u; j < n_siblings; ++j) {
                    if (seqs[j]) kont_seq_release_all(seqs[j]);
                    if (offs[j]) kont_offload_seq_destroy(offs[j]);
                }
                kont_arena_destroy(arena);
                return 0ULL;
            }
        }
        for (uint32_t k = 0u; k < n_siblings; ++k) {
            seqs[k] = kont_seq_restore_from_dram(arena, offs[k], total_per_seq);
            kont_offload_seq_destroy(offs[k]);
            offs[k] = NULL;
            if (!seqs[k]) {
                for (uint32_t j = 0u; j < n_siblings; ++j) {
                    if (seqs[j]) kont_seq_release_all(seqs[j]);
                    if (offs[j]) kont_offload_seq_destroy(offs[j]);
                }
                kont_arena_destroy(arena);
                return 0ULL;
            }
            int32_t b = kont_seq_block_at(seqs[k], (c + k) % total_per_seq);
            if (b >= 0) checksum += (uint64_t)arena->slab_mem[(size_t)b * (size_t)block_bytes] + 1ULL;
        }
    }
    for (uint32_t k = 0u; k < n_siblings; ++k) {
        if (seqs[k]) kont_seq_release_all(seqs[k]);
    }
    kont_arena_destroy(arena);
    return checksum;
}

/* ADR-0013 Stage 3A (Quint Spec #23 & Lean Thms 75--76):
 * Portable C11 0-ULP conformance oracle for Sliced Pipelined HBM<->DRAM Offload & Restore:
 *   1. Non-divisor slice steps across K COW siblings (shared prefix + private tail).
 *   2. Refuses premature commit (`cursor < num_blocks` -> returns 0).
 *   3. Mid-slice offload abort & hit-rescue -> exact HBM & DRAM refcount conservation (0 leaks).
 *   4. Mid-slice restore abort -> exact HBM & DRAM refcount conservation, 0 premature mirror links.
 *   5. Full sliced COW-dedup offload + sliced COW-reconvergent restore -> memcmp == 0 vs oracle,
 *      exact dedup/reconverge hits, HBM=0/DRAM=0 on drain, and idle OS pool trim == before_alloc. */
int32_t kont_verify_sliced_kv_tiering_0ulp(uint32_t n_siblings, uint32_t shared_blocks,
                                           uint32_t priv_blocks, uint32_t block_bytes,
                                           uint32_t slice_blocks) {
    if (n_siblings < 2u || n_siblings > 8u || shared_blocks == 0u ||
        priv_blocks == 0u || block_bytes == 0u || slice_blocks == 0u) {
        return 0;
    }
    uint32_t total_per_seq = shared_blocks + priv_blocks;
    uint32_t cap = n_siblings * total_per_seq + 16u;
    kont_arena_t *arena = kont_arena_create(cap, block_bytes);
    if (!arena) return 0;
    kont_arena_set_dram_pool_config(arena, 1, cap + KONT_DRAM_POOL_CHUNK_SLABS);
    kont_arena_set_dram_cow_dedup(arena, 1);

    uint8_t *ref_shared = (uint8_t *)malloc((size_t)shared_blocks * (size_t)block_bytes);
    uint8_t *ref_priv = (uint8_t *)malloc((size_t)n_siblings * (size_t)priv_blocks * (size_t)block_bytes);
    if (!ref_shared || !ref_priv) {
        free(ref_shared);
        free(ref_priv);
        kont_arena_destroy(arena);
        return 0;
    }
    for (uint32_t i = 0u; i < shared_blocks; ++i) {
        for (uint32_t b = 0u; b < block_bytes; ++b) {
            ref_shared[(size_t)i * block_bytes + b] = (uint8_t)((i * 53u + b * 17u + 9u) & 0xFFu);
        }
    }
    for (uint32_t k = 0u; k < n_siblings; ++k) {
        for (uint32_t p = 0u; p < priv_blocks; ++p) {
            uint8_t *dst = ref_priv + ((size_t)k * priv_blocks + p) * block_bytes;
            for (uint32_t b = 0u; b < block_bytes; ++b) {
                dst[b] = (uint8_t)((k * 97u + p * 31u + b * 11u + 5u) & 0xFFu);
            }
        }
    }

    int ok = 1;
    kont_seq_t *seqs[8] = {0};
    kont_offload_seq_t *offs[8] = {0};
    kont_seq_t *spine = kont_seq_create(arena, total_per_seq);
    if (!spine) ok = 0;
    for (uint32_t i = 0u; ok && i < shared_blocks; ++i) {
        int32_t bid = kont_seq_append_new_block(spine);
        if (bid < 0) { ok = 0; break; }
        memcpy(arena->slab_mem + (size_t)bid * block_bytes,
               ref_shared + (size_t)i * block_bytes, block_bytes);
    }
    for (uint32_t k = 0u; ok && k < n_siblings; ++k) {
        seqs[k] = kont_seq_fork(spine);
        if (!seqs[k]) { ok = 0; break; }
        for (uint32_t p = 0u; p < priv_blocks; ++p) {
            int32_t bid = kont_seq_append_new_block(seqs[k]);
            if (bid < 0) { ok = 0; break; }
            memcpy(arena->slab_mem + (size_t)bid * block_bytes,
                   ref_priv + ((size_t)k * priv_blocks + p) * block_bytes, block_bytes);
        }
    }
    if (spine) kont_seq_release_all(spine);

    /* Test 1: Mid-slice offload premature-commit rejection + mid-slice abort conservation (Thm 76) */
    if (ok) {
        uint32_t hbm_before = kont_arena_live_blocks(arena);
        uint32_t dram_before = kont_arena_dram_live_blocks(arena);
        kont_offload_seq_t *ab = kont_seq_offload_begin(seqs[0]);
        if (!ab) {
            ok = 0;
        } else {
            uint32_t part = (slice_blocks < total_per_seq) ? slice_blocks : (total_per_seq > 1u ? 1u : 0u);
            if (part > 0u && kont_seq_offload_copy_slice(ab, seqs[0], 0u, part) < 0) ok = 0;
            /* Premature commit BEFORE cursor == num_blocks MUST fail closed! */
            if (part < total_per_seq && kont_seq_offload_commit(ab, seqs[0]) != 0) ok = 0;
            /* Abort mid-slice: DRAM slots recycled, HBM seq 100% intact! */
            kont_offload_seq_destroy(ab);
            if (kont_arena_live_blocks(arena) != hbm_before ||
                kont_arena_dram_live_blocks(arena) != dram_before) {
                ok = 0;
            }
        }
    }

    /* Test 2: Full sliced COW-dedup offload across all K siblings */
    for (uint32_t k = 0u; ok && k < n_siblings; ++k) {
        offs[k] = kont_seq_offload_begin(seqs[k]);
        if (!offs[k]) { ok = 0; break; }
        for (uint32_t cur = 0u; cur < total_per_seq; cur += slice_blocks) {
            if (kont_seq_offload_copy_slice(offs[k], seqs[k], cur, slice_blocks) < 0) {
                ok = 0;
                break;
            }
        }
        if (ok && kont_seq_offload_commit(offs[k], seqs[k]) != 1) {
            ok = 0;
            break;
        }
        if (ok) seqs[k] = NULL;
    }
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;

    /* Test 3: Mid-slice restore abort conservation & zero premature mirror link (Thm 76) */
    if (ok) {
        uint32_t hbm_before = kont_arena_live_blocks(arena);
        uint32_t dram_before = kont_arena_dram_live_blocks(arena);
        kont_seq_t *ab_rst = kont_seq_reserve_for_restore(arena, offs[0], total_per_seq);
        if (!ab_rst) {
            ok = 0;
        } else {
            uint32_t part = (slice_blocks < total_per_seq) ? slice_blocks : (total_per_seq > 1u ? 1u : 0u);
            if (part > 0u && kont_seq_copy_dram_slice(ab_rst, offs[0], 0u, part) != 1) ok = 0;
            /* Before final slice, sibling 1 MUST NOT see premature reconverged HBM blocks! */
            if (part < total_per_seq &&
                kont_offload_seq_restore_new_hbm_blocks(arena, offs[1]) != total_per_seq) {
                ok = 0;
            }
            kont_seq_release_all(ab_rst);
            if (kont_arena_live_blocks(arena) != hbm_before ||
                kont_arena_dram_live_blocks(arena) != dram_before) {
                ok = 0;
            }
        }
    }

    /* Test 4: Full sliced COW-reconvergent restore across all K siblings + 0-ULP memcmp (Thm 75) */
    for (uint32_t k = 0u; ok && k < n_siblings; ++k) {
        seqs[k] = kont_seq_reserve_for_restore(arena, offs[k], total_per_seq);
        if (!seqs[k]) { ok = 0; break; }
        for (uint32_t cur = 0u; cur < total_per_seq; cur += slice_blocks) {
            if (kont_seq_copy_dram_slice(seqs[k], offs[k], cur, slice_blocks) != 1) {
                ok = 0;
                break;
            }
        }
        kont_offload_seq_destroy(offs[k]);
        offs[k] = NULL;
    }

    /* Verify 0-ULP bitwise payload equality AND shared-prefix HBM slab reconvergence */
    if (ok) {
        for (uint32_t k = 0u; k < n_siblings; ++k) {
            for (uint32_t i = 0u; i < shared_blocks; ++i) {
                int32_t b0 = kont_seq_block_at(seqs[0], i);
                int32_t bk = kont_seq_block_at(seqs[k], i);
                if (bk != b0 || bk < 0 ||
                    memcmp(arena->slab_mem + (size_t)bk * block_bytes,
                           ref_shared + (size_t)i * block_bytes, block_bytes) != 0) {
                    ok = 0;
                }
            }
            for (uint32_t p = 0u; p < priv_blocks; ++p) {
                int32_t bp = kont_seq_block_at(seqs[k], shared_blocks + p);
                if (bp < 0 ||
                    memcmp(arena->slab_mem + (size_t)bp * block_bytes,
                           ref_priv + ((size_t)k * priv_blocks + p) * block_bytes, block_bytes) != 0) {
                    ok = 0;
                }
            }
        }
    }

    for (uint32_t k = 0u; k < n_siblings; ++k) {
        if (seqs[k]) kont_seq_release_all(seqs[k]);
        if (offs[k]) kont_offload_seq_destroy(offs[k]);
    }
    if (ok) {
        uint64_t exp_dedup = (uint64_t)(n_siblings - 1u) * (uint64_t)shared_blocks;
        if (kont_arena_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_dedup_offload_hits(arena) < exp_dedup) ok = 0;
        if (kont_arena_dram_reconverge_restore_hits(arena) < exp_dedup) ok = 0;
        uint32_t before_alloc = kont_arena_dram_pool_alloc_blocks(arena);
        uint32_t trimmed = kont_arena_trim_dram_pool(arena);
        if (trimmed != before_alloc || kont_arena_dram_pool_alloc_blocks(arena) != 0u) ok = 0;
    }
    free(ref_shared);
    free(ref_priv);
    kont_arena_destroy(arena);
    return ok ? 1 : 0;
}
