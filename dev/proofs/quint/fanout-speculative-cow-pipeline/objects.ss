;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export FanoutSpeculativeCowPipelineDescriptor)

(.def FanoutSpeculativeCowPipelineDescriptor
  model-id: 'fanout-speculative-cow-pipeline
  spec-file: "dev/proofs/quint/fanout-speculative-cow-pipeline/fanout_speculative_cow_pipeline.qnt"
  adversarial-file: "dev/proofs/quint/fanout-speculative-cow-pipeline/fanout_speculative_cow_pipeline_adversarial.qnt"
  invariants: '(invHierPrefixRefcountConservation
                invNoSlabUseAfterFree
                invSpecMatchesSerialOracle
                invFanoutFifoTokenOrder
                invInactiveSessionDrained
                invZeroLeakWhenDrained))
