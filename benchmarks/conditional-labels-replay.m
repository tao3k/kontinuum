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
