;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export CostGatedPrefetchLongCtxDescriptor)

(.def CostGatedPrefetchLongCtxDescriptor
  model-id: 'cost-gated-prefetch-longctx
  spec-file: "dev/proofs/quint/cost-gated-prefetch-longctx/cost_gated_prefetch_longctx.qnt"
  adversarial-file: "dev/proofs/quint/cost-gated-prefetch-longctx/cost_gated_prefetch_longctx_adversarial.qnt"
  invariants: '(invStreamingVictimProtected
                invNoWastefulBatchDefer
                invHeavyCopyOverlapped
                invCopyRateEwmaBounded
                invIdleGpuNeverDefers
                invLongCtxHbmBounded
                invExactO1DualTierConservation
                invZeroLeakOnDrain))
