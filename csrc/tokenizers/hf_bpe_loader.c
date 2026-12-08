/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lock-free stateless HuggingFace `tokenizer.json` Byte-Level BPE loader,
 * UTF-8 / ByteLevel codec tables, and `kont_tok_ops_t` vtable dispatch.
 */

#include "bpe_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint64_t fnv1a_bytes(const char *s, size_t len) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < len; ++i) {
        h ^= (uint64_t)(unsigned char)s[i];
        h *= 1099511628211ULL;
    }
    return h ? h : 1ULL;
}

static uint64_t hash_u64(uint64_t x) {
    return kont_bpe_hash_u64(x);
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

uint32_t kont_bpe_decode_utf8_cp(const char *s, size_t len, size_t *consumed) {
    size_t dummy = 0u;
    if (!consumed) consumed = &dummy;
    if (!s || len == 0u) {
        *consumed = 0u;
        return 0u;
    }
    unsigned char c0 = (unsigned char)s[0];
    if (c0 < 0x80u) { *consumed = 1u; return c0; }
    if ((c0 & 0xE0u) == 0xC0u && len >= 2u &&
        (((unsigned char)s[1] & 0xC0u) == 0x80u)) {
        *consumed = 2u;
        return ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)((unsigned char)s[1] & 0x3Fu);
    }
    if ((c0 & 0xF0u) == 0xE0u && len >= 3u &&
        (((unsigned char)s[1] & 0xC0u) == 0x80u) &&
        (((unsigned char)s[2] & 0xC0u) == 0x80u)) {
        *consumed = 3u;
        return ((uint32_t)(c0 & 0x0Fu) << 12) |
               ((uint32_t)((unsigned char)s[1] & 0x3Fu) << 6) |
               (uint32_t)((unsigned char)s[2] & 0x3Fu);
    }
    if ((c0 & 0xF8u) == 0xF0u && len >= 4u &&
        (((unsigned char)s[1] & 0xC0u) == 0x80u) &&
        (((unsigned char)s[2] & 0xC0u) == 0x80u) &&
        (((unsigned char)s[3] & 0xC0u) == 0x80u)) {
        *consumed = 4u;
        return ((uint32_t)(c0 & 0x07u) << 18) |
               ((uint32_t)((unsigned char)s[1] & 0x3Fu) << 12) |
               ((uint32_t)((unsigned char)s[2] & 0x3Fu) << 6) |
               (uint32_t)((unsigned char)s[3] & 0x3Fu);
    }
    *consumed = 1u;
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
    if (len >= t->str_arena_cap || t->str_arena_used > t->str_arena_cap - len - 1u) return NULL;
    char *dst = t->str_arena + t->str_arena_used;
    memcpy(dst, s, len);
    dst[len] = '\0';
    t->str_arena_used += len + 1u;
    return dst;
}

static void vocab_ht_put(kont_tokenizer_t *t, char *key, uint32_t key_len, uint32_t id) {
    uint32_t mask = t->vocab_ht_mask;
    uint32_t idx = (uint32_t)fnv1a_bytes(key, key_len) & mask;
    for (uint32_t probe = 0u; probe <= mask; ++probe) {
        if (t->vocab_ht[idx].key == NULL) {
            t->vocab_ht[idx].key = key;
            t->vocab_ht[idx].key_len = key_len;
            t->vocab_ht[idx].id = id;
            return;
        }
        if (t->vocab_ht[idx].key_len == key_len &&
            memcmp(t->vocab_ht[idx].key, key, key_len) == 0) {
            if (!t->is_spm_utf8) t->vocab_ht[idx].id = id;
            return;
        }
        idx = (idx + 1u) & mask;
    }
}

int32_t kont_bpe_vocab_ht_get(const kont_tokenizer_t *t, const char *key, uint32_t key_len) {
    uint32_t mask = t->vocab_ht_mask;
    uint32_t idx = (uint32_t)fnv1a_bytes(key, key_len) & mask;
    for (uint32_t probe = 0u; probe <= mask; ++probe) {
        if (t->vocab_ht[idx].key == NULL) return -1;
        if (t->vocab_ht[idx].key_len == key_len &&
            memcmp(t->vocab_ht[idx].key, key, key_len) == 0) {
            return (int32_t)t->vocab_ht[idx].id;
        }
        idx = (idx + 1u) & mask;
    }
    return -1;
}

static void merge_ht_put(kont_tokenizer_t *t, uint32_t a, uint32_t b, uint32_t rank, uint32_t merged_id) {
    uint64_t pk = ((uint64_t)a << 32) | (uint64_t)b;
    uint32_t mask = t->merge_ht_mask;
    uint32_t idx = (uint32_t)hash_u64(pk) & mask;
    for (uint32_t probe = 0u; probe <= mask; ++probe) {
        if (t->merge_ht[idx].rank == TOK_HASH_EMPTY) {
            t->merge_ht[idx].pair_key = pk;
            t->merge_ht[idx].rank = rank;
            t->merge_ht[idx].merged_id = merged_id;
            return;
        }
        if (t->merge_ht[idx].pair_key == pk) return;
        idx = (idx + 1u) & mask;
    }
}

int kont_bpe_merge_ht_get(const kont_tokenizer_t *t, uint32_t a, uint32_t b,
                          uint32_t *rank_out, uint32_t *merged_out) {
    return kont_bpe_merge_ht_get_inline(t, a, b, rank_out, merged_out);
}

static size_t decode_byte_level_str(const kont_tokenizer_t *t, const char *src, size_t len,
                                    char *dst, size_t dst_cap) {
    size_t i = 0, o = 0;
    while (i < len && o + 4u < dst_cap) {
        size_t adv = 0;
        uint32_t cp = kont_bpe_decode_utf8_cp(src + i, len - i, &adv);
        if (cp < 512u && t->cp_to_byte[cp] >= 0) {
            dst[o++] = (char)(unsigned char)t->cp_to_byte[cp];
        } else if (o + adv < dst_cap) {
            memcpy(dst + o, src + i, adv);
            o += adv;
        }
        i += adv;
    }
    dst[o] = '\0';
    return o;
}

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
            if (c == '"' || c == '\\' || c == '/') { if (n + 1u < out_cap) out[n++] = c; }
            else if (c == 'b') { if (n + 1u < out_cap) out[n++] = '\b'; }
            else if (c == 'f') { if (n + 1u < out_cap) out[n++] = '\f'; }
            else if (c == 'n') { if (n + 1u < out_cap) out[n++] = '\n'; }
            else if (c == 'r') { if (n + 1u < out_cap) out[n++] = '\r'; }
            else if (c == 't') { if (n + 1u < out_cap) out[n++] = '\t'; }
            else if (c == 'u' && p + 4 <= end) {
                int h0 = hex_val(p[0]), h1 = hex_val(p[1]), h2 = hex_val(p[2]), h3 = hex_val(p[3]);
                if (h0 < 0 || h1 < 0 || h2 < 0 || h3 < 0) return NULL;
                uint32_t cp = (uint32_t)((h0 << 12) | (h1 << 8) | (h2 << 4) | h3);
                p += 4;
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
                if (n + ul < out_cap) { memcpy(out + n, ubuf, ul); n += ul; }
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

static void hf_bpe_destroy(kont_tokenizer_t *t) {
    if (!t) return;
    /* Byte-DFA CSR retired into pure Scheme (ADR-0189). */
    free(t->str_arena);
    free(t->id_to_utf8);
    free(t->id_to_utf8_len);
    free(t->vocab_ht);
    free(t->merge_ht);
    free(t->specials);
    free(t);
}

static uint32_t hf_bpe_vocab_size(const kont_tokenizer_t *t) { return t ? t->num_tokens : 0u; }
static int32_t  hf_bpe_eos_id(const kont_tokenizer_t *t)     { return t ? t->eos_id : -1; }

static const char *hf_bpe_decode_piece(const kont_tokenizer_t *t, int32_t token_id) {
    if (!t || token_id < 0 || (uint32_t)token_id >= t->vocab_cap) return "";
    return t->id_to_utf8[token_id] ? t->id_to_utf8[token_id] : "";
}

static const kont_tok_ops_t g_hf_bpe_ops = {
    .name                   = "hf_bpe",
    .encode_into            = kont_hf_bpe_encode_into,
    .decode_piece           = hf_bpe_decode_piece,
    .vocab_size             = hf_bpe_vocab_size,
    .eos_id                 = hf_bpe_eos_id,
    .filter_ban_substr      = kont_hf_bpe_filter_ban_substr,
    .filter_allow_ascii_sql = kont_hf_bpe_filter_allow_ascii_sql,
    .destroy                = hf_bpe_destroy
};

kont_tokenizer_t *kont_bpe_alloc_empty(void) {
    kont_tokenizer_t *t = (kont_tokenizer_t *)calloc(1, sizeof(kont_tokenizer_t));
    if (!t) return NULL;
    t->ops = &g_hf_bpe_ops;
    init_byte_level_tables(t);
    t->eos_id = 151645;
    t->vocab_cap = 262144u;
    t->str_arena_cap = 24u * 1024u * 1024u;
    t->str_arena = (char *)malloc(t->str_arena_cap);
    t->id_to_utf8 = (char **)calloc(t->vocab_cap, sizeof(char *));
    t->id_to_utf8_len = (uint32_t *)calloc(t->vocab_cap, sizeof(uint32_t));
    t->vocab_ht_mask = (1u << 19) - 1u;
    t->vocab_ht = (tok_vocab_slot_t *)calloc((size_t)t->vocab_ht_mask + 1u, sizeof(tok_vocab_slot_t));
    t->merge_ht_mask = (1u << 20) - 1u;
    t->merge_ht = (tok_merge_slot_t *)malloc(((size_t)t->merge_ht_mask + 1u) * sizeof(tok_merge_slot_t));
    t->specials = (tok_special_t *)calloc(256, sizeof(tok_special_t));
    if (!t->str_arena || !t->id_to_utf8 || !t->id_to_utf8_len ||
        !t->vocab_ht || !t->merge_ht || !t->specials) {
        hf_bpe_destroy(t);
        return NULL;
    }
    for (uint32_t i = 0; i <= t->merge_ht_mask; ++i) t->merge_ht[i].rank = TOK_HASH_EMPTY;
    return t;
}

void kont_bpe_register_token(kont_tokenizer_t *t, uint32_t id, const char *tok_str, size_t len) {
    if (!t || !tok_str || id >= t->vocab_cap) return;
    char *bl_key = arena_strdup_n(t, tok_str, len);
    if (!bl_key) return;
    if (t->is_spm_utf8) {
        vocab_ht_put(t, bl_key, (uint32_t)len, id);
        t->id_to_utf8[id] = bl_key;
        t->id_to_utf8_len[id] = (uint32_t)len;
        return;
    }
    char raw[4096];
    size_t rlen = decode_byte_level_str(t, tok_str, len, raw, sizeof(raw));
    char *utf8_val = arena_strdup_n(t, raw, rlen);
    if (utf8_val) {
        vocab_ht_put(t, bl_key, (uint32_t)len, id);
        t->id_to_utf8[id] = utf8_val;
        t->id_to_utf8_len[id] = (uint32_t)rlen;
    }
}

void kont_bpe_register_merge(kont_tokenizer_t *t, const char *a, size_t alen,
                             const char *b, size_t blen, uint32_t rank) {
    char joined[4096];
    if (!t || !a || !b || alen + blen >= sizeof(joined)) return;
    int32_t id_a = kont_bpe_vocab_ht_get(t, a, (uint32_t)alen);
    int32_t id_b = kont_bpe_vocab_ht_get(t, b, (uint32_t)blen);
    if (id_a >= 0 && id_b >= 0) {
        memcpy(joined, a, alen);
        memcpy(joined + alen, b, blen);
        int32_t id_m = kont_bpe_vocab_ht_get(t, joined, (uint32_t)(alen + blen));
        if (id_m >= 0) merge_ht_put(t, (uint32_t)id_a, (uint32_t)id_b, rank, (uint32_t)id_m);
    }
}

kont_tokenizer_t *kont_tok_load(const char *tokenizer_json_path) {
    if (!tokenizer_json_path) return NULL;
    /* Auto-detect embedded GGUF vocabulary when pointed at a `.gguf` container. */
    FILE *fp = fopen(tokenizer_json_path, "rb");
    if (!fp) return NULL;
    uint32_t probe_magic = 0;
    if (fread(&probe_magic, 4u, 1u, fp) == 1u && probe_magic == 0x46554747u) {
        fclose(fp);
        return kont_tok_load_gguf(tokenizer_json_path);
    }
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

    kont_tokenizer_t *t = kont_bpe_alloc_empty();
    if (!t) { free(buf); return NULL; }

    char tmp[4096], raw[4096];
    uint32_t max_id = 0;
    int eos_prio = 0;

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
                                if (clen > 0u) {
                                    kont_bpe_mark_special_first_byte(t, (unsigned char)stored[0]);
                                }
                                t->num_specials++;
                                t->id_to_utf8[id] = stored;
                                t->id_to_utf8_len[id] = (uint32_t)clen;
                                if ((uint32_t)id > max_id) max_id = (uint32_t)id;
                                if (strcmp(stored, "<|im_end|>") == 0 || strcmp(stored, "<|eot_id|>") == 0) {
                                    t->eos_id = id;
                                    eos_prio = 2;
                                } else if (eos_prio < 1 &&
                                           (strcmp(stored, "<|end_of_text|>") == 0 ||
                                            strcmp(stored, "<|endoftext|>") == 0 ||
                                            strcmp(stored, "</s>") == 0)) {
                                    t->eos_id = id;
                                    eos_prio = 1;
                                }
                            }
                        }
                    }
                }
                p = obj_end + 1;
            }
        }
    }

    const char *mp = strstr(buf, "\"model\"");
    const char *vp = mp ? strstr(mp, "\"vocab\"") : strstr(buf, "\"vocab\"");
    if (!vp) { free(buf); hf_bpe_destroy(t); return NULL; }
    const char *p = strchr(vp, '{');
    if (!p) { free(buf); hf_bpe_destroy(t); return NULL; }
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
                int32_t id_a = kont_bpe_vocab_ht_get(t, part_a, (uint32_t)alen);
                int32_t id_b = kont_bpe_vocab_ht_get(t, part_b, (uint32_t)blen);
                if (id_a >= 0 && id_b >= 0 && alen + blen < sizeof(joined)) {
                    memcpy(joined, part_a, alen);
                    memcpy(joined + alen, part_b, blen);
                    int32_t id_m = kont_bpe_vocab_ht_get(t, joined, (uint32_t)(alen + blen));
                    if (id_m >= 0) merge_ht_put(t, (uint32_t)id_a, (uint32_t)id_b, rank, (uint32_t)id_m);
                }
                rank++;
            }
        }
    }

    t->num_tokens = max_id + 1u;
    if (eos_prio == 0 && t->num_tokens > 0u && (uint32_t)t->eos_id >= t->num_tokens) {
        t->eos_id = (int32_t)(t->num_tokens - 1u);
    }
    free(buf);
    return t;
}

void kont_tok_destroy(kont_tokenizer_t *t) {
    if (t && t->ops && t->ops->destroy) t->ops->destroy(t);
}

uint32_t kont_tok_vocab_size(const kont_tokenizer_t *t) {
    return (t && t->ops && t->ops->vocab_size) ? t->ops->vocab_size(t) : 0u;
}

int32_t kont_tok_eos_id(const kont_tokenizer_t *t) {
    return (t && t->ops && t->ops->eos_id) ? t->ops->eos_id(t) : -1;
}

const char *kont_tok_decode_piece(const kont_tokenizer_t *t, int32_t token_id) {
    return (t && t->ops && t->ops->decode_piece) ? t->ops->decode_piece(t, token_id) : "";
}

int32_t kont_tok_special_ids(const kont_tokenizer_t *t, int32_t *out_ids, uint32_t max_ids) {
    if (!t || !t->specials || t->num_specials == 0u) return 0;
    uint32_t n = 0u;
    for (uint32_t i = 0u; i < t->num_specials && n < max_ids; ++i) {
        int32_t sid = t->specials[i].id;
        if (sid >= 0 && sid != t->eos_id) {
            if (out_ids) out_ids[n] = sid;
            n++;
        }
    }
    return (int32_t)n;
}

uint32_t kont_bpe_decode_utf8_cp_packed(const uint8_t *buf, uint32_t len) {
    size_t consumed = 0u;
    uint32_t cp = kont_bpe_decode_utf8_cp((const char *)buf, (size_t)len, &consumed);
    return (cp << 3u) | (uint32_t)(consumed & 7u);
}

static void register_synthetic_special(kont_tokenizer_t *t, uint32_t id, const char *s) {
    size_t slen = strlen(s);
    if (!t || slen == 0u || t->num_specials >= 256u) return;
    char *copy = arena_strdup_n(t, s, slen);
    if (!copy) return;
    t->specials[t->num_specials].content = copy;
    t->specials[t->num_specials].len = (uint32_t)slen;
    t->specials[t->num_specials].id = (int32_t)id;
    t->num_specials++;
    kont_bpe_mark_special_first_byte(t, (unsigned char)s[0]);
    kont_bpe_register_token(t, id, s, slen);
}

kont_tokenizer_t *kont_tok_create_synthetic_bpe(void) {
    kont_tokenizer_t *t = kont_bpe_alloc_empty();
    if (!t) return NULL;
    for (uint32_t b = 0u; b < 256u; ++b) {
        kont_bpe_register_token(t, b, t->byte_to_utf8[b], (size_t)t->byte_to_utf8_len[b]);
    }
    kont_bpe_register_token(t, 256u, "th", 2u);
    kont_bpe_register_token(t, 257u, "the", 3u);
    kont_bpe_register_token(t, 258u, "an", 2u);
    kont_bpe_register_token(t, 259u, "in", 2u);
    kont_bpe_register_merge(t, "t", 1u, "h", 1u, 0u);
    kont_bpe_register_merge(t, "th", 2u, "e", 1u, 1u);
    kont_bpe_register_merge(t, "a", 1u, "n", 1u, 2u);
    kont_bpe_register_merge(t, "i", 1u, "n", 1u, 3u);
    register_synthetic_special(t, 260u, "<|im_end|>");
    register_synthetic_special(t, 261u, "[INST]");
    register_synthetic_special(t, 262u, "[/INST]");
    register_synthetic_special(t, 263u, "<s>");
    register_synthetic_special(t, 264u, "</s>");
    register_synthetic_special(t, 265u, "<|im_start|>");
    register_synthetic_special(t, 266u, "[BOS]");
    register_synthetic_special(t, 267u, "[EOS]");
    t->eos_id = 260;
    t->num_tokens = 268u;
    return t;
}
