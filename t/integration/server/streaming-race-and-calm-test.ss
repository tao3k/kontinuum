;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Actor-Fanout Streaming Tree-Race & CALM Quorum Suite
;;; (`REQ-ANIP-3`, ADR-0073 §3.9 Law 3):
;;;   1. Monotonic epoch-fenced `race-cancel-fence` (stale old-epoch cancel NEVER
;;;      kills newer-epoch winner; racing newer cancel survives old clear; zero-hop
;;;      mailbox wakeup on parked loser thread).
;;;   2. Live 4-node binary `:std/actor` streaming `distributed-tree-race`:
;;;      fast shard wins at token 2, epoch-fenced `CANCEL` kills all 3 slow shards
;;;      within `<= 1` extra token, zero leaked COW slabs!
;;;   3. CALM `2-of-3` monotone early-wakeup vs duplicate replay `[0, 0]`
;;;      (`LangGraph #9106` rejected!) vs non-monotone stratified negation
;;;      (`monotone? = #f` strictly waits for 3/3 frontier closure) vs fail-fast.
;;;   4. Live 3-node `:std/actor` router `['calm-quorum-dispatch ...]` loopback.
;;;   5. 8-thread concurrent `stream-race-arbiter` CAS uniqueness stress (50 rounds).

(import :std/test
        :std/actor
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export streaming-race-and-calm-test)

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

;; Condvar wait helper (zero `thread-sleep!` in hot/runtime paths).
(def (%wait-ms (ms : :fixnum))
  (let ((mu (make-mutex 'd4-wait))
        (cv (make-condition-variable 'd4-wait-cv)))
    (mutex-lock! mu)
    (mutex-unlock! mu cv (/ (exact->inexact ms) 1000.0))))

;; Mock stepping `:std/actor` engine worker tracking exact COW slab refcounts
;; and checking wait-free epoch-fenced `race-box-cancelled-at-epoch?` before EVERY token!
(def (%spawn-stepping-worker (nid : :string) (win-at-step : :fixnum) (step-ms : :fixnum)
                             (fence : race-cancel-fence) slabs-box post-cancel-max-box
                             cancel-seen-box)
  (let ((th (spawn/name (string->symbol (string-append "step-" nid))
              (lambda ()
                (let loop ()
                  (<- protocol: proto:/kontinuum-engine
                      (['tree-repair-race-shard-epoch race-id race-epoch _req-id _prompt
                        max-toks _regex _delim _pmax _brs _mode _mrep]
                       (let ((in-reply @envelope))
                         (spawn/name (list 'step-run nid)
                           (lambda ()
                             (let ((cbox (race-acquire-fence-box! fence race-id))
                                   (cancelled? #f)
                                   (emitted 0)
                                   (after-c 0)
                                   (won? #f))
                               ;; Allocate 4 simulated COW slabs on entry; ALWAYS drop on unwind!
                               (fx-counter-add! slabs-box 4)
                               (unwind-protect
                                 (let slp ((st 0))
                                   (cond
                                    ((race-box-cancelled-at-epoch? cbox race-epoch)
                                     (set! cancelled? #t))
                                    ((fx>= st max-toks) (void))
                                    (else
                                     (let ((already-c? (race-box-cancelled-at-epoch? cbox race-epoch)))
                                       (%wait-ms step-ms)
                                       (set! emitted (fx+ emitted 1))
                                       (when already-c? (set! after-c (fx+ after-c 1)))
                                       (if (and (fx>= win-at-step 0) (fx= st win-at-step))
                                         (set! won? #t)
                                         (slp (fx+ st 1)))))))
                                 (fx-counter-add! slabs-box -4))
                               (fx-counter-max! post-cancel-max-box after-c)
                               (send-reply!
                                 `((winner-idx . ,(if won? 0 -1))
                                   (cancelled-by-coordinator . ,cancelled?)
                                   (tokens-emitted . ,emitted)
                                   (tokens-after-cancel . ,after-c)
                                   (race-epoch . ,race-epoch)
                                   (branches . ,(if won?
                                                  (list `((full-text . ,(string-append "win:" nid))))
                                                  '())))
                                 in-reply)))))
                       (loop))
                      (['cancel-tree-race-epoch race-id cancel-epoch]
                       (let ((applied? (race-cancel-with-epoch! fence race-id cancel-epoch)))
                         (when applied? (fx-counter-add! cancel-seen-box 1))
                         (--> `((status . cancelled) (applied . ,applied?) (epoch . ,cancel-epoch))))
                       (loop))
                      (['calm-probe delay-ms val]
                       (let ((in-reply @envelope))
                         (spawn/name (list 'calm-p nid)
                           (lambda ()
                             (when (fx> delay-ms 0) (%wait-ms delay-ms))
                             (send-reply! val in-reply))))
                       (loop))
                      ('stop
                       (--> 'stopped))))))))
    (LocalActor th)))

(def streaming-race-and-calm-test
  (test-suite "Streaming Epoch-Fenced Tree-Race & CALM k-of-n Quorum"

    ;; ------------------------------------------------------------------------
    ;; Case 1: Monotonic epoch-fenced cancellation & zero-hop mailbox wake
    ;; ------------------------------------------------------------------------
    (test-case "epoch-fenced cancel never kills newer epoch & wakes parked losers"
      (let ((rf (new-race-cancel-fence 64)))
        (check (race-cancelled-at-epoch? rf "r1" 1) => #f)
        ;; Stale cancel at epoch 3 cancels epochs 1..3, MUST NOT kill epoch 5!
        (check (race-cancel-with-epoch! rf "r1" 3) => #t)
        (check (race-cancel-with-epoch! rf "r1" 2) => #f) ;; older cancel ignored!
        (check (race-cancelled-at-epoch? rf "r1" 3) => #t)
        (check (race-cancelled-at-epoch? rf "r1" 5) => #f)
        ;; Clearing epoch 2 MUST NOT delete active cancel fence at epoch 3!
        (check (race-clear-fence! rf "r1" 2) => #f)
        (check (race-cancelled-at-epoch? rf "r1" 3) => #t)
        ;; Zero-hop wakeup: parked thread at epoch 4 wakes on cancel(5); thread at epoch 7 stays untouched!
        (let* ((w4 (make-fx-counter 0))
               (w7 (make-fx-counter 0))
               (th4 (make-thread
                      (lambda ()
                        (let ((m (thread-receive)))
                          (when (and (pair? m) (eq? (car m) 'kont-race-cancel))
                            (fx-counter-add! w4 1))))))
               (th7 (make-thread
                      (lambda ()
                        (let ((m (thread-receive)))
                          (when (and (pair? m) (eq? (car m) 'kont-race-cancel))
                            (fx-counter-add! w7 1)))))))
          (thread-start! th4)
          (thread-start! th7)
          (check (race-register-wake-thread! rf "r1" 4 th4) => #f)
          (check (race-register-wake-thread! rf "r1" 7 th7) => #f)
          (check (race-cancel-with-epoch! rf "r1" 5) => #t)
          (thread-join! th4)
          (thread-send th7 'stop)
          (thread-join! th7)
          (check (fx-counter-ref w4) => 1)
          (check (fx-counter-ref w7) => 0))
        ;; Clearing epoch 5 MUST keep fence alive because epoch-7 waiter was registered;
        ;; clearing epoch 7 removes fence cleanly (zero leak)!
        (check (race-clear-fence! rf "r1" 5) => #f)
        (check (race-clear-fence! rf "r1" 7) => #t)
        (check (%al (race-fence-stats rf) 'active_fences) => 0)
        ;; Non-positive cancel/clear epochs strictly fail closed (zero wildcard poisoning).
        (check (race-cancel-with-epoch! rf "r-nonpos" 0) => #f)
        (check (race-cancel-with-epoch! rf "r-nonpos" -3) => #f)
        (check (race-cancelled-at-epoch? rf "r-nonpos" 1) => #f)
        (check (race-cancelled-at-epoch? rf "r-nonpos" 999999) => #f)
        (check (%al (race-fence-stats rf) 'active_fences) => 0)
        (check (race-cancel-with-epoch! rf "r-nonpos" 4) => #t)
        (check (race-clear-fence! rf "r-nonpos" 0) => #f)
        (check (race-clear-fence! rf "r-nonpos" -1) => #f)
        (check (race-cancelled-at-epoch? rf "r-nonpos" 4) => #t)
        (check (race-clear-fence! rf "r-nonpos" 4) => #t)
        (check (%al (race-fence-stats rf) 'active_fences) => 0)))

    ;; ------------------------------------------------------------------------
    ;; Case 2: Live 4-node binary streaming tree race (<= 1 token lag, 0 leak)
    ;; ------------------------------------------------------------------------
    (test-case "4-node live streaming tree-race cancels losers <= 1 token & leaks 0 slabs"
      (let* ((f0 (new-race-cancel-fence 32))
             (f1 (new-race-cancel-fence 32))
             (f2 (new-race-cancel-fence 32))
             (f3 (new-race-cancel-fence 32))
             (slabs (make-fx-counter 0))
             (max-after (make-fx-counter 0))
             (cancels (make-fx-counter 0))
             ;; node-0 wins fast at step 1 (2ms/step); nodes 1..3 run up to 60 steps (4ms/step).
             (p0 (%spawn-stepping-worker "w0" 1 2 f0 slabs max-after cancels))
             (p1 (%spawn-stepping-worker "w1" -1 4 f1 slabs max-after cancels))
             (p2 (%spawn-stepping-worker "w2" -1 4 f2 slabs max-after cancels))
             (p3 (%spawn-stepping-worker "w3" -1 4 f3 slabs max-after cancels))
             (router (start-cluster-router!)))
        (unwind-protect
          (begin
            (cluster-call router ['register-worker "w0" "did:w0" p0 "audit" #t])
            (cluster-call router ['register-worker "w1" "did:w1" p1 "audit" #t])
            (cluster-call router ['register-worker "w2" "did:w2" p2 "audit" #t])
            (cluster-call router ['register-worker "w3" "did:w3" p3 "audit" #t])
            (let ((res (cluster-call router
                         ['distributed-tree-race "race-d4" "p" ".*" #f 2
                          '((60 ()) (60 ()) (60 ()) (60 ())) 1 #t])))
              (check (%al res 'winner-node-id) => "w0")
              (check (%al res 'winner-json) => "win:w0")
              (check (%al res 'cancel-broadcasts-sent) => 3)
              (check (%al res 'remote-cancelled-shards) => 3)
              ;; Strictly `<= 1` token emitted after cancel & `0` leaked COW slabs!
              (check (fx<= (fx-counter-ref max-after) 1) => #t)
              (check (fx-counter-ref slabs) => 0)
              ;; Every losing shard stopped far short of 60 tokens!
              (for-each
                (lambda (sr)
                  (when (eq? (%al sr 'cancelled-by-coordinator #f) #t)
                    (check (fx< (%al sr 'tokens-emitted 99) 30) => #t)))
                (%al res 'shard-results '()))))
          (begin
            (cluster-call router 'stop)
            (for-each (lambda (p) (engine-actor-call p 'stop)) (list p0 p1 p2 p3))))))

    ;; ------------------------------------------------------------------------
    ;; Case 3: CALM 2-of-3 replay guard, non-monotone closure & fail-fast
    ;; ------------------------------------------------------------------------
    (test-case "CALM k-of-n rejects duplicate replay & blocks early wake when non-monotone"
      ;; Duplicate replay `[0, 0]` (`LangGraph #9106`) MUST NOT reach k=2!
      (let* ((cancelled? (make-fx-counter 0))
             (col (new-calm-quorum-collector 2 3 #t (lambda (_) (fx-counter-add! cancelled? 1)))))
        (check (calm-quorum-submit! col 'issuer-0 'v0) => #t)
        (check (calm-quorum-submit! col 'issuer-0 'v0-dup) => #f)
        (check (%al (calm-quorum-stats col) 'duplicate_replays_rejected) => 1)
        (let-values (((st _r _cl) (calm-quorum-await! col 0.005)))
          (check st => 'timeout))
        ;; Second DISTINCT issuer meets 2-of-3 immediately and triggers straggler cancel!
        (check (calm-quorum-submit! col 'issuer-1 'v1) => #t)
        (let-values (((st res closed?) (calm-quorum-await! col 0.1)))
          (check st => 'quorum-met)
          (check (length res) => 2)
          (check closed? => #f)
          (check (fx-counter-ref cancelled?) => 1)))

      ;; Non-monotone (`monotone? = #f`): 2-of-3 MUST NOT wake until 3rd settles!
      (let ((col-nm (new-calm-quorum-collector 2 3 #f #f)))
        (calm-quorum-submit! col-nm 'a 1)
        (calm-quorum-submit! col-nm 'b 2)
        (let-values (((st _r cl) (calm-quorum-await! col-nm 0.005)))
          (check st => 'timeout)
          (check cl => #f))
        (calm-quorum-record-error! col-nm 'c 'slow-err)
        (let-values (((st res cl) (calm-quorum-await! col-nm 0.1)))
          (check st => 'quorum-met)
          (check (length res) => 2)
          (check cl => #t)))

      ;; Monotone quorum-impossible fail-fast (2 errors out of 3 when k=2 -> immediate return!).
      (let ((col-ff (new-calm-quorum-collector 2 3 #t #f)))
        (calm-quorum-record-error! col-ff 'a 'e1)
        (calm-quorum-record-error! col-ff 'b 'e2)
        (let-values (((st _r cl) (calm-quorum-await! col-ff 0.1)))
          (check st => 'quorum-impossible)
          (check cl => #f))))

    ;; ------------------------------------------------------------------------
    ;; Case 4: Live 3-node `:std/actor` router `calm-quorum-dispatch`
    ;; ------------------------------------------------------------------------
    (test-case "3-node router calm-quorum-dispatch wakes early on monotone 2-of-3"
      (let* ((sl (make-fx-counter 0)) (ma (make-fx-counter 0)) (cs (make-fx-counter 0))
             (p0 (%spawn-stepping-worker "c0" -1 1 (new-race-cancel-fence 16) sl ma cs))
             (p1 (%spawn-stepping-worker "c1" -1 1 (new-race-cancel-fence 16) sl ma cs))
             (p2 (%spawn-stepping-worker "c2" -1 1 (new-race-cancel-fence 16) sl ma cs))
             (router (start-cluster-router!)))
        (unwind-protect
          (begin
            (cluster-call router ['register-worker "c0" "did:c0" p0 "audit" #t])
            (cluster-call router ['register-worker "c1" "did:c1" p1 "audit" #t])
            (cluster-call router ['register-worker "c2" "did:c2" p2 "audit" #t])
            (let* ((t0 (time->seconds (current-time)))
                   (res (cluster-call router
                          ['calm-quorum-dispatch 2 #t
                           '((calm-probe 2 ok-0) (calm-probe 4 ok-1) (calm-probe 140 slow-2))
                           5.0 #t "calm-r1"]))
                   (dt-ms (* 1000.0 (- (time->seconds (current-time)) t0))))
              (check (%al res 'status) => 'quorum-met)
              (check (%al res 'frontier-closed) => #f)
              (check (length (%al res 'results '())) => 2)
              (check (fl< dt-ms 100.0) => #t))
            ;; Wait briefly so detached `slow-2` probe finishes before actor stop.
            (%wait-ms 150))
          (begin
            (cluster-call router 'stop)
            (for-each (lambda (p) (engine-actor-call p 'stop)) (list p0 p1 p2))))))

    ;; ------------------------------------------------------------------------
    ;; Case 5: 8-thread concurrent `stream-race-arbiter` CAS uniqueness (50x)
    ;; ------------------------------------------------------------------------
    (test-case "stream-race-arbiter elects unique winner across 50x 8-thread races"
      (let ((bad 0))
        (let rnd ((r 0))
          (when (fx< r 50)
            (let* ((wins  (make-fx-counter 0))
                   (start (make-fx-counter 0))
                   (arb   (new-stream-race-arbiter "u" 10 8
                            (lambda (_w _p) (fx-counter-add! wins 1))))
                   (ths
                    (let mk ((t 0) (acc '()))
                      (if (fx>= t 8)
                        acc
                        (let ((th (make-thread
                                    (lambda ()
                                      (let spin ()
                                        (when (fx= (fx-counter-ref start) 0)
                                          (thread-yield!) (spin)))
                                      ;; Stale epoch 9 MUST always fail!
                                      (stream-race-propose! arb t 9 'stale)
                                      (stream-race-propose! arb t 10 t)
                                      (stream-race-record-done! arb)))))
                          (thread-start! th)
                          (mk (fx+ t 1) (cons th acc)))))))
              (fx-counter-set! start 1)
              (for-each thread-join! ths)
              (stream-race-await-drained! arb)
              (unless (and (fx= (fx-counter-ref wins) 1)
                           (fx>= (stream-race-winner-idx arb) 0)
                           (fx= (%al (stream-race-stats arb) 'stale_proposal_rejects) 8))
                (set! bad (fx+ bad 1))))
            (rnd (fx+ r 1))))
        (check bad => 0)))))
