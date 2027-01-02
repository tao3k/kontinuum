/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Fail-Closed Zero-Copy Container Bounds & Security Validators
 *   (`csrc/include/kont_container_bounds.h`), covering:
 *     1. Safetensors v1 header uint64 wraparound (`8 + hdr_len`) & 64 MiB cap.
 *     2. Safetensors `index.json` shard filename path-traversal rejection.
 *     3. Safetensors tensor byte-span overflow-proof validation (`count * elem_bytes`).
 *     4. GGUF overflow-proof cursor advance (`pos + need <= size`).
 *     5. GGUF strict power-of-2 `general.alignment` & data-offset alignment.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 28
 * CBMC_MUTANTS: MUTANT_ST_HDR_WRAP MUTANT_ST_PATH_TRAVERSAL MUTANT_GGUF_NONPOW2_ALIGN MUTANT_GGUF_CURSOR_WRAP
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_container_bounds.h"

extern uint64_t nondet_uint64(void);
extern uint32_t nondet_uint32(void);
extern size_t   nondet_size_t(void);

static int checked_st_header(uint64_t hdr_len, size_t file_size) {
#ifdef MUTANT_ST_HDR_WRAP
    /* Reproduces pre-fix uint64 wraparound bug: `8u + hdr_len` wraps for hdr_len >= UINT64_MAX - 7. */
    if (file_size < 16u) return 0;
    if (hdr_len == 0u) return 0;
    if (8ULL + hdr_len > (uint64_t)file_size) return 0;
    return 1;
#else
    return kont_st_validate_header_bounds(hdr_len, file_size);
#endif
}

static int checked_st_shard_name(const char *fname) {
#ifdef MUTANT_ST_PATH_TRAVERSAL
    /* Reproduces weak guard that only rejects leading '/' and misses '../' or 'sub/shard'. */
    if (!fname || fname[0] == '\0' || fname[0] == '/') return 0;
    return 1;
#else
    return kont_st_is_safe_shard_filename(fname);
#endif
}

static int checked_gguf_cursor(size_t pos, size_t size, uint64_t need) {
#ifdef MUTANT_GGUF_CURSOR_WRAP
    /* Reproduces pre-fix cursor overflow bug: `pos + need` wraps uint64/size_t. */
    return ((uint64_t)pos + need <= (uint64_t)size) ? 1 : 0;
#else
    return kont_gguf_cursor_can_advance(pos, size, need);
#endif
}

static int checked_gguf_align(size_t pos, uint64_t alignment, size_t file_size, size_t *out_off) {
#ifdef MUTANT_GGUF_NONPOW2_ALIGN
    /* Reproduces pre-fix bug accepting non-power-of-2 general.alignment (e.g. 3) with bitmask. */
    if (!out_off || pos > file_size || alignment == 0u || alignment > 4096u) return 0;
    size_t align = (size_t)alignment;
    size_t rem   = pos & (align - 1u);
    size_t pad   = (rem == 0u) ? 0u : (align - rem);
    if (pad > file_size - pos) return 0;
    *out_off = pos + pad;
    return 1;
#else
    return kont_gguf_align_data_offset(pos, alignment, file_size, out_off);
#endif
}

int main(void) {
    /* 1. Symbolic Safetensors header bounds: prove NO uint64 wraparound can pass. */
    uint64_t hdr_len   = nondet_uint64();
    size_t   file_size = nondet_size_t();
    int st_ok = checked_st_header(hdr_len, file_size);
    if (st_ok) {
        assert(file_size >= 16u);
        assert(hdr_len > 0u);
        assert(hdr_len <= (uint64_t)KONT_ST_MAX_HEADER_BYTES);
        assert(hdr_len <= (uint64_t)(file_size - 8u));
        assert(8ULL + hdr_len <= (uint64_t)file_size);
    }
    /* Explicit adversarial wraparound witnesses: UINT64_MAX - 7 MUST be rejected. */
    assert(checked_st_header(UINT64_MAX - 7ULL, 1024u) == 0);
    assert(checked_st_header(UINT64_MAX, 1024u) == 0);
    assert(checked_st_header(0ULL, 1024u) == 0);
    assert(checked_st_header((uint64_t)KONT_ST_MAX_HEADER_BYTES + 1ULL,
                             (size_t)KONT_ST_MAX_HEADER_BYTES + 4096u) == 0);
    assert(checked_st_header(64ULL, 72u) == 1);

    /* 2. Safetensors index.json shard filename path-traversal resistance. */
    assert(checked_st_shard_name("model-00001.safetensors") == 1);
    assert(checked_st_shard_name("../etc/passwd") == 0);
    assert(checked_st_shard_name("/etc/passwd") == 0);
    assert(checked_st_shard_name("sub/shard.bin") == 0);
    assert(checked_st_shard_name("sub\\shard.bin") == 0);
    assert(checked_st_shard_name(".hidden") == 0);
    assert(checked_st_shard_name("a..b.bin") == 0);
    assert(checked_st_shard_name("") == 0);

    /* 3. Safetensors overflow-proof tensor span check (`count * elem_bytes`, pow2 dtype sizes {1,2,4,8}). */
    size_t off_s = nondet_size_t();
    size_t off_e = nondet_size_t();
    size_t dsz   = nondet_size_t();
    size_t cnt   = nondet_size_t();
    size_t shift = (size_t)(nondet_uint32() & 3u); /* 0..3 -> elem_bytes in {1, 2, 4, 8} */
    size_t eb    = (size_t)1u << shift;
    int span_ok  = kont_st_validate_tensor_span(off_s, off_e, dsz, cnt, eb);
    if (span_ok) {
        assert(off_s <= off_e);
        assert(off_e <= dsz);
        assert(cnt <= (SIZE_MAX >> shift));
        assert((off_e - off_s) == (cnt << shift));
    }
    assert(kont_st_validate_tensor_span(0u, 16u, 1024u, SIZE_MAX / 2u + 8u, 2u) == 0);

    /* 4. Symbolic GGUF overflow-proof cursor advance check. */
    size_t   c_pos  = nondet_size_t();
    size_t   c_size = nondet_size_t();
    uint64_t c_need = nondet_uint64();
    int cur_ok = checked_gguf_cursor(c_pos, c_size, c_need);
    if (cur_ok) {
        assert(c_pos <= c_size);
        assert(c_need <= (uint64_t)(c_size - c_pos));
    }
    assert(checked_gguf_cursor(16u, 4096u, UINT64_MAX - 8ULL) == 0);

    /* 5. Symbolic GGUF strict power-of-2 general.alignment & overflow-proof alignment. */
    size_t   g_pos   = nondet_size_t();
    uint64_t g_align = nondet_uint64();
    size_t   g_fsize = nondet_size_t();
    size_t   g_out   = 0u;
    int al_ok = checked_gguf_align(g_pos, g_align, g_fsize, &g_out);
    if (al_ok) {
        assert(g_align >= 1u && g_align <= 4096u);
        assert((g_align & (g_align - 1u)) == 0u);
        assert(g_out >= g_pos && g_out <= g_fsize);
        assert((g_out & ((size_t)g_align - 1u)) == 0u);
    }
    assert(checked_gguf_align(100u, 3ULL, 4096u, &g_out) == 0);
    assert(checked_gguf_align(100u, 0ULL, 4096u, &g_out) == 0);
    assert(checked_gguf_align(4090u, 32ULL, 4095u, &g_out) == 0);
    assert(checked_gguf_align(4090u, 32ULL, 4096u, &g_out) == 1);
    assert(g_out == 4096u);

    /* 6. Checked u64/u32 multiplications reject overflow across power-of-2 & boundary factors. */
    uint32_t s1 = nondet_uint32() & 63u;
    uint64_t ma = 1ULL << s1;
    uint64_t mb = nondet_uint64();
    uint64_t mp = 0ULL;
    if (kont_mul_u64_checked(ma, mb, &mp)) {
        assert((mp >> s1) == mb);
    }
    assert(kont_mul_u64_checked(UINT64_MAX, 2ULL, &mp) == 0);
    uint32_t u32_out = 0u;
    assert(kont_mul_u32_checked(65536u, 65536u, &u32_out) == 0);
    assert(kont_mul_u32_checked(4096u, 4096u, &u32_out) == 1 && u32_out == 16777216u);

    return 0;
}
