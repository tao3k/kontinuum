;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SpeculativeHybridSsmRingDescriptor)

(.def SpeculativeHybridSsmRingDescriptor
  model-id: 'speculative-hybrid-ssm-ring
  spec-file: "dev/proofs/quint/speculative-hybrid-ssm-ring/speculative_hybrid_ssm_ring.qnt"
  adversarial-file: "dev/proofs/quint/speculative-hybrid-ssm-ring/speculative_hybrid_ssm_ring_adversarial.qnt"
  invariants: '(invPartialAcceptExactStepSnapshot
                invCrossBlockPartialRejectClean
                invMultiBranchTreeWinnerExactState
                invSpecRingCowPreservesParent
                invZeroExtraForwardPassConservation
                invSafetensorsGgufHybridWeightParity
                invCudaCpuHybridSpecParity))
