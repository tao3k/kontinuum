;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export MultiChoiceCowFanoutDescriptor)

(.def MultiChoiceCowFanoutDescriptor
  model-id: 'multi-choice-cow-fanout
  spec-file: "dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout.qnt"
  adversarial-file: "dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout_adversarial.qnt"
  invariants: '(invExactSlabRefConservation
                invZeroCopyPromptSharing
                invSubSeedBijectionAndCompat
                invDfaDominatesLogitBias
                invTerminalZeroLeak
                invNoOrphanedSiblings
                invUsageSinglePromptCount
                invCompleteIndexCoverage))
