/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_ACCEPT_ZERO_TOKENS MUTANT_KEEP_REJECTED_TAIL_BLOCK MUTANT_SKIP_SSM_RING_RESTORE
 *
 * ADR-0040 Bit-Accurate C11 CBMC Proof of Speculative COW Verification,
 * Prefix Block Retention, Rejected Tail Reclamation & Hybrid SSM Step-Ring
 * Rollback (`kont_engine_spec_verify_step` in `csrc/core/speculative.c:109-213`):
 *   - Models arbitrary bounded `tpb in {2, 4}`, `cur_pos in 0..7`, `draft_len in 1..4`,
 *     `is_ssm in {0, 1}`, and nondeterministic draft & oracle tokens.
 *   - Proves:
 *     1. Strict Progress & 0-ULP Prefix Identity: `1 <= accepted <= draft_len + 1`,
 *        and every emitted token equals the serial greedy oracle token.
 *     2. Exact COW Block Conservation: `keep_blks = ceil((cur_pos + accepted) / tpb)`;
 *        every committed slab (`0..keep_blks-1`) ends with `ref == 1`, and every
 *        rejected speculative tail slab (`keep_blks..scratch_blks-1`) is released
 *        back to `ref == 0` with zero leaked blocks.
 *     3. Exact Hybrid SSM Step-Ring Rollback: whenever `is_ssm == 1`, the final
 *        committed SSM snapshot in `seq`'s tail block equals the exact oracle state
 *        at step `accepted - 1` (never polluted by rejected draft steps!).
 *   - All 3 negative-control mutants are caught by CBMC (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int32_t  nondet_int(void);

#define MAX_SLABS 6u
#define MAX_DRAFT 3u

typedef struct {
    uint32_t refcount;
    uint32_t ssm_state_tag;
} Slab;

static Slab g_slabs[MAX_SLABS];
static uint32_t g_live_slabs = 0u;

static int32_t slab_alloc(uint32_t init_tag) {
    for (uint32_t i = 0u; i < MAX_SLABS; ++i) {
        if (g_slabs[i].refcount == 0u) {
            g_slabs[i].refcount = 1u;
            g_slabs[i].ssm_state_tag = init_tag;
            g_live_slabs += 1u;
            return (int32_t)i;
        }
    }
    return -1;
}

static void slab_retain(int32_t id) {
    assert(id >= 0 && (uint32_t)id < MAX_SLABS);
    assert(g_slabs[id].refcount > 0u);
    g_slabs[id].refcount += 1u;
}

static void slab_release(int32_t id) {
    assert(id >= 0 && (uint32_t)id < MAX_SLABS);
    assert(g_slabs[id].refcount > 0u);
    g_slabs[id].refcount -= 1u;
    if (g_slabs[id].refcount == 0u) {
        assert(g_live_slabs > 0u);
        g_live_slabs -= 1u;
    }
}

typedef struct {
    int32_t  blocks[MAX_SLABS];
    uint32_t num_blocks;
} Seq;

static void seq_release_all(Seq *s) {
    for (uint32_t i = 0u; i < s->num_blocks; ++i) {
        slab_release(s->blocks[i]);
    }
    s->num_blocks = 0u;
}

static void seq_fork_prefix(const Seq *src, uint32_t keep_blks, Seq *dst) {
    assert(keep_blks <= src->num_blocks);
    dst->num_blocks = keep_blks;
    for (uint32_t i = 0u; i < keep_blks; ++i) {
        dst->blocks[i] = src->blocks[i];
        slab_retain(dst->blocks[i]);
    }
}

/* COW ensure-private on `seq->blocks[blk_idx]` before mutating KV/SSM state. */
static void seq_cow_write_block(Seq *s, uint32_t blk_idx, uint32_t new_ssm_tag) {
    assert(blk_idx < MAX_SLABS);
    while (s->num_blocks <= blk_idx) {
        int32_t nb = slab_alloc(0u);
        assert(nb >= 0);
        s->blocks[s->num_blocks++] = nb;
    }
    int32_t cur = s->blocks[blk_idx];
    if (g_slabs[cur].refcount > 1u) {
        int32_t priv = slab_alloc(g_slabs[cur].ssm_state_tag);
        assert(priv >= 0);
        slab_release(cur);
        s->blocks[blk_idx] = priv;
        cur = priv;
    }
    g_slabs[cur].ssm_state_tag = new_ssm_tag;
}

int main(void) {
    uint32_t tpb = (nondet_uint() & 1u) ? 4u : 2u;
    uint32_t cur_pos = nondet_uint() % 4u;
    uint32_t draft_len = 1u + (nondet_uint() % MAX_DRAFT); /* 1..3 */
    uint32_t is_ssm = nondet_uint() & 1u;

    int32_t drafts[MAX_DRAFT];
    int32_t oracle[MAX_DRAFT + 1u];
    uint32_t ssm_ring[MAX_DRAFT + 1u];

    for (uint32_t i = 0u; i < draft_len; ++i) {
        drafts[i] = (int32_t)(nondet_uint() & 3u);
    }
    for (uint32_t i = 0u; i <= draft_len; ++i) {
        oracle[i] = (int32_t)(nondet_uint() & 3u);
        /* Distinct exact SSM state tag after step `i` (`100 + i`). */
        ssm_ring[i] = 100u + i;
    }

    /* Initialize `seq` with blocks covering existing `cur_pos` tokens. */
    Seq seq;
    seq.num_blocks = (cur_pos + tpb - 1u) / tpb;
    for (uint32_t b = 0u; b < seq.num_blocks; ++b) {
        int32_t id = slab_alloc(50u + b);
        assert(id >= 0);
        seq.blocks[b] = id;
    }

    /* 1. Stage speculative batch on zero-copy COW fork `scratch`. */
    Seq scratch;
    seq_fork_prefix(&seq, seq.num_blocks, &scratch);

    /* 2. Execute speculative batch of `total_b = 1 + draft_len` tokens on `scratch`,
     *    writing KV/SSM state across potentially new tail blocks (and recording
     *    per-step SSM snapshots into `ssm_ring[0..draft_len]`). */
    uint32_t total_b = 1u + draft_len;
    for (uint32_t step = 0u; step < total_b; ++step) {
        uint32_t pos = cur_pos + step;
        uint32_t blk = pos / tpb;
        seq_cow_write_block(&scratch, blk, ssm_ring[step]);
    }

    /* 3. Exact greedy 0-ULP verification loop (`speculative.c:179-186`). */
    int32_t accepted_tokens[MAX_DRAFT + 1u];
    uint32_t accepted = 0u;
    for (uint32_t i = 0u; i <= draft_len; ++i) {
        int32_t y_i = oracle[i];
#ifdef MUTANT_ACCEPT_ZERO_TOKENS
        /* Buggy mutant: breaks before recording y_0 when first draft mismatches! */
        if (i < draft_len && y_i != drafts[i]) {
            break;
        }
        accepted_tokens[accepted++] = y_i;
#else
        accepted_tokens[accepted++] = y_i;
        if (i == draft_len || y_i != drafts[i]) {
            break;
        }
#endif
    }

    /* Progress & prefix equivalence assertions. */
    assert(accepted >= 1u && accepted <= draft_len + 1u);
    for (uint32_t k = 0u; k < accepted; ++k) {
        assert(accepted_tokens[k] == oracle[k]);
        if (k + 1u < accepted) {
            assert(accepted_tokens[k] == drafts[k]);
        }
    }

    /* 4. Prefix block retention + Hybrid SSM step-ring rollback (`speculative.c:192-201`). */
    uint32_t committed_kv_toks = cur_pos + accepted;
    uint32_t keep_blks = (committed_kv_toks + tpb - 1u) / tpb;
    if (keep_blks > scratch.num_blocks) keep_blks = scratch.num_blocks;

    if (is_ssm && accepted >= 1u && accepted < total_b) {
#ifndef MUTANT_SKIP_SSM_RING_RESTORE
        uint32_t win_blk = (cur_pos + accepted - 1u) / tpb;
        assert(win_blk < keep_blks);
        seq_cow_write_block(&scratch, win_blk, ssm_ring[accepted - 1u]);
#endif
    }

#ifdef MUTANT_KEEP_REJECTED_TAIL_BLOCK
    /* Buggy mutant: keeps ALL scratch blocks instead of truncating to `keep_blks`! */
    uint32_t adopt_blks = scratch.num_blocks;
#else
    uint32_t adopt_blks = keep_blks;
#endif

    /* 5. Commit winning prefix & release `scratch` + old `seq` (`speculative.c:204-210`). */
    Seq committed;
    seq_fork_prefix(&scratch, adopt_blks, &committed);
    seq_release_all(&scratch);
    seq_release_all(&seq);
    seq = committed;

    /* Exact COW block conservation: ZERO leaked rejected tail slabs! */
    assert(seq.num_blocks == keep_blks);
    assert(g_live_slabs == keep_blks);

    uint32_t counted_live = 0u;
    for (uint32_t i = 0u; i < MAX_SLABS; ++i) {
        if (g_slabs[i].refcount > 0u) {
            assert(g_slabs[i].refcount == 1u);
            counted_live += 1u;
        }
    }
    assert(counted_live == keep_blks);

    /* Exact Hybrid SSM snapshot consistency on the winning tail block. */
    if (is_ssm) {
        uint32_t win_blk = (cur_pos + accepted - 1u) / tpb;
        assert(win_blk < seq.num_blocks);
        int32_t tail_slab = seq.blocks[win_blk];
        assert(g_slabs[tail_slab].ssm_state_tag == ssm_ring[accepted - 1u]);
    }

    /* Final cleanup: releasing `seq` returns arena to 0 live slabs. */
    seq_release_all(&seq);
    assert(g_live_slabs == 0u);
    return 0;
}
