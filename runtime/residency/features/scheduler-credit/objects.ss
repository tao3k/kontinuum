;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +scheduler-credit)`.

(import (only-in :clan/poo/object .o object?)
        "./credit.ss")

(export ResidencySchedulerCreditExports
        EnableResidencySchedulerCredit)

(def ResidencySchedulerCreditExports
  (.o (feature := 'residency-scheduler-credit)
      (implementation := 'residency-four-dimensional-scheduler-credit-and-vsync-ledger)
      (library := 'tao3k/kontinuum/runtime/residency/features/scheduler-credit/interface)
      (scheduler-credit-iface := (make-scheduler-credit-iface))
      (server-credit-default-capacity := server-credit-default-capacity)
      (server-credit-ensure! := server-credit-ensure!)
      (server-credit-conserved? := server-credit-conserved?)
      (server-credit-metrics := server-credit-metrics)
      (server-actor-ingress-metrics := server-actor-ingress-metrics)
      (scheduler-steady-lane-reset! := scheduler-steady-lane-reset!)
      (scheduler-steady-lane-metrics := scheduler-steady-lane-metrics)
      (server-vsync-metrics := server-vsync-metrics)))

(def (EnableResidencySchedulerCredit (inherited :~ object?))
  (.o (:: self inherited)
      (scheduler-credit := ResidencySchedulerCreditExports)))
