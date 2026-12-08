/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Zero-Graph Blind Metal 3 Device & Dispatch-Tape Actuator
 * (`metal_device_actuator.m`).
 *
 * Architectural Boundary Contract (`policy_bits == 0`):
 *   - ZERO computation-graph concepts, ZERO ML opcodes, ZERO hardcoded kernel
 *     names, ZERO model/layer/KV/recurrent/wave/sampling logic!
 *   - Executes ONLY raw UMA buffers, zero-copy weight handles, Scheme-provided
 *     shader libraries / PSOs, and packed 256-byte POD dispatch/blit tapes.
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import "metal_device_internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>

kont_gpu_device_t *kont_gpu_dev_create(kont_gguf_store_t *store) {
    id<MTLDevice> dev = (store && store->dev) ? store->dev : MTLCreateSystemDefaultDevice();
    if (!dev) return NULL;
    @autoreleasepool {
        kont_gpu_device_t *d = (kont_gpu_device_t *)calloc(1u, sizeof(*d));
        if (!d) return NULL;
        d->store = store;
        d->dev   = dev;
        d->queue = [d->dev newCommandQueue];
        d->dummy_buf = [d->dev newBufferWithLength:4096u options:MTLResourceStorageModeShared];
        if (!d->queue || !d->dummy_buf) {
            kont_gpu_dev_close(d);
            return NULL;
        }
        memset([d->dummy_buf contents], 0, 4096u);
        return d;
    }
}

void kont_gpu_dev_close(kont_gpu_device_t *d) {
    if (!d) return;
    @autoreleasepool {
        kont_gpu_dev_release_tickets(d);
        for (uint32_t i = 0u; i < d->n_bufs; ++i) d->bufs[i] = nil;
        for (uint32_t i = 0u; i < KONT_GPU_MAX_LIB_SLOTS; ++i) d->libs[i] = nil;
        for (uint32_t i = 0u; i < d->n_dyn_psos && i < KONT_GPU_MAX_DYN_PSOS; ++i) d->dyn_psos[i] = nil;
        d->dummy_buf = nil;
        d->queue = nil;
        d->dev = nil;
        free(d);
    }
}

int32_t kont_gpu_dev_alloc_buf(kont_gpu_device_t *d, uint64_t n_bytes, uint32_t storage_kind) {
    if (!d || n_bytes == 0ULL || d->n_bufs >= KONT_DEV_MAX_BUFS) return -1;
    @autoreleasepool {
        MTLResourceOptions opts = (storage_kind == 1u)
            ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared;
        id<MTLBuffer> b = [d->dev newBufferWithLength:(NSUInteger)n_bytes options:opts];
        if (!b) return -1;
        if (storage_kind == 0u) memset([b contents], 0, (size_t)n_bytes);
        uint32_t id = d->n_bufs++;
        d->bufs[id] = b;
        return (int32_t)id;
    }
}

uint64_t kont_gpu_dev_buf_bytes(const kont_gpu_device_t *d, uint32_t buf_id) {
    if (!d || buf_id >= d->n_bufs || !d->bufs[buf_id]) return 0ULL;
    return (uint64_t)d->bufs[buf_id].length;
}

int32_t kont_gpu_dev_bind_weight(kont_gpu_device_t *d, const char *tensor_name,
                                 uint64_t out_info_2[2]) {
    if (!d || !d->store || !tensor_name || d->n_weights >= KONT_DEV_MAX_WEIGHTS) return -1;
    kont_gpu_wref_t wr;
    if (!kont_gguf_store_ensure_gpu_tensor(d->store, tensor_name, &wr)) return -1;
    uint32_t id = d->n_weights++;
    d->weights[id] = wr;
    if (out_info_2) {
        out_info_2[0] = (uint64_t)wr.ggml_type;
        out_info_2[1] = wr.n_bytes;
    }
    return (int32_t)id;
}

int32_t kont_gpu_dev_write_buf(kont_gpu_device_t *d, uint32_t buf_id,
                               uint64_t off, const void *src, uint64_t nb) {
    if (!d || !src || buf_id >= d->n_bufs || !d->bufs[buf_id]) return -1;
    if (off + nb > (uint64_t)d->bufs[buf_id].length) return -2;
    void *dst = [d->bufs[buf_id] contents];
    if (!dst) return -3;
    memcpy((uint8_t *)dst + off, src, (size_t)nb);
    return 0;
}

int32_t kont_gpu_dev_read_buf(kont_gpu_device_t *d, uint32_t buf_id,
                              uint64_t off, void *dst, uint64_t nb) {
    if (!d || !dst || buf_id >= d->n_bufs || !d->bufs[buf_id]) return -1;
    if (off + nb > (uint64_t)d->bufs[buf_id].length) return -2;
    const void *src = [d->bufs[buf_id] contents];
    if (!src) return -3;
    memcpy(dst, (const uint8_t *)src + off, (size_t)nb);
    return 0;
}

int32_t kont_gpu_dev_copy_buf(kont_gpu_device_t *sd, uint32_t sb, uint64_t so,
                              kont_gpu_device_t *dd, uint32_t db, uint64_t doff,
                              uint64_t nb) {
    if (!sd || !dd || sb >= sd->n_bufs || db >= dd->n_bufs) return -1;
    id<MTLBuffer> sbuf = sd->bufs[sb], dbuf = dd->bufs[db];
    if (!sbuf || !dbuf) return -2;
    if (so + nb > (uint64_t)sbuf.length || doff + nb > (uint64_t)dbuf.length) return -3;
    void *sp = [sbuf contents], *dp = [dbuf contents];
    if (sp && dp) {
        memcpy((uint8_t *)dp + doff, (const uint8_t *)sp + so, (size_t)nb);
        return 0;
    }
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [dd->queue commandBuffer];
        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
        [bl copyFromBuffer:sbuf sourceOffset:(NSUInteger)so
                  toBuffer:dbuf destinationOffset:(NSUInteger)doff size:(NSUInteger)nb];
        [bl endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (cb.status == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

int32_t kont_gpu_dev_load_library(kont_gpu_device_t *d, uint32_t lib_slot,
                                  const char *shader_src) {
    if (!d || !shader_src || lib_slot >= KONT_GPU_MAX_LIB_SLOTS) return -1;
    @autoreleasepool {
        NSString *src = [NSString stringWithUTF8String:shader_src];
        if (!src) return -2;
        MTLCompileOptions *opts = [MTLCompileOptions new];
        NSError *err = nil;
        id<MTLLibrary> lib = [d->dev newLibraryWithSource:src options:opts error:&err];
        if (!lib) {
            fprintf(stderr, "[gpu-dev] shader library slot=%u compile failed: %s\n",
                    lib_slot, err ? err.localizedDescription.UTF8String : "unknown");
            return -3;
        }
        d->libs[lib_slot] = lib;
        return 0;
    }
}

int32_t kont_gpu_dev_compile_pso(kont_gpu_device_t *d, const char *shader_src,
                                 const char *fn_name) {
    if (!d || !shader_src || !fn_name || d->n_dyn_psos >= KONT_GPU_MAX_DYN_PSOS) return -1;
    @autoreleasepool {
        NSError *err = nil;
        MTLCompileOptions *opts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
        NSString *src = [NSString stringWithUTF8String:shader_src];
        if (!src) return -2;
        id<MTLLibrary> lib = [d->dev newLibraryWithSource:src options:opts error:&err];
        if (!lib) {
            fprintf(stderr, "[gpu-dev] compile_pso (%s) failed: %s\n",
                    fn_name, err ? err.localizedDescription.UTF8String : "?");
            return -3;
        }
        id<MTLFunction> fn = [lib newFunctionWithName:[NSString stringWithUTF8String:fn_name]];
        if (!fn) return -4;
        id<MTLComputePipelineState> pso = [d->dev newComputePipelineStateWithFunction:fn error:&err];
        if (!pso) return -5;
        uint32_t id = d->n_dyn_psos++;
        d->dyn_psos[id] = pso;
        return (int32_t)id;
    }
}

int32_t kont_gpu_dev_resolve_pso(kont_gpu_device_t *d, uint32_t lib_slot,
                                 const char *fn_name,
                                 int32_t has_c0, uint32_t c0,
                                 int32_t has_c1, uint32_t c1) {
    if (!d || !fn_name || lib_slot >= KONT_GPU_MAX_LIB_SLOTS ||
        !d->libs[lib_slot] || d->n_dyn_psos >= KONT_GPU_MAX_DYN_PSOS) return -1;
    @autoreleasepool {
        NSError *err = nil;
        NSString *ns = [NSString stringWithUTF8String:fn_name];
        if (!ns) return -2;
        id<MTLFunction> fn = nil;
        if (has_c0 || has_c1) {
            MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
            if (has_c0) { [fc setConstantValue:&c0 type:MTLDataTypeUInt atIndex:0]; }
            if (has_c1) { bool vb = (c1 != 0u); [fc setConstantValue:&vb type:MTLDataTypeBool atIndex:1]; }
            fn = [d->libs[lib_slot] newFunctionWithName:ns constantValues:fc error:&err];
        } else {
            fn = [d->libs[lib_slot] newFunctionWithName:ns];
        }
        if (!fn) {
            fprintf(stderr, "[gpu-dev] resolve_pso fn=%s slot=%u c0=%u failed: %s\n",
                    fn_name, lib_slot, c0, err ? err.localizedDescription.UTF8String : "not found");
            return -3;
        }
        id<MTLComputePipelineState> pso = [d->dev newComputePipelineStateWithFunction:fn error:&err];
        if (!pso) return -4;
        uint32_t id = d->n_dyn_psos++;
        d->dyn_psos[id] = pso;
        return (int32_t)id;
    }
}

static inline id<MTLBuffer> dev_resolve_handle(kont_gpu_device_t *d, uint32_t h, NSUInteger *base_off) {
    uint32_t tag = h & KONT_GPU_BUF_TAG_MASK;
    uint32_t idx = h & KONT_GPU_BUF_IDX_MASK;
    *base_off = 0u;
    if (tag == KONT_GPU_BUF_WEIGHT) {
        if (idx < d->n_weights) {
            const kont_gpu_wref_t *w = &d->weights[idx];
            *base_off = (NSUInteger)w->off;
            return d->store->chunks[w->chunk];
        }
        return d->dummy_buf;
    }
    return (idx < d->n_bufs && d->bufs[idx]) ? d->bufs[idx] : d->dummy_buf;
}

int32_t kont_gpu_dev_submit_tape(kont_gpu_device_t *d,
                                 const void *tape_bytes,
                                 uint32_t n_dispatches) {
    if (!d || (!tape_bytes && n_dispatches > 0u)) return -1;
    int32_t slot = -1;
    for (uint32_t k = 0u; k < KONT_DEV_MAX_TICKETS; ++k) {
        uint32_t cand = (d->ticket_next + k) % KONT_DEV_MAX_TICKETS;
        if (!d->ticket_active[cand]) {
            slot = (int32_t)cand;
            d->ticket_next = (cand + 1u) % KONT_DEV_MAX_TICKETS;
            break;
        }
    }
    if (slot < 0) return -6;
    @autoreleasepool {
        const kont_gpu_dispatch_t *ds = (const kont_gpu_dispatch_t *)tape_bytes;
        id<MTLCommandBuffer> cb = [d->queue commandBuffer];
        if (!cb) return -7;
        id<MTLComputeCommandEncoder> enc = nil;
        for (uint32_t i = 0u; i < n_dispatches; ++i) {
            const kont_gpu_dispatch_t *c = &ds[i];
            if (c->kind == KONT_GPU_DISP_BLIT_COPY) {
                if (enc) { [enc endEncoding]; enc = nil; }
                NSUInteger so = 0u, doff = 0u;
                id<MTLBuffer> sb = dev_resolve_handle(d, c->buf_ids[0], &so);
                id<MTLBuffer> db = dev_resolve_handle(d, c->buf_ids[1], &doff);
                so += (NSUInteger)c->buf_off[0];
                doff += (NSUInteger)c->buf_off[1];
                NSUInteger max_sz = (so < sb.length && doff < db.length)
                    ? ((sb.length - so < db.length - doff) ? (sb.length - so) : (db.length - doff)) : 0u;
                NSUInteger sz = (c->grid[0] == 0u) ? max_sz : (NSUInteger)c->grid[0];
                if (sz > 0u && sz <= max_sz) {
                    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                    [bl copyFromBuffer:sb sourceOffset:so toBuffer:db destinationOffset:doff size:sz];
                    [bl endEncoding];
                }
                continue;
            }
            if (c->kind == KONT_GPU_DISP_BLIT_ZERO) {
                if (enc) { [enc endEncoding]; enc = nil; }
                NSUInteger doff = 0u;
                id<MTLBuffer> db = dev_resolve_handle(d, c->buf_ids[0], &doff);
                doff += (NSUInteger)c->buf_off[0];
                NSUInteger max_sz = (doff < db.length) ? (db.length - doff) : 0u;
                NSUInteger sz = (c->grid[0] == 0u) ? max_sz : (NSUInteger)c->grid[0];
                if (sz > 0u && sz <= max_sz) {
                    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                    [bl fillBuffer:db range:NSMakeRange(doff, sz) value:0];
                    [bl endEncoding];
                }
                continue;
            }
            if (c->pso_id >= d->n_dyn_psos || !d->dyn_psos[c->pso_id]) {
                if (enc) [enc endEncoding];
                return -8;
            }
            if (!enc) enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:d->dyn_psos[c->pso_id]];
            uint32_t nb = (c->n_bufs <= KONT_GPU_DISP_MAX_BUFS) ? c->n_bufs : KONT_GPU_DISP_MAX_BUFS;
            for (uint32_t j = 0u; j < nb; ++j) {
                NSUInteger bo = 0u;
                id<MTLBuffer> buf = dev_resolve_handle(d, c->buf_ids[j], &bo);
                [enc setBuffer:buf offset:bo + (NSUInteger)c->buf_off[j] atIndex:(NSUInteger)c->buf_slot[j]];
            }
            uint32_t ni = (c->n_imms <= KONT_GPU_DISP_MAX_IMMS) ? c->n_imms : KONT_GPU_DISP_MAX_IMMS;
            for (uint32_t j = 0u; j < ni; ++j) {
                uint32_t io = c->imm_off[j], il = c->imm_len[j];
                if (io + il <= KONT_GPU_DISP_IMM_BYTES && il > 0u) {
                    [enc setBytes:c->imm_data + io length:(NSUInteger)il atIndex:(NSUInteger)c->imm_slot[j]];
                }
            }
            MTLSize blk = MTLSizeMake(c->block[0], c->block[1], c->block[2]);
            if (c->kind == KONT_GPU_DISP_THREADS) {
                [enc dispatchThreads:MTLSizeMake(c->grid[0], c->grid[1], c->grid[2]) threadsPerThreadgroup:blk];
            } else if (c->kind == KONT_GPU_DISP_INDIRECT) {
                NSUInteger io = 0u;
                id<MTLBuffer> ib = dev_resolve_handle(d, c->indir_buf, &io);
                [enc dispatchThreadgroupsWithIndirectBuffer:ib indirectBufferOffset:io + (NSUInteger)c->indir_off threadsPerThreadgroup:blk];
            } else {
                [enc dispatchThreadgroups:MTLSizeMake(c->grid[0], c->grid[1], c->grid[2]) threadsPerThreadgroup:blk];
            }
        }
        if (enc) [enc endEncoding];
        [cb commit];
        d->ticket_cbs[slot] = cb;
        d->ticket_active[slot] = 1u;
        return slot;
    }
}

int32_t kont_gpu_dev_poll_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!d || ticket < 0 || (uint32_t)ticket >= KONT_DEV_MAX_TICKETS) return -1;
    if (!d->ticket_active[ticket] || !d->ticket_cbs[ticket]) return -1;
    MTLCommandBufferStatus st = d->ticket_cbs[ticket].status;
    if (st == MTLCommandBufferStatusCompleted) return 1;
    if (st == MTLCommandBufferStatusError) return -3;
    return 0;
}

int32_t kont_gpu_dev_wait_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!d || ticket < 0 || (uint32_t)ticket >= KONT_DEV_MAX_TICKETS) return -1;
    if (!d->ticket_active[ticket] || !d->ticket_cbs[ticket]) return -1;
    id<MTLCommandBuffer> cb = d->ticket_cbs[ticket];
    if (cb.status < MTLCommandBufferStatusCompleted) [cb waitUntilCompleted];
    MTLCommandBufferStatus st = cb.status;
    d->ticket_cbs[ticket] = nil;
    d->ticket_active[ticket] = 0u;
    return (st == MTLCommandBufferStatusCompleted) ? 0 : -3;
}

void kont_gpu_dev_release_tickets(kont_gpu_device_t *d) {
    if (!d) return;
    for (uint32_t k = 0u; k < KONT_DEV_MAX_TICKETS; ++k) {
        if (d->ticket_active[k] && d->ticket_cbs[k]) {
            if (d->ticket_cbs[k].status < MTLCommandBufferStatusCompleted) {
                [d->ticket_cbs[k] waitUntilCompleted];
            }
            d->ticket_cbs[k] = nil;
            d->ticket_active[k] = 0u;
        }
    }
}

int64_t kont_gpu_process_majflt(void) {
    struct rusage ru;
    memset(&ru, 0, sizeof(ru));
    if (getrusage(RUSAGE_SELF, &ru) != 0) return -1;
    return (int64_t)ru.ru_majflt;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
