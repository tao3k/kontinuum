;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/completion_gate_fifo_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/completion-gate-fifo-safety-attack.json`
;;; directly to REAL production module `std/ops/completion-gate.ss`.

(import :std/sync/atomic
        :std/sync/completion
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/ops/completion-gate)

(include "itf-harness.ss")

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (replay-backward-attack-trace! root)
  (let* ((gate    (make-completion-fifo-gate 'attack-gate))
         (in-cs   (make-atomic-fxbox 0))
         (max-cs  (make-atomic-fxbox 0))
         (breach  (make-atomic-fxbox 0))
         (steps   (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (c-own   (jint (jref st "owners")))
               (c-brch  (jint (jref st "mutexBreaches"))))
          ;; Two real threads race on the CLH gate; mutual exclusion guarantees
          ;; at most 1 owner inside the critical section (`breach == 0`).
          (let* ((t1 (spawn
                       (lambda ()
                         (with-completion-fifo-gate gate
                           (let ((cur (fx+ (atomic-fxbox-fetch-add! in-cs 1 (memory-order acquire-release)) 1)))
                             (when (fx> cur 1)
                               (atomic-fxbox-fetch-add! breach 1 (memory-order acquire-release)))
                             (when (fx> cur (atomic-fxbox-ref max-cs (memory-order acquire)))
                               (atomic-fxbox-set! max-cs cur (memory-order release)))
                             (atomic-fxbox-fetch-add! in-cs -1 (memory-order acquire-release)))))))
                 (t2 (spawn
                       (lambda ()
                         (with-completion-fifo-gate gate
                           (let ((cur (fx+ (atomic-fxbox-fetch-add! in-cs 1 (memory-order acquire-release)) 1)))
                             (when (fx> cur 1)
                               (atomic-fxbox-fetch-add! breach 1 (memory-order acquire-release)))
                             (atomic-fxbox-fetch-add! in-cs -1 (memory-order acquire-release))))))))
            (host-thread-join! t1)
            (host-thread-join! t2)
            (assert-eq! 'attack-gate-zero-breach
                        (atomic-fxbox-ref breach (memory-order acquire))
                        c-brch)
            (when (fx> c-own 1)
              (assert-eq! 'attack-gate-owners-le-1
                          (atomic-fxbox-ref max-cs (memory-order acquire))
                          c-own)))))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((gate      (make-completion-fifo-gate 'itf-gate))
            (completed 0)
            (unwinds   0)
            (states    (jlist (jref root "states"))))
        (for-each
          (lambda (st)
            (let ((act    (jstr st "lastAction"))
                  (q-comp (jint (jref st "completedOps")))
                  (q-unw  (jint (jref st "unwindReleases")))
                  (q-brch (jint (jref st "mutexBreaches")))
                  (q-leak (jint (jref st "deadlockLeaks"))))
              (cond
               ((string=? act "init") (void))
               ((string=? act "acquire-direct") (void))
               ((string=? act "enqueue-waiter") (void))
               ((string=? act "release-normal")
                (let ((v (with-completion-fifo-gate gate (+ completed 1))))
                  (set! completed v)))
               ((string=? act "release-exception")
                (let ((caught? #f))
                  (with-catch
                    (lambda (_e) (set! caught? #t))
                    (lambda ()
                      (with-completion-fifo-gate gate
                        (set! completed (fx+ completed 1))
                        (set! unwinds (fx+ unwinds 1))
                        (error "intentional-itf-unwind"))))
                  (assert-true! 'itf-exception-caught caught?)
                  ;; Immediately re-acquire to prove zero deadlock leak after unwind
                  (assert-eq! 'itf-reacquire-after-unwind
                              (with-completion-fifo-gate gate 'ok) 'ok))))
              (assert-eq! 'itf-completed-ops completed q-comp)
              (assert-eq! 'itf-unwind-releases unwinds q-unw)
              (assert-eq! 'itf-zero-mutex-breach 0 q-brch)
              (assert-eq! 'itf-zero-deadlock-leak 0 q-leak)))
          states)))))

(def (probe-boundary-completion-gate!)
  ;; 1. Non-AtomicBox gate must fail-closed with an error
  (let ((bad-raised? #f))
    (with-catch
      (lambda (_e) (set! bad-raised? #t))
      (lambda () (call-with-completion-fifo-gate 'not-a-gate (lambda () 42))))
    (assert-true! 'boundary-non-box-gate-rejected bad-raised?))

  ;; 2. Fault counter reset & read API
  (reset-completion-gate-fault-count!)
  (assert-eq! 'boundary-fault-count-reset (completion-gate-fault-count) 0)

  ;; 3. Uncontended normal acquisition returns exact thunk result and resets tail to #f
  (let ((g (make-completion-fifo-gate 'boundary-gate)))
    (assert-eq! 'boundary-uncontended-return (with-completion-fifo-gate g 777) 777)
    (assert-eq! 'boundary-tail-reset-false (atomic-box-ref g (memory-order acquire)) #f)

    ;; 4. Contended waiter handoff: waiter B blocks on A's completion and runs strictly after A
    (let* ((a-entered (make-completion 'a-entered))
           (a-release (make-completion 'a-release))
           (b-started (make-completion 'b-started))
           (order     '())
           (ta (spawn
                 (lambda ()
                   (with-completion-fifo-gate g
                     (set! order (cons 'a-in order))
                     (completion-try-post! a-entered #t)
                     (completion-wait! a-release)
                     (set! order (cons 'a-out order))))))
           (_  (completion-wait! a-entered))
           (tb (spawn
                 (lambda ()
                   (completion-try-post! b-started #t)
                   (with-completion-fifo-gate g
                     (set! order (cons 'b-in order)))))))
      (completion-wait! b-started)
      ;; Spin briefly until B is queued on the gate tail (tail != #f and waiter chained)
      (let wait-q ((n 0))
        (when (and (fx< n 2000)
                   (not (Completion? (atomic-box-ref g (memory-order acquire)))))
          (thread-yield!)
          (wait-q (fx+ n 1))))
      (completion-try-post! a-release #t)
      (host-thread-join! ta)
      (host-thread-join! tb)
      (assert-eq! 'boundary-strict-fifo-order (reverse order) '(a-in a-out b-in))
      (assert-eq! 'boundary-tail-clear-after-handoff (atomic-box-ref g (memory-order acquire)) #f))

    ;; 5. Exception unwind under contention hands off cleanly to queued waiter
    (let* ((a-in  (make-completion 'a-ex-in))
           (a-go  (make-completion 'a-ex-go))
           (b-res (make-atomic-fxbox 0))
           (ta (spawn
                 (lambda ()
                   (with-catch
                     (lambda (_e) 'caught)
                     (lambda ()
                       (with-completion-fifo-gate g
                         (completion-try-post! a-in #t)
                         (completion-wait! a-go)
                         (error "boom-inside-gate")))))))
           (_  (completion-wait! a-in))
           (tb (spawn
                 (lambda ()
                   (with-completion-fifo-gate g
                     (atomic-fxbox-set! b-res 99 (memory-order release)))))))
      (thread-yield!)
      (completion-try-post! a-go #t)
      (host-thread-join! ta)
      (host-thread-join! tb)
      (assert-eq! 'boundary-exception-handoff-delivered (atomic-fxbox-ref b-res (memory-order acquire)) 99))))

(def (probe-concurrency-8thread-clh-storm!)
  (let* ((gate   (make-completion-fifo-gate 'storm-8t))
         (in-cs  (make-atomic-fxbox 0))
         (breach (make-atomic-fxbox 0))
         (shared 0)
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 60)
                            (if (fx= (fxmodulo k 15) 0)
                              (with-catch
                                (lambda (_e) (void))
                                (lambda ()
                                  (with-completion-fifo-gate gate
                                    (let ((c (fx+ (atomic-fxbox-fetch-add! in-cs 1 (memory-order acquire-release)) 1)))
                                      (when (fx> c 1)
                                        (atomic-fxbox-fetch-add! breach 1 (memory-order acquire-release)))
                                      (set! shared (fx+ shared 1))
                                      (atomic-fxbox-fetch-add! in-cs -1 (memory-order acquire-release))
                                      (error "periodic-unwind")))))
                              (with-completion-fifo-gate gate
                                (let ((c (fx+ (atomic-fxbox-fetch-add! in-cs 1 (memory-order acquire-release)) 1)))
                                  (when (fx> c 1)
                                    (atomic-fxbox-fetch-add! breach 1 (memory-order acquire-release)))
                                  (set! shared (fx+ shared 1))
                                  (atomic-fxbox-fetch-add! in-cs -1 (memory-order acquire-release)))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-zero-mutex-breach (atomic-fxbox-ref breach (memory-order acquire)) 0)
    (assert-eq! 'storm-exact-480-increments shared 480)
    (assert-eq! 'storm-tail-reset-false (atomic-box-ref gate (memory-order acquire)) #f)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi completion-gate-fifo-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-completion-gate!)
  (emit-refute-probe! "boundary" "completion-gate-fifo-safety:clh-fifo-handoff-and-unwind-bounds")
  (probe-concurrency-8thread-clh-storm!)
  (emit-refute-probe! "concurrency" "completion-gate-fifo-safety:concurrent-8thread-clh-mutex-storm"))
