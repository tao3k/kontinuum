;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export SpecMaskAndDagFusionDescriptor
        SpecMaskAndDagFusionFunflow)

(.def SpecMaskAndDagFusionDescriptor
  model-id: 'spec-mask-and-dag-fusion
  spec-file: "dev/proofs/quint/spec-mask-and-dag-fusion/spec_mask_and_dag_fusion.qnt"
  adversarial-file: "dev/proofs/quint/spec-mask-and-dag-fusion/spec_mask_and_dag_fusion_adversarial.qnt"
  invariants: '(invNoMaskFallbackLeak
                invDualPathParity
                invZeroDanglingDeps
                invQkvPlanCountExact
                invFlagCustodyDisjoint
                invAll))

(def SpecMaskAndDagFusionFunflow
  (make-formal-proof-funflow
    identity: 'spec-mask-and-dag-fusion
    scope-paths: '("csrc/core/spec_batch.c"
                   "server/scheduler-plane/features/speculative-cascade/spec-verify.ss"
                   "compiler/graph-ir/dag-lowerer.ss"
                   "csrc/core/model_spec.c"
                   "dev/codegen/spec-gen.ss")
    quint-spec: "dev/proofs/quint/spec-mask-and-dag-fusion/spec_mask_and_dag_fusion.qnt"
    quint-adversarial: "dev/proofs/quint/spec-mask-and-dag-fusion/spec_mask_and_dag_fusion_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/SpecMaskContractAndDagFusionSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/spec-mask-and-dag-qkv-c11/harness.c")))
