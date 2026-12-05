;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SpeculativeCoexecDfaSamplingDescriptor)

(.def SpeculativeCoexecDfaSamplingDescriptor
  model-id: 'speculative-coexec-dfa-sampling
  spec-file: "dev/proofs/quint/speculative-coexec-dfa-sampling/speculative_coexec_dfa_sampling.qnt"
  adversarial-file: "dev/proofs/quint/speculative-coexec-dfa-sampling/speculative_coexec_dfa_sampling_adversarial.qnt"
  invariants: '(invBitExactSerialParity
                invDfaDraftSoundness
                invUnsatFailClosed
                invStopZeroLeak
                invSeedStepMonotone
                invLogprobsExactAlignment
                invCowSlabConservation
                invNoViolations))
