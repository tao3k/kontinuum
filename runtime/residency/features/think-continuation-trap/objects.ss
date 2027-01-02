;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +think-continuation-trap)`.

(import (only-in :clan/poo/object .o object?)
        "./trap.ss")

(export ResidencyThinkContinuationTrapExports
        EnableResidencyThinkContinuationTrap)

(def ResidencyThinkContinuationTrapExports
  (.o (feature := 'residency-think-continuation-trap)
      (implementation := 'residency-governed-think-continuation-trap)
      (library := 'tao3k/kontinuum/runtime/residency/features/think-continuation-trap/interface)
      (think-continuation-trap-iface := (make-think-continuation-trap-iface))
      (perform-think-fact-trap! := perform-think-fact-trap!)
      (perform-think-step-probe! := perform-think-step-probe!)
      (perform-think-force-close! := perform-think-force-close!)
      (with-think-continuation-trap-effects := with-think-continuation-trap-effects)
      (run-governed-think-loop! := run-governed-think-loop!)))

(def (EnableResidencyThinkContinuationTrap (inherited :~ object?))
  (.o (:: self inherited)
      (think-continuation-trap := ResidencyThinkContinuationTrapExports)))
