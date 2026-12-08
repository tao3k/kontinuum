/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Zero-Graph Blind GPU Device, Zero-Copy GGUF Store & Tape Actuator ABI
 * (`kont_gpu_device.h`).
 *
 * Formal Feature Name:        `blind-device-tape-actuator`
 * Formal Implementation Name: `zero-graph-pure-scheme-ir-and-blind-tape-ffi`
 *
 * Architectural Boundary (Strictly Enforced by `dev/check-actuator-boundary.ss`):
 *   - ZERO computation-graph concepts, ZERO ML opcodes, ZERO kernel names,
 *     ZERO model/layer/KV/recurrent/wave/sampling state in C!
 *   - Exposes ONLY four pure hardware primitives:
 *       1. Zero-copy multi-shard GGUF mmap metadata & byte-range reader
 *       2. Raw UMA/device buffer allocation, weight binding, read/write/copy
 *       3. Dynamic shader library compilation & named PSO resolution
 *       4. Blind 256-byte POD dispatch/blit tape submission & async tickets
 */
#ifndef KONT_GPU_DEVICE_H
#define KONT_GPU_DEVICE_H

#include <stddef.h>
#include <stdint.h>
#include "kont_gpu_dispatch.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_gguf_store kont_gguf_store_t;
typedef struct kont_gpu_device kont_gpu_device_t;

/* -------------------------------------------------------------------------
 * 1. Zero-Copy Multi-Shard GGUF mmap Store & Metadata Discovery
 * ------------------------------------------------------------------------- */
kont_gguf_store_t *kont_gguf_store_open(const char *primary_gguf_path);
void               kont_gguf_store_close(kont_gguf_store_t *store);

int32_t  kont_gguf_store_meta_str(const kont_gguf_store_t *store, const char *key,
                                  char *out_buf, uint32_t out_cap);
uint32_t kont_gguf_store_meta_u32(const kont_gguf_store_t *store, const char *key,
                                  uint32_t default_val);
float    kont_gguf_store_meta_f32(const kont_gguf_store_t *store, const char *key,
                                  float default_val);
int32_t  kont_gguf_store_meta_u64_array(const kont_gguf_store_t *store, const char *key,
                                        uint64_t *out_vals, uint32_t max_vals);

/* out_info_5 = [ggml_type, ne0, ne1, ne2, n_elems]. Returns 1 if found, 0 else. */
int32_t  kont_gguf_store_has_tensor(const kont_gguf_store_t *store, const char *name);
int32_t  kont_gguf_store_tensor_info(const kont_gguf_store_t *store, const char *name,
                                     uint64_t out_info_5[5]);

/* Read raw bytes directly from an mmap'd GGUF tensor (keeps cold host tables
 * unwired from GPU memory while letting pure Scheme decode arbitrary formats). */
int32_t  kont_gguf_store_read_tensor_bytes(const kont_gguf_store_t *store,
                                           const char *name,
                                           uint64_t byte_off,
                                           void *dst,
                                           uint64_t n_bytes);

/* -------------------------------------------------------------------------
 * 2. Blind GPU Device, UMA Buffers, Zero-Copy Weights & Dynamic PSOs
 * ------------------------------------------------------------------------- */
kont_gpu_device_t *kont_gpu_dev_create(kont_gguf_store_t *store);
void               kont_gpu_dev_close(kont_gpu_device_t *dev);

/* storage_kind: 0 = host-visible shared (UMA), 1 = device-private. */
int32_t  kont_gpu_dev_alloc_buf(kont_gpu_device_t *dev, uint64_t n_bytes, uint32_t storage_kind);
uint64_t kont_gpu_dev_buf_bytes(const kont_gpu_device_t *dev, uint32_t buf_id);

/* Bind a named GGUF tensor into the zero-copy weight handle table.
 * If out_info_2 != NULL, writes [ggml_type, n_bytes]. Returns weight_id or -1. */
int32_t  kont_gpu_dev_bind_weight(kont_gpu_device_t *dev, const char *tensor_name,
                                  uint64_t out_info_2[2]);

int32_t  kont_gpu_dev_write_buf(kont_gpu_device_t *dev, uint32_t buf_id,
                                uint64_t offset, const void *src, uint64_t n_bytes);
int32_t  kont_gpu_dev_read_buf(kont_gpu_device_t *dev, uint32_t buf_id,
                               uint64_t offset, void *dst, uint64_t n_bytes);
int32_t  kont_gpu_dev_copy_buf(kont_gpu_device_t *src_dev, uint32_t src_buf_id, uint64_t src_off,
                               kont_gpu_device_t *dst_dev, uint32_t dst_buf_id, uint64_t dst_off,
                               uint64_t n_bytes);

/* Compile a Scheme-synthesized shader library into `libs[lib_slot]` (0..7).
 * Zero hardcoded kernel names live in the C/ObjC sidecar! */
int32_t  kont_gpu_dev_load_library(kont_gpu_device_t *dev, uint32_t lib_slot,
                                   const char *shader_src);

/* Compile standalone shader source + entry function directly into `dyn_psos` -> pso_id. */
int32_t  kont_gpu_dev_compile_pso(kont_gpu_device_t *dev, const char *shader_src,
                                  const char *fn_name);

/* Resolve named function from `libs[lib_slot]` with optional function constants
 * (index 0 = uint32 c0, index 1 = bool c1) into `dyn_psos` -> pso_id. */
int32_t  kont_gpu_dev_resolve_pso(kont_gpu_device_t *dev, uint32_t lib_slot,
                                  const char *fn_name,
                                  int32_t has_c0, uint32_t c0,
                                  int32_t has_c1, uint32_t c1);

/* -------------------------------------------------------------------------
 * 3. Blind 256-Byte POD Tape Submission & Async Ticket Ring
 * ------------------------------------------------------------------------- */
int32_t  kont_gpu_dev_submit_tape(kont_gpu_device_t *dev,
                                  const void *tape_bytes,
                                  uint32_t n_dispatches);
int32_t  kont_gpu_dev_poll_ticket(kont_gpu_device_t *dev, int32_t ticket);
int32_t  kont_gpu_dev_wait_ticket(kont_gpu_device_t *dev, int32_t ticket);
void     kont_gpu_dev_release_tickets(kont_gpu_device_t *dev);
int64_t  kont_gpu_process_majflt(void);

/* -------------------------------------------------------------------------
 * 4. Shared Model-Agnostic UTF-8 Incremental Stream Sanitizer
 * ------------------------------------------------------------------------- */
uint32_t kont_utf8_stream_flush(uint8_t pend[8],
                                uint32_t *pend_len,
                                const uint8_t *raw,
                                uint32_t raw_len,
                                int32_t is_eos,
                                uint8_t *out_utf8,
                                uint32_t out_cap);

#ifdef __cplusplus
}
#endif

#endif /* KONT_GPU_DEVICE_H */
