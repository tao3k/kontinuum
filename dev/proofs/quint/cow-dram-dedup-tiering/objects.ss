;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export CowDramDedupTieringDescriptor)

(.def CowDramDedupTieringDescriptor
  model-id: 'cow-dram-dedup-tiering
  spec-file: "dev/proofs/quint/cow-dram-dedup-tiering/cow_dram_dedup_tiering.qnt"
  adversarial-file: "dev/proofs/quint/cow-dram-dedup-tiering/cow_dram_dedup_tiering_adversarial.qnt"
  invariants: '(invExactHbmAndDramRefcountConservation
                invNoDuplicateSharedDramCopy
                invCowReconvergentRestorePreservesSharing
                invWriteSplitBreaksStaleDramAlias
                invNoPrematureUnfinishedReconverge
                invNoDramSlotUafOrDoubleAlloc
                invExact0UlpMultiTenantParity
                invZeroLeakOnDrainAndTrim))
