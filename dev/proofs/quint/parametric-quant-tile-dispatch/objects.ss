;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export ParametricQuantTileDispatchDescriptor)

(.def ParametricQuantTileDispatchDescriptor
  model-id: 'parametric-quant-tile-dispatch
  spec-file: "dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch.qnt"
  adversarial-file: "dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch_adversarial.qnt"
  invariants: '(invSameAccumulationTreeAcrossBatch
                invBlockAlignmentFailClosed
                invSuperblockSliceBijection
                invThreadgroupSramBounded
                invZeroOutOfBoundsLeak
                invPathRenameInvariantIdentity
                invZeroHardcodedDialectBranch))
