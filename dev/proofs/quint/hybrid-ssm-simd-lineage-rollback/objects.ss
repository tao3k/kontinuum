;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export HybridSsmSimdLineageRollbackDescriptor)

(.def HybridSsmSimdLineageRollbackDescriptor
  model-id: 'hybrid-ssm-simd-lineage-rollback
  spec-file: "dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback.qnt"
  adversarial-file: "dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback_adversarial.qnt"
  invariants: '(invContinuationPreTailExact
                invSimdLaneOrderMatchesScalar
                invParallelHeadDisjointNoRace
                invLineageLayerOffsetExact
                invLineageSharedBlocksHomogeneous
                invLazyScratchZeroOnGpu
                invZeroLeakOnDrain))
