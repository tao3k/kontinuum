/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Package-internal interface between `csrc/backends/cpu/cpu_kernels.c`
 * (portable C11 + SIMD math/attention/forward execution kernels and thread pool)
 * and `csrc/backends/cpu/cpu_backend.c` (`kont_backend_ops_t` plugin vtable,
 * ticket FIFO, plan pinning, and 6-tuple kernel registry registration).
 */

#ifndef KONT_CPU_INTERNAL_H
#define KONT_CPU_INTERNAL_H

#include "kont_internal.h"

int32_t     kont_cpu_batch_exec_ex(const kont_model_t *m, kont_batch_ctx_t *bc,
                                   int32_t deterministic_gemm, int32_t compute_logits);
int32_t     kont_cpu_batch_exec_plan(const kont_model_t *m, kont_batch_ctx_t *bc,
                                     const kont_compiled_policy_t *pol,
                                     int32_t deterministic_gemm, int32_t compute_logits);
const char *kont_cpu_simd_device_name(void);
int32_t     kont_cpu_verify_simd_quant_parity_ex(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size);

#endif /* KONT_CPU_INTERNAL_H */
