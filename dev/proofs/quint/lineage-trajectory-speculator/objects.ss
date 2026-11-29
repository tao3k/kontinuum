;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export LineageTrajectorySpeculatorDescriptor)

(.def LineageTrajectorySpeculatorDescriptor
  model-id: 'lineage-trajectory-speculator
  spec-file: "dev/proofs/quint/lineage-trajectory-speculator/lineage_trajectory_speculator.qnt"
  adversarial-file: "dev/proofs/quint/lineage-trajectory-speculator/lineage_trajectory_speculator_adversarial.qnt"
  invariants: '(invZeroCrossTenantLeak
                invPoisonCannotAlterOutput
                invBoundedPoolMemory
                invOccupancyTile0Ulp
                invExactSlabConservation
                invZeroLeakWhenDrained))
