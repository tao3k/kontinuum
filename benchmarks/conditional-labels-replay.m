// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Replay existing Metal encoders with privately retained residuals and original row IDs.
#include "metal_internal.h"
#include "first-layout.h"
#import "shaders_gemm.h"
#import "shaders_dequant_traits.h"
#import "shaders_quant_ext.h"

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

static LabelHeadWorkspace *open_label_worker(const kont_model_t *m, unsigned batch, unsigned width) {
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
        ws->x = [rt->device newBufferWithLength:batch*n options:opts];
        ws->xb = [rt->device newBufferWithLength:batch*n options:opts];
        ws->output = [rt->device newBufferWithLength:(size_t)batch * width * sizeof(float) options:opts];
        if (!ws->norm || !ws->x || !ws->xb || !ws->output) return NULL;
        return ws;
    }
}
void *label_head_open(const kont_model_t *m) {
    return m ? (__bridge_retained void *)open_label_worker(m, 1, m->vocab_size) : NULL;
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

// The existing 8x16 tile passes W to its loader unchanged. Give each lane
// the base of its selected physical row. Padded columns keep the loader's
// zero-fill behavior. The Q8 dequantizer and MMA reduction are shared.
static NSString *const indexedQ8Entry = @R"(
struct KontSelectedQ8Row {
    static inline void load_16(device const uchar* row, ulong offset, uint ng, uint N,
                               uint k, uint K, uint halfRow, threadgroup float* dst) {
        KontQ80Loader::load_16(row, offset, 0u, uint(ng < N), k, K, halfRow, dst);
    }
};
kernel void kont_bench_q8_indexed(device const float* A [[buffer(0)]],
    device const uchar* head [[buffer(1)]], device float* C [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]], device const uint* ids [[buffer(4)]],
    uint2 group [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
    uint column = group.x * 16u + (lane >> 1u);
    uint id = column < p.N ? ids[column] : 0u;
    device const uchar* row = head + ulong(id) * ulong(p.K / 32u) * 34ul;
    threadgroup float sA[8][36]; threadgroup float sW[16][36];
    kont_msl_ext_gemm_1sg_8x16_body<KontSelectedQ8Row>(A,row,C,p,group,lane,sA,sW);
}
kernel void kont_bench_q8_indexed_8x32(device const float* A [[buffer(0)]],
    device const uchar* head [[buffer(1)]], device float* C [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]], device const uint* ids [[buffer(4)]],
    uint2 group [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sg [[simdgroup_index_in_threadgroup]]) {
    uint column = group.x * 32u + (tid >> 2u);
    uint id = column < p.N ? ids[column] : 0u;
    device const uchar* row = head + ulong(id) * ulong(p.K / 32u) * 34ul;
    threadgroup float sA[8][68]; threadgroup float sW[32][68];
    kont_msl_ext_gemm_8x32_body<KontSelectedQ8Row>(A,row,C,p,group,tid,sg,sA,sW);
}
)";

@interface LayoutWorker : NSObject {
@public
    LabelHeadWorkspace *base;
    id<MTLBuffer> ids, packed;
    id<MTLComputePipelineState> indexed, indexedWide;
    LayoutMode mode;
    unsigned width, first, rotation;
    int slotIds[LayoutMaxIds];
    uint64_t version, readSerial;
    size_t boundPayload;
    LayoutRead submitted;
    id<MTLCommandBuffer> pending;
    id<MTLSharedEvent> gate;
}
@end
@implementation LayoutWorker
@end

void *layout_worker_open(const kont_model_t *m, size_t *capacity) {
    @autoreleasepool {
        LayoutWorker *w = [LayoutWorker new];
        w->base = open_label_worker(m, LayoutMaxBatch, LayoutMaxSpan);
        if (!w->base || !capacity) return NULL;
        id<MTLDevice> dev = kont_metal_rt_get()->device;
        MTLCompileOptions *opts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
        NSString *source = [@[kKontinuumMslGemmPart,kKontinuumMslDequantTraitsPart,
                              kKontinuumMslQuantExtPart,indexedQ8Entry] componentsJoinedByString:@""];
        NSError *error = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:source options:opts error:&error];
        if (!lib) { NSLog(@"Indexed Q8 compilation: %@", error); return NULL; }
        w->indexed = kont_metal_compile_pso(dev,lib,@"kont_bench_q8_indexed");
        w->indexedWide = kont_metal_compile_pso(dev,lib,@"kont_bench_q8_indexed_8x32");
        w->ids = [dev newBufferWithLength:LayoutMaxIds*sizeof(uint32_t) options:MTLResourceStorageModeShared];
        w->packed = [dev newBufferWithLength:LayoutMaxIds*w->base->stride options:MTLResourceStorageModeShared];
        if (!w->indexed || !w->indexedWide || !w->ids || !w->packed) return NULL;
        *capacity = w->base->x.length + w->base->xb.length + w->base->norm.length +
                    w->base->output.length + w->ids.length + w->packed.length;
        return (__bridge_retained void *)w;
    }
}
void layout_open_gate(void *handle) {
    LayoutWorker *w = (__bridge LayoutWorker *)handle;
    if (w && w->gate) w->gate.signaledValue = 1;
}

void layout_worker_close(void *handle) {
    LayoutWorker *w = (__bridge_transfer LayoutWorker *)handle;
    if (w && w->pending) {
        layout_open_gate(handle);
        [w->pending waitUntilCompleted];
    }
}

LayoutStamp layout_stamp(void *handle) {
    LayoutWorker *w = (__bridge LayoutWorker *)handle;
    return (LayoutStamp){handle, w ? w->version : 0};
}

int layout_bind(void *handle, LayoutMode mode, const int *ids, unsigned count, unsigned *first) {
    LayoutWorker *w = (__bridge LayoutWorker *)handle;
    if (!w || w->pending || w->version==UINT64_MAX) return 0;
    w->width = 0; // Failed replacement invalidates the previous binding.
    if (!first || !ids || !count || count > LayoutMaxIds ||
        (mode != LayoutIndexed && mode != LayoutPacked && mode != LayoutSpan)) return 0;
    const kont_model_t *m = w->base->model;
    unsigned lo = m->vocab_size, hi = 0;
    for (unsigned j=0; j<count; ++j) {
        unsigned id = (unsigned)ids[j];
        if (id >= m->vocab_size) return 0;
        if (id < lo) lo = id;
        if (id > hi) hi = id;
    }
    if (mode == LayoutSpan && hi-lo+1 > LayoutMaxSpan) return 0;
    w->boundPayload = 0;
    if (mode == LayoutIndexed) {
        w->boundPayload = count*sizeof(uint32_t);
        memcpy(w->ids.contents,ids,w->boundPayload);
    }
    if (mode == LayoutPacked) {
        size_t stride = w->base->stride;
        for (unsigned j=0; j<count; ++j) {
            memcpy((char *)w->packed.contents+j*stride,
                   (const char *)m->wt_lm_head.data+(size_t)ids[j]*stride,stride);
            w->boundPayload += stride;
        }
    }
    w->first = mode == LayoutSpan ? lo : 0;
    w->width = mode == LayoutSpan ? hi-lo+1 : count;
    *first = w->first;
    w->mode = mode;
    memcpy(w->slotIds,ids,count*sizeof(*ids));
    w->rotation = 0;
    ++w->version;
    return 1;
}

size_t layout_bound_payload(void *handle) {
    LayoutWorker *w = (__bridge LayoutWorker *)handle;
    return w && w->width ? w->boundPayload : 0;
}

int layout_change(void *handle, LayoutStamp base, unsigned rotation, const LayoutEdit *edits,
                  unsigned count, size_t *written) {
    LayoutWorker *w = (__bridge LayoutWorker *)handle;
    if (!w || !written || base.owner!=handle || base.version!=w->version ||
        !w->width || w->mode==LayoutSpan || w->version==UINT64_MAX ||
        rotation>=w->width || count>w->width || (count && (!edits || w->pending))) return 0;
    const kont_model_t *model = w->base->model;
    uint64_t seen = 0;
    for (unsigned i=0; i<count; ++i) {
        LayoutEdit e = edits[i];
        if (e.slot>=w->width || w->slotIds[e.slot]!=e.before ||
            (unsigned)e.after>=model->vocab_size) return 0;
        uint64_t bit = UINT64_C(1) << e.slot;
        if (seen & bit) return 0;
        seen |= bit;
    }
    size_t bytes = 0;
    for (unsigned i=0; i<count; ++i) {
        LayoutEdit e = edits[i];
        if (e.before==e.after) continue;
        if (w->mode==LayoutIndexed) {
            ((uint32_t *)w->ids.contents)[e.slot] = (uint32_t)e.after;
            bytes += sizeof(uint32_t);
        } else {
            size_t stride = w->base->stride;
            memcpy((char *)w->packed.contents+e.slot*stride,
                   (const char *)model->wt_lm_head.data+(size_t)e.after*stride,stride);
            bytes += stride;
        }
        w->slotIds[e.slot] = e.after;
    }
    w->rotation = rotation;
    ++w->version;
    *written = bytes;
    return 1;
}

int layout_submit_read(void *handle, const float *residuals, unsigned batch, int gated, LayoutRead *read) {
    @autoreleasepool {
        LayoutWorker *w = (__bridge LayoutWorker *)handle;
        if (!w || !w->width || !residuals || !read || w->pending || w->readSerial==UINT64_MAX || !batch || batch > LayoutMaxBatch) return 0;
        LabelHeadWorkspace *b = w->base;
        unsigned h = b->model->hidden_dim;
        memcpy(b->x.contents,residuals,(size_t)batch*h*sizeof(float));
        kont_metal_runtime_t *rt = kont_metal_rt_get();
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLSharedEvent> gate = gated ? [rt->device newSharedEvent] : nil;
        if (gated && !gate) return 0;
        if (gate) [cb encodeWaitForEvent:gate value:1];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!enc) return 0;
        kont_metal_encode_rmsnorm_enc(rt,enc,b->x,b->norm,0,b->xb,batch,h,b->model->rms_eps);
        int ok = 1;
        if (w->mode == LayoutIndexed) {
            host_q4_gemm_params_t p = {0,batch,w->width,h,0};
            kont_ext_tile_plan_t tile;
            if (!kont_frontier_select_ext_tile(KONT_DTYPE_Q8_0,batch,w->width,h,&tile) ||
                (tile.tile_id!=KONT_EXT_TILE_1SG_8X16 && tile.tile_id!=KONT_EXT_TILE_8X32)) {
                [enc endEncoding];
                return 0;
            }
            [enc setComputePipelineState:tile.tile_id==KONT_EXT_TILE_8X32 ? w->indexedWide : w->indexed];
            [enc setBuffer:b->xb offset:0 atIndex:0];
            [enc setBuffer:b->mapping offset:b->weightOffset atIndex:1];
            [enc setBuffer:b->output offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc setBuffer:w->ids offset:0 atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(tile.grid_x,tile.grid_y,1)
                  threadsPerThreadgroup:MTLSizeMake(tile.tgx,1,1)];
        } else {
            BOOL span = w->mode == LayoutSpan;
            ok = kont_metal_encode_gemm_ext_off(rt,enc,b->xb,span ? b->mapping : w->packed,
                span ? b->weightOffset+w->first*b->stride : 0,b->output,KONT_DTYPE_Q8_0,0,batch,w->width,h);
        }
        [enc endEncoding];
        if (!ok) return 0;
        w->gate = gate;
        w->pending = cb;
        *read = (LayoutRead){layout_stamp(handle),w->rotation,w->width,++w->readSerial};
        w->submitted = *read;
        [cb commit];
        return 1;
    }
}

const float *layout_receive(void *handle, const LayoutRead *read) {
    LayoutWorker *w = (__bridge LayoutWorker *)handle;
    if (!w || !read || !w->pending || read->stamp.owner!=handle ||
        read->serial!=w->submitted.serial || read->stamp.version!=w->submitted.stamp.version ||
        read->rotation!=w->submitted.rotation || read->pitch!=w->submitted.pitch) return NULL;
    [w->pending waitUntilCompleted];
    BOOL ok = w->pending.status==MTLCommandBufferStatusCompleted;
    w->pending = nil;
    w->gate = nil;
    return ok ? w->base->output.contents : NULL;
}

const float *layout_scores(void *handle, const float *residuals, unsigned batch, unsigned *pitch) {
    LayoutRead read;
    if (!pitch || !layout_submit_read(handle,residuals,batch,0,&read)) return NULL;
    *pitch = read.pitch;
    return layout_receive(handle,&read);
}
