/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for Layer-Major Concurrent
 * Batch Execution, Single-Sync Wave Coexistence Governance, Multi-Row
 * Expert-Grouped Weight Amortization, and Batched Tri-Backend 256B Layer Tapes.
 *
 * Baseline:
 *   cbmc --bounds-check --signed-overflow-check --unwind 12 --unwinding-assertions \
 *     --slice-formula dev/proofs/cbmc/layer-major-batched-elastic-moe-c11/harness.c
 *
 * Red-Team Mutants (all must fail with rc = 10):
 *   -DMUTANT_1 : admit layer-major batching when two rows share the same sequence ID
 *   -DMUTANT_2 : run prewave coexistence sync per row instead of once per distinct bank
 *   -DMUTANT_3 : read weight blocks once per row instead of once per expert group
 *   -DMUTANT_4 : admit a batched 256B GPU dispatch record with group_size == 0 (grid_y == 0)
 *   -DMUTANT_5 : write partial layer 256B records before checking trailing expert seal/group
 *   -DMUTANT_6 : allow lowbit dtype_code == 1 under exact_lossless or grammar_constrained
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern _Bool    nondet_bool(void);
extern void     __CPROVER_assume(_Bool cond);

#define MAX_BATCH     4U
#define MAX_K_EFF     4U
#define MAX_TAPE_RECS 8U

#define BACKEND_METAL  0U
#define BACKEND_CUDA   1U
#define BACKEND_ASCEND 2U

#define TIER_BASE_CORE     0U
#define TIER_HOT_RESIDENT  1U
#define TIER_LOWBIT_EORA   2U
#define TIER_LOWBIT_WARM   3U
#define TIER_COLD_UNLOADED 4U

typedef struct {
    _Bool    admitted;
    uint32_t dtype_code;
    _Bool    eora_epilogue;
    uint32_t dispatch_count;
    uint32_t block_x;
    uint32_t grid_x;
    uint32_t grid_y;
} batched_plan_t;

typedef struct {
    uint32_t pso_id;
    uint32_t grid_x;
    uint32_t grid_y;
    uint32_t block_x;
    uint32_t dtype_code;
    uint32_t layer_id;
    uint32_t expert_id;
    uint32_t group_size;
} dispatch_rec_256b_t;

static _Bool admit_layer_major(uint32_t batch_len, uint32_t slice_len,
                               _Bool has_dup_coalesce, _Bool ssm_capture,
                               _Bool looped_model,
                               const uint32_t seq_ids[MAX_BATCH]) {
    if (batch_len <= 1U || slice_len == 0U || has_dup_coalesce || ssm_capture || looped_model) {
        return 0;
    }
#ifndef MUTANT_1
    for (uint32_t i = 0U; i < batch_len; ++i) {
        for (uint32_t j = i + 1U; j < batch_len; ++j) {
            if (seq_ids[i] == seq_ids[j]) {
                return 0;
            }
        }
    }
#endif
    return 1;
}

static uint32_t count_wave_prewave_syncs(uint32_t batch_len,
                                         const uint32_t bank_ids[MAX_BATCH]) {
    uint32_t syncs = 0U;
    uint32_t seen[MAX_BATCH];
    uint32_t n_seen = 0U;
    for (uint32_t i = 0U; i < batch_len; ++i) {
#ifdef MUTANT_2
        syncs += 1U;
#else
        _Bool found = 0;
        for (uint32_t s = 0U; s < n_seen; ++s) {
            if (seen[s] == bank_ids[i]) {
                found = 1;
                break;
            }
        }
        if (!found) {
            seen[n_seen] = bank_ids[i];
            n_seen += 1U;
            syncs += 1U;
        }
#endif
    }
    return syncs;
}

static uint32_t expert_group_block_reads(uint32_t group_size, uint32_t n_blocks) {
    if (group_size == 0U) {
        return 0U;
    }
#ifdef MUTANT_3
    uint32_t reads = 0U;
    for (uint32_t r = 0U; r < group_size; ++r) {
        reads += n_blocks;
    }
    return reads;
#else
    return n_blocks;
#endif
}

static uint32_t backend_tile_width(uint32_t backend) {
    return (backend == BACKEND_ASCEND) ? 16U : 32U;
}

static uint32_t ceil_div_tile(uint32_t rows, uint32_t backend) {
    if (rows == 0U) {
        return 0U;
    }
    if (backend == BACKEND_ASCEND) {
        return (rows + 15U) >> 4;
    }
    return (rows + 31U) >> 5;
}

static batched_plan_t plan_batched_dispatch(uint32_t backend, uint32_t tier,
                                            uint32_t rows, uint32_t eora_rank,
                                            uint32_t group_size,
                                            _Bool exact_lossless,
                                            _Bool grammar_constrained,
                                            _Bool seal_valid) {
    batched_plan_t p;
    p.block_x = backend_tile_width(backend);
    p.grid_x  = ceil_div_tile(rows, backend);
    p.grid_y  = 0U;
    p.admitted = 0;
    p.dtype_code = 0U;
    p.eora_epilogue = 0;
    p.dispatch_count = 0U;

    if (!seal_valid) {
        return p;
    }
#ifndef MUTANT_4
    if (group_size == 0U) {
        return p;
    }
#endif

#ifndef MUTANT_6
    if (exact_lossless || grammar_constrained) {
        p.admitted = 1;
        p.dtype_code = 0U;
        p.eora_epilogue = 0;
        p.dispatch_count = 1U;
        p.grid_y = group_size;
        return p;
    }
#endif

    p.admitted = 1;
    p.grid_y = group_size;
    if (tier == TIER_LOWBIT_EORA && eora_rank > 0U) {
        p.dtype_code = 1U;
        p.eora_epilogue = 1;
        p.dispatch_count = 2U;
    } else if (tier == TIER_LOWBIT_EORA || tier == TIER_LOWBIT_WARM) {
        p.dtype_code = 1U;
        p.eora_epilogue = 0;
        p.dispatch_count = 1U;
    } else {
        p.dtype_code = 0U;
        p.eora_epilogue = 0;
        p.dispatch_count = 1U;
    }
    return p;
}

static _Bool pack_batched_layer_tape(uint32_t backend, uint32_t layer_id,
                                     uint32_t k_eff,
                                     const uint32_t eids[MAX_K_EFF],
                                     const batched_plan_t plans[MAX_K_EFF],
                                     const uint32_t group_sizes[MAX_K_EFF],
                                     uint32_t base_rec, uint32_t max_recs,
                                     dispatch_rec_256b_t tape[MAX_TAPE_RECS],
                                     uint32_t *out_emitted) {
    *out_emitted = 0U;
    if (k_eff > MAX_K_EFF || base_rec > MAX_TAPE_RECS) {
        return 0;
    }

#ifndef MUTANT_5
    uint32_t total = 0U;
    for (uint32_t i = 0U; i < k_eff; ++i) {
        if (!plans[i].admitted || plans[i].grid_y == 0U) {
            return 0;
        }
        total += plans[i].dispatch_count;
    }
    if (total > max_recs || base_rec + total > MAX_TAPE_RECS) {
        return 0;
    }
#endif

    uint32_t cur = base_rec;
    for (uint32_t i = 0U; i < k_eff; ++i) {
        if (!plans[i].admitted || plans[i].grid_y == 0U) {
            return 0;
        }
        if (cur + plans[i].dispatch_count > MAX_TAPE_RECS ||
            (cur - base_rec) + plans[i].dispatch_count > max_recs) {
            return 0;
        }
        tape[cur].pso_id     = 10U;
        tape[cur].grid_x     = plans[i].grid_x;
        tape[cur].grid_y     = plans[i].grid_y;
        tape[cur].block_x    = plans[i].block_x;
        tape[cur].dtype_code = plans[i].dtype_code;
        tape[cur].layer_id   = layer_id;
        tape[cur].expert_id  = eids[i];
        tape[cur].group_size = group_sizes[i];
        cur += 1U;
        if (plans[i].eora_epilogue) {
            tape[cur].pso_id     = 11U;
            tape[cur].grid_x     = plans[i].grid_x;
            tape[cur].grid_y     = plans[i].grid_y;
            tape[cur].block_x    = plans[i].block_x;
            tape[cur].dtype_code = plans[i].dtype_code;
            tape[cur].layer_id   = layer_id;
            tape[cur].expert_id  = eids[i];
            tape[cur].group_size = group_sizes[i];
            cur += 1U;
        }
    }
    *out_emitted = cur - base_rec;
    return 1;
}

int main(void) {
    /* 1. Distinct-sequence layer-major admission guard */
    uint32_t batch_len = nondet_u32();
    uint32_t slice_len = nondet_u32();
    __CPROVER_assume(batch_len <= MAX_BATCH);
    __CPROVER_assume(slice_len <= 4U);

    uint32_t seq_ids[MAX_BATCH];
    for (uint32_t i = 0U; i < MAX_BATCH; ++i) {
        seq_ids[i] = nondet_u32();
        __CPROVER_assume(seq_ids[i] < 8U);
    }
    _Bool has_dup_coal = nondet_bool();
    _Bool ssm_cap      = nondet_bool();
    _Bool looped       = nondet_bool();

    _Bool lm_ok = admit_layer_major(batch_len, slice_len, has_dup_coal, ssm_cap, looped, seq_ids);
    if (lm_ok) {
        assert(batch_len > 1U);
        assert(slice_len > 0U);
        assert(!has_dup_coal && !ssm_cap && !looped);
        for (uint32_t i = 0U; i < batch_len; ++i) {
            for (uint32_t j = i + 1U; j < batch_len; ++j) {
                assert(seq_ids[i] != seq_ids[j]);
            }
        }
    }

    /* 2. Single-sync wave coexistence for shared bank */
    uint32_t shared_bank_id = nondet_u32();
    __CPROVER_assume(shared_bank_id < 8U);
    uint32_t bank_ids[MAX_BATCH];
    for (uint32_t i = 0U; i < MAX_BATCH; ++i) {
        bank_ids[i] = shared_bank_id;
    }
    if (batch_len >= 1U) {
        uint32_t syncs = count_wave_prewave_syncs(batch_len, bank_ids);
        assert(syncs == 1U);
    }

    /* 3. Multi-row expert-grouped block read amortization */
    uint32_t grp = nondet_u32();
    uint32_t nblk = nondet_u32();
    __CPROVER_assume(grp >= 1U && grp <= MAX_BATCH);
    __CPROVER_assume(nblk >= 1U && nblk <= 16U);
    uint32_t reads = expert_group_block_reads(grp, nblk);
    assert(reads == nblk);

    /* 4. Batched tri-backend 256B layer tape soundness & atomicity */
    uint32_t backend = nondet_u32();
    __CPROVER_assume(backend <= BACKEND_ASCEND);
    uint32_t layer_id = nondet_u32();
    __CPROVER_assume(layer_id < 4U);
    uint32_t k_eff = nondet_u32();
    __CPROVER_assume(k_eff >= 1U && k_eff <= MAX_K_EFF);
    _Bool exact_lossless = nondet_bool();
    _Bool grammar_constr = nondet_bool();

    uint32_t eids[MAX_K_EFF];
    uint32_t gsizes[MAX_K_EFF];
    batched_plan_t plans[MAX_K_EFF];
    _Bool any_bad = 0;

    for (uint32_t i = 0U; i < MAX_K_EFF; ++i) {
        eids[i] = i;
        uint32_t tier = nondet_u32();
        __CPROVER_assume(tier <= TIER_COLD_UNLOADED);
        uint32_t rows = nondet_u32();
        __CPROVER_assume(rows >= 16U && rows <= 128U);
        uint32_t rank = nondet_u32();
        __CPROVER_assume(rank <= 8U);
        gsizes[i] = nondet_u32();
        __CPROVER_assume(gsizes[i] <= MAX_BATCH);
        _Bool seal_ok = nondet_bool();

        plans[i] = plan_batched_dispatch(backend, tier, rows, rank, gsizes[i],
                                         exact_lossless, grammar_constr, seal_ok);
        if (i < k_eff) {
            if (!seal_ok || gsizes[i] == 0U) {
                assert(!plans[i].admitted);
                assert(plans[i].dispatch_count == 0U);
                any_bad = 1;
            }
            if (plans[i].admitted) {
                assert(plans[i].grid_y == gsizes[i] && plans[i].grid_y >= 1U);
                assert(plans[i].block_x == ((backend == BACKEND_ASCEND) ? 16U : 32U));
                if (exact_lossless || grammar_constr) {
                    assert(plans[i].dtype_code == 0U);
                    assert(!plans[i].eora_epilogue);
                }
            }
        }
    }

    dispatch_rec_256b_t tape[MAX_TAPE_RECS];
    for (uint32_t t = 0U; t < MAX_TAPE_RECS; ++t) {
        tape[t].pso_id = 0xDEADBEEFU;
        tape[t].grid_x = 0U;
        tape[t].grid_y = 0U;
        tape[t].block_x = 0U;
        tape[t].dtype_code = 0U;
        tape[t].layer_id = 0U;
        tape[t].expert_id = 0U;
        tape[t].group_size = 0U;
    }

    uint32_t base_rec = nondet_u32();
    uint32_t max_recs = nondet_u32();
    __CPROVER_assume(base_rec <= 2U);
    __CPROVER_assume(max_recs <= MAX_TAPE_RECS);

    uint32_t emitted = 0U;
    _Bool packed = pack_batched_layer_tape(backend, layer_id, k_eff, eids, plans, gsizes,
                                           base_rec, max_recs, tape, &emitted);
    if (!packed) {
        assert(emitted == 0U);
        for (uint32_t t = 0U; t < MAX_TAPE_RECS; ++t) {
            assert(tape[t].pso_id == 0xDEADBEEFU);
        }
    } else {
        assert(!any_bad);
        assert(emitted <= max_recs);
        assert(base_rec + emitted <= MAX_TAPE_RECS);
        for (uint32_t t = base_rec; t < base_rec + emitted; ++t) {
            assert(tape[t].grid_y >= 1U);
            assert(tape[t].layer_id == layer_id);
            if (exact_lossless || grammar_constr) {
                assert(tape[t].dtype_code == 0U);
            }
        }
    }

    return 0;
}
