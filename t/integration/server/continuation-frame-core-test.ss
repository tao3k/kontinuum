;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Certified Delimited Continuation Frame Core Verification Suite
;;; (`t/integration/server/continuation-frame-core-test.ss`).
;;;
;;; Exercises every theorem mechanized in `ContinuationFrameSafety.lean` (C5)
;;; and `EscapeVelocityComposition.lean` (C5 x C8 Thm 4, C7 x C5 Thm 5):
;;;   1. Native `:std/control` atomic one-shot capture + 0-clone move + GC box drop.
;;;   2. 4-mode specialization (`tail`, `abort`, `one-shot`, `multi-shot` COW) equiv.
;;;   3. Exact affine/COW resource refcount conservation (`forall h, refcnt == liveOwners`)
;;;      across normal exit, exception exit, abort-effect exit, one-shot resume,
;;;      parked abort, 3-way `fork-effect-k!`, nested 2-step re-suspension, outer
;;;      resource isolation, and mid-clone exception rollback.
;;;   4. Uncloneable linear resource (`clone-fn = #f`) rejected fail-closed (C5 Thm 2).
;;;   5. Unbypassable `with-commit-barrier` blocks BOTH `shift` AND exception-based
;;;      `abort-effect-handler` across the barrier while allowing inner prompts,
;;;      cross-barrier `tail-effect-handler`, and resuming inside an outer barrier.
;;;   6. `frame-demand-descriptor`: deduplicated `read-set`, `opaque-top?` widening,
;;;      `frame-demand-frontier-closed?`, `frame-demand-in-cone?`, zero-resume ASCENT
;;;      EDB projection, `unified-barrier-floor = max(sse, tool)`, migration check.
;;;   7. Actor-Fanout 8-thread concurrent race across `resume-effect-k!`, `abort-effect-k!`,
;;;      and `try-clone-effect-k!` preserving exact `refcnt == 0` with zero double-drop.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers)

(export continuation-frame-core-test)

(def (%make-tracked-slab (init : :fixnum := 1))
  (vector (make-atomic-fxbox init)   ;; 0: live refcnt
          (make-atomic-fxbox 0)      ;; 1: total clones
          (make-atomic-fxbox 0)))    ;; 2: total drops

(def (%slab-refcnt s) (atomic-fxbox-ref (vector-ref s 0) (memory-order acquire)))
(def (%slab-clones s) (atomic-fxbox-ref (vector-ref s 1) (memory-order acquire)))
(def (%slab-drops  s) (atomic-fxbox-ref (vector-ref s 2) (memory-order acquire)))

(def (%slab-clone! s)
  (atomic-fxbox-fetch-add! (vector-ref s 0) 1 (memory-order acquire-release))
  (atomic-fxbox-fetch-add! (vector-ref s 1) 1 (memory-order relaxed)))

(def (%slab-drop! s)
  (atomic-fxbox-fetch-add! (vector-ref s 0) -1 (memory-order acquire-release))
  (atomic-fxbox-fetch-add! (vector-ref s 2) 1 (memory-order relaxed)))

(def continuation-frame-core-test
  (test-suite "Delimited Continuation Frame Core (C5 + C5xC8 + C7xC5)"

    (test-case "1. Native control runtime, 4-mode specialization & zero-clone one-shot move"
      (reset-effect-handler-metrics!)
      (check (control-runtime-kind) => 'native-control)
      (let* ((slab (%make-tracked-slab 1))
             (parked #f)
             (ht-tail (make-effect-handler-table
                        (cons 'add (make-tail-effect-handler (lambda (x) (fx+ x 10))))))
             (ht-full (make-effect-handler-table
                        (cons 'add (lambda (x ek)
                                     (check (effect-continuation-mode ek) => 'one-shot)
                                     (set! parked ek)
                                     (resume-effect-k! ek (fx+ x 10))))))
             (ht-abort (make-effect-handler-table
                         (cons 'bail (make-abort-effect-handler (lambda (x) (list 'bailed x)))))))
        ;; C5 Thm 1: tail specialization matches full one-shot observationally:
        (let ((r-tail (with-effect-handlers ht-tail (lambda () (fx* 2 (perform! 'add 5)))))
              (r-full (with-effect-handlers ht-full
                        (lambda ()
                          (with-continuation-resource 'slab-a slab %slab-clone! %slab-drop!
                            (lambda () (fx* 2 (perform! 'add 5))))))))
          (check r-tail => 30)
          (check r-full => 30)
          ;; One-shot move: ZERO clones, EXACTLY 1 drop on normal completion!
          (check (%slab-clones slab) => 0)
          (check (%slab-drops  slab) => 1)
          (check (%slab-refcnt slab) => 0)
          ;; Inline GC root slots cleared on settlement (zero extra box allocs):
          (check (effect-continuation-live-cont parked) => #f)
          (check (effect-continuation-live-promote parked) => #f)
          (check (resume-effect-k! parked 1) => 'already-settled)
          (check (try-clone-effect-k! parked) => 'already-settled))
        ;; Abort specialization drops affine resource exactly once during unwind:
        (let ((slab2 (%make-tracked-slab 1)))
          (check (with-effect-handlers ht-abort
                   (lambda ()
                     (with-continuation-resource 'slab-b slab2 %slab-clone! %slab-drop!
                       (lambda () (perform! 'bail 77) 'unreachable))))
                 => '(bailed 77))
          (check (%slab-clones slab2) => 0)
          (check (%slab-drops  slab2) => 1)
          (check (%slab-refcnt slab2) => 0))))

    (test-case "2. Parked one-shot abort drops inner resources ONCE and isolates outer frame"
      (reset-effect-handler-metrics!)
      (let ((outer-slab (%make-tracked-slab 1))
            (inner-slab (%make-tracked-slab 1))
            (drop-order '())
            (parked #f))
        (with-continuation-resource 'outer outer-slab %slab-clone! %slab-drop!
          (lambda ()
            (with-effect-handlers
              (make-effect-handler-table
                (cons 'yield (lambda (_p ek) (set! parked ek) 'parked)))
              (lambda ()
                (with-continuation-resource
                  'inner-1 inner-slab %slab-clone!
                  (lambda (h) (set! drop-order (cons 'inner-1 drop-order)) (%slab-drop! h))
                  (lambda ()
                    (with-continuation-resource
                      'inner-2 'tag %slab-clone!
                      (lambda (_h) (set! drop-order (cons 'inner-2 drop-order)))
                      (lambda () (perform! 'yield 'pause)))))))
            ;; Suspended: neither outer nor inner dropped yet!
            (check (%slab-refcnt outer-slab) => 1)
            (check (%slab-refcnt inner-slab) => 1)
            ;; Abort parked continuation -> drops inner-2 then inner-1 (LIFO), NEVER outer!
            (check (abort-effect-k! parked) => #t)
            (check (abort-effect-k! parked) => #f) ;; idempotent, zero double-drop!
            (check (reverse drop-order) => '(inner-2 inner-1))
            (check (%slab-refcnt inner-slab) => 0)
            (check (%slab-drops  inner-slab) => 1)
            (check (%slab-refcnt outer-slab) => 1)))
        ;; Outer released only when outer bracket exits:
        (check (%slab-refcnt outer-slab) => 0)
        (check (%slab-drops  outer-slab) => 1)))

    (test-case "3. Multi-shot COW fork-effect-k! & nested 2-step re-suspension refcount conservation"
      (reset-effect-handler-metrics!)
      (let ((slab (%make-tracked-slab 1))
            (root-k #f)
            (step2-k #f))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'choose (lambda (which ek)
                            (if (eq? which 'first) (set! root-k ek) (set! step2-k ek))
                            'suspended)))
          (lambda ()
            (with-continuation-resource 'kv-slab slab %slab-clone! %slab-drop!
              (lambda ()
                (let* ((a (perform! 'choose 'first))
                       (b (if (fx= a 10) (perform! 'choose 'second) 1)))
                  (fx+ a b))))))
        (check (%slab-refcnt slab) => 1)
        ;; Fork into 3 independent COW continuations: refcnt MUST equal 3!
        (let* ((ks (fork-effect-k! root-k 3))
               (k0 (list-ref ks 0))
               (k1 (list-ref ks 1))
               (k2 (list-ref ks 2)))
          (check (effect-continuation-mode k0) => 'multi-shot)
          (check (effect-continuation-mode k1) => 'multi-shot)
          (check (%slab-refcnt slab) => 3)
          (check (%slab-clones slab) => 2)
          ;; Branch 0 finishes directly -> refcnt 3 -> 2:
          (check (resume-effect-k! k0 5) => 6)
          (check (%slab-refcnt slab) => 2)
          ;; Branch 1 aborts without running -> refcnt 2 -> 1:
          (check (abort-effect-k! k1) => #t)
          (check (%slab-refcnt slab) => 1)
          ;; Branch 2 re-suspends at second 'choose -> ownership moves to step2-k (still 1!):
          (check (resume-effect-k! k2 10) => 'suspended)
          (check (%slab-refcnt slab) => 1)
          ;; Clone step2-k into 2 more branches -> refcnt 1 -> 2, finish one, abort one -> 0!
          (let ((k2b (clone-effect-k! step2-k)))
            (check (%slab-refcnt slab) => 2)
            (check (resume-effect-k! step2-k 7) => 17)
            (check (%slab-refcnt slab) => 1)
            (check (abort-effect-k! k2b) => #t)
            (check (%slab-refcnt slab) => 0)
            (check (fx- (fx+ 1 (%slab-clones slab)) (%slab-drops slab)) => 0)))))

    (test-case "4. Uncloneable linear resource & mid-clone failure roll back fail-closed (C5 Thm 2)"
      (reset-effect-handler-metrics!)
      (let ((linear (%make-tracked-slab 1))
            (cloneable (%make-tracked-slab 1))
            (k-lin #f)
            (k-boom #f))
        (with-effect-handlers
          (make-effect-handler-table (cons 'park (lambda (_ ek) (set! k-lin ek) 'p)))
          (lambda ()
            (with-continuation-resource 'cloneable cloneable %slab-clone! %slab-drop!
              (lambda ()
                (with-continuation-resource 'linear-fd linear #f %slab-drop!
                  (lambda () (perform! 'park #t)))))))
        ;; Must fail closed BEFORE cloning `cloneable`!
        (check (try-clone-effect-k! k-lin) => 'uncloneable-resource)
        (check (%slab-clones cloneable) => 0)
        (check (%slab-refcnt cloneable) => 1)
        (check (%slab-refcnt linear) => 1)
        (check (hash-get (effect-handler-metrics) "uncloneable_rejections") => 1)
        (check (abort-effect-k! k-lin) => #t)
        (check (%slab-refcnt cloneable) => 0)
        (check (%slab-refcnt linear) => 0)
        ;; Mid-clone exception rollback preserves refcount exactness:
        (let ((s1 (%make-tracked-slab 1)))
          (with-effect-handlers
            (make-effect-handler-table (cons 'park (lambda (_ ek) (set! k-boom ek) 'p)))
            (lambda ()
              (with-continuation-resource 's-bad 'x (lambda (_) (error "boom")) void
                (lambda ()
                  (with-continuation-resource 's1 s1 %slab-clone! %slab-drop!
                    (lambda () (perform! 'park #t)))))))
          (check (with-catch (lambda (_) 'caught) (lambda () (clone-effect-k! k-boom))) => 'caught)
          ;; s1 clone was rolled back immediately; k-boom stays PENDING and cleanly abortable:
          (check (%slab-refcnt s1) => 1)
          (check (effect-continuation-state k-boom) => +EFFECT-K-PENDING+)
          (check (abort-effect-k! k-boom) => #t)
          (check (%slab-refcnt s1) => 0))))

    (test-case "5. Unbypassable commit-barrier blocks shift & abort, allows inner prompts & tail (C5 Thm 4)"
      (reset-effect-handler-metrics!)
      (let* ((outer-ht (make-effect-handler-table
                         (cons 'outer-abort (make-abort-effect-handler (lambda (x) x)))
                         (cons 'outer-shift (lambda (x ek) (resume-effect-k! ek x)))
                         (cons 'outer-tail  (make-tail-effect-handler (lambda (x) (fx+ x 1))))))
             (inner-ht (make-effect-handler-table
                         (cons 'inner-abort (make-abort-effect-handler (lambda (x) (list 'inner x)))))))
        (with-effect-handlers outer-ht
          (lambda ()
            (with-commit-barrier 'sse-flush
              (lambda ()
                ;; Cross-barrier tail-resumptive is ALLOWED (zero unwind/replay):
                (check (perform! 'outer-tail 41) => 42)
                ;; Inner abort inside the same barrier is ALLOWED:
                (check (with-effect-handlers inner-ht
                         (lambda () (perform! 'inner-abort 9)))
                       => '(inner 9))
                ;; Cross-barrier abort-effect-handler MUST fail closed (no exception bypass!):
                (check (with-catch
                         (lambda (e) (and (commit-barrier-error? e)
                                          (list (commit-barrier-error-reason e)
                                                (commit-barrier-error-operation e))))
                         (lambda () (perform! 'outer-abort 99)))
                       => '(sse-flush abort))
                ;; Cross-barrier shift MUST fail closed:
                (check (with-catch
                         (lambda (e) (and (commit-barrier-error? e)
                                          (list (commit-barrier-error-reason e)
                                                (commit-barrier-error-operation e))))
                         (lambda () (perform! 'outer-shift 99)))
                       => '(sse-flush shift))))))
        ;; Resuming a previously captured continuation INSIDE an outer barrier still allows
        ;; its own inner abort targeting its own reinstalled prompt (no false positive,
        ;; and NO stale `with-catch` time-travel back to the original capture site!).
        ;; Also verify multi-shot COW clone abort releases affine resource cleanly.
        (let ((pk #f)
              (ab-slab (%make-tracked-slab 1)))
          (with-effect-handlers
            (make-effect-handler-table
              (cons 'p (lambda (_ ek) (set! pk ek) 'parked))
              (cons 'a (make-abort-effect-handler (lambda (v) (list 'ok-abort v)))))
            (lambda ()
              (with-continuation-resource 'ab-slab ab-slab %slab-clone! %slab-drop!
                (lambda ()
                  (let ((v (perform! 'p #t)))
                    (if (fx> v 0) (perform! 'a v) (fx* v -2)))))))
          (let ((pk2 (clone-effect-k! pk)))
            (check (%slab-refcnt ab-slab) => 2)
            (check (with-commit-barrier 'outer-unrelated
                     (lambda () (resume-effect-k! pk 55)))
                   => '(ok-abort 55))
            (check (%slab-refcnt ab-slab) => 1)
            (check (resume-effect-k! pk2 -7) => 14)
            (check (%slab-refcnt ab-slab) => 0)))
        (check (hash-get (effect-handler-metrics) "barrier_rejections") => 2)))

    (test-case "6. Frame Demand Descriptor, opaque isTop, ASCENT EDB, barrierFloor & migration (C5/C7/C8)"
      (reset-effect-handler-metrics!)
      (let ((k-conc #f)
            (k-top  #f))
        (with-effect-handlers
          (make-effect-handler-table (cons 'wait (lambda (_ ek) (set! k-conc ek) 'w)))
          (lambda ()
            (with-frame-code-stamp "sha256:abc123" 7
              (lambda ()
                (with-frame-watermarks 0 4 ;; buffered <think> tool commit at pos 3 (sse=0!)
                  (lambda ()
                    (with-demand-reads '(fact-1 fact-2)
                      (lambda ()
                        (with-demand-reads '(fact-2 fact-3)
                          (lambda () (perform! 'wait 'tool)))))))))))
        (let ((d (effect-continuation-demand k-conc)))
          (check (frame-demand-descriptor-opaque-top? d) => #f)
          (check (length (frame-demand-descriptor-read-set d)) => 3)
          ;; Unified barrier floor catches buffered tool write despite sse=0:
          (check (frame-demand-descriptor-barrier-floor d) => 4)
          (check (rewind-cut-admitted? 1 0 4) => #f)
          (check (rewind-cut-admitted? 4 0 4) => #t)
          ;; CALM frontier & cone checks on concrete descriptor:
          (check (frame-demand-frontier-closed? d '(fact-1 fact-2)) => #f)
          (check (frame-demand-frontier-closed? d '(fact-1 fact-2 fact-3)) => #t)
          (check (frame-demand-in-cone? d 'fact-2) => #t)
          (check (frame-demand-in-cone? d 'fact-9) => #f)
          ;; Migration digest + monotonic epoch check (C5 Thm 6):
          (check (frame-migration-admitted? d "sha256:abc123" 5) => #t)
          (check (frame-migration-admitted? d "sha256:wrong"  5) => #f)
          (check (frame-migration-admitted? d "sha256:abc123" 9) => #f)
          ;; Zero-resume ASCENT EDB row projection:
          (let ((rows (frame-demand->ascent-rows 'k-conc d)))
            (check (length (cdr (assq 'cont_read rows))) => 3)
            (check (cdr (assq 'cont_opaque rows)) => '())
            (check (cdr (assq 'cont_barrier rows)) => '((k-conc 4 0 4)))))
        (abort-effect-k! k-conc)
        ;; Opaque foreign effect widens descriptor to `opaque-top? = #t` (C7 x C5 Thm 5):
        (with-effect-handlers
          (make-effect-handler-table (cons 'wait (lambda (_ ek) (set! k-top ek) 'w)))
          (lambda ()
            (with-demand-reads '(fact-1)
              (lambda ()
                (with-opaque-foreign-effect
                  (lambda () (perform! 'wait 'opaque)))))))
        (let ((dt (effect-continuation-demand k-top)))
          (check (frame-demand-descriptor-opaque-top? dt) => #t)
          (check (frame-demand-frontier-closed? dt '(fact-1 fact-2 fact-3)) => #f)
          (check (frame-demand-in-cone? dt 'untracked-fact-7) => #t)
          (check (cdr (assq 'cont_opaque (frame-demand->ascent-rows 'k-top dt))) => '((k-top))))
        (abort-effect-k! k-top)
        (check (hash-get (effect-handler-metrics) "opaque_captures") => 1)))

    (test-case "7. Actor-Fanout 8-thread cross-thread clone/resume/abort race preserves refcnt == 0"
      (let loop ((round 0))
        (when (fx< round 25)
          (let* ((slab (%make-tracked-slab 1))
                 (pk #f)
                 (resumes-won (make-atomic-fxbox 0))
                 (aborts-won  (make-atomic-fxbox 0))
                 (clones-won  (make-atomic-fxbox 0))
                 (bad-results (make-atomic-fxbox 0)))
            ;; Capture on a clean carrier thread (outside `:std/test` `unwind-protect`)
            ;; so continuations genuinely migrate & execute across 8 OS/fan-out threads!
            (thread-join!
              (thread-start!
                (make-thread
                  (lambda ()
                    (with-effect-handlers
                      (make-effect-handler-table (cons 'go (lambda (_ ek) (set! pk ek) 'parked)))
                      (lambda ()
                        (with-continuation-resource 'race-slab slab %slab-clone! %slab-drop!
                          (lambda () (fx+ 100 (perform! 'go #t))))))))))
            (let ((threads
                   (map (lambda (tid)
                          (thread-start!
                            (make-thread
                              (lambda ()
                                (cond
                                 ((fx< tid 3)
                                  (let ((c (try-clone-effect-k! pk)))
                                    (when (effect-continuation? c)
                                      (atomic-fxbox-fetch-add! clones-won 1 (memory-order relaxed))
                                      (if (fx= (fxand tid 1) 0)
                                        (unless (equal? (resume-effect-k! c tid) (fx+ 100 tid))
                                          (atomic-fxbox-fetch-add! bad-results 1 (memory-order relaxed)))
                                        (unless (abort-effect-k! c)
                                          (atomic-fxbox-fetch-add! bad-results 1 (memory-order relaxed)))))))
                                 ((fx< tid 6)
                                  (let ((r (resume-effect-k! pk tid)))
                                    (unless (eq? r 'already-settled)
                                      (unless (equal? r (fx+ 100 tid))
                                        (atomic-fxbox-fetch-add! bad-results 1 (memory-order relaxed)))
                                      (atomic-fxbox-fetch-add! resumes-won 1 (memory-order relaxed)))))
                                 (else
                                  (when (abort-effect-k! pk)
                                    (atomic-fxbox-fetch-add! aborts-won 1 (memory-order relaxed)))))))))
                        '(0 1 2 3 4 5 6 7))))
              (for-each thread-join! threads))
            (check (atomic-fxbox-ref bad-results (memory-order acquire)) => 0)
            ;; Exactly ONE winner settled root `pk` (either 1 resume OR 1 abort):
            (check (fx+ (atomic-fxbox-ref resumes-won (memory-order acquire))
                        (atomic-fxbox-ref aborts-won (memory-order acquire)))
                   => 1)
            ;; Exact affine conservation: 0 leaked, 0 double-dropped!
            (check (%slab-refcnt slab) => 0)
            (check (fx= (%slab-drops slab)
                        (fx+ 1 (atomic-fxbox-ref clones-won (memory-order acquire))))
                   => #t))
          (loop (fx+ round 1)))))))
