;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Host Test-Harness Shell for `std/testing/conformance-funflow.ss`.
;;; Included by `t/conformance/*-itf-conformance.ss` scripts to bind host
;;; file I/O, stdout probe markers, multi-thread execution, hard stage/plan
;;; timeouts, and exit codes strictly outside pure production planes.

(def (%cf-read-json-file path)
  (call-with-input-string (read-file-string path) read-json))

(def (%cf-emit-probe! kind id)
  (display "[REFUTE-PROBE] kind=")
  (display kind)
  (display " id=")
  (display id)
  (newline))

(def (%cf-emit-ok! target)
  (displayln "CONFORMANCE-OK " target))

(def (%cf-on-attack-rejected! target)
  (displayln "[ATTACK-REJECTED] " target)
  (exit 1))

(def (%cf-env-timeout-sec env-name fallback-sec)
  (let* ((raw (getenv env-name #f))
         (num (and (string? raw) (string->number raw))))
    (if (and (exact-integer? num) (> num 0))
      num
      (if (and (exact-integer? fallback-sec) (> fallback-sec 0))
        fallback-sec
        30))))

(def (%cf-run-with-timeout! stage-id stage-sec thunk)
  (let* ((eff-sec (%cf-env-timeout-sec "KONTINUUM_CONFORMANCE_STAGE_TIMEOUT_SEC" stage-sec))
         (done?   (box #f))
         (wd      (spawn
                    (lambda ()
                      (thread-sleep! eff-sec)
                      (unless (unbox done?)
                        (display "[CONFORMANCE-TIMEOUT] stage=")
                        (display stage-id)
                        (display " timeout_sec=")
                        (displayln eff-sec)
                        (force-output)
                        (exit 124))))))
    (try
      (thunk)
      (finally
        (set-box! done? #t)
        (with-catch (lambda (_) (void)) (lambda () (thread-terminate! wd)))))))

(def (%cf-make-parallel-runner stage-sec)
  (lambda (n-thr n-it step!)
    (let* ((eff-sec  (%cf-env-timeout-sec "KONTINUUM_CONFORMANCE_STAGE_TIMEOUT_SEC" stage-sec))
           (deadline (+ (time->seconds (current-time)) eff-sec))
           (threads
             (let lp ((tid 0) (acc '()))
               (if (fx>= tid n-thr)
                 (reverse acc)
                 (let ((t (spawn
                            (lambda ()
                              (let iter ((k 0))
                                (when (fx< k n-it)
                                  (step! tid k)
                                  (iter (fx+ k 1))))))))
                   (lp (fx+ tid 1) (cons t acc)))))))
      (for-each
        (lambda (t)
          (let* ((rem (max 0.05 (- deadline (time->seconds (current-time)))))
                 (res (thread-join! t rem 'cf-worker-timeout)))
            (when (eq? res 'cf-worker-timeout)
              (for-each (lambda (wt) (with-catch (lambda (_) (void)) (lambda () (thread-terminate! wt))))
                        threads)
              (display "[CONFORMANCE-TIMEOUT] stage=worker-concurrency timeout_sec=")
              (displayln eff-sec)
              (force-output)
              (exit 124))))
        threads))))

(def (%cf-with-plan-watchdog! target plan-sec thunk)
  (let* ((eff-sec (%cf-env-timeout-sec "KONTINUUM_CONFORMANCE_PLAN_TIMEOUT_SEC" plan-sec))
         (done?   (box #f))
         (wd      (spawn
                    (lambda ()
                      (thread-sleep! eff-sec)
                      (unless (unbox done?)
                        (display "[CONFORMANCE-TIMEOUT] plan=")
                        (display target)
                        (display " timeout_sec=")
                        (displayln eff-sec)
                        (force-output)
                        (exit 124))))))
    (try
      (thunk)
      (finally
        (set-box! done? #t)
        (with-catch (lambda (_) (void)) (lambda () (thread-terminate! wd)))))))

(def (conformance-funflow-main! spec args)
  (let-values (((target stage-sec plan-sec) (conformance-funflow-spec-timeouts spec)))
    (let ((run-par! (%cf-make-parallel-runner stage-sec)))
      (%cf-with-plan-watchdog!
        target plan-sec
        (lambda ()
          (cond
            ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
             (run-conformance-attack-funflow-plan!
               spec (%cf-read-json-file (cadr args))
               emit-probe!: %cf-emit-probe!
               on-attack-rejected!: %cf-on-attack-rejected!
               run-with-timeout!: %cf-run-with-timeout!))
            ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
             (run-conformance-funflow-plan!
               spec (cdr args)
               read-doc!: %cf-read-json-file
               emit-probe!: %cf-emit-probe!
               emit-ok!: %cf-emit-ok!
               run-parallel!: run-par!
               on-attack-rejected!: %cf-on-attack-rejected!
               run-with-timeout!: %cf-run-with-timeout!))
            ((pair? args)
             (run-conformance-funflow-plan!
               spec (list (car args))
               read-doc!: %cf-read-json-file
               emit-probe!: %cf-emit-probe!
               emit-ok!: %cf-emit-ok!
               run-parallel!: run-par!
               on-attack-rejected!: %cf-on-attack-rejected!
               run-with-timeout!: %cf-run-with-timeout!))
            (else
             (run-conformance-funflow-plan!
               spec '()
               read-doc!: %cf-read-json-file
               emit-probe!: %cf-emit-probe!
               emit-ok!: %cf-emit-ok!
               run-parallel!: run-par!
               on-attack-rejected!: %cf-on-attack-rejected!
               run-with-timeout!: %cf-run-with-timeout!))))))))
