// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Replay existing Metal encoders with privately retained residuals and original row IDs.
#include "metal_internal.h"

int label_replay_q8(const kont_model_t *m, const float *residual, const int *ids,
                    unsigned count, float *out) {
    @autoreleasepool {
        kont_metal_runtime_t *rt = kont_metal_rt_get();
        const kont_weight_tensor_t *w = &m->wt_lm_head;
        unsigned h = m->hidden_dim;
        if (!rt || !count || !out || !ids || !residual || !m->rms_final ||
            w->dtype != KONT_DTYPE_Q8_0 || !w->data || w->cols != h || h % 32 ||
            w->rows != m->vocab_size || w->scale_inv) return 0;
        size_t stride = (h / 32u) * 34u;
        if (stride * w->rows != w->byte_len) return 0;
        id<MTLDevice> dev = rt->device;
        MTLResourceOptions opts = MTLResourceStorageModeShared;
        id<MTLBuffer> x = [dev newBufferWithBytes:residual length:h * sizeof(float) options:opts];
        id<MTLBuffer> norm = [dev newBufferWithBytes:m->rms_final length:h * sizeof(float) options:opts];
        id<MTLBuffer> xb = [dev newBufferWithLength:h * sizeof(float) options:opts];
        id<MTLBuffer> head = [dev newBufferWithLength:stride * count options:opts];
        id<MTLBuffer> scores = [dev newBufferWithLength:count * sizeof(float) options:opts];
        if (!x || !norm || !xb || !head || !scores) return 0;
        for (unsigned i = 0; i < count; ++i) {
            if (ids[i] < 0 || (unsigned)ids[i] >= w->rows) return 0;
            memcpy((uint8_t *)head.contents + i * stride,
                (const uint8_t *)w->data + (size_t)ids[i] * stride, stride);
        }
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!enc) return 0;
        kont_metal_encode_rmsnorm_enc(rt, enc, x, norm, 0, xb, 1, h, m->rms_eps);
        int ok = kont_metal_encode_gemm_ext(rt, enc, xb, head, scores, w->dtype, 1, count, h);
        [enc endEncoding];
        if (!ok) return 0;
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out, scores.contents, sizeof(float) * count);
        return 1;
    }
}

// One serial research worker. The model owns the mapping for the lifetime of
// this object. Its output is scratch shared across positions, including full
// replay, and a caller must consume it before the next call.
@interface LabelHeadWorkspace : NSObject {
@public
    id<MTLBuffer> mapping, norm, x, xb, output;
    NSUInteger weightOffset, stride;
    const kont_model_t *model;
}
@end
@implementation LabelHeadWorkspace
@end

void *label_head_open(const kont_model_t *m) {
    @autoreleasepool {
        kont_metal_runtime_t *rt = kont_metal_rt_get();
        if (!m || !rt || !m->mmap_base || !m->rms_final) return NULL;
        const kont_weight_tensor_t *w = &m->wt_lm_head;
        if (!w->data || w->dtype != KONT_DTYPE_Q8_0 || w->scale_inv ||
            w->cols != m->hidden_dim || w->cols % 32 || w->rows != m->vocab_size) return NULL;
        uintptr_t base = (uintptr_t)m->mmap_base, weight = (uintptr_t)w->data;
        size_t stride = (w->cols / 32u) * 34u;
        if (weight < base || weight - base > m->mmap_size ||
            w->byte_len != w->rows * stride || w->byte_len > m->mmap_size - (weight - base)) return NULL;
        // Use the production mmap wrapping checks and the original weight offset.
        kont_metal_ctx_t mc = {0};
        kont_metal_mmap_weights_init(rt->device, &mc, m);
        if (!mc.mmap_weights_buf) return NULL;
        LabelHeadWorkspace *ws = [LabelHeadWorkspace new];
        ws->model = m;
        ws->mapping = mc.mmap_weights_buf;
        ws->weightOffset = weight - base;
        ws->stride = stride;
        size_t n = m->hidden_dim * sizeof(float);
        MTLResourceOptions opts = MTLResourceStorageModeShared;
        ws->norm = [rt->device newBufferWithBytes:m->rms_final length:n options:opts];
        ws->x = [rt->device newBufferWithLength:n options:opts];
        ws->xb = [rt->device newBufferWithLength:n options:opts];
        ws->output = [rt->device newBufferWithLength:m->vocab_size * sizeof(float) options:opts];
        if (!ws->norm || !ws->x || !ws->xb || !ws->output) return NULL;
        return (__bridge_retained void *)ws;
    }
}
void label_head_close(void *handle) {
    (void)(__bridge_transfer LabelHeadWorkspace *)handle;
}
const float *label_head_range(void *handle, const float *residual, unsigned first, unsigned count) {
    @autoreleasepool {
        LabelHeadWorkspace *ws = (__bridge LabelHeadWorkspace *)handle;
        if (!ws || !residual) return NULL;
        const kont_model_t *m = ws->model;
        if (!count || first >= m->vocab_size || count > m->vocab_size - first) return NULL;
        kont_metal_runtime_t *rt = kont_metal_rt_get();
        memcpy(ws->x.contents, residual, m->hidden_dim * sizeof(float));
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!enc) return NULL;
        kont_metal_encode_rmsnorm_enc(rt, enc, ws->x, ws->norm, 0, ws->xb, 1, m->hidden_dim, m->rms_eps);
        int ok = kont_metal_encode_gemm_ext_off(rt,enc,ws->xb,ws->mapping,
            ws->weightOffset + (NSUInteger)first * ws->stride,ws->output,
            KONT_DTYPE_Q8_0,0,1,count,m->hidden_dim);
        [enc endEncoding];
        if (!ok) return NULL;
        [cb commit];
        [cb waitUntilCompleted];
        return cb.status == MTLCommandBufferStatusCompleted ? ws->output.contents : NULL;
    }
}
