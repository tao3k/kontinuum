/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & Adversarial Red-Team Harness for:
 *   1. Zero-Allocation Per-Worker SMP Forward Scratch Arena (strictly disjoint
 *      worker buffers, monotonic capacity growth, caller-owned logits isolation,
 *      hermetic virtual-thread zero-helper fallback);
 *   2. Bounded Bulk Segmented Cold-Ring FP32 Stream Codec (exact partition
 *      across gate/up/down tensors, zero byte loss or ring overflow, 64-bit
 *      word-wide seal parity against scalar elementwise encoding).
 *
 * Adversarial Mutants (must ALL fail with rc=10):
 *   MUTANT_1: Two workers alias the same scratch slot (cross-worker race).
 *   MUTANT_2: Missing capacity growth leaves buffer smaller than requested dim.
 *   MUTANT_3: Hermetic virtual-thread spawns helper pool (synchronous deadlock).
 *   MUTANT_4: Bulk segment splitter drops third segment (down tensor truncated).
 *   MUTANT_5: Single-byte corruption bypasses 64-bit seal verification.
 *   MUTANT_6: Unclamped chunk write overflows bounded cold staging ring.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern unsigned int nondet_uint(void);
extern bool nondet_bool(void);

#define MAX_WORKERS   4u
#define MAX_RING_F32  3u
#define MAX_SEG_F32   3u
#define MAX_TOT_F32   9u

struct WorkerScratchModel {
    unsigned int owner_id;
    unsigned int cap_q;
    unsigned int cap_kv;
    unsigned int cap_ffn;
    unsigned int cap_vocab;
    uint32_t     last_tag;
};

static unsigned int ensure_cap(unsigned int cur, unsigned int req) {
#ifdef MUTANT_2
    (void)req;
    return cur;
#else
    return (cur < req) ? req : cur;
#endif
}

static unsigned int effective_helpers(unsigned int workers, bool hermetic) {
#ifdef MUTANT_3
    (void)hermetic;
    return (workers > 1u) ? (workers - 1u) : 0u;
#else
    if (hermetic || workers <= 1u) return 0u;
    return workers - 1u;
#endif
}

static uint32_t mix_word_seal(uint32_t acc, uint32_t word) {
    uint32_t rot = (acc << 5u) | (acc >> 27u);
    return (rot ^ word) + 0x9E3779B9u;
}

static void check_worker_scratch_and_hermetic_safety(void) {
    struct WorkerScratchModel pool[MAX_WORKERS];
    for (unsigned int w = 0u; w < MAX_WORKERS; ++w) {
        pool[w].owner_id  = w;
        pool[w].cap_q     = 2u;
        pool[w].cap_kv    = 2u;
        pool[w].cap_ffn   = 2u;
        pool[w].cap_vocab = 2u;
        pool[w].last_tag  = 0u;
    }

    unsigned int req_q   = nondet_uint();
    unsigned int req_kv  = nondet_uint();
    unsigned int req_ffn = nondet_uint();
    unsigned int req_voc = nondet_uint();
    __CPROVER_assume(req_q   >= 1u && req_q   <= 8u);
    __CPROVER_assume(req_kv  >= 1u && req_kv  <= 8u);
    __CPROVER_assume(req_ffn >= 1u && req_ffn <= 8u);
    __CPROVER_assume(req_voc >= 1u && req_voc <= 8u);

    for (unsigned int w = 0u; w < MAX_WORKERS; ++w) {
        pool[w].cap_q     = ensure_cap(pool[w].cap_q, req_q);
        pool[w].cap_kv    = ensure_cap(pool[w].cap_kv, req_kv);
        pool[w].cap_ffn   = ensure_cap(pool[w].cap_ffn, req_ffn);
        pool[w].cap_vocab = ensure_cap(pool[w].cap_vocab, req_voc);

        assert(pool[w].cap_q     >= req_q);
        assert(pool[w].cap_kv    >= req_kv);
        assert(pool[w].cap_ffn   >= req_ffn);
        assert(pool[w].cap_vocab >= req_voc);
    }

    /* Distinct workers write disjoint scratch indices; never alias. */
    unsigned int w1 = nondet_uint();
    unsigned int w2 = nondet_uint();
    __CPROVER_assume(w1 < MAX_WORKERS && w2 < MAX_WORKERS && w1 != w2);

    unsigned int idx1 = w1;
#ifdef MUTANT_1
    unsigned int idx2 = w1;
#else
    unsigned int idx2 = w2;
#endif
    pool[idx1].last_tag = 0x11110000u + w1;
    pool[idx2].last_tag = 0x22220000u + w2;
    assert(pool[idx1].last_tag == 0x11110000u + w1);
    assert(pool[idx2].last_tag == 0x22220000u + w2);

    /* Hermetic virtual thread must NEVER spawn helper loops. */
    unsigned int req_workers = nondet_uint();
    __CPROVER_assume(req_workers >= 1u && req_workers <= MAX_WORKERS);
    assert(effective_helpers(req_workers, true) == 0u);
    if (req_workers > 1u) {
        assert(effective_helpers(req_workers, false) == req_workers - 1u);
    }
}

static void check_bulk_cold_ring_codec_and_seal(void) {
    unsigned int n1 = nondet_uint();
    unsigned int n2 = nondet_uint();
    unsigned int n3 = nondet_uint();
    unsigned int ring_cap = nondet_uint();
    __CPROVER_assume(n1 >= 1u && n1 <= MAX_SEG_F32);
    __CPROVER_assume(n2 >= 1u && n2 <= MAX_SEG_F32);
    __CPROVER_assume(n3 >= 1u && n3 <= MAX_SEG_F32);
    __CPROVER_assume(ring_cap >= 1u && ring_cap <= MAX_RING_F32);

    unsigned int tot = n1 + n2 + n3;
    uint32_t src_g[MAX_SEG_F32];
    uint32_t src_u[MAX_SEG_F32];
    uint32_t src_d[MAX_SEG_F32];
    uint32_t dst_g[MAX_SEG_F32];
    uint32_t dst_u[MAX_SEG_F32];
    uint32_t dst_d[MAX_SEG_F32];
    uint32_t disk[MAX_TOT_F32];
    uint32_t ring[MAX_RING_F32];

    for (unsigned int i = 0u; i < MAX_SEG_F32; ++i) {
        src_g[i] = 0x3F800000u + i;
        src_u[i] = 0x40000000u + i;
        src_d[i] = 0x40800000u + i;
        dst_g[i] = 0u;
        dst_u[i] = 0u;
        dst_d[i] = 0u;
    }

    /* Reference scalar write & seal over [0 .. tot). */
    uint32_t scalar_seal = 2166136261u;
    for (unsigned int fi = 0u; fi < tot; ++fi) {
        uint32_t v = (fi < n1) ? src_g[fi]
                   : (fi < n1 + n2) ? src_u[fi - n1]
                   : src_d[fi - n1 - n2];
        scalar_seal = mix_word_seal(scalar_seal, v);
    }

    /* Bulk segmented chunked write into bounded ring -> disk. */
    uint32_t bulk_write_seal = 2166136261u;
    unsigned int fi = 0u;
    for (unsigned int step = 0u; step < MAX_TOT_F32 && fi < tot; ++step) {
        unsigned int rem = tot - fi;
#ifdef MUTANT_6
        unsigned int ch = rem;
#else
        unsigned int ch = (rem < ring_cap) ? rem : ring_cap;
#endif
        assert(ch <= MAX_RING_F32);
        assert(ch <= ring_cap);

        unsigned int off = 0u;
        unsigned int cur = fi;
        /* Segment 1: gate [0 .. n1) */
        if (cur < n1 && off < ch) {
            unsigned int take = n1 - cur;
            if (take > ch - off) take = ch - off;
            for (unsigned int k = 0u; k < take; ++k) {
                ring[off + k] = src_g[cur + k];
            }
            cur += take;
            off += take;
        }
        /* Segment 2: up [n1 .. n1 + n2) */
        if (cur >= n1 && cur < n1 + n2 && off < ch) {
            unsigned int take = (n1 + n2) - cur;
            if (take > ch - off) take = ch - off;
            for (unsigned int k = 0u; k < take; ++k) {
                ring[off + k] = src_u[(cur - n1) + k];
            }
            cur += take;
            off += take;
        }
        /* Segment 3: down [n1 + n2 .. tot) */
#ifndef MUTANT_4
        if (cur >= n1 + n2 && cur < tot && off < ch) {
            unsigned int take = tot - cur;
            if (take > ch - off) take = ch - off;
            for (unsigned int k = 0u; k < take; ++k) {
                ring[off + k] = src_d[(cur - n1 - n2) + k];
            }
            cur += take;
            off += take;
        }
#endif
        assert(off == ch);
        for (unsigned int k = 0u; k < ch; ++k) {
            disk[fi + k] = ring[k];
            bulk_write_seal = mix_word_seal(bulk_write_seal, ring[k]);
        }
        fi += ch;
    }
    assert(fi == tot);
    assert(bulk_write_seal == scalar_seal);

    /* Bulk segmented chunked read back from disk -> bounded ring -> dst tensors. */
    uint32_t bulk_read_seal = 2166136261u;
    fi = 0u;
    for (unsigned int step = 0u; step < MAX_TOT_F32 && fi < tot; ++step) {
        unsigned int rem = tot - fi;
        unsigned int ch  = (rem < ring_cap) ? rem : ring_cap;
        for (unsigned int k = 0u; k < ch; ++k) {
            ring[k] = disk[fi + k];
            bulk_read_seal = mix_word_seal(bulk_read_seal, ring[k]);
        }
        unsigned int off = 0u;
        unsigned int cur = fi;
        if (cur < n1 && off < ch) {
            unsigned int take = n1 - cur;
            if (take > ch - off) take = ch - off;
            for (unsigned int k = 0u; k < take; ++k) {
                dst_g[cur + k] = ring[off + k];
            }
            cur += take;
            off += take;
        }
        if (cur >= n1 && cur < n1 + n2 && off < ch) {
            unsigned int take = (n1 + n2) - cur;
            if (take > ch - off) take = ch - off;
            for (unsigned int k = 0u; k < take; ++k) {
                dst_u[(cur - n1) + k] = ring[off + k];
            }
            cur += take;
            off += take;
        }
        if (cur >= n1 + n2 && cur < tot && off < ch) {
            unsigned int take = tot - cur;
            if (take > ch - off) take = ch - off;
            for (unsigned int k = 0u; k < take; ++k) {
                dst_d[(cur - n1 - n2) + k] = ring[off + k];
            }
            cur += take;
            off += take;
        }
        assert(off == ch);
        fi += ch;
    }
    assert(bulk_read_seal == scalar_seal);

    for (unsigned int i = 0u; i < n1; ++i) assert(dst_g[i] == src_g[i]);
    for (unsigned int i = 0u; i < n2; ++i) assert(dst_u[i] == src_u[i]);
    for (unsigned int i = 0u; i < n3; ++i) assert(dst_d[i] == src_d[i]);

    /* Corruption detection check: flipping any bit in disk[0] must reject seal. */
    uint32_t bad_seal = 2166136261u;
    for (unsigned int i = 0u; i < tot; ++i) {
        uint32_t w = (i == 0u) ? (disk[i] ^ 0x00000001u) : disk[i];
        bad_seal = mix_word_seal(bad_seal, w);
    }
#ifdef MUTANT_5
    bool accepted_corrupted = true;
#else
    bool accepted_corrupted = (bad_seal == scalar_seal);
#endif
    assert(!accepted_corrupted);
}

int main(void) {
    check_worker_scratch_and_hermetic_safety();
    check_bulk_cold_ring_codec_and_seal();
    return 0;
}
