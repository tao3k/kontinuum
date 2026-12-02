;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export StateAwarePrefixBoundaryDescriptor)

(.def StateAwarePrefixBoundaryDescriptor
  model-id: 'state-aware-prefix-boundary
  spec-file: "dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary.qnt"
  adversarial-file: "dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary_adversarial.qnt"
  invariants: '(invSsmPrefixBlockAligned
                invSsmColdParityExact
                invSingleFlightAlignedNoPollute
                invSingleFlightNoDeadlock
                invMultiChoiceLeaderStopsBeforeTail
                invUnifiedSafetensorsParity
                invZeroArenaSlabLeak))
