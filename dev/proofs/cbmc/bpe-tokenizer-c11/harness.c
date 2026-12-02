/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC #23: Bounded Model Checking for Lock-Free Stateless Byte-Level BPE
 * Tokenizer Fail-Closed C11 Hardening (ADR-0047).
 *
 * Proves exact memory safety, termination, and fail-closed invariants for:
 *   1. `kont_bpe_decode_utf8_cp` (`csrc/tokenizers/hf_bpe_loader.c`):
 *      - `len == 0` never reads `s[0]` and yields `consumed == 0`.
 *      - `len > 0` guarantees `1 <= consumed <= len`.
 *      - Invalid continuation bytes (`(b & 0xC0) != 0x80`) NEVER consume > 1 byte.
 *   2. `kont_bpe_vocab_ht_get` / `kont_bpe_merge_ht_get` (`csrc/tokenizers/hf_bpe_loader.c`):
 *      - Bounded open-addressing probe loop terminates within `<= mask + 1`
 *        iterations even on a 100%-full table (no infinite hang).
 *   3. `special_first_byte[4]` 256-bit dispatch (`csrc/tokenizers/bpe_internal.h` &
 *      `csrc/tokenizers/hf_bpe_encode.c`) + `gguf_looks_like_control_token`
 *      (`csrc/tokenizers/gguf_vocab.c`):
 *      - Non-`'<'` specials (`[INST]`, `[/INST]`) and 3-byte `"<s>"` are
 *        recognized without silent fragmentation.
 *   4. `bpe_encode_chunk` output clamp & `arena_strdup_n` overflow-free guard:
 *      - `max_ids <= 0 => emitted == 0`, `emitted <= max_ids`, zero OOB writes.
 *      - Subtraction-form capacity guard prevents `size_t` wraparound.
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --pointer-check --unwind 16 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_UTF8_SKIP_CONT_CHECK MUTANT_HT_UNBOUNDED_PROBE MUTANT_SPECIAL_LT_ONLY MUTANT_BPE_SKIP_MAX_IDS_CLAMP
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

extern uint8_t  nondet_u8(void);
extern uint32_t nondet_u32(void);
extern int32_t  nondet_s32(void);
extern size_t   nondet_size(void);

static uint32_t model_decode_utf8_cp(const uint8_t *s, size_t len, size_t *consumed) {
    if (!s || len == 0u) {
        *consumed = 0u;
        return 0u;
    }
    uint8_t c0 = s[0];
    if (c0 < 0x80u) {
        *consumed = 1u;
        return c0;
    }
#ifdef MUTANT_UTF8_SKIP_CONT_CHECK
    if ((c0 & 0xE0u) == 0xC0u && len >= 2u) {
        *consumed = 2u;
        return ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)(s[1] & 0x3Fu);
    }
#else
    if ((c0 & 0xE0u) == 0xC0u && len >= 2u && ((s[1] & 0xC0u) == 0x80u)) {
        *consumed = 2u;
        return ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)(s[1] & 0x3Fu);
    }
#endif
    if ((c0 & 0xF0u) == 0xE0u && len >= 3u &&
        ((s[1] & 0xC0u) == 0x80u) && ((s[2] & 0xC0u) == 0x80u)) {
        *consumed = 3u;
        return ((uint32_t)(c0 & 0x0Fu) << 12) |
               ((uint32_t)(s[1] & 0x3Fu) << 6) |
               (uint32_t)(s[2] & 0x3Fu);
    }
    if ((c0 & 0xF8u) == 0xF0u && len >= 4u &&
        ((s[1] & 0xC0u) == 0x80u) && ((s[2] & 0xC0u) == 0x80u) &&
        ((s[3] & 0xC0u) == 0x80u)) {
        *consumed = 4u;
        return ((uint32_t)(c0 & 0x07u) << 18) |
               ((uint32_t)(s[1] & 0x3Fu) << 12) |
               ((uint32_t)(s[2] & 0x3Fu) << 6) |
               (uint32_t)(s[3] & 0x3Fu);
    }
    *consumed = 1u;
    return c0;
}

static int model_ht_lookup_full(const uint32_t table[8], uint32_t target,
                                uint32_t start_idx, uint32_t *probes_out) {
    uint32_t mask = 7u;
    uint32_t idx = start_idx & mask;
    uint32_t probes = 0u;
#ifdef MUTANT_HT_UNBOUNDED_PROBE
    uint32_t limit = 12u;
#else
    uint32_t limit = mask + 1u;
#endif
    for (uint32_t p = 0u; p < limit; ++p) {
        probes++;
        if (table[idx] == 0u) {
            *probes_out = probes;
            return -1;
        }
        if (table[idx] == target) {
            *probes_out = probes;
            return (int)idx;
        }
        idx = (idx + 1u) & mask;
    }
    *probes_out = probes;
    return -1;
}

static int model_special_dispatch(const uint64_t bitset[4], uint8_t ch) {
#ifdef MUTANT_SPECIAL_LT_ONLY
    (void)bitset;
    return (ch == (uint8_t)'<') ? 1 : 0;
#else
    return (int)((bitset[ch >> 6u] >> (ch & 63u)) & 1ULL);
#endif
}

static int32_t model_bpe_emit(const int32_t *ids, uint32_t n,
                              int32_t *out_ids, int32_t max_ids) {
    if (max_ids <= 0) return 0;
    int32_t emitted = (int32_t)n;
#ifndef MUTANT_BPE_SKIP_MAX_IDS_CLAMP
    if (emitted > max_ids) emitted = max_ids;
#endif
    for (int32_t i = 0; i < emitted; ++i) {
        out_ids[i] = ids[i];
    }
    return emitted;
}

static int model_arena_fits(size_t cap, size_t used, size_t len) {
    if (len >= cap || used > cap - len - 1u) return 0;
    return 1;
}

static int model_gguf_is_control_bos(const char *s, size_t len) {
    if (!s || len < 3u) return 0;
    if (len == 3u && s[0] == '<' && s[1] == 's' && s[2] == '>') return 1;
    if (len >= 4u && s[0] == '<' && s[1] == '|' && s[len - 2u] == '|' && s[len - 1u] == '>') return 1;
    return 0;
}

int main(void) {
    /* 1. UTF-8 decode: empty guard + strict continuation-byte validation */
    {
        size_t consumed = 99u;
        uint32_t cp0 = model_decode_utf8_cp(NULL, 0u, &consumed);
        assert(cp0 == 0u && consumed == 0u);

        uint8_t buf[4] = { nondet_u8(), nondet_u8(), nondet_u8(), nondet_u8() };
        size_t len = nondet_size();
        __CPROVER_assume(len >= 1u && len <= 4u);
        uint32_t cp = model_decode_utf8_cp(buf, len, &consumed);
        (void)cp;
        assert(consumed >= 1u && consumed <= len);
        if (consumed >= 2u) assert((buf[1] & 0xC0u) == 0x80u);
        if (consumed >= 3u) assert((buf[2] & 0xC0u) == 0x80u);
        if (consumed == 4u) assert((buf[3] & 0xC0u) == 0x80u);
    }

    /* 2. Bounded open-addressing probe on a 100%-full table */
    {
        uint32_t full_table[8] = { 10u, 20u, 30u, 40u, 50u, 60u, 70u, 80u };
        uint32_t start = nondet_u32();
        uint32_t probes = 0u;
        int res = model_ht_lookup_full(full_table, 99u, start, &probes);
        assert(res == -1);
        assert(probes <= 8u);
    }

    /* 3. 256-bit special_first_byte matches both '<|im_end|>' and '[INST]' + GGUF "<s>" */
    {
        uint64_t bitset[4] = { 0ULL, 0ULL, 0ULL, 0ULL };
        uint8_t lt = (uint8_t)'<';
        uint8_t lb = (uint8_t)'[';
        bitset[lt >> 6u] |= (1ULL << (lt & 63u));
        bitset[lb >> 6u] |= (1ULL << (lb & 63u));
        assert(model_special_dispatch(bitset, lt) == 1);
        assert(model_special_dispatch(bitset, lb) == 1);
        assert(model_special_dispatch(bitset, (uint8_t)'a') == 0);
        assert(model_gguf_is_control_bos("<s>", 3u) == 1);
        assert(model_gguf_is_control_bos("<|im_end|>", 10u) == 1);
    }

    /* 4. BPE output clamping prevents buffer overflow on small caller buffers */
    {
        int32_t ids[6] = { 1, 2, 3, 4, 5, 6 };
        int32_t out[4] = { 0, 0, 0, 0 };
        uint32_t n = nondet_u32();
        int32_t max_ids = nondet_s32();
        __CPROVER_assume(n <= 6u);
        __CPROVER_assume(max_ids >= -1 && max_ids <= 4);
        int32_t emitted = model_bpe_emit(ids, n, out, max_ids);
        if (max_ids <= 0) {
            assert(emitted == 0);
        } else {
            assert(emitted >= 0 && emitted <= max_ids);
            assert((uint32_t)emitted <= n);
        }
    }

    /* 5. Overflow-safe arena_strdup_n subtraction guard */
    {
        size_t cap = 4096u;
        size_t used = nondet_size();
        size_t len = nondet_size();
        __CPROVER_assume(used <= cap);
        if (model_arena_fits(cap, used, len)) {
            assert(len < cap);
            assert(used + len + 1u <= cap);
        }
    }

    return 0;
}
