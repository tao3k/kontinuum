;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export DfaLockFreeCasLineageMlaAndFormatBoundsDescriptor
        DfaLockFreeCasLineageMlaAndFormatBoundsFunflow)

(.def DfaLockFreeCasLineageMlaAndFormatBoundsDescriptor
  model-id: 'dfa-lockfree-cas-lineage-mla-and-format-bounds
  spec-file: "dev/proofs/quint/dfa-lockfree-cas-lineage-mla-and-format-bounds/dfa_lockfree_cas_lineage_mla_and_format_bounds.qnt"
  adversarial-file: "dev/proofs/quint/dfa-lockfree-cas-lineage-mla-and-format-bounds/dfa_lockfree_cas_lineage_mla_and_format_bounds_adversarial.qnt"
  invariants: '(invDfaLockFreeCasSecurity
                invCudaLineageMlaSafety
                invFrontierFormatBounds
                invFanoutDfaBarrier
                invEpochMonotone
                invAll))

(def DfaLockFreeCasLineageMlaAndFormatBoundsFunflow
  (make-formal-proof-funflow
    identity: 'dfa-lockfree-cas-lineage-mla-and-format-bounds
    scope-paths: '("csrc/include/kont_dfa.h"
                   "csrc/core/dfa.c"
                   "csrc/core/arena_bitset.c"
                   "csrc/formats/safetensors_mla_moe.c"
                   "csrc/formats/safetensors_hybrid_ssm.c"
                   "csrc/formats/safetensors_hybrid_fp8.c"
                   "csrc/backends/cuda/cuda_lineage_mla.cuh"
                   "csrc/backends/cuda/cuda_mla_dispatch.cuh"
                   "csrc/backends/cuda/cuda_exec.cuh"
                   "csrc/include/kont_dag_desc.h"
                   "compiler/graph-ir/dag-lowerer.ss"
                   "server/actor-protocol/features/epistemic-control/dfa-tools.ss"
                   "models/oracles/dfa-and-lineage-mla-oracles.ss")
    quint-spec: "dev/proofs/quint/dfa-lockfree-cas-lineage-mla-and-format-bounds/dfa_lockfree_cas_lineage_mla_and_format_bounds.qnt"
    quint-adversarial: "dev/proofs/quint/dfa-lockfree-cas-lineage-mla-and-format-bounds/dfa_lockfree_cas_lineage_mla_and_format_bounds_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/DfaLockFreeCasLineageMlaAndFormatBounds.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/dfa-state-mask-cas-pso/harness.c"
                      "dev/proofs/cbmc/cuda-lineage-mla-c11/harness.c"
                      "dev/proofs/cbmc/scheme-dag-desc-c11/harness.c")))
