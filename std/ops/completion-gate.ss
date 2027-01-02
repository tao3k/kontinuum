;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Cancellable CLH FIFO Completion Gate (`std/ops/completion-gate.ss`).
;;; Zero raw mutexes, escape-safe `dynamic-wind` handoff over `:std/sync/atomic`
;;; and `:std/sync/completion`.

(import :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name))

(export make-completion-fifo-gate
        call-with-completion-fifo-gate
        with-completion-fifo-gate completion-gate-fault-count reset-completion-gate-fault-count!)

(def *completion-gate-fault-count* (make-atomic-fxbox 0))
(def (completion-gate-fault-count) => :fixnum (atomic-fxbox-ref *completion-gate-fault-count* (memory-order acquire)))
(def (reset-completion-gate-fault-count!) => :void (atomic-fxbox-set! *completion-gate-fault-count* 0 (memory-order release)) (void))
(def (%completion-gate-record-fault! _e) (atomic-fxbox-fetch-add! *completion-gate-fault-count* 1 (memory-order acquire-release)) (void))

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
          (host-thread-spawn/name 'fifo-gate-cancel-handoff
            (lambda ()
              (with-catch %completion-gate-record-fault! (lambda () (completion-wait! (:- prev Completion))))
              (release-now!))))
         (else (release-now!)))))))

(defrule (with-completion-fifo-gate gate body ...)
  (call-with-completion-fifo-gate gate (lambda () body ...)))
