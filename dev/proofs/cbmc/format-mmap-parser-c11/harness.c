/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC #24: Bounded Model Checking for Zero-Copy `mmap` GGUF v2/v3 &
 * HuggingFace Safetensors Container Parser Fail-Closed Safety (ADR-0048).
 *
 * Proves exact memory safety, integer-overflow freedom, and security invariants:
 *   1. Safetensors header bounds (`kont_st_hdr_bounds_valid`):
 *      - Subtraction form `hdr_len <= file_size - 8u` prevents `8u + hdr_len`
 *        64-bit unsigned wraparound on crafted `hdr_len = UINT64_MAX - k`.
 *   2. GGUF cursor advance (`rd_bytes` / `rd_str` / `skip_gguf_value_depth`):
 *      - Subtraction form `n <= size - pos` prevents `pos + n` wraparound.
 *      - Nested `GGUF_TYPE_ARRAY` recursion terminates fail-closed at `depth >= 16`.
 *   3. GGUF `general.alignment` power-of-two & overflow-safe align-up
 *      (`kont_gguf_align_up_checked`):
 *      - Rejects non-power-of-two alignments (e.g. 3, 7, 100) that previously
 *        corrupted `(pos + align - 1) & ~(align - 1)` and could round backwards.
 *      - Guarantees `pos <= data_off <= file_size` and `(data_off % align) == 0`.
 *   4. Safetensors index shard filename sanitization (`kont_st_shard_filename_safe`):
 *      - Rejects path-traversal sequences (`..`, `/`, `\`, leading `.`).
 *   5. 3D GGUF tensor shape multiplication overflow guard (`dims[1] * dims[2] == rows`).
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --pointer-check --unwind 40 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_ST_HDR_ADD_WRAP MUTANT_GGUF_CURSOR_ADD_WRAP MUTANT_GGUF_NONPOW2_ALIGN MUTANT_ST_ALLOW_PATH_TRAVERSAL
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);

static int model_st_hdr_valid(uint64_t file_size, uint64_t hdr_len, uint64_t max_hdr) {
    if (file_size < 16u || hdr_len == 0u) return 0;
#ifdef MUTANT_ST_HDR_ADD_WRAP
    (void)max_hdr;
    /* Buggy legacy check: 8u + hdr_len wraps mod 2^64 when hdr_len >= UINT64_MAX - 7 */
    if (8u + hdr_len > file_size) return 0;
    return 1;
#else
    if (hdr_len > max_hdr || hdr_len > file_size - 8u) return 0;
    return 1;
#endif
}

static int model_gguf_cursor_advance(uint64_t pos, uint64_t size, uint64_t step, uint64_t *next_pos) {
    if (pos > size) return 0;
#ifdef MUTANT_GGUF_CURSOR_ADD_WRAP
    /* Buggy legacy check: pos + step wraps mod 2^64 */
    if (pos + step > size) return 0;
    *next_pos = pos + step;
    return 1;
#else
    if (step > size - pos) return 0;
    *next_pos = pos + step;
    return 1;
#endif
}

static int model_gguf_align_up(uint64_t pos, uint64_t alignment, uint64_t file_size, uint64_t *out) {
#ifdef MUTANT_GGUF_NONPOW2_ALIGN
    if (alignment == 0u || alignment > 4096u) return 0;
#else
    if (alignment == 0u || alignment > 4096u || (alignment & (alignment - 1u)) != 0u) return 0;
#endif
    uint64_t rem = alignment - 1u;
    if (pos > UINT64_MAX - rem) return 0;
    uint64_t aligned = (pos + rem) & ~rem;
    if (aligned > file_size) return 0;
    *out = aligned;
    return 1;
}

static int model_shard_name_safe(const char *s, size_t n) {
#ifdef MUTANT_ST_ALLOW_PATH_TRAVERSAL
    (void)s;
    return (n > 0u && n < 250u) ? 1 : 0;
#else
    if (!s || n == 0u || n >= 250u || s[0] == '.') return 0;
    for (size_t i = 0u; i < n; ++i) {
        if (s[i] == '/' || s[i] == '\\') return 0;
        if (s[i] == '.' && i + 1u < n && s[i + 1u] == '.') return 0;
    }
    return 1;
#endif
}

static int model_gguf_dim3_match(uint64_t d0, uint64_t d1, uint64_t d2,
                                 uint32_t cols, uint32_t rows) {
    if (d0 != (uint64_t)cols) return 0;
    if (d1 == 0u || d2 == 0u || d1 > (uint64_t)rows || d2 > (uint64_t)rows) return 0;
    return (d1 * d2 == (uint64_t)rows) ? 1 : 0;
}

int main(void) {
    /* 1. Safetensors header wraparound resistance */
    {
        uint64_t fsz = nondet_u64();
        uint64_t hlen = nondet_u64();
        __CPROVER_assume(fsz >= 16u && fsz <= 1048576u);
        if (model_st_hdr_valid(fsz, hlen, 100ULL * 1024ULL * 1024ULL)) {
            assert(hlen >= 1u);
            assert(hlen <= fsz - 8u);
            assert(8u + hlen <= fsz);
            assert(8u + hlen > hlen);
        }
        /* Crafted wraparound payload MUST be rejected */
        assert(model_st_hdr_valid(1024u, UINT64_MAX - 5u, 100ULL * 1024ULL * 1024ULL) == 0);
    }

    /* 2. GGUF cursor advance overflow freedom */
    {
        uint64_t fsz = nondet_u64();
        uint64_t pos = nondet_u64();
        uint64_t step = nondet_u64();
        __CPROVER_assume(fsz <= 1048576u && pos <= fsz);
        uint64_t nxt = 0u;
        if (model_gguf_cursor_advance(pos, fsz, step, &nxt)) {
            assert(nxt >= pos);
            assert(nxt <= fsz);
            assert(nxt - pos == step);
        }
        /* Crafted wraparound step MUST be rejected */
        assert(model_gguf_cursor_advance(64u, 1024u, UINT64_MAX - 10u, &nxt) == 0);
    }

    /* 3. GGUF power-of-two alignment monotonicity & divisibility */
    {
        uint64_t pos = nondet_u64();
        uint64_t align = nondet_u64();
        uint64_t fsz = nondet_u64();
        __CPROVER_assume(fsz <= 65536u && pos <= fsz && align <= 4096u);
        uint64_t off = 0u;
        if (model_gguf_align_up(pos, align, fsz, &off)) {
            assert((align & (align - 1u)) == 0u);
            assert(off >= pos);
            assert(off <= fsz);
            assert((off & (align - 1u)) == 0u);
            assert(off - pos < align);
        }
        /* Non-power-of-two alignment MUST be rejected */
        assert(model_gguf_align_up(17u, 3u, 4096u, &off) == 0);
        assert(model_gguf_align_up(17u, 7u, 4096u, &off) == 0);
    }

    /* 4. Safetensors index shard path traversal rejection */
    {
        const char bad1[] = "../secret.safetensors";
        const char bad2[] = "sub/model.safetensors";
        const char good[] = "model-00001-of-00002.safetensors";
        assert(model_shard_name_safe(bad1, sizeof(bad1) - 1u) == 0);
        assert(model_shard_name_safe(bad2, sizeof(bad2) - 1u) == 0);
        assert(model_shard_name_safe(good, sizeof(good) - 1u) == 1);
    }

    /* 5. GGUF 3D dimension multiplication overflow freedom */
    {
        uint64_t d1 = nondet_u64();
        uint64_t d2 = nondet_u64();
        uint32_t rows = nondet_u32();
        __CPROVER_assume(rows > 0u && rows <= 65536u);
        if (model_gguf_dim3_match(128u, d1, d2, 128u, rows)) {
            assert(d1 >= 1u && d1 <= (uint64_t)rows);
            assert(d2 >= 1u && d2 <= (uint64_t)rows);
            assert(d1 * d2 == (uint64_t)rows);
        }
    }

    return 0;
}
