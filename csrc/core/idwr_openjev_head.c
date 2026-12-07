/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Native Zero-Copy `mmap` C11 + Apple AMX Runtime for Real `OpenJev-4B`
 * `decision_head.safetensors` (`csrc/core/idwr_openjev_head.c`).
 */

#include "kont_idwr_head.h"
#include "kont_idwr_scheme_abi.h"
#include "kont_internal.h"

#include <fcntl.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef KONT_ENABLE_ACCELERATE
#define ACCELERATE_NEW_LAPACK
#include <Accelerate/Accelerate.h>
#endif

typedef struct {
    const float *attn_norm_w;   /* [512] */
    const float *attn_norm_b;   /* [512] */
    const float *in_proj_w;     /* [1536, 512] */
    const float *in_proj_b;     /* [1536] */
    const float *out_proj_w;    /* [512, 512] */
    const float *out_proj_b;    /* [512] */
    const float *ffn_norm_w;    /* [512] */
    const float *ffn_norm_b;    /* [512] */
    const float *ffn0_w;        /* [2048, 512] */
    const float *ffn0_b;        /* [2048] */
    const float *ffn2_w;        /* [512, 2048] */
    const float *ffn2_b;        /* [512] */
} openjev_block_t;

struct kont_openjev_head {
    void        *mapped;
    size_t       file_bytes;
    const float *q_proj_w;      /* [512, 2560] */
    const float *q_proj_b;      /* [512] */
    const float *o_proj_w;      /* [512, 2560] */
    const float *o_proj_b;      /* [512] */
    const float *q_compat_w;    /* [512, 512] */
    const float *o_compat_w;    /* [512, 512] */
    openjev_block_t blocks[KONT_OPENJEV_SET_LAYERS];
    /* Load-time algebraically folded bilinear matrix:
     *   m_compat = (W_o_compat^T * W_q_compat) / sqrt(512), [512, 512] */
    float       *m_compat;
};

/* Minimal zero-alloc safetensors JSON header tensor offset finder. */
static const float *st_find_f32(const char *hdr, size_t hdr_len,
                                const uint8_t *data_base, size_t data_bytes,
                                const char *name, size_t expected_elems) {
    char pat[160];
    size_t nlen = strlen(name);
    if (nlen + 3u >= sizeof(pat)) return NULL;
    pat[0] = '"';
    memcpy(pat + 1u, name, nlen);
    pat[nlen + 1u] = '"';
    pat[nlen + 2u] = '\0';

    const char *p = strstr(hdr, pat);
    if (!p || (size_t)(p - hdr) >= hdr_len) return NULL;
    const char *off_k = strstr(p, "\"data_offsets\"");
    if (!off_k || (size_t)(off_k - hdr) >= hdr_len) return NULL;
    const char *lb = strchr(off_k, '[');
    if (!lb) return NULL;
    char *end1 = NULL, *end2 = NULL;
    unsigned long long s0 = strtoull(lb + 1, &end1, 10);
    if (!end1) return NULL;
    const char *comma = strchr(end1, ',');
    if (!comma) return NULL;
    unsigned long long s1 = strtoull(comma + 1, &end2, 10);
    if (!end2 || s1 < s0) return NULL;
    if ((size_t)(s1 - s0) != expected_elems * sizeof(float)) return NULL;
    if ((size_t)s1 > data_bytes) return NULL;
    return (const float *)(const void *)(data_base + (size_t)s0);
}

/* Row-major C[M, N] = A[M, K] * B[N, K]^T + bias[N] (if bias != NULL). */
static void oj_linear_f32(const float *a, const float *b_nk, const float *bias,
                          uint32_t M, uint32_t N, uint32_t K, float *c) {
#ifdef KONT_ENABLE_ACCELERATE
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans,
                (int)M, (int)N, (int)K,
                1.0f, a, (int)K, b_nk, (int)K, 0.0f, c, (int)N);
#else
    for (uint32_t m = 0u; m < M; ++m) {
        const float *am = a + (size_t)m * K;
        float *cm = c + (size_t)m * N;
        for (uint32_t n = 0u; n < N; ++n) {
            const float *bn = b_nk + (size_t)n * K;
            double acc = 0.0;
            for (uint32_t k = 0u; k < K; ++k) acc += (double)am[k] * (double)bn[k];
            cm[n] = (float)acc;
        }
    }
#endif
    if (bias) {
        for (uint32_t m = 0u; m < M; ++m) {
            float *cm = c + (size_t)m * N;
            for (uint32_t n = 0u; n < N; ++n) cm[n] += bias[n];
        }
    }
}

static void oj_layernorm_f32(const float *x, const float *w, const float *b,
                             uint32_t M, uint32_t D, float *y) {
    for (uint32_t m = 0u; m < M; ++m) {
        const float *xm = x + (size_t)m * D;
        float *ym = y + (size_t)m * D;
        double sum = 0.0;
        for (uint32_t d = 0u; d < D; ++d) sum += (double)xm[d];
        double mean = sum / (double)D;
        double var = 0.0;
        for (uint32_t d = 0u; d < D; ++d) {
            double diff = (double)xm[d] - mean;
            var += diff * diff;
        }
        double inv_std = 1.0 / sqrt(var / (double)D + 1e-5);
        for (uint32_t d = 0u; d < D; ++d) {
            double norm = ((double)xm[d] - mean) * inv_std;
            ym[d] = (float)(norm * (double)w[d] + (double)b[d]);
        }
    }
}

static inline float oj_gelu_exact(float x) {
    return 0.5f * x * (1.0f + erff(x * 0.7071067811865475244f));
}

static float *oj_quantize_copy(const float *src, size_t n, uint32_t bits) {
    float *dst = (float *)malloc(n * sizeof(float));
    if (!dst) return NULL;
    if (bits == 0u || bits >= 32u) {
        memcpy(dst, src, n * sizeof(float));
        return dst;
    }
    if (bits == 16u) {
        for (size_t i = 0; i < n; ++i) {
            _Float16 h = (_Float16)src[i];
            dst[i] = (float)h;
        }
        return dst;
    }
    /* Block-wise symmetric group-64 quantization (Q8_0 / Q4_0 / 1-bit sign). */
    const size_t grp = 64u;
    const float qmax = (bits == 8u) ? 127.0f : ((bits == 4u) ? 7.0f : 1.0f);
    for (size_t base = 0; base < n; base += grp) {
        size_t end = (base + grp < n) ? (base + grp) : n;
        float amax = 0.0f;
        for (size_t i = base; i < end; ++i) {
            float a = fabsf(src[i]);
            if (a > amax) amax = a;
        }
        if (amax < 1e-12f) {
            for (size_t i = base; i < end; ++i) dst[i] = 0.0f;
            continue;
        }
        if (bits == 1u) {
            /* 1-bit sign quantization with mean-abs scale */
            double sum_a = 0.0;
            for (size_t i = base; i < end; ++i) sum_a += fabs((double)src[i]);
            float s = (float)(sum_a / (double)(end - base));
            for (size_t i = base; i < end; ++i) dst[i] = (src[i] >= 0.0f) ? s : -s;
        } else {
            float scale = amax / qmax;
            float inv_s = 1.0f / scale;
            for (size_t i = base; i < end; ++i) {
                float q = rintf(src[i] * inv_s);
                if (q > qmax)  q = qmax;
                if (q < -qmax) q = -qmax;
                dst[i] = q * scale;
            }
        }
    }
    return dst;
}

static int oj_fold_m_compat(kont_openjev_head_t *h) {
    const size_t D = KONT_OPENJEV_SET_DIM;
    /* Algebraic Bilinear Folding ONCE at load time:
     *   m_compat[i, j] = (1 / sqrt(512)) * sum_r o_compat_w[r, i] * q_compat_w[r, j] */
    h->m_compat = (float *)malloc(D * D * sizeof(float));
    if (!h->m_compat) return 0;
    const float inv_sqrt_d = 1.0f / sqrtf((float)D);
#ifdef KONT_ENABLE_ACCELERATE
    cblas_sgemm(CblasRowMajor, CblasTrans, CblasNoTrans,
                (int)D, (int)D, (int)D,
                inv_sqrt_d, h->o_compat_w, (int)D, h->q_compat_w, (int)D,
                0.0f, h->m_compat, (int)D);
#else
    for (size_t i = 0; i < D; ++i) {
        for (size_t j = 0; j < D; ++j) {
            double acc = 0.0;
            for (size_t r = 0; r < D; ++r) {
                acc += (double)h->o_compat_w[r * D + i] * (double)h->q_compat_w[r * D + j];
            }
            h->m_compat[i * D + j] = (float)(acc * (double)inv_sqrt_d);
        }
    }
#endif
    return 1;
}

static const float *oj_bind_span_f32(const uint8_t *dbase, size_t dbytes,
                                     const uint64_t *spans_u64, uint32_t slot,
                                     size_t expected_elems) {
    uint64_t off = spans_u64[(size_t)slot * 2u + 0u];
    uint64_t len = spans_u64[(size_t)slot * 2u + 1u];
    size_t want = expected_elems * sizeof(float);
    if (len != (uint64_t)want || off > (uint64_t)dbytes || len > (uint64_t)dbytes - off) {
        return NULL;
    }
    return (const float *)(const void *)(dbase + (size_t)off);
}

kont_openjev_head_t *kont_openjev_head_open_table(const char *safetensors_path,
                                                  uint64_t data_base_off,
                                                  const uint64_t *spans_u64,
                                                  uint32_t n_tensors) {
    if (!safetensors_path || !spans_u64 || n_tensors != KONT_IDWR_OJ_TENSOR_COUNT) return NULL;
    int fd = open(safetensors_path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 16 || data_base_off >= (uint64_t)st.st_size) {
        close(fd);
        return NULL;
    }
    size_t fsz = (size_t)st.st_size;
    void *mapped = mmap(NULL, fsz, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return NULL;

    const uint8_t *dbase = (const uint8_t *)mapped + (size_t)data_base_off;
    size_t dbytes = fsz - (size_t)data_base_off;
    kont_openjev_head_t *h = (kont_openjev_head_t *)calloc(1u, sizeof(*h));
    if (!h) { munmap(mapped, fsz); return NULL; }
    h->mapped = mapped;
    h->file_bytes = fsz;

    const size_t H = KONT_OPENJEV_INPUT_DIM, D = KONT_OPENJEV_SET_DIM, F = KONT_OPENJEV_FFN_DIM;
    h->q_proj_w   = oj_bind_span_f32(dbase, dbytes, spans_u64, KONT_IDWR_OJ_SLOT_Q_PROJ_W,   D * H);
    h->q_proj_b   = oj_bind_span_f32(dbase, dbytes, spans_u64, KONT_IDWR_OJ_SLOT_Q_PROJ_B,   D);
    h->o_proj_w   = oj_bind_span_f32(dbase, dbytes, spans_u64, KONT_IDWR_OJ_SLOT_O_PROJ_W,   D * H);
    h->o_proj_b   = oj_bind_span_f32(dbase, dbytes, spans_u64, KONT_IDWR_OJ_SLOT_O_PROJ_B,   D);
    h->q_compat_w = oj_bind_span_f32(dbase, dbytes, spans_u64, KONT_IDWR_OJ_SLOT_Q_COMPAT_W, D * D);
    h->o_compat_w = oj_bind_span_f32(dbase, dbytes, spans_u64, KONT_IDWR_OJ_SLOT_O_COMPAT_W, D * D);
    int ok = (h->q_proj_w && h->q_proj_b && h->o_proj_w && h->o_proj_b && h->q_compat_w && h->o_compat_w);
    for (uint32_t l = 0u; l < KONT_OPENJEV_SET_LAYERS && ok; ++l) {
        uint32_t bs = KONT_IDWR_OJ_BASE_TENSORS + l * KONT_IDWR_OJ_BLOCK_TENSORS;
        openjev_block_t *b = &h->blocks[l];
        b->attn_norm_w = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 0u,  D);
        b->attn_norm_b = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 1u,  D);
        b->in_proj_w   = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 2u,  3u * D * D);
        b->in_proj_b   = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 3u,  3u * D);
        b->out_proj_w  = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 4u,  D * D);
        b->out_proj_b  = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 5u,  D);
        b->ffn_norm_w  = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 6u,  D);
        b->ffn_norm_b  = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 7u,  D);
        b->ffn0_w      = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 8u,  F * D);
        b->ffn0_b      = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 9u,  F);
        b->ffn2_w      = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 10u, D * F);
        b->ffn2_b      = oj_bind_span_f32(dbase, dbytes, spans_u64, bs + 11u, D);
        if (!b->attn_norm_w || !b->attn_norm_b || !b->in_proj_w || !b->in_proj_b ||
            !b->out_proj_w || !b->out_proj_b || !b->ffn_norm_w || !b->ffn_norm_b ||
            !b->ffn0_w || !b->ffn0_b || !b->ffn2_w || !b->ffn2_b) ok = 0;
    }
    if (!ok || !oj_fold_m_compat(h)) {
        kont_openjev_head_close(h);
        return NULL;
    }
    return h;
}

kont_openjev_head_t *kont_openjev_head_open(const char *safetensors_path) {
    if (!safetensors_path) return NULL;
    int fd = open(safetensors_path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 16) {
        close(fd);
        return NULL;
    }
    size_t fsz = (size_t)st.st_size;
    void *mapped = mmap(NULL, fsz, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return NULL;

    uint64_t hdr_len = 0ULL;
    memcpy(&hdr_len, mapped, sizeof(uint64_t));
    if (hdr_len == 0ULL || hdr_len + 8ULL >= fsz) {
        munmap(mapped, fsz);
        return NULL;
    }
    char *hdr = (char *)malloc((size_t)hdr_len + 1u);
    if (!hdr) { munmap(mapped, fsz); return NULL; }
    memcpy(hdr, (const uint8_t *)mapped + 8u, (size_t)hdr_len);
    hdr[hdr_len] = '\0';

    const uint8_t *dbase = (const uint8_t *)mapped + 8u + (size_t)hdr_len;
    size_t dbytes = fsz - 8u - (size_t)hdr_len;

    kont_openjev_head_t *h = (kont_openjev_head_t *)calloc(1u, sizeof(*h));
    if (!h) { free(hdr); munmap(mapped, fsz); return NULL; }
    h->mapped     = mapped;
    h->file_bytes = fsz;

    const size_t H = KONT_OPENJEV_INPUT_DIM;
    const size_t D = KONT_OPENJEV_SET_DIM;
    const size_t F = KONT_OPENJEV_FFN_DIM;

    h->q_proj_w   = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, "question_projection.weight", D * H);
    h->q_proj_b   = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, "question_projection.bias", D);
    h->o_proj_w   = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, "option_projection.weight", D * H);
    h->o_proj_b   = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, "option_projection.bias", D);
    h->q_compat_w = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, "question_compatibility.weight", D * D);
    h->o_compat_w = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, "option_compatibility.weight", D * D);

    int ok = (h->q_proj_w && h->q_proj_b && h->o_proj_w && h->o_proj_b &&
              h->q_compat_w && h->o_compat_w);

    for (uint32_t l = 0u; l < KONT_OPENJEV_SET_LAYERS && ok; ++l) {
        char nm[128];
        openjev_block_t *b = &h->blocks[l];
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.attention_norm.weight", l);
        b->attn_norm_w = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.attention_norm.bias", l);
        b->attn_norm_b = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.attention.in_proj_weight", l);
        b->in_proj_w   = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, 3u * D * D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.attention.in_proj_bias", l);
        b->in_proj_b   = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, 3u * D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.attention.out_proj.weight", l);
        b->out_proj_w  = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D * D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.attention.out_proj.bias", l);
        b->out_proj_b  = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.ffn_norm.weight", l);
        b->ffn_norm_w  = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.ffn_norm.bias", l);
        b->ffn_norm_b  = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.ffn.0.weight", l);
        b->ffn0_w      = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, F * D);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.ffn.0.bias", l);
        b->ffn0_b      = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, F);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.ffn.2.weight", l);
        b->ffn2_w      = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D * F);
        snprintf(nm, sizeof(nm), "interactor.blocks.%u.ffn.2.bias", l);
        b->ffn2_b      = st_find_f32(hdr, (size_t)hdr_len, dbase, dbytes, nm, D);
        if (!b->attn_norm_w || !b->attn_norm_b || !b->in_proj_w || !b->in_proj_b ||
            !b->out_proj_w || !b->out_proj_b || !b->ffn_norm_w || !b->ffn_norm_b ||
            !b->ffn0_w || !b->ffn0_b || !b->ffn2_w || !b->ffn2_b) {
            ok = 0;
        }
    }
    free(hdr);

    if (!ok || !oj_fold_m_compat(h)) {
        kont_openjev_head_close(h);
        return NULL;
    }
    return h;
}

void kont_openjev_head_close(kont_openjev_head_t *head) {
    if (!head) return;
    free(head->m_compat);
    if (head->mapped && head->file_bytes > 0u) munmap(head->mapped, head->file_bytes);
    free(head);
}

int32_t kont_openjev_head_info(const kont_openjev_head_t *head,
                               uint32_t *out_input_dim,
                               uint32_t *out_set_dim,
                               uint32_t *out_set_layers,
                               uint32_t *out_set_heads,
                               uint64_t *out_file_bytes) {
    if (!head) return 0;
    if (out_input_dim)  *out_input_dim  = KONT_OPENJEV_INPUT_DIM;
    if (out_set_dim)    *out_set_dim    = KONT_OPENJEV_SET_DIM;
    if (out_set_layers) *out_set_layers = KONT_OPENJEV_SET_LAYERS;
    if (out_set_heads)  *out_set_heads  = KONT_OPENJEV_SET_HEADS;
    if (out_file_bytes) *out_file_bytes = (uint64_t)head->file_bytes;
    return 1;
}

int32_t kont_openjev_head_view(const kont_openjev_head_t *head,
                               kont_openjev_head_view_t *out_view) {
    if (!head || !out_view) return 0;
    out_view->q_proj_w = head->q_proj_w;
    out_view->q_proj_b = head->q_proj_b;
    out_view->o_proj_w = head->o_proj_w;
    out_view->o_proj_b = head->o_proj_b;
    out_view->m_compat = head->m_compat;
    for (uint32_t l = 0u; l < KONT_OPENJEV_SET_LAYERS; ++l) {
        out_view->attn_norm_w[l] = head->blocks[l].attn_norm_w;
        out_view->attn_norm_b[l] = head->blocks[l].attn_norm_b;
        out_view->in_proj_w[l]   = head->blocks[l].in_proj_w;
        out_view->in_proj_b[l]   = head->blocks[l].in_proj_b;
        out_view->out_proj_w[l]  = head->blocks[l].out_proj_w;
        out_view->out_proj_b[l]  = head->blocks[l].out_proj_b;
        out_view->ffn_norm_w[l]  = head->blocks[l].ffn_norm_w;
        out_view->ffn_norm_b[l]  = head->blocks[l].ffn_norm_b;
        out_view->ffn0_w[l]      = head->blocks[l].ffn0_w;
        out_view->ffn0_b[l]      = head->blocks[l].ffn0_b;
        out_view->ffn2_w[l]      = head->blocks[l].ffn2_w;
        out_view->ffn2_b[l]      = head->blocks[l].ffn2_b;
    }
    return 1;
}

static int32_t openjev_head_eval_impl(const kont_openjev_head_t *h,
                                      const float *question_h,
                                      const float *option_h,
                                      uint32_t K,
                                      float temperature,
                                      uint32_t quant_bits,
                                      kont_idwr_result_t *out_res) {
    if (!h || !question_h || !option_h || !out_res) return 0;
    if (K < KONT_IDWR_MIN_OPTIONS || K > KONT_IDWR_MAX_OPTIONS) return 0;
    if (!(temperature > 0.0f) || !isfinite(temperature)) return 0;

    const uint32_t H = KONT_OPENJEV_INPUT_DIM;
    const uint32_t D = KONT_OPENJEV_SET_DIM;
    const uint32_t F = KONT_OPENJEV_FFN_DIM;
    const uint32_t NH = KONT_OPENJEV_SET_HEADS;
    const uint32_t HD = KONT_OPENJEV_HEAD_DIM;
    const int do_q = (quant_bits > 0u && quant_bits < 32u);

    float q_emb[KONT_OPENJEV_SET_DIM];
    float opts[KONT_IDWR_MAX_OPTIONS * KONT_OPENJEV_SET_DIM];
    float norm_buf[KONT_IDWR_MAX_OPTIONS * KONT_OPENJEV_SET_DIM];
    float qkv[KONT_IDWR_MAX_OPTIONS * 3u * KONT_OPENJEV_SET_DIM];
    float attn_out[KONT_IDWR_MAX_OPTIONS * KONT_OPENJEV_SET_DIM];
    float proj_out[KONT_IDWR_MAX_OPTIONS * KONT_OPENJEV_SET_DIM];
    float ffn_mid[KONT_IDWR_MAX_OPTIONS * KONT_OPENJEV_FFN_DIM];

    const float *qpw = do_q ? oj_quantize_copy(h->q_proj_w, (size_t)D * H, quant_bits) : h->q_proj_w;
    const float *opw = do_q ? oj_quantize_copy(h->o_proj_w, (size_t)D * H, quant_bits) : h->o_proj_w;
    oj_linear_f32(question_h, qpw, h->q_proj_b, 1u, D, H, q_emb);
    oj_linear_f32(option_h,   opw, h->o_proj_b, K,  D, H, opts);
    if (do_q) { free((void *)qpw); free((void *)opw); }

    /* options = option_projection(option_features) + question.unsqueeze(1) */
    for (uint32_t k = 0u; k < K; ++k) {
        float *ok = opts + (size_t)k * D;
        for (uint32_t d = 0u; d < D; ++d) ok[d] += q_emb[d];
    }

    const double inv_sqrt_hd = 1.0 / sqrt((double)HD);
    for (uint32_t l = 0u; l < KONT_OPENJEV_SET_LAYERS; ++l) {
        const openjev_block_t *blk = &h->blocks[l];
        oj_layernorm_f32(opts, blk->attn_norm_w, blk->attn_norm_b, K, D, norm_buf);

        const float *ipw = do_q ? oj_quantize_copy(blk->in_proj_w,  3u * (size_t)D * D, quant_bits) : blk->in_proj_w;
        const float *op2 = do_q ? oj_quantize_copy(blk->out_proj_w, (size_t)D * D, quant_bits)      : blk->out_proj_w;
        oj_linear_f32(norm_buf, ipw, blk->in_proj_b, K, 3u * D, D, qkv);

        /* Multi-head unpositioned bidirectional attention across K options */
        for (uint32_t i = 0u; i < K; ++i) {
            const float *qi_all = qkv + (size_t)i * (3u * D);
            float *out_i = attn_out + (size_t)i * D;
            for (uint32_t hd = 0u; hd < NH; ++hd) {
                const float *qi = qi_all + (size_t)hd * HD;
                double sc[KONT_IDWR_MAX_OPTIONS];
                double smax = -1e300;
                for (uint32_t j = 0u; j < K; ++j) {
                    const float *kj = qkv + (size_t)j * (3u * D) + D + (size_t)hd * HD;
                    double dot = 0.0;
                    for (uint32_t d = 0u; d < HD; ++d) dot += (double)qi[d] * (double)kj[d];
                    sc[j] = dot * inv_sqrt_hd;
                    if (sc[j] > smax) smax = sc[j];
                }
                double denom = 0.0;
                for (uint32_t j = 0u; j < K; ++j) {
                    sc[j] = exp(sc[j] - smax);
                    denom += sc[j];
                }
                double inv_den = (denom > 0.0) ? (1.0 / denom) : (1.0 / (double)K);
                for (uint32_t d = 0u; d < HD; ++d) {
                    double acc = 0.0;
                    for (uint32_t j = 0u; j < K; ++j) {
                        const float *vj = qkv + (size_t)j * (3u * D) + 2u * D + (size_t)hd * HD;
                        acc += (sc[j] * inv_den) * (double)vj[d];
                    }
                    out_i[(size_t)hd * HD + d] = (float)acc;
                }
            }
        }
        oj_linear_f32(attn_out, op2, blk->out_proj_b, K, D, D, proj_out);
        if (do_q) { free((void *)ipw); free((void *)op2); }
        for (size_t i = 0; i < (size_t)K * D; ++i) opts[i] += proj_out[i];

        /* Pre-LN + FFN (512 -> 2048 -> GELU -> 512) + residual */
        oj_layernorm_f32(opts, blk->ffn_norm_w, blk->ffn_norm_b, K, D, norm_buf);
        const float *f0w = do_q ? oj_quantize_copy(blk->ffn0_w, (size_t)F * D, quant_bits) : blk->ffn0_w;
        const float *f2w = do_q ? oj_quantize_copy(blk->ffn2_w, (size_t)D * F, quant_bits) : blk->ffn2_w;
        oj_linear_f32(norm_buf, f0w, blk->ffn0_b, K, F, D, ffn_mid);
        for (size_t i = 0; i < (size_t)K * F; ++i) ffn_mid[i] = oj_gelu_exact(ffn_mid[i]);
        oj_linear_f32(ffn_mid, f2w, blk->ffn2_b, K, D, F, proj_out);
        if (do_q) { free((void *)f0w); free((void *)f2w); }
        for (size_t i = 0; i < (size_t)K * D; ++i) opts[i] += proj_out[i];
    }

    /* Algebraically folded bilinear compatibility scoring:
     *   c_q = M_compat * q_emb  (computed ONCE per wave, 0 per-option [512x512] GEMM!)
     *   logit[k] = <c_q, opts[k]> / temperature */
    float cq[KONT_OPENJEV_SET_DIM];
    const float *mcw = do_q ? oj_quantize_copy(h->m_compat, (size_t)D * D, quant_bits) : h->m_compat;
    oj_linear_f32(q_emb, mcw, NULL, 1u, D, D, cq);
    if (do_q) free((void *)mcw);

    double logits[KONT_IDWR_MAX_OPTIONS];
    double max_l = -1e300;
    double inv_t = 1.0 / (double)temperature;
    for (uint32_t k = 0u; k < K; ++k) {
        const float *ok = opts + (size_t)k * D;
        double dot = 0.0;
        for (uint32_t d = 0u; d < D; ++d) dot += (double)cq[d] * (double)ok[d];
        logits[k] = dot * inv_t;
        if (logits[k] > max_l) max_l = logits[k];
    }

    memset(out_res, 0, sizeof(*out_res));
    double sum_e = 0.0, exps[KONT_IDWR_MAX_OPTIONS];
    for (uint32_t k = 0u; k < K; ++k) {
        exps[k] = exp(logits[k] - max_l);
        sum_e += exps[k];
    }
    double inv_s = (sum_e > 0.0) ? (1.0 / sum_e) : (1.0 / (double)K);
    double ent = 0.0, best_p = -1.0;
    uint32_t best_slot = 0u;
    for (uint32_t k = 0u; k < K; ++k) {
        double p = exps[k] * inv_s;
        out_res->probs[k] = (float)p;
        if (p > 1e-12) ent -= p * log(p);
        if (p > best_p) { best_p = p; best_slot = k; }
    }
    double max_ent = log((double)K);
    double conf = (max_ent > 0.0) ? (1.0 - ent / max_ent) : 1.0;
    if (conf < 0.0) conf = 0.0;
    if (conf > 1.0) conf = 1.0;
    out_res->confidence  = (float)conf;
    out_res->chosen_slot = best_slot;
    out_res->num_options = K;
    out_res->flags       = 1u;
    return 1;
}

int32_t kont_openjev_head_eval_f32(const kont_openjev_head_t *head,
                                   const float *question_h,
                                   const float *option_h,
                                   uint32_t num_options,
                                   float temperature,
                                   kont_idwr_result_t *out_res) {
    return openjev_head_eval_impl(head, question_h, option_h, num_options, temperature, 32u, out_res);
}

int32_t kont_openjev_head_eval_quant_f32(const kont_openjev_head_t *head,
                                         const float *question_h,
                                         const float *option_h,
                                         uint32_t num_options,
                                         float temperature,
                                         uint32_t quant_bits,
                                         kont_idwr_result_t *out_res) {
    return openjev_head_eval_impl(head, question_h, option_h, num_options, temperature, quant_bits, out_res);
}

int32_t kont_idwr_extract_normed_hidden(const struct kont_model *model,
                                        const struct kont_batch_ctx *bc,
                                        uint32_t row_idx,
                                        float *out_h) {
    if (!model || !bc || !bc->X || !model->rms_final || !out_h) return 0;
    if (row_idx >= bc->max_batch) return 0;
    const uint32_t H = model->hidden_dim;
    const float *x = bc->X + (size_t)row_idx * H;
    double ss = 0.0;
    for (uint32_t i = 0u; i < H; ++i) {
        double v = (double)x[i];
        ss += v * v;
    }
    float inv_rms = (float)(1.0 / sqrt(ss / (double)H + (double)model->rms_eps));
    for (uint32_t i = 0u; i < H; ++i) {
        out_h[i] = x[i] * inv_rms * model->rms_final[i];
    }
    return 1;
}
