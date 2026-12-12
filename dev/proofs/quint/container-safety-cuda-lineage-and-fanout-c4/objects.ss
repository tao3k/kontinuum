;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export ContainerSafetyCudaLineageAndFanoutC4Descriptor
        ContainerSafetyCudaLineageAndFanoutC4Funflow)

(.def ContainerSafetyCudaLineageAndFanoutC4Descriptor
  model-id: 'container-safety-cuda-lineage-and-fanout-c4
  spec-file: "dev/proofs/quint/container-safety-cuda-lineage-and-fanout-c4/container_safety_cuda_lineage_and_fanout_c4.qnt"
  adversarial-file: "dev/proofs/quint/container-safety-cuda-lineage-and-fanout-c4/container_safety_cuda_lineage_and_fanout_c4_adversarial.qnt"
  invariants: '(invContainerMemorySafety
                invLineagePurityAndBijection
                invCudaLineageSmemAndDagGate
                invFanoutC4DisjointAndExact
                invEpochMonotone
                invAll))

(def ContainerSafetyCudaLineageAndFanoutC4Funflow
  (make-formal-proof-funflow
    identity: 'container-safety-cuda-lineage-and-fanout-c4
    scope-paths: '("csrc/include/kont_container_bounds.h"
                   "csrc/formats/gguf.c"
                   "csrc/formats/safetensors.c"
                   "csrc/formats/safetensors_common.c"
                   "csrc/core/lineage_cluster.c"
                   "csrc/backends/cuda/cuda_lineage_gqa.cuh"
                   "csrc/backends/cuda/cuda_exec.cuh"
                   "csrc/include/kont_dag_desc.h"
                   "compiler/graph-ir/dag-lowerer.ss"
                   "server/compute-plane/batch-prep.ss"
                   "models/oracles/container-and-lineage-oracles.ss")
    quint-spec: "dev/proofs/quint/container-safety-cuda-lineage-and-fanout-c4/container_safety_cuda_lineage_and_fanout_c4.qnt"
    quint-adversarial: "dev/proofs/quint/container-safety-cuda-lineage-and-fanout-c4/container_safety_cuda_lineage_and_fanout_c4_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/ContainerSafetyCudaLineageAndFanoutC4.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/container-format-safety-c11/harness.c"
                      "dev/proofs/cbmc/cuda-lineage-cluster-c11/harness.c"
                      "dev/proofs/cbmc/scheme-dag-desc-c11/harness.c")))
