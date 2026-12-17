/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal Zero-Graph Blind GPU Device & Dispatch-Tape Actuator ABI
 * (`kont_gpu_device.h`, ADR-0207).
 *
 * Architectural Boundary (Strictly Enforced by `dev/check-actuator-boundary.ss`):
 *   - ZERO GGUF/Safetensors parsing, ZERO computation-graph concepts, ZERO ML
 *     opcodes, ZERO kernel names, ZERO model/layer/KV/recurrent/wave/sampling
 *     or OS telemetry/SHM logic in C/ObjC!
 *   - Exposes ONLY 13 raw GPU hardware primitives:
 *       1. Device lifecycle & UMA/private buffer allocation + read/write/copy
 *       2. Zero-copy file byte-range weight binding (`kont_gpu_dev_bind_file_range`)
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

typedef struct kont_gpu_device kont_gpu_device_t;

/* -------------------------------------------------------------------------
 * 1. Blind GPU Device, UMA Buffers & Zero-Copy File-Range Weight Binding
 * ------------------------------------------------------------------------- */
kont_gpu_device_t *kont_gpu_dev_create(void);
void               kont_gpu_dev_close(kont_gpu_device_t *dev);

/* storage_kind: 0 = host-visible shared (UMA), 1 = device-private.
 * When `n_bytes == 0`, acts as epoch-quiesced buffer reclaim sentinel where
 * `storage_kind` carries the `buf_id` to retire (returns 0 on success, -1 invalid). */
int32_t  kont_gpu_dev_alloc_buf(kont_gpu_device_t *dev, uint64_t n_bytes, uint32_t storage_kind);

/* Bind `[byte_off, byte_off + byte_len)` inside `file_path` as a zero-copy GPU
 * weight handle. Lazily opens/mmaps `file_path` (`MAP_SHARED`, read-only) and
 * maps via `newBufferWithBytesNoCopy:` without any file-format knowledge.
 * High-bit mode sentinels in `byte_len` (zero new FFI entry points):
 *   - bit 63 (`1ULL << 63`): read-locked `MADV_WILLNEED` PTE-wiring advise over
 *     `[byte_off, byte_off + (byte_len & ~(1ULL<<63)))` (returns 0 on success).
 *   - bit 62 (`1ULL << 62`): bind a dedicated page-aligned zero-copy slice
 *     covering ONLY `[align_down(byte_off), align_up(byte_off + len))` without
 *     creating coarse 256 MiB overlapping chunks (recycles freed slice slots).
 *   - bit 61 (`1ULL << 61`): epoch-quiesced unbind of dedicated weight handle
 *     `wid = (uint32_t)byte_off`, quarantining while GPU tickets are in flight
 *     and purging via `MTLPurgeableStateEmpty` once `completed_epoch >= retire_epoch`.
 *   - bit 60 (`1ULL << 60`): lazily open/mmap `file_path` (`PROT_READ`, `MAP_SHARED`)
 *     without binding any `MTLBuffer`, returning `mmap_idx` (`>= 0`) for blind
 *     mmap-to-buffer copy via `kont_gpu_dev_copy_buf` (`src_buf_id = 0x80000000u | mmap_idx`).
 *   - bit 59 (`1ULL << 59`): write resolved 64-bit GPU virtual address of handle
 *     `(uint32_t)(byte_len & 0xFFFFFFFFULL)` (or `0ULL` for dummy handle) into
 *     `uint64_t` slot `(uint32_t)byte_off` of host-visible UMA buffer
 *     `dst_buf_id = (uint32_t)(byte_off >> 32)`.
 * Otherwise binds via coarse chunk map and returns weight_id (`>= 0`) or `< 0`. */
int32_t  kont_gpu_dev_bind_file_range(kont_gpu_device_t *dev,
                                      const char *file_path,
                                      uint64_t byte_off,
                                      uint64_t byte_len);

int32_t  kont_gpu_dev_write_buf(kont_gpu_device_t *dev, uint32_t buf_id,
                                uint64_t offset, const void *src, uint64_t n_bytes);
int32_t  kont_gpu_dev_read_buf(kont_gpu_device_t *dev, uint32_t buf_id,
                               uint64_t offset, void *dst, uint64_t n_bytes);
int32_t  kont_gpu_dev_copy_buf(kont_gpu_device_t *src_dev, uint32_t src_buf_id, uint64_t src_off,
                               kont_gpu_device_t *dst_dev, uint32_t dst_buf_id, uint64_t dst_off,
                               uint64_t n_bytes);

/* -------------------------------------------------------------------------
 * 2. Dynamic Shader Library Compilation & Named PSO Resolution
 * ------------------------------------------------------------------------- */
/* Compile a Scheme-synthesized shader library into `libs[lib_slot]` (0..7).
 * `fast_math == 0` disables fast-math for 0-ULP qualification; `!= 0` enables default fast-math. */
int32_t  kont_gpu_dev_load_library(kont_gpu_device_t *dev, uint32_t lib_slot,
                                   const char *shader_src, int32_t fast_math);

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

#ifdef __cplusplus
}
#endif

#endif /* KONT_GPU_DEVICE_H */
