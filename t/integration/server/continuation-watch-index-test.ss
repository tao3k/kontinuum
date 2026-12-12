;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D1 Standalone Actor-Fanout Integration Suite (`REQ-ANIP-4` & `REQ-ANIP-7`):
;;;   1. Inverted `ConcurrentTable` watch-index exact equivalence vs full scan
;;;      (multi-key dedup, opaque widening, wait-free miss, 8-thread concurrent
;;;       unregister+register logical-deletion stress with zero lost watchers).
;;;   2. Strict O(1) per-shard refcounted `registry-min-parked-epoch` exactness.
;;;   3. Tri-state QSBR lease anti-starvation (`PINNED <-> WATCH-ONLY`) end-to-end
;;;      against live `moe-strata-table` reclamation while retaining push watches.
;;;   4. Single-winner CAS `wake-fn` at-most-once delivery under 8-thread
;;;      concurrent retraction x resume/abort races (`auto-abort?` included).
;;;   5. Live 64-thread Gambit green-thread mailbox wakeup (`make-mailbox-wake-fn`):
;;;      exact 4 affected actors wake, 60 immune siblings receive 0 messages.
;;;   6. Live `invalidate-continuations-from-fact-response!` O(|cone|+|opaque|) path.

(import :std/test
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-watch-index
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/engine
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache)

(export continuation-watch-index-test)

(def (%mk-demand (keys : :list) (opaque? : :boolean := #f) (pos : :fixnum := 4)
                 (floor : :fixnum := 0))
  => frame-demand-descriptor
  (make-frame-demand-descriptor
    keys opaque? floor floor 0 "d1-test" 1 '()
    (map (lambda (k) (cons k pos)) keys)))

(def (%mk-stub-state)
  ;; Returns `(values box state-fn inv-fn abort-fn dirty-box)`.
  (let ((st (make-fx-counter +CONT-STATE-PENDING+))
        (dt (make-fx-counter 0)))
    (values
      st
      (lambda () (fx-counter-ref st))
      (lambda ()
        (if (fx= (fx-counter-ref st) +CONT-STATE-PENDING+)
          (begin (fx-counter-set! dt 1) #t)
          #f))
      (lambda ()
        (fx= (fx-counter-cas! st +CONT-STATE-PENDING+ +CONT-STATE-ABORTED+)
             +CONT-STATE-PENDING+))
      dt)))

(def (%sort-fx (xs : :list)) => :list
  (let lp ((rest xs :- :list) (acc '() :- :list))
    => :list
    (if (null? rest)
      acc
      (let ((x (:- (car rest) :fixnum)))
        (lp (cdr rest)
            (let ins ((ys acc :- :list))
              => :list
              (cond
               ((null? ys) (list x))
               ((fx<= x (:- (car ys) :fixnum)) (cons x ys))
               (else (cons (car ys) (ins (cdr ys)))))))))))

(def continuation-watch-index-test
  (test-suite "Wave D1 Inverted Watch Index, O(1) Epoch & Tri-State QSBR Lease"

    ;; ------------------------------------------------------------------------
    ;; Case 1: Exact equivalence, dedup, opaque widening & 8-thread delete/add
    ;; ------------------------------------------------------------------------
    (test-case "inverted watch index exactness, wait-free miss & 8-thread churn"
      (let ((reg (make-parked-continuation-registry))
            (ids '()))
        (let-values (((_s1 sf1 if1 af1 _d1) (%mk-stub-state))
                     ((_s2 sf2 if2 af2 _d2) (%mk-stub-state))
                     ((_s3 sf3 if3 af3 _d3) (%mk-stub-state))
                     ((_s4 sf4 if4 af4 _d4) (%mk-stub-state)))
          (let ((e1 (registry-register! reg 'multi 10 (%mk-demand '("F-A" "F-B")) sf1 if1 af1))
                (e2 (registry-register! reg 'only-b 11 (%mk-demand '("F-B")) sf2 if2 af2))
                (e3 (registry-register! reg 'immune 12 (%mk-demand '("F-Z")) sf3 if3 af3))
                (e4 (registry-register! reg 'opaque 13 (%mk-demand '() #t) sf4 if4 af4)))
            (set! ids (map parked-cont-entry-id (list e1 e2 e3 e4)))
            (check (registry-watches-fact? reg "F-A") => #t)
            (check (registry-watches-fact? reg "F-B") => #t)
            (check (registry-watches-fact? reg "NEVER-WATCHED") => #f)
            ;; Retracting BOTH "F-A" and "F-B" must deduplicate `e1` (3 affected: e1, e2, e4; 1 immune: e3).
            (let-values (((decs-fast imm-cnt mode-f)
                          (registry-invalidate-facts-fast! reg '("F-A" "F-B"))))
              (check mode-f => 'dred)
              (check imm-cnt => 1)
              (check (%sort-fx (map invalidation-decision-cont-id decs-fast))
                     => (%sort-fx (list (parked-cont-entry-id e1)
                                        (parked-cont-entry-id e2)
                                        (parked-cont-entry-id e4)))))
            (let-values (((decs-full imm-ids mode-l)
                          (registry-invalidate-facts! reg '("F-A" "F-B"))))
              (check mode-l => 'dred)
              (check imm-ids => (list (parked-cont-entry-id e3)))
              (check (length decs-full) => 3))
            (for-each (lambda (id) (check (registry-unregister! reg id) => #t)) ids)
            (check (registry-live-count reg) => 0)
            (check (registry-watches-fact? reg "F-A") => #f)
            (check (registry-watches-fact? reg "F-B") => #f)
            (let ((st (registry-stats reg)))
              (check (cdr (assq 'watch_keys_count st)) => 0)
              (check (cdr (assq 'watch_opaque_count st)) => 0)))))

      ;; 8-thread concurrent register + unregister on the SAME hot key (zero lost watchers!).
      (let* ((reg     (make-parked-continuation-registry))
             (lost-anchor (make-fx-counter 0))
             (start   (make-fx-counter 0)))
        (let-values (((_sa sfa ifa afa _da) (%mk-stub-state)))
          (let* ((anchor (registry-register! reg 'anchor 1 (%mk-demand '("HOT-KEY")) sfa ifa afa))
                 (aid    (parked-cont-entry-id anchor))
                 (workers
                  (let mk ((t 0) (acc '()))
                    (if (fx>= t 8)
                      acc
                      (let ((th (make-thread
                                  (lambda ()
                                    (let spin ()
                                      (when (fx= (fx-counter-ref start) 0)
                                        (thread-yield!) (spin)))
                                    (let lp ((i 0))
                                      (when (fx< i 120)
                                        (let-values (((_s sf iv af _d) (%mk-stub-state)))
                                          (let ((e (registry-register!
                                                     reg i 2 (%mk-demand '("HOT-KEY")) sf iv af)))
                                            (unless (registry-watches-fact? reg "HOT-KEY")
                                              (fx-counter-add! lost-anchor 1))
                                            (registry-unregister! reg (parked-cont-entry-id e))))
                                        (lp (fx+ i 1))))))))
                        (thread-start! th)
                        (mk (fx+ t 1) (cons th acc)))))))
            (fx-counter-set! start 1)
            (for-each thread-join! workers)
            (check (fx-counter-ref lost-anchor) => 0)
            (check (registry-watches-fact? reg "HOT-KEY") => #t)
            (let-values (((decs imm _m) (registry-invalidate-facts-fast! reg '("HOT-KEY"))))
              (check (length decs) => 1)
              (check (invalidation-decision-cont-id (car decs)) => aid)
              (check imm => 0))
            (registry-unregister! reg aid)
            (check (registry-watches-fact? reg "HOT-KEY") => #f)
            (check (cdr (assq 'watch_keys_count (registry-stats reg))) => 0)))))

    ;; ------------------------------------------------------------------------
    ;; Case 2: Strict O(1) min-parked-epoch exactness & prune-settled cleanup
    ;; ------------------------------------------------------------------------
    (test-case "O(1) registry-min-parked-epoch duplicate & out-of-order removal"
      (let ((reg (make-parked-continuation-registry))
            (eps '(50 10 90 10 30 70 20 100 10 40 60 80 15 25 35 45 5 5 99))
            (entries '())
            (st-boxes '()))
        (check (registry-min-parked-epoch reg) => #f)
        (for-each
          (lambda (ep)
            (let-values (((sb sf iv af _d) (%mk-stub-state)))
              (set! st-boxes (cons sb st-boxes))
              (set! entries (cons (registry-register! reg ep ep (%mk-demand '("K")) sf iv af) entries))))
          eps)
        (set! entries (reverse entries))
        (set! st-boxes (reverse st-boxes))
        (check (registry-live-count reg) => (length eps))
        (check (registry-min-parked-epoch reg) => 5)
        ;; Remove first `5` -> duplicate `5` still keeps min = 5.
        (let ((fives (filter (lambda (e) (fx= (parked-cont-entry-epoch e) 5)) entries)))
          (registry-unregister! reg (parked-cont-entry-id (car fives)))
          (check (registry-min-parked-epoch reg) => 5)
          ;; Remove second `5` -> min jumps strictly to 10!
          (registry-unregister! reg (parked-cont-entry-id (cadr fives)))
          (check (registry-min-parked-epoch reg) => 10))
        ;; Settle remaining entries externally and verify `registry-prune-settled!` cleans up.
        (for-each (lambda (sb) (fx-counter-set! sb +CONT-STATE-RESUMED+)) st-boxes)
        (check (registry-prune-settled! reg) => (fx- (length eps) 2))
        (check (registry-live-count reg) => 0)
        (check (registry-pinned-count reg) => 0)
        (check (registry-min-parked-epoch reg) => #f)
        (check (cdr (assq 'watch_keys_count (registry-stats reg))) => 0)))

    ;; ------------------------------------------------------------------------
    ;; Case 3: Tri-state QSBR lease anti-starvation (live moe-strata-table)
    ;; ------------------------------------------------------------------------
    (test-case "tri-state QSBR lease detach unblocks moe-strata reclaim & keeps watch"
      (let ((reg (make-parked-continuation-registry))
            (tbl (create-moe-strata-table 1 4 1024 1024 0))
            (pk  #f)
            (woken '()))
        (moe-strata-pin-lookahead! tbl 0 '#(0))
        (moe-strata-unpin-lookahead! tbl 0 '#(0))
        (unwind-protect
          (begin
            (moe-strata-attach-continuation-registry! reg)
            (with-continuation-epoch 1
              (lambda ()
                (with-effect-handlers
                  (make-effect-handler-table
                    (cons 'sleep (lambda (_ ek) (set! pk ek) 'parked)))
                  (lambda ()
                    (with-demand-read-at "FACT-7" 12
                      (lambda () (perform! 'sleep #f)))))))
            (park-effect-k! reg pk 'long-wait-actor 0 3 -1
                            (lambda (dec) (set! woken (cons dec woken)))
                            #t)
            (check (registry-pinned-count reg) => 1)
            (check (registry-watch-only-count reg) => 0)
            (check (registry-min-parked-epoch reg) => 1)
            ;; Pinned sleeper at epoch 1 blocks reclamation of epoch-1 slab.
            (check (moe-strata-reclaim-unpinned! tbl reg 2 2) => 0)
            ;; Detach epoch pin (`PINNED -> WATCH-ONLY`)!
            (check (detach-effect-k-epoch-pin! pk) => #t)
            (check (detach-effect-k-epoch-pin! pk) => #f) ;; idempotent false
            (check (registry-live-count reg) => 1)
            (check (registry-pinned-count reg) => 0)
            (check (registry-watch-only-count reg) => 1)
            (check (registry-min-parked-epoch reg) => #f)
            (check (cdr (assq 'epoch_detaches_total (registry-stats reg))) => 1)
            ;; Slab reclaim is IMMEDIATELY unblocked!
            (check (moe-strata-reclaim-unpinned! tbl reg 2 2) => 1)
            ;; Retracting "FACT-7" STILL marks dirty AND fires zero-hop push wake!
            (let-values (((decs imm _m) (registry-invalidate-facts-fast! reg '("FACT-7"))))
              (check (length decs) => 1)
              (check imm => 0)
              (check (invalidation-decision-p-min (car decs)) => 12))
            (check (effect-continuation-dirty? pk) => #t)
            (check (length woken) => 1)
            ;; Re-attach at fresh epoch 5 works strictly once.
            (check (reattach-effect-k-epoch-pin! pk 5) => #t)
            (check (reattach-effect-k-epoch-pin! pk 6) => #f)
            (check (registry-min-parked-epoch reg) => 5)
            (check (registry-pinned-count reg) => 1)
            (check (registry-watch-only-count reg) => 0)
            (check (abort-effect-k! pk) => #t)
            (check (registry-live-count reg) => 0)
            (check (registry-min-parked-epoch reg) => #f))
          (moe-strata-attach-continuation-registry! #f)))

      ;; Direct `pin-epoch? = #f` starts in `WATCH-ONLY` immediately.
      (let ((reg (make-parked-continuation-registry)))
        (let-values (((_s sf iv af _d) (%mk-stub-state)))
          (let ((e (registry-register! reg 'cold 1 (%mk-demand '("COLD-F"))
                                       sf iv af 0 3 -1 #f #f)))
            (check (registry-live-count reg) => 1)
            (check (registry-pinned-count reg) => 0)
            (check (registry-watch-only-count reg) => 1)
            (check (registry-min-parked-epoch reg) => #f)
            (check (registry-watches-fact? reg "COLD-F") => #t)
            (registry-unregister! reg (parked-cont-entry-id e))
            (check (registry-watch-only-count reg) => 0)))))

    ;; ------------------------------------------------------------------------
    ;; Case 4: Single-winner CAS wakeup under 8-thread concurrent retractions
    ;; ------------------------------------------------------------------------
    (test-case "single-winner wake-fn fires at-most-once under 8-thread race"
      (let ((reg (make-parked-continuation-registry))
            (bad-wakes 0)
            (immune-wakes (make-fx-counter 0)))
        (let-values (((_si sfi ivi afi _di) (%mk-stub-state)))
          (let ((imm-e (registry-register! reg 'imm 1 (%mk-demand '("IMMUNE"))
                                           sfi ivi afi 0 3 -1
                                           (lambda (_) (fx-counter-add! immune-wakes 1)))))
            (let rnd ((r 0))
              (when (fx< r 25)
                (let ((wakes (make-fx-counter 0))
                      (start (make-fx-counter 0))
                      (key   (string-append "RACE-" (number->string r))))
                  (let-values (((_s sf iv af _d) (%mk-stub-state)))
                    (let* ((e (registry-register! reg r 1 (%mk-demand (list key))
                                                  sf iv af 0 3 -1
                                                  (lambda (_) (fx-counter-add! wakes 1))))
                           (ths
                            (let mk ((t 0) (acc '()))
                              (if (fx>= t 8)
                                acc
                                (let ((th (make-thread
                                            (lambda ()
                                              (let spin ()
                                                (when (fx= (fx-counter-ref start) 0)
                                                  (thread-yield!) (spin)))
                                              (registry-invalidate-facts-fast!
                                                reg (list key) (fx= (fxand t 1) 0))))))
                                  (thread-start! th)
                                  (mk (fx+ t 1) (cons th acc)))))))
                      (fx-counter-set! start 1)
                      (for-each thread-join! ths)
                      (registry-unregister! reg (parked-cont-entry-id e))
                      (unless (fx= (fx-counter-ref wakes) 1)
                        (set! bad-wakes (fx+ bad-wakes 1))))))
                (rnd (fx+ r 1))))
            (registry-unregister! reg (parked-cont-entry-id imm-e))))
        (check bad-wakes => 0)
        (check (fx-counter-ref immune-wakes) => 0)))

    ;; ------------------------------------------------------------------------
    ;; Case 5: Live 64-thread Gambit green-thread mailbox wakeup (`ring.scm` path)
    ;; ------------------------------------------------------------------------
    (test-case "64 parked green-thread actors: exact 4 wake, 60 immune get 0 msgs"
      (let* ((reg         (make-parked-continuation-registry))
             (total       64)
             (hot-count   4)
             (ready       (make-fx-counter 0))
             (woken-hot   (make-fx-counter 0))
             (woken-imm   (make-fx-counter 0))
             (done-hot    (make-fx-counter 0))
             (threads     (make-vector total #f)))
        (let lp ((i 0))
          (when (fx< i total)
            (let* ((hot? (fx< i hot-count))
                   (key  (if hot? "FACT-HOT" (string-append "FACT-IMM-" (number->string i))))
                   (th   (make-thread
                           (lambda ()
                             (let-values (((_s sf iv af _d) (%mk-stub-state)))
                               (let ((e (registry-register!
                                          reg i 1 (%mk-demand (list key))
                                          sf iv af 0 3 -1
                                          (make-mailbox-wake-fn (current-thread))
                                          #f))) ;; WATCH-ONLY long-wait actor!
                                 (fx-counter-add! ready 1)
                                 (let ((msg (thread-receive)))
                                   (when (and (pair? msg) (eq? (car msg) 'kont-fact-invalidated))
                                     (if hot?
                                       (begin
                                         (fx-counter-add! woken-hot 1)
                                         (fx-counter-add! done-hot 1))
                                       (fx-counter-add! woken-imm 1))))
                                 (registry-unregister! reg (parked-cont-entry-id e))))))))
              (vector-set! threads i th)
              (thread-start! th)
              (lp (fx+ i 1)))))
        (let wait-ready ()
          (when (fx< (fx-counter-ref ready) total)
            (thread-yield!) (wait-ready)))
        (check (registry-live-count reg) => total)
        (check (registry-watch-only-count reg) => total)
        (check (registry-min-parked-epoch reg) => #f)
        ;; Push-retract `"FACT-HOT"`!
        (let-values (((decs imm-cnt _m) (registry-invalidate-facts-fast! reg '("FACT-HOT"))))
          (check (length decs) => hot-count)
          (check imm-cnt => (fx- total hot-count)))
        (let wait-hot ()
          (when (fx< (fx-counter-ref done-hot) hot-count)
            (thread-yield!) (wait-hot)))
        ;; Cleanly terminate the 60 untouched immune sibling threads.
        (let stop-lp ((i hot-count))
          (when (fx< i total)
            (thread-send (vector-ref threads i) 'stop)
            (stop-lp (fx+ i 1))))
        (let join-lp ((i 0))
          (when (fx< i total)
            (thread-join! (vector-ref threads i))
            (join-lp (fx+ i 1))))
        (check (fx-counter-ref woken-hot) => hot-count)
        (check (fx-counter-ref woken-imm) => 0)
        (check (registry-live-count reg) => 0)
        (check (cdr (assq 'wakes_sent_total (registry-stats reg))) => hot-count)))

    ;; ------------------------------------------------------------------------
    ;; Case 6: Live HTTP fact-response bridge uses `registry-invalidate-facts-fast!`
    ;; ------------------------------------------------------------------------
    (test-case "invalidate-continuations-from-fact-response! returns exact fast counts"
      (let ((reg (make-parked-continuation-registry)))
        (let-values (((_s1 sf1 iv1 af1 _d1) (%mk-stub-state))
                     ((_s2 sf2 iv2 af2 _d2) (%mk-stub-state))
                     ((_s3 sf3 iv3 af3 _d3) (%mk-stub-state)))
          (let ((e1 (registry-register! reg 'b1 1 (%mk-demand (list (canon-fact-id "f_hit"))) sf1 iv1 af1))
                (e2 (registry-register! reg 'b2 1 (%mk-demand (list (canon-fact-id "f_keep_1"))) sf2 iv2 af2))
                (e3 (registry-register! reg 'b3 1 (%mk-demand (list (canon-fact-id "f_keep_2"))) sf3 iv3 af3))
                (resp (hash ("invalidation_plan" (hash ("affected_conclusion_identities" '()))))))
            (let ((j (invalidate-continuations-from-fact-response! reg "f_hit" resp #f #f #t)))
              (check (hash-ref j "affected_count") => 1)
              (check (hash-ref j "immune_count") => 2)
              (check (hash-ref j "mode") => "dred"))
            (check (registry-live-count reg) => 2)
            (registry-unregister! reg (parked-cont-entry-id e1))
            (registry-unregister! reg (parked-cont-entry-id e2))
            (registry-unregister! reg (parked-cont-entry-id e3))))))))
