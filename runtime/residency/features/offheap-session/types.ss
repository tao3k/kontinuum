;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +offheap-session)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out OffheapSessionIface)
  ResidencyOffheapSessionFeatureContract)

(interface OffheapSessionIface
  (session-stats sess))

(def ResidencyOffheapSessionFeatureContract
  (make-feature-scope-contract
    'residency/offheap-session-feature
    'offheap-session
    'residency-offheap-session
    'residency-authenticated-offheap-session-merkle-prefix-and-branch-steal))
