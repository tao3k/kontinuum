;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export StreamingLineageDualSlotDescriptor)

(.def StreamingLineageDualSlotDescriptor
  model-id: 'streaming-lineage-dual-slot
  spec-file: "dev/proofs/quint/streaming-lineage-dual-slot/streaming_lineage_dual_slot.qnt"
  adversarial-file: "dev/proofs/quint/streaming-lineage-dual-slot/streaming_lineage_dual_slot_adversarial.qnt"
  invariants: '(invDualSlotLogitsIsolated
                invDisjointActiveSlotRequests
                invStrictFifoDualSlotRetire
                invNoUnverifiedOrTentativeStreamPublish
                invProducerSaltedStreamPoolIsolation
                invExactSlabConservation
                invZeroLeakOnDrain))
