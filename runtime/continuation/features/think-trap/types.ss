;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/continuation/features/think-trap/types
;;; Feature:   (continuation +think-trap)
;;;
;;; Platform-agnostic `:std/interface` contracts, `final: #t` typed policy,
;;; six-guard Marlin causal-bypass receipt, convergence decision, algebraic
;;; effect payload, and session state records for `<think>` continuation traps.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO `Any`,
;;; ZERO raw mutex locks.

(import :std/interface
        (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly Bool)
        (only-in :clan/poo/number Integer))

(export
  ;; Feature identity & floor constants
  +think-trap-feature-id+
  +think-min-budget-floor+
  +think-min-stable-k-floor+

  ;; Platform-agnostic `:std/interface` contracts & closure adapters
  (interface-out ThinkFactOracleIface)
  (interface-out ThinkConvergenceProbeIface)
  (interface-out ThinkTrapGovernorIface)
  (struct-out closure-think-fact-oracle)
  make-closure-think-fact-oracle-iface
  (struct-out closure-think-convergence-probe)
  make-closure-think-convergence-probe-iface

  ;; Typed `final: #t` records
  (struct-out think-trap-policy)
  (struct-out think-fact-receipt)
  (struct-out think-fact-verdict)
  (struct-out think-convergence-decision)
  (struct-out think-fact-trap-effect)
  (struct-out think-step-probe-effect)
  (struct-out think-force-close-effect)
  (struct-out think-trap-session)
  (struct-out think-turn-outcome)

  ;; Yuanxu Feature POO scope contracts
  ThinkTrapGovernorContract
  ThinkTrapFeatureRecord
  ThinkTrapFeatureScopeType)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Feature Identity & Policy Floor Constants
;; ============================================================================

(def +think-trap-feature-id+   'think-trap)
(def +think-min-budget-floor+  32)
(def +think-min-stable-k-floor+ 3)

;; ============================================================================
;; 2. Platform-Agnostic `:std/interface` Contracts
;; ============================================================================

;; Abstract symbolic fact oracle (e.g., ASP + Marlin bi-temporal store or mock).
(interface ThinkFactOracleIface
  (query-fact-receipt subject-key query-vt query-kt)
  (current-asp-generation) => :fixnum
  (latest-knowledge-time subject-key) => :fixnum)

;; Abstract answer-head convergence probe (decoupled from any compute backend).
(interface ThinkConvergenceProbeIface
  (probe-answer-vote think-step hidden-summary))

;; Platform-agnostic governor interface consumed by thin serving leaf callers.
(interface ThinkTrapGovernorIface
  (active-policy)
  (resolve-request-policy req-obj)
  (open-session policy)
  (record-step! session vote)
  (evaluate-convergence session)
  (verify-fact-receipt receipt expected-subject cur-asp-gen latest-kt query-vt query-kt events)
  (metrics-alist) => :list
  (metrics-hash))

(defstruct closure-think-fact-oracle
  ((query-fn : :procedure)
   (gen-fn   : :procedure)
   (kt-fn    : :procedure))
  final: #t)

(defmethod {query-fact-receipt closure-think-fact-oracle}
  (lambda (self subject-key query-vt query-kt)
    ((closure-think-fact-oracle-query-fn self) subject-key query-vt query-kt)))

(defmethod {current-asp-generation closure-think-fact-oracle}
  (lambda (self)
    (:- ((closure-think-fact-oracle-gen-fn self)) :fixnum)))

(defmethod {latest-knowledge-time closure-think-fact-oracle}
  (lambda (self subject-key)
    (:- ((closure-think-fact-oracle-kt-fn self) subject-key) :fixnum)))

(def (make-closure-think-fact-oracle-iface (query-fn : :procedure)
                                           (gen-fn   : :procedure)
                                           (kt-fn    : :procedure))
  (ThinkFactOracleIface (make-closure-think-fact-oracle query-fn gen-fn kt-fn)))

(defstruct closure-think-convergence-probe
  ((probe-fn : :procedure))
  final: #t)

(defmethod {probe-answer-vote closure-think-convergence-probe}
  (lambda (self think-step hidden-summary)
    ((closure-think-convergence-probe-probe-fn self) think-step hidden-summary)))

(def (make-closure-think-convergence-probe-iface (probe-fn : :procedure))
  (ThinkConvergenceProbeIface (make-closure-think-convergence-probe probe-fn)))

;; ============================================================================
;; 3. Typed `final: #t` Policy, Receipt, Verdict, Effect & Session Records
;; ============================================================================

(defstruct think-trap-policy
  ((mode               : :symbol)   ;; 'exact-lossless | 'certified-shortcircuit
   (min-think-budget   : :fixnum)   ;; >= 32
   (min-stable-k       : :fixnum)   ;; >= 3
   (require-six-guard? : :boolean)) ;; strictly #t
  id: tao3k/kontinuum/runtime/continuation#think-trap-policy
  transparent: #t
  final: #t)

(defstruct think-fact-receipt
  ((receipt-id   : :string)
   (subject-key  : :string)
   (fact-text    : :string)
   (taint-clean? : :boolean)
   (authorized?  : :boolean)
   (asp-gen      : :fixnum)
   (sealed-vt    : :fixnum)
   (sealed-kt    : :fixnum)
   (cone-clean?  : :boolean)
   (digest       : :string))
  id: tao3k/kontinuum/runtime/continuation#think-fact-receipt
  transparent: #t
  final: #t)

(defstruct think-fact-verdict
  ((admitted?     : :boolean)
   (reason        : :symbol)
   (injected-text : :string))
  id: tao3k/kontinuum/runtime/continuation#think-fact-verdict
  transparent: #t
  final: #t)

(defstruct think-convergence-decision
  ((force-close-think? : :boolean)
   (action             : :symbol)   ;; 'continue | 'force-close-think-r1-hard
   (reason             : :symbol)
   (think-steps        : :fixnum)
   (stable-count       : :fixnum)
   (open-fact-traps    : :fixnum))
  id: tao3k/kontinuum/runtime/continuation#think-convergence-decision
  transparent: #t
  final: #t)

(defstruct think-fact-trap-effect
  ((subject-key       : :string)
   (query-vt          : :fixnum)
   (query-kt          : :fixnum)
   (bitemporal-events : :list))
  id: tao3k/kontinuum/runtime/continuation#think-fact-trap-effect
  final: #t)

(defstruct think-step-probe-effect
  ((token-id       : :fixnum)
   (hidden-summary : :t))
  id: tao3k/kontinuum/runtime/continuation#think-step-probe-effect
  final: #t)

(defstruct think-force-close-effect
  ((close-text   : :string)
   (reason       : :symbol)
   (think-steps  : :fixnum)
   (stable-count : :fixnum))
  id: tao3k/kontinuum/runtime/continuation#think-force-close-effect
  final: #t)

(defstruct think-trap-session
  ((policy               : think-trap-policy)
   (think-steps          : :fixnum)
   (stable-count         : :fixnum)
   (last-vote            : :t)
   (open-fact-traps      : :fixnum)
   (shortcircuits-issued : :fixnum)
   (facts-injected       : :fixnum)
   (facts-declined       : :fixnum)
   (closed-think?        : :boolean)
   (injected-facts       : :list)
   (audit-trail          : :list))
  id: tao3k/kontinuum/runtime/continuation#think-trap-session
  final: #t)

(defstruct think-turn-outcome
  ((status                   : :symbol)  ;; 'natural-complete | 'certified-shortcircuit
   (closed-via-shortcircuit? : :boolean)
   (close-text               : :string)
   (think-steps              : :fixnum)
   (stable-count             : :fixnum)
   (open-fact-traps          : :fixnum)
   (facts-injected           : :fixnum)
   (facts-declined           : :fixnum)
   (emitted-tokens           : :list)
   (injected-facts           : :list)
   (audit-trail              : :list))
  id: tao3k/kontinuum/runtime/continuation#think-turn-outcome
  transparent: #t
  final: #t)

;; ============================================================================
;; 4. Yuanxu Feature POO Contracts
;; ============================================================================

(def ThinkTrapGovernorContract
  (.cc (Record feature-name: [(Exactly 'think-continuation-trap-governor)]
               authority-module: [(Exactly 'runtime/continuation/features/think-trap/governor)]
               feature-id: [(Exactly 'think-trap)]
               default-exact-lossless?: [Bool]
               min-think-budget: [Integer]
               min-stable-convergence-k: [Integer]
               six-guard-fact-receipt-required?: [Bool])
       identity: 'runtime/continuation/think-trap-governor-contract))

(def ThinkTrapFeatureRecord
  (.cc (Record feature: [(Exactly 'think-trap)]
               implementation: [(Exactly 'delimited-continuation-think-trap-governor)]
               governor: [ThinkTrapGovernorContract])
       identity: 'runtime/continuation/think-trap-feature-record))

(def ThinkTrapFeatureScopeType
  (.cc (Record think-trap: [ThinkTrapFeatureRecord])
       identity: 'runtime/continuation/think-trap-feature-scope))
