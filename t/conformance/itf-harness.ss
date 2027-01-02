;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared minimal ITF JSON & assertion helper for `t/conformance/*-itf-conformance.ss`.
;;; Included directly by conformance oracle scripts to eliminate boilerplate duplication.

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jlist v)
  (cond
   ((vector? v) (vector->list v))
   ((list? v) v)
   (else '())))

(def (jmap-pairs v)
  (let ((raw (jref v "#map")))
    (map (lambda (pair)
           (let ((p (jlist pair)))
             (cons (car p) (cadr p))))
         (jlist raw))))

(def (jmap-int-ref v key default)
  (let lp ((xs (jmap-pairs v)))
    (cond
     ((null? xs) default)
     ((= (jint (caar xs)) key) (cdar xs))
     (else (lp (cdr xs))))))

(def (jset-ints v)
  (map jint (jlist (jref v "#set"))))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (assert-true! label cond-val)
  (unless cond-val
    (fail! label 'actual cond-val 'expected #t)))

(def (emit-refute-probe! kind id)
  (display "[REFUTE-PROBE] kind=")
  (display kind)
  (display " id=")
  (display id)
  (newline))

(def (read-itf-states path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (jlist (jref doc "states"))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    states))

(def (run-itf-batch! args replay-fn! probes-fn!)
  (when (null? args)
    (fail! "usage: <oracle>.ss <trace.itf.json> [...]"))
  (for-each replay-fn! args)
  (probes-fn!)
  (display "CONFORMANCE-OK\n"))
