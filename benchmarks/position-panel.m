// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#import "metal_internal.h"
#import "position-panel.h"

@interface PositionProjection : NSObject {
@public
    id<MTLBuffer> x, normalized, weights, scores;
}
@end
@implementation PositionProjection
@end

@interface PositionPlan : NSObject {
@public
    NSArray<PositionProjection *> *lanes;
    id<MTLBuffer> norm;
    unsigned batch, width, hidden;
    float epsilon;
}
@end
@implementation PositionPlan
@end

void *position_plan_open(const kont_model_t *m, const int *ids, unsigned columns,
                         int rectangle, size_t *requested, size_t *allocated, size_t *packed) {
    @autoreleasepool {
        kont_metal_runtime_t *rt = kont_metal_rt_get();
        if (!rt || !m || !ids || !columns || columns > POSITION_COUNT * POSITION_LABELS ||
            (!rectangle && columns != POSITION_LABELS) || !requested || !allocated || !packed) return NULL;
        const kont_weight_tensor_t *w = &m->wt_lm_head;
        if (!w->data || !m->rms_final || w->scale_inv || w->dtype != KONT_DTYPE_Q8_0 ||
            w->cols != m->hidden_dim || w->cols % 32 || w->rows != m->vocab_size) return NULL;
        size_t stride = (w->cols / 32u) * 34u;
        if (w->byte_len != w->rows * stride) return NULL;
        PositionPlan *p = [PositionPlan new];
        p->batch = rectangle ? POSITION_COUNT : 1;
        p->width = columns;
        p->hidden = w->cols;
        p->epsilon = m->rms_eps;
        size_t hbytes = sizeof(float) * p->hidden;
        MTLResourceOptions opts = MTLResourceStorageModeShared;
        p->norm = [rt->device newBufferWithBytes:m->rms_final length:hbytes options:opts];
        if (!p->norm) return NULL;
        NSMutableArray *lanes = [NSMutableArray array];
        NSMutableDictionary *weightCache = [NSMutableDictionary dictionary];
        NSMutableArray *buffers = [NSMutableArray arrayWithObject:p->norm];
        *packed = 0;
        for (unsigned j = 0; j < POSITION_COUNT / p->batch; ++j) {
            const int *selected = ids + j * columns;
            NSData *key = [NSData dataWithBytes:selected length:columns * sizeof(int)];
            PositionProjection *lane = [PositionProjection new];
            lane->weights = weightCache[key];
            if (!lane->weights) {
                lane->weights = [rt->device newBufferWithLength:columns * stride options:opts];
                if (!lane->weights) return NULL;
                for (unsigned k = 0; k < columns; ++k) {
                    if (selected[k] < 0 || (unsigned)selected[k] >= w->rows) return NULL;
                    memcpy((char *)lane->weights.contents + k * stride,
                           (const char *)w->data + (size_t)selected[k] * stride, stride);
                }
                weightCache[key] = lane->weights;
                [buffers addObject:lane->weights];
                *packed += columns * stride;
            }
            lane->x = [rt->device newBufferWithLength:p->batch * hbytes options:opts];
            lane->normalized = [rt->device newBufferWithLength:p->batch * hbytes options:opts];
            lane->scores = [rt->device newBufferWithLength:p->batch * columns * sizeof(float) options:opts];
            if (!lane->x || !lane->normalized || !lane->scores) return NULL;
            [lanes addObject:lane];
            [buffers addObjectsFromArray:@[lane->x, lane->normalized, lane->scores]];
        }
        p->lanes = lanes;
        *requested = 0;
        *allocated = 0;
        for (id<MTLBuffer> buf in buffers) {
            *requested += buf.length;
            *allocated += buf.allocatedSize;
        }
        return (__bridge_retained void *)p;
    }
}

void position_plan_close(void *handle) { (void)(__bridge_transfer PositionPlan *)handle; }

int position_plan_run(void *handle, unsigned first, unsigned count,
                      const float *residuals, float *output) {
    @autoreleasepool {
        PositionPlan *p = (__bridge PositionPlan *)handle;
        if (!p || !count || first >= POSITION_COUNT || count > POSITION_COUNT - first ||
            first % p->batch || count % p->batch || !residuals || !output) return 0;
        kont_metal_runtime_t *rt = kont_metal_rt_get();
        id<MTLCommandBuffer> command = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
        if (!enc) return 0;
        for (unsigned j = first; j < first + count; j += p->batch) {
            PositionProjection *lane = p->lanes[j / p->batch];
            memcpy(lane->x.contents, residuals + j * p->hidden, lane->x.length);
            kont_metal_encode_rmsnorm_enc(rt, enc, lane->x, p->norm, 0, lane->normalized,
                                          p->batch, p->hidden, p->epsilon);
            if (!kont_metal_encode_gemm_ext(rt, enc, lane->normalized, lane->weights, lane->scores,
                                            KONT_DTYPE_Q8_0, p->batch, p->width, p->hidden)) {
                [enc endEncoding];
                return 0;
            }
        }
        [enc endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) return 0;
        for (unsigned j = first; j < first + count; j += p->batch) {
            PositionProjection *lane = p->lanes[j / p->batch];
            memcpy(output + j * p->width, lane->scores.contents, lane->scores.length);
        }
        return 1;
    }
}
