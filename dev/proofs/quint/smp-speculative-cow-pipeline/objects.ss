;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SmpSpeculativeCowPipelineDescriptor)

(.def SmpSpeculativeCowPipelineDescriptor
  model-id: 'smp-speculative-cow-pipeline
  spec-file: "dev/proofs/quint/smp-speculative-cow-pipeline/smp_speculative_cow_pipeline.qnt"
  adversarial-file: "dev/proofs/quint/smp-speculative-cow-pipeline/smp_speculative_cow_pipeline_adversarial.qnt"
  invariants: '(invHierPrefixRefcountConservation
                invNoSlabUseAfterFree
                invSpecMatchesSerialOracle
                invSmpFifoTokenOrder
                invInactiveSessionDrained
                invZeroLeakWhenDrained))
