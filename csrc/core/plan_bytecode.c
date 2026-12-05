/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure C11 Unbounded Scheme Plan Bytecode Validator, Unpacker & Layer Slicer
 * (`csrc/core/plan_bytecode.c`).
 *
 * Zero OS/POSIX/Metal/CUDA dependencies so both production engines and CBMC
 * bit-accurate symbolic verification (`dev/proofs/cbmc/plan-bytecode-provider-c11/`)
 * verify the exact same implementation.
 */

#include "kont_plan_bytecode.h"

#include <stdlib.h>
#include <string.h>

static inline uint64_t plan_fnv64_mix_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

static inline int scratch_slot_valid(uint8_t s, int allow_none) {
    if (s == (uint8_t)KONT_SCRATCH_NONE) return allow_none ? 1 : 0;
    return (s < (uint8_t)KONT_SCRATCH_COUNT) ? 1 : 0;
}

uint64_t kont_plan_program_digest_fnv64(const kont_plan_program_t *prog) {
    if (!prog || !prog->ops || prog->op_count == 0u || prog->op_count > KONT_PLAN_MAX_OPS) {
        return 0ULL;
    }
    uint64_t h = 14695981039346656037ULL;
    h = plan_fnv64_mix_u32(h, prog->magic);
    h = plan_fnv64_mix_u32(h, prog->version);
    h = plan_fnv64_mix_u32(h, prog->op_count);
    h = plan_fnv64_mix_u32(h, prog->n_layers);
    h = plan_fnv64_mix_u32(h, prog->regime);
    h = plan_fnv64_mix_u32(h, (uint32_t)prog->require_0ulp | ((uint32_t)prog->scheme_owned << 8u));
    for (uint32_t i = 0u; i < prog->op_count; ++i) {
        const kont_plan_op_t *op = &prog->ops[i];
        uint32_t w0 = (uint32_t)op->opcode
                    | ((uint32_t)op->src_slot_a << 16u)
                    | ((uint32_t)op->src_slot_b << 24u);
        uint32_t w1 = (uint32_t)op->dst_slot
                    | ((uint32_t)op->flags << 8u)
                    | ((uint32_t)op->layer_idx << 16u);
        h = plan_fnv64_mix_u32(h, w0);
        h = plan_fnv64_mix_u32(h, w1);
        h = plan_fnv64_mix_u32(h, op->param0);
        h = plan_fnv64_mix_u32(h, op->param1);
    }
    return (h == 0ULL) ? 1ULL : h;
}

int32_t kont_plan_program_validate(const kont_plan_program_t *prog, uint8_t require_0ulp) {
    if (!prog || !prog->ops) return 0;
    if (prog->magic != KONT_PLAN_MAGIC || prog->version != KONT_PLAN_VERSION) return 0;
    if (prog->op_count == 0u || prog->op_count > KONT_PLAN_MAX_OPS) return 0;
    if (prog->n_layers == 0u || prog->regime > 2u) return 0;
    if (require_0ulp && !prog->require_0ulp) return 0;

    const int enforce_0ulp = (require_0ulp || prog->require_0ulp) ? 1 : 0;
    uint32_t prev_layer = 0u;
    int saw_unrolled = 0, saw_per_iter = 0;

    for (uint32_t i = 0u; i < prog->op_count; ++i) {
        const kont_plan_op_t *op = &prog->ops[i];
        if (op->opcode >= (uint16_t)KONT_PLAN_OP_COUNT) return 0;
        if ((op->flags & ~(uint8_t)KONT_PLAN_OP_FLAG_KNOWN_MASK) != 0u) return 0;
        if (!scratch_slot_valid(op->src_slot_a, 1)) return 0;
        if (!scratch_slot_valid(op->src_slot_b, 1)) return 0;
        if (!scratch_slot_valid(op->dst_slot, 0))   return 0;

        /* Layer index monotonicity & bounds: either all KONT_PLAN_LAYER_PER_ITER, or
         * monotonically non-decreasing explicit layers in [0 .. n_layers - 1]. */
        if (op->layer_idx == (uint16_t)KONT_PLAN_LAYER_PER_ITER) {
            saw_per_iter = 1;
        } else {
            if ((uint32_t)op->layer_idx >= prog->n_layers) return 0;
            if (saw_unrolled && (uint32_t)op->layer_idx < prev_layer) return 0;
            prev_layer = (uint32_t)op->layer_idx;
            saw_unrolled = 1;
        }
        if (saw_per_iter && saw_unrolled) return 0;

        /* Lean Theorem 3 (`plan_bytecode_unbounded_capacity_and_audit_custody`):
         * Under `Audit0ULP`, EVERY instruction (native or Layer-4 provider) MUST be 0-ULP certified! */
#ifndef MUTANT_ALLOW_NON_0ULP_PLAN_OP
        if (enforce_0ulp && ((op->flags & KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK) == 0u)) {
            return 0;
        }
#endif

        /* Lean Theorem 4 (`plan_bytecode_static_scratch_coloring_disjoint`):
         * Every non-in-place instruction MUST have `dst_slot != src_slot_a && dst_slot != src_slot_b`. */
#ifndef MUTANT_SKIP_SCRATCH_ALIAS_CHECK
        if ((op->flags & KONT_PLAN_OP_FLAG_ALLOW_INPLACE) == 0u) {
            if (op->src_slot_a != (uint8_t)KONT_SCRATCH_NONE && op->dst_slot == op->src_slot_a) return 0;
            if (op->src_slot_b != (uint8_t)KONT_SCRATCH_NONE && op->dst_slot == op->src_slot_b) return 0;
        }
#endif
    }

    /* Canonical non-zero FNV-64 digest verification (prevents forged bytecode). */
#ifndef MUTANT_ACCEPT_FORGED_PLAN_DIGEST
    if (prog->plan_digest_fnv64 == 0ULL) return 0;
    if (prog->plan_digest_fnv64 != kont_plan_program_digest_fnv64(prog)) return 0;
#endif

    return 1;
}

kont_plan_program_t *kont_plan_program_create_from_u32(
    const uint32_t *words,
    uint32_t op_count,
    uint32_t n_layers,
    uint32_t regime,
    uint32_t generation,
    uint8_t  require_0ulp,
    uint8_t  scheme_owned,
    uint32_t fused_saved_ops,
    uint64_t expected_digest) {
    if (!words || op_count == 0u || op_count > KONT_PLAN_MAX_OPS || n_layers == 0u) {
        return NULL;
    }
    kont_plan_program_t *prog = (kont_plan_program_t *)calloc(1u, sizeof(kont_plan_program_t));
    if (!prog) return NULL;
    prog->ops = (kont_plan_op_t *)calloc((size_t)op_count, sizeof(kont_plan_op_t));
    if (!prog->ops) { free(prog); return NULL; }

    prog->magic           = KONT_PLAN_MAGIC;
    prog->version         = KONT_PLAN_VERSION;
    prog->op_count        = op_count;
    prog->n_layers        = n_layers;
    prog->regime          = regime;
    prog->generation      = generation;
    prog->require_0ulp    = require_0ulp ? 1u : 0u;
    prog->scheme_owned    = scheme_owned ? 1u : 0u;
    prog->fused_saved_ops = fused_saved_ops;

    uint32_t ext_ops = 0u;
    uint8_t unrolled = 0u;
    for (uint32_t i = 0u; i < op_count; ++i) {
        uint32_t w0 = words[i * 4u + 0u];
        uint32_t w1 = words[i * 4u + 1u];
        uint32_t w2 = words[i * 4u + 2u];
        uint32_t w3 = words[i * 4u + 3u];
        kont_plan_op_t *op = &prog->ops[i];
        op->opcode     = (uint16_t)(w0 & 0xFFFFu);
        op->src_slot_a = (uint8_t)((w0 >> 16u) & 0xFFu);
        op->src_slot_b = (uint8_t)((w0 >> 24u) & 0xFFu);
        op->dst_slot   = (uint8_t)(w1 & 0xFFu);
        op->flags      = (uint8_t)((w1 >> 8u) & 0xFFu);
        op->layer_idx  = (uint16_t)((w1 >> 16u) & 0xFFFFu);
        op->param0     = w2;
        op->param1     = w3;
        if (op->layer_idx != (uint16_t)KONT_PLAN_LAYER_PER_ITER) unrolled = 1u;
        if (op->opcode == (uint16_t)KONT_PLAN_OP_EXT_PROVIDER_LINEAR ||
            op->opcode == (uint16_t)KONT_PLAN_OP_EXT_PROVIDER_ATTN ||
            (op->flags & KONT_PLAN_OP_FLAG_USE_EXT_PROV) != 0u) {
            ext_ops++;
        }
    }
    prog->unrolled_layers  = unrolled;
    prog->ext_provider_ops = ext_ops;
    prog->plan_digest_fnv64 = expected_digest;

    if (!kont_plan_program_validate(prog, require_0ulp)) {
        kont_plan_program_destroy(prog);
        return NULL;
    }
    return prog;
}

kont_plan_program_t *kont_plan_program_clone(const kont_plan_program_t *src) {
    if (!src || !src->ops || src->op_count == 0u || src->op_count > KONT_PLAN_MAX_OPS) {
        return NULL;
    }
    kont_plan_program_t *dst = (kont_plan_program_t *)calloc(1u, sizeof(kont_plan_program_t));
    if (!dst) return NULL;
    *dst = *src;
    dst->ops = (kont_plan_op_t *)malloc((size_t)src->op_count * sizeof(kont_plan_op_t));
    if (!dst->ops) { free(dst); return NULL; }
    memcpy(dst->ops, src->ops, (size_t)src->op_count * sizeof(kont_plan_op_t));
    return dst;
}

void kont_plan_program_destroy(kont_plan_program_t *prog) {
    if (!prog) return;
    free(prog->ops);
    free(prog);
}

int32_t kont_plan_opcode_to_graph_op(uint16_t opcode) {
    if (opcode <= (uint16_t)KONT_PLAN_OP_SSM_DELTANET) return (int32_t)opcode;
    if (opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_NEXT) return (int32_t)KONT_PLAN_OP_RESIDUAL_ADD;
    if (opcode == (uint16_t)KONT_PLAN_OP_RMSNORM_FWHT_FUSED) return (int32_t)KONT_PLAN_OP_RMSNORM_ATT;
    if (opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_FWHT_NEXT) return (int32_t)KONT_PLAN_OP_RESIDUAL_ADD;
    if (opcode == (uint16_t)KONT_PLAN_OP_EXT_PROVIDER_ATTN) return (int32_t)KONT_PLAN_OP_GQA_ATTN;
    return -1;
}

uint32_t kont_plan_program_layer_ops(const kont_plan_program_t *prog,
                                     uint32_t layer_idx,
                                     const kont_plan_op_t **out_ops) {
    if (!prog || !prog->ops || prog->op_count == 0u) {
        if (out_ops) *out_ops = NULL;
        return 0u;
    }
    if (!prog->unrolled_layers) {
        if (out_ops) *out_ops = prog->ops;
        return prog->op_count;
    }
    /* Binary search for first op with `layer_idx` in monotonic unrolled plan. */
    uint32_t lo = 0u, hi = prog->op_count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1u);
        if ((uint32_t)prog->ops[mid].layer_idx < layer_idx) lo = mid + 1u;
        else hi = mid;
    }
    uint32_t start = lo;
    while (lo < prog->op_count && (uint32_t)prog->ops[lo].layer_idx == layer_idx) {
        lo++;
    }
    if (out_ops) *out_ops = (lo > start) ? &prog->ops[start] : NULL;
    return lo - start;
}

int32_t kont_plan_vm_exec_range(const kont_plan_program_t *prog,
                                const int32_t *fallback_graph_ops,
                                uint32_t fallback_op_count,
                                uint32_t layer_start,
                                uint32_t layer_end,
                                uint32_t total_layers,
                                uint8_t require_0ulp,
                                kont_plan_vm_op_fn exec_op,
                                void *ctx,
                                kont_plan_vm_stats_t *stats_out) {
    if (stats_out) memset(stats_out, 0, sizeof(*stats_out));
    if (!exec_op) return 0;
    if (layer_start > layer_end || layer_end > total_layers) return 0;
    if (layer_start == layer_end) return 1;

    if (prog) {
        if (!prog->ops || prog->op_count == 0u || prog->op_count > KONT_PLAN_MAX_OPS) return 0;
        if (prog->unrolled_layers && prog->n_layers < total_layers) return 0;
#ifndef MUTANT_VM_SKIP_AUDIT_CUSTODY
        if (require_0ulp && !prog->require_0ulp) return 0;
#endif
    } else if (!fallback_graph_ops || fallback_op_count == 0u) {
        return 0;
    }

    uint64_t dispatches = 0ULL;
    uint64_t fused_cnt  = 0ULL;
    uint32_t ran_layers = 0u;

    for (uint32_t l = layer_start; l < layer_end; ++l) {
        const kont_plan_op_t *pops = NULL;
        uint32_t op_cnt = prog
            ? kont_plan_program_layer_ops(prog, l, &pops)
            : fallback_op_count;
        if (op_cnt == 0u) return 0;

        ran_layers++;
        const int32_t is_last = (l + 1u == layer_end) ? 1 : 0;
        int stop_all = 0;

        for (uint32_t oi = 0u; oi < op_cnt; ++oi) {
            const kont_plan_op_t *op = pops ? &pops[oi] : NULL;
            int32_t gop = -1;
            if (op) {
#ifndef MUTANT_VM_SKIP_OPCODE_BOUNDS
                if (op->opcode >= (uint16_t)KONT_PLAN_OP_COUNT) return 0;
#endif
#ifndef MUTANT_VM_SKIP_AUDIT_CUSTODY
                if (require_0ulp && ((op->flags & (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK) == 0u)) {
                    return 0;
                }
#endif
                if ((op->flags & (uint8_t)KONT_PLAN_OP_FLAG_FUSED_NEXT_RMS) != 0u ||
                    op->opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_NEXT ||
                    op->opcode == (uint16_t)KONT_PLAN_OP_RMSNORM_FWHT_FUSED ||
                    op->opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_FWHT_NEXT) {
                    fused_cnt += 1ULL;
                }
                gop = kont_plan_opcode_to_graph_op(op->opcode);
            } else {
                gop = fallback_graph_ops[oi];
                if (gop < 0) continue;
            }
            dispatches += 1ULL;

            int32_t rc = exec_op(ctx, l, op, gop, is_last);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_LAYER_DONE) break;
            if (rc == KONT_PLAN_VM_STOP) { stop_all = 1; break; }
        }
        if (stop_all) break;
    }

    if (stats_out) {
        stats_out->ops_dispatched       = dispatches;
        stats_out->fused_ops_dispatched = fused_cnt;
        stats_out->layers_executed      = ran_layers;
    }
    return 1;
}

int32_t kont_plan_vm_exec(const kont_plan_program_t *prog,
                          const int32_t *fallback_graph_ops,
                          uint32_t fallback_op_count,
                          uint32_t n_layers,
                          uint8_t require_0ulp,
                          kont_plan_vm_op_fn exec_op,
                          void *ctx,
                          kont_plan_vm_stats_t *stats_out) {
    return kont_plan_vm_exec_range(prog, fallback_graph_ops, fallback_op_count,
                                   0u, n_layers, n_layers, require_0ulp,
                                   exec_op, ctx, stats_out);
}

static inline int plan_op_is_loop_meta(uint16_t opcode) {
    return (opcode == (uint16_t)KONT_PLAN_OP_LOOP_WORKSPACE_ENTER ||
            opcode == (uint16_t)KONT_PLAN_OP_LOOP_CROSS_PASS_MIX  ||
            opcode == (uint16_t)KONT_PLAN_OP_LOOP_ANCHOR_SAVE     ||
            opcode == (uint16_t)KONT_PLAN_OP_LOOP_CD_HIDDEN) ? 1 : 0;
}

static int32_t plan_vm_emit_loop_meta(uint16_t opcode, uint16_t layer_idx,
                                      uint32_t param0, uint32_t param1,
                                      kont_plan_vm_loop_op_fn exec_op, void *ctx,
                                      uint64_t *dispatches) {
    const kont_plan_op_t mop = {
        opcode, (uint8_t)KONT_SCRATCH_X, (uint8_t)KONT_SCRATCH_NONE,
        (uint8_t)KONT_SCRATCH_X,
        (uint8_t)(KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK | KONT_PLAN_OP_FLAG_ALLOW_INPLACE),
        layer_idx, param0, param1
    };
    *dispatches += 1ULL;
    return exec_op(ctx, NULL, &mop, -1);
}

static int32_t plan_vm_run_loop_layer(const kont_plan_program_t *prog,
                                      const int32_t *fallback_graph_ops,
                                      uint32_t fallback_op_count,
                                      const kont_plan_loop_step_t *step,
                                      uint8_t require_0ulp,
                                      kont_plan_vm_loop_op_fn exec_op, void *ctx,
                                      uint64_t *dispatches, uint64_t *fused_cnt,
                                      uint32_t *ran_layers) {
    const kont_plan_op_t *pops = NULL;
    uint32_t op_cnt = prog
        ? kont_plan_program_layer_ops(prog, step->phys_layer, &pops)
        : fallback_op_count;
    if (op_cnt == 0u) return KONT_PLAN_VM_ERR;
    *ran_layers += 1u;
    for (uint32_t oi = 0u; oi < op_cnt; ++oi) {
        const kont_plan_op_t *op = pops ? &pops[oi] : NULL;
        int32_t gop = -1;
        if (op) {
#ifndef MUTANT_VM_SKIP_OPCODE_BOUNDS
            if (op->opcode >= (uint16_t)KONT_PLAN_OP_COUNT) return KONT_PLAN_VM_ERR;
#endif
#ifndef MUTANT_VM_SKIP_AUDIT_CUSTODY
            if (require_0ulp && ((op->flags & (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK) == 0u)) {
                return KONT_PLAN_VM_ERR;
            }
#endif
            if (plan_op_is_loop_meta(op->opcode)) continue;
            if ((op->flags & (uint8_t)KONT_PLAN_OP_FLAG_FUSED_NEXT_RMS) != 0u ||
                op->opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_NEXT ||
                op->opcode == (uint16_t)KONT_PLAN_OP_RMSNORM_FWHT_FUSED ||
                op->opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_FWHT_NEXT) {
                *fused_cnt += 1ULL;
            }
            gop = kont_plan_opcode_to_graph_op(op->opcode);
        } else {
            gop = fallback_graph_ops[oi];
            if (gop < 0) continue;
        }
        *dispatches += 1ULL;
        int32_t rc = exec_op(ctx, step, op, gop);
        if (rc == KONT_PLAN_VM_ERR) return KONT_PLAN_VM_ERR;
        if (rc == KONT_PLAN_VM_LAYER_DONE) break;
        if (rc == KONT_PLAN_VM_STOP) return KONT_PLAN_VM_STOP;
    }
    return KONT_PLAN_VM_CONT;
}

int32_t kont_plan_vm_exec_looped_range(const kont_plan_program_t *prog,
                                       const int32_t *fallback_graph_ops,
                                       uint32_t fallback_op_count,
                                       const kont_plan_loop_desc_t *loop,
                                       uint32_t layer_start,
                                       uint32_t layer_end,
                                       uint32_t total_layers,
                                       uint8_t require_0ulp,
                                       kont_plan_vm_loop_op_fn exec_op,
                                       void *ctx,
                                       kont_plan_vm_stats_t *stats_out) {
    if (stats_out) memset(stats_out, 0, sizeof(*stats_out));
    if (!loop || !exec_op) return 0;
    if (layer_start > layer_end || layer_end > total_layers) return 0;
    if (loop->core_start > loop->core_end || loop->core_end > total_layers) return 0;
    if (loop->active_passes == 0u || loop->active_passes > loop->max_passes) return 0;
    if (layer_start == layer_end) return 1;
    if (prog) {
        if (!prog->ops || prog->op_count == 0u || prog->op_count > KONT_PLAN_MAX_OPS) return 0;
        if (prog->unrolled_layers && prog->n_layers < total_layers) return 0;
#ifndef MUTANT_VM_SKIP_AUDIT_CUSTODY
        if (require_0ulp && !prog->require_0ulp) return 0;
#endif
    } else if (!fallback_graph_ops || fallback_op_count == 0u) {
        return 0;
    }

    const uint32_t cs = loop->core_start, ce = loop->core_end, n_core = ce - cs;
    const uint32_t T = loop->active_passes;
    const uint8_t st = loop->stage_mode;
    uint64_t dispatches = 0ULL, fused_cnt = 0ULL;
    uint32_t ran_layers = 0u;
    int32_t rc = KONT_PLAN_VM_CONT;

    /* Stage 1: Prelude [max(ls, 0) .. min(le, core_start)) + Anchor Save. */
    if (st != 2u && layer_start < cs) {
        const uint32_t pe = (layer_end < cs) ? layer_end : cs;
        for (uint32_t l = layer_start; l < pe; ++l) {
            const kont_plan_loop_step_t step = {
                l, l, -1, 0u, -1, (l > layer_start) ? 1 : 0, (l + 1u < pe) ? 1 : 0, l + 1u, 0
            };
            rc = plan_vm_run_loop_layer(prog, fallback_graph_ops, fallback_op_count, &step,
                                        require_0ulp, exec_op, ctx, &dispatches, &fused_cnt, &ran_layers);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
        if (pe == cs && (T > 1u || st == 1u || st == 3u)) {
            rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_ANCHOR_SAVE, (uint16_t)cs, 0u, 0u,
                                        exec_op, ctx, &dispatches);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
    }

    /* Stage 2A: Core Pass 0 [max(ls, core_start) .. min(le, core_end)) + m_prev Save. */
    if (st != 2u && layer_start < ce && layer_end > cs) {
        const uint32_t c0s = (layer_start > cs) ? layer_start : cs;
        const uint32_t c0e = (layer_end < ce) ? layer_end : ce;
        for (uint32_t l = c0s; l < c0e; ++l) {
            const int32_t is_fin = (st != 3u && T == 1u && ce == total_layers && l + 1u == ce) ? 1 : 0;
            const kont_plan_loop_step_t step = {
                l, l, -1, 0u, -1, (l > c0s) ? 1 : 0, (l + 1u < c0e) ? 1 : 0, l + 1u, is_fin
            };
            rc = plan_vm_run_loop_layer(prog, fallback_graph_ops, fallback_op_count, &step,
                                        require_0ulp, exec_op, ctx, &dispatches, &fused_cnt, &ran_layers);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
        if (c0e == ce && (T > 1u || st == 1u || st == 3u)) {
            rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_ANCHOR_SAVE, (uint16_t)ce, 1u, 0u,
                                        exec_op, ctx, &dispatches);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
        if (st == 3u) goto done;
    }

    /* Stage 2B: Recurrent Hot Core Passes p = 1..T-1 + LoopCD-Hidden. */
    if (T > 1u && (st == 2u || (layer_start < ce && layer_end >= ce))) {
        if (loop->loop_cd_enabled && loop->loop_cd_ref_first) {
            rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_ANCHOR_SAVE, (uint16_t)cs, 2u, 0u,
                                        exec_op, ctx, &dispatches);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
        for (uint32_t p = 1u; p < T; ++p) {
            const uint32_t p_idx = p - 1u;
            if (loop->loop_cd_enabled && !loop->loop_cd_ref_first && p == T - 1u) {
                rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_ANCHOR_SAVE, (uint16_t)cs, 2u, 0u,
                                            exec_op, ctx, &dispatches);
                if (rc == KONT_PLAN_VM_ERR) return 0;
                if (rc == KONT_PLAN_VM_STOP) goto done;
            }
            rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_WORKSPACE_ENTER, (uint16_t)cs, p_idx, 0u,
                                        exec_op, ctx, &dispatches);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
            for (uint32_t j = 0u; j < n_core; ++j) {
                rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_CROSS_PASS_MIX, (uint16_t)(cs + j), j, p_idx,
                                            exec_op, ctx, &dispatches);
                if (rc == KONT_PLAN_VM_ERR) return 0;
                if (rc == KONT_PLAN_VM_STOP) goto done;
                /* ADR-0071 Step 1 identity-prefix layout: [Prelude|Core0|Coda|Core1..Core(T-1)] */
                const uint32_t cslot = total_layers + (p - 1u) * n_core + j;
                const int32_t is_fin = (ce == total_layers && p + 1u == T && j + 1u == n_core) ? 1 : 0;
                const kont_plan_loop_step_t step = {
                    cs + j, cslot, 0, j, (int32_t)p_idx, 0, 0, 0u, is_fin
                };
                rc = plan_vm_run_loop_layer(prog, fallback_graph_ops, fallback_op_count, &step,
                                            require_0ulp, exec_op, ctx, &dispatches, &fused_cnt, &ran_layers);
                if (rc == KONT_PLAN_VM_ERR) return 0;
                if (rc == KONT_PLAN_VM_STOP) goto done;
            }
            rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_ANCHOR_SAVE, (uint16_t)ce, 1u, 0u,
                                        exec_op, ctx, &dispatches);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
        if (loop->loop_cd_enabled) {
            rc = plan_vm_emit_loop_meta((uint16_t)KONT_PLAN_OP_LOOP_CD_HIDDEN, (uint16_t)ce, 0u, 0u,
                                        exec_op, ctx, &dispatches);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
    }

    /* Stage 3: Rolling Coda [max(ls, core_end) .. min(le, total_layers)). */
    if (layer_end > ce) {
        const uint32_t coda_s = (layer_start > ce) ? layer_start : ce;
        const uint32_t coda_e = (layer_end < total_layers) ? layer_end : total_layers;
        for (uint32_t l = coda_s; l < coda_e; ++l) {
            const uint32_t k = l - ce;
            /* ADR-0071 Step 1 identity-prefix layout: Coda stays strictly invariant at slot = l */
            const uint32_t cslot = l;
            const int32_t lmode = (T > 1u && k < loop->coda_lora_layers) ? 1 : -1;
            const kont_plan_loop_step_t step = {
                l, cslot, lmode, k, -1, (l > coda_s) ? 1 : 0, (l + 1u < coda_e) ? 1 : 0, l + 1u,
                (l + 1u == total_layers) ? 1 : 0
            };
            rc = plan_vm_run_loop_layer(prog, fallback_graph_ops, fallback_op_count, &step,
                                        require_0ulp, exec_op, ctx, &dispatches, &fused_cnt, &ran_layers);
            if (rc == KONT_PLAN_VM_ERR) return 0;
            if (rc == KONT_PLAN_VM_STOP) goto done;
        }
    }

done:
    if (stats_out) {
        stats_out->ops_dispatched       = dispatches;
        stats_out->fused_ops_dispatched = fused_cnt;
        stats_out->layers_executed      = ran_layers;
    }
    return 1;
}

typedef struct {
    uint32_t count;
    uint32_t last_layer;
    uint16_t last_opcode;
    int32_t  stop_on_last_gqa;
} plan_vm_selftest_ctx_t;

static int32_t plan_vm_selftest_cb(void *vctx, uint32_t layer_idx,
                                   const kont_plan_op_t *op, int32_t gop, int32_t is_last_layer) {
    plan_vm_selftest_ctx_t *st = (plan_vm_selftest_ctx_t *)vctx;
    st->count++;
    st->last_layer  = layer_idx;
    st->last_opcode = op ? op->opcode : (uint16_t)gop;
    if (st->stop_on_last_gqa && is_last_layer && op && op->opcode == (uint16_t)KONT_PLAN_OP_GQA_ATTN) {
        return KONT_PLAN_VM_LAYER_DONE;
    }
    return KONT_PLAN_VM_CONT;
}

int32_t kont_plan_vm_exec_spec_range(const kont_plan_program_t *prog,
                                     const kont_graph_op_kind_t *fallback_spec_ops,
                                     uint32_t fallback_op_count,
                                     uint32_t layer_start,
                                     uint32_t layer_end,
                                     uint32_t total_layers,
                                     uint8_t require_0ulp,
                                     kont_plan_vm_op_fn exec_op,
                                     void *ctx,
                                     uint64_t *eng_dispatch_acc,
                                     uint64_t *bc_dispatch_acc) {
    int32_t fb_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
    uint32_t n_fb = 0u;
    if (fallback_spec_ops) {
        n_fb = (fallback_op_count < KONT_MODEL_SPEC_MAX_LAYER_OPS)
             ? fallback_op_count : (uint32_t)KONT_MODEL_SPEC_MAX_LAYER_OPS;
        for (uint32_t i = 0u; i < n_fb; ++i) fb_ops[i] = (int32_t)fallback_spec_ops[i];
    }
    kont_plan_vm_stats_t st;
    int32_t ok = kont_plan_vm_exec_range(prog, fallback_spec_ops ? fb_ops : NULL, n_fb,
                                         layer_start, layer_end, total_layers, require_0ulp,
                                         exec_op, ctx, &st);
    if (ok) {
        if (eng_dispatch_acc) *eng_dispatch_acc += st.ops_dispatched;
        if (bc_dispatch_acc)  *bc_dispatch_acc  += st.ops_dispatched;
    }
    return ok;
}

int32_t kont_plan_vm_exec_spec_looped_range(const kont_plan_program_t *prog,
                                            const kont_graph_op_kind_t *fallback_spec_ops,
                                            uint32_t fallback_op_count,
                                            const kont_plan_loop_desc_t *loop,
                                            uint32_t layer_start,
                                            uint32_t layer_end,
                                            uint32_t total_layers,
                                            uint8_t require_0ulp,
                                            kont_plan_vm_loop_op_fn exec_op,
                                            void *ctx,
                                            uint64_t *eng_dispatch_acc,
                                            uint64_t *bc_dispatch_acc) {
    int32_t fb_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
    uint32_t n_fb = 0u;
    if (fallback_spec_ops) {
        n_fb = (fallback_op_count < KONT_MODEL_SPEC_MAX_LAYER_OPS)
             ? fallback_op_count : (uint32_t)KONT_MODEL_SPEC_MAX_LAYER_OPS;
        for (uint32_t i = 0u; i < n_fb; ++i) fb_ops[i] = (int32_t)fallback_spec_ops[i];
    }
    kont_plan_vm_stats_t st;
    int32_t ok = kont_plan_vm_exec_looped_range(prog, fallback_spec_ops ? fb_ops : NULL, n_fb,
                                                loop, layer_start, layer_end, total_layers,
                                                require_0ulp, exec_op, ctx, &st);
    if (ok) {
        if (eng_dispatch_acc) *eng_dispatch_acc += st.ops_dispatched;
        if (bc_dispatch_acc)  *bc_dispatch_acc  += st.ops_dispatched;
    }
    return ok;
}

typedef struct {
    uint32_t meta_anchor;
    uint32_t meta_ws;
    uint32_t meta_mix;
    uint32_t meta_cd;
    uint32_t min_phys;
    uint32_t max_phys;
    uint32_t seen_prelude_or_core0;
} plan_vm_loop_selftest_ctx_t;

static int32_t plan_vm_loop_selftest_cb(void *vctx, const kont_plan_loop_step_t *step,
                                        const kont_plan_op_t *op, int32_t gop) {
    (void)gop;
    plan_vm_loop_selftest_ctx_t *lc = (plan_vm_loop_selftest_ctx_t *)vctx;
    if (!step && op) {
        if (op->opcode == (uint16_t)KONT_PLAN_OP_LOOP_ANCHOR_SAVE)     lc->meta_anchor++;
        if (op->opcode == (uint16_t)KONT_PLAN_OP_LOOP_WORKSPACE_ENTER) lc->meta_ws++;
        if (op->opcode == (uint16_t)KONT_PLAN_OP_LOOP_CROSS_PASS_MIX)  lc->meta_mix++;
        if (op->opcode == (uint16_t)KONT_PLAN_OP_LOOP_CD_HIDDEN)       lc->meta_cd++;
        return KONT_PLAN_VM_CONT;
    }
    if (step) {
        if (step->phys_layer < lc->min_phys) lc->min_phys = step->phys_layer;
        if (step->phys_layer > lc->max_phys) lc->max_phys = step->phys_layer;
        if (step->cache_slot < 40u) lc->seen_prelude_or_core0++;
    }
    return KONT_PLAN_VM_CONT;
}

int32_t kont_plan_bytecode_self_test(void) {
    /* 1. Unbounded 64-layer x 6-op = 384-op unrolled plan (> 32 bits!). */
    const uint32_t n_layers = 64u, ops_per = 6u, total = n_layers * ops_per;
    kont_plan_op_t *ops = (kont_plan_op_t *)calloc(total, sizeof(kont_plan_op_t));
    if (!ops) return 0;
    for (uint32_t l = 0u; l < n_layers; ++l) {
        uint32_t base = l * ops_per;
        ops[base + 0u] = (kont_plan_op_t){ KONT_PLAN_OP_RMSNORM_ATT, KONT_SCRATCH_X, KONT_SCRATCH_NONE, KONT_SCRATCH_XB, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, (uint16_t)l, 0u, 0u };
        ops[base + 1u] = (kont_plan_op_t){ (uint16_t)((l % 4u == 3u) ? KONT_PLAN_OP_GQA_ATTN : KONT_PLAN_OP_SSM_DELTANET), KONT_SCRATCH_XB, KONT_SCRATCH_KV_CACHE, KONT_SCRATCH_SSM_O, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, (uint16_t)l, 0u, 0u };
        ops[base + 2u] = (kont_plan_op_t){ KONT_PLAN_OP_O_PROJ, KONT_SCRATCH_SSM_O, KONT_SCRATCH_NONE, KONT_SCRATCH_XB2, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, (uint16_t)l, 0u, 0u };
        ops[base + 3u] = (kont_plan_op_t){ KONT_PLAN_OP_RESIDUAL_RMS_FFN, KONT_SCRATCH_X, KONT_SCRATCH_XB2, KONT_SCRATCH_XB, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, (uint16_t)l, 0u, 0u };
        ops[base + 4u] = (kont_plan_op_t){ KONT_PLAN_OP_DENSE_SWIGLU_FFN, KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_XB2, KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK, (uint16_t)l, 0u, 0u };
        ops[base + 5u] = (kont_plan_op_t){ KONT_PLAN_OP_RESIDUAL_RMS_NEXT, KONT_SCRATCH_X, KONT_SCRATCH_XB2, KONT_SCRATCH_XB, (uint8_t)(KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK | KONT_PLAN_OP_FLAG_FUSED_NEXT_RMS), (uint16_t)l, 0u, 0u };
    }
    kont_plan_program_t prog;
    memset(&prog, 0, sizeof(prog));
    prog.magic = KONT_PLAN_MAGIC; prog.version = KONT_PLAN_VERSION;
    prog.op_count = total; prog.n_layers = n_layers; prog.regime = 2u;
    prog.require_0ulp = 1u; prog.scheme_owned = 1u; prog.unrolled_layers = 1u;
    prog.ops = ops;
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    int ok = (kont_plan_program_validate(&prog, 1u) == 1);

    /* Layer slicing returns exact 6 ops for layer 63. */
    const kont_plan_op_t *sl = NULL;
    if (ok && (kont_plan_program_layer_ops(&prog, 63u, &sl) != 6u || !sl || sl[1].opcode != KONT_PLAN_OP_GQA_ATTN)) ok = 0;

    /* Negative control 1: single non-0ULP op in Audit0ULP plan MUST fail closed! */
    ops[total - 1u].flags &= (uint8_t)~KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    if (ok && kont_plan_program_validate(&prog, 1u) != 0) ok = 0;
    ops[total - 1u].flags |= KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;

    /* Negative control 2: scratch-slot aliasing (`dst == src_a` without ALLOW_INPLACE) MUST fail closed! */
    ops[0].dst_slot = KONT_SCRATCH_X;
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    if (ok && kont_plan_program_validate(&prog, 1u) != 0) ok = 0;
    ops[0].dst_slot = KONT_SCRATCH_XB;

    /* Negative control 3: forged digest MUST fail closed! */
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog) ^ 1ULL;
    if (ok && kont_plan_program_validate(&prog, 1u) != 0) ok = 0;

    /* 2. Unified Plan Bytecode VM (`kont_plan_vm_exec`) full run + early-stop + fail-closed custody. */
    prog.plan_digest_fnv64 = kont_plan_program_digest_fnv64(&prog);
    plan_vm_selftest_ctx_t vctx = { 0u, 0u, 0u, 0 };
    kont_plan_vm_stats_t vstats;
    if (ok && (!kont_plan_vm_exec(&prog, NULL, 0u, n_layers, 1u, plan_vm_selftest_cb, &vctx, &vstats) ||
               vctx.count != total || vstats.ops_dispatched != (uint64_t)total ||
               vstats.fused_ops_dispatched != (uint64_t)n_layers || vstats.layers_executed != n_layers)) {
        ok = 0;
    }
    /* Early LAYER_DONE on final layer stops remaining ops cleanly. */
    vctx.count = 0u; vctx.stop_on_last_gqa = 1;
    if (ok && (!kont_plan_vm_exec(&prog, NULL, 0u, n_layers, 1u, plan_vm_selftest_cb, &vctx, &vstats) ||
               vctx.count != (total - 4u))) {
        ok = 0;
    }
    /* Non-0ULP op MUST fail closed inside `kont_plan_vm_exec` under `require_0ulp=1`! */
    ops[total - 1u].flags &= (uint8_t)~KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;
    vctx.count = 0u; vctx.stop_on_last_gqa = 0;
    if (ok && kont_plan_vm_exec(&prog, NULL, 0u, n_layers, 1u, plan_vm_selftest_cb, &vctx, &vstats) != 0) {
        ok = 0;
    }
    ops[total - 1u].flags |= KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;

    /* 3. Stage XV-3 Unified Looped T=3 Plan VM: unsliced (96L) == 3-stage sliced (40,52)
     *    and Prelude+Core0 skip (stage_mode=2) runs exact 56L (-41.7%, zero slots < 40). */
    if (ok) {
        const kont_plan_loop_desc_t ldesc = { 24u, 40u, 3u, 3u, 12u, 1u, 1u, 0u, 0u };
        kont_plan_loop_desc_t lskip = ldesc;
        lskip.stage_mode = 2u;
        plan_vm_loop_selftest_ctx_t cf = { 0u, 0u, 0u, 0u, 999u, 0u, 0u };
        plan_vm_loop_selftest_ctx_t cs = { 0u, 0u, 0u, 0u, 999u, 0u, 0u };
        plan_vm_loop_selftest_ctx_t ck = { 0u, 0u, 0u, 0u, 999u, 0u, 0u };
        kont_plan_vm_stats_t sf, s0, s1, s2, sk;
        if (!kont_plan_vm_exec_looped_range(&prog, NULL, 0u, &ldesc, 0u, 64u, 64u, 1u,
                                            plan_vm_loop_selftest_cb, &cf, &sf) ||
            sf.layers_executed != 96u || cf.meta_anchor != 5u || cf.meta_ws != 2u ||
            cf.meta_mix != 32u || cf.meta_cd != 1u) {
            ok = 0;
        }
        if (ok && (!kont_plan_vm_exec_looped_range(&prog, NULL, 0u, &ldesc, 0u, 40u, 64u, 1u, plan_vm_loop_selftest_cb, &cs, &s0) ||
                   !kont_plan_vm_exec_looped_range(&prog, NULL, 0u, &ldesc, 40u, 52u, 64u, 1u, plan_vm_loop_selftest_cb, &cs, &s1) ||
                   !kont_plan_vm_exec_looped_range(&prog, NULL, 0u, &ldesc, 52u, 64u, 64u, 1u, plan_vm_loop_selftest_cb, &cs, &s2) ||
                   (s0.layers_executed + s1.layers_executed + s2.layers_executed) != 96u ||
                   cs.meta_anchor != cf.meta_anchor || cs.meta_ws != cf.meta_ws ||
                   cs.meta_mix != cf.meta_mix || cs.meta_cd != cf.meta_cd)) {
            ok = 0;
        }
        if (ok && (!kont_plan_vm_exec_looped_range(&prog, NULL, 0u, &lskip, 0u, 64u, 64u, 1u, plan_vm_loop_selftest_cb, &ck, &sk) ||
                   sk.layers_executed != 56u || ck.seen_prelude_or_core0 != 0u)) {
            ok = 0;
        }
    }

    free(ops);
    return ok ? 1 : 0;
}
