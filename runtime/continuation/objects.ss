;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; First-class delimited continuations (thread-local reset/shift) and
;;; algebraic inference effects for Kontinuum.

(export reset reset-thunk
        shift shift-proc
        (struct-out decode-effect)
        (struct-out fork-effect)
        (struct-out suspend-effect)
        (struct-out backtrack-effect)
        emit-token!
        fork-branches!
        suspend-for-tool!
        backtrack!
        run-effect-loop)

;;; SMP-safe thread-local meta-continuation (Filinski shift/reset).
(def current-meta-k
  (make-parameter (lambda (v) (error "shift called outside reset" v))))

(def (reset-thunk thunk)
  (let (saved-meta (current-meta-k))
    (call/cc
      (lambda (exit-k)
        (current-meta-k
          (lambda (v)
            (current-meta-k saved-meta)
            (exit-k v)))
        (let (result (thunk))
          ((current-meta-k) result))))))

(def (shift-proc receiver)
  (call/cc
    (lambda (k)
      (let ((captured-k
             (lambda (v)
               (reset-thunk (lambda () (k v))))))
        ((current-meta-k) (receiver captured-k))))))

(defrules reset ()
  ((_ body ...)
   (reset-thunk (lambda () body ...))))

(defrules shift ()
  ((_ k body ...)
   (shift-proc (lambda (k) body ...))))

;;; Inference algebraic effects captured by delimited continuations.
(defstruct decode-effect (candidates k) transparent: #t)
(defstruct fork-effect (branches k) transparent: #t)
(defstruct suspend-effect (tool-name payload eta-ms k) transparent: #t)
(defstruct backtrack-effect (reason) transparent: #t)

(def (emit-token! candidates)
  (shift k (make-decode-effect candidates k)))

(def (fork-branches! branches)
  (shift k (make-fork-effect branches k)))

(def (suspend-for-tool! tool-name payload eta-ms)
  (shift k (make-suspend-effect tool-name payload eta-ms k)))

(def (backtrack! reason)
  (shift _k (make-backtrack-effect reason)))

;;; Drive a delimited computation through an effect handler procedure.
;;; Handler receives (effect state) and returns the handled result.
(def (run-effect-loop thunk handler)
  (let (step (reset (thunk)))
    (handler step)))
