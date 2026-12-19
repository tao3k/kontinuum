;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export MetalFrontierFusionDescriptor)

(.def MetalFrontierFusionDescriptor
  model-id: 'metal-frontier-fusion
  spec-file: "dev/proofs/quint/metal-frontier-fusion/metal_frontier_fusion.qnt"
  adversarial-file: "dev/proofs/quint/metal-frontier-fusion/metal_frontier_fusion_adversarial.qnt"
  invariants: '(invZeroUlpExact
                invTgSramOccupancyBound
                invZeroSpillAccumulatorBound
                invFusionStrictDispatchReduction
                invFailClosedTypeAndAlign
                invTilePartitionComplete))
