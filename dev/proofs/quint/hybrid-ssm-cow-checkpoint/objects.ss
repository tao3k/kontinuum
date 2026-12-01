;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export HybridSsmCowCheckpointDescriptor)

(.def HybridSsmCowCheckpointDescriptor
  model-id: 'hybrid-ssm-cow-checkpoint
  spec-file: "dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint.qnt"
  adversarial-file: "dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint_adversarial.qnt"
  invariants: '(invFinalizedBlockSnapshotImmutable
                invMidBlockCowClonesRecurrentState
                invRollbackRestoresExactBoundaryState
                invCausalChainDisjointZeroRace
                invChunkedPrefillMatchesSerialB1
                invTieringConservesHybridSlabs
                invArbitraryLayerScheduleValid))
