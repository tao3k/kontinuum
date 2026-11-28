;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export AsyncMetalPipelineDescriptor)

(.def AsyncMetalPipelineDescriptor
  model-id: 'async-metal-pipeline
  spec-file: "dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt"
  adversarial-file: "dev/proofs/quint/async-metal-pipeline/async_metal_pipeline_adversarial.qnt"
  invariants: '(invNoGpuUseAfterFree
                invSlotBufferExclusivity
                invExactRefcountWithInflight
                invDeterministicOrderPreserved
                invZeroLeakAfterFenceDrain))
