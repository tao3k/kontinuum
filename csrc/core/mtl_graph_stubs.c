/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable UTF-8 incremental stream sanitizer (always compiled) plus non-Metal
 * stubs for `kont_mtl_graph.h` so Linux / portable C11 builds link cleanly.
 */
#include "kont_mtl_graph.h"
#include <string.h>

static uint32_t mg_utf8_expected_len(uint8_t b0) {
    if (b0 < 0x80u) return 1u;
    if ((b0 & 0xE0u) == 0xC0u) return (b0 >= 0xC2u) ? 2u : 0u;
    if ((b0 & 0xF0u) == 0xE0u) return 3u;
    if ((b0 & 0xF8u) == 0xF0u) return (b0 <= 0xF4u) ? 4u : 0u;
    return 0u;
}

static int mg_utf8_valid_seq(const uint8_t *s, uint32_t n) {
    if (n == 1u) return s[0] < 0x80u;
    if (n == 2u) return s[0] >= 0xC2u && s[0] <= 0xDFu && (s[1] & 0xC0u) == 0x80u;
    if (n == 3u) {
        if ((s[1] & 0xC0u) != 0x80u || (s[2] & 0xC0u) != 0x80u) return 0;
        if (s[0] == 0xE0u && s[1] < 0xA0u) return 0;
        if (s[0] == 0xEDu && s[1] >= 0xA0u) return 0;
        return 1;
    }
    if (n == 4u) {
        if ((s[1] & 0xC0u) != 0x80u || (s[2] & 0xC0u) != 0x80u || (s[3] & 0xC0u) != 0x80u) return 0;
        if (s[0] == 0xF0u && s[1] < 0x90u) return 0;
        if (s[0] == 0xF4u && s[1] >= 0x90u) return 0;
        return 1;
    }
    return 0;
}

uint32_t kont_utf8_stream_flush(uint8_t pend[8],
                                uint32_t *pend_len,
                                const uint8_t *raw,
                                uint32_t raw_len,
                                int32_t is_eos,
                                uint8_t *out_utf8,
                                uint32_t out_cap) {
    if (!pend || !pend_len || !out_utf8 || out_cap == 0u) return 0u;
    uint8_t tmp[520];
    uint32_t n = 0u;
    uint32_t pl = (*pend_len <= 8u) ? *pend_len : 0u;
    for (uint32_t i = 0u; i < pl && n < sizeof(tmp); ++i) tmp[n++] = pend[i];
    *pend_len = 0u;
    if (raw) {
        for (uint32_t i = 0u; i < raw_len && n < sizeof(tmp); ++i) tmp[n++] = raw[i];
    }
    uint32_t o = 0u, i = 0u;
    while (i < n) {
        uint32_t need = mg_utf8_expected_len(tmp[i]);
        if (need == 0u) {
            if (o + 3u <= out_cap) { out_utf8[o++] = 0xEFu; out_utf8[o++] = 0xBFu; out_utf8[o++] = 0xBDu; }
            i++;
            continue;
        }
        if (i + need > n) {
            if (!is_eos) {
                uint32_t rem = n - i;
                if (rem <= 8u) { memcpy(pend, tmp + i, rem); *pend_len = rem; }
                break;
            }
            if (o + 3u <= out_cap) { out_utf8[o++] = 0xEFu; out_utf8[o++] = 0xBFu; out_utf8[o++] = 0xBDu; }
            break;
        }
        if (mg_utf8_valid_seq(tmp + i, need)) {
            if (o + need <= out_cap) { memcpy(out_utf8 + o, tmp + i, need); o += need; }
            i += need;
        } else {
            if (o + 3u <= out_cap) { out_utf8[o++] = 0xEFu; out_utf8[o++] = 0xBFu; out_utf8[o++] = 0xBDu; }
            i++;
        }
    }
    return o;
}

#ifndef KONT_ENABLE_METAL
kont_mtl_store_t *kont_mtl_store_open(const char *p) { (void)p; return NULL; }
void kont_mtl_store_close(kont_mtl_store_t *s) { (void)s; }
int32_t kont_mtl_store_meta_str(const kont_mtl_store_t *s, const char *k, char *b, uint32_t c) { (void)s;(void)k;(void)b;(void)c; return -1; }
uint32_t kont_mtl_store_meta_u32(const kont_mtl_store_t *s, const char *k, uint32_t d) { (void)s;(void)k; return d; }
float kont_mtl_store_meta_f32(const kont_mtl_store_t *s, const char *k, float d) { (void)s;(void)k; return d; }
int32_t kont_mtl_store_meta_u64_array(const kont_mtl_store_t *s, const char *k, uint64_t *o, uint32_t m) { (void)s;(void)k;(void)o;(void)m; return 0; }
int32_t kont_mtl_store_has_tensor(const kont_mtl_store_t *s, const char *n) { (void)s;(void)n; return 0; }
int32_t kont_mtl_store_tensor_info(const kont_mtl_store_t *s, const char *n, uint64_t o[5]) { (void)s;(void)n;(void)o; return 0; }
kont_mtl_graph_t *kont_mtl_graph_create(kont_mtl_store_t *s, uint32_t m) { (void)s;(void)m; return NULL; }
void kont_mtl_graph_close(kont_mtl_graph_t *g) { (void)g; }
void kont_mtl_graph_reset(kont_mtl_graph_t *g) { (void)g; }
int32_t kont_mtl_graph_alloc_buf(kont_mtl_graph_t *g, uint64_t b, uint32_t k) { (void)g;(void)b;(void)k; return -1; }
int32_t kont_mtl_graph_bind_weight(kont_mtl_graph_t *g, const char *n) { (void)g;(void)n; return -1; }
int32_t kont_mtl_graph_bind_ple_table(kont_mtl_graph_t *g, const char *n, uint32_t t, uint32_t nh, uint32_t hd, int32_t e, const uint64_t *pr, uint32_t np) { (void)g;(void)n;(void)t;(void)nh;(void)hd;(void)e;(void)pr;(void)np; return 0; }
int32_t kont_mtl_graph_append_op(kont_mtl_graph_t *g, uint32_t k, const uint32_t b[8], const int32_t w[8], const uint32_t u[8], const float f[4]) { (void)g;(void)k;(void)b;(void)w;(void)u;(void)f; return -1; }
void kont_mtl_graph_set_output(kont_mtl_graph_t *g, uint32_t l, uint32_t t, uint32_t v, uint32_t vs) { (void)g;(void)l;(void)t;(void)v;(void)vs; }
uint32_t kont_mtl_graph_vocab_size(const kont_mtl_graph_t *g) { (void)g; return 0u; }
uint32_t kont_mtl_graph_pos(const kont_mtl_graph_t *g) { (void)g; return 0u; }
uint32_t kont_mtl_graph_max_seq(const kont_mtl_graph_t *g) { (void)g; return 0u; }
uint32_t kont_mtl_graph_op_count(const kont_mtl_graph_t *g) { (void)g; return 0u; }
int32_t kont_mtl_graph_prefill(kont_mtl_graph_t *g, const int32_t *t, uint32_t n) { (void)g;(void)t;(void)n; return -1; }
int32_t kont_mtl_graph_step(kont_mtl_graph_t *g, int32_t t, float tp, uint64_t s, uint32_t o[4]) { (void)g;(void)t;(void)tp;(void)s;(void)o; return -1; }
int32_t kont_mtl_graph_compact_kv_plan(kont_mtl_graph_t *g, const void *pl, uint32_t plen) { (void)g;(void)pl;(void)plen; return -1; }
void kont_mtl_graph_set_pos(kont_mtl_graph_t *g, uint32_t np) { (void)g;(void)np; }
int32_t kont_mtl_graph_has_recurrent(kont_mtl_graph_t *g) { (void)g; return 0; }
int32_t kont_mtl_graph_recur_snapshot(kont_mtl_graph_t *g) { (void)g; return -1; }
int32_t kont_mtl_graph_recur_restore(kont_mtl_graph_t *g) { (void)g; return -1; }
int32_t kont_mtl_graph_recur_replay(kont_mtl_graph_t *g, uint32_t na) { (void)g;(void)na; return -1; }
uint32_t kont_mtl_graph_op_kind(const kont_mtl_graph_t *g, uint32_t i) { (void)g;(void)i; return 0xFFFFFFFFu; }
int32_t kont_mtl_graph_read_op(const kont_mtl_graph_t *g, uint32_t i, uint32_t o[KONT_GPU_OP_META_U32S]) { (void)g;(void)i;(void)o; return -1; }
int32_t kont_mtl_graph_wave_state(const kont_mtl_graph_t *g, uint32_t o[4]) { (void)g;(void)o; return -1; }
int32_t kont_mtl_graph_resolve_pso(kont_mtl_graph_t *g, uint32_t l, const char *fn, int32_t sk, int32_t ht, uint32_t tt, int32_t hb, uint32_t b64) { (void)g;(void)l;(void)fn;(void)sk;(void)ht;(void)tt;(void)hb;(void)b64; return -1; }
int32_t kont_mtl_graph_begin_wave(kont_mtl_graph_t *g, const int32_t *t, uint32_t n, int32_t sr, const void *pl, uint32_t plen) { (void)g;(void)t;(void)n;(void)sr;(void)pl;(void)plen; return -1; }
int32_t kont_mtl_graph_submit_tape(kont_mtl_graph_t *g, const void *tb, uint32_t nd, int32_t mr) { (void)g;(void)tb;(void)nd;(void)mr; return -1; }
int32_t kont_mtl_graph_write_buf(kont_mtl_graph_t *g, uint32_t b, uint64_t o, const void *s, uint64_t n) { (void)g;(void)b;(void)o;(void)s;(void)n; return -1; }
int32_t kont_mtl_graph_read_buf(kont_mtl_graph_t *g, uint32_t b, uint64_t o, void *d, uint64_t n) { (void)g;(void)b;(void)o;(void)d;(void)n; return -1; }
int32_t kont_mtl_graph_poll_ticket(kont_mtl_graph_t *g, int32_t tk) { (void)g;(void)tk; return -1; }
int32_t kont_mtl_graph_wait_ticket(kont_mtl_graph_t *g, int32_t tk) { (void)g;(void)tk; return -1; }
void kont_mtl_graph_release_tickets(kont_mtl_graph_t *g) { (void)g; }
int32_t kont_mtl_graph_end_wave(kont_mtl_graph_t *g, uint32_t n, int32_t lm, int32_t adv, int32_t *on, uint32_t o[4]) { (void)g;(void)n;(void)lm;(void)adv;(void)on;(void)o; return -1; }
int64_t kont_mtl_process_majflt(void) { return 0; }
int32_t kont_mtl_graph_load_msl_library(kont_mtl_graph_t *g, uint32_t slot, const char *msl) { (void)g;(void)slot;(void)msl; return -1; }
int32_t kont_mtl_graph_copy_buf(kont_mtl_graph_t *sg, uint32_t sb, uint64_t so, kont_mtl_graph_t *dg, uint32_t db, uint64_t doff, uint64_t nb) { (void)sg;(void)sb;(void)so;(void)dg;(void)db;(void)doff;(void)nb; return -1; }
int32_t kont_mtl_graph_register_amx_pso(kont_mtl_graph_t *g, uint32_t sk, uint32_t tt, const char *msl, const char *fn) { (void)g;(void)sk;(void)tt;(void)msl;(void)fn; return -1; }
#endif
