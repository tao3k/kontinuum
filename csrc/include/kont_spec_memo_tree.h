/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H19 (Algebraic Speculative Memo-Trees — 0-ms verified `<think>` sub-tree
 * grafting `W in [1..63]` into `SpecFrontier`, Bit-30 opcode 15 `DRAFT_GRAFT`)
 * & Lever H20a (Dual-Custody Attention-Sink Delta KV Paging — exact FP16 sinks
 * + tail, Audit0ULP vs FastCommodity Q4_0/MXFP4 middle-page plan)
 * (`csrc/include/kont_spec_memo_tree.h`).
 *
 * Pure POSIX C11 — zero `-lcrypto`, zero hot-path `malloc`.
 * Grounded in `ActorSpecMemoTreeAndSinkPagingSafety.lean` (10/10, 0 sorryAx)
 * and CBMC `spec-memo-and-sink-paging-c11/harness.c` (8/8 mutants).
 */

#ifndef KONT_SPEC_MEMO_TREE_H
#define KONT_SPEC_MEMO_TREE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* --- Lever H19: Algebraic Speculative Memo-Tree Constants & Pure Helpers --- */

#define KONT_SMT_ANCHOR_K        4u
#define KONT_SMT_MAX_DRAFT       63u  /* matches ADR-0072 CopySpec W <= 63 */
#define KONT_SMT_WIRE_HDR_BYTES  32u  /* [anchor:8|zm:8|kt:8|flags:2|status:2|ntok:2|maxw:2] */
#define KONT_SMT_MAX_WIRE_BYTES  284u /* 32 + 4 * 63 = 284 B (fits 14x in 4 KiB scratch) */

#define KONT_SMT_ST_MISS         0u
#define KONT_SMT_ST_HIT          1u
#define KONT_SMT_ST_RETRACTED    2u

/* Fast deterministic SplitMix64 anchor hash over 4-token tail + model/quant. */
static inline uint64_t kont_smt_mix64(uint64_t x) {
    x ^= x >> 30;
    x *= 0xBF58476D1CE4E5B9ULL;
    x ^= x >> 27;
    x *= 0x94D049BB133111EBULL;
    x ^= x >> 31;
    return x;
}

static inline uint64_t kont_smt_anchor_hash(uint64_t model_digest, uint32_t quant_mode,
                                            const uint32_t tail4[4]) {
    uint64_t h = kont_smt_mix64(model_digest ^ ((uint64_t)quant_mode * 0x9E3779B97F4A7C15ULL));
    uint64_t p0 = ((uint64_t)tail4[0] << 32) | (uint64_t)tail4[1];
    uint64_t p1 = ((uint64_t)tail4[2] << 32) | (uint64_t)tail4[3];
    h = kont_smt_mix64(h ^ p0);
    return kont_smt_mix64(h ^ p1);
}

/* Adaptive draft length clamp enforcing `W <= 63` and `C1` MoE DRAM envelope. */
static inline uint32_t kont_smt_choose_draft_len(uint32_t req_w, uint32_t avail, int32_t is_moe,
                                                 uint64_t b_shared, uint64_t b_expert,
                                                 uint32_t uniq_exp, uint32_t k_exp,
                                                 uint32_t exp_accept) {
    uint32_t base = (req_w < avail) ? req_w : avail;
#ifndef MUTANT_SMT_ALLOW_W_OVER_63
    if (base > KONT_SMT_MAX_DRAFT) {
        base = KONT_SMT_MAX_DRAFT;
    }
#endif
    if (base == 0u || !is_moe) {
        return base;
    }
#ifndef MUTANT_SMT_IGNORE_MOE_THRASH
    uint64_t draft_cost = b_shared + (uint64_t)uniq_exp * b_expert;
    uint64_t serial_cost = (uint64_t)exp_accept * (b_shared + (uint64_t)k_exp * b_expert);
    if (draft_cost >= serial_cost && base > 4u) {
        return 4u;
    }
#else
    (void)b_shared; (void)b_expert; (void)uniq_exp; (void)k_exp; (void)exp_accept;
#endif
    return base;
}

static inline int32_t kont_smt_trace_valid(uint64_t tr_model, uint32_t tr_quant,
                                           uint64_t tr_zmask, uint64_t tr_kt,
                                           uint64_t want_model, uint32_t want_quant,
                                           uint64_t dirty_mask, uint64_t max_valid_kt) {
#ifndef MUTANT_SMT_GRAFT_WRONG_MODEL
    if (tr_model != want_model || tr_quant != want_quant) {
        return 0;
    }
#else
    (void)tr_model; (void)tr_quant; (void)want_model; (void)want_quant;
#endif
    if (tr_kt > max_valid_kt) {
        return 0;
    }
#ifndef MUTANT_SMT_GRAFT_DIRTY_ZONE
    if ((tr_zmask & dirty_mask) != 0ULL) {
        return 0;
    }
#else
    (void)tr_zmask; (void)dirty_mask;
#endif
    return 1;
}

/* Exact greedy verification count (`0..len`): index of first token where
 * `draft[i] != target[i]`. Guarantees 0.0000% output decay (`Audit0ULP`). */
static inline uint32_t kont_smt_verify_greedy_count(const uint32_t *draft,
                                                    const uint32_t *target,
                                                    uint32_t len) {
    if (!draft || !target) return 0u;
    for (uint32_t i = 0u; i < len; ++i) {
        if (draft[i] != target[i]) {
#ifdef MUTANT_SMT_VERIFY_ACCEPT_MISMATCH
            return (i < len) ? (i + 1u) : i;
#else
            return i;
#endif
        }
    }
    return len;
}

/* --- Lever H20a: Dual-Custody Attention-Sink Delta KV Paging --- */

typedef struct {
    uint32_t sink_pages;   /* [0 .. sink_pages): ALWAYS exact FP16/BF16 */
    uint32_t middle_fp16;  /* exact middle pages (mandatory under Audit0ULP) */
    uint32_t middle_quant; /* Q4_0/MXFP4 middle pages (FastCommodity ONLY!) */
    uint32_t tail_pages;   /* sliding recent window: ALWAYS exact FP16/BF16 */
} kont_kv_sink_plan_t;

static inline kont_kv_sink_plan_t kont_kv_plan_sink_paging(uint32_t total,
                                                           uint32_t want_sink,
                                                           uint32_t want_tail,
                                                           int32_t audit_0ulp) {
    kont_kv_sink_plan_t p = {0u, 0u, 0u, 0u};
#ifdef MUTANT_KV_QUANT_ATTENTION_SINK
    uint32_t s = 0u;
#else
    uint32_t s = (want_sink < total) ? want_sink : total;
#endif
    uint32_t rem = total - s;
    uint32_t t = (want_tail < rem) ? want_tail : rem;
    uint32_t m = rem - t;
#ifdef MUTANT_KV_DROP_TAIL_PAGE
    if (t > 0u) t -= 1u;
#endif
    p.sink_pages = s;
    p.tail_pages = t;
#ifdef MUTANT_KV_QUANT_UNDER_AUDIT0ULP
    (void)audit_0ulp;
    p.middle_fp16 = 0u;
    p.middle_quant = m;
#else
    if (audit_0ulp) {
        p.middle_fp16 = m;
        p.middle_quant = 0u;
    } else {
        p.middle_fp16 = 0u;
        p.middle_quant = m;
    }
#endif
    return p;
}

static inline uint64_t kont_kv_paging_wire_bytes(kont_kv_sink_plan_t p,
                                                 uint64_t fp_page_bytes,
                                                 uint64_t quant_page_bytes) {
    uint64_t exact_pages = (uint64_t)p.sink_pages + (uint64_t)p.middle_fp16 + (uint64_t)p.tail_pages;
    return exact_pages * fp_page_bytes + (uint64_t)p.middle_quant * quant_page_bytes;
}

/* --- Runtime Bounded Flat C11 Speculative Memo-Tree (`csrc/core/spec_memo_tree.c`) --- */

typedef struct kont_smt_index kont_smt_index_t;

kont_smt_index_t *kont_smt_create(uint32_t cap_traces, uint32_t max_trace_len);
void              kont_smt_destroy(kont_smt_index_t *idx);

/* Record verified token sequence `toks[0..len-1]` (zero hot-path malloc). */
int32_t  kont_smt_record_trace(kont_smt_index_t *idx, uint64_t model_digest,
                               uint32_t quant_mode, uint64_t zone_mask, uint64_t fact_kt,
                               const uint32_t *toks, uint32_t len);

/* Extract longest/freshest valid verified draft span `out_toks[0..got-1]`
 * (`0 <= got <= min(max_w, 63)`) immediately following exact 4-token `tail4`. */
uint32_t kont_smt_graft_draft(kont_smt_index_t *idx, uint64_t model_digest,
                              uint32_t quant_mode, const uint32_t tail4[4],
                              uint32_t max_w, uint32_t *out_toks);

/* M9a: Batched single-seqlock-bracket graft for `batch_size` (`1..256`)
 * concurrent 4-token anchors `tails_4b[4 * b]` -> `out_toks[b * cap_w]` &
 * `out_lens[b]`. Amortizes FFI crossing & ARM64 `ldar`/`dmb ishld` by `B`x.
 * Returns total grafted tokens summed across the batch. */
uint32_t kont_smt_graft_batch(kont_smt_index_t *idx, uint64_t model_digest,
                              uint32_t quant_mode, const uint32_t *tails_4b,
                              uint32_t batch_size, uint32_t max_w,
                              uint32_t *out_toks, uint32_t *out_lens);

/* Bi-temporal retraction: drops traces touching `dirty_mask` or `fact_kt > max_valid_kt`. */
uint32_t kont_smt_retract_zones(kont_smt_index_t *idx, uint64_t dirty_mask, uint64_t max_valid_kt);

/* out6 = [live_traces, recorded_total, lookups, hits, tokens_grafted, retracted_traces]. */
int32_t  kont_smt_stats(const kont_smt_index_t *idx, uint64_t out6[6]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SPEC_MEMO_TREE_H */
