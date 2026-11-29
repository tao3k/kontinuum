;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export AdaptivePrefillChunkingDescriptor)

(.def AdaptivePrefillChunkingDescriptor
  model-id: 'adaptive-prefill-chunking
  spec-file: "dev/proofs/quint/adaptive-prefill-chunking/adaptive_prefill_chunking.qnt"
  adversarial-file: "dev/proofs/quint/adaptive-prefill-chunking/adaptive_prefill_chunking_adversarial.qnt"
  invariants: '(invDecodeItlBounded
                invUrgentItlGuard
                invBatchCapSafe
                invArenaReserveSafe
                invLazyCpuScratchSafe
                invChunkBoundary0UlpExact
                invExactSlabConservation
                invZeroLeakOnDrain))
