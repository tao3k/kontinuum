;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(continuation +demand-ascent)`.

(import (only-in :clan/poo/object .o object?)
        "./engine.ss")

(export ContinuationDemandAscentExports
        EnableContinuationDemandAscent)

(def ContinuationDemandAscentExports
  (.o (feature := 'continuation-demand-ascent)
      (implementation := 'continuation-stratified-datalog-demand-and-invalidation-bridge)
      (library := 'tao3k/kontinuum/runtime/continuation/features/demand-ascent/interface)
      (demand-ascent-iface := (make-continuation-demand-ascent-iface))
      (ascent-analyze-parked-continuations := ascent-analyze-parked-continuations)
      (invalidation-decisions->json-hash := invalidation-decisions->json-hash)
      (invalidate-continuations-from-fact-response! := invalidate-continuations-from-fact-response!)
      (fact-store-retract-and-invalidate-continuations! := fact-store-retract-and-invalidate-continuations!)))

(def (EnableContinuationDemandAscent (inherited :~ object?))
  (.o (:: self inherited)
      (demand-ascent := ContinuationDemandAscentExports)))
