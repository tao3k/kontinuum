/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 + ARM64 NEON Implementation of EMMU Tier-3 Zero-Copy
 * Epistemic Cartridge & Stratified GDN Codec (`REQ-EMMU-8..9`).
 * Strictly `< 550L`, zero external dependencies, zero env-var reads, `-Werror` clean.
 */

#include "kont_emmu_cartridge.h"

#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#endif
#if defined(__aarch64__) && defined(__ARM_FEATURE_CRC32)
#include <arm_acle.h>
#endif

static const uint8_t KONT_CART_MAGIC[8] = {'K', 'E', 'M', 'M', 'U', 'C', '1', 0};

/* --- Hardware Castagnoli CRC32C (with portable C11 fallback) --- */

uint32_t kont_emmu_crc32c(const uint8_t *data, size_t len) {
    if (!data && len > 0u) return 0u;
    uint32_t crc = 0xFFFFFFFFu;
    size_t i = 0u;
#if defined(__aarch64__) && defined(__ARM_FEATURE_CRC32)
    while (i + 8u <= len) {
        uint64_t v;
        memcpy(&v, data + i, 8u);
        crc = __crc32cd(crc, v);
        i += 8u;
    }
    while (i < len) {
        crc = __crc32cb(crc, data[i]);
        i += 1u;
    }
#else
    for (; i < len; ++i) {
        crc ^= (uint32_t)data[i];
        for (int b = 0; b < 8; ++b) {
            uint32_t mask = (uint32_t)-(int32_t)(crc & 1u);
            crc = (crc >> 1u) ^ (0x82F63B78u & mask);
        }
    }
#endif
    return ~crc;
}

/* --- IEEE-754 Half Helpers (Hardware FP16 on ARM64, exact scalar fallback) --- */

static inline uint16_t emmu_f32_to_f16_scalar(float x) {
#if defined(__aarch64__) && defined(__ARM_FP16_FORMAT_IEEE)
    __fp16 h = (__fp16)x;
    uint16_t bits;
    memcpy(&bits, &h, 2u);
    return bits;
#else
    uint32_t u;
    memcpy(&u, &x, 4u);
    uint32_t sign = (u >> 16u) & 0x8000u;
    int32_t exp = (int32_t)((u >> 23u) & 0xFFu) - 127 + 15;
    uint32_t mant = u & 0x7FFFFFu;
    if (exp <= 0) return (uint16_t)sign;
    if (exp >= 31) return (uint16_t)(sign | 0x7C00u);
    return (uint16_t)(sign | ((uint32_t)exp << 10u) | (mant >> 13u));
#endif
}

static inline float emmu_f16_to_f32_scalar(uint16_t h) {
#if defined(__aarch64__) && defined(__ARM_FP16_FORMAT_IEEE)
    __fp16 hv;
    memcpy(&hv, &h, 2u);
    return (float)hv;
#else
    uint32_t sign = ((uint32_t)h & 0x8000u) << 16u;
    uint32_t exp = (h >> 10u) & 0x1Fu;
    uint32_t mant = h & 0x3FFu;
    uint32_t u = (exp == 0u) ? sign : (sign | ((exp + 112u) << 23u) | (mant << 13u));
    float f;
    memcpy(&f, &u, 4u);
    return f;
#endif
}

static size_t emmu_required_head_bytes(uint32_t n_elems, uint32_t tier) {
    uint32_t n_blocks = (n_elems + 31u) / 32u;
    switch (tier) {
    case KONT_EMMU_HEAD_COW_PARENT:
    case KONT_EMMU_HEAD_FAST_ELIDED: return 0u;
    case KONT_EMMU_HEAD_SLOW_FP16:   return (size_t)n_elems * 2u;
    case KONT_EMMU_HEAD_MID_Q8:      return (size_t)n_blocks * 34u;
    case KONT_EMMU_HEAD_FAST_Q4:     return (size_t)n_blocks * 18u;
    default:                         return (size_t)n_elems * 2u;
    }
}

/* --- ARM64 NEON Vectorized Stratified Head Pack / Unpack (`REQ-EMMU-9`) --- */

size_t kont_emmu_gdn_pack_head_neon(const float *head_f32, uint32_t n_elems,
                                    uint32_t tier, uint8_t *out_buf, size_t out_cap) {
    if (!head_f32 || n_elems == 0u) return 0u;
    if (tier == KONT_EMMU_HEAD_COW_PARENT || tier == KONT_EMMU_HEAD_FAST_ELIDED) return 0u;
    size_t need = emmu_required_head_bytes(n_elems, tier);
    if (!kont_emmu_neon_pack_admitted(need, out_cap, 1u) || !out_buf) return 0u;

    if (tier == KONT_EMMU_HEAD_SLOW_FP16) {
        uint32_t i = 0u;
#if defined(__aarch64__) && defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
        for (; i + 8u <= n_elems; i += 8u) {
            float16x4_t h0 = vcvt_f16_f32(vld1q_f32(head_f32 + i));
            float16x4_t h1 = vcvt_f16_f32(vld1q_f32(head_f32 + i + 4u));
            vst1q_u16((uint16_t *)(out_buf + (size_t)i * 2u),
                      vreinterpretq_u16_f16(vcombine_f16(h0, h1)));
        }
#endif
        for (; i < n_elems; ++i) {
            uint16_t h = emmu_f32_to_f16_scalar(head_f32[i]);
            memcpy(out_buf + (size_t)i * 2u, &h, 2u);
        }
        return need;
    }

    if (tier == KONT_EMMU_HEAD_MID_Q8) {
        uint32_t n_blocks = (n_elems + 31u) / 32u;
        size_t off = 0u;
        for (uint32_t b = 0u; b < n_blocks; ++b) {
            uint32_t base = b * 32u;
            uint32_t cnt = (base + 32u <= n_elems) ? 32u : (n_elems - base);
#if defined(__aarch64__) || defined(__ARM_NEON)
            if (cnt == 32u) {
                float32x4_t v0 = vld1q_f32(head_f32 + base);
                float32x4_t v1 = vld1q_f32(head_f32 + base + 4u);
                float32x4_t v2 = vld1q_f32(head_f32 + base + 8u);
                float32x4_t v3 = vld1q_f32(head_f32 + base + 12u);
                float32x4_t v4 = vld1q_f32(head_f32 + base + 16u);
                float32x4_t v5 = vld1q_f32(head_f32 + base + 20u);
                float32x4_t v6 = vld1q_f32(head_f32 + base + 24u);
                float32x4_t v7 = vld1q_f32(head_f32 + base + 28u);
                float32x4_t m0 = vmaxq_f32(vmaxq_f32(vabsq_f32(v0), vabsq_f32(v1)),
                                           vmaxq_f32(vabsq_f32(v2), vabsq_f32(v3)));
                float32x4_t m1 = vmaxq_f32(vmaxq_f32(vabsq_f32(v4), vabsq_f32(v5)),
                                           vmaxq_f32(vabsq_f32(v6), vabsq_f32(v7)));
                float amax = vmaxvq_f32(vmaxq_f32(m0, m1));
                float scale = (amax > 1e-12f) ? (amax / 127.0f) : 1.0f;
                float inv = (amax > 1e-12f) ? (127.0f / amax) : 0.0f;
                uint16_t hs = emmu_f32_to_f16_scalar(scale);
                memcpy(out_buf + off, &hs, 2u);
                int16x8_t q01 = vcombine_s16(vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v0, inv))),
                                             vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v1, inv))));
                int16x8_t q23 = vcombine_s16(vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v2, inv))),
                                             vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v3, inv))));
                int16x8_t q45 = vcombine_s16(vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v4, inv))),
                                             vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v5, inv))));
                int16x8_t q67 = vcombine_s16(vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v6, inv))),
                                             vqmovn_s32(vcvtnq_s32_f32(vmulq_n_f32(v7, inv))));
                vst1q_s8((int8_t *)(out_buf + off + 2u),
                         vcombine_s8(vqmovn_s16(q01), vqmovn_s16(q23)));
                vst1q_s8((int8_t *)(out_buf + off + 18u),
                         vcombine_s8(vqmovn_s16(q45), vqmovn_s16(q67)));
                off += 34u;
                continue;
            }
#endif
            float amax = 0.0f;
            for (uint32_t j = 0u; j < cnt; ++j) {
                float a = fabsf(head_f32[base + j]);
                if (a > amax) amax = a;
            }
            float scale = (amax > 1e-12f) ? (amax / 127.0f) : 1.0f;
            float inv = (amax > 1e-12f) ? (127.0f / amax) : 0.0f;
            uint16_t hs = emmu_f32_to_f16_scalar(scale);
            memcpy(out_buf + off, &hs, 2u);
            for (uint32_t j = 0u; j < 32u; ++j) {
                int32_t q = 0;
                if (j < cnt) {
                    q = (int32_t)lrintf(head_f32[base + j] * inv);
                    if (q > 127) q = 127;
                    if (q < -127) q = -127;
                }
                out_buf[off + 2u + j] = (uint8_t)(int8_t)q;
            }
            off += 34u;
        }
        return off;
    }

    if (tier == KONT_EMMU_HEAD_FAST_Q4) {
        return kont_emmu_gdn_pack_head_f32(head_f32, n_elems, tier, out_buf, out_cap);
    }
    return 0u;
}

int32_t kont_emmu_gdn_unpack_head_neon(const uint8_t *in_buf, size_t in_len,
                                       uint32_t tier, const float *parent_head_f32,
                                       float *out_f32, uint32_t n_elems) {
    if (!out_f32 || n_elems == 0u) return 0;
    if (tier == KONT_EMMU_HEAD_COW_PARENT) {
        if (!parent_head_f32) return 0;
        memcpy(out_f32, parent_head_f32, (size_t)n_elems * sizeof(float));
        return 1;
    }
    if (tier == KONT_EMMU_HEAD_FAST_ELIDED) {
        memset(out_f32, 0, (size_t)n_elems * sizeof(float));
        return 1;
    }
    size_t need = emmu_required_head_bytes(n_elems, tier);
    if (!in_buf || in_len < need) return 0;

    if (tier == KONT_EMMU_HEAD_SLOW_FP16) {
        uint32_t i = 0u;
#if defined(__aarch64__) && defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
        for (; i + 8u <= n_elems; i += 8u) {
            float16x8_t h = vreinterpretq_f16_u16(vld1q_u16((const uint16_t *)(in_buf + (size_t)i * 2u)));
            vst1q_f32(out_f32 + i, vcvt_f32_f16(vget_low_f16(h)));
            vst1q_f32(out_f32 + i + 4u, vcvt_f32_f16(vget_high_f16(h)));
        }
#endif
        for (; i < n_elems; ++i) {
            uint16_t h;
            memcpy(&h, in_buf + (size_t)i * 2u, 2u);
            out_f32[i] = emmu_f16_to_f32_scalar(h);
        }
        return 1;
    }

    if (tier == KONT_EMMU_HEAD_MID_Q8) {
        uint32_t n_blocks = (n_elems + 31u) / 32u;
        size_t off = 0u;
        for (uint32_t b = 0u; b < n_blocks; ++b) {
            uint32_t base = b * 32u;
            uint32_t cnt = (base + 32u <= n_elems) ? 32u : (n_elems - base);
            uint16_t hs;
            memcpy(&hs, in_buf + off, 2u);
            float scale = emmu_f16_to_f32_scalar(hs);
#if defined(__aarch64__) || defined(__ARM_NEON)
            if (cnt == 32u) {
                int8x16_t b0 = vld1q_s8((const int8_t *)(in_buf + off + 2u));
                int8x16_t b1 = vld1q_s8((const int8_t *)(in_buf + off + 18u));
                int16x8_t w0 = vmovl_s8(vget_low_s8(b0));
                int16x8_t w1 = vmovl_s8(vget_high_s8(b0));
                int16x8_t w2 = vmovl_s8(vget_low_s8(b1));
                int16x8_t w3 = vmovl_s8(vget_high_s8(b1));
                vst1q_f32(out_f32 + base,       vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(w0))), scale));
                vst1q_f32(out_f32 + base + 4u,  vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(w0))), scale));
                vst1q_f32(out_f32 + base + 8u,  vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(w1))), scale));
                vst1q_f32(out_f32 + base + 12u, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(w1))), scale));
                vst1q_f32(out_f32 + base + 16u, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(w2))), scale));
                vst1q_f32(out_f32 + base + 20u, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(w2))), scale));
                vst1q_f32(out_f32 + base + 24u, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(w3))), scale));
                vst1q_f32(out_f32 + base + 28u, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(w3))), scale));
                off += 34u;
                continue;
            }
#endif
            for (uint32_t j = 0u; j < cnt; ++j) {
                int8_t q = (int8_t)in_buf[off + 2u + j];
                out_f32[base + j] = (float)q * scale;
            }
            off += 34u;
        }
        return 1;
    }

    if (tier == KONT_EMMU_HEAD_FAST_Q4) {
        return kont_emmu_gdn_unpack_head_f32(in_buf, in_len, tier, parent_head_f32, out_f32, n_elems);
    }
    return 0;
}

/* --- Crash-Atomic Write & Zero-Copy mmap Restore (`REQ-EMMU-8`) --- */

static int write_all_fd(int fd, const uint8_t *buf, size_t len) {
    size_t done = 0u;
    while (done < len) {
        ssize_t n = write(fd, buf + done, len - done);
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        done += (size_t)n;
    }
    return 1;
}

int32_t kont_emmu_cart_save_atomic(const char *path,
                                   uint32_t weaver_domain_tag,
                                   const uint8_t h_spine[32],
                                   const uint8_t parent_h_spine[32],
                                   const uint8_t ghost_sig[16],
                                   const uint8_t *head_tiers,
                                   const float *heads_f32,
                                   uint32_t n_heads,
                                   uint32_t head_elems,
                                   const float *conv1d_seam_f32,
                                   uint32_t conv1d_elems,
                                   kont_emmu_cart_stats_t *out_stats) {
    if (!path || weaver_domain_tag == 0u || !h_spine || !ghost_sig ||
        !head_tiers || !heads_f32 || n_heads == 0u || head_elems == 0u ||
        !conv1d_seam_f32 || conv1d_elems == 0u) {
        return 0;
    }
    /* Write-once immutability: refuse in-place overwrite of an existing sealed cartridge. */
    struct stat existing_st;
    if (stat(path, &existing_st) == 0) return 0;

    uint32_t cow_cnt = 0u;
    size_t heads_bytes = 0u;
    for (uint32_t h = 0u; h < n_heads; ++h) {
        uint8_t t = head_tiers[h];
        if (t > KONT_EMMU_HEAD_SLOW_FP16) return 0;
        if (t == KONT_EMMU_HEAD_COW_PARENT) cow_cnt++;
        heads_bytes += emmu_required_head_bytes(head_elems, (uint32_t)t);
    }
    if (cow_cnt > 0u && !parent_h_spine) return 0;

    size_t seam_bytes = (size_t)conv1d_elems * sizeof(float);
    size_t payload_bytes = (size_t)n_heads + seam_bytes + heads_bytes;
    uint8_t *payload = (uint8_t *)malloc(payload_bytes);
    if (!payload) return 0;

    memcpy(payload, head_tiers, (size_t)n_heads);
    memcpy(payload + n_heads, conv1d_seam_f32, seam_bytes);
    size_t pos = (size_t)n_heads + seam_bytes;
    for (uint32_t h = 0u; h < n_heads; ++h) {
        uint32_t t = (uint32_t)head_tiers[h];
        size_t need = emmu_required_head_bytes(head_elems, t);
        if (need > 0u) {
            size_t wrote = kont_emmu_gdn_pack_head_neon(
                heads_f32 + (size_t)h * (size_t)head_elems, head_elems, t,
                payload + pos, payload_bytes - pos);
            if (wrote != need) {
                free(payload);
                return 0;
            }
            pos += wrote;
        }
    }

    uint8_t hdr_page[KONT_EMMU_CART_PAGE_BYTES];
    memset(hdr_page, 0, sizeof(hdr_page));
    kont_emmu_cart_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    memcpy(hdr.magic, KONT_CART_MAGIC, 8u);
    hdr.version = KONT_EMMU_CART_VERSION;
    hdr.weaver_domain_tag = weaver_domain_tag;
    hdr.n_heads = n_heads;
    hdr.head_elems = head_elems;
    hdr.conv1d_elems = conv1d_elems;
    hdr.cow_head_count = cow_cnt;
    hdr.payload_offset = KONT_EMMU_CART_PAGE_BYTES;
    hdr.flags = KONT_EMMU_CART_FLAG_CONV1D_OK | (cow_cnt > 0u ? KONT_EMMU_CART_FLAG_HAS_COW : 0u);
    hdr.payload_bytes = (uint64_t)payload_bytes;
    hdr.payload_crc32c = kont_emmu_crc32c(payload, payload_bytes);
    memcpy(hdr.h_spine, h_spine, 32u);
    if (parent_h_spine) memcpy(hdr.parent_h_spine, parent_h_spine, 32u);
    memcpy(hdr.ghost_sig, ghost_sig, 16u);
    memcpy(hdr_page, &hdr, sizeof(hdr));

    char tmp_path[1024];
    int n_fmt = snprintf(tmp_path, sizeof(tmp_path), "%s.tmp.%ld", path, (long)getpid());
    if (n_fmt <= 0 || (size_t)n_fmt >= sizeof(tmp_path)) {
        free(payload);
        return 0;
    }
    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) {
        free(payload);
        return 0;
    }
    int ok = write_all_fd(fd, hdr_page, sizeof(hdr_page)) &&
             write_all_fd(fd, payload, payload_bytes);
    if (ok && fsync(fd) != 0) ok = 0;
    close(fd);
    free(payload);

    if (!ok || rename(tmp_path, path) != 0) {
        unlink(tmp_path);
        return 0;
    }
    if (out_stats) {
        out_stats->file_bytes = (uint64_t)KONT_EMMU_CART_PAGE_BYTES + (uint64_t)payload_bytes;
        out_stats->payload_bytes = (uint64_t)payload_bytes;
        out_stats->n_heads = n_heads;
        out_stats->cow_head_count = cow_cnt;
        out_stats->conv1d_elems = conv1d_elems;
        out_stats->payload_crc32c = hdr.payload_crc32c;
    }
    return 1;
}

int32_t kont_emmu_cart_restore_mmap(const char *path,
                                    uint32_t req_weaver_domain,
                                    const uint8_t req_h_spine[32],
                                    const uint8_t req_parent_h_spine[32],
                                    const float *parent_heads_f32,
                                    float *out_heads_f32,
                                    uint32_t expected_n_heads,
                                    uint32_t expected_head_elems,
                                    float *out_conv1d_seam_f32,
                                    uint32_t expected_conv1d_elems,
                                    kont_emmu_cart_stats_t *out_stats) {
    if (!path || req_weaver_domain == 0u || !req_h_spine || !out_heads_f32 ||
        !out_conv1d_seam_f32 || expected_n_heads == 0u || expected_head_elems == 0u ||
        expected_conv1d_elems == 0u) {
        return 0;
    }
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)KONT_EMMU_CART_PAGE_BYTES) {
        close(fd);
        return 0;
    }
    size_t file_size = (size_t)st.st_size;
    void *mapped = mmap(NULL, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return 0;

    const uint8_t *base = (const uint8_t *)mapped;
    kont_emmu_cart_hdr_t hdr;
    memcpy(&hdr, base, sizeof(hdr));

    uint32_t magic_ok = (memcmp(hdr.magic, KONT_CART_MAGIC, 8u) == 0 &&
                         hdr.version == KONT_EMMU_CART_VERSION &&
                         hdr.payload_offset == KONT_EMMU_CART_PAGE_BYTES &&
                         hdr.n_heads == expected_n_heads &&
                         hdr.head_elems == expected_head_elems &&
                         hdr.conv1d_elems == expected_conv1d_elems &&
                         hdr.payload_bytes <= (uint64_t)(file_size - KONT_EMMU_CART_PAGE_BYTES)) ? 1u : 0u;
    uint32_t crc_ok = 0u;
    if (magic_ok) {
        uint32_t actual_crc = kont_emmu_crc32c(base + hdr.payload_offset, (size_t)hdr.payload_bytes);
        crc_ok = (actual_crc == hdr.payload_crc32c) ? 1u : 0u;
    }
    uint32_t spine_ok = (magic_ok && memcmp(hdr.h_spine, req_h_spine, 32u) == 0) ? 1u : 0u;
    uint32_t seam_ok = (magic_ok && ((hdr.flags & KONT_EMMU_CART_FLAG_CONV1D_OK) != 0u)) ? 1u : 0u;
    uint32_t parent_ok = (magic_ok && req_parent_h_spine != NULL && parent_heads_f32 != NULL &&
                          memcmp(hdr.parent_h_spine, req_parent_h_spine, 32u) == 0) ? 1u : 0u;

    if (!kont_emmu_cart_restore_admitted(magic_ok, crc_ok, hdr.weaver_domain_tag,
                                         req_weaver_domain, spine_ok, seam_ok,
                                         hdr.cow_head_count, parent_ok)) {
        munmap(mapped, file_size);
        return 0;
    }

    const uint8_t *payload = base + hdr.payload_offset;
    size_t seam_bytes = (size_t)expected_conv1d_elems * sizeof(float);
    if ((size_t)expected_n_heads + seam_bytes > (size_t)hdr.payload_bytes) {
        munmap(mapped, file_size);
        return 0;
    }
    const uint8_t *tiers = payload;
    size_t pos = (size_t)expected_n_heads + seam_bytes;

    /* Pre-check full payload framing before touching destination buffers (fail-closed!). */
    size_t check_pos = pos;
    for (uint32_t h = 0u; h < expected_n_heads; ++h) {
        if (tiers[h] > KONT_EMMU_HEAD_SLOW_FP16) {
            munmap(mapped, file_size);
            return 0;
        }
        check_pos += emmu_required_head_bytes(expected_head_elems, (uint32_t)tiers[h]);
    }
    if (check_pos != (size_t)hdr.payload_bytes) {
        munmap(mapped, file_size);
        return 0;
    }

    memcpy(out_conv1d_seam_f32, payload + expected_n_heads, seam_bytes);
    for (uint32_t h = 0u; h < expected_n_heads; ++h) {
        uint32_t t = (uint32_t)tiers[h];
        size_t need = emmu_required_head_bytes(expected_head_elems, t);
        const float *phead = parent_heads_f32
                                 ? (parent_heads_f32 + (size_t)h * (size_t)expected_head_elems)
                                 : NULL;
        if (!kont_emmu_gdn_unpack_head_neon(payload + pos, need, t, phead,
                                            out_heads_f32 + (size_t)h * (size_t)expected_head_elems,
                                            expected_head_elems)) {
            munmap(mapped, file_size);
            return 0;
        }
        pos += need;
    }

    if (out_stats) {
        out_stats->file_bytes = (uint64_t)file_size;
        out_stats->payload_bytes = hdr.payload_bytes;
        out_stats->n_heads = hdr.n_heads;
        out_stats->cow_head_count = hdr.cow_head_count;
        out_stats->conv1d_elems = hdr.conv1d_elems;
        out_stats->payload_crc32c = hdr.payload_crc32c;
    }
    munmap(mapped, file_size);
    return 1;
}
