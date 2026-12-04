/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Native Zero-Python Looped Recurrent Latent Depth Engine (`Looped-Qwen3.8-27B`)
 * (`csrc/core/looped_depth.h`).
 *
 * Implements the frozen-trunk `gated_workspace` recurrent-depth overlay:
 *   - Prelude: layers `0 .. core_start - 1` (frozen, executed once)
 *   - Core:    layers `core_start .. core_end - 1` (executed `T` times):
 *              pass 0 frozen; passes `1 .. T - 1` with `WorkspaceEntry`,
 *              per-layer `CrossPassMixer`, and pass-gated rank-16 LoRA
 *   - Exit:    optional `LoopCD-Hidden` contrastive residual (`omega`, RMS-matched)
 *   - Coda:    layers `core_end .. n_layers - 1` (first `coda_lora_layers` with
 *              LoRA active iff `T > 1`)
 *
 * Every pass owns disjoint 64B-aligned logical KV / Gated DeltaNet slots inside
 * `kont_arena_t` (`total_slots = n_layers + (max_passes - 1) * n_core`), so
 * O(1) persistent prefix-segment COW, DRAM/Tier-3 Disk tiering, and speculative
 * SSM ring rollback work across all `T` passes with zero base-weight duplication.
 */

#ifndef KONT_LOOPED_DEPTH_H
#define KONT_LOOPED_DEPTH_H

#include "kont_internal.h"

#if defined(__cplusplus)
#define KONT_LOOP_ATOMIC_U64 uint64_t
#else
#include <stdatomic.h>
#define KONT_LOOP_ATOMIC_U64 _Atomic uint64_t
#endif
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_LOOP_MAX_PASSES 8u

typedef struct {
    uint32_t  in_dim;
    uint32_t  out_dim;
    uint32_t  rank;
    uint32_t  pass_rows;  /* >= max_passes - 1 for pass-gated core LoRA, 0 for coda LoRA */
    float     alpha;
    int32_t   present;
    uint16_t *lora_a_bf16; /* Page-aligned native BF16 [rank, in_dim] */
    uint16_t *lora_b_bf16; /* Page-aligned native BF16 [out_dim, rank] */
    float    *pass_delta;  /* [pass_rows, rank] or NULL */
    float    *rem_delta;   /* [pass_rows, rank] or NULL */
    float    *gate_scale[KONT_LOOP_MAX_PASSES]; /* Compact [rank] folded diagonal scale * g[p, r] */
} kont_lora_pair_t;

typedef struct {
    /* Gated DeltaNet linear-attention targets */
    kont_lora_pair_t ssm_qkv;
    kont_lora_pair_t ssm_a;
    kont_lora_pair_t ssm_b;
    kont_lora_pair_t ssm_o;
    /* Full GQA attention targets */
    kont_lora_pair_t q;
    kont_lora_pair_t k;
    kont_lora_pair_t v;
    kont_lora_pair_t o;
    /* Dense SwiGLU MLP targets */
    kont_lora_pair_t mlp_up;
    kont_lora_pair_t mlp_down;
} kont_loop_layer_lora_t;

typedef struct {
    uint32_t hidden_dim;
    uint32_t entry_rank;
    uint32_t pass_rows;
    float   *norm_s;       /* [H] */
    float   *norm_a;       /* [H] */
    float   *entry_a;      /* [R_e, 2*H] */
    float   *entry_b;      /* [H, R_e] */
    float   *g_state_base; /* [H] */
    float   *g_state_pass; /* [pass_rows, H] */
    float   *g_state_rem;  /* [pass_rows, H] */
    float   *g_mix_base;   /* [H] */
    float   *g_mix_pass;   /* [pass_rows, H] */
    float   *g_mix_rem;    /* [pass_rows, H] */
    float   *gs_eff[KONT_LOOP_MAX_PASSES]; /* Pre-folded tanh(base+pass+rem) [H] */
    float   *gm_eff[KONT_LOOP_MAX_PASSES]; /* Pre-folded base+pass+rem [H] */
} kont_workspace_entry_t;

typedef struct {
    uint32_t hidden_dim;
    uint32_t mixer_rank;
    uint32_t pass_rows;
    float   *norm;        /* [H] */
    float   *mix_a;       /* [R_m, H] */
    float   *mix_b;       /* [H, R_m] */
    float   *delta_kappa; /* [H] */
    float   *dkappa_pass; /* [pass_rows, H] */
    float   *dkappa_rem;  /* [pass_rows, H] */
    float   *gamma;       /* [H] */
    float   *gamma_pass;  /* [pass_rows, H] */
    float   *gamma_rem;   /* [pass_rows, H] */
    float   *one_plus_dk[KONT_LOOP_MAX_PASSES]; /* Pre-folded 1 + dk + dk_p + dk_r [H] */
    float   *g_eff[KONT_LOOP_MAX_PASSES];       /* Pre-folded g + g_p + g_r [H] */
} kont_cross_pass_mixer_t;

struct kont_looped_adapter {
    uint32_t                 core_start;
    uint32_t                 core_end;
    uint32_t                 n_core;
    uint32_t                 max_passes;
    uint32_t                 alloc_passes;       /* Compact allocated passes [active_passes..max_passes] (ADR-0071) */
    uint32_t                 active_passes;
    uint32_t                 folded_for_passes;
    uint32_t                 entry_rank;
    uint32_t                 mixer_rank;
    uint32_t                 lora_rank;
    float                    lora_alpha;
    uint32_t                 coda_lora_layers;
    float                    loop_cd_omega;
    uint32_t                 loop_cd_ref_first;
    uint32_t                 loop_cd_rms_match;
    KONT_LOOP_ATOMIC_U64     fold_epoch;
    kont_workspace_entry_t   ws;
    kont_cross_pass_mixer_t *mixers;    /* [n_core] */
    kont_loop_layer_lora_t  *core_lora; /* [n_core] */
    kont_loop_layer_lora_t  *coda_lora; /* [coda_lora_layers] */
};

void      kont_looped_adapter_destroy(struct kont_looped_adapter *ad);
int32_t   kont_looped_adapter_refold(struct kont_looped_adapter *ad);
float    *kont_looped_alloc_shared_f32(size_t n);
uint16_t *kont_looped_alloc_shared_u16(size_t n);

/* Exact CPU 0-ULP forward operators matching Scheme Reference Oracles bit-for-bit. */
void kont_looped_workspace_entry_f32(const kont_workspace_entry_t *ws, uint32_t p_idx,
                                     const float *anchor, const float *s_prev, float *out,
                                     uint32_t B, uint32_t H, float *tmp_2h, float *tmp_r);
void kont_looped_cross_pass_mixer_f32(const kont_cross_pass_mixer_t *mx, uint32_t p_idx,
                                      float *x_inout, const float *m_prev,
                                      uint32_t B, uint32_t H, float *tmp_h, float *tmp_r);
void kont_looped_cd_hidden_f32(const float *s_final, const float *s_ref, float *out,
                               uint32_t B, uint32_t H, float omega, uint32_t rms_match);
void kont_looped_lora_add_f32(const kont_lora_pair_t *lp, int32_t p_idx,
                              const float *x, float *y_inout, uint32_t B, float *tmp_r);

#ifdef __cplusplus
}
#endif

#endif /* KONT_LOOPED_DEPTH_H */
