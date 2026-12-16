;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/control_ops_prompt_and_barrier_safety_spec.qnt` to
;;; REAL `std/ops/control-ops.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/std/ops/control-ops)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (throws? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((bd (itf-int (jref st "barrierDepth")))
                   (cr (itf-int (jref st "cleanupRuns")))
                   (ce (itf-int (jref st "cleanupExpected")))
                   (unsafe? (eq? (jref st "unsafeEscape") #t)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-cleanup-exact cr ce)
              (assert-true! 'itf-bd-nonneg (fx>= bd 0))
              ;; Exercise nested commit barrier depth matching Quint state
              (let nest ((k bd))
                (if (fx<= k 0)
                  (assert-eq! 'itf-live-depth (current-commit-barrier-depth) bd)
                  (with-commit-barrier 'sse-wire-flush
                    (lambda () (nest (fx- k 1))))))
              (assert-eq! 'itf-depth-restored (current-commit-barrier-depth) 0)))
          states)))))

(def (run-boundary-probes!)
  (assert-eq! 'runtime-kind (control-runtime-kind) 'native-control)
  (assert-eq! 'depth-init (current-commit-barrier-depth) 0)

  ;; 1. Exact prompt/abort/shift/one-shot-shift + promote-to-multi-shot
  (let ((tok (make-prompt-token 'p-main)))
    (assert-eq! 'prompt-normal (call-with-control-prompt tok (lambda () 42) (lambda (x) x)) 42)
    (assert-eq! 'prompt-abort
                (call-with-control-prompt tok
                  (lambda () (abort-to-control-prompt tok 'aborted) 'never)
                  (lambda (v) (list 'handled v)))
                '(handled aborted))
    (assert-eq! 'prompt-shift
                (call-with-control-prompt tok
                  (lambda () (fx+ 10 (shift-to-control-prompt tok (lambda (k) (fx+ (k 5) (k 7))))))
                  (lambda (v) v))
                32)
    (assert-eq! 'prompt-one-shot-promote
                (call-with-control-prompt tok
                  (lambda ()
                    (fx* 2 (shift-one-shot-to-control-prompt tok
                             (lambda (k promote!)
                               (promote!)
                               (fx+ (k 3) (k 4))))))
                  (lambda (v) v))
                14))

  ;; 2. Continuation marks & non-tail mark frame & sentinel slicing
  (let ((sent (list 'mark-sentinel)))
    (with-control-mark-frame 'k-test 'outer
      (lambda ()
        (with-control-mark-frame 'k-test sent
          (lambda ()
            (with-control-mark-frame 'k-test 'm1
              (lambda ()
                (with-control-mark-frame 'k-test 'm2
                  (lambda ()
                    (assert-eq! 'marks-until (current-control-marks-until 'k-test sent) '(m2 m1))
                    (assert-eq! 'marks-all-len (length (current-control-marks 'k-test)) 4))))))))))

  ;; 3. Cleanup bracketing (normal + exception unwind) & with-cleanup-fast exact-once
  (let ((c1 0) (c2 0) (c3 0))
    (assert-eq! 'cleanup-norm (with-cleanup (lambda () (set! c1 (fx+ c1 1))) (lambda () 77)) 77)
    (assert-eq! 'cleanup-norm-cnt c1 1)
    (assert-true! 'cleanup-exn
                  (throws? (lambda () (with-cleanup (lambda () (set! c2 (fx+ c2 1)))
                                                    (lambda () (error "boom"))))))
    (assert-eq! 'cleanup-exn-cnt c2 1)
    (assert-eq! 'cleanup-fast-norm (with-cleanup-fast (set! c3 (fx+ c3 1)) 88) 88)
    (assert-eq! 'cleanup-fast-cnt c3 1)
    (assert-true! 'cleanup-fast-exn
                  (throws? (lambda () (with-cleanup-fast (set! c3 (fx+ c3 1)) (error "boom2")))))
    (assert-eq! 'cleanup-fast-exn-cnt c3 2))

  ;; 4. Hardened: direct shift & one-shot-shift across with-commit-barrier MUST raise commit-barrier-error,
  ;;    while inner prompt inside an outer commit-barrier SUCCEEDS!
  (let ((outer-tok (make-prompt-token 'outer-p))
        (inner-tok (make-prompt-token 'inner-p)))
    (call-with-control-prompt outer-tok
      (lambda ()
        (with-commit-barrier 'sse-wire-flush
          (lambda ()
            (assert-eq! 'depth-1 (current-commit-barrier-depth) 1)
            (assert-eq! 'crossed-outer (find-crossed-commit-barrier outer-tok) 'sse-wire-flush)
            ;; Direct shift across barrier -> typed commit-barrier-error!
            (let ((err1 (with-catch (lambda (e) e)
                          (lambda () (shift-to-control-prompt outer-tok (lambda (k) (k 1)))))))
              (assert-true! 'shift-cb-err (commit-barrier-error? err1))
              (assert-eq! 'shift-cb-reason (commit-barrier-error-reason err1) 'sse-wire-flush)
              (assert-eq! 'shift-cb-op (commit-barrier-error-operation err1) 'shift))
            ;; Direct one-shot shift across barrier -> typed commit-barrier-error!
            (let ((err2 (with-catch (lambda (e) e)
                          (lambda () (shift-one-shot-to-control-prompt outer-tok (lambda (k _p) (k 1)))))))
              (assert-true! 'oneshot-cb-err (commit-barrier-error? err2))
              (assert-eq! 'oneshot-cb-reason (commit-barrier-error-reason err2) 'sse-wire-flush))
            ;; Inner prompt inside outer barrier IS admitted!
            (assert-eq! 'inner-prompt-ok
                        (call-with-control-prompt inner-tok
                          (lambda ()
                            (assert-eq! 'inner-not-crossed (find-crossed-commit-barrier inner-tok) #f)
                            (fx+ 1 (shift-to-control-prompt inner-tok (lambda (k) (k 9)))))
                          (lambda (v) v))
                        10))))
      (lambda (v) v))
    (assert-eq! 'depth-after-barrier (current-commit-barrier-depth) 0))

  ;; 5. Hardened: malformed prompt token fails closed on all 4 prompt ops
  (assert-true! 'bad-tok-call (throws? (lambda () (call-with-control-prompt '(bad . 1) (lambda () 1) (lambda (x) x)))))
  (assert-true! 'bad-tok-abort (throws? (lambda () (abort-to-control-prompt 'not-a-token 1))))
  (assert-true! 'bad-tok-shift (throws? (lambda () (shift-to-control-prompt '(bad . 1) (lambda (k) (k 1))))))
  (assert-true! 'bad-tok-1shot (throws? (lambda () (shift-one-shot-to-control-prompt '(bad . 1) (lambda (k _p) (k 1))))))
  ;; Custom barrier reason + control barrier
  (assert-eq! 'custom-barrier
              (with-commit-barrier 'custom-reason (lambda () (current-commit-barrier-depth)))
              1)
  (assert-eq! 'ctrl-barrier (call-with-control-barrier (lambda () 55)) 55)
  (emit-refute-probe! "boundary" "control-ops-prompt-and-barrier-safety:prompt-token-barrier-and-cleanup-bounds"))

(def (run-concurrency-probes!)
  (let ((threads
         (let lp ((i 0) (acc '()))
           (if (fx>= i 8)
             acc
             (lp (fx+ i 1)
                 (cons
                   (spawn
                     (lambda ()
                       (let jlp ((j 0))
                         (when (fx< j 30)
                           (let ((tok (make-prompt-token 't-p)))
                             (assert-eq! 'conc-shift
                                         (call-with-control-prompt tok
                                           (lambda () (fx+ 5 (shift-to-control-prompt tok (lambda (k) (k j)))))
                                           (lambda (v) v))
                                         (fx+ 5 j))
                             (let ((blocked?
                                    (call-with-control-prompt tok
                                      (lambda ()
                                        (with-commit-barrier 'vm-linear-effect
                                          (lambda ()
                                            (with-catch
                                              (lambda (e) (and (commit-barrier-error? e)
                                                               (eq? (commit-barrier-error-reason e) 'vm-linear-effect)))
                                              (lambda () (shift-to-control-prompt tok (lambda (k) (k 0))) #f)))))
                                      (lambda (v) v))))
                               (assert-eq! 'conc-barrier-blocked blocked? #t)))
                           (jlp (fx+ j 1))))))
                   acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "control-ops-prompt-and-barrier-safety:concurrent-8thread-prompt-and-barrier-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (cr (itf-int (jref st "cleanupRuns")))
               (ce (itf-int (jref st "cleanupExpected")))
               (unsafe? (eq? (jref st "unsafeEscape") #t)))
          (when (or unsafe? (not (fx= cr ce)))
            (let* ((tok (make-prompt-token 'atk-p))
                   (err1 (call-with-control-prompt tok
                           (lambda ()
                             (with-commit-barrier 'sse-wire-flush
                               (lambda ()
                                 (with-catch (lambda (e) e)
                                   (lambda () (shift-to-control-prompt tok (lambda (k) (k 1))))))))
                           (lambda (v) v)))
                   (bad-tok? (throws? (lambda () (call-with-control-prompt '(bogus . 0) (lambda () 1) (lambda (v) v))))))
              (when (and (commit-barrier-error? err1)
                         (eq? (commit-barrier-error-reason err1) 'sse-wire-flush)
                         bad-tok?)
                (emit-refute-probe! "backward-refute" "control-ops-prompt-and-barrier-safety:attack:cross-barrier-shift-escape-or-double-cleanup")
                (displayln "CONFORMANCE-ATTACK-REJECTED cr=" cr " ce=" ce)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi control-ops-prompt-and-barrier-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
