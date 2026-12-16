;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Host Test-Harness Shell for `std/testing/conformance-funflow.ss`.
;;; Included by `t/conformance/*-itf-conformance.ss` scripts to bind host
;;; file I/O, stdout probe markers, multi-thread execution, and exit codes
;;; strictly outside pure production planes.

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

(def (%cf-run-parallel! n-thr n-it step!)
  (let ((threads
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
    (for-each thread-join! threads)))

(def (conformance-funflow-main! spec args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (run-conformance-attack-funflow-plan!
       spec (%cf-read-json-file (cadr args))
       emit-probe!: %cf-emit-probe!
       on-attack-rejected!: %cf-on-attack-rejected!))
    ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
     (run-conformance-funflow-plan!
       spec (cdr args)
       read-doc!: %cf-read-json-file
       emit-probe!: %cf-emit-probe!
       emit-ok!: %cf-emit-ok!
       run-parallel!: %cf-run-parallel!
       on-attack-rejected!: %cf-on-attack-rejected!))
    ((pair? args)
     (run-conformance-funflow-plan!
       spec (list (car args))
       read-doc!: %cf-read-json-file
       emit-probe!: %cf-emit-probe!
       emit-ok!: %cf-emit-ok!
       run-parallel!: %cf-run-parallel!
       on-attack-rejected!: %cf-on-attack-rejected!))
    (else
     (run-conformance-funflow-plan!
       spec '()
       read-doc!: %cf-read-json-file
       emit-probe!: %cf-emit-probe!
       emit-ok!: %cf-emit-ok!
       run-parallel!: %cf-run-parallel!
       on-attack-rejected!: %cf-on-attack-rejected!))))
