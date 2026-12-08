/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable UTF-8 incremental stream sanitizer (always compiled) plus non-Metal
 * stubs for `kont_gpu_device.h` so Linux / portable C11 builds link cleanly.
 */
#include "kont_gpu_device.h"
#include <string.h>

static uint32_t gd_utf8_expected_len(uint8_t b0) {
    if (b0 < 0x80u) return 1u;
    if ((b0 & 0xE0u) == 0xC0u) return (b0 >= 0xC2u) ? 2u : 0u;
    if ((b0 & 0xF0u) == 0xE0u) return 3u;
    if ((b0 & 0xF8u) == 0xF0u) return (b0 <= 0xF4u) ? 4u : 0u;
    return 0u;
}

static int gd_utf8_valid_seq(const uint8_t *s, uint32_t n) {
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
        uint32_t need = gd_utf8_expected_len(tmp[i]);
        if (need == 0u) {
            if (o + 3u <= out_cap) { out_utf8[o++] = 0xEFu; out_utf8[o++] = 0xBFu; out_utf8[o++] = 0xBDu; }
            i++;
            continue;
        }
        if (i + need > n) {
            if (is_eos) {
                if (o + 3u <= out_cap) { out_utf8[o++] = 0xEFu; out_utf8[o++] = 0xBFu; out_utf8[o++] = 0xBDu; }
                break;
            }
            uint32_t rem = n - i;
            if (rem > 8u) rem = 8u;
            for (uint32_t k = 0u; k < rem; ++k) pend[k] = tmp[i + k];
            *pend_len = rem;
            break;
        }
        if (gd_utf8_valid_seq(tmp + i, need)) {
            if (o + need <= out_cap) {
                for (uint32_t k = 0u; k < need; ++k) out_utf8[o++] = tmp[i + k];
            }
            i += need;
        } else {
            if (o + 3u <= out_cap) { out_utf8[o++] = 0xEFu; out_utf8[o++] = 0xBFu; out_utf8[o++] = 0xBDu; }
            i++;
        }
    }
    return o;
}

#if !(defined(KONT_ENABLE_METAL) && defined(__APPLE__))

kont_gguf_store_t *kont_gguf_store_open(const char *p) { (void)p; return NULL; }
void     kont_gguf_store_close(kont_gguf_store_t *s) { (void)s; }
int32_t  kont_gguf_store_meta_str(const kont_gguf_store_t *s, const char *k, char *o, uint32_t c) { (void)s;(void)k;(void)o;(void)c; return -1; }
uint32_t kont_gguf_store_meta_u32(const kont_gguf_store_t *s, const char *k, uint32_t d) { (void)s;(void)k; return d; }
float    kont_gguf_store_meta_f32(const kont_gguf_store_t *s, const char *k, float d) { (void)s;(void)k; return d; }
int32_t  kont_gguf_store_meta_u64_array(const kont_gguf_store_t *s, const char *k, uint64_t *o, uint32_t m) { (void)s;(void)k;(void)o;(void)m; return 0; }
int32_t  kont_gguf_store_has_tensor(const kont_gguf_store_t *s, const char *n) { (void)s;(void)n; return 0; }
int32_t  kont_gguf_store_tensor_info(const kont_gguf_store_t *s, const char *n, uint64_t o[5]) { (void)s;(void)n;(void)o; return 0; }
int32_t  kont_gguf_store_read_tensor_bytes(const kont_gguf_store_t *s, const char *n, uint64_t off, void *dst, uint64_t nb) { (void)s;(void)n;(void)off;(void)dst;(void)nb; return -1; }

kont_gpu_device_t *kont_gpu_dev_create(kont_gguf_store_t *s) { (void)s; return NULL; }
void     kont_gpu_dev_close(kont_gpu_device_t *d) { (void)d; }
int32_t  kont_gpu_dev_alloc_buf(kont_gpu_device_t *d, uint64_t nb, uint32_t k) { (void)d;(void)nb;(void)k; return -1; }
uint64_t kont_gpu_dev_buf_bytes(const kont_gpu_device_t *d, uint32_t b) { (void)d;(void)b; return 0ULL; }
int32_t  kont_gpu_dev_bind_weight(kont_gpu_device_t *d, const char *n, uint64_t o[2]) { (void)d;(void)n;(void)o; return -1; }
int32_t  kont_gpu_dev_write_buf(kont_gpu_device_t *d, uint32_t b, uint64_t off, const void *s, uint64_t nb) { (void)d;(void)b;(void)off;(void)s;(void)nb; return -1; }
int32_t  kont_gpu_dev_read_buf(kont_gpu_device_t *d, uint32_t b, uint64_t off, void *dst, uint64_t nb) { (void)d;(void)b;(void)off;(void)dst;(void)nb; return -1; }
int32_t  kont_gpu_dev_copy_buf(kont_gpu_device_t *sd, uint32_t sb, uint64_t so, kont_gpu_device_t *dd, uint32_t db, uint64_t doff, uint64_t nb) { (void)sd;(void)sb;(void)so;(void)dd;(void)db;(void)doff;(void)nb; return -1; }
int32_t  kont_gpu_dev_load_library(kont_gpu_device_t *d, uint32_t s, const char *src) { (void)d;(void)s;(void)src; return -1; }
int32_t  kont_gpu_dev_compile_pso(kont_gpu_device_t *d, const char *src, const char *fn) { (void)d;(void)src;(void)fn; return -1; }
int32_t  kont_gpu_dev_resolve_pso(kont_gpu_device_t *d, uint32_t s, const char *fn, int32_t hc0, uint32_t c0, int32_t hc1, uint32_t c1) { (void)d;(void)s;(void)fn;(void)hc0;(void)c0;(void)hc1;(void)c1; return -1; }
int32_t  kont_gpu_dev_submit_tape(kont_gpu_device_t *d, const void *t, uint32_t nd) { (void)d;(void)t;(void)nd; return -1; }
int32_t  kont_gpu_dev_poll_ticket(kont_gpu_device_t *d, int32_t tk) { (void)d;(void)tk; return -1; }
int32_t  kont_gpu_dev_wait_ticket(kont_gpu_device_t *d, int32_t tk) { (void)d;(void)tk; return -1; }
void     kont_gpu_dev_release_tickets(kont_gpu_device_t *d) { (void)d; }
int64_t  kont_gpu_process_majflt(void) { return 0; }

#endif
