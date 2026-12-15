;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Runtime Concurrency Actor-Coordination Facade & Tracked
;;; CLOS-MOP Coordinator (`runtime/concurrency/actor-coordination.ss`).
;;;
;;; Unifies lock-free micro-streaming, borrow-fenced Chase-Lev work-stealing
;;; actor pools, two-phase linearizable stream-race arbiters, CALM quorum
;;; collectors, conserved four-dimensional credit ledgers, lock-ordered topic
;;; and affinity directories, and parked continuation registries natively on
;;; Gerbil `:std/sync` under Yuanxu Feature `(concurrency +actor-coordination)`.
;;; Enforces strict `RUNTIME_IMPORTS_SERVER=0`, zero C/FFI imports, strict
;;; typed slots, and zero raw unguarded mutexes.

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "./continuation-watch-index.ss"
        "./continuation-registry.ss"
        "./micro-stream.ss"
        "./race-coordinator.ss"
        "./credit-stock.ss"
        "./topic-directory.ss")

(export ActorConcurrencyCoordinator.
        actor-coordination-chunk-size
        actor-coordination-dispatch-wave!
        actor-coordination-submit-overlap!
        actor-coordination-await-overlap!
        actor-coordination-snapshot)

;; Regime-aware work-stealing chunk granularity (matches formal `regimeChunkSize`).
(def (actor-coordination-chunk-size (regime-sym : :symbol)
                                    (total-items : :fixnum)
                                    (workers : :fixnum))
  => :fixnum
  (let* ((n (fxmax 0 total-items))
         (w (fxmax 1 workers))
         (divisor (if (eq? regime-sym 'cold-novelty) (fx* w 2) (fx* w 4))))
    (fxmax 1 (fxquotient n divisor))))

(def (actor-coordination-dispatch-wave! (regime-sym : :symbol)
                                        (workers : :fixnum)
                                        (total-items : :fixnum)
                                        (worker-fn : :procedure)
                                        (chunk-override : :fixnum := 0))
  => :fixnum
  (let* ((w (fxmax 1 workers))
         (csize (if (fx> chunk-override 0)
                  chunk-override
                  (actor-coordination-chunk-size regime-sym total-items w))))
    (default-ws-pool-for-each-range! w total-items worker-fn csize)))

(def (actor-coordination-submit-overlap! (regime-sym : :symbol)
                                         (workers : :fixnum)
                                         (total-items : :fixnum)
                                         (worker-fn : :procedure)
                                         (chunk-override : :fixnum := 0))
  => ws-async-handle
  (let* ((w (fxmax 1 workers))
         (csize (if (fx> chunk-override 0)
                  chunk-override
                  (actor-coordination-chunk-size regime-sym total-items w))))
    (default-ws-pool-submit-async! w total-items worker-fn csize)))

(def (actor-coordination-await-overlap! (h : ws-async-handle)) => :fixnum
  (ws-pool-await-async! h))

(def (actor-coordination-snapshot) => :list
  (list (cons 'default-ws-active-workers (default-ws-pool-active-workers))
        (cons 'default-ws-inflight (default-ws-pool-inflight))
        (cons 'native-concurrent-table +NATIVE-CREDIT-STOCK-CONCURRENT-TABLE+)))

;;; =========================================================================
;;; Tracked CLOS-MOP Single-Authority Concurrency Coordinator Prototype
;;; =========================================================================

(def %coord-new-micro-stream-broker new-micro-stream-broker)
(def %coord-with-default-ws-pool    with-default-ws-pool)
(def %coord-shutdown-default-ws-pool! shutdown-default-ws-pool!)
(def %coord-new-race-cancel-fence   new-race-cancel-fence)
(def %coord-new-stream-race-arbiter new-stream-race-arbiter)
(def %coord-new-calm-quorum-collector new-calm-quorum-collector)
(def %coord-new-credit-ledger       new-credit-ledger)
(def %coord-new-takeover-tracker    new-takeover-tracker)
(def %coord-new-topic-directory     new-topic-directory)
(def %coord-new-affinity-directory  new-affinity-directory)
(def %coord-new-fact-watch-index    new-fact-watch-index)

(.def (ActorConcurrencyCoordinator. self [AlgorithmEngineBase.])
  feature-name:                'concurrency-single-authority-actor-coordination
  implementation-name:         'concurrency-native-sync-actor-coordination
  zero-ulp-exact?:             #t
  chunk-size:                  actor-coordination-chunk-size
  dispatch-wave!:              actor-coordination-dispatch-wave!
  submit-overlap!:             actor-coordination-submit-overlap!
  await-overlap!:              actor-coordination-await-overlap!
  snapshot:                    actor-coordination-snapshot
  new-micro-stream-broker:     %coord-new-micro-stream-broker
  create-ws-pool:              create-ws-steal-pool
  close-ws-pool!:              ws-steal-pool-close!
  with-default-ws-pool:        %coord-with-default-ws-pool
  default-ws-for-each-range!:  default-ws-pool-for-each-range!
  default-ws-submit-async!:    default-ws-pool-submit-async!
  shutdown-default-ws-pool!:   %coord-shutdown-default-ws-pool!
  new-race-cancel-fence:       %coord-new-race-cancel-fence
  new-stream-race-arbiter:     %coord-new-stream-race-arbiter
  new-calm-quorum-collector:   %coord-new-calm-quorum-collector
  new-credit-ledger:           %coord-new-credit-ledger
  new-takeover-tracker:        %coord-new-takeover-tracker
  new-topic-directory:         %coord-new-topic-directory
  new-affinity-directory:      %coord-new-affinity-directory
  new-fact-watch-index:        %coord-new-fact-watch-index
  make-continuation-registry:  make-parked-continuation-registry)

(force-object ActorConcurrencyCoordinator.)

(defmethod/tracked (engine-contract-admissible?
                     (eng (prototype ActorConcurrencyCoordinator.))
                     ctx)
  (qualifier contract-and)
  (let* ((w-pair (and (list? ctx) (assq 'workers ctx)))
         (w (if (and w-pair (fixnum? (cdr w-pair))) (:- (cdr w-pair) :fixnum) 1))
         (lg-pair (and (list? ctx) (assq 'credit-ledger ctx)))
         (lg (and lg-pair (cdr lg-pair)))
         (pool-pair (and (list? ctx) (assq 'ws-pool ctx)))
         (pool (and pool-pair (cdr pool-pair))))
    (and (fx>= w 1)
         (or (not lg)
             (not (credit-ledger? lg))
             (credit-ledger-all-conserved? (:- lg credit-ledger)))
         (or (not pool)
             (not (ws-steal-pool? pool))
             (not (ws-steal-pool-closed? (:- pool ws-steal-pool)))))))

(defmethod/tracked (engine-capabilities (eng (prototype ActorConcurrencyCoordinator.)))
  (qualifier policy-append)
  '(borrow-fenced-work-stealing-actor-pool
    unwind-safe-channel-wave-barrier
    two-phase-linearizable-stream-race-arbiter
    resilient-epoch-cancel-fanout
    conserved-four-dim-credit-rehydrate-pin-compensation
    lock-ordered-wait-free-topic-and-affinity-directory
    scoped-unwind-safe-continuation-watch-registry))

(defmethod/tracked (engine-specialize
                     (eng (prototype ActorConcurrencyCoordinator.))
                     (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'bounded-cold-novelty-actor-coordination)
        (cons 'regime-key 'cold-novelty)
        (cons 'chunk-divisor-factor 2)
        (cons 'borrow-drain-barrier? #t)
        (cons 'two-phase-winner-publish? #t)
        (cons 'rehydrate-pin-compensated? #t)
        (cons 'lock-ordered-topic-membership? #t)))

(defmethod/tracked (engine-specialize
                     (eng (prototype ActorConcurrencyCoordinator.))
                     (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'low-latency-recurrent-barrier-actor-coordination)
        (cons 'regime-key 'recurrent-barrier)
        (cons 'chunk-divisor-factor 4)
        (cons 'borrow-drain-barrier? #t)
        (cons 'two-phase-winner-publish? #t)
        (cons 'rehydrate-pin-compensated? #t)
        (cons 'lock-ordered-topic-membership? #t)))
