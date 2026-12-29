;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Actor-Fanout Stress Tests for the Unified Continuation & Atomic Epoch
;;; Runtime Core (Scopes A + B + C + D + C5xC6 Tri-Domain QSBR).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/prompt-compiler
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/engine
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm-branches)

(export continuation-epoch-runtime-test)

(def (%helper-pure-add (x : :fixnum) (y : :fixnum)) => :fixnum (fx+ x y))
(def (%helper-unknown-effect x) x)

(def continuation-epoch-runtime-test
  (test-suite "Unified Continuation & Atomic Epoch Core (A/B/C/D + Tri-Domain QSBR)"

    ;; ------------------------------------------------------------------------
    ;; Case 1: 60-bit inline header word bijection, C6 parity, clone-before-promote
    ;; ------------------------------------------------------------------------
    (test-case "60-bit packed header bijection, C6 bit-16 epoch parity & clone-before-promote"
      (let* ((max-ep +CONT-EPOCH-MASK+)
             (w-hi   (cont-word-pack +CONT-STATE-CLONING+ +CONT-MODE-MULTI-SHOT+ #t 4095 max-ep))
             (w-65k  (cont-word-pack +CONT-STATE-PENDING+ +CONT-MODE-ONE-SHOT+ #f 4095 65536))
             (sw-65k (strata-pack-word +strata-hot+ 7 65536))
             (w-next (cont-word-promote-pending w-65k +CONT-MODE-MULTI-SHOT+)))
        (check (and (fixnum? w-hi) (fx>= w-hi 0)) => #t)
        (check w-hi => #xFFFFFFFFFFFFFFF)
        (check (cont-word-state w-hi) => +CONT-STATE-CLONING+)
        (check (cont-word-mode w-hi) => +CONT-MODE-MULTI-SHOT+)
        (check (cont-word-dirty? w-hi) => #t)
        (check (cont-word-gen w-hi) => 4095)
        (check (cont-word-epoch w-hi) => max-ep)
        ;; Exact bit-16 parity with C6 `moe-strata-cache.ss` and zero 16-bit wrap!
        (check (cont-word-epoch w-65k) => 65536)
        (check (cont-word-epoch w-65k) => (strata-word-epoch sw-65k))
        ;; Gen wraps 4095 -> 0 cleanly, still distinct from pre-clone word (ABA-free!).
        (check (cont-word-gen w-next) => 0)
        (check (not (fx= w-65k w-next)) => #t))

      ;; Clone-before-promote: mid-clone resource error MUST leave mode `'one-shot` & rollback RC!
      (let ((rc1 (make-fx-counter 1))
            (rc2 (make-fx-counter 1))
            (parked #f))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'park (lambda (_p ek) (set! parked ek) 'parked)))
          (lambda ()
            (with-continuation-resource 'r1 rc1
              (lambda (b) (fx-counter-add! b 1))
              (lambda (b) (fx-counter-add! b -1))
              (lambda ()
                (with-continuation-resource 'r2 rc2
                  (lambda (_b) (error "boom-clone-r2"))
                  (lambda (b) (fx-counter-add! b -1))
                  (lambda () (perform! 'park #f)))))))
        (check (effect-continuation-mode parked) => 'one-shot)
        (let ((g0 (effect-continuation-gen parked)))
          (check (with-catch (lambda (_) 'caught) (lambda () (clone-effect-k! parked))) => 'caught)
          (check (effect-continuation-state parked) => +EFFECT-K-PENDING+)
          (check (effect-continuation-mode parked) => 'one-shot) ;; NOT prematurely promoted!
          (check (not (fx= (effect-continuation-gen parked) g0)) => #t)
          (check (fx-counter-ref rc1) => 1)
          (check (fx-counter-ref rc2) => 1))
        (check (abort-effect-k! parked) => #t)
        (check (fx-counter-ref rc1) => 0)
        (check (fx-counter-ref rc2) => 0)))

    ;; ------------------------------------------------------------------------
    ;; Case 2: Tri-Domain QSBR (`C5 x C6`) parked-continuation epoch pin
    ;; ------------------------------------------------------------------------
    (test-case "tri-domain QSBR blocks reclamation while continuation or clone stays parked"
      (let ((reg (make-parked-continuation-registry))
            (rc  (make-fx-counter 1))
            (k0  #f))
        (with-continuation-registry reg
          (lambda ()
            (with-continuation-epoch 65536
              (lambda ()
                (with-effect-handlers
                  (make-effect-handler-table
                    (cons 'pause (lambda (_p ek) (set! k0 ek) 'paused)))
                  (lambda ()
                    (with-continuation-resource 'slab rc
                      (lambda (b) (fx-counter-add! b 1))
                      (lambda (b) (fx-counter-add! b -1))
                      (lambda () (perform! 'pause #f))))))))
          'br-0)
        (check (effect-continuation-epoch k0) => 65536)
        (check (registry-min-parked-epoch reg) => 65536)
        ;; Even after CPU safepoint AND GPU fence pass 65536 (at 65537), parked `k0` blocks reclaim!
        (check (registry-qsbr-reclaimable? reg 65536 65537 65537) => #f)
        ;; Strict `>` also keeps earlier retired epochs safe: 65535 IS reclaimable!
        (check (registry-qsbr-reclaimable? reg 65535 65537 65537) => #t)
        ;; Clone auto-attaches to `reg` with identical 44-bit epoch 65536!
        (let ((k1 (clone-effect-k! k0)))
          (check (effect-continuation-epoch k1) => 65536)
          (check (registry-live-count reg) => 2)
          ;; Abort original -> clone `k1` STILL holds epoch 65536!
          (check (abort-effect-k! k0) => #t)
          (check (registry-live-count reg) => 1)
          (check (registry-qsbr-reclaimable? reg 65536 65537 65537) => #f)
          ;; Resume clone -> pin drops immediately -> tri-domain QSBR unlocks!
          (check (resume-effect-k! k1 'done) => 'done)
          (check (registry-live-count reg) => 0)
          (check (registry-min-parked-epoch reg) => #f)
          (check (registry-qsbr-reclaimable? reg 65536 65537 65537) => #t)
          (check (fx-counter-ref rc) => 0))))

    ;; ------------------------------------------------------------------------
    ;; Case 3: Zero-TOCTOU atomic `dirty` bit & nested `'fast-abort` no time-travel
    ;; ------------------------------------------------------------------------
    (test-case "atomic invalidation rejects resume/clone & nested fast-abort avoids time-travel"
      (let ((dropped 0)
            (pk #f))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'wait (lambda (_p ek) (set! pk ek) 'parked)))
          (lambda ()
            (with-continuation-resource 'linear 'h #f
              (lambda (_) (set! dropped (fx+ dropped 1)))
              (lambda () (fx+ 10 (:- (perform! 'wait #f) :fixnum))))))
        (check (effect-continuation-dirty? pk) => #f)
        (let ((g0 (effect-continuation-gen pk)))
          (check (invalidate-effect-k! pk) => #t)
          (check (effect-continuation-dirty? pk) => #t)
          (check (not (fx= (effect-continuation-gen pk) g0)) => #t))
        ;; Atomic single-word CAS refuses both resume and clone!
        (check (resume-effect-k! pk 5) => 'invalidated)
        (check (clone-effect-k! pk) => 'invalidated)
        (check dropped => 0)
        ;; Abort succeeds on invalidated continuation and drops affine resource once!
        (check (abort-effect-k! pk) => #t)
        (check (abort-effect-k! pk) => #f)
        (check dropped => 1))

      ;; Nested `'fast-abort` inside resumed multi-shot outer `'full` continuation (`Lean Thm 8`)!
      (let ((k-outer #f)
            (log '()))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'choose (lambda (_p ek) (set! k-outer ek) 'captured)))
          (lambda ()
            (let ((inner-res
                   (with-effect-handlers
                     (make-effect-handler-table
                       (cons 'bail (make-abort-effect-handler (lambda (x) (list 'aborted x)))))
                     (lambda ()
                       (let ((branch (perform! 'choose #f)))
                         (if (eq? branch 'do-abort)
                           (perform! 'bail 'from-clone)
                           (list 'normal branch))))
                     'inner-fast-abort)))
              (set! log (cons inner-res log))
              inner-res)))
        (let* ((ks (fork-effect-k! k-outer 3))
               (r0 (resume-effect-k! (list-ref ks 0) 'do-abort))
               (r1 (resume-effect-k! (list-ref ks 1) 'ok))
               (r2 (resume-effect-k! (list-ref ks 2) 'do-abort)))
          (check r0 => '(aborted from-clone))
          (check r1 => '(normal ok))
          (check r2 => '(aborted from-clone))
          (check (length log) => 3))))

    ;; ------------------------------------------------------------------------
    ;; Case 4 (Scope A): Live `:gerbil-ascent` EDB bridge + cyclic DRed + CALM + fact-store
    ;; ------------------------------------------------------------------------
    (test-case "Scope A: cyclic DRed, adaptive batch crossover, CALM quorum & live ASCENT EDB"
      ;; 3-node self-supporting cycle `A -> B -> C -> A`: retracting seed A wipes all 3!
      (let-values (((lost live _mode)
                    (dred-compute-retraction-closure
                      '(A) '() '((A . B) (B . C) (C . A)) '(A B C))))
        (check (length lost) => 3)
        (check live => '()))
      ;; Externally supported cycle (`S -> B -> C -> A`): retracting seed A re-derives ALL (`lost = '()`)!
      (let-values (((lost live _mode)
                    (dred-compute-retraction-closure
                      '(A) '(S) '((A . B) (B . C) (C . A) (S . B)) '(A B C S))))
        (check lost => '())
        (check (length live) => 4))
      ;; Externally supported inner cycle (`A -> B <-> C`, `S -> B`): retracting A drops ONLY A!
      (let-values (((lost live _mode)
                    (dred-compute-retraction-closure
                      '(A) '(S) '((A . B) (B . C) (C . B) (S . B)) '(A B C S))))
        (check lost => '(A))
        (check (and (member 'S live) (member 'B live) (member 'C live) (not (member 'A live)) #t) => #t))
      ;; C9b adaptive crossover: 2*|A| < |E| -> 'dred; 2*|A| >= |E| -> 'batch-lfp
      (let ((big-edges '((A . B) (X1 . X2) (X2 . X3) (X3 . X4) (X4 . X5) (X5 . X6))))
        (let-values (((_l _v m-inc)
                      (dred-compute-retraction-closure
                        '(A) '(X1) big-edges '(A B X1 X2 X3 X4 X5 X6))))
          (check m-inc => 'dred))
        (let-values (((_l _v m-bat)
                      (dred-compute-retraction-closure
                        '(X1) '(A) big-edges '(A B X1 X2 X3 X4 X5 X6))))
          (check m-bat => 'batch-lfp)))
      ;; C7 CALM deduplicated quorum rejects replay `[0, 0]`!
      (check (calm-quorum-reached? '(0 0) 2) => #f)
      (check (calm-quorum-reached? '(0 0 1) 2) => #t)

      ;; Live `:gerbil-ascent` EDB projection + 4-branch surgical `p_min` invalidation!
      (let ((reg (make-parked-continuation-registry))
            (k0 #f) (k1 #f) (k2 #f) (k3 #f)
            (drop-k0 0))
        (def (park-branch! bid thunk)
          (let ((cap #f))
            (with-continuation-registry reg
              (lambda ()
                (with-continuation-epoch 10
                  (lambda ()
                    (with-effect-handlers
                      (make-effect-handler-table
                        (cons 'step (lambda (_p ek) (set! cap ek) 'parked)))
                      thunk))))
              bid)
            cap))
        ;; b0: reads Q-1 @ pos 5, holds affine resource
        (set! k0 (park-branch! 'b0
                   (lambda ()
                     (with-continuation-resource 'kv0 's0 #f
                       (lambda (_) (set! drop-k0 (fx+ drop-k0 1)))
                       (lambda ()
                         (with-demand-read-at "Q-1" 5
                           (lambda () (perform! 'step #f))))))))
        ;; b1: immune sibling reads Q-2 @ pos 3
        (set! k1 (park-branch! 'b1
                   (lambda ()
                     (with-demand-read-at "Q-2" 3
                       (lambda () (perform! 'step #f))))))
        ;; b2: reads Q-1 @ pos 2, buffered `<think>` tool floor = 4 (`sse = 0`!)
        (set! k2 (park-branch! 'b2
                   (lambda ()
                     (with-frame-watermarks 0 4
                       (lambda ()
                         (with-demand-read-at "Q-1" 2
                           (lambda () (perform! 'step #f))))))))
        ;; b3: opaque foreign effect (`opaque-top? = #t`), reads Q-2 @ pos 6
        (set! k3 (park-branch! 'b3
                   (lambda ()
                     (with-opaque-foreign-effect
                       (lambda ()
                         (with-demand-read-at "Q-2" 6
                           (lambda () (perform! 'step #f))))))))

        ;; Zero-resume live `:gerbil-ascent` semi-naive Datalog analysis!
        (let ((rep (ascent-analyze-parked-continuations
                     reg '("Q-ROOT") '("Q-1" "Q-2") '(("Q-ROOT" . "Q-1")))))
          (check (length (cont-ascent-demand-report-affected-cont-ids rep)) => 3) ;; b0, b2, b3
          (check (length (cont-ascent-demand-report-immune-cont-ids rep)) => 1)   ;; b1 only!
          (check (length (cont-ascent-demand-report-frontier-closed-ids rep)) => 3) ;; b3 opaque excluded!
          (check (length (cont-ascent-demand-report-opaque-cont-ids rep)) => 1))

        ;; Live `fact-store` retraction propagates through upstream TMS & atomically invalidates!
        (let ((fs (create-fact-store)))
          (fact-store-upsert! fs "Q-BASE" #t 100 "base")
          (fact-store-upsert! fs "Q-1" #t 100 "derived" #f #f #f #f #f #f #f '("Q-BASE"))
          (let-values (((_resp decs immune _mode)
                        (fact-store-retract-and-invalidate-continuations! fs reg "Q-BASE" #t)))
            (check (length decs) => 3)
            (check (length immune) => 1)
            (let ((find-dec (lambda (bid)
                              (let lp ((xs decs))
                                (if (eq? (invalidation-decision-branch-id (car xs)) bid)
                                  (car xs)
                                  (lp (cdr xs)))))))
              (let ((d0 (find-dec 'b0))
                    (d2 (find-dec 'b2))
                    (d3 (find-dec 'b3)))
                (check (invalidation-decision-action d0) => 'rewind-to)
                (check (invalidation-decision-p-min d0) => 5)
                (check (invalidation-decision-qsa-complete-blocks d0) => 1)
                (check (invalidation-decision-qsa-tail-tokens d0) => 1)
                (check (invalidation-decision-aborted? d0) => #t)
                (check drop-k0 => 1) ;; auto-aborted & affine dropped LIFO!
                (check (invalidation-decision-action d2) => 'escalate-unresolved)
                (check (invalidation-decision-p-min d2) => 2)
                (check (invalidation-decision-barrier-floor d2) => 4)
                (check (invalidation-decision-action d3) => 'rewind-to)
                (check (invalidation-decision-p-min d3) => 0)
                (check (invalidation-decision-opaque-top? d3) => #t)))))
        ;; Immune sibling `k1` is still 100% clean and resumable!
        (check (effect-continuation-dirty? k1) => #f)
        (check (resume-effect-k! k1 'still-good) => 'still-good)
        (check (abort-effect-k! k2) => #t)
        ;; Quint-discovered `park-kt` invariant: fresh opaque continuation parked AFTER retraction is clean!
        (let ((k-after (park-branch! 'b-after
                         (lambda () (with-opaque-foreign-effect (lambda () (perform! 'step #f)))))))
          (check (effect-continuation-dirty? k-after) => #f)
          (check (resume-effect-k! k-after 'fresh) => 'fresh))))

    ;; ------------------------------------------------------------------------
    ;; Case 5 (Scope B): `actor-executor.ss` unified 60-bit fiber & affine KV slab
    ;; ------------------------------------------------------------------------
    (test-case "Scope B: actor-executor native one-shot fiber, barrier, affine KV slab & clone"
      (let* ((sched (create-kont-actor-scheduler 'test-unified-fiber))
             (drop-log '()))
        ;; Commit barrier blocks `actor-exec-actor-yield!`
        (check
          (with-catch
            (lambda (e) (and (commit-barrier-error? e) (commit-barrier-error-reason e)))
            (lambda ()
              (actor-exec-run-actor! sched 0
                (lambda ()
                  (with-commit-barrier 'sse-flushed
                    (lambda () (actor-exec-actor-yield! sched 'layer-slice #f)))))))
          => 'sse-flushed)

        ;; Affine `with-affine-kv-slab` (clone-fn=#f) drops LIFO on abort & rejects clone!
        (with-continuation-epoch 77
          (lambda ()
            (let-values (((st fb)
                          (actor-exec-run-actor! sched 0
                            (lambda ()
                              (with-affine-kv-slab 'slab-outer 's0
                                (lambda (_) (set! drop-log (cons 'outer drop-log)))
                                (lambda ()
                                  (with-affine-kv-slab 'slab-inner 's1
                                    (lambda (_) (set! drop-log (cons 'inner drop-log)))
                                    (lambda () (actor-exec-actor-yield! sched 'layer-slice 'mid)))))))))
              (check st => 'suspended)
              (check (suspended-actor-mode fb) => 'one-shot)
              (check (suspended-actor-epoch fb) => 77)
              (check (actor-exec-actor-min-parked-epoch sched) => 77)
              (check (with-catch
                       (lambda (e) (and (continuation-clone-error? e) (continuation-clone-error-resource-id e)))
                       (lambda () (actor-exec-clone-actor! sched fb)))
                     => 'slab-inner)
              (check (suspended-actor-mode fb) => 'one-shot)
              ;; Atomic invalidate blocks resume, abort still cleans LIFO & clears GC slot!
              (check (actor-exec-invalidate-actor! fb) => #t)
              (let-values (((rst _rv) (actor-exec-resume-actor! sched fb 'x)))
                (check rst => 'invalidated))
              (check (actor-exec-abort-actor! sched fb) => #t)
              (check (suspended-actor-live-cont fb) => #f)
              (check (reverse drop-log) => '(inner outer))
              (check (actor-exec-actor-min-parked-epoch sched) => #f))))

        ;; COW cloneable fiber succeeds with exact refcount conservation!
        (let ((rc (make-fx-counter 1)))
          (let-values (((st fb0)
                        (actor-exec-run-actor! sched 1
                          (lambda ()
                            (with-affine-kv-slab 'cow-slab rc
                              (lambda (b) (fx-counter-add! b -1))
                              (lambda () (fx+ 100 (:- (actor-exec-actor-yield! sched 'fork #f) :fixnum)))
                              (lambda (b) (fx-counter-add! b 1)))))))
            (check st => 'suspended)
            (let ((fb1 (actor-exec-clone-actor! sched fb0)))
              (check (suspended-actor-mode fb0) => 'multi-shot)
              (check (suspended-actor-mode fb1) => 'multi-shot)
              (check (fx-counter-ref rc) => 2)
              (let-values (((s0 v0) (actor-exec-resume-actor! sched fb0 1))
                           ((s1 v1) (actor-exec-resume-actor! sched fb1 2)))
                (check s0 => 'done) (check v0 => 101)
                (check s1 => 'done) (check v1 => 102)
                (check (suspended-actor-live-cont fb0) => #f)
                (check (fx-counter-ref rc) => 0)))))))

    ;; ------------------------------------------------------------------------
    ;; Case 6 (Scope C): Real compile-time `with-certified-effects` & `with-certified-frame`
    ;; ------------------------------------------------------------------------
    (test-case "Scope C: compile-time 4-mode lattice, Koka tail lowering & demand auto-widening"
      (let ((m-tail  (certified-effects-manifest
                       ((add1 (x k) (k (fx+ x 1)))
                        (pick (x k) (if (fx> x 0) (k x) (k (fx- 0 x)))))))
            (m-abort (certified-effects-manifest
                       ((add1 (x k) (k (fx+ x 1)))
                        (fail (e _k) (list 'err e))
                        (shad (x k) (let ((k (lambda (z) z))) (k x))))))
            (m-full  (certified-effects-manifest
                       ((once-nt (x k) (fx+ 1 (:- (resume-effect-k! k x) :fixnum)))
                        (once-if (x k) (if (fx> x 0) (k x) 'abort-arm))
                        (loop-k  (x k) (let lp ((i 0)) (if (fx< i 2) (begin (k x) (lp (fx+ i 1))) 0)))
                        (esc-k   (x k) (lambda () (resume-effect-k! k x)))))))
        (check (cdr (assq 'dispatch-kind m-tail)) => 'tail)
        (check (cdr (assq 'modes m-tail)) => '((add1 . tail-resumptive) (pick . tail-resumptive)))
        (check (cdr (assq 'dispatch-kind m-abort)) => 'fast-abort)
        (check (cdr (assq 'modes m-abort)) => '((add1 . tail-resumptive) (fail . abort-only) (shad . abort-only)))
        (check (cdr (assq 'dispatch-kind m-full)) => 'full)
        (check (cdr (assq 'modes m-full)) => '((once-nt . one-shot) (once-if . one-shot)
                                               (loop-k . multi-shot) (esc-k . multi-shot))))

      ;; Execute compile-time lowered tail + abort + full prompts!
      (let ((r-tail (with-certified-effects
                      ((dbl (x k) (k (fx* x 2))))
                      (fx+ (:- (perform! 'dbl 20) :fixnum) 2)))
            (r-abrt (with-certified-effects
                      ((dbl  (x k) (k (fx* x 2)))
                       (stop (v _k) (list 'stopped v)))
                      (let ((y (perform! 'dbl 7)))
                        (perform! 'stop y)
                        'unreachable)))
            (r-full (with-certified-effects
                      ((wrap (x k) (fx+ 100 (:- (resume-effect-k! k (fx+ x 1)) :fixnum))))
                      (fx* 2 (:- (perform! 'wrap 4) :fixnum)))))
        (check r-tail => 42)
        (check r-abrt => '(stopped 14))
        (check r-full => 110))

      ;; Compile-time `with-certified-frame`: pure -> concrete, indirect/unknown -> auto `opaque-top?`!
      (let ((k-pure #f) (k-ind #f) (k-unk #f))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'p (lambda (tag ek)
                       (cond ((eq? tag 'pure) (set! k-pure ek))
                             ((eq? tag 'ind)  (set! k-ind ek))
                             (else            (set! k-unk ek)))
                       'ok)))
          (lambda ()
            (with-certified-frame (3 (%helper-pure-add) ("EXTRA-F"))
              (with-demand-read-at "FACT-A" 9
                (lambda ()
                  (%helper-pure-add 1 2)
                  (perform! 'p 'pure))))))
        (with-effect-handlers
          (make-effect-handler-table (cons 'p (lambda (_ ek) (set! k-ind ek) 'ok)))
          (lambda ()
            (with-certified-frame (3 () ())
              (let ((f (lambda (z) z)))
                ((values f) 1) ;; indirect non-symbol call head -> auto `opaque-top? = #t`!
                (perform! 'p 'ind)))))
        (with-effect-handlers
          (make-effect-handler-table (cons 'p (lambda (_ ek) (set! k-unk ek) 'ok)))
          (lambda ()
            (with-certified-frame (3 () ())
              (%helper-unknown-effect 1) ;; unwhitelisted callee -> auto `opaque-top? = #t`!
              (perform! 'p 'unk))))
        (let ((dp (effect-continuation-demand k-pure))
              (di (effect-continuation-demand k-ind))
              (du (effect-continuation-demand k-unk)))
          (check (frame-demand-descriptor-opaque-top? dp) => #f)
          (check (and (member "FACT-A" (frame-demand-descriptor-read-set dp))
                      (member "EXTRA-F" (frame-demand-descriptor-read-set dp)) #t) => #t)
          (check (frame-demand-pmin dp '("FACT-A")) => 9)
          (check (frame-demand-descriptor-schema-epoch dp) => 3)
          (check (fx> (string-length (frame-demand-descriptor-code-digest dp)) 6) => #t)
          (check (frame-migration-admitted? dp (frame-demand-descriptor-code-digest dp) 3) => #t)
          (check (frame-migration-admitted? dp (frame-demand-descriptor-code-digest dp) 4) => #f)
          (check (frame-demand-descriptor-opaque-top? di) => #t)
          (check (frame-demand-descriptor-opaque-top? du) => #t)
          (check (not (string=? (frame-demand-descriptor-code-digest dp)
                                (frame-demand-descriptor-code-digest di))) => #t))
        (abort-effect-k! k-pure)
        (abort-effect-k! k-ind)
        (abort-effect-k! k-unk)))

    ;; ------------------------------------------------------------------------
    ;; Case 7 (Scope D): Buffered `<think>` tool floor, QSA 4-token demotion & multi-branch VM
    ;; ------------------------------------------------------------------------
    (test-case "Scope D: buffered <think> tool-commit-floor & QSA 4-token block demotion"
      (def (mk-br idx pos rewinds)
        (make-vm-branch idx 1 #f #f #f #f 'active 'length pos 1 -1 0 0 -1 '() '() "" 0
                        rewinds 1 0 0 0 (make-atomic-fxbox 0) #f 0.0 "" #f 0.0 0
                        (vector '#s32() 0 0) 0 (qsa-rewind-complete-blocks pos)
                        (qsa-rewind-tail-tokens pos) #f))
      (let ((b0 (mk-br 0 10 0))   ;; rewind to p_min=5 -> qsa (1, 1)
            (b1 (mk-br 1 10 0))   ;; immune sibling
            (b2 (mk-br 2 10 0))   ;; buffered <think> tool at pos 4 (`sse = 0`!), p_min=2 -> escalate!
            (b3 (mk-br 3 10 3)))  ;; max-rewinds=3 exhausted
        (check (vm-commit-buffered-tool-effect! b2 void 4) => 4)
        (check (vm-branch-committed-out-pos b2) => 0) ;; SSE still un-flushed inside `<think>`!
        (check (vm-branch-tool-commit-floor b2) => 4)
        (check (vm-branch-unified-barrier-floor b2) => 4)
        ;; QSA C9b dense-bypass check (`2048 + 256 = 2304`):
        (check (cdr (assq 'use_sparse (vm-plan-qsa-rewind 2048 2048 256))) => #f)
        (check (cdr (assq 'use_sparse (vm-plan-qsa-rewind 2305 2048 256))) => #t)
        (check (cdr (assq 'complete_blocks (vm-plan-qsa-rewind 5))) => 1)
        (check (cdr (assq 'tail_tokens (vm-plan-qsa-rewind 5))) => 1)
        (let-values (((decs immune)
                      (vm-invalidate-branches-by-facts!
                        (list
                          (cons b0 (make-frame-demand-descriptor '("F1") #f 0 0 0 "" 0 '() '(("F1" . 5))))
                          (cons b1 (make-frame-demand-descriptor '("F2") #f 0 0 0 "" 0 '() '(("F2" . 3))))
                          (cons b2 (make-frame-demand-descriptor '("F1") #f 0 0 0 "" 0 '() '(("F1" . 2))))
                          (cons b3 (make-frame-demand-descriptor '("F1") #f 0 0 0 "" 0 '() '(("F1" . 6)))))
                        '("F1")
                        3)))
          (check immune => '(1))
          (check (vm-branch-status b1) => 'active)
          (check (map invalidation-decision-action decs)
                 => '(rewind-to escalate-unresolved rewind-budget-exhausted))
          (check (vm-branch-qsa-complete-blocks b0) => 1)
          (check (vm-branch-qsa-tail-tokens b0) => 1)
          (check (vm-branch-status b2) => 'unresolved)
          (check (vm-branch-status b3) => 'exhausted))))

    ;; ------------------------------------------------------------------------
    ;; Case 8: Actor-Fanout 8-thread x 30-round clone/resume/invalidate/abort + QSBR race
    ;; ------------------------------------------------------------------------
    (test-case "Actor-Fanout 8-thread x 30-round clone/resume/invalidate/abort + tri-domain QSBR"
      (let ((reg (make-parked-continuation-registry))
            (total-rc-leaks 0)
            (total-qsbr-leaks 0)
            (total-resumed 0)
            (total-stale-rej 0))
        (let round-lp ((r 1 :- :fixnum))
          (when (fx<= r 30)
            (let* ((rc  (make-fx-counter 1))
                   (cap-box (make-atomic-box #f))
                   ;; Capture on a clean Gambit worker thread (no outer `:std/test` unwind-protect).
                   (cap-th
                    (thread-start!
                      (make-thread
                        (lambda ()
                          (with-continuation-registry reg
                            (lambda ()
                              (with-continuation-epoch r
                                (lambda ()
                                  (with-effect-handlers
                                    (make-effect-handler-table
                                      (cons 'go (lambda (_p ek) (atomic-box-set! cap-box ek) 'parked)))
                                    (lambda ()
                                      (with-continuation-resource 'fanout-slab rc
                                        (lambda (b) (fx-counter-add! b 1))
                                        (lambda (b) (fx-counter-add! b -1))
                                        (lambda () (fx+ 1 (:- (perform! 'go #f) :fixnum)))))))))
                            r))))))
              (thread-join! cap-th)
              (let* ((ek (:- (atomic-box-ref cap-box) effect-continuation))
                     (res-cnt (make-fx-counter 0))
                     (stale-cnt (make-fx-counter 0))
                     (start-flag (make-fx-counter 0))
                     (mk-worker
                      (lambda (role)
                        (thread-start!
                          (make-thread
                            (lambda ()
                              (let spin ()
                                (when (fx= (fx-counter-ref start-flag) 0)
                                  (thread-yield!) (spin)))
                              (case role
                                ((clone)
                                 (let ((d (try-clone-effect-k! ek)))
                                   (when (effect-continuation? d)
                                     (let ((rv (resume-effect-k! d 41)))
                                       (cond
                                        ((eq? rv 42) (fx-counter-add! res-cnt 1))
                                        ((eq? rv 'invalidated)
                                         (fx-counter-add! stale-cnt 1)
                                         (abort-effect-k! d)))))))
                                ((resume)
                                 (let ((rv (resume-effect-k! ek 41)))
                                   (cond
                                    ((eq? rv 42) (fx-counter-add! res-cnt 1))
                                    ((eq? rv 'invalidated)
                                     (fx-counter-add! stale-cnt 1)
                                     (abort-effect-k! ek)))))
                                ((inv)
                                 (invalidate-effect-k! ek)
                                 (abort-effect-k! ek))
                                ((abort)
                                 (abort-effect-k! ek))))))))
                     (ths (list (mk-worker 'clone) (mk-worker 'clone)
                                (mk-worker 'resume) (mk-worker 'resume)
                                (mk-worker 'inv) (mk-worker 'inv)
                                (mk-worker 'abort) (mk-worker 'abort))))
                ;; Before workers start, CPU+GPU at r+1 CANNOT reclaim epoch r!
                (when (registry-qsbr-reclaimable? reg r (fx+ r 1) (fx+ r 1))
                  (set! total-qsbr-leaks (fx+ total-qsbr-leaks 1)))
                (fx-counter-set! start-flag 1)
                (for-each thread-join! ths)
                (abort-effect-k! ek)
                (unless (fx= (fx-counter-ref rc) 0)
                  (set! total-rc-leaks (fx+ total-rc-leaks 1)))
                (unless (registry-qsbr-reclaimable? reg r (fx+ r 1) (fx+ r 1))
                  (set! total-qsbr-leaks (fx+ total-qsbr-leaks 1)))
                (set! total-resumed (fx+ total-resumed (fx-counter-ref res-cnt)))
                (set! total-stale-rej (fx+ total-stale-rej (fx-counter-ref stale-cnt)))))
            (round-lp (fx+ r 1))))
        (check total-rc-leaks => 0)
        (check total-qsbr-leaks => 0)
        (check (registry-live-count reg) => 0)))

    ;; ------------------------------------------------------------------------
    ;; Case 9: Live moe-strata-cache Tri-Domain QSBR & portable checkpoint migration
    ;; ------------------------------------------------------------------------
    (test-case "Live moe-strata-cache tri-domain QSBR & portable checkpoint migration stamps"
      ;; Predicate checks (`C5 x C6` strict `>` on CPU, GPU, and parked continuation)
      (check (moe-strata-tri-domain-reclaim-ok? 2 2 1 #f) => #t)
      (check (moe-strata-tri-domain-reclaim-ok? 1 2 1 #f) => #f)
      (check (moe-strata-tri-domain-reclaim-ok? 2 2 1 1)  => #f)
      (check (moe-strata-tri-domain-reclaim-ok? 2 2 1 2)  => #t)

      ;; End-to-end `moe-strata-table` eviction blocked while continuation pins epoch 1!
      (let ((reg (make-parked-continuation-registry))
            (tbl (create-moe-strata-table 1 4 1024 1024 0)) ;; hot-cap = 1 slot, warm-cap = 0
            (pk  #f))
        (moe-strata-pin-lookahead! tbl 0 '#(0))   ;; pins expert 0 at epoch 1
        (moe-strata-unpin-lookahead! tbl 0 '#(0)) ;; now unpinned (pins=0), still HOT at epoch 1!
        (unwind-protect
          (begin
            (moe-strata-attach-continuation-registry! reg)
            (with-continuation-registry reg
              (lambda ()
                (with-continuation-epoch 1
                  (lambda ()
                    (with-effect-handlers
                      (make-effect-handler-table
                        (cons 'hold (lambda (_ ek) (set! pk ek) 'held)))
                      (lambda () (perform! 'hold #f))))))
              'moe-reader)
            ;; Even with CPU=2, GPU=2, parked continuation at epoch 1 blocks background reclaim!
            (check (moe-strata-reclaim-unpinned! tbl reg 2 2) => 0)
            (check (moe-strata-reclaim-idle! tbl #f reg) => 0)
            ;; Hot-path pressure eviction MUST also skip epoch-1 expert while `pk` stays parked!
            (check (moe-strata-pin-lookahead! tbl 0 '#(1)) => 0)
            (let ((st (moe-strata-stats tbl)))
              (check (hash-ref st "hot_count") => 1)
              (check (fx> (hash-ref st "reclaim_skipped_parked_pin") 0) => #t)
              (check (hash-ref st "min_parked_continuation_epoch") => 1))
            ;; Settle parked continuation -> tri-domain QSBR immediately admits reclaim!
            (check (abort-effect-k! pk) => #t)
            (check (moe-strata-reclaim-unpinned! tbl reg 2 2) => 1)
            (check (hash-ref (moe-strata-stats tbl) "hot_count") => 0))
          (moe-strata-attach-continuation-registry! #f)))

      ;; Portable checkpoint migration: `frame-code-digest`, `frame-schema-epoch`, `<think>` `tool-commit-floor`
      (let* ((dig (compute-frame-ast-digest '(portable-unified-checkpoint-v1 paged-kv ".*" strict)))
             (desc (make-portable-checkpoint-descriptor
                     branch-id: "mig-1" generation: 1 origin-backend: "metal"
                     state-kind: 'paged-kv materialized-kv-pos: 4 pending-input-tok: 7
                     all-materialized-tokens: '(1 2 3 4) prompt-len: 4 prefix-gen-count: 0
                     prefix-text: "" dfa-regex: ".*" dfa-state: 0
                     sampler-seed: 0 sampler-step: 0 sampling-mode: 'greedy
                     custody-mode: 'audit-0ulp linear-mode: "strict"
                     producer-digest: "qwen4" kv-scope-key: "1:0:1:16"
                     committed-output-pos: 0 tool-commit-floor: 0
                     frame-code-digest: dig frame-schema-epoch: 2)))
        (let-values (((ok r) (portable-checkpoint-validate desc
                               current-producer-digest: "qwen4"
                               expected-frame-code-digest: dig
                               target-min-schema-epoch: 2)))
          (check ok => #t) (check r => 'ok))
        (let-values (((ok r) (portable-checkpoint-validate desc
                               current-producer-digest: "qwen4"
                               expected-frame-code-digest: "fnv64:0000000000000000"
                               target-min-schema-epoch: 2)))
          (check ok => #f) (check r => 'frame-migration-stamp-rejected))
        (let-values (((ok r) (portable-checkpoint-validate desc
                               current-producer-digest: "qwen4"
                               expected-frame-code-digest: dig
                               target-min-schema-epoch: 3)))
          (check ok => #f) (check r => 'frame-migration-stamp-rejected))
        (let-values (((ok r) (portable-checkpoint-validate desc
                               current-producer-digest: "qwen4"
                               target-min-schema-epoch: 3)))
          (check ok => #f) (check r => 'frame-schema-epoch-stale))
        ;; Buffered `<think>` tool floor = 6 > mat-pos = 4 blocks even when SSE committed-pos = 0!
        (let-values (((ok r) (portable-checkpoint-validate desc
                               current-producer-digest: "qwen4"
                               current-committed-pos: 0
                               current-tool-commit-floor: 6)))
          (check ok => #f) (check r => 'would-retract-committed-output)))

      ;; Confirm `rollback-engine.ss` handler AST shape lowers statically to `'tail-resumptive`!
      (let ((m (certified-effects-manifest
                 ((serve-rollback (ckpt k)
                    (if ckpt
                      (let ((rv ckpt))
                        (if (not rv) (k #f) (let ((s rv)) (if s (k s) (k #f)))))
                      (k #f)))))))
        (check (cdr (assq 'dispatch-kind m)) => 'tail)
        (check (cdr (assq 'modes m)) => '((serve-rollback . tail-resumptive)))))

    ;; ------------------------------------------------------------------------
    ;; Case 10: Dual-source Effect + Lane-C Fiber min-parked-epoch, epoch sync,
    ;;          and static prompt dispatch across specialized hot-path handlers
    ;; ------------------------------------------------------------------------
    (test-case "Dual-source Effect + Fiber min-parked-epoch & static prompt specialization"
      (let* ((eb    (* 16 1024 1024))
             (tbl   (create-moe-strata-table 1 8 eb (* 4 eb) (* 4 eb)))
             (reg   (make-parked-continuation-registry))
             (sched (create-kont-actor-scheduler 'kont-test-dual-pin))
             (saved-reg (moe-strata-attached-continuation-registry))
             (ep0   (moe-strata-current-epoch tbl)))
        (check (live-slice-actor-min-parked-epoch) => #f)
        ;; Pin expert 0 at ep=1, unpin; pin expert 1 at ep=2, unpin.
        (check (moe-strata-pin-lookahead! tbl 0 '#(0)) => 1)
        (moe-strata-unpin-lookahead! tbl 0 '#(0))
        (let ((ep1 (moe-strata-current-epoch tbl)))
          (check (fx> ep1 ep0) => #t)
          (check (moe-strata-pin-lookahead! tbl 0 '#(1)) => 1)
          (moe-strata-unpin-lookahead! tbl 0 '#(1))
          (check (fx> (moe-strata-current-epoch tbl) ep1) => #t)
          (dynamic-wind
            (lambda ()
              (moe-strata-attach-continuation-registry! reg)
              (moe-strata-attach-actor-min-epoch-probe!
                (lambda () (actor-exec-actor-min-parked-epoch sched))))
            (lambda ()
              ;; Park a Lane-C fiber at `ep1` (=2) and an effect continuation at `ep1+1` (=3).
              (let-values (((fst fb)
                            (with-continuation-epoch ep1
                              (lambda ()
                                (actor-exec-run-actor! sched 0
                                  (lambda ()
                                    (actor-exec-actor-yield! sched 'mem-pressure 2)))))))
                (check fst => 'suspended)
                (let ((parked-ek #f))
                  (with-continuation-registry reg
                    (lambda ()
                      (with-continuation-epoch (fx+ ep1 1)
                        (lambda ()
                          (with-effect-handlers
                            (make-effect-handler-table
                              (cons 'park-me (lambda (_p k) (set! parked-ek k) 'parked)))
                            (lambda () (perform! 'park-me #t))
                            'kont-test-dual-reg)))))
                  ;; Exact min across fiber(2) and effect(3) is 2!
                  (check (hash-ref (moe-strata-stats tbl) "min_parked_continuation_epoch") => ep1)
                  ;; Reclaims ONLY expert 0 (ep=1 < 2), sparing expert 1 (ep=2 == 2)!
                  (check (moe-strata-reclaim-unpinned! tbl) => 1)
                  (check (fx>= (hash-ref (moe-strata-stats tbl) "reclaim_skipped_parked_pin") 1) => #t)
                  ;; Abort fiber -> min rises to effect(3) -> expert 1 (ep=2 < 3) now reclaims!
                  (actor-exec-abort-actor! sched fb)
                  (check (hash-ref (moe-strata-stats tbl) "min_parked_continuation_epoch") => (fx+ ep1 1))
                  (check (moe-strata-reclaim-unpinned! tbl) => 1)
                  (abort-effect-k! parked-ek))))
            (lambda ()
              (moe-strata-attach-actor-min-epoch-probe! #f)
              (moe-strata-attach-continuation-registry! saved-reg)))))
      ;; Confirm `actor-exec-with-tail-effect-handlers` & static `with-certified-effects` count `static_prompts`.
      (let* ((before (hash-ref (effect-handler-metrics) "static_prompts"))
             (ht (make-effect-handler-table
                   (cons 'ping (actor-exec-tail-handler (lambda (x) (fx+ (:- x :fixnum) 1))))))
             (v1 (actor-exec-with-tail-effect-handlers ht (lambda () (perform! 'ping 41)) 'kont-test-tail))
             (v2 (with-certified-effects
                   ((bail (x _k) (fx* (:- x :fixnum) 2)))
                   (perform! 'bail 21)))
             (after (hash-ref (effect-handler-metrics) "static_prompts")))
        (check v1 => 42)
        (check v2 => 42)
        (check (fx>= (fx- after before) 2) => #t)))

    ;; ------------------------------------------------------------------------
    ;; Case 11: Live HTTP fact_updates -> `invalidate-continuations-from-fact-response!`
    ;; ------------------------------------------------------------------------
    (test-case "Live fact_updates retraction & supersedes DRed JSON bridge"
      (let* ((fs  (create-fact-store))
             (reg (make-parked-continuation-registry))
             (k-dep #f) (k-imm #f) (k-sup #f)
             (park! (lambda (bid fk pos)
                      (let ((got #f))
                        (with-continuation-registry reg
                          (lambda ()
                            (with-effect-handlers
                              (make-effect-handler-table
                                (cons 'wait (lambda (_p k) (set! got k) 'parked)))
                              (lambda () (with-demand-read-at fk pos (lambda () (perform! 'wait #t))))
                              'kont-test-fact-bridge))
                          bid)
                        got))))
        (let ((r-add (fact-store-upsert! fs "LIVE-A" #t 10 "a")))
          (check (invalidate-continuations-from-fact-response! reg "LIVE-A" r-add #t #f #f) => #f))
        (fact-store-upsert! fs "LIVE-B" #t 10 "b" #f #f #f #f #f #f #f '("LIVE-A"))
        (fact-store-upsert! fs "LIVE-OLD" #t 5 "old")
        (set! k-dep (park! 'br-dep "LIVE-B" 6))
        (set! k-imm (park! 'br-imm "LIVE-SAFE" 2))
        (set! k-sup (park! 'br-sup "LIVE-OLD" 4))
        (let* ((r-ret (fact-store-upsert! fs "LIVE-A" #f #f #f))
               (ci    (invalidate-continuations-from-fact-response! reg "LIVE-A" r-ret #f #f #f)))
          (check (hash-table? ci) => #t)
          (check (hash-ref ci "affected_count") => 1)
          (check (hash-ref ci "immune_count") => 2)
          (let ((d0 (car (hash-ref ci "decisions"))))
            (check (hash-ref d0 "branch_id") => "br-dep")
            (check (hash-ref d0 "action") => "rewind-to")
            (check (hash-ref d0 "p_min") => 6)
            (check (hash-ref d0 "qsa_complete_blocks") => 1)
            (check (hash-ref d0 "qsa_tail_tokens") => 2)
            (check (hash-ref d0 "marked_dirty") => #t)
            (check (hash-ref d0 "aborted") => #f))
          (check (effect-continuation-dirty? k-dep) => #t)
          (check (effect-continuation-dirty? k-imm) => #f))
        ;; Superseding `"LIVE-OLD"` with `valid? = #t` and `auto-abort? = #t` invalidates & aborts `k-sup`.
        (let* ((r-sup (fact-store-upsert! fs "LIVE-NEW" #t 9 "new" #f #f #f #f #f "LIVE-OLD"))
               (ci2   (invalidate-continuations-from-fact-response! reg "LIVE-NEW" r-sup #t "LIVE-OLD" #t)))
          (check (hash-table? ci2) => #t)
          (check (hash-ref ci2 "affected_count") => 1)
          (check (hash-ref (car (hash-ref ci2 "decisions")) "aborted") => #t)
          (check (effect-continuation-state k-sup) => +EFFECT-K-ABORTED+))
        (check (abort-effect-k! k-dep) => #t)
        (check (resume-effect-k! k-imm 'ok) => 'ok)))))
