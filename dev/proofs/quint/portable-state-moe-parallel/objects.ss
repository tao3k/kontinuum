;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export PortableStateMoeParallelDescriptor)

(.def PortableStateMoeParallelDescriptor
  model-id: 'portable-state-moe-parallel
  spec-file: "dev/proofs/quint/portable-state-moe-parallel/portable_state_moe_parallel.qnt"
  adversarial-file: "dev/proofs/quint/portable-state-moe-parallel/portable_state_moe_parallel_adversarial.qnt"
  invariants: '(invNoCrossStateKindMigration
                invNoCustodyDowngradeOnMigrate
                invZeroSlabAllocOnRejectedMigrate
                invCpuParallelZeroChurnAndParity
                invMetalMoe4SgSramBoundedAndParity
                invCudaCoreWarpAlignedAndNoSerial
                invCudaFusedRmsSmemBoundedAndParity))
