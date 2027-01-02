;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/concurrency/actor-coordination.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/runtime/concurrency/actor-coordination)

(include "conformance-funflow-runner.ss")

(.def (RuntimeConcurrencyActorCoordinationSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-concurrency-actor-coordination-safety"
  source-path:          "runtime/concurrency/actor-coordination.ss"
  boundary-probe-id:    "runtime-concurrency-actor-coordination-safety:bounds"
  concurrency-probe-id: "runtime-concurrency-actor-coordination-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & zero CyclicSlot across all coordinator slots
    (cf-assert-true! "sealed"   (actor-coordination-sealed?))
    (cf-assert-true! "facade"   (object? ActorCoordinationContract.))
    (cf-assert-true! "coord"    (object? ActorConcurrencyCoordinator.))
    (cf-assert-true! "sl-brk"   (procedure? (.@ ActorConcurrencyCoordinator. new-micro-stream-broker)))
    (cf-assert-true! "sl-wsp"   (procedure? (.@ ActorConcurrencyCoordinator. create-ws-pool)))
    (cf-assert-true! "sl-clg"   (procedure? (.@ ActorConcurrencyCoordinator. new-credit-ledger)))
    (cf-assert-true! "sl-top"   (procedure? (.@ ActorConcurrencyCoordinator. new-topic-directory)))
    (cf-assert-true! "sl-aff"   (procedure? (.@ ActorConcurrencyCoordinator. new-affinity-directory)))
    (cf-assert-true! "sl-fw"    (procedure? (.@ ActorConcurrencyCoordinator. new-fact-watch-index)))

    ;; 2. Regime validation & chunk-size bounds (cold-novelty vs recurrent-barrier, zero/neg clamping)
    (cf-assert-true!  "reg-cn"  (actor-coordination-regime-valid? 'cold-novelty))
    (cf-assert-true!  "reg-rb"  (actor-coordination-regime-valid? 'recurrent-barrier))
    (cf-assert-false! "reg-bad" (actor-coordination-regime-valid? 'unknown-regime))
    (cf-assert-eq!    "chk-cn"  (actor-coordination-chunk-size 'cold-novelty 64 4) 8)
    (cf-assert-eq!    "chk-rb"  (actor-coordination-chunk-size 'recurrent-barrier 64 4) 4)
    (cf-assert-eq!    "chk-0"   (actor-coordination-chunk-size 'cold-novelty 0 4) 1)
    (cf-assert-eq!    "chk-w0"  (actor-coordination-chunk-size 'cold-novelty 16 0) 8)
    (cf-assert-true!  "bnd-ok"  (actor-coordination-chunk-bounds-valid? 'cold-novelty 64 4))
    (cf-assert-true!  "bnd-0"   (actor-coordination-chunk-bounds-valid? 'recurrent-barrier 0 1))
    (cf-assert-false! "bnd-neg" (actor-coordination-chunk-bounds-valid? 'cold-novelty -1 4))
    (cf-assert-false! "bnd-w0"  (actor-coordination-chunk-bounds-valid? 'cold-novelty 64 0))
    (cf-assert-false! "bnd-reg" (actor-coordination-chunk-bounds-valid? 'bad 64 4))

    ;; 3. Live wave dispatch, async overlap, and snapshot
    (let* ((mark1 (make-s32vector 16 0))
           (ran1  (actor-coordination-dispatch-wave!
                    'cold-novelty 2 16
                    (lambda (_wid _scratch lo hi)
                      (let lp ((i lo))
                        (when (fx< i hi) (s32vector-set! mark1 i 1) (lp (fx+ i 1)))))
                    0))
           (mark2 (make-s32vector 12 0))
           (ran2  (actor-coordination-dispatch-wave!
                    'recurrent-barrier 2 12
                    (lambda (_wid _scratch lo hi)
                      (let lp ((i lo))
                        (when (fx< i hi) (s32vector-set! mark2 i 1) (lp (fx+ i 1)))))
                    4))
           (mark3 (make-s32vector 10 0))
           (h     (actor-coordination-submit-overlap!
                    'cold-novelty 2 10
                    (lambda (_wid _scratch lo hi)
                      (let lp ((i lo))
                        (when (fx< i hi) (s32vector-set! mark3 i 1) (lp (fx+ i 1)))))
                    5))
           (ran3  (actor-coordination-await-overlap! h))
           (snap  (actor-coordination-snapshot))
           (sum-v (lambda (v)
                    (let ((n (s32vector-length v)))
                      (let lp ((i 0) (s 0))
                        (if (fx< i n) (lp (fx+ i 1) (fx+ s (s32vector-ref v i))) s))))))
      (cf-assert-true! "ran1"   (fx>= ran1 1))
      (cf-assert-eq!   "acc1"   (sum-v mark1) 16)
      (cf-assert-true! "ran2"   (fx>= ran2 1))
      (cf-assert-eq!   "acc2"   (sum-v mark2) 12)
      (cf-assert-true! "ran3"   (fx>= ran3 1))
      (cf-assert-eq!   "acc3"   (sum-v mark3) 10)
      (cf-assert-true! "snap-l" (and (list? snap) (pair? (assq 'default-ws-active-workers snap)))))

    ;; 4. CLOS-MOP contract admissibility, capabilities, and regime specialization
    (let* ((make-pool (.@ ActorConcurrencyCoordinator. create-ws-pool))
           (close-pool! (.@ ActorConcurrencyCoordinator. close-ws-pool!))
           (make-lg (.@ ActorConcurrencyCoordinator. new-credit-ledger))
           (pool (make-pool 2))
           (lg   (make-lg 16)))
      (cf-assert-true!  "adm-ok"   (engine-contract-admissible? ActorConcurrencyCoordinator.
                                     (list (cons 'workers 2) (cons 'credit-ledger lg) (cons 'ws-pool pool))))
      (cf-assert-false! "adm-w0"   (engine-contract-admissible? ActorConcurrencyCoordinator.
                                     (list (cons 'workers 0))))
      (cf-assert-false! "adm-wnf"  (engine-contract-admissible? ActorConcurrencyCoordinator.
                                     (list (cons 'workers "two"))))
      (close-pool! pool)
      (cf-assert-false! "adm-clsd" (engine-contract-admissible? ActorConcurrencyCoordinator.
                                     (list (cons 'workers 2) (cons 'ws-pool pool))))
      (let ((caps (engine-capabilities ActorConcurrencyCoordinator.))
            (sp-c (engine-specialize ActorConcurrencyCoordinator. ColdNoveltyServingRegime.))
            (sp-r (engine-specialize ActorConcurrencyCoordinator. RecurrentBarrierServingRegime.)))
        (cf-assert-true! "caps-ok" (and (list? caps) (pair? (memq 'borrow-fenced-work-stealing-actor-pool caps))))
        (cf-assert-eq!   "sp-c"    (cdr (assq 'chunk-divisor-factor sp-c)) 2)
        (cf-assert-eq!   "sp-r"    (cdr (assq 'chunk-divisor-factor sp-r)) 4))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (actor-coordination-sealed?))
    (let ((w (fx+ 1 (fxmodulo wid 4))))
      (cf-assert-true! "p8-cn" (actor-coordination-chunk-bounds-valid? 'cold-novelty 64 w))
      (cf-assert-true! "p8-rb" (actor-coordination-chunk-bounds-valid? 'recurrent-barrier 64 w))))

  check-state!:
  (lambda (st tag)
    (let ((w      (cf-st-get st "workers" 0))
          (items  (cf-st-get st "totalItems" 64))
          (chunk  (cf-st-get st "chunkSize" 0))
          (cold?  (cf-st-get st "coldNoveltyRegime" #f))
          (clsd?  (cf-st-get st "closedPoolAdmitted" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":w-pos")   (and (fixnum? w) (fx>= w 1)))
      (cf-assert-true!  (string-append tag ":chk-lo")  (and (fixnum? chunk) (fx>= chunk 1)))
      (cf-assert-true!  (string-append tag ":chk-hi")  (fx<= chunk items))
      (cf-assert-false! (string-append tag ":clsd")    clsd?)
      (cf-assert-true!  (string-append tag ":seal")    sealed)
      (cf-assert-false! (string-append tag ":unsafe")  unsafe)
      (let ((reg (if cold? 'cold-novelty 'recurrent-barrier)))
        (cf-assert-eq!   (string-append tag ":live-c") (actor-coordination-chunk-size reg items w) chunk)
        (cf-assert-true! (string-append tag ":live-b") (actor-coordination-chunk-bounds-valid? reg items w))))))

(def (main . args)
  (conformance-funflow-main! RuntimeConcurrencyActorCoordinationSafetySpec. args))
