/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal structs shared strictly between `metal_gguf_store.m` and
 * `metal_device_actuator.m`. Zero graph/op/wave/model/recurrent state!
 */
#ifndef KONT_METAL_DEVICE_INTERNAL_H
#define KONT_METAL_DEVICE_INTERNAL_H

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "kont_gpu_device.h"
#include "metal_gguf_zc_cursor.h"

#define KONT_DEV_MAX_SHARDS   8u
#define KONT_DEV_MAX_CHUNKS   64u
#define KONT_DEV_MAX_BUFS     2048u
#define KONT_DEV_MAX_WEIGHTS  4096u
#define KONT_DEV_MAX_TICKETS  16u

typedef enum {
    KONT_GGUF_META_U32     = 1,
    KONT_GGUF_META_F32     = 2,
    KONT_GGUF_META_STR     = 3,
    KONT_GGUF_META_U64_ARR = 4
} kont_gguf_meta_kind_t;

typedef struct {
    char                  *key;
    kont_gguf_meta_kind_t  kind;
    uint32_t               u32_val;
    float                  f32_val;
    char                  *str_val;
    uint64_t              *u64_arr;
    uint32_t               u64_len;
} kont_gguf_meta_kv_t;

typedef struct {
    char     *name;
    uint32_t  shard;
    uint32_t  chunk;
    uint64_t  rel_off;
    uint64_t  abs_off;
    uint32_t  ggml_type;
    uint64_t  dims[4];
    uint32_t  n_dims;
    uint64_t  n_elems;
    uint64_t  n_bytes;
} kont_gguf_tentry_t;

typedef struct {
    int            fd;
    void          *mmap_base;
    size_t         mmap_len;
    uint32_t       chunk_base;
    uint32_t       n_chunks;
} kont_gguf_shard_t;

struct kont_gguf_store {
    id<MTLDevice>           dev;
    kont_gguf_shard_t       shards[KONT_DEV_MAX_SHARDS];
    uint32_t                n_shards;

    id<MTLBuffer> __strong  chunks[KONT_DEV_MAX_CHUNKS];
    uint64_t                chunk_starts[KONT_DEV_MAX_CHUNKS];
    uint64_t                chunk_lens[KONT_DEV_MAX_CHUNKS];
    uint32_t                n_chunks;

    kont_gguf_meta_kv_t    *metas;
    uint32_t                n_metas;
    uint32_t                cap_metas;

    kont_gguf_tentry_t     *tensors;
    uint32_t                n_tensors;
    uint32_t                cap_tensors;

    uint32_t               *ht_idx;
    uint32_t                ht_mask;
};

typedef struct {
    uint32_t chunk;
    uint64_t off;
    uint32_t ggml_type;
    uint64_t n_bytes;
} kont_gpu_wref_t;

struct kont_gpu_device {
    kont_gguf_store_t                  *store;
    id<MTLDevice>                       dev;
    id<MTLCommandQueue>                 queue;
    id<MTLBuffer>                       dummy_buf;

    id<MTLBuffer> __strong              bufs[KONT_DEV_MAX_BUFS];
    uint32_t                            n_bufs;

    kont_gpu_wref_t                     weights[KONT_DEV_MAX_WEIGHTS];
    uint32_t                            n_weights;

    id<MTLLibrary> __strong             libs[KONT_GPU_MAX_LIB_SLOTS];
    id<MTLComputePipelineState> __strong dyn_psos[KONT_GPU_MAX_DYN_PSOS];
    uint32_t                            n_dyn_psos;

    id<MTLCommandBuffer> __strong       ticket_cbs[KONT_DEV_MAX_TICKETS];
    uint32_t                            ticket_active[KONT_DEV_MAX_TICKETS];
    uint32_t                            ticket_next;
};

const kont_gguf_tentry_t *kont_gguf_store_find_tensor(const kont_gguf_store_t *store,
                                                      const char *name);
int kont_gguf_store_ensure_gpu_tensor(kont_gguf_store_t *store,
                                      const char *name,
                                      kont_gpu_wref_t *out);

#endif /* KONT_METAL_DEVICE_INTERNAL_H */
