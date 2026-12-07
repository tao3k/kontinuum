/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * AUTO-GENERATED via S-expr C-AST (`dev/codegen/idwr-scheme-abi-gen.ss`) — DO NOT HAND-EDIT.
 * Single-source REQ-IDWR-102..103 Zero-String Pure-Numeric Scheme<->C ABI & `_Static_assert` proofs.
 */

#ifndef KONT_IDWR_SCHEME_ABI_GEN_H
#define KONT_IDWR_SCHEME_ABI_GEN_H

/* Pure-numeric Scheme->C ABI slot indices, wire strides, and taxonomy enum IDs. */
#define KONT_IDWR_OJ_SLOT_Q_PROJ_W 0u /* question_projection.weight [512, 2560] */
#define KONT_IDWR_OJ_SLOT_Q_PROJ_B 1u /* question_projection.bias [512] */
#define KONT_IDWR_OJ_SLOT_O_PROJ_W 2u /* option_projection.weight [512, 2560] */
#define KONT_IDWR_OJ_SLOT_O_PROJ_B 3u /* option_projection.bias [512] */
#define KONT_IDWR_OJ_SLOT_Q_COMPAT_W 4u /* question_compatibility.weight [512, 512] */
#define KONT_IDWR_OJ_SLOT_O_COMPAT_W 5u /* option_compatibility.weight [512, 512] */
#define KONT_IDWR_OJ_BASE_TENSORS 6u /* Fixed global projection/compat tensors before set blocks */
#define KONT_IDWR_OJ_BLOCK_TENSORS 12u /* Tensors per OpenJev set-interactor transformer block */
#define KONT_IDWR_OJ_TENSOR_COUNT 30u /* Total OpenJev-4B decision_head tensors (6 + 2 * 12) */
#define KONT_IDWR_OJ_SPAN_WORDS 2u /* u64 words per tensor span: (byte_off, byte_len) */
#define KONT_IDWR_GGUF_STRATUM_SPINE 0u /* Always-resident or dense spine tensor stratum */
#define KONT_IDWR_GGUF_STRATUM_EXPERT 1u /* Sparse routed MoE expert tensor stratum */
#define KONT_IDWR_GGUF_STRATUM_PLE 2u /* Cold per-layer token embedding (PLE) stratum */
#define KONT_IDWR_GGUF_ROLE_OTHER 0u /* Non-expert or general dense tensor role */
#define KONT_IDWR_GGUF_ROLE_GATE 1u /* Routed MoE gate projection tensor */
#define KONT_IDWR_GGUF_ROLE_UP 2u /* Routed MoE up projection tensor */
#define KONT_IDWR_GGUF_ROLE_DOWN 3u /* Routed MoE down projection tensor */
#define KONT_IDWR_GGUF_ROLE_GATE_UP 4u /* Fused routed MoE gate+up projection tensor */
#define KONT_IDWR_GGUF_ROW_U64_WORDS 6u /* Packed u64 words per GGUF tensor row in Scheme->C ABI */
#define KONT_IDWR_ZDR_TLOC_U64_WORDS 4u /* u64 words per tensor loc: (off, len, d0|d1<<32, dt|pres<<32) */
#define KONT_IDWR_ZDR_LAYER_U64_WORDS 17u /* u64 words per layer: 4 tlocs (16) + layer_dense_bytes (1) */
#define KONT_IDWR_ZCH_PAIR_U64_WORDS 10u /* u64 words: embd(off,d0,d1,dt,pres) + head(off,d0,d1,dt,pres) */
#define KONT_IDWR_SB_META_U64_WORDS 10u /* u64 words: router(off,d0,d1,dt,0) + exp(off,d0,d1,d2,dt) */
#define KONT_IDWR_QWEN4_WIRE_U32_WORDS 25u /* Pure u32 config fields validated from Scheme Record Contract */
#define KONT_IDWR_SCHEME_ABI_VERSION 1u /* REQ-IDWR-102 zero-string Scheme->C numeric ABI version */
#define KONT_IDWR_PREPLAN_MAX_SPINE 4u /* Max Tier-0 persistent spine slots per layer in pre-plan */
#define KONT_IDWR_PREPLAN_MAX_COLD 6u /* Max Tier-1 cold expert IDs per layer in pre-plan */
#define KONT_IDWR_PREPLAN_HDR_WORDS 3u /* Header u32 words per layer: (k_disp, n_spine, n_cold) */
#define KONT_IDWR_PREPLAN_LAYER_WORDS 13u /* Total u32 words per layer: 3 hdr + 4 spine slots + 6 cold eids */
#define KONT_IDWR_PREPLAN_ABI_VERSION 1u /* REQ-IDWR-103 Scheme-planned MoE wavefront ABI version */

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert((KONT_IDWR_OJ_TENSOR_COUNT == KONT_IDWR_OJ_BASE_TENSORS + 2u * KONT_IDWR_OJ_BLOCK_TENSORS), "OpenJev tensor count must equal 6 base + 2 * 12 block tensors");
_Static_assert((KONT_IDWR_ZDR_LAYER_U64_WORDS == 4u * KONT_IDWR_ZDR_TLOC_U64_WORDS + 1u), "Dense router layer wire stride must equal 4 tensor locs + 1 dense_bytes word");
_Static_assert((KONT_IDWR_GGUF_ROW_U64_WORDS == 6u), "GGUF sparse-pager wire row must remain exactly 6 u64 words (48 bytes)");
_Static_assert((KONT_IDWR_ZCH_PAIR_U64_WORDS == 10u), "Zero-copy embd+head pair wire must remain exactly 10 u64 words");
_Static_assert((KONT_IDWR_SB_META_U64_WORDS == 10u), "Spectral basis pair wire must remain exactly 10 u64 words");
_Static_assert((KONT_IDWR_QWEN4_WIRE_U32_WORDS == 25u), "Qwen4 config wire vector must remain exactly 25 u32 words");
_Static_assert((KONT_IDWR_PREPLAN_LAYER_WORDS == KONT_IDWR_PREPLAN_HDR_WORDS + (KONT_IDWR_PREPLAN_MAX_SPINE + KONT_IDWR_PREPLAN_MAX_COLD)), "Pre-planned MoE layer metadata stride must equal 3 header + 4 spine + 6 cold u32 words");
#endif

#endif /* KONT_IDWR_SCHEME_ABI_GEN_H */
