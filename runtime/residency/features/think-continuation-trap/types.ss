;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +think-continuation-trap)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ThinkContinuationTrapIface)
  ResidencyThinkContinuationTrapFeatureContract)

(interface ThinkContinuationTrapIface
  (perform-fact-trap! subject-key query-vt query-kt bitemporal-events)
  (perform-step-probe! token-id hidden-summary)
  (perform-force-close! close-text reason think-steps stable-count)
  (with-trap-effects sess oracle probe on-close-fn thunk on-open-hook)
  (run-governed-loop! pol oracle probe step-producer max-steps on-open-hook))

(def ResidencyThinkContinuationTrapFeatureContract
  (make-feature-scope-contract
    'residency/think-continuation-trap-feature
    'think-continuation-trap
    'residency-think-continuation-trap
    'residency-governed-think-continuation-trap
    required-export-slot: 'think-continuation-trap-iface))
