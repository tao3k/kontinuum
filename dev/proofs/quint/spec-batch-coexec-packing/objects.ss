;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export SpecBatchCoexecPackingDescriptor
        SpecBatchCoexecPackingFunflow)

(.def SpecBatchCoexecPackingDescriptor
  model-id: 'spec-batch-coexec-packing
  spec-file: "dev/proofs/quint/spec-batch-coexec-packing/spec_batch_coexec_packing.qnt"
  adversarial-file: "dev/proofs/quint/spec-batch-coexec-packing/spec_batch_coexec_packing_adversarial.qnt"
  invariants: '(invNoStaleNullDraft
                invNoSilentHistOomDrop
                invTotalRowsBounded
                invZeroResourceLeaks
                invDfaNeverBypassed
                invAll))

(def SpecBatchCoexecPackingFunflow
  (make-formal-proof-funflow
    identity: 'spec-batch-coexec-packing
    scope-paths: '("csrc/core/spec_frontier_wave.c"
                   "csrc/core/spec_batch.c"
                   "models/oracles/spec-batch-oracles.ss"
                   "server/compute-plane/batch-prep.ss")
    quint-spec: "dev/proofs/quint/spec-batch-coexec-packing/spec_batch_coexec_packing.qnt"
    quint-adversarial: "dev/proofs/quint/spec-batch-coexec-packing/spec_batch_coexec_packing_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/SpecBatchCoexecAndPrefixHashSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/spec-batch-coexec-c11/harness.c")))
