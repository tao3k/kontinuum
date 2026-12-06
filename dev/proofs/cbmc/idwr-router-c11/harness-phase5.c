/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Sibling CBMC 6.11 --z3 Bounded Model Checking Harness for Phase 37+ (`REQ-IDWR-34+`).
 * Split cleanly from `harness.c` (`779L`) so every formal proof file remains `< 800L`.
 */

#include <assert.h>
#include <stdint.h>
#include "kont_idwr_mesh.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 34. REQ-IDWR-34: Native GGUF BPE Tokenizer & Delimited Streaming Token-Piece Emit */
    {
        uint32_t s_vs = nondet_u32(), s_pt = nondet_u32(), s_tg = nondet_u32();
        uint32_t s_pe = nondet_u32(), s_nd = nondet_u32(), s_sa = nondet_u32();
        uint32_t s_ab = nondet_u32(), s_cg = nondet_u32(), s_nf = nondet_u32();
        if (kont_idwr_gguf_streaming_emit_admitted(s_vs, s_pt, s_tg, s_pe, s_nd, s_sa, s_ab, s_cg, s_nf)) {
            assert(s_vs >= 32000u && s_vs <= 512000u);
            assert(s_pt >= 2u && s_pt <= 4096u);
            assert(s_tg >= 1u && s_pe == s_tg);
            assert(s_nd >= 1u && s_sa == 1u);
            assert(s_ab <= 1u && s_cg == 0u && s_nf == 0u);
        }
        assert(kont_idwr_gguf_streaming_emit_admitted(248320u, 9u, 16u, 16u, 16u, 1u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_gguf_streaming_emit_admitted(262144u, 7u, 8u, 8u, 8u, 1u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_gguf_streaming_emit_admitted(256u, 9u, 16u, 16u, 16u, 1u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_gguf_streaming_emit_admitted(248320u, 9u, 16u, 12u, 12u, 1u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_gguf_streaming_emit_admitted(248320u, 9u, 16u, 16u, 16u, 0u, 1u, 0u, 0u) == 0);
    }
    return 0;
}
