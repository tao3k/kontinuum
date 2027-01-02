;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SlicedPipelinedKvTieringDescriptor)

(.def SlicedPipelinedKvTieringDescriptor
  model-id: 'sliced-pipelined-kv-tiering
  spec-file: "dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering.qnt"
  adversarial-file: "dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering_adversarial.qnt"
  invariants: '(invExactHbmRefConservation
                invExactDramRefConservation
                invNoPrematureMirrorPublish
                invNoUseBeforeSliceComplete
                invCopiedPrefixBitExact
                invMutualExclusionOffloadRestore
                invVictimWaveItlBounded
                invNoViolations))
