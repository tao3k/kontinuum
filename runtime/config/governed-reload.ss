;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Runtime Config Governance Facade & Tracked CLOS-MOP
;;; Coordinator (`runtime/config/governed-reload.ss`).
;;;
;;; Unifies path-confined declarative configuration loading, cold-slot and
;;; retired-slot governance across JSON and Scheme overlays, unforgeable
;;; domain/runtime/generation-bound shadow promotion, non-resurrecting
;;; monotonic rollback rings, single-atomic-box tear-free serving snapshots,
;;; lock-free wave pinning, and Pareto-monotonic evolution natively on Gerbil
;;; Actor and `:std/sync` under Yuanxu Feature `(config +governed-reload)`.
;;; Enforces strict `RUNTIME_IMPORTS_SERVER=0`, zero C/FFI imports, strict
;;; typed slots, and zero raw unguarded mutexes.

(import (only-in :clan/poo/object .def .cc force-object object?)
        (only-in :clan/poo/type Record Exactly Bool Symbol element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        "./config-guard.ss"
        "./dynamic-config.ss"
        "./config-evolution.ss"
        "./active-snapshot.ss")

(export GovernedReloadCoordinatorContract
        ConfigGovernanceCoordinator.
        governed-reload-sealed?
        config-governed-reload-admissible?
        config-coordinator-strict-cold-lock?
        config-coordinator-reload-json!
        config-coordinator-reload-scheme!
        config-coordinator-eval-shadow
        config-coordinator-promote-shadow!
        config-coordinator-rollback!
        config-coordinator-with-pinned
        config-coordinator-serve-snapshot
        config-coordinator-telemetry)

(declare (block) (standard-bindings) (extended-bindings))

;; Fail-closed pure admissibility predicate for governed hot-reload & promotion.
(def (config-governed-reload-admissible?
       (regime-sym : :symbol)
       (explicit-lock? : :boolean)
       (base-gen : :fixnum)
       (active-gen : :fixnum)
       (weight-reloads : :fixnum)
       (torn-reads : :fixnum)
       (broken-activations : :fixnum)) => :boolean
  (if (and (symbol? regime-sym)
           (boolean? explicit-lock?)
           (fixnum? base-gen) (fx>= base-gen 1)
           (fixnum? active-gen) (fx>= active-gen base-gen)
           (fixnum? weight-reloads) (fx= weight-reloads 0)
           (fixnum? torn-reads) (fx= torn-reads 0)
           (fixnum? broken-activations) (fx= broken-activations 0)
           (config-regime-strict-cold-lock? regime-sym explicit-lock?))
    #t #f))

;; Regime-governed strict cold-slot immutability predicate.
(def (config-coordinator-strict-cold-lock? (regime-sym : :symbol)
                                           (explicit-lock? : :boolean))
  => :boolean
  (config-regime-strict-cold-lock? regime-sym explicit-lock?))

;; Regime-governed JSON hot-reload enforcing cold-slot lock and retired tombstones.
(def (config-coordinator-reload-json! rt
                                      (domain-id : :symbol)
                                      (json-str : :string)
                                      (regime-sym : :symbol)
                                      (explicit-lock? : :boolean))
  (let ((hot? (config-regime-strict-cold-lock? regime-sym explicit-lock?)))
    (dynamic-config-reload-json! rt domain-id json-str "<governed-json>" hot-swap?: hot?)))

;; Regime-governed Scheme POO overlay hot-reload enforcing cold-slot and retired guards.
(def (config-coordinator-reload-scheme! rt
                                        (domain-id : :symbol)
                                        (scheme-str : :string)
                                        (regime-sym : :symbol)
                                        (explicit-lock? : :boolean))
  (let ((hot? (config-regime-strict-cold-lock? regime-sym explicit-lock?)))
    (dynamic-config-reload-scheme! rt domain-id scheme-str hot-swap?: hot?)))

;; Mint an unforgeable domain/runtime/generation-bound shadow configuration candidate.
(def (config-coordinator-eval-shadow rt
                                     (domain-id : :symbol)
                                     json-patch-or-f
                                     scheme-overlay-or-f)
  (dynamic-config-eval-shadow-candidate rt domain-id json-patch-or-f scheme-overlay-or-f))

;; Atomically promote a sealed shadow candidate iff seal, domain, runtime, gen, and cold slots match.
(def (config-coordinator-promote-shadow! rt
                                         (domain-id : :symbol)
                                         (expected-base-gen : :fixnum)
                                         shadow-snap)
  (dynamic-config-promote-if-gen! rt domain-id expected-base-gen shadow-snap))

;; Non-resurrecting monotonic rollback on the authoritative config runtime.
(def (config-coordinator-rollback! rt (domain-id : :symbol))
  (dynamic-config-rollback! rt domain-id))

;; Lock-free unwind-safe wave pinning against an immutable wait-free snapshot.
(def (config-coordinator-with-pinned rt (domain-id : :symbol) thunk)
  (dynamic-config-with-pinned rt domain-id thunk))

;; Tear-free single-atomic-box serving snapshot read (`(values gen proto desc)`).
(def (config-coordinator-serve-snapshot (domain-id : :symbol))
  (active-serve-config-snapshot domain-id))

;; Tear-free domain telemetry snapshot.
(def (config-coordinator-telemetry rt (domain-id : :symbol)) => :list
  (dynamic-config-telemetry rt domain-id))

;;; =========================================================================
;;; Tracked CLOS-MOP Single-Authority Runtime Config Governance Coordinator
;;; =========================================================================

(.def (ConfigGovernanceCoordinator. self [AlgorithmEngineBase.])
  feature-name:                  'config-single-authority-governed-reload
  implementation-name:           'config-native-sync-governed-reload
  zero-ulp-exact?:               #t
  strict-cold-lock?:             config-coordinator-strict-cold-lock?
  reload-json!:                  config-coordinator-reload-json!
  reload-scheme!:                config-coordinator-reload-scheme!
  eval-shadow:                   config-coordinator-eval-shadow
  promote-shadow!:               config-coordinator-promote-shadow!
  rollback!:                     config-coordinator-rollback!
  with-pinned:                   config-coordinator-with-pinned
  serve-snapshot:                config-coordinator-serve-snapshot
  telemetry:                     config-coordinator-telemetry
  make-runtime:                  make-dynamic-config-runtime
  make-evolution-driver:         make-config-evolution-driver
  trial-candidate!:              config-evo-trial-candidate!
  adapt-case!:                   config-evo-adapt-case!
  evo-summary:                   config-evo-summary
  confine-path!:                 config-confine-path!
  atomic-write-string!:          config-atomic-write-string!
  safe-identifier-symbol?:       config-safe-identifier-symbol?
  verify-trial-metrics:          config-verify-trial-metrics
  bootstrap-serve-config!:       bootstrap-serve-dynamic-config!
  refresh-serve-cache!:          refresh-serve-dynamic-config-cache!
  poll-serve-config!:            poll-serve-dynamic-config!
  poll-serve-config-throttled!:  poll-serve-dynamic-config-throttled!)

(defmethod/tracked (engine-contract-admissible?
                     (coord (prototype ConfigGovernanceCoordinator.))
                     ctx)
  (qualifier contract-and)
  (if (not (list? ctx))
    #f
    (let* ((rt-pair  (assq 'runtime ctx))
           (dom-pair (assq 'domain ctx))
           (rt       (and (pair? rt-pair) (cdr rt-pair)))
           (dom      (if (pair? dom-pair) (cdr dom-pair) 'serving)))
      (if (not rt)
        #t
        (if (and (dynamic-config-runtime? rt)
                 (symbol? dom)
                 (dynamic-config-domain-active? rt dom)
                 (let ((tel (dynamic-config-telemetry rt dom)))
                   (and (list? tel)
                        (let ((gen-p  (assq 'active-gen tel))
                              (hlen-p (assq 'history-len tel))
                              (pins-p (assq 'pinned-waves tel))
                              (wr-p   (assq 'weight-reloads tel))
                              (tr-p   (assq 'torn-reads tel))
                              (ba-p   (assq 'broken-activations tel)))
                          (and (pair? gen-p) (pair? hlen-p) (pair? pins-p)
                               (pair? wr-p) (pair? tr-p) (pair? ba-p)
                               (fx>= (cdr gen-p) 1)
                               (fx>= (cdr hlen-p) 1)
                               (fx>= (cdr pins-p) 0)
                               (fx= (cdr wr-p) 0)
                               (fx= (cdr tr-p) 0)
                               (fx= (cdr ba-p) 0))))))
          #t #f)))))

(defmethod/tracked (engine-capabilities (coord (prototype ConfigGovernanceCoordinator.)))
  (qualifier policy-append)
  '(post-composition-cold-slot-immutability
    scheme-and-json-retired-slot-tombstones
    unforgeable-domain-runtime-gen-shadow-seal
    non-resurrecting-monotonic-rollback-ring
    single-atomic-box-tear-free-serving-snapshot
    lock-free-unwind-safe-wave-pinning
    monotonic-pareto-evolution-driver
    path-confined-atomic-config-persistence))

(defmethod/tracked (engine-specialize
                     (coord (prototype ConfigGovernanceCoordinator.))
                     (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'strict-cold-locked-governed-reload)
        (cons 'regime-key 'cold-novelty)
        (cons 'strict-cold-slot-lock? #t)
        (cons 'require-verified-evolution? #t)
        (cons 'non-resurrecting-rollback? #t)
        (cons 'single-atomic-serve-snapshot? #t)
        (cons 'path-confined-persistence? #t)))

(defmethod/tracked (engine-specialize
                     (coord (prototype ConfigGovernanceCoordinator.))
                     (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'low-latency-atomic-snapshot-governed-reload)
        (cons 'regime-key 'recurrent-barrier)
        (cons 'strict-cold-slot-lock? #t)
        (cons 'require-verified-evolution? #t)
        (cons 'non-resurrecting-rollback? #t)
        (cons 'single-atomic-serve-snapshot? #t)
        (cons 'path-confined-persistence? #t)))

(def GovernedReloadCoordinatorContract
  (.cc (Record feature-name: [(Exactly 'config-single-authority-governed-reload)]
               implementation-name: [(Exactly 'config-native-sync-governed-reload)]
               zero-ulp-exact?: [(Exactly #t)]
               strict-cold-lock-enforced?: [(Exactly #t)]
               single-atomic-snapshot?: [(Exactly #t)])
       identity: 'runtime/config/governed-reload-contract
       sealed: #t))

(.def GovernedReloadContract.
  feature-name: 'config-single-authority-governed-reload
  implementation-name: 'config-native-sync-governed-reload
  zero-ulp-exact?: #t
  strict-cold-lock-enforced?: #t
  single-atomic-snapshot?: #t)

(def *governed-reload-sealed*
  (begin
    (force-object GovernedReloadCoordinatorContract)
    (force-object GovernedReloadContract.)
    (force-object ConfigGovernanceCoordinator.)
    (if (and (object? ConfigGovernanceCoordinator.)
             (object? GovernedReloadContract.)
             (element? GovernedReloadCoordinatorContract GovernedReloadContract.))
      #t #f)))

(def (governed-reload-sealed?) => :boolean
  *governed-reload-sealed*)
