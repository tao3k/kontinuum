/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-Backbone IDWR (Inline Decision-Wave Router) C11 ABI & Formal Contract
 * Predicates (`csrc/include/kont_idwr.h`).
 *
 * Implements SysML v2 `KontinuumInlineDecisionWaveRouter` (`REQ-IDWR-1..5`)
 * and `docs/designs/idwr-openjev-inline-router.org`:
 *   - REQ-IDWR-1: `OP_SET_INTERACT_DECIDE` over `2 <= K <= 20` transient
 *     option branches (`0 B` persistent KV, permutation equivariance,
 *     exact `96 B <= 128 B` off-heap `kont_idwr_result_t` writeback).
 *   - REQ-IDWR-2: Mandatory `opt_0` Null-Option Collapse escape sentinel &
 *     `confidence < tau_escape` escalation to open abductive base exploration.
 *   - REQ-IDWR-3: Dual-threshold hysteresis (`tau_up > tau_down`) + SRFI-226
 *     `prompt-tag` clause lock preventing mmap page-cache chattering.
 *   - REQ-IDWR-4: Exact `8 B` `Audit0ULP` gear-shift witness frame packing
 *     and deterministic witness-driven replay (never re-sampling live OS RSS).
 *   - REQ-IDWR-5: ADR-0013 single-backbone invariant (`shared_tokenizer == 1`,
 *     `extra_encoder_stacks == 0`) & Brier calibration delta gate (`<= 15` milli).
 *
 * Verified by CBMC 6.11.0 (`dev/proofs/cbmc/idwr-router-c11/harness.c`,
 * 0 failures + 8/8 adversarial negative mutants rejected with rc=10).
 */

#ifndef KONT_IDWR_H
#define KONT_IDWR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_IDWR_MIN_OPTIONS            2u
#define KONT_IDWR_MAX_OPTIONS            20u
#define KONT_IDWR_MAX_WRITEBACK_BYTES    128u
#define KONT_IDWR_WITNESS_BYTES          8u
#define KONT_IDWR_MAX_BRIER_DELTA_MILLI  15u

/* Logical execution profile slots recorded in 8-byte witness frames. */
#define KONT_IDWR_PROFILE_STAGE0_SYMBOLIC 0u
#define KONT_IDWR_PROFILE_SPEC_3B         1u
#define KONT_IDWR_PROFILE_OPENJEV_4B      2u
#define KONT_IDWR_PROFILE_BASE_35B        3u

/* Result & witness flags */
#define KONT_IDWR_FLAG_AUDIT_0ULP        (1u << 0)
#define KONT_IDWR_FLAG_ESCAPED_ABDUCTIVE (1u << 1)
#define KONT_IDWR_FLAG_CLAUSE_LOCKED     (1u << 2)
#define KONT_IDWR_FLAG_REPLAY_WITNESS    (1u << 3)
#define KONT_IDWR_FLAG_HALT_THINK        (1u << 4)

/* Trigger tags for 8-byte witness frames */
#define KONT_IDWR_TRIG_NONE              0u
#define KONT_IDWR_TRIG_OPT0_ESCAPE       1u
#define KONT_IDWR_TRIG_LOW_CONFIDENCE    2u
#define KONT_IDWR_TRIG_UTILITY_SHIFT     3u
#define KONT_IDWR_TRIG_DFA_TRAP          4u
#define KONT_IDWR_TRIG_HYSTERESIS_HOLD   5u

/* Exact 96-byte (<= 128 B) off-heap result written by `OP_SET_INTERACT_DECIDE`. */
typedef struct kont_idwr_result {
    float    probs[KONT_IDWR_MAX_OPTIONS]; /* 80 B: permutation-equivariant distribution */
    float    confidence;                   /*  4 B: normalized concentration in [0, 1]   */
    uint32_t chosen_slot;                  /*  4 B: argmax slot in [0, num_options - 1]  */
    uint32_t num_options;                  /*  4 B: K in [2, 20]                         */
    uint32_t flags;                        /*  4 B: KONT_IDWR_FLAG_*                     */
} kont_idwr_result_t;

/* Exact 8-byte gear-shift witness frame emitted under `Audit0ULP` (`REQ-IDWR-4`). */
typedef struct kont_idwr_witness_frame {
    uint32_t range_offset;
    uint8_t  profile_slot;
    uint8_t  confidence_u8;
    uint8_t  trigger_tag;
    uint8_t  flags;
} kont_idwr_witness_frame_t;

#if !defined(__cplusplus)
_Static_assert(sizeof(kont_idwr_result_t) == 96u,
               "kont_idwr_result_t must be 96 bytes (<= 128 B REQ-IDWR-1)");
_Static_assert(sizeof(kont_idwr_result_t) <= KONT_IDWR_MAX_WRITEBACK_BYTES,
               "kont_idwr_result_t must fit inside 128 B off-heap writeback");
_Static_assert(sizeof(kont_idwr_witness_frame_t) == KONT_IDWR_WITNESS_BYTES,
               "kont_idwr_witness_frame_t must be exactly 8 bytes (REQ-IDWR-4)");
#endif

/* --- Pure C11 Formal Contract Predicates (CBMC-verified, REQ-IDWR-1..5) --- */

/* REQ-IDWR-1: Admit OP_SET_INTERACT_DECIDE invocation parameters. */
static inline int32_t kont_idwr_primitive_admitted(uint32_t num_options,
                                                   uint32_t persistent_kv_bytes,
                                                   uint32_t writeback_bytes) {
#ifdef MUTANT_IDWR_FULL_VOCAB_LOGITS_COPY
    (void)writeback_bytes;
    return (num_options >= KONT_IDWR_MIN_OPTIONS &&
            num_options <= KONT_IDWR_MAX_OPTIONS &&
            persistent_kv_bytes == 0u) ? 1 : 0;
#elif defined(MUTANT_IDWR_PERSIST_OPTION_KV)
    (void)persistent_kv_bytes;
    return (num_options >= KONT_IDWR_MIN_OPTIONS &&
            num_options <= KONT_IDWR_MAX_OPTIONS &&
            writeback_bytes > 0u &&
            writeback_bytes <= KONT_IDWR_MAX_WRITEBACK_BYTES) ? 1 : 0;
#else
    return (num_options >= KONT_IDWR_MIN_OPTIONS &&
            num_options <= KONT_IDWR_MAX_OPTIONS &&
            persistent_kv_bytes == 0u &&
            writeback_bytes > 0u &&
            writeback_bytes <= KONT_IDWR_MAX_WRITEBACK_BYTES) ? 1 : 0;
#endif
}

/* REQ-IDWR-2: Null-Option Collapse escape decision.
 * Returns 1 iff router MUST escape to full base-model open abductive mode. */
static inline int32_t kont_idwr_must_escape(uint32_t has_opt0_sentinel,
                                            uint32_t chosen_slot,
                                            uint32_t confidence_milli,
                                            uint32_t tau_escape_milli) {
#ifdef MUTANT_IDWR_DROP_OPT0_SENTINEL
    (void)has_opt0_sentinel;
    (void)chosen_slot;
    return (confidence_milli < tau_escape_milli) ? 1 : 0;
#else
    if (!has_opt0_sentinel) {
        return 1; /* Fail closed: missing opt_0 sentinel forbids closed commit */
    }
    return (chosen_slot == 0u || confidence_milli < tau_escape_milli) ? 1 : 0;
#endif
}

/* REQ-IDWR-3: Dual-threshold hysteresis & SRFI-226 clause lock admission.
 * Returns 1 iff a gear transition from `cur_profile` to `want_profile` is legal. */
static inline int32_t kont_idwr_hysteresis_admitted(uint32_t tau_up_milli,
                                                    uint32_t tau_down_milli,
                                                    uint32_t confidence_milli,
                                                    uint32_t clause_open,
                                                    uint32_t cur_profile,
                                                    uint32_t want_profile) {
#ifdef MUTANT_IDWR_INVERTED_HYSTERESIS
    (void)tau_up_milli; (void)tau_down_milli;
    if (want_profile < cur_profile && clause_open) return 0;
    return (confidence_milli > 0u) ? 1 : 0;
#elif defined(MUTANT_IDWR_BREAK_CLAUSE_LOCK)
    (void)clause_open;
    if (tau_up_milli <= tau_down_milli) return 0;
    if (want_profile > cur_profile) return (confidence_milli >= tau_up_milli) ? 1 : 0;
    if (want_profile < cur_profile) return (confidence_milli <= tau_down_milli) ? 1 : 0;
    return 1;
#else
    if (tau_up_milli <= tau_down_milli) {
        return 0; /* Strict hysteresis invariant: tau_up > tau_down */
    }
    if (want_profile == cur_profile) {
        return 1;
    }
    if (want_profile > cur_profile) {
        /* Upshifting requires crossing tau_up (or explicit escape handled separately) */
        return (confidence_milli >= tau_up_milli) ? 1 : 0;
    }
    /* Downshifting is forbidden while SRFI-226 clause prompt-tag is open */
    if (clause_open != 0u) {
        return 0;
    }
    return (confidence_milli <= tau_down_milli) ? 1 : 0;
#endif
}

/* REQ-IDWR-4: Canonical little-endian 8-byte witness frame pack/unpack bijection. */
static inline uint64_t kont_idwr_witness_pack_u64(kont_idwr_witness_frame_t f) {
    return ((uint64_t)f.range_offset) |
           ((uint64_t)f.profile_slot  << 32) |
           ((uint64_t)f.confidence_u8 << 40) |
           ((uint64_t)f.trigger_tag   << 48) |
           ((uint64_t)f.flags         << 56);
}

static inline kont_idwr_witness_frame_t kont_idwr_witness_unpack_u64(uint64_t word) {
    kont_idwr_witness_frame_t f;
    f.range_offset  = (uint32_t)(word & 0xFFFFFFFFULL);
    f.profile_slot  = (uint8_t)((word >> 32) & 0xFFu);
    f.confidence_u8 = (uint8_t)((word >> 40) & 0xFFu);
    f.trigger_tag   = (uint8_t)((word >> 48) & 0xFFu);
    f.flags         = (uint8_t)((word >> 56) & 0xFFu);
    return f;
}

/* REQ-IDWR-4: Deterministic `Audit0ULP` replay profile selection.
 * Under `audit_0ulp && replay_mode`, MUST return `recorded_witness_slot`
 * regardless of live OS page-fault-driven `live_profile_slot`. */
static inline uint32_t kont_idwr_select_effective_profile(uint32_t audit_0ulp,
                                                          uint32_t replay_mode,
                                                          uint32_t live_profile_slot,
                                                          uint32_t recorded_witness_slot) {
#ifdef MUTANT_IDWR_NONDET_REPLAY
    (void)audit_0ulp; (void)replay_mode; (void)recorded_witness_slot;
    return live_profile_slot;
#else
    if (audit_0ulp != 0u && replay_mode != 0u) {
        return recorded_witness_slot;
    }
    return live_profile_slot;
#endif
}

/* REQ-IDWR-5: Single-backbone zero-re-tokenization + Brier calibration admission. */
static inline int32_t kont_idwr_profile_admitted(uint32_t shared_tokenizer_with_base,
                                                 uint32_t extra_encoder_stacks,
                                                 uint32_t brier_delta_milli,
                                                 uint32_t max_brier_delta_milli) {
#ifdef MUTANT_IDWR_SECOND_TOKENIZER_STACK
    (void)shared_tokenizer_with_base; (void)extra_encoder_stacks;
    return (brier_delta_milli <= max_brier_delta_milli &&
            max_brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI) ? 1 : 0;
#elif defined(MUTANT_IDWR_COLLAPSED_BRIER_CALIBRATION)
    (void)brier_delta_milli; (void)max_brier_delta_milli;
    return (shared_tokenizer_with_base != 0u && extra_encoder_stacks == 0u) ? 1 : 0;
#else
    return (shared_tokenizer_with_base != 0u &&
            extra_encoder_stacks == 0u &&
            max_brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI &&
            brier_delta_milli <= max_brier_delta_milli) ? 1 : 0;
#endif
}

/* REQ-IDWR-6: Zero-recompute split-depth early exit (`kont_slice_plan_t`) +
 * bounded asynchronous E-core `F_RDADVISE` cold-expert prefetch (`<= 512 MB`). */
#define KONT_IDWR_DEFAULT_EARLY_EXIT_LAYER 12u
#define KONT_IDWR_DEFAULT_TOTAL_LAYERS     36u
#define KONT_IDWR_MAX_PREFETCH_MB          512u
#define KONT_IDWR_EE_STATUS_EXIT_DONE      1u
#define KONT_IDWR_EE_STATUS_CONTINUE_SLICE 2u
#define KONT_IDWR_EE_STATUS_ESCAPE_FULL    3u

typedef struct {
    uint32_t status;         /* EXIT_DONE / CONTINUE_SLICE / ESCAPE_FULL */
    uint32_t probe_layer;    /* e.g. 12 */
    uint32_t next_ls;        /* Resume start layer (== probe_layer, 0 recompute!) */
    uint32_t next_le;        /* Resume end layer (probe_layer if done, else total) */
    uint32_t layers_skipped; /* total_layers - probe_layer when EXIT_DONE, else 0 */
    uint32_t margin_milli;   /* round((top1 - top2) * 1000) */
} kont_idwr_early_exit_plan_t;

_Static_assert(sizeof(kont_idwr_early_exit_plan_t) == 24u,
               "kont_idwr_early_exit_plan_t must remain 24 bytes");

typedef struct {
    uint32_t issue_prefetch; /* 1 => submit E-core F_RDADVISE / MADV_WILLNEED */
    uint32_t target_profile; /* e.g. KONT_IDWR_PROFILE_BASE_35B */
    uint32_t prefetch_mb;    /* Bounded <= KONT_IDWR_MAX_PREFETCH_MB (512 MB) */
    uint32_t reason_tag;     /* 1=high_risk, 2=opt0_escape, 3=low_conf */
} kont_idwr_prefetch_plan_t;

_Static_assert(sizeof(kont_idwr_prefetch_plan_t) == 16u,
               "kont_idwr_prefetch_plan_t must remain 16 bytes");

/* REQ-IDWR-6: Split-depth early-exit admission gate (CBMC-verified). */
static inline int32_t kont_idwr_early_exit_admitted(uint32_t probe_layer,
                                                    uint32_t total_layers,
                                                    uint32_t chosen_slot,
                                                    uint32_t conf_milli,
                                                    uint32_t tau_ee_milli,
                                                    uint32_t margin_milli,
                                                    uint32_t tau_margin_milli,
                                                    uint32_t brier_delta_milli) {
#ifdef MUTANT_IDWR_EE_IGNORE_MARGIN
    (void)margin_milli; (void)tau_margin_milli;
    return (probe_layer > 0u && probe_layer < total_layers &&
            chosen_slot != 0u &&
            brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI &&
            conf_milli >= tau_ee_milli) ? 1 : 0;
#elif defined(MUTANT_IDWR_EE_IGNORE_OPT0)
    (void)chosen_slot;
    return (probe_layer > 0u && probe_layer < total_layers &&
            brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI &&
            conf_milli >= tau_ee_milli &&
            margin_milli >= tau_margin_milli) ? 1 : 0;
#else
    return (probe_layer > 0u && probe_layer < total_layers &&
            chosen_slot != 0u &&
            brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI &&
            conf_milli >= tau_ee_milli &&
            margin_milli >= tau_margin_milli) ? 1 : 0;
#endif
}

/* REQ-IDWR-6: Lossless continuation start layer (MUST equal probe_layer, never 0). */
static inline uint32_t kont_idwr_continuation_start_layer(uint32_t probe_layer,
                                                          uint32_t total_layers) {
#ifdef MUTANT_IDWR_EE_RECOMPUTE_FROM_ZERO
    (void)probe_layer; (void)total_layers;
    return 0u;
#else
    return (probe_layer < total_layers) ? probe_layer : total_layers;
#endif
}

/* REQ-IDWR-6: Bounded asynchronous E-core F_RDADVISE cold-expert prefetch gate. */
static inline int32_t kont_idwr_prefetch_admitted(uint32_t stage0_short_circuit,
                                                  uint32_t slab_already_warm,
                                                  uint32_t risk_score_milli,
                                                  uint32_t tau_risk_milli,
                                                  uint32_t chosen_slot,
                                                  uint32_t conf_milli,
                                                  uint32_t tau_escape_milli,
                                                  uint32_t requested_mb) {
#ifdef MUTANT_IDWR_PREFETCH_UNBOUNDED_FLOOR
    (void)stage0_short_circuit; (void)slab_already_warm;
    return (requested_mb > 0u &&
            (risk_score_milli >= tau_risk_milli || chosen_slot == 0u || conf_milli < tau_escape_milli)) ? 1 : 0;
#else
    if (stage0_short_circuit != 0u || slab_already_warm != 0u) return 0;
    if (requested_mb == 0u || requested_mb > KONT_IDWR_MAX_PREFETCH_MB) return 0;
    return (risk_score_milli >= tau_risk_milli ||
            chosen_slot == 0u ||
            conf_milli < tau_escape_milli) ? 1 : 0;
#endif
}

/* --- Runtime C11 API (`csrc/core/idwr_router.c`) --- */

/* Exact permutation-equivariant Option-Set Interactor + Shared Decision Head
 * (unpositioned bidirectional self-attention over K transient options, 0 B KV,
 * writes 96 B `kont_idwr_result_t`). */
int32_t kont_idwr_set_interact_decide_f32(const float *opt_h,
                                          const float *wq,
                                          const float *wk,
                                          const float *wv,
                                          const float *head_w,
                                          float head_b,
                                          uint32_t num_options,
                                          uint32_t dim,
                                          kont_idwr_result_t *out_res);

/* Evaluate Layer-Slice early-exit probe (`L=probe_layer/total_layers`) using
 * `kont_slice_plan_t` continuation bounds (zero prefix/layer recomputation). */
int32_t kont_idwr_eval_early_exit(const kont_idwr_result_t *probe_res,
                                  uint32_t probe_layer,
                                  uint32_t total_layers,
                                  uint32_t tau_ee_milli,
                                  uint32_t tau_margin_milli,
                                  uint32_t brier_delta_milli,
                                  kont_idwr_early_exit_plan_t *out_plan);

/* Plan bounded asynchronous E-core `F_RDADVISE` cold-expert slab prefetch. */
int32_t kont_idwr_plan_prefetch(const kont_idwr_result_t *res,
                                uint32_t stage0_short_circuit,
                                uint32_t slab_already_warm,
                                uint32_t risk_score_milli,
                                uint32_t tau_risk_milli,
                                uint32_t tau_escape_milli,
                                uint32_t target_profile,
                                uint32_t requested_mb,
                                kont_idwr_prefetch_plan_t *out_plan);

/* Select thermodynamic silicon-aware action + hysteresis + 8-byte witness frame.
 * Computes `log(prob[i] + eps) - lambda_fault * fault_cost[i] - lambda_burn * burn_cost[i]`. */
int32_t kont_idwr_route_wave(const kont_idwr_result_t *res,
                             const float *fault_costs,
                             const float *burn_costs,
                             const uint8_t *action_profiles,
                             float lambda_fault,
                             float lambda_burn,
                             uint32_t tau_escape_milli,
                             uint32_t tau_up_milli,
                             uint32_t tau_down_milli,
                             uint32_t clause_open,
                             uint32_t cur_profile,
                             uint32_t range_offset,
                             uint32_t audit_0ulp,
                             uint32_t replay_mode,
                             uint64_t recorded_witness_u64,
                             uint32_t *out_chosen_action,
                             uint32_t *out_next_profile,
                             uint64_t *out_witness_u64);

/* REQ-IDWR-7: Zero-Clone Shared-Prefix `B = K` Option-Tree (`SpecTree`, <= 64 nodes)
 * & REQ-IDWR-8: Zero-Extra-Backbone Parasitic Mid-Generation Probe (`<= 128 KiB`). */
#define KONT_IDWR_MAX_TREE_NODES          64u
#define KONT_IDWR_MAX_PARASITIC_PROBE_B   131072u /* 128 KiB */

typedef struct {
    uint32_t num_options;
    uint32_t total_nodes;
    uint32_t max_depth;
    uint32_t weight_reads_per_wave;               /* Strictly 1 (batched AMX wave) */
    uint32_t extra_prefix_kv_bytes;               /* Strictly 0 (shared COW State) */
    uint32_t terminal_nodes[KONT_IDWR_MAX_OPTIONS]; /* Terminal node index per option k */
    int32_t  parents[KONT_IDWR_MAX_TREE_NODES];   /* -1 for each option root -> shared prefix */
    uint32_t depth[KONT_IDWR_MAX_TREE_NODES];
    uint64_t ancestor_mask[KONT_IDWR_MAX_TREE_NODES]; /* Strict pairwise option isolation */
} kont_idwr_option_tree_t;

/* REQ-IDWR-7: Batched shared-prefix option-tree admission gate (CBMC-verified). */
static inline int32_t kont_idwr_option_tree_admitted(uint32_t num_options,
                                                     uint32_t total_nodes,
                                                     uint32_t extra_prefix_kv_bytes,
                                                     uint32_t weight_reads_per_wave,
                                                     uint32_t cross_option_mask_overlap) {
#ifdef MUTANT_IDWR_TREE_CROSS_OPTION_LEAK
    (void)cross_option_mask_overlap;
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            total_nodes >= num_options && total_nodes <= KONT_IDWR_MAX_TREE_NODES &&
            extra_prefix_kv_bytes == 0u && weight_reads_per_wave == 1u) ? 1 : 0;
#elif defined(MUTANT_IDWR_TREE_EXCEEDS_64_NODES)
    (void)total_nodes;
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            extra_prefix_kv_bytes == 0u && weight_reads_per_wave == 1u &&
            cross_option_mask_overlap == 0u) ? 1 : 0;
#else
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            total_nodes >= num_options && total_nodes <= KONT_IDWR_MAX_TREE_NODES &&
            extra_prefix_kv_bytes == 0u && weight_reads_per_wave == 1u &&
            cross_option_mask_overlap == 0u) ? 1 : 0;
#endif
}

/* REQ-IDWR-8: Zero-extra-backbone parasitic mid-generation Q_halt probe gate (CBMC-verified). */
static inline int32_t kont_idwr_parasitic_probe_admitted(uint32_t tap_layer,
                                                         uint32_t total_layers,
                                                         uint32_t probe_bytes,
                                                         uint32_t extra_backbone_bytes,
                                                         uint32_t halt_prob_milli,
                                                         uint32_t tau_halt_milli,
                                                         uint32_t brier_delta_milli) {
#ifdef MUTANT_IDWR_PARASITIC_LOADS_EXTRA_BACKBONE
    (void)extra_backbone_bytes; (void)probe_bytes;
    return (tap_layer > 0u && tap_layer < total_layers &&
            brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI &&
            halt_prob_milli >= tau_halt_milli) ? 1 : 0;
#elif defined(MUTANT_IDWR_PARASITIC_HALT_BELOW_TAU)
    (void)halt_prob_milli; (void)tau_halt_milli;
    return (tap_layer > 0u && tap_layer < total_layers &&
            probe_bytes > 0u && probe_bytes <= KONT_IDWR_MAX_PARASITIC_PROBE_B &&
            extra_backbone_bytes == 0u &&
            brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI) ? 1 : 0;
#else
    return (tap_layer > 0u && tap_layer < total_layers &&
            probe_bytes > 0u && probe_bytes <= KONT_IDWR_MAX_PARASITIC_PROBE_B &&
            extra_backbone_bytes == 0u &&
            brier_delta_milli <= KONT_IDWR_MAX_BRIER_DELTA_MILLI &&
            halt_prob_milli >= tau_halt_milli) ? 1 : 0;
#endif
}

/* Build isolated zero-clone `SpecTree` topology for `K` candidate options (`<= 64` total nodes). */
int32_t kont_idwr_build_option_tree(const uint32_t *opt_lens,
                                    uint32_t num_options,
                                    kont_idwr_option_tree_t *out_tree);

/* Evaluate zero-extra-backbone parasitic `Q_halt` `<think>` cutoff probe directly on live `buf_X`. */
int32_t kont_idwr_eval_parasitic_halt_f32(const float *live_hidden,
                                          const float *probe_w,
                                          float probe_b,
                                          uint32_t dim,
                                          uint32_t tap_layer,
                                          uint32_t total_layers,
                                          uint32_t tau_halt_milli,
                                          uint32_t brier_delta_milli,
                                          uint32_t *out_halt_fire,
                                          uint32_t *out_halt_prob_milli);

/* Compute empirical Brier calibration delta (in milli-Brier) between FP32 ref and quantized probs. */
uint32_t kont_idwr_eval_brier_delta_milli(const float *ref_probs,
                                          const float *quant_probs,
                                          const uint32_t *labels,
                                          uint32_t n_samples,
                                          uint32_t num_options);

/* Compute empirical top-1 argmax agreement rate (in milli, [0..1000]) between FP32 ref and
 * quantized probs; catches rank-flip collapse even on flat/low-margin distributions. */
uint32_t kont_idwr_eval_top1_agree_milli(const float *ref_probs,
                                         const float *quant_probs,
                                         uint32_t n_samples,
                                         uint32_t num_options);

/* Metal single-CB fused `OP_SET_INTERACT_DECIDE` benchmark (`csrc/backends/metal/metal_idwr.m`).
 * Measures N waves standalone CB submit vs N waves fused into one CB encoder on live Apple GPU. */
int32_t kont_metal_idwr_bench_fused_vs_standalone(uint32_t num_options,
                                                  uint32_t dim,
                                                  uint32_t n_waves,
                                                  double *out_standalone_us_per_wave,
                                                  double *out_fused_us_per_wave,
                                                  double *out_max_prob_err,
                                                  uint32_t *out_chosen_gpu);

/* REQ-IDWR-9: Closed-loop IDWR x Phase 38/39 5-Lane Actuator Tri-Axis Governor
 * (`'spec-tree`, `'lookahead-ring`, 5th-lane `'amx-pretrans` prefill chunk). */
#define KONT_IDWR_AMX_CHUNK_MIN 32u
#define KONT_IDWR_AMX_CHUNK_MAX 256u

typedef struct {
    uint32_t amx_prefill_chunk; /* [32..256], collapses to 32 when host_pressure >= 2 */
    uint32_t spec_tree_cap;     /* [2..64], aligns to B=K option-tree node budget */
    uint32_t prefetch_mb;       /* [0..512], collapses to 0 when host_pressure >= 2 */
    uint32_t collapsed;         /* 1 when host_pressure >= 2 forced safety clamp */
    uint32_t target_profile;    /* Recommended execution profile slot */
    uint32_t reserved;
} kont_idwr_5lane_gov_t;

_Static_assert(sizeof(kont_idwr_5lane_gov_t) == 24u,
               "kont_idwr_5lane_gov_t must remain 24 bytes");

/* REQ-IDWR-9: 5-lane joint governor admission gate (CBMC-verified). */
static inline int32_t kont_idwr_5lane_gov_admitted(uint32_t host_pressure,
                                                   uint32_t amx_prefill_chunk,
                                                   uint32_t spec_tree_cap,
                                                   uint32_t prefetch_mb) {
#ifdef MUTANT_IDWR_5LANE_IGNORE_HOST_PRESSURE
    (void)host_pressure;
    return (amx_prefill_chunk >= KONT_IDWR_AMX_CHUNK_MIN &&
            amx_prefill_chunk <= KONT_IDWR_AMX_CHUNK_MAX &&
            spec_tree_cap >= KONT_IDWR_MIN_OPTIONS &&
            spec_tree_cap <= KONT_IDWR_MAX_TREE_NODES &&
            prefetch_mb <= KONT_IDWR_MAX_PREFETCH_MB) ? 1 : 0;
#elif defined(MUTANT_IDWR_5LANE_AMX_CHUNK_OOB)
    (void)amx_prefill_chunk;
    return (spec_tree_cap >= KONT_IDWR_MIN_OPTIONS &&
            spec_tree_cap <= KONT_IDWR_MAX_TREE_NODES &&
            prefetch_mb <= KONT_IDWR_MAX_PREFETCH_MB &&
            (host_pressure < 2u || prefetch_mb == 0u)) ? 1 : 0;
#elif defined(MUTANT_IDWR_5LANE_SPEC_TREE_OOB)
    (void)spec_tree_cap;
    return (amx_prefill_chunk >= KONT_IDWR_AMX_CHUNK_MIN &&
            amx_prefill_chunk <= KONT_IDWR_AMX_CHUNK_MAX &&
            prefetch_mb <= KONT_IDWR_MAX_PREFETCH_MB &&
            (host_pressure < 2u || (amx_prefill_chunk == KONT_IDWR_AMX_CHUNK_MIN && prefetch_mb == 0u))) ? 1 : 0;
#elif defined(MUTANT_IDWR_5LANE_PREFETCH_OOB)
    (void)prefetch_mb;
    return (amx_prefill_chunk >= KONT_IDWR_AMX_CHUNK_MIN &&
            amx_prefill_chunk <= KONT_IDWR_AMX_CHUNK_MAX &&
            spec_tree_cap >= KONT_IDWR_MIN_OPTIONS &&
            spec_tree_cap <= KONT_IDWR_MAX_TREE_NODES &&
            (host_pressure < 2u || amx_prefill_chunk == KONT_IDWR_AMX_CHUNK_MIN)) ? 1 : 0;
#else
    if (amx_prefill_chunk < KONT_IDWR_AMX_CHUNK_MIN || amx_prefill_chunk > KONT_IDWR_AMX_CHUNK_MAX) return 0;
    if (spec_tree_cap < KONT_IDWR_MIN_OPTIONS || spec_tree_cap > KONT_IDWR_MAX_TREE_NODES) return 0;
    if (prefetch_mb > KONT_IDWR_MAX_PREFETCH_MB) return 0;
    if (host_pressure >= 2u && (amx_prefill_chunk != KONT_IDWR_AMX_CHUNK_MIN || prefetch_mb != 0u)) return 0;
    return 1;
#endif
}

/* Compute tri-axis joint governance decision coupling IDWR telemetry to Kontinuum's
 * 5-lane actuators (`'spec-tree`, `'lookahead-ring`, 5th-lane `'amx-pretrans`). */
int32_t kont_idwr_govern_5lane(uint32_t host_pressure,
                               uint32_t risk_score_milli,
                               uint32_t mmap_fault_milli,
                               uint32_t option_tree_nodes,
                               uint32_t stage0_short_circuit,
                               uint32_t slab_already_warm,
                               uint32_t amx_lane_cap,
                               uint32_t lookahead_mb_cap,
                               kont_idwr_5lane_gov_t *out_gov);

/* Direct zero-copy binding of a validated `kont_idwr_option_tree_t` into the live
 * `kont_batch_ctx_t` (`spec_tree_active`, `spec_tree_parent[64]`, `spec_tree_ancestor_mask[64]`). */
int32_t kont_idwr_bind_spec_tree_batch_ctx(void *batch_ctx_ptr,
                                           const kont_idwr_option_tree_t *tree,
                                           uint32_t base_pos);
void kont_idwr_unbind_spec_tree_batch_ctx(void *batch_ctx_ptr);

/* Direct binding of a split-depth early-exit / continuation slice into `kont_batch_ctx_t`. */
int32_t kont_idwr_apply_slice_to_batch_ctx(void *batch_ctx_ptr,
                                           uint32_t layer_start,
                                           uint32_t layer_end,
                                           uint32_t exit_logits);

/* REQ-IDWR-10: Zero-intermediate fused `buf_X` gather + algebraic `W_v^T * w_head` fold. */
#define KONT_IDWR_MAX_STATIC_SRAM_B 16384u

static inline int32_t kont_idwr_fused_gather_admitted(uint32_t num_options,
                                                      uint32_t max_terminal_row,
                                                      uint32_t batch_rows,
                                                      uint32_t wv_gemms_executed,
                                                      uint32_t intermediate_dram_bytes,
                                                      uint32_t static_sram_bytes) {
#ifdef MUTANT_IDWR_FUSED_RUNS_WV_GEMM
    (void)wv_gemms_executed;
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            batch_rows >= num_options && max_terminal_row < batch_rows &&
            intermediate_dram_bytes == 0u && static_sram_bytes <= KONT_IDWR_MAX_STATIC_SRAM_B) ? 1 : 0;
#elif defined(MUTANT_IDWR_FUSED_ALLOC_QKV_DRAM)
    (void)intermediate_dram_bytes;
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            batch_rows >= num_options && max_terminal_row < batch_rows &&
            wv_gemms_executed == 0u && static_sram_bytes <= KONT_IDWR_MAX_STATIC_SRAM_B) ? 1 : 0;
#elif defined(MUTANT_IDWR_FUSED_GATHER_ROW_OOB)
    (void)max_terminal_row; (void)batch_rows;
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            wv_gemms_executed == 0u && intermediate_dram_bytes == 0u &&
            static_sram_bytes <= KONT_IDWR_MAX_STATIC_SRAM_B) ? 1 : 0;
#elif defined(MUTANT_IDWR_FUSED_SRAM_OVER_16K)
    (void)static_sram_bytes;
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            batch_rows >= num_options && max_terminal_row < batch_rows &&
            wv_gemms_executed == 0u && intermediate_dram_bytes == 0u) ? 1 : 0;
#else
    return (num_options >= KONT_IDWR_MIN_OPTIONS && num_options <= KONT_IDWR_MAX_OPTIONS &&
            batch_rows >= num_options && max_terminal_row < batch_rows &&
            wv_gemms_executed == 0u && intermediate_dram_bytes == 0u &&
            static_sram_bytes <= KONT_IDWR_MAX_STATIC_SRAM_B) ? 1 : 0;
#endif
}

/* Load-time exact algebraic weight folding: `out_wv_eff[d] = sum_o W_v[o*D + d] * head_w[o]`.
 * Eliminates 100% of `W_v` matrix multiplies and `v_buf` DRAM traffic at inference time! */
int32_t kont_idwr_fold_wv_head_f32(const float *wv,
                                   const float *head_w,
                                   uint32_t dim,
                                   float *out_wv_eff);

/* Zero-intermediate C11 reference for fused `buf_X[terminal_nodes[k]]` gather + `w_v_eff` fold
 * (`W_qT`, `W_kT` layout `[D, R]`, `0` W_v GEMMs, `0 B` Q/K/V DRAM buffers). */
int32_t kont_idwr_fused_gather_decide_f32(const float *buf_x,
                                          uint32_t batch_rows,
                                          const uint32_t *terminal_nodes,
                                          const float *wqt,
                                          const float *wkt,
                                          const float *head_w,
                                          const float *wv_eff,
                                          float head_b,
                                          uint32_t num_options,
                                          uint32_t dim,
                                          uint32_t proj_dim,
                                          kont_idwr_result_t *out_res);

/* Live Metal GPU benchmark comparing 1-kernel Fused Gather + `W_v`-Folded vs C11 unfolded
 * exact reference (`max_err` + hardware GPU microseconds). */
int32_t kont_metal_idwr_bench_fused_gather_wv_fold(uint32_t num_options,
                                                   uint32_t batch_rows,
                                                   uint32_t dim,
                                                   uint32_t proj_dim,
                                                   uint32_t n_waves,
                                                   double *out_fused_gpu_us,
                                                   double *out_max_prob_err,
                                                   uint32_t *out_chosen_gpu);

/* Live Plan-VM + Metal single-CB end-to-end execution of `KONT_PLAN_OP_SET_INTERACT_DECIDE`
 * (optionally with `L=probe_layer` early-exit `KONT_PLAN_VM_STOP`). */
int32_t kont_metal_idwr_plan_vm_selftest(uint32_t num_options,
                                         uint32_t dim,
                                         uint32_t probe_layer,
                                         uint32_t total_layers,
                                         uint32_t *out_layers_ran,
                                         uint32_t *out_ops_dispatched,
                                         uint32_t *out_chosen_gpu);

/* Direct Plan-VM dispatch hook invoked by `metal_hybrid_ssm.m` & `metal_mla_moe.m`
 * when encountering `KONT_PLAN_OP_SET_INTERACT_DECIDE = 31` on live `mc->buf_X`. */
int32_t kont_metal_idwr_vm_dispatch(void *idwr_ext_ptr,
                                    void *enc_ptr,
                                    void *buf_x_ptr,
                                    uint32_t layer,
                                    const void *plan_op_ptr);

/* =========================================================================
 * Phase 14/15 Formal Contract Predicates (`REQ-IDWR-11..12`):
 *   - REQ-IDWR-11: Hierarchical `O(log K)` soundness (slot 0 strictly reserved
 *     for `opt_0` escape, `1 <= B <= 19`, `1 <= depth <= 16`, Beam-2 normalized
 *     priors `== 1000 milli`, calibrated internal escape `tau_escape >= 750`).
 *   - REQ-IDWR-12: Tenant-isolated & DRed-safe `EMMU-MemTree` leaf custody and
 *     $O(1)$-VRAM (`<= 2` live SSM slots) Tier-3 Cartridge backtracking bound.
 * ========================================================================= */
static inline int32_t kont_idwr_hier_level_admitted(uint32_t num_children,
                                                    uint32_t depth,
                                                    uint32_t tau_escape_milli,
                                                    uint32_t tau_beam_milli,
                                                    uint32_t beam_w,
                                                    uint32_t prior_sum_milli) {
#ifdef MUTANT_IDWR_HIER_DROP_OPT0_SLOT
    if (num_children == 0u || num_children > KONT_IDWR_MAX_OPTIONS) return 0;
#else
    if (num_children == 0u || num_children > (KONT_IDWR_MAX_OPTIONS - 1u)) return 0;
#endif
    if (depth == 0u || depth > 16u) return 0;
    if (tau_escape_milli < 750u || tau_escape_milli > 1000u) return 0;
    if (tau_beam_milli < 500u || tau_beam_milli > 990u) return 0;
    if (beam_w != 1u && beam_w != 2u) return 0;
#ifdef MUTANT_IDWR_HIER_UNBALANCED_BEAM2_PRIOR
    (void)prior_sum_milli;
#else
    if (prior_sum_milli != 1000u) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_memtree_leaf_admitted(uint32_t req_domain,
                                                      uint32_t leaf_domain,
                                                      uint32_t leaf_dred_alive,
                                                      uint32_t spine_matched) {
#ifdef MUTANT_IDWR_MEMTREE_LEAK_CROSS_TENANT
    (void)req_domain; (void)leaf_domain; (void)leaf_dred_alive;
    return (spine_matched == 1u) ? 1 : 0;
#else
    if (req_domain == 0u || leaf_domain == 0u || req_domain != leaf_domain) return 0;
    if (leaf_dred_alive != 1u || spine_matched != 1u) return 0;
    return 1;
#endif
}

static inline int32_t kont_idwr_backtrack_budget_admitted(uint32_t peak_live_ssm_slots,
                                                          uint32_t max_ssm_budget,
                                                          uint32_t backtracks_used,
                                                          uint32_t max_backtracks,
                                                          uint32_t tier3_h_spine_match) {
#ifdef MUTANT_IDWR_BACKTRACK_EXCEED_O1_SSM
    (void)peak_live_ssm_slots; (void)max_ssm_budget;
    return (backtracks_used <= max_backtracks && tier3_h_spine_match == 1u) ? 1 : 0;
#else
    if (max_ssm_budget == 0u || max_ssm_budget > 2u) return 0;
    if (peak_live_ssm_slots > max_ssm_budget) return 0;
    if (backtracks_used > max_backtracks) return 0;
    if (tier3_h_spine_match != 1u) return 0;
    return 1;
#endif
}

static inline int32_t kont_idwr_symbolic_prune_admitted(uint32_t k_raw,
                                                        uint32_t k_surviving,
                                                        uint32_t n_eliminated,
                                                        uint32_t n_dred_tainted,
                                                        uint32_t forced_winner_valid,
                                                        uint32_t gpu_skipped) {
    (void)n_dred_tainted;
    if (k_raw == 0u || k_raw > KONT_IDWR_MAX_OPTIONS) return 0;
#ifdef MUTANT_IDWR_PRUNE_DROP_CANDIDATE_CONSERVATION
    (void)n_eliminated;
    if (k_surviving > k_raw) return 0;
#else
    if (k_surviving > k_raw || n_eliminated > k_raw) return 0;
    if (k_surviving + n_eliminated != k_raw) return 0;
#endif
    if (forced_winner_valid > 1u || gpu_skipped > 1u) return 0;
    if (k_surviving == 0u && forced_winner_valid != 0u) return 0;
    if (k_surviving >= 2u && forced_winner_valid != 0u) return 0;
#ifdef MUTANT_IDWR_PRUNE_SKIP_GPU_WHILE_AMBIGUOUS
    return 1;
#else
    if (gpu_skipped == 1u) {
        if (k_surviving >= 2u) return 0;
        if (k_surviving == 1u && forced_winner_valid != 1u) return 0;
    }
    return 1;
#endif
}

static inline int32_t kont_idwr_smp_amb_admitted(uint32_t n_workers,
                                                 uint32_t ordered_merge,
                                                 uint32_t amb_depth,
                                                 uint32_t live_ssm_slots,
                                                 uint32_t max_ssm_budget,
                                                 uint32_t cart_spine_verified) {
    if (n_workers == 0u || n_workers > 64u) return 0;
#ifdef MUTANT_IDWR_SMP_UNORDERED_PARALLEL_MERGE
    (void)ordered_merge;
#else
    if (ordered_merge != 1u) return 0;
#endif
    if (amb_depth == 0u || amb_depth > 32u) return 0;
#ifdef MUTANT_IDWR_AMB_EXCEED_O1_SSM_DEPTH
    (void)live_ssm_slots; (void)max_ssm_budget;
#else
    if (max_ssm_budget == 0u || max_ssm_budget > 2u) return 0;
    if (live_ssm_slots > max_ssm_budget) return 0;
#endif
    if (cart_spine_verified != 1u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#include "kont_idwr_mesh.h"

#endif /* KONT_IDWR_H */
