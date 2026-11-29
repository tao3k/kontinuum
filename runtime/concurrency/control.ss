;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Delimited control prompts, composable continuations, continuation marks,
;;; and continuation barriers backed directly by Gerbil `:std/control`.

(export control-runtime-kind
        with-cleanup
        make-prompt-token
        call-with-control-prompt
        abort-to-control-prompt
        shift-to-control-prompt
        call-with-control-barrier
        with-control-mark
        current-control-marks)

(def (with-cleanup (cleanup : :procedure) (thunk : :procedure))
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/control) #t))
  (import (prefix-in :std/control ctrl.))

  (def (control-runtime-kind)
    => :symbol
    'native-control)

  (def (make-prompt-token (name : :symbol))
    (cons 'control-prompt (ctrl.make-continuation-prompt-tag name)))

  (def (call-with-control-prompt token (thunk : :procedure) (handler : :procedure))
    (let ((tag (cdr token)))
      (ctrl.call-with-continuation-prompt
        thunk
        tag
        (lambda (mode arg)
          (if (eq? mode 'raw-shift)
            (handler (arg handler))
            (handler arg))))))

  (def (abort-to-control-prompt token payload)
    (ctrl.abort-current-continuation (cdr token) 'abort payload))

  (def (shift-to-control-prompt token (receiver : :procedure))
    (let ((tag (cdr token)))
      (ctrl.call-with-composable-continuation
        (lambda (raw-k)
          (ctrl.abort-current-continuation
            tag
            'raw-shift
            (lambda (outer-handler)
              (let ((delimited-k
                     (lambda (v)
                       (call-with-control-prompt
                         token
                         (lambda () (raw-k v))
                         outer-handler))))
                (receiver delimited-k)))))
        tag)))

  (def (call-with-control-barrier (thunk : :procedure))
    (ctrl.call-with-continuation-barrier thunk))

  (def (with-control-mark (key : :symbol) val (thunk : :procedure))
    (ctrl.call-with-continuation-mark key val thunk))

  (def (current-control-marks (key : :symbol))
    => :list
    (ctrl.continuation-mark-set->list (ctrl.current-continuation-marks) key)))

 (else
  (def (control-runtime-kind)
    => :symbol
    'portable-control)

  (def %p-prompt-stack (make-parameter '()))
  (def %p-mark-stack (make-parameter '()))
  (def %p-barrier-depth (make-parameter 0))

  (def (make-prompt-token (name : :symbol))
    (list 'prompt-token name))

  (def (%split-token-stack stack token)
    (let lp ((xs stack) (prefix '()))
      (cond
       ((null? xs) (values #f #f #f))
       ((eq? (vector-ref (car xs) 0) token) (values (reverse prefix) (car xs) (cdr xs)))
       (else (lp (cdr xs) (cons (car xs) prefix))))))

  (def (call-with-control-prompt token (thunk : :procedure) (handler : :procedure))
    (let ((saved-stack (%p-prompt-stack))
          (saved-marks (%p-mark-stack))
          (saved-barrier (%p-barrier-depth)))
      (call/cc
        (lambda (exit-k)
          (%p-prompt-stack (cons (vector token exit-k handler saved-marks saved-barrier) saved-stack))
          (let ((res (thunk)))
            (let* ((stack (%p-prompt-stack))
                   (top (car stack)))
              (%p-prompt-stack (cdr stack))
              (%p-mark-stack (vector-ref top 3))
              ((vector-ref top 1) res)))))))

  (def (abort-to-control-prompt token payload)
    (let-values (((_prefix frame rest) (%split-token-stack (%p-prompt-stack) token)))
      (unless frame (error "No active continuation prompt for token" token))
      (%p-prompt-stack rest)
      (%p-mark-stack (vector-ref frame 3))
      ((vector-ref frame 1) ((vector-ref frame 2) payload))))

  (def (shift-to-control-prompt token (receiver : :procedure))
    (let-values (((prefix frame rest) (%split-token-stack (%p-prompt-stack) token)))
      (unless frame (error "No active continuation prompt for token" token))
      (when (fx> (%p-barrier-depth) (vector-ref frame 4))
        (error "Cannot capture delimited continuation across continuation barrier" token))
      (let ((captured-marks (%p-mark-stack))
            (exit-k (vector-ref frame 1))
            (handler (vector-ref frame 2))
            (saved-marks (vector-ref frame 3)))
        (call/cc
          (lambda (raw-k)
            (let ((delimited-k
                   (lambda (v)
                     (call-with-control-prompt
                       token
                       (lambda ()
                         (%p-prompt-stack (append prefix (%p-prompt-stack)))
                         (%p-mark-stack captured-marks)
                         (raw-k v))
                       handler))))
              (%p-prompt-stack rest)
              (%p-mark-stack saved-marks)
              (exit-k (handler (receiver delimited-k)))))))))

  (def (call-with-control-barrier (thunk : :procedure))
    (parameterize ((%p-barrier-depth (fx+ (%p-barrier-depth) 1)))
      (thunk)))

  (def (with-control-mark (key : :symbol) val (thunk : :procedure))
    (parameterize ((%p-mark-stack (cons (cons key val) (%p-mark-stack))))
      (thunk)))

  (def (current-control-marks (key : :symbol))
    => :list
    (foldr (lambda (entry acc) (if (eq? (car entry) key) (cons (cdr entry) acc) acc))
           '()
           (%p-mark-stack)))))
