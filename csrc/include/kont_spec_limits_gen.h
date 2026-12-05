/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * AUTO-GENERATED via S-expr C-AST (`dev/codegen/spec-gen.ss`) — DO NOT HAND-EDIT.
 * Single-source Speculation & CopySpec buffer-capacity ABI limits (ADR-0072).
 */

#ifndef KONT_SPEC_LIMITS_GEN_H
#define KONT_SPEC_LIMITS_GEN_H

/* Static allocation upper bounds (runtime policy is governed by `kont_spec_policy_t`). */
#define KONT_SPEC_ALLOC_MAX_W 63u /* Max draft window W per request (64-row AMX tile = 1 + 63) */
#define KONT_SPEC_ALLOC_STRIDE 64u /* Flat per-request output/draft stride (MAX_W + 1) */
#define KONT_SPEC_ALLOC_MAX_REQS 64u /* Max coalesced requests in one speculative wave */
#define KONT_SPEC_ALLOC_MAX_NGRAM 16u /* Max deep suffix anchor length for CopySpec/Lineage lookup */
#define KONT_SPEC_ALLOC_TMP_MASKS 256u /* Bounded stack DFA mask intersection capacity per wave */
#define KONT_SPEC_ALLOC_HIST_CAP 512u /* Sampler penalty history window capacity */
#define KONT_SPEC_ALLOC_HASH_PROBES 128u /* Max lineage bigram hash chain probes per lookup */
#define KONT_SPEC_ALLOC_OWN_SCANS 256u /* Max own-history suffix scan hits per lookup */
#define KONT_SPEC_VERIFY_ROWS_GQA 384u /* Default coalesced speculative verify row budget for GQA (6x64) */
#define KONT_SPEC_VERIFY_ROWS_SSM 128u /* Default coalesced speculative verify row budget for Hybrid-SSM */

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert((KONT_SPEC_ALLOC_STRIDE == KONT_SPEC_ALLOC_MAX_W + 1u), "KONT_SPEC_ALLOC_STRIDE must equal KONT_SPEC_ALLOC_MAX_W + 1");
_Static_assert((KONT_SPEC_ALLOC_MAX_W >= 15u), "KONT_SPEC_ALLOC_MAX_W must cover at least W=15");
_Static_assert((KONT_SPEC_ALLOC_MAX_NGRAM >= 2u), "KONT_SPEC_ALLOC_MAX_NGRAM must cover at least bigram lookup");
_Static_assert((KONT_SPEC_ALLOC_MAX_REQS >= 1u), "KONT_SPEC_ALLOC_MAX_REQS must be positive");
#endif

#endif /* KONT_SPEC_LIMITS_GEN_H */
