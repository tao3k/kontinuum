/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lock-Free Stateless Embedded GGUF Tokenizer Plugin (`csrc/tokenizers/gguf_vocab.c`).
 * Reads `tokenizer.ggml.tokens`, `tokenizer.ggml.merges`, `tokenizer.ggml.token_type`,
 * and `tokenizer.ggml.eos_token_id` directly from a `.gguf` container and reuses
 * Kontinuum's immutable lock-free BPE encoder & vocab bitset filters.
 */

#include "bpe_internal.h"
#include "kont_container_bounds.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define KONT_GGUF_TOK_MAGIC 0x46554747u

enum {
    GTOK_UINT8 = 0, GTOK_INT8 = 1, GTOK_UINT16 = 2, GTOK_INT16 = 3,
    GTOK_UINT32 = 4, GTOK_INT32 = 5, GTOK_FLOAT32 = 6, GTOK_BOOL = 7,
    GTOK_STRING = 8, GTOK_ARRAY = 9, GTOK_UINT64 = 10, GTOK_INT64 = 11,
    GTOK_FLOAT64 = 12
};

typedef struct {
    const uint8_t *base;
    size_t         size;
    size_t         pos;
} gtok_cur_t;

static int gt_rd(gtok_cur_t *c, void *dst, size_t n) {
    if (!c || !kont_gguf_cursor_can_advance(c->pos, c->size, (uint64_t)n)) return 0;
    if (n > 0u) memcpy(dst, c->base + c->pos, n);
    c->pos += n;
    return 1;
}

static size_t gt_scalar_sz(uint32_t t) {
    switch (t) {
        case GTOK_UINT8: case GTOK_INT8: case GTOK_BOOL: return 1u;
        case GTOK_UINT16: case GTOK_INT16: return 2u;
        case GTOK_UINT32: case GTOK_INT32: case GTOK_FLOAT32: return 4u;
        case GTOK_UINT64: case GTOK_INT64: case GTOK_FLOAT64: return 8u;
        default: return 0u;
    }
}

static int gt_skip_depth(gtok_cur_t *c, uint32_t t, uint32_t depth) {
    if (depth > KONT_GGUF_MAX_ARRAY_DEPTH) return 0;
    if (t == GTOK_STRING) {
        uint64_t l = 0;
        if (!gt_rd(c, &l, 8u) || !kont_gguf_cursor_can_advance(c->pos, c->size, l)) return 0;
        c->pos += (size_t)l;
        return 1;
    }
    if (t == GTOK_ARRAY) {
        uint32_t et = 0; uint64_t n = 0;
        if (!gt_rd(c, &et, 4u) || !gt_rd(c, &n, 8u)) return 0;
        size_t s = gt_scalar_sz(et);
        if (s > 0u) {
            if (n > (uint64_t)((c->size - c->pos) / s)) return 0;
            c->pos += (size_t)n * s;
            return 1;
        }
        if (n > (uint64_t)(c->size - c->pos)) return 0;
        for (uint64_t i = 0; i < n; ++i) if (!gt_skip_depth(c, et, depth + 1u)) return 0;
        return 1;
    }
    size_t s = gt_scalar_sz(t);
    if (s == 0u || !kont_gguf_cursor_can_advance(c->pos, c->size, (uint64_t)s)) return 0;
    c->pos += s;
    return 1;
}

static int gt_skip(gtok_cur_t *c, uint32_t t) {
    return gt_skip_depth(c, t, 0u);
}

static void gguf_register_special(kont_tokenizer_t *t, uint32_t id) {
    if (!t || id >= t->vocab_cap || t->num_specials >= 256u) return;
    if (!t->id_to_utf8[id] || t->id_to_utf8_len[id] == 0u) return;
    for (uint32_t i = 0u; i < t->num_specials; ++i) {
        if ((uint32_t)t->specials[i].id == id) return;
    }
    t->specials[t->num_specials].content = t->id_to_utf8[id];
    t->specials[t->num_specials].len     = t->id_to_utf8_len[id];
    t->specials[t->num_specials].id      = (int32_t)id;
    kont_bpe_mark_special_first_byte(t, (unsigned char)t->id_to_utf8[id][0]);
    t->num_specials++;
}

static int gguf_looks_like_control_token(const char *s, size_t len) {
    if (!s || len < 3u) return 0;
    if (len >= 4u && s[0] == '<' && s[1] == '|' && s[len - 2u] == '|' && s[len - 1u] == '>') return 1;
    if ((len == 3u && memcmp(s, "<s>", 3u) == 0) ||
        (len == 4u && memcmp(s, "</s>", 4u) == 0)) return 1;
    if ((len == 6u && memcmp(s, "[INST]", 6u) == 0) ||
        (len == 7u && memcmp(s, "[/INST]", 7u) == 0) ||
        (len == 5u && (memcmp(s, "[BOS]", 5u) == 0 || memcmp(s, "[EOS]", 5u) == 0))) return 1;
    return 0;
}

kont_tokenizer_t *kont_tok_load_gguf(const char *gguf_path) {
    if (!gguf_path) return NULL;
    FILE *fp = fopen(gguf_path, "rb");
    if (!fp) return NULL;
    uint32_t magic = 0, version = 0;
    uint64_t tc = 0, kvc = 0;
    if (fread(&magic, 4u, 1u, fp) != 1u || magic != KONT_GGUF_TOK_MAGIC ||
        fread(&version, 4u, 1u, fp) != 1u || (version != 2u && version != 3u) ||
        fread(&tc, 8u, 1u, fp) != 1u || fread(&kvc, 8u, 1u, fp) != 1u ||
        kvc > KONT_GGUF_MAX_KV_COUNT) {
        fclose(fp);
        return NULL;
    }
    /* Read header metadata region (up to 64 MB) for vocab arrays without loading tensor payloads. */
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    long fsz = ftell(fp);
    if (fsz <= 24) { fclose(fp); return NULL; }
    size_t hdr_read = ((size_t)fsz < 64u * 1024u * 1024u) ? (size_t)fsz : (64u * 1024u * 1024u);
    rewind(fp);
    uint8_t *buf = (uint8_t *)malloc(hdr_read);
    if (!buf || fread(buf, 1u, hdr_read, fp) != hdr_read) { free(buf); fclose(fp); return NULL; }
    fclose(fp);

    kont_tokenizer_t *t = kont_bpe_alloc_empty();
    if (!t) { free(buf); return NULL; }

    gtok_cur_t c = { buf, hdr_read, 24u };
    int got_tokens = 0;
    int explicit_eos = 0;
    int fallback_eos_prio = 0;
    int32_t fallback_eos_id = -1;
    char key[160];
    for (uint64_t i = 0; i < kvc; ++i) {
        uint64_t klen = 0; uint32_t vtype = 0;
        if (!gt_rd(&c, &klen, 8u) || !kont_gguf_cursor_can_advance(c.pos, c.size, klen)) break;
        size_t kc = ((size_t)klen < sizeof(key) - 1u) ? (size_t)klen : (sizeof(key) - 1u);
        memcpy(key, c.base + c.pos, kc); key[kc] = '\0';
        c.pos += (size_t)klen;
        if (!gt_rd(&c, &vtype, 4u)) break;

        if (strcmp(key, "tokenizer.ggml.model") == 0 && vtype == GTOK_STRING) {
            uint64_t sl = 0;
            if (!gt_rd(&c, &sl, 8u) || !kont_gguf_cursor_can_advance(c.pos, c.size, sl)) break;
            const char *sp = (const char *)(c.base + c.pos);
            c.pos += (size_t)sl;
            if (!(sl == 4u && memcmp(sp, "gpt2", 4u) == 0)) {
                t->is_spm_utf8 = 1u;
            }
            continue;
        }
        if (strcmp(key, "tokenizer.ggml.eos_token_id") == 0 && (vtype == GTOK_UINT32 || vtype == GTOK_INT32)) {
            uint32_t eid = 0;
            if (!gt_rd(&c, &eid, 4u)) break;
            t->eos_id = (int32_t)eid;
            explicit_eos = 1;
            continue;
        }
        if (strcmp(key, "tokenizer.ggml.tokens") == 0 && vtype == GTOK_ARRAY) {
            uint32_t et = 0; uint64_t cnt = 0;
            if (!gt_rd(&c, &et, 4u) || !gt_rd(&c, &cnt, 8u) || et != GTOK_STRING ||
                cnt > (uint64_t)(c.size - c.pos)) break;
            for (uint64_t id = 0; id < cnt; ++id) {
                uint64_t sl = 0;
                if (!gt_rd(&c, &sl, 8u) || !kont_gguf_cursor_can_advance(c.pos, c.size, sl)) break;
                const char *sp = (const char *)(c.base + c.pos);
                c.pos += (size_t)sl;
                if (id < t->vocab_cap) {
                    kont_bpe_register_token(t, (uint32_t)id, sp, (size_t)sl);
                    if (gguf_looks_like_control_token(sp, (size_t)sl)) {
                        gguf_register_special(t, (uint32_t)id);
                        if ((sl == 10u && memcmp(sp, "<|im_end|>", 10u) == 0) ||
                            (sl == 10u && memcmp(sp, "<|eot_id|>", 10u) == 0)) {
                            fallback_eos_id = (int32_t)id;
                            fallback_eos_prio = 2;
                        } else if (fallback_eos_prio < 1 &&
                                   ((sl == 15u && memcmp(sp, "<|end_of_text|>", 15u) == 0) ||
                                    (sl == 13u && memcmp(sp, "<|endoftext|>", 13u) == 0) ||
                                    (sl == 4u && memcmp(sp, "</s>", 4u) == 0))) {
                            fallback_eos_id = (int32_t)id;
                            fallback_eos_prio = 1;
                        }
                    }
                }
            }
            t->num_tokens = (uint32_t)((cnt < t->vocab_cap) ? cnt : t->vocab_cap);
            got_tokens = 1;
            continue;
        }
        if (strcmp(key, "tokenizer.ggml.token_type") == 0 && vtype == GTOK_ARRAY) {
            uint32_t et = 0; uint64_t cnt = 0;
            if (!gt_rd(&c, &et, 4u) || !gt_rd(&c, &cnt, 8u)) break;
            if (et == GTOK_INT32 || et == GTOK_UINT32) {
                for (uint64_t id = 0; id < cnt; ++id) {
                    uint32_t tt = 0u;
                    if (!gt_rd(&c, &tt, 4u)) break;
                    /* GGML token_type == 3 (CONTROL) and 4 (USER_DEFINED: <think>, </think>, <tool_call>, ...). */
                    if ((tt == 3u || tt == 4u) && id < t->vocab_cap && t->id_to_utf8[id]) {
                        gguf_register_special(t, (uint32_t)id);
                    }
                }
            } else {
                size_t s = gt_scalar_sz(et);
                if (s == 0u || cnt > (c.size - c.pos) / s) break;
                c.pos += (size_t)cnt * s;
            }
            continue;
        }
        if (strcmp(key, "tokenizer.ggml.merges") == 0 && vtype == GTOK_ARRAY) {
            uint32_t et = 0; uint64_t cnt = 0;
            if (!gt_rd(&c, &et, 4u) || !gt_rd(&c, &cnt, 8u) || et != GTOK_STRING ||
                cnt > (uint64_t)(c.size - c.pos)) break;
            for (uint64_t r = 0; r < cnt; ++r) {
                uint64_t sl = 0;
                if (!gt_rd(&c, &sl, 8u) || !kont_gguf_cursor_can_advance(c.pos, c.size, sl)) break;
                const char *sp = (const char *)(c.base + c.pos);
                c.pos += (size_t)sl;
                const char *space = (const char *)memchr(sp, ' ', (size_t)sl);
                if (space) {
                    size_t al = (size_t)(space - sp);
                    size_t bl = (size_t)sl - al - 1u;
                    kont_bpe_register_merge(t, sp, al, space + 1, bl, (uint32_t)r);
                }
            }
            continue;
        }
        if (!gt_skip(&c, vtype)) break;
    }

    if (!explicit_eos && fallback_eos_id >= 0) {
        t->eos_id = fallback_eos_id;
    }
    free(buf);
    if (!got_tokens || t->num_tokens == 0u) {
        kont_tok_destroy(t);
        return NULL;
    }
    return t;
}
