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

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        "./config-guard.ss"
        "./dynamic-config.ss"
        "./config-evolution.ss"
        "./cli-bridge.ss")

(export ConfigGovernanceCoordinator.
        config-coordinator-strict-cold-lock?
        config-coordinator-reload-json!
        config-coordinator-reload-scheme!
        config-coordinator-eval-shadow
        config-coordinator-promote-shadow!
        config-coordinator-rollback!
        config-coordinator-with-pinned
        config-coordinator-serve-snapshot
        config-coordinator-telemetry)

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
  (let* ((rt-pair  (and (list? ctx) (assq 'runtime ctx)))
         (dom-pair (and (list? ctx) (assq 'domain ctx)))
         (rt       (and rt-pair (cdr rt-pair)))
         (dom      (if dom-pair (cdr dom-pair) 'serving)))
    (if (not rt)
      #t
      (and (dynamic-config-runtime? rt)
           (let ((tel (with-catch (lambda (_e) #f)
                        (lambda () (dynamic-config-telemetry rt dom)))))
             (and (list? tel)
                  (let ((gen  (cdr (assq 'active-gen tel)))
                        (hlen (cdr (assq 'history-len tel)))
                        (pins (cdr (assq 'pinned-waves tel)))
                        (wr   (cdr (assq 'weight-reloads tel)))
                        (tr   (cdr (assq 'torn-reads tel)))
                        (ba   (cdr (assq 'broken-activations tel))))
                    (and (fx>= gen 1)
                         (fx>= hlen 1)
                         (fx>= pins 0)
                         (fx= wr 0)
                         (fx= tr 0)
                         (fx= ba 0)))))))))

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
