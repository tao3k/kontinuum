;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export TileTaskEffectSafetyDescriptor)

(.def TileTaskEffectSafetyDescriptor
  model-id: 'tile-task-effect-safety
  spec-file: "dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt"
  invariants: '(invNoLinearEffectReplay invDependencyOrderPreserved invExclusiveBufferOwnership invCancelReclaimsAllResources))
