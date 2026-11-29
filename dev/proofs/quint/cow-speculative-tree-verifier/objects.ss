;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export CowSpeculativeTreeVerifierDescriptor)

(.def CowSpeculativeTreeVerifierDescriptor
  model-id: 'cow-speculative-tree-verifier
  spec-file: "dev/proofs/quint/cow-speculative-tree-verifier/cow_speculative_tree_verifier.qnt"
  adversarial-file: "dev/proofs/quint/cow-speculative-tree-verifier/cow_speculative_tree_verifier_adversarial.qnt"
  invariants: '(invExactTreeSlabConservation
                invNoTreeSlabUaf
                invUniqueOracleWinner
                invBranchPrivateTailIsolated
                invCommittedMaskAndOracleSafe
                invZeroLeakOnTreeClose))
