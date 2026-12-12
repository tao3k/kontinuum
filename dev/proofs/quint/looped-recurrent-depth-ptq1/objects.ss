;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export LoopedRecurrentDepthPtq1Descriptor)

(.def LoopedRecurrentDepthPtq1Descriptor
  model-id: 'looped-recurrent-depth-ptq1
  spec-file: "dev/proofs/quint/looped-recurrent-depth-ptq1/looped_recurrent_depth_ptq1.qnt"
  adversarial-file: "dev/proofs/quint/looped-recurrent-depth-ptq1/looped_recurrent_depth_ptq1_adversarial.qnt"
  invariants: '(invPtq1ExactGeometry
                invPassBoundsAndCodaInvariant
                invWarmReuseWatermarkSound
                invMetalEpochSynchronized
                invHadamardPow2Aligned
                invCowAccountingNonNegative))
