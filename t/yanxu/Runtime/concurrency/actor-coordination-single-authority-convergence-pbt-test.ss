;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Std.Testing PBT, O(1) Complexity, Benchmark, Feature Contract,
;;; Tracked CLOS-MOP, and Concurrent Actor Stress Suite for Single-Authority
;;; Runtime Concurrency Actor-Coordination Plane.

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/runtime/concurrency/actor-coordination
        :tao3k/kontinuum/runtime/concurrency/features/actor-coordination/types
        :tao3k/kontinuum/runtime/concurrency/features/actor-coordination/objects
        :tao3k/kontinuum/runtime/concurrency/features/actor-coordination/interface)

(export concurrency-actor-coordination-spec-test
        concurrency-actor-coordination-convergence-test)

(define-algorithm-spec ConcurrencyActorCoordinationSpec. [AlgorithmVerificationSpec.]
  (engine: ActorConcurrencyCoordinator.)
  (feature: 'concurrency-single-authority-actor-coordination)

  (properties
    (property "ws-steal-pool-wave-parity-and-exact-once-close" (spec)
      (trials: 20)
      (seed: 801)
      ((w (gen-fixnum-range 1 4))
       (n (gen-fixnum-range 1 48)))
      (let* ((pool (create-ws-steal-pool w 64 16))
             (out (make-vector n 0)))
        (unwind-protect
          (begin
            (ws-pool-for-each-range!
              pool n
              (lambda (_wid _sbuf lo hi)
                (let lp ((i lo))
                  (when (fx< i hi)
                    (vector-set! out i (fx+ (fx* i 11) 7))
                    (lp (fx+ i 1)))))
              4)
            (let ((parity?
                   (let chk ((i 0))
                     (if (fx>= i n)
                       #t
                       (and (fx= (vector-ref out i) (fx+ (fx* i 11) 7))
                            (chk (fx+ i 1)))))))
              (ws-steal-pool-close! pool)
              (ws-steal-pool-close! pool)
              (let ((closed-rejected?
                     (with-catch
                       (lambda (_e) #t)
                       (lambda ()
                         (ws-pool-for-each-range! pool 4 (lambda (_w _s _lo _hi) (void)))
                         #f))))
                (and parity?
                     (ws-steal-pool-closed? pool)
                     closed-rejected?))))
          (ws-steal-pool-close! pool))))

    (property "two-phase-stream-race-rejects-negative-and-publishes-payload" (spec)
      (trials: 24)
      (seed: 802)
      ((ep (gen-fixnum-range 2 40))
       (sh (gen-fixnum-range 0 7)))
      (let* ((arb (new-stream-race-arbiter "race-pbt" ep 8))
             (neg-rej? (not (stream-race-propose! arb -1 ep 'bad-neg)))
             (stale-rej? (not (stream-race-propose! arb sh (fx- ep 1) 'bad-stale)))
             (won? (stream-race-propose! arb sh ep (cons 'ok sh)))
             (dup-rej? (not (stream-race-propose! arb (fx+ sh 1) ep 'dup))))
        (let-values (((st widx pl rep) (stream-race-await-winner! arb 1.0)))
          (and neg-rej? stale-rej? won? dup-rej?
               (eq? st 'won)
               (fx= widx sh)
               (equal? pl (cons 'ok sh))
               (fx= rep ep)))))

    (property "credit-conservation-and-monotonic-affinity-epoch" (spec)
      (trials: 24)
      (seed: 803)
      ((cap-dev (gen-fixnum-range 40 200))
       (need-dev (gen-fixnum-range 1 35))
       (ep1 (gen-fixnum-range 1 20))
       (ep2 (gen-fixnum-range 1 30)))
      (let* ((lg (new-credit-ledger 32))
             (cap (make-stock-4d 100 cap-dev 16 100))
             (need (make-stock-4d 10 need-dev 2 10))
             (adir (new-affinity-directory 32)))
        (credit-ledger-set-capacity! lg "node-a" cap)
        (let-values (((ls _h) (credit-lease-acquire! lg "node-a" "r1" need)))
          (let* ((cons1 (credit-ledger-all-conserved? lg))
                 (rel1 (and ls (credit-lease-release! lg ls)))
                 (rel2 (and ls (credit-lease-release! lg ls)))
                 (cons2 (credit-ledger-all-conserved? lg)))
            (affinity-put! adir "pfx-1" "node-a" ep1 4 "d1")
            (affinity-advance-epoch! adir ep2)
            (let* ((ae (affinity-lookup adir "pfx-1"))
                   (ep-ok? (and (affinity-entry? ae)
                                (fx= (affinity-entry-epoch ae) (fxmax ep1 ep2)))))
              (and ls cons1 rel1 (not rel2) cons2 ep-ok?))))))

    (property "topic-directory-subscribe-remove-parity" (spec)
      (trials: 20)
      (seed: 804)
      ((kcount (gen-fixnum-range 1 6)))
      (let* ((dir (new-topic-directory 32))
             (ks (let lp ((i 0) (acc '()))
                   (if (fx>= i kcount) acc
                     (lp (fx+ i 1) (cons (string-append "k-" (number->string i)) acc))))))
        (topic-directory-subscribe! dir "n1" ks #f)
        (let* ((t1 (topic-directory-targets dir ks))
               (removed (topic-directory-remove-node! dir "n1"))
               (t2 (topic-directory-targets dir ks))
               (st (topic-directory-stats dir)))
          (and (equal? t1 '("n1"))
               (fx= removed kcount)
               (null? t2)
               (fx= (cdr (assq 'topic_keys_count st)) 0)
               (fx= (cdr (assq 'tracked_nodes_count st)) 0))))))

  (complexity
    (law "topic-directory-wait-free-target-lookup-o-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((dir (new-topic-directory 256)))
          (let lp ((i 0))
            (when (fx< i n)
              (topic-directory-subscribe!
                dir "node-bench" (list (string-append "topic-" (number->string i))) #f)
              (lp (fx+ i 1))))
          dir))
      (op: (dir n)
        (let ((k (string-append "topic-" (number->string (fxquotient n 2)))))
          (let lp ((r 0) (acc 0))
            (if (fx>= r 128)
              acc
              (lp (fx+ r 1) (fx+ acc (length (topic-directory-targets dir (list k)))))))))))

  (benchmarks
    (benchmark "concurrency-actor-coordination-fast-probe" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (let ((dir (new-topic-directory 64)))
          (topic-directory-subscribe! dir "node-hot" '("hot-fact") #f)
          dir))
      (op: (dir)
        (length (topic-directory-targets dir '("hot-fact")))))))

(define-algorithm-test-suite
  concurrency-actor-coordination-spec-test
  "Runtime.concurrency single-authority actor coordination verification suite"
  ConcurrencyActorCoordinationSpec.)

(def concurrency-actor-coordination-convergence-test
  (test-suite "Runtime.concurrency single-authority actor coordination & Red-Team closure"

    (test-case "Yuanxu Feature contract and tracked CLOS-MOP regimes"
      (let* ((base (.o))
             (refined (EnableConcurrencyActorCoordination base))
             (exports (.@ refined actor-coordination))
             (coord (.@ exports actor-coordinator))
             (caps (engine-capabilities coord))
             (cold-spec (engine-specialize coord ColdNoveltyServingRegime.))
             (rec-spec (engine-specialize coord RecurrentBarrierServingRegime.)))
        (check (element? ConcurrencyActorCoordinationFeatureContract refined) => #t)
        (check (eq? (.@ Feature contract) ConcurrencyActorCoordinationFeatureContract) => #t)
        (check (eq? (.@ Feature refine) EnableConcurrencyActorCoordination) => #t)
        (check (eq? coord ActorConcurrencyCoordinator.) => #t)
        (check (engine-contract-admissible? coord '((workers . 4))) => #t)
        (check (engine-contract-admissible? coord '((workers . 0))) => #f)
        (check (and (memq 'borrow-fenced-work-stealing-actor-pool caps) #t) => #t)
        (check (and (memq 'two-phase-linearizable-stream-race-arbiter caps) #t) => #t)
        (check (and (memq 'lock-ordered-wait-free-topic-and-affinity-directory caps) #t) => #t)
        (check (cdr (assq 'chunk-divisor-factor cold-spec)) => 2)
        (check (cdr (assq 'chunk-divisor-factor rec-spec)) => 4)
        (check (fx>= (actor-coordination-chunk-size 'cold-novelty 64 4)
                     (actor-coordination-chunk-size 'recurrent-barrier 64 4))
               => #t)
        (let ((sum-box (make-atomic-fxbox 0)))
          (actor-coordination-dispatch-wave!
            'recurrent-barrier 2 32
            (lambda (_wid _sbuf lo hi)
              (atomic-fxbox-fetch-add! sum-box (fx- hi lo) (memory-order acquire-release))))
          (check (atomic-fxbox-ref sum-box (memory-order acquire)) => 32))
        (let* ((ov-box (make-atomic-fxbox 0))
               (h (actor-coordination-submit-overlap!
                    'cold-novelty 2 24
                    (lambda (_wid _sbuf lo hi)
                      (atomic-fxbox-fetch-add! ov-box (fx- hi lo) (memory-order acquire-release))))))
          (actor-coordination-await-overlap! h)
          (check (atomic-fxbox-ref ov-box (memory-order acquire)) => 24))
        (shutdown-default-ws-pool!)))

    (test-case "Default WS-pool borrow-fenced resize and shutdown drain before close (zero UAF)"
      (shutdown-default-ws-pool!)
      (let* ((entered (make-completion 'ws-borrow-entered))
             (release-go (make-completion 'ws-borrow-release))
             (shutdown-done (make-completion 'ws-shutdown-done))
             (borrow-err (make-atomic-box #f))
             (pool-was-open (make-atomic-fxbox 0)))
        (let ((borrower
               (spawn/name 'test-ws-borrower
                 (lambda ()
                   (with-catch
                     (lambda (e)
                       (atomic-box-set! borrow-err e (memory-order release))
                       (completion-try-post! entered #t))
                     (lambda ()
                       (with-default-ws-pool 2
                         (lambda (pool)
                           (completion-try-post! entered #t)
                           (completion-wait! release-go)
                           ;; Pool MUST remain open while our borrow is active!
                           (when (not (ws-steal-pool-closed? pool))
                             (atomic-fxbox-set! pool-was-open 1 (memory-order release)))
                           (ws-pool-for-each-range! pool 8 (lambda (_w _s _lo _hi) (void))))))))))
              (shutter
               (spawn/name 'test-ws-shutter
                 (lambda ()
                   (completion-wait! entered)
                   (shutdown-default-ws-pool!)
                   (completion-try-post! shutdown-done #t)))))
          (completion-wait! entered)
          (thread-yield!)
          (thread-yield!)
          ;; Shutdown MUST NOT complete while borrow is held!
          (check (completion-ready? shutdown-done) => #f)
          (completion-try-post! release-go #t)
          (thread-join! borrower)
          (thread-join! shutter)
          (check (atomic-box-ref borrow-err (memory-order acquire)) => #f)
          (check (atomic-fxbox-ref pool-was-open (memory-order acquire)) => 1)
          (check (completion-ready? shutdown-done) => #t)
          (check (default-ws-pool-inflight) => 0))))

    (test-case "WS-pool unwind wave drain and micro-stream broker wait unwind safety"
      (let ((pool (create-ws-steal-pool 3 32 16)))
        (unwind-protect
          (begin
            (let ((caught?
                   (with-catch
                     (lambda (_e) #t)
                     (lambda ()
                       (ws-pool-for-each-range!
                         pool 12
                         (lambda (_w _s lo _hi)
                           (when (fx= lo 0) (error "injected wave fault")))
                         2)
                       #f))))
              (check caught? => #t))
            ;; Next wave MUST succeed cleanly with zero stale-channel tokens or deadlock.
            (let ((cnt (make-atomic-fxbox 0)))
              (ws-pool-for-each-range!
                pool 20
                (lambda (_w _s lo hi)
                  (atomic-fxbox-fetch-add! cnt (fx- hi lo) (memory-order acquire-release)))
                2)
              (check (atomic-fxbox-ref cnt (memory-order acquire)) => 20)))
          (ws-steal-pool-close! pool)))
      (let ((brk (new-micro-stream-broker)))
        (let-values (((rows _ep) (micro-stream-wait-or-drain! brk 8 0.005)))
          (check rows => '())
          (check (fx-counter-ref (micro-stream-broker-sleeping? brk)) => 0))))

    (test-case "Two-phase stream-race zero torn payload and resilient cancel fanout"
      (let ((torn (make-atomic-fxbox 0))
            (mismatch (make-atomic-fxbox 0)))
        (let round-lp ((r 0))
          (when (fx< r 30)
            (let* ((arb (new-stream-race-arbiter "r-stress" 10 6))
                   (go (make-atomic-fxbox 0))
                   (proposers
                    (let mk ((i 0) (acc '()))
                      (if (fx>= i 6) acc
                        (let ((sid i))
                          (mk (fx+ i 1)
                              (cons
                                (spawn/name 'test-race-prop
                                  (lambda ()
                                    (let spin ()
                                      (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                                        (thread-yield!) (spin)))
                                    (stream-race-propose! arb sid 10 (list 'payload sid r))
                                    (stream-race-record-done! arb)))
                                acc))))))
                   (observer
                    (spawn/name 'test-race-obs
                      (lambda ()
                        (let spin ()
                          (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                            (thread-yield!) (spin)))
                        (let-values (((st widx pl _ep) (stream-race-await-winner! arb 2.0)))
                          (when (eq? st 'won)
                            (cond
                             ((not (pair? pl))
                              (atomic-fxbox-fetch-add! torn 1 (memory-order acquire-release)))
                             ((not (equal? pl (list 'payload widx r)))
                              (atomic-fxbox-fetch-add! mismatch 1 (memory-order acquire-release))))))))))
              (atomic-fxbox-set! go 1 (memory-order release))
              (for-each thread-join! proposers)
              (thread-join! observer)
              (check (stream-race-await-drained! arb) => 6))
            (round-lp (fx+ r 1))))
        (check (atomic-fxbox-ref torn (memory-order acquire)) => 0)
        (check (atomic-fxbox-ref mismatch (memory-order acquire)) => 0))
      ;; Dead thread in wake list MUST NOT block live actor cancel delivery.
      (let* ((rf (new-race-cancel-fence 32))
             (dead-th (spawn/name 'test-dead-waiter (lambda () 'done)))
             (live-got (make-completion 'live-cancel-got))
             (live-th (spawn/name 'test-live-waiter
                        (lambda ()
                          (let ((m (thread-receive)))
                            (completion-try-post! live-got m))))))
        (thread-join! dead-th)
        (race-register-wake-thread! rf "race-dead-mix" 5 dead-th)
        (race-register-wake-thread! rf "race-dead-mix" 5 live-th)
        (check (race-cancel-with-epoch! rf "race-dead-mix" 5) => #t)
        (let ((msg (completion-wait! live-got)))
          (check (and (pair? msg) (eq? (car msg) 'kont-race-cancel)) => #t))
        (thread-join! live-th)))

    (test-case "4D credit rehydrate pin compensation and flight overwrite ghost cleanup"
      (let* ((reg (make-parked-continuation-registry))
             (lg (new-credit-ledger 32))
             (cap (make-stock-4d 100 100 8 64))
             (need (make-stock-4d 10 80 4 32))
             (dem (make-frame-demand-descriptor '("f1") #f 0 0 0 "" 0 '() '()))
             (pe (registry-register! reg "br-1" 10 dem
                                     (lambda () +CONT-STATE-PENDING+)
                                     (lambda () #t)
                                     (lambda () #t))))
        (credit-ledger-set-capacity! lg "n1" cap)
        (let-values (((ls _h) (credit-lease-acquire!
                                lg "n1" "req-1" need
                                priority: 5 hibernatable?: #t
                                cont-id: (parked-cont-entry-id pe) reg: reg)))
          (check (and ls #t) => #t)
          (check (registry-pinned-count reg) => 1)
          ;; Force hibernation via higher-priority demand -> detaches QSBR pin.
          (let-values (((ok? _tids) (credit-plan-hibernation! lg "n1" (make-stock-4d 0 70 0 0) 50)))
            (check ok? => #t)
            (check (credit-lease-state ls) => +LEASE-HIBERNATED+)
            (check (registry-pinned-count reg) => 0))
          ;; Rehydrate cleanly -> pin reattaches, then release -> conserved & unpinned.
          (check (credit-lease-rehydrate! lg ls 25) => #t)
          (check (registry-pinned-count reg) => 1)
          (check (credit-lease-release! lg ls) => #t)
          (registry-unregister! reg (parked-cont-entry-id pe))
          (check (registry-pinned-count reg) => 0)
          (check (credit-ledger-all-conserved? lg) => #t)))
      ;; Flight overwrite onto a new home node MUST unlink old home node bucket (zero ghost).
      (let ((tr (new-takeover-tracker 32)))
        (flight-register! tr "fl-move" "node-a" 1 'd1)
        (flight-register! tr "fl-move" "node-b" 2 'd2)
        (let-values (((claimed-a _sk-a)
                      (flight-claim-node-disconnect! tr "node-a" (lambda (_fr) "node-c") 3)))
          (check claimed-a => '())
          (check (flight-state tr "fl-move") => +FLIGHT-ACTIVE+)
          (check (flight-owner tr "fl-move") => "node-b"))
        (let-values (((claimed-b _sk-b)
                      (flight-claim-node-disconnect! tr "node-b" (lambda (_fr) "node-c") 4)))
          (check (length claimed-b) => 1)
          (check (flight-state tr "fl-move") => +FLIGHT-TAKEN-OVER+)
          (check (flight-owner tr "fl-move") => "node-c"))))

    (test-case "6-actor concurrent topic membership stress and affinity scrub/monotonicity"
      (let* ((dir (new-topic-directory 64))
             (errs (make-atomic-fxbox 0))
             (actors
              (let mk ((t 0) (acc '()))
                (if (fx>= t 6) acc
                  (let ((nid (string-append "actor-" (number->string t))))
                    (mk (fx+ t 1)
                        (cons
                          (spawn/name 'test-topic-actor
                            (lambda ()
                              (with-catch
                                (lambda (_e) (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release)))
                                (lambda ()
                                  (let lp ((i 0))
                                    (when (fx< i 40)
                                      (topic-directory-subscribe! dir nid '("k-shared" "k-alt") #f)
                                      (topic-directory-targets dir '("k-shared" "k-alt"))
                                      (if (fx= (fxremainder i 3) 0)
                                        (topic-directory-remove-node! dir nid)
                                        (topic-directory-unsubscribe! dir nid '("k-shared" "k-alt") #f))
                                      (lp (fx+ i 1))))
                                  (topic-directory-remove-node! dir nid)))))
                          acc)))))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)
        (let ((st (topic-directory-stats dir)))
          (check (cdr (assq 'topic_keys_count st)) => 0)
          (check (cdr (assq 'tracked_nodes_count st)) => 0)))
      ;; Affinity delete & node move scrub node indices cleanly, and advance never regresses.
      (let ((ad (new-affinity-directory 32)))
        (affinity-put! ad "p1" "node-a" 10 8 "dg")
        (affinity-put! ad "p1" "node-b" 12 8 "dg")
        (check (affinity-evict-node! ad "node-a") => 0)
        (check (affinity-entry-node-id (affinity-lookup ad "p1")) => "node-b")
        (affinity-advance-epoch! ad 7)
        (check (affinity-entry-epoch (affinity-lookup ad "p1")) => 12)
        (affinity-advance-epoch! ad 20)
        (check (affinity-entry-epoch (affinity-lookup ad "p1")) => 20)
        (check (affinity-delete! ad "p1") => #t)
        (check (affinity-evict-node! ad "node-b") => 0)
        (check (affinity-lookup ad "p1") => #f)))))
