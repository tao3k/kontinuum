;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Cancellable CLH FIFO Completion Gate (`std/ops/completion-gate.ss`).
;;; Zero raw mutexes, escape-safe `dynamic-wind` handoff over `:std/sync/atomic`
;;; and `:std/sync/completion`.

(import :std/actor
        :std/sync/atomic
        :std/sync/completion
        :gerbil/runtime/thread)

(export make-completion-fifo-gate
        call-with-completion-fifo-gate
        with-completion-fifo-gate)

(def (make-completion-fifo-gate (tag : :symbol := 'fifo-gate)) => AtomicBox
  (void tag)
  (make-atomic-box #f))

(def (call-with-completion-fifo-gate gate (thunk : :procedure))
  (unless (atomic-box? gate)
    (error "call-with-completion-fifo-gate: expected AtomicBox gate" gate))
  (let* ((tail-box (:- gate AtomicBox))
         (my-done (make-completion 'fifo-gate))
         (entered? #f)
         (released? #f)
         (release-now!
          (lambda ()
            (unless released?
              (set! released? #t)
              (unless (eq? (atomic-box-compare-and-swap! tail-box my-done #f (memory-order acquire-release)) my-done)
                (completion-try-post! my-done #t)))))
         (prev (atomic-box-swap! tail-box my-done (memory-order acquire-release))))
    (dynamic-wind
      void
      (lambda ()
        (when (Completion? prev)
          (completion-wait! (:- prev Completion)))
        (set! entered? #t)
        (thunk))
      (lambda ()
        (cond
         (released? (void))
         (entered? (release-now!))
         ((Completion? prev)
          (spawn-actor
            (lambda ()
              (with-catch void (lambda () (completion-wait! (:- prev Completion))))
              (release-now!))
            '() 'fifo-gate-cancel-handoff #f))
         (else (release-now!)))))))

(defrule (with-completion-fifo-gate gate body ...)
  (call-with-completion-fifo-gate gate (lambda () body ...)))
