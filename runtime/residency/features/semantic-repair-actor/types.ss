;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +semantic-repair-actor)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SemanticRepairActorIface)
  ResidencySemanticRepairActorFeatureContract)

(interface SemanticRepairActorIface
  (has-scheduler-exclusive? st)
  (has-scheduler-wave-quantum? st)
  (has-active-vm-programs? st))

(def ResidencySemanticRepairActorFeatureContract
  (make-feature-scope-contract
    'residency/semantic-repair-actor-feature
    'semantic-repair-actor
    'residency-semantic-repair-actor
    'residency-delimited-continuation-dfa-cow-semantic-repair-actor))
