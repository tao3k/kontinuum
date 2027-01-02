;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +scheduler-credit)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SchedulerCreditIface)
  ResidencySchedulerCreditFeatureContract)

(interface SchedulerCreditIface
  (default-capacity st)
  (ensure-ledger! st)
  (conserved? st)
  (credit-metrics st)
  (actor-ingress-metrics st)
  (steady-lane-reset!)
  (steady-lane-metrics)
  (record-plain-fast!)
  (record-dag-skip!)
  (record-tuner-skip!)
  (vsync-metrics st))

(def ResidencySchedulerCreditFeatureContract
  (make-feature-scope-contract
    'residency/scheduler-credit-feature
    'scheduler-credit
    'residency-scheduler-credit
    'residency-four-dimensional-scheduler-credit-and-vsync-ledger
    required-export-slot: 'scheduler-credit-iface))
