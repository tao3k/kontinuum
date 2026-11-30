;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export ConcurrentSpecBatchDescriptor)

(.def ConcurrentSpecBatchDescriptor
  model-id: 'concurrent-spec-batch
  spec-file: "dev/proofs/quint/concurrent-spec-batch/concurrent_spec_batch.qnt"
  adversarial-file: "dev/proofs/quint/concurrent-spec-batch/concurrent_spec_batch_adversarial.qnt"
  invariants: '(invExactRefcountConservation
                invNoUseAfterFree
                invDisjointWritableTails
                invNoPostCancelCommit
                invOracleSerialEquivalence
                invZeroLeakWhenDrained))
