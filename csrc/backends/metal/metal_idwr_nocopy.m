/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 23: Zero-Copy Apple Silicon Unified Memory `MTLBuffer(bytesNoCopy)` Bridge
 * (`csrc/backends/metal/metal_idwr_nocopy.m`, `REQ-IDWR-20`, `< 70L`):
 *   - Wraps page-aligned `F_NOCACHE` Ping-Pong DMA slots directly into Metal
 *     `MTLResourceStorageModeShared` buffers (`0 B` CPU->GPU copy).
 *   - ZERO handwritten Metal shaders (`HANDWRITTEN_METAL_SHADERS == 0`).
 */

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdint.h>
#include <stddef.h>

void *kont_metal_wrap_bytes_nocopy(void *page_aligned_ptr, size_t len) {
    if (!page_aligned_ptr || len == 0u) return NULL;
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) return NULL;
        id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:page_aligned_ptr
                                                   length:(NSUInteger)len
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
        if (!buf) return NULL;
        if ([buf contents] != page_aligned_ptr) return NULL;
        return (__bridge_retained void *)buf;
    }
}

uint64_t kont_metal_nocopy_gpu_addr(void *mtl_buf) {
    if (!mtl_buf) return 0ULL;
    @autoreleasepool {
        id<MTLBuffer> buf = (__bridge id<MTLBuffer>)mtl_buf;
        return (uint64_t)[buf gpuAddress];
    }
}

uint64_t kont_metal_nocopy_verify_fnv64(void *mtl_buf, size_t n_bytes) {
    if (!mtl_buf || n_bytes == 0u) return 0ULL;
    @autoreleasepool {
        id<MTLBuffer> buf = (__bridge id<MTLBuffer>)mtl_buf;
        const uint8_t *p = (const uint8_t *)[buf contents];
        if (!p) return 0ULL;
        size_t lim = (n_bytes < (size_t)[buf length]) ? n_bytes : (size_t)[buf length];
        uint64_t h = 14695981039346656037ULL;
        for (size_t i = 0u; i < lim; i += 4096u) {
            h = (h ^ (uint64_t)p[i]) * 1099511628211ULL;
        }
        return h;
    }
}

void kont_metal_release_nocopy(void *mtl_buf) {
    if (!mtl_buf) return;
    @autoreleasepool {
        id<MTLBuffer> buf = (__bridge_transfer id<MTLBuffer>)mtl_buf;
        (void)buf;
    }
}

void *kont_metal_default_device(void) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) return NULL;
        return (__bridge_retained void *)dev;
    }
}

void *kont_metal_new_command_queue(void *mtl_dev) {
    if (!mtl_dev) return NULL;
    @autoreleasepool {
        id<MTLDevice> dev = (__bridge id<MTLDevice>)mtl_dev;
        id<MTLCommandQueue> q = [dev newCommandQueue];
        if (!q) return NULL;
        return (__bridge_retained void *)q;
    }
}

void *kont_metal_new_shared_buffer(void *mtl_dev, size_t len, void **out_ptr) {
    if (!mtl_dev || len == 0u) return NULL;
    @autoreleasepool {
        id<MTLDevice> dev = (__bridge id<MTLDevice>)mtl_dev;
        id<MTLBuffer> buf = [dev newBufferWithLength:(NSUInteger)len
                                             options:MTLResourceStorageModeShared];
        if (!buf) return NULL;
        if (out_ptr) *out_ptr = [buf contents];
        return (__bridge_retained void *)buf;
    }
}

void kont_metal_release_obj(void *obj) {
    if (!obj) return;
    @autoreleasepool {
        id o = (__bridge_transfer id)obj;
        (void)o;
    }
}

uint64_t kont_metal_device_allocated_bytes(void *mtl_dev) {
    if (!mtl_dev) return 0ULL;
    @autoreleasepool {
        id<MTLDevice> dev = (__bridge id<MTLDevice>)mtl_dev;
        return (uint64_t)[dev currentAllocatedSize];
    }
}
