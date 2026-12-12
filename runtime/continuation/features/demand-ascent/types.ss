;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(continuation +demand-ascent)`
;;; (`runtime/continuation/features/demand-ascent/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ContinuationDemandAscentIface)
  (struct-out cont-ascent-demand-report)
  ContinuationDemandAscentFeatureContract)

(defstruct cont-ascent-demand-report
  ((dirty-facts           : :list)
   (affected-cont-ids     : :list)
   (immune-cont-ids       : :list)
   (frontier-closed-ids   : :list)
   (opaque-cont-ids       : :list)
   (edb-row-count         : :fixnum))
  final: #t
  id: tao3k/kontinuum#cont-ascent-demand-report)

(interface ContinuationDemandAscentIface
  (analyze-parked reg retracted-facts closed-facts deriv-edges)
  (decisions->json-hash roots decisions immune mode)
  (invalidate-from-fact-response! reg fact-id resp valid? supersedes auto-abort?)
  (retract-and-invalidate! fs reg fact-id auto-abort? valid-time knowledge-time))

(def ContinuationDemandAscentFeatureContract
  (make-feature-scope-contract
    'continuation/demand-ascent-feature
    'demand-ascent
    'continuation-demand-ascent
    'continuation-stratified-datalog-demand-and-invalidation-bridge
    required-export-slot: 'demand-ascent-iface))
