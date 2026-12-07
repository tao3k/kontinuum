/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal structures shared between `metal_graph_store.m` and `metal_graph_exec.m`.
 * Strictly model-blind: zero hardcoded architecture names or tensor layouts.
 */
#ifndef KONT_METAL_GRAPH_INTERNAL_H
#define KONT_METAL_GRAPH_INTERNAL_H

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "kont_mtl_graph.h"
#include "metal_gguf_zc_cursor.h"

#define KONT_MG_MAX_SHARDS    8u
#define KONT_MG_MAX_CHUNKS    64u
#define KONT_MG_MAX_BUFS      1024u
#define KONT_MG_MAX_WEIGHTS   4096u
#define KONT_MG_MAX_OPS       8192u
#define KONT_MG_NONE_BUF      0xFFFFFFFFu
#define KONT_MG_NONE_WEIGHT   (-1)
#define KONT_MG_MAX_PLE_PRIMES 32u

typedef enum {
    KONT_MG_META_U32     = 1,
    KONT_MG_META_F32     = 2,
    KONT_MG_META_STR     = 3,
    KONT_MG_META_U64_ARR = 4
} kont_mg_meta_kind_t;

typedef struct {
    char               *key;
    kont_mg_meta_kind_t kind;
    uint32_t            u32_val;
    float               f32_val;
    char               *str_val;
    uint64_t           *u64_arr;
    uint32_t            u64_len;
} kont_mg_meta_kv_t;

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
} kont_mg_tentry_t;

typedef struct {
    int            fd;
    void          *mmap_base;
    size_t         mmap_len;
    uint32_t       chunk_base;
    uint32_t       n_chunks;
} kont_mg_shard_t;

struct kont_mtl_store {
    id<MTLDevice>         dev;
    kont_mg_shard_t       shards[KONT_MG_MAX_SHARDS];
    uint32_t              n_shards;

    id<MTLBuffer> __strong chunks[KONT_MG_MAX_CHUNKS];
    uint64_t              chunk_starts[KONT_MG_MAX_CHUNKS];
    uint64_t              chunk_lens[KONT_MG_MAX_CHUNKS];
    uint32_t              n_chunks;

    kont_mg_meta_kv_t    *metas;
    uint32_t              n_metas;
    uint32_t              cap_metas;

    kont_mg_tentry_t     *tensors;
    uint32_t              n_tensors;
    uint32_t              cap_tensors;

    /* Open-addressing hash index over `tensors` by tensor name. */
    uint32_t             *ht_idx;
    uint32_t              ht_mask;
};

typedef struct {
    int            active;
    const uint8_t *base;
    uint32_t       ggml_type;
    uint32_t       target_buf_id;
    uint32_t       n_heads;
    uint32_t       head_dim;
    uint64_t       vocab_rows;
    uint64_t       row_bytes;
    int32_t        eos_id;
    int64_t        x_tm1;
    int64_t        x_tm2;
    uint64_t       multipliers[3];
    uint64_t       head_vocab_sizes[KONT_MG_MAX_PLE_PRIMES];
    uint64_t       head_offsets[KONT_MG_MAX_PLE_PRIMES];
} kont_mg_ple_host_t;

typedef struct {
    uint32_t chunk;
    uint64_t off;
    uint32_t ggml_type;
    uint64_t n_elems;
    uint64_t dims[4];
} kont_mg_wref_t;

typedef struct {
    uint32_t kind;
    uint32_t bufs[8];
    int32_t  weights[8];
    uint32_t u[8];
    float    f[4];
} kont_mg_op_t;

/* Internal store helpers used by `metal_graph_exec.m`. */
const kont_mg_tentry_t *kont_mg_store_find_tensor(const kont_mtl_store_t *store, const char *name);
int  kont_mg_store_ensure_gpu_tensor(kont_mtl_store_t *store, const char *name, kont_mg_wref_t *out);
void kont_mg_ple_gather_host(const kont_mg_ple_host_t *ple, int32_t tok, float *out_f32);

#endif /* KONT_METAL_GRAPH_INTERNAL_H */
