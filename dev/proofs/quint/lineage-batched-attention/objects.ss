;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export LineageBatchedAttentionDescriptor)

(.def LineageBatchedAttentionDescriptor
  model-id: 'lineage-batched-attention
  spec-file: "dev/proofs/quint/lineage-batched-attention/lineage_batched_attention.qnt"
  adversarial-file: "dev/proofs/quint/lineage-batched-attention/lineage_batched_attention_adversarial.qnt"
  invariants: '(invNoGpuUafOnInvalidation
                invLineageRefcountConservation
                invLineagePrefixHomogeneity
                invLineageZeroUlpOrder
                invSharedKvBandwidthBound
                invZeroLeakWhenIdle))
