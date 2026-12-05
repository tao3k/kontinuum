/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Model-Blind Declarative Weight Binding Table Validator, Safe `%u` Formatter,
 *   Layer-Filter Matcher, and FNV-64 Digest Integrity (`csrc/core/weight_binding.c`).
 *
 *   Directly `#include`s production `weight_binding.c` and mirrors Lean 4 Theorems 1 & 6:
 *     - Rejects unsafe format specifiers (`%s`, `%n`, excess `%u`) & path traversal.
 *     - Rejects forged FNV-64 table digests fail-closed.
 *     - Rejects out-of-range closed layout transform IDs.
 *     - Enforces strict layer-filter isolation (`SSM_ONLY` never matches `GQA` layer).
 *     - Guarantees `kont_weight_binding_format2` never overflows `out[cap]`.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_UNSAFE_FORMAT_SPEC MUTANT_ACCEPT_FORGED_WB_DIGEST MUTANT_ALLOW_UNKNOWN_TRANSFORM MUTANT_SKIP_LAYER_FILTER_CHECK
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "kont_weight_binding.h"
#include "weight_binding.c"

extern uint32_t nondet_uint32(void);

static kont_weight_binding_table_t g_tbl = {
    .magic       = KONT_WBT_MAGIC,
    .version     = KONT_WBT_VERSION,
    .entry_count = 3u,
    .generation  = 1u,
    .meta_flags  = KONT_WBT_META_ROPE_NEOX | KONT_WBT_META_EXPLICIT_ROPE,
    ._pad        = 0u,
    .digest_fnv64 = 0ULL,
    .entries = {
        { KONT_WROLE_TOK_EMBED, KONT_WFILTER_GLOBAL,   KONT_WTRANS_IDENTITY,               KONT_WFLAG_REQUIRED, {0,0,0}, "tok.w",  "emb.w" },
        { KONT_WROLE_ATTN_Q,    KONT_WFILTER_GQA_ONLY, KONT_WTRANS_SPLIT_Q_GATE,           KONT_WFLAG_REQUIRED, {0,0,0}, "b.%u.q", "l.%u.q" },
        { KONT_WROLE_SSM_QKV,   KONT_WFILTER_SSM_ONLY, KONT_WTRANS_GDN_V_GROUPED_TO_TILED, KONT_WFLAG_REQUIRED, {0,0,0}, "b.%u.s", "l.%u.s" }
    }
};

int main(void) {
    const uint64_t good_digest = kont_weight_binding_digest_fnv64(&g_tbl);
    g_tbl.digest_fnv64 = good_digest;
    assert(good_digest != 0ULL);
    assert(kont_weight_binding_validate(&g_tbl) == 1);

    /* 1. Generation invariance (Lean Thm 1): digest is independent of generation. */
    g_tbl.generation = 42u;
    assert(kont_weight_binding_digest_fnv64(&g_tbl) == good_digest);
    g_tbl.generation = 1u;

    /* 2. Layer-filter isolation: SSM_ONLY matches SSM, MUST NOT match GQA! */
    const kont_weight_binding_entry_t *e_ssm =
        kont_weight_binding_nth_match(&g_tbl, KONT_WROLE_SSM_QKV, KONT_WLMASK_SSM, 0, 0u);
    const kont_weight_binding_entry_t *e_wrong =
        kont_weight_binding_nth_match(&g_tbl, KONT_WROLE_SSM_QKV, KONT_WLMASK_GQA, 0, 0u);
    assert(e_ssm != NULL && e_ssm->role_id == KONT_WROLE_SSM_QKV);
    assert(e_wrong == NULL);

    /* 3. Safe `%u` formatter bounds check for symbolic layer/expert indices. */
    uint32_t layer_idx = nondet_uint32();
    uint32_t exp_idx   = nondet_uint32();
    __CPROVER_assume(layer_idx <= 9u);
    __CPROVER_assume(exp_idx <= 9u);
    char out_buf[16];
    assert(kont_weight_binding_format2("l.%u.e.%u", layer_idx, exp_idx, out_buf, sizeof(out_buf)) == 1);
    assert(out_buf[0] == 'l' && out_buf[1] == '.');
    char tiny[4];
    assert(kont_weight_binding_format2("l.%u.e.%u", layer_idx, exp_idx, tiny, sizeof(tiny)) == 0);

    /* 4. Negative security checks (all 4 mutants caught fail-closed). */
    assert(kont_weight_binding_pattern_safe("b.%s.q", 1u) == 0);
    assert(kont_weight_binding_pattern_safe("b.%u.%u.q", 1u) == 0);
    assert(kont_weight_binding_pattern_safe("../b.%u.q", 1u) == 0);

    g_tbl.digest_fnv64 = good_digest ^ 1ULL;
    assert(kont_weight_binding_validate(&g_tbl) == 0);
    g_tbl.digest_fnv64 = good_digest;

    g_tbl.entries[1].transform_id = (uint8_t)KONT_WTRANS_COUNT;
    g_tbl.digest_fnv64 = kont_weight_binding_digest_fnv64(&g_tbl);
    assert(kont_weight_binding_validate(&g_tbl) == 0);

    return 0;
}
