;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SingleFlightCoalescedPrefillDescriptor)

(.def SingleFlightCoalescedPrefillDescriptor
  model-id: 'single-flight-coalesced-prefill
  spec-file: "dev/proofs/quint/single-flight-coalesced-prefill/single_flight_coalesced_prefill.qnt"
  adversarial-file: "dev/proofs/quint/single-flight-coalesced-prefill/single_flight_coalesced_prefill_adversarial.qnt"
  invariants: '(invNoIncompleteFollowerFork
                invCrossTenantSingleFlightIsolated
                invNoLeaderCancelDeadlock
                invCoalescedPrefillBudgetSafe
                invExactSlabConservation
                invZeroLeakOnDrain))
