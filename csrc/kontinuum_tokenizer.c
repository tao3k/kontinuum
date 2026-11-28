/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Kontinuum Audited Native C11 Byte-Level BPE Tokenizer (HuggingFace tokenizer.json).
 * Zero Python, zero Rust `tokenizers` crate: parses Qwen2.5 / GPT-2 / Llama-3
 * `tokenizer.json` directly into O(1) open-addressing hash tables for sub-millisecond
 * encoding, decoding, and real-vocabulary 151,936-token bitset contract filtering.
 */

#include "kontinuum_internal.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define TOK_HASH_EMPTY 0xFFFFFFFFu

typedef struct {
    char    *key;      /* ByteLevel-encoded token string (owned in arena) */
    uint32_t key_len;
    uint32_t id;
} tok_vocab_slot_t;

typedef struct {
    uint64_t pair_key; /* ((uint64_t)id_a << 32) | id_b */
    uint32_t rank;
    uint32_t merged_id;
} tok_merge_slot_t;

typedef struct {
    char    *content;
    uint32_t len;
    int32_t  id;
} tok_special_t;

struct kont_tokenizer {
    uint32_t          vocab_cap;     /* max_id + 1 */
    uint32_t          num_tokens;
    int32_t           eos_id;

    /* Arena storing decoded UTF-8 strings and ByteLevel strings */
    char             *str_arena;
    size_t            str_arena_used;
    size_t            str_arena_cap;

    /* id -> decoded raw UTF-8 piece (NUL-terminated) */
    char            **id_to_utf8;
    uint32_t         *id_to_utf8_len;

    /* ByteLevel string -> token id hash table */
    tok_vocab_slot_t *vocab_ht;
    uint32_t          vocab_ht_mask;

    /* (id_a, id_b) -> (rank, merged_id) hash table */
    tok_merge_slot_t *merge_ht;
    uint32_t          merge_ht_mask;

    /* Added / special tokens (matched verbatim before pre-tokenization) */
    tok_special_t    *specials;
    uint32_t          num_specials;

    /* GPT-2 / Qwen2.5 ByteLevel codec tables */
    char              byte_to_utf8[256][4];
    uint8_t           byte_to_utf8_len[256];
    int16_t           cp_to_byte[512]; /* Unicode codepoint (0..511) -> raw byte or -1 */

    /* Reusable scratch encode output buffer for Scheme FFI convenience */
    int32_t          *ffi_buf;
    int32_t           ffi_buf_cap;
    int32_t           ffi_buf_len;
};

static uint64_t fnv1a_bytes(const char *s, size_t len) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < len; ++i) {
        h ^= (uint64_t)(unsigned char)s[i];
        h *= 1099511628211ULL;
    }
    return h ? h : 1ULL;
}

static uint64_t hash_u64(uint64_t x) {
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33;
    x *= 0xc4ceb9fe1a85ec53ULL;
    x ^= x >> 33;
    return x ? x : 1ULL;
}

static uint32_t encode_utf8_cp(uint32_t cp, char out[4]) {
    if (cp < 0x80u) {
        out[0] = (char)cp;
        return 1u;
    } else if (cp < 0x800u) {
        out[0] = (char)(0xC0u | (cp >> 6));
        out[1] = (char)(0x80u | (cp & 0x3Fu));
        return 2u;
    } else if (cp < 0x10000u) {
        out[0] = (char)(0xE0u | (cp >> 12));
        out[1] = (char)(0x80u | ((cp >> 6) & 0x3Fu));
        out[2] = (char)(0x80u | (cp & 0x3Fu));
        return 3u;
    } else {
        out[0] = (char)(0xF0u | (cp >> 18));
        out[1] = (char)(0x80u | ((cp >> 12) & 0x3Fu));
        out[2] = (char)(0x80u | ((cp >> 6) & 0x3Fu));
        out[3] = (char)(0x80u | (cp & 0x3Fu));
        return 4u;
    }
}

static uint32_t decode_utf8_cp(const char *s, size_t len, size_t *consumed) {
    unsigned char c0 = (unsigned char)s[0];
    if (c0 < 0x80u) { *consumed = 1; return c0; }
    if ((c0 & 0xE0u) == 0xC0u && len >= 2) {
        *consumed = 2;
        return ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)((unsigned char)s[1] & 0x3Fu);
    }
    if ((c0 & 0xF0u) == 0xE0u && len >= 3) {
        *consumed = 3;
        return ((uint32_t)(c0 & 0x0Fu) << 12) |
               ((uint32_t)((unsigned char)s[1] & 0x3Fu) << 6) |
               (uint32_t)((unsigned char)s[2] & 0x3Fu);
    }
    if ((c0 & 0xF8u) == 0xF0u && len >= 4) {
        *consumed = 4;
        return ((uint32_t)(c0 & 0x07u) << 18) |
               ((uint32_t)((unsigned char)s[1] & 0x3Fu) << 12) |
               ((uint32_t)((unsigned char)s[2] & 0x3Fu) << 6) |
               (uint32_t)((unsigned char)s[3] & 0x3Fu);
    }
    *consumed = 1;
    return c0;
}

static void init_byte_level_tables(kont_tokenizer_t *t) {
    for (int i = 0; i < 512; ++i) t->cp_to_byte[i] = -1;
    int is_direct[256];
    memset(is_direct, 0, sizeof(is_direct));
    for (int b = 33; b <= 126; ++b) is_direct[b] = 1;
    for (int b = 161; b <= 172; ++b) is_direct[b] = 1;
    for (int b = 174; b <= 255; ++b) is_direct[b] = 1;
    uint32_t extra = 256u;
    for (int b = 0; b < 256; ++b) {
        uint32_t cp = is_direct[b] ? (uint32_t)b : extra++;
        t->cp_to_byte[cp] = (int16_t)b;
        t->byte_to_utf8_len[b] = (uint8_t)encode_utf8_cp(cp, t->byte_to_utf8[b]);
    }
}

static char *arena_strdup_n(kont_tokenizer_t *t, const char *s, size_t len) {
    if (t->str_arena_used + len + 1u > t->str_arena_cap) return NULL;
    char *dst = t->str_arena + t->str_arena_used;
    memcpy(dst, s, len);
    dst[len] = '\0';
    t->str_arena_used += len + 1u;
    return dst;
}

static void vocab_ht_put(kont_tokenizer_t *t, char *key, uint32_t key_len, uint32_t id) {
    uint32_t idx = (uint32_t)fnv1a_bytes(key, key_len) & t->vocab_ht_mask;
    while (t->vocab_ht[idx].key != NULL) {
        if (t->vocab_ht[idx].key_len == key_len &&
            memcmp(t->vocab_ht[idx].key, key, key_len) == 0) {
            t->vocab_ht[idx].id = id;
            return;
        }
        idx = (idx + 1u) & t->vocab_ht_mask;
    }
    t->vocab_ht[idx].key = key;
    t->vocab_ht[idx].key_len = key_len;
    t->vocab_ht[idx].id = id;
}

static int32_t vocab_ht_get(const kont_tokenizer_t *t, const char *key, uint32_t key_len) {
    uint32_t idx = (uint32_t)fnv1a_bytes(key, key_len) & t->vocab_ht_mask;
    while (t->vocab_ht[idx].key != NULL) {
        if (t->vocab_ht[idx].key_len == key_len &&
            memcmp(t->vocab_ht[idx].key, key, key_len) == 0) {
            return (int32_t)t->vocab_ht[idx].id;
        }
        idx = (idx + 1u) & t->vocab_ht_mask;
    }
    return -1;
}

static void merge_ht_put(kont_tokenizer_t *t, uint32_t a, uint32_t b, uint32_t rank, uint32_t merged_id) {
    uint64_t pk = ((uint64_t)a << 32) | (uint64_t)b;
    uint32_t idx = (uint32_t)hash_u64(pk) & t->merge_ht_mask;
    while (t->merge_ht[idx].rank != TOK_HASH_EMPTY) {
        if (t->merge_ht[idx].pair_key == pk) return;
        idx = (idx + 1u) & t->merge_ht_mask;
    }
    t->merge_ht[idx].pair_key = pk;
    t->merge_ht[idx].rank = rank;
    t->merge_ht[idx].merged_id = merged_id;
}

static int merge_ht_get(const kont_tokenizer_t *t, uint32_t a, uint32_t b, uint32_t *rank_out, uint32_t *merged_out) {
    uint64_t pk = ((uint64_t)a << 32) | (uint64_t)b;
    uint32_t idx = (uint32_t)hash_u64(pk) & t->merge_ht_mask;
    while (t->merge_ht[idx].rank != TOK_HASH_EMPTY) {
        if (t->merge_ht[idx].pair_key == pk) {
            *rank_out = t->merge_ht[idx].rank;
            *merged_out = t->merge_ht[idx].merged_id;
            return 1;
        }
        idx = (idx + 1u) & t->merge_ht_mask;
    }
    return 0;
}

/* Decode ByteLevel unicode string back to raw UTF-8 bytes */
static size_t decode_byte_level_str(const kont_tokenizer_t *t, const char *src, size_t len,
                                    char *dst, size_t dst_cap) {
    size_t i = 0, o = 0;
    while (i < len && o + 4u < dst_cap) {
        size_t adv = 0;
        uint32_t cp = decode_utf8_cp(src + i, len - i, &adv);
        if (cp < 512u && t->cp_to_byte[cp] >= 0) {
            dst[o++] = (char)(unsigned char)t->cp_to_byte[cp];
        } else {
            if (o + adv < dst_cap) {
                memcpy(dst + o, src + i, adv);
                o += adv;
            }
        }
        i += adv;
    }
    dst[o] = '\0';
    return o;
}

/* Minimal JSON string parser (handles \", \\, \/, \b, \f, \n, \r, \t, \uXXXX + surrogate pairs) */
static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

static const char *parse_json_string(const char *p, const char *end,
                                     char *out, size_t out_cap, size_t *out_len) {
    if (p >= end || *p != '"') return NULL;
    ++p;
    size_t n = 0;
    while (p < end && *p != '"') {
        if (*p == '\\') {
            ++p;
            if (p >= end) return NULL;
            char c = *p++;
            if (c == '"' || c == '\\' || c == '/') {
                if (n + 1u < out_cap) out[n++] = c;
            } else if (c == 'b') { if (n + 1u < out_cap) out[n++] = '\b'; }
            else if (c == 'f')   { if (n + 1u < out_cap) out[n++] = '\f'; }
            else if (c == 'n')   { if (n + 1u < out_cap) out[n++] = '\n'; }
            else if (c == 'r')   { if (n + 1u < out_cap) out[n++] = '\r'; }
            else if (c == 't')   { if (n + 1u < out_cap) out[n++] = '\t'; }
            else if (c == 'u' && p + 4 <= end) {
                int h0 = hex_val(p[0]), h1 = hex_val(p[1]), h2 = hex_val(p[2]), h3 = hex_val(p[3]);
                if (h0 < 0 || h1 < 0 || h2 < 0 || h3 < 0) return NULL;
                uint32_t cp = (uint32_t)((h0 << 12) | (h1 << 8) | (h2 << 4) | h3);
                p += 4;
                /* Surrogate pair */
                if (cp >= 0xD800u && cp <= 0xDBFFu && p + 6 <= end && p[0] == '\\' && p[1] == 'u') {
                    int l0 = hex_val(p[2]), l1 = hex_val(p[3]), l2 = hex_val(p[4]), l3 = hex_val(p[5]);
                    if (l0 >= 0 && l1 >= 0 && l2 >= 0 && l3 >= 0) {
                        uint32_t lo = (uint32_t)((l0 << 12) | (l1 << 8) | (l2 << 4) | l3);
                        if (lo >= 0xDC00u && lo <= 0xDFFFu) {
                            cp = 0x10000u + (((cp - 0xD800u) << 10) | (lo - 0xDC00u));
                            p += 6;
                        }
                    }
                }
                char ubuf[4];
                uint32_t ul = encode_utf8_cp(cp, ubuf);
                if (n + ul < out_cap) {
                    memcpy(out + n, ubuf, ul);
                    n += ul;
                }
            }
        } else {
            if (n + 1u < out_cap) out[n++] = *p;
            ++p;
        }
    }
    if (p >= end || *p != '"') return NULL;
    out[n] = '\0';
    *out_len = n;
    return p + 1;
}

static const char *skip_ws(const char *p, const char *end) {
    while (p < end && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) ++p;
    return p;
}

kont_tokenizer_t *kont_tok_load(const char *tokenizer_json_path) {
    if (!tokenizer_json_path) return NULL;
    FILE *fp = fopen(tokenizer_json_path, "rb");
    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    long fsz = ftell(fp);
    if (fsz <= 0) { fclose(fp); return NULL; }
    rewind(fp);
    char *buf = (char *)malloc((size_t)fsz + 1u);
    if (!buf) { fclose(fp); return NULL; }
    if (fread(buf, 1, (size_t)fsz, fp) != (size_t)fsz) { free(buf); fclose(fp); return NULL; }
    fclose(fp);
    buf[fsz] = '\0';
    const char *end = buf + (size_t)fsz;

    kont_tokenizer_t *t = (kont_tokenizer_t *)calloc(1, sizeof(kont_tokenizer_t));
    if (!t) { free(buf); return NULL; }
    init_byte_level_tables(t);
    t->eos_id = 151645;
    t->vocab_cap = 262144u;
    t->str_arena_cap = 24u * 1024u * 1024u;
    t->str_arena = (char *)malloc(t->str_arena_cap);
    t->id_to_utf8 = (char **)calloc(t->vocab_cap, sizeof(char *));
    t->id_to_utf8_len = (uint32_t *)calloc(t->vocab_cap, sizeof(uint32_t));
    t->vocab_ht_mask = (1u << 19) - 1u; /* 524,288 slots */
    t->vocab_ht = (tok_vocab_slot_t *)calloc((size_t)t->vocab_ht_mask + 1u, sizeof(tok_vocab_slot_t));
    t->merge_ht_mask = (1u << 19) - 1u; /* 524,288 slots */
    t->merge_ht = (tok_merge_slot_t *)malloc(((size_t)t->merge_ht_mask + 1u) * sizeof(tok_merge_slot_t));
    t->specials = (tok_special_t *)calloc(256, sizeof(tok_special_t));
    t->ffi_buf_cap = 8192;
    t->ffi_buf = (int32_t *)malloc((size_t)t->ffi_buf_cap * sizeof(int32_t));

    if (!t->str_arena || !t->id_to_utf8 || !t->id_to_utf8_len ||
        !t->vocab_ht || !t->merge_ht || !t->specials || !t->ffi_buf) {
        free(buf);
        kont_tok_destroy(t);
        return NULL;
    }
    for (uint32_t i = 0; i <= t->merge_ht_mask; ++i) t->merge_ht[i].rank = TOK_HASH_EMPTY;

    char tmp[4096], raw[4096];
    uint32_t max_id = 0;

    /* 1. Parse `added_tokens` array */
    const char *at = strstr(buf, "\"added_tokens\"");
    if (at) {
        const char *p = strchr(at, '[');
        if (p) {
            ++p;
            while (p < end) {
                p = skip_ws(p, end);
                if (p >= end || *p == ']') break;
                if (*p == ',') { ++p; continue; }
                if (*p != '{') break;
                const char *obj_end = strchr(p, '}');
                if (!obj_end) break;
                const char *idp = strstr(p, "\"id\"");
                const char *cp  = strstr(p, "\"content\"");
                if (idp && idp < obj_end && cp && cp < obj_end) {
                    const char *colon = strchr(idp, ':');
                    int32_t id = colon ? (int32_t)strtol(colon + 1, NULL, 10) : -1;
                    const char *q = strchr(cp + 9, '"');
                    size_t clen = 0;
                    if (q && q < obj_end && parse_json_string(q, obj_end, tmp, sizeof(tmp), &clen)) {
                        if (id >= 0 && (uint32_t)id < t->vocab_cap && t->num_specials < 256u) {
                            char *stored = arena_strdup_n(t, tmp, clen);
                            if (stored) {
                                t->specials[t->num_specials].content = stored;
                                t->specials[t->num_specials].len = (uint32_t)clen;
                                t->specials[t->num_specials].id = id;
                                t->num_specials++;
                                t->id_to_utf8[id] = stored;
                                t->id_to_utf8_len[id] = (uint32_t)clen;
                                if ((uint32_t)id > max_id) max_id = (uint32_t)id;
                                if (strcmp(stored, "<|im_end|>") == 0) t->eos_id = id;
                            }
                        }
                    }
                }
                p = obj_end + 1;
            }
        }
    }

    /* 2. Parse `model.vocab` object */
    const char *mp = strstr(buf, "\"model\"");
    const char *vp = mp ? strstr(mp, "\"vocab\"") : strstr(buf, "\"vocab\"");
    if (!vp) { free(buf); kont_tok_destroy(t); return NULL; }
    const char *p = strchr(vp, '{');
    if (!p) { free(buf); kont_tok_destroy(t); return NULL; }
    ++p;
    while (p < end) {
        p = skip_ws(p, end);
        if (p >= end || *p == '}') { if (p < end) ++p; break; }
        if (*p == ',') { ++p; continue; }
        size_t klen = 0;
        p = parse_json_string(p, end, tmp, sizeof(tmp), &klen);
        if (!p) break;
        p = skip_ws(p, end);
        if (p >= end || *p != ':') break;
        ++p;
        p = skip_ws(p, end);
        char *num_end = NULL;
        long id_l = strtol(p, &num_end, 10);
        if (!num_end || num_end == p) break;
        p = num_end;
        if (id_l >= 0 && (uint32_t)id_l < t->vocab_cap) {
            uint32_t id = (uint32_t)id_l;
            char *bl_key = arena_strdup_n(t, tmp, klen);
            size_t rlen = decode_byte_level_str(t, tmp, klen, raw, sizeof(raw));
            char *utf8_val = arena_strdup_n(t, raw, rlen);
            if (bl_key && utf8_val) {
                vocab_ht_put(t, bl_key, (uint32_t)klen, id);
                t->id_to_utf8[id] = utf8_val;
                t->id_to_utf8_len[id] = (uint32_t)rlen;
                if (id > max_id) max_id = id;
            }
        }
    }

    /* 3. Parse `model.merges` array (supports both `"a b"` and `["a", "b"]` formats) */
    const char *mgp = strstr(p, "\"merges\"");
    if (mgp) {
        p = strchr(mgp, '[');
        if (p) {
            ++p;
            uint32_t rank = 0;
            char part_a[2048], part_b[2048], joined[4096];
            while (p < end) {
                p = skip_ws(p, end);
                if (p >= end || *p == ']') break;
                if (*p == ',') { ++p; continue; }
                size_t alen = 0, blen = 0;
                if (*p == '"') {
                    size_t mlen = 0;
                    p = parse_json_string(p, end, tmp, sizeof(tmp), &mlen);
                    if (!p) break;
                    char *sp = (char *)memchr(tmp, ' ', mlen);
                    if (!sp) { rank++; continue; }
                    alen = (size_t)(sp - tmp);
                    blen = mlen - alen - 1u;
                    if (alen >= sizeof(part_a) || blen >= sizeof(part_b)) { rank++; continue; }
                    memcpy(part_a, tmp, alen); part_a[alen] = '\0';
                    memcpy(part_b, sp + 1, blen); part_b[blen] = '\0';
                } else if (*p == '[') {
                    ++p;
                    p = skip_ws(p, end);
                    p = parse_json_string(p, end, part_a, sizeof(part_a), &alen);
                    if (!p) break;
                    p = skip_ws(p, end);
                    if (p < end && *p == ',') ++p;
                    p = skip_ws(p, end);
                    p = parse_json_string(p, end, part_b, sizeof(part_b), &blen);
                    if (!p) break;
                    p = skip_ws(p, end);
                    if (p < end && *p == ']') ++p;
                } else {
                    break;
                }
                int32_t id_a = vocab_ht_get(t, part_a, (uint32_t)alen);
                int32_t id_b = vocab_ht_get(t, part_b, (uint32_t)blen);
                if (id_a >= 0 && id_b >= 0 && alen + blen < sizeof(joined)) {
                    memcpy(joined, part_a, alen);
                    memcpy(joined + alen, part_b, blen);
                    int32_t id_m = vocab_ht_get(t, joined, (uint32_t)(alen + blen));
                    if (id_m >= 0) {
                        merge_ht_put(t, (uint32_t)id_a, (uint32_t)id_b, rank, (uint32_t)id_m);
                    }
                }
                rank++;
            }
        }
    }

    t->num_tokens = max_id + 1u;
    free(buf);
    return t;
}

void kont_tok_destroy(kont_tokenizer_t *t) {
    if (!t) return;
    free(t->str_arena);
    free(t->id_to_utf8);
    free(t->id_to_utf8_len);
    free(t->vocab_ht);
    free(t->merge_ht);
    free(t->specials);
    free(t->ffi_buf);
    free(t);
}

uint32_t kont_tok_vocab_size(const kont_tokenizer_t *t) {
    return t ? t->num_tokens : 0u;
}

int32_t kont_tok_eos_id(const kont_tokenizer_t *t) {
    return t ? t->eos_id : -1;
}

const char *kont_tok_decode_piece(const kont_tokenizer_t *t, int32_t token_id) {
    if (!t || token_id < 0 || (uint32_t)token_id >= t->vocab_cap) return "";
    return t->id_to_utf8[token_id] ? t->id_to_utf8[token_id] : "";
}

/* Classify UTF-8 codepoint for Qwen2.5 pre-tokenizer */
static int is_qwen_letter(uint32_t cp) {
    if ((cp >= 'A' && cp <= 'Z') || (cp >= 'a' && cp <= 'z')) return 1;
    if (cp >= 0xC0u && cp != 0xD7u && cp != 0xF7u &&
        !(cp >= 0x2000u && cp <= 0x206Fu) &&
        !(cp >= 0x3000u && cp <= 0x303Fu) &&
        !(cp >= 0xFF00u && cp <= 0xFF0Fu) &&
        !(cp >= 0xFF1Au && cp <= 0xFF20u)) {
        return 1;
    }
    return 0;
}

static int is_qwen_digit(uint32_t cp) {
    return (cp >= '0' && cp <= '9');
}

static int is_qwen_space(uint32_t cp) {
    return (cp == ' ' || cp == '\t' || cp == '\n' || cp == '\r' || cp == '\v' || cp == '\f');
}

/* Encode one pre-tokenized UTF-8 chunk via ByteLevel BPE merges */
static int32_t bpe_encode_chunk(const kont_tokenizer_t *t, const char *chunk, size_t len,
                                int32_t *out_ids, int32_t max_ids) {
    if (len == 0) return 0;
    uint32_t cap = (uint32_t)len + 4u;
    int32_t stack_ids[256];
    int32_t *ids = (cap <= 256u) ? stack_ids : (int32_t *)malloc(cap * sizeof(int32_t));
    if (!ids) return 0;

    uint32_t n = 0;
    for (size_t i = 0; i < len; ++i) {
        unsigned char b = (unsigned char)chunk[i];
        int32_t id = vocab_ht_get(t, t->byte_to_utf8[b], t->byte_to_utf8_len[b]);
        if (id >= 0) ids[n++] = id;
    }

    /* Greedy lowest-rank BPE merge loop */
    while (n >= 2u) {
        uint32_t best_rank = TOK_HASH_EMPTY;
        uint32_t best_merged = 0;
        uint32_t best_pos = 0;
        for (uint32_t i = 0; i + 1u < n; ++i) {
            uint32_t r = 0, m = 0;
            if (merge_ht_get(t, (uint32_t)ids[i], (uint32_t)ids[i + 1u], &r, &m)) {
                if (r < best_rank) {
                    best_rank = r;
                    best_merged = m;
                    best_pos = i;
                }
            }
        }
        if (best_rank == TOK_HASH_EMPTY) break;
        ids[best_pos] = (int32_t)best_merged;
        for (uint32_t j = best_pos + 1u; j + 1u < n; ++j) {
            ids[j] = ids[j + 1u];
        }
        n--;
    }

    int32_t emitted = (int32_t)n;
    if (emitted > max_ids) emitted = max_ids;
    for (int32_t i = 0; i < emitted; ++i) out_ids[i] = ids[i];
    if (ids != stack_ids) free(ids);
    return emitted;
}

static size_t match_contraction(const char *s, size_t rem) {
    if (rem < 2 || s[0] != '\'') return 0;
    char c1 = (char)tolower((unsigned char)s[1]);
    if (c1 == 's' || c1 == 't' || c1 == 'm' || c1 == 'd') return 2;
    if (rem >= 3) {
        char c2 = (char)tolower((unsigned char)s[2]);
        if ((c1 == 'r' && c2 == 'e') || (c1 == 'v' && c2 == 'e') || (c1 == 'l' && c2 == 'l')) {
            return 3;
        }
    }
    return 0;
}

/* Split plain text (between special tokens) using Qwen2.5 pre-tokenizer rules */
static int32_t encode_plain_span(const kont_tokenizer_t *t, const char *s, size_t len,
                                 int32_t *out_ids, int32_t max_ids) {
    int32_t total = 0;
    size_t i = 0;
    while (i < len && total < max_ids) {
        size_t chunk_len = 0;
        size_t adv = 0;
        uint32_t cp = decode_utf8_cp(s + i, len - i, &adv);

        /* 1. Contractions ('s, 't, 're, 've, 'm, 'll, 'd) */
        size_t cl = match_contraction(s + i, len - i);
        if (cl > 0) {
            chunk_len = cl;
        }
        /* 2. [^\r\n\p{L}\p{N}]?\p{L}+ */
        else if (is_qwen_letter(cp)) {
            size_t j = i + adv;
            while (j < len) {
                size_t a2 = 0;
                uint32_t cp2 = decode_utf8_cp(s + j, len - j, &a2);
                if (!is_qwen_letter(cp2)) break;
                j += a2;
            }
            chunk_len = j - i;
        }
        else if (cp != '\r' && cp != '\n' && !is_qwen_digit(cp) && i + adv < len) {
            size_t a2 = 0;
            uint32_t cp2 = decode_utf8_cp(s + i + adv, len - (i + adv), &a2);
            if (is_qwen_letter(cp2)) {
                size_t j = i + adv + a2;
                while (j < len) {
                    size_t a3 = 0;
                    uint32_t cp3 = decode_utf8_cp(s + j, len - j, &a3);
                    if (!is_qwen_letter(cp3)) break;
                    j += a3;
                }
                chunk_len = j - i;
            }
        }

        /* 3. Single digit \p{N} */
        if (chunk_len == 0 && is_qwen_digit(cp)) {
            chunk_len = adv;
        }

        /* 4.  ?[^\s\p{L}\p{N}]+[\r\n]* */
        if (chunk_len == 0) {
            size_t start_p = i;
            if (cp == ' ' && i + 1u < len) {
                size_t a2 = 0;
                uint32_t cp2 = decode_utf8_cp(s + i + 1u, len - (i + 1u), &a2);
                if (!is_qwen_space(cp2) && !is_qwen_letter(cp2) && !is_qwen_digit(cp2)) {
                    start_p = i + 1u;
                }
            }
            size_t a0 = 0;
            uint32_t cp0 = decode_utf8_cp(s + start_p, len - start_p, &a0);
            if (!is_qwen_space(cp0) && !is_qwen_letter(cp0) && !is_qwen_digit(cp0)) {
                size_t j = start_p + a0;
                while (j < len) {
                    size_t a2 = 0;
                    uint32_t cp2 = decode_utf8_cp(s + j, len - j, &a2);
                    if (is_qwen_space(cp2) || is_qwen_letter(cp2) || is_qwen_digit(cp2)) break;
                    j += a2;
                }
                while (j < len && (s[j] == '\r' || s[j] == '\n')) ++j;
                chunk_len = j - i;
            }
        }

        /* 5/6/7. Whitespace rules: \s*[\r\n]+ | \s+(?!\S) | \s+ */
        if (chunk_len == 0 && is_qwen_space(cp)) {
            size_t j = i;
            size_t last_nl = 0;
            int has_nl = 0;
            while (j < len && is_qwen_space((unsigned char)s[j])) {
                if (s[j] == '\r' || s[j] == '\n') {
                    has_nl = 1;
                    last_nl = j + 1u;
                }
                ++j;
            }
            if (has_nl) {
                chunk_len = last_nl - i;
            } else if (j < len && j - i > 1u) {
                /* Leave final single space to attach to next token */
                chunk_len = (j - i) - 1u;
            } else {
                chunk_len = j - i;
            }
        }

        if (chunk_len == 0) chunk_len = adv;
        total += bpe_encode_chunk(t, s + i, chunk_len, out_ids + total, max_ids - total);
        i += chunk_len;
    }
    return total;
}

int32_t kont_tok_encode(const kont_tokenizer_t *t, const char *text,
                        int32_t *out_ids, int32_t max_ids) {
    if (!t || !text || !out_ids || max_ids <= 0) return 0;
    size_t len = strlen(text);
    int32_t total = 0;
    size_t span_start = 0;
    size_t i = 0;
    while (i < len && total < max_ids) {
        int32_t matched_id = -1;
        uint32_t matched_len = 0;
        if (text[i] == '<') {
            for (uint32_t s = 0; s < t->num_specials; ++s) {
                uint32_t sl = t->specials[s].len;
                if (sl > matched_len && i + sl <= len &&
                    memcmp(text + i, t->specials[s].content, sl) == 0) {
                    matched_len = sl;
                    matched_id = t->specials[s].id;
                }
            }
        }
        if (matched_id >= 0) {
            if (i > span_start) {
                total += encode_plain_span(t, text + span_start, i - span_start,
                                           out_ids + total, max_ids - total);
            }
            if (total < max_ids) out_ids[total++] = matched_id;
            i += matched_len;
            span_start = i;
        } else {
            ++i;
        }
    }
    if (len > span_start && total < max_ids) {
        total += encode_plain_span(t, text + span_start, len - span_start,
                                   out_ids + total, max_ids - total);
    }
    return total;
}

int32_t kont_tok_encode_buf_len(const kont_tokenizer_t *t_const, const char *text) {
    if (!t_const || !text) return 0;
    kont_tokenizer_t *t = (kont_tokenizer_t *)t_const;
    t->ffi_buf_len = kont_tok_encode(t, text, t->ffi_buf, t->ffi_buf_cap);
    return t->ffi_buf_len;
}

int32_t kont_tok_encode_buf_at(const kont_tokenizer_t *t, int32_t idx) {
    if (!t || idx < 0 || idx >= t->ffi_buf_len) return -1;
    return t->ffi_buf[idx];
}

uint32_t kont_tok_filter_bitset_ban_substr(const kont_tokenizer_t *t,
                                           kont_bitset_t *bs,
                                           const char *substr) {
    if (!t || !bs || !substr || substr[0] == '\0') return 0;
    uint32_t banned = 0;
    uint32_t lim = (t->num_tokens < bs->vocab_size) ? t->num_tokens : bs->vocab_size;
    for (uint32_t id = 0; id < lim; ++id) {
        const char *piece = t->id_to_utf8[id];
        if (piece && strstr(piece, substr) != NULL) {
            kont_bitset_ban(bs, id);
            banned++;
        }
    }
    return banned;
}

uint32_t kont_tok_filter_bitset_allow_ascii_sql(const kont_tokenizer_t *t, kont_bitset_t *bs) {
    if (!t || !bs) return 0;
    kont_bitset_clear_all(bs);
    uint32_t allowed = 0;
    uint32_t lim = (t->num_tokens < bs->vocab_size) ? t->num_tokens : bs->vocab_size;
    for (uint32_t id = 0; id < lim; ++id) {
        if ((int32_t)id == t->eos_id) {
            kont_bitset_allow(bs, id);
            allowed++;
            continue;
        }
        const char *piece = t->id_to_utf8[id];
        uint32_t plen = t->id_to_utf8_len[id];
        if (!piece || plen == 0) continue;
        int ok = 1;
        for (uint32_t j = 0; j < plen; ++j) {
            unsigned char c = (unsigned char)piece[j];
            if (!(isalnum(c) || c == ' ' || c == '\n' || c == '_' || c == ',' ||
                  c == '.' || c == ';' || c == '=' || c == '>' || c == '<' ||
                  c == '\'' || c == '(' || c == ')' || c == '*' || c == '-')) {
                ok = 0;
                break;
            }
        }
        if (ok) {
            kont_bitset_allow(bs, id);
            allowed++;
        }
    }
    return allowed;
}
