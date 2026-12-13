;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Descriptor
        FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Funflow)

(.def FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Descriptor
  model-id: 'frontier-loaders-tier3-fanout-and-cuda-split-mla-q8
  spec-file: "dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/frontier_loaders_tier3_fanout_and_cuda_split_mla_q8.qnt"
  adversarial-file: "dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/frontier_loaders_tier3_fanout_and_cuda_split_mla_q8_adversarial.qnt"
  invariants: '(invFrontierAndTier3Security
                invCudaSplitkMlaSafety
                invCudaGdnQ8Custody
                invFanoutTier3Conservation
                invEpochMonotone
                invAll))

(def FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Funflow
  (make-formal-proof-funflow
    identity: 'frontier-loaders-tier3-fanout-and-cuda-split-mla-q8
    scope-paths: '("csrc/include/kont_container_bounds.h"
                   "csrc/core/kont_sha256.h"
                   "csrc/formats/safetensors_mxfp4.c"
                   "csrc/formats/safetensors_fp8_block.c"
                   "csrc/core/arena_disk.c"
                   "csrc/backends/cuda/cuda_splitk_mla.cuh"
                   "csrc/backends/cuda/cuda_hybrid_ssm.cuh"
                   "csrc/backends/cuda/cuda_exec.cuh"
                   "csrc/include/kont_dag_desc.h"
                   "compiler/graph-ir/dag-lowerer.ss"
                   "runtime/residency/features/kv-disk-store/store.ss"
                   "models/oracles/frontier-tiered-and-cuda-oracles.ss")
    quint-spec: "dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/frontier_loaders_tier3_fanout_and_cuda_split_mla_q8.qnt"
    quint-adversarial: "dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/frontier_loaders_tier3_fanout_and_cuda_split_mla_q8_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/FrontierLoadersTier3FanoutAndCudaSplitMlaQ8.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/frontier-st-bounds-c11/harness.c"
                      "dev/proofs/cbmc/cuda-splitk-mla-q8-c11/harness.c"
                      "dev/proofs/cbmc/scheme-dag-desc-c11/harness.c")))
