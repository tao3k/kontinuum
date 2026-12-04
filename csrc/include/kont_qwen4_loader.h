/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3C: Multi-Shard Safetensors Zero-Copy mmap Loader &
 * 0-ULP Self-Verifier for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`).
 *
 * Pure portable POSIX C11 (`-std=c11 -Wall -Wextra -Werror`), zero Metal/
 * Accelerate/CUDA dependencies, zero `getenv()` lookups. Reuses fail-closed
 * `kont_container_bounds.h` security guards for safetensors header bounds,
 * shard filename path-traversal rejection, and tensor byte-span validation.
 */

#ifndef KONT_QWEN4_LOADER_H
#define KONT_QWEN4_LOADER_H

#include "kont_qwen4_engine.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Load a `qwen4_moe` checkpoint directory (`config.json` + either multi-shard
 * `model.safetensors.index.json` or single-shard `model.safetensors`).
 * Supports F32, F16, and BF16 tensor decoding; mounts the single-layer PLE
 * BF16 table (`model.layers.<ple_id>.ple.table.weight`) directly via zero-copy
 * `mmap` + open shard fd into `kont_qwen4_ple_strata_t` with `ple_hot_cap_bytes`.
 * Fails closed (unmapping all shards and closing all fds) on any malformed
 * config, path-traversal shard name, header wraparound/truncation, OOB tensor
 * span, or missing required tensor. */
kont_qwen4_model_t *kont_qwen4_model_load_safetensors_dir(const char *model_dir,
                                                          uint64_t ple_hot_cap_bytes);

/* Emit a real 2-shard Safetensors checkpoint directory matching
 * `kont_qwen4_model_create_synthetic(cfg, seed)` bit-for-bit:
 *   - `<model_dir>/config.json`
 *   - `<model_dir>/model.safetensors.index.json`
 *   - `<model_dir>/model-00001-of-00002.safetensors` (transformer/HC/GDN/QSA/MoE/MTP)
 *   - `<model_dir>/model-00002-of-00002.safetensors` (zero-copy BF16 PLE shard)
 * Returns 1 on success, 0 on error. */
int32_t kont_qwen4_emit_synthetic_safetensors_dir(const char *model_dir,
                                                  const kont_qwen4_config_t *cfg,
                                                  uint64_t seed);

/* Built-in 0-ULP loader & security self-verifier:
 *   1. Emits a 2-shard synthetic `qwen4_moe` checkpoint under `tmp_dir` and
 *      loads it via `kont_qwen4_model_load_safetensors_dir`.
 *   2. Verifies real `mmap` PLE cold-strata reads + `F_RDADVISE`/`MADV_WILLNEED`
 *      C1 wave prefetch end-to-end.
 *   3. Verifies 12-token full forward + 1L MTP draft + speculative verify wave
 *      match in-memory `kont_qwen4_model_create_synthetic` bit-for-bit (`memcmp == 0`).
 *   4. Verifies fail-closed `NULL` rejection on path-traversal shard filenames
 *      (`../evil.safetensors`), truncated/corrupt headers, and OOB tensor spans.
 * Cleans up all temporary files in `tmp_dir` before returning 1 (or 0 on fail). */
int32_t kont_verify_qwen4_moe_loader_0ulp(const char *tmp_dir);

#ifdef __cplusplus
}
#endif

#endif /* KONT_QWEN4_LOADER_H */
