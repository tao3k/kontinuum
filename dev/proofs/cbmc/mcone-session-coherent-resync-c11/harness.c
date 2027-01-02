/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 6-Mutant Red-Team Harness for:
 *   1. Session-Coherent Neural-Spine (`DFlash`) Context Resync & Prefetch Fencing
 *   2. Margin-Adaptive Demand-Driven Competing-Root Compression (Zero Hardcoding)
 *
 * Run clean:
 *   cbmc dev/proofs/cbmc/mcone-session-coherent-resync-c11/harness.c --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check
 * Run mutants (`MUTANT=1..6`, each must fail with `rc=10`):
 *   cbmc -DMUTANT=k dev/proofs/cbmc/mcone-session-coherent-resync-c11/harness.c ...
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);
extern bool nondet_bool(void);

typedef enum {
    ACT_NOOP = 0,
    ACT_SYNC_PREFILL = 1,
    ACT_ROLLBACK_PREFIX = 2,
    ACT_PURGE_RESET = 3
} resync_action_t;

typedef struct {
    uint32_t active_owner;
    uint32_t df_base;
    uint32_t df_abs;
    bool prefetch_valid;
    uint32_t resync_count;
    uint32_t sync_epoch;
} resync_state_t;

static resync_action_t classify_resync(
    bool same_owner,
    bool ext_synced,
    bool contig,
    uint32_t df_base,
    uint32_t df_abs,
    uint32_t target_pos)
{
#if MUTANT == 2
    /* Mutant 2: Ignores `ext_synced` on equal-pos contiguous fast path. */
    if (same_owner && contig && df_abs == target_pos) {
        return ACT_NOOP;
    }
#else
    if (same_owner && contig && df_abs == target_pos && !ext_synced) {
        return ACT_NOOP;
    }
#endif

#if MUTANT == 1
    /* Mutant 1: Allows unsynced cross-session switch to run `sync_prefill` instead of `purge_reset`. */
    if (!same_owner && !ext_synced && df_abs >= target_pos) {
        return ACT_PURGE_RESET;
    }
#else
    if (!same_owner && !ext_synced) {
        return ACT_PURGE_RESET;
    }
#endif

    if (df_abs < target_pos) {
        return ACT_SYNC_PREFILL;
    }

#if MUTANT == 4
    /* Mutant 4: Permits prefix rollback when `target_pos < df_base`. */
    if (target_pos <= df_abs) {
        return ACT_ROLLBACK_PREFIX;
    }
#else
    if (df_base <= target_pos && target_pos <= df_abs) {
        return ACT_ROLLBACK_PREFIX;
    }
#endif

    return ACT_PURGE_RESET;
}

static resync_state_t apply_resync(
    resync_state_t st,
    uint32_t my_owner,
    uint32_t target_pos,
    bool ext_synced,
    bool contig,
    uint32_t grounded_rows)
{
    bool same_owner = (st.active_owner == my_owner);
    resync_action_t act =
        classify_resync(same_owner, ext_synced, contig, st.df_base, st.df_abs, target_pos);
    resync_state_t out = st;

    if (act == ACT_NOOP) {
#if MUTANT == 3
        /* Mutant 3: Drains prefetch even on contiguous coherent `noop`. */
        out.prefetch_valid = false;
        out.resync_count = st.resync_count + 1u;
#endif
        return out;
    }

    out.active_owner = my_owner;
    out.prefetch_valid = false;
    out.resync_count = st.resync_count + 1u;
    out.sync_epoch = st.sync_epoch + 1u;

    if (act == ACT_SYNC_PREFILL) {
        uint32_t sum = st.df_abs + grounded_rows;
        uint32_t new_abs = (sum < target_pos) ? sum : target_pos;
        out.df_base = (st.df_base <= new_abs) ? st.df_base : 0u;
        out.df_abs = new_abs;
    } else if (act == ACT_ROLLBACK_PREFIX) {
        out.df_base = st.df_base;
        out.df_abs = target_pos;
    } else {
        out.df_base = 0u;
        out.df_abs = 0u;
    }
    return out;
}

static uint32_t adaptive_root_width(
    uint32_t desired_roots,
    uint32_t min_roots,
    uint32_t slot_cap,
    uint32_t primary_depth,
    uint32_t margin_bps,
    uint32_t compress_margin_bps,
    uint32_t n_forks,
    bool enabled)
{
    if (primary_depth >= slot_cap) {
        return min_roots;
    }
    uint32_t avail_roots = (slot_cap - primary_depth) + 1u;
    uint32_t min_da = (desired_roots < avail_roots) ? desired_roots : avail_roots;
    uint32_t max_fit = (min_roots > min_da) ? min_roots : min_da;
    uint32_t free_dark = (slot_cap - primary_depth) - (max_fit - 1u);

#if MUTANT == 6
    /* Mutant 6: Drops `margin_bps >= compress_margin_bps` guard. */
    bool do_compress = enabled && (n_forks > 0u) && (n_forks > free_dark);
#else
    bool do_compress = enabled && (n_forks > 0u) &&
                       (margin_bps >= compress_margin_bps) &&
                       (n_forks > free_dark);
#endif

    if (do_compress) {
        uint32_t needed = n_forks - free_dark;
#if MUTANT == 5
        /* Mutant 5: Drops `min_roots >= 2` floor during compression. */
        return (max_fit > needed) ? (max_fit - needed) : 1u;
#else
        uint32_t shrunk = (max_fit > needed) ? (max_fit - needed) : 0u;
        return (shrunk > min_roots) ? shrunk : min_roots;
#endif
    }
    return max_fit;
}

int main(void)
{
    /* 1. Nondeterministic session-coherent resync verification */
    resync_state_t st;
    st.active_owner = nondet_u32();
    st.df_base = nondet_u32();
    st.df_abs = nondet_u32();
    st.prefetch_valid = nondet_bool();
    st.resync_count = nondet_u32();
    st.sync_epoch = nondet_u32();

    uint32_t my_owner = nondet_u32();
    uint32_t target_pos = nondet_u32();
    uint32_t grounded_rows = nondet_u32();
    bool ext_synced = nondet_bool();
    bool contig = nondet_bool();

    __CPROVER_assume(st.active_owner <= 8u && my_owner <= 8u);
    __CPROVER_assume(st.df_base <= st.df_abs && st.df_abs <= 4096u);
    __CPROVER_assume(target_pos <= 4096u && grounded_rows <= 256u);
    __CPROVER_assume(st.resync_count <= 100000u && st.sync_epoch <= 100000u);

    bool same_owner = (st.active_owner == my_owner);
    resync_action_t act =
        classify_resync(same_owner, ext_synced, contig, st.df_base, st.df_abs, target_pos);
    resync_state_t out =
        apply_resync(st, my_owner, target_pos, ext_synced, contig, grounded_rows);

    /* Universal post-state invariants */
    assert(out.active_owner == my_owner);
    assert(out.df_base <= out.df_abs);
    assert(out.df_abs <= target_pos);

    /* Contiguous coherent fast path: zero resync, prefetch preserved */
    if (same_owner && contig && (st.df_abs == target_pos) && !ext_synced) {
        assert(act == ACT_NOOP);
        assert(out.prefetch_valid == st.prefetch_valid);
        assert(out.resync_count == st.resync_count);
        assert(out.sync_epoch == st.sync_epoch);
    }

    /* External epoch shift must never bypass resync */
    if (ext_synced) {
        assert(act != ACT_NOOP);
        assert(!out.prefetch_valid);
        assert(out.resync_count == st.resync_count + 1u);
    }

    /* Unsynced cross-session switch must unconditionally purge prior KV */
    if (!same_owner && !ext_synced) {
        assert(act == ACT_PURGE_RESET);
        assert(out.df_base == 0u && out.df_abs == 0u);
        assert(!out.prefetch_valid);
    }

    /* 2. Nondeterministic margin-adaptive competing-root compression */
    uint32_t slot_cap = nondet_u32();
    uint32_t desired_roots = nondet_u32();
    uint32_t min_roots = nondet_u32();
    uint32_t primary_depth = nondet_u32();
    uint32_t margin_bps = nondet_u32();
    uint32_t compress_margin_bps = nondet_u32();
    uint32_t n_forks = nondet_u32();
    bool enabled = nondet_bool();

    __CPROVER_assume(slot_cap >= 4u && slot_cap <= 32u);
    __CPROVER_assume(min_roots >= 2u && min_roots <= desired_roots && desired_roots <= slot_cap);
    __CPROVER_assume(primary_depth >= 1u && primary_depth <= slot_cap);
    __CPROVER_assume(primary_depth + (min_roots - 1u) <= slot_cap);
    __CPROVER_assume(margin_bps <= 10000u && compress_margin_bps <= 10000u);
    __CPROVER_assume(n_forks <= 8u);

    uint32_t avail_roots = (slot_cap - primary_depth) + 1u;
    uint32_t min_da = (desired_roots < avail_roots) ? desired_roots : avail_roots;
    uint32_t max_fit = (min_roots > min_da) ? min_roots : min_da;

    uint32_t eff_k = adaptive_root_width(
        desired_roots, min_roots, slot_cap, primary_depth,
        margin_bps, compress_margin_bps, n_forks, enabled);

    assert(eff_k >= min_roots);
    assert(eff_k <= desired_roots);
    assert(eff_k <= max_fit);
    assert(primary_depth + (eff_k - 1u) <= slot_cap);
    assert((max_fit - eff_k) <= n_forks);

    if (!enabled || n_forks == 0u || margin_bps < compress_margin_bps) {
        assert(eff_k == max_fit);
    }

    return 0;
}
