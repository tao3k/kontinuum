/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0037: Native NVIDIA CUDA Shape-Bucketed Piecewise Graph Capture & Replay
 * (`cudaStreamBeginCapture` / `cudaGraphInstantiate` / `cudaGraphLaunch`)
 * backed by portable C11 `kont_graph_cache_t` (zero Python/PyTorch/LLVM).
 *
 * Captures the complete fused 9-dtype multi-layer kernel graph for canonical
 * decode/speculative buckets `B in {1, 2, 4, 8, 16, 32}` keyed by exact 7-tuple
 * `(plan_id, producer_digest, B_bucket, compute_logits, deterministic_mode,
 *   kv_dtype, state_kind)` per slot stream:
 *   - Cache hit replays all layers with ONE `cudaGraphLaunch` call (zero
 *     per-layer CPU launch overhead, literal `memcmp == 0` vs eager).
 *   - Plan hot-swap invalidates stale `cudaGraphExec_t` handles fail-closed.
 *   - `Audit0ULP` (`deterministic_mode=1`) NEVER aliases `FastCommodity` (`0`).
 *   - Teardown destroys every `cudaGraphExec_t` (`live_graphs == 0`,
 *     `live_graph_execs == 0`).
 */

#ifndef KONT_CUDA_GRAPH_CAPTURE_CUH
#define KONT_CUDA_GRAPH_CAPTURE_CUH

#include "kont_dag_desc.h"
#include "kont_graph_capture.h"

typedef struct {
    cudaGraphExec_t exec;
} kont_cuda_graph_handle_t;

static void kont_cuda_graph_handle_destroy(void *raw) {
    kont_cuda_graph_handle_t *h = (kont_cuda_graph_handle_t *)raw;
    if (!h) return;
    if (h->exec) {
        (void)cudaGraphExecDestroy(h->exec);
        h->exec = NULL;
    }
    free(h);
}

static inline int kont_cuda_graph_capture_eligible(uint32_t B, int is_ssm) {
    if (is_ssm || B == 0u || B > KONT_GRAPH_CAPTURE_MAX_B) return 0;
    return (kont_graph_capture_bucket(B) == B) ? 1 : 0;
}

static inline int kont_cuda_graph_capture_eligible_dag(uint32_t B, int is_ssm,
                                                       const kont_dag_desc_t *dag) {
    if (!kont_cuda_graph_capture_eligible(B, is_ssm)) return 0;
    if (!dag) return 1;
    if ((dag->flags & KONT_DAG_CUDA_GRAPH_CAPTURE) == 0u) return 0;
    return (B <= (uint32_t)dag->cuda_graph_max_batch) ? 1 : 0;
}

static inline kont_graph_capture_key_t kont_cuda_make_graph_key(
    uint64_t plan_id, uint64_t producer_digest, uint32_t B,
    int32_t compute_logits, int32_t deterministic_gemm,
    uint32_t kv_dtype, uint32_t state_kind) {
    kont_graph_capture_key_t key;
    key.plan_id            = plan_id;
    key.producer_digest    = producer_digest;
    key.batch_bucket       = kont_graph_capture_bucket(B);
    key.compute_logits     = compute_logits ? 1u : 0u;
    key.deterministic_mode = deterministic_gemm ? 1u : 0u;
    key.kv_dtype           = kv_dtype;
    key.state_kind         = state_kind;
    return key;
}

#endif /* KONT_CUDA_GRAPH_CAPTURE_CUH */
