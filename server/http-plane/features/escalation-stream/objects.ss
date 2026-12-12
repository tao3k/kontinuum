;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/escalation-stream/objects
;;; Feature:   OffLockEscalationAndSpanStream (`REQ-DELC-66`)
;;;
;;; 1. `execute-off-lock-l2-escalation!`: runs L2 autoregressive escalation as
;;;    bounded compute slices (`<= max-slice-tokens`) under caller-supplied
;;;    runtime lock wrapper, emitting ALL SSE chunks strictly OFF the lock via
;;;    `decoupled-sse-channel` (`EventLatch`-backed, ZERO socket I/O under lock).
;;; 2. `create-lock-free-span-drain` / `lock-free-span-drain-submit!` /
;;;    `lock-free-span-drain-finish!`: wait-free CAS-serialized single-drainer
;;;    span queue replacing blocking `write-mu` around `BufferedWriter-flush`.
;;; 3. Portable backend-neutral tier label derivation (`resolve-decision-tier-label`).
;;;
;;; Matches `OffLockEscalationAndSpanStreamSafety.lean` and
;;; `off_lock_escalation_and_span_stream_spec.qnt` 1:1.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .@ object?)
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
        "types.ss")

(export
  resolve-decision-tier-label
  execute-off-lock-l2-escalation!
  create-lock-free-span-drain
  lock-free-span-drain-closed?
  lock-free-span-drain-submit!
  lock-free-span-drain-finish!
  lock-free-span-drain-stats
  EscalationStreamExports
  EnableEscalationStream)

(declare (block) (standard-bindings) (extended-bindings))

;; Derive portable backend-neutral tier label from head metadata (never hardcodes "metal").
(def (resolve-decision-tier-label (auto-escalated? : :boolean)
                                  (escalated? : :boolean)
                                  (backend-sym #f)) => :string
  (cond
    (auto-escalated? "l2-autoregressive-escalated")
    (escalated?      "l2-escalate")
    (else
     (let ((bs (cond
                 ((symbol? backend-sym) (symbol->string backend-sym))
                 ((string? backend-sym) backend-sym)
                 (else "device"))))
       (if (fx> (string-length bs) 0)
         (string-append "l1-" bs "-decision-head")
         "l1-device-decision-head")))))

;; Run L2 escalation in bounded compute slices under `with-compute-lock-fn`,
;; strictly releasing the lock BEFORE any SSE socket write or yield.
;;   `begin-fn`: (lambda () -> (values ptoks saved-toks lim)) called ONCE under lock
;;   `step-slice-fn`: (lambda (ch cur-step slice-lim) -> (values cont? yield? stepped)) called under lock
;;   `emit-chunk-fn`: (lambda (chunk) -> any) called STRICTLY OFF lock
;;   `tail-fn`: (lambda () -> any) called ONCE on `'done` strictly OFF lock
;; Returns `(values ptoks saved-toks total-steps ch)`.
(def (execute-off-lock-l2-escalation! (with-compute-lock-fn : :procedure)
                                      (begin-fn : :procedure)
                                      (step-slice-fn : :procedure)
                                      (emit-chunk-fn : :procedure)
                                      (tail-fn #f)
                                      (policy UnifiedEscalationStreamPolicy.))
  (let* ((max-slice (fxmax 1 (:- (.@ policy max-slice-tokens) :fixnum)))
         (max-esc   (fxmax 1 (:- (.@ policy max-escalation-tokens) :fixnum)))
         (max-buf   (fxmax 64 (:- (.@ policy default-max-buffered) :fixnum))))
    (let-values (((ptoks saved-toks raw-lim)
                  (with-compute-lock-fn begin-fn)))
      (let* ((lim (fxmax 0 (fxmin max-esc raw-lim)))
             (ch  (create-decoupled-sse-channel (fxmax max-buf (fx+ lim 16)))))
        (let ((steps
               (execute-decoupled-step-stream!
                 ch
                 lim
                 (lambda (channel cur-step)
                   (let ((slice-lim (fxmin max-slice (fx- lim cur-step))))
                     (with-compute-lock-fn
                       (lambda ()
                         (step-slice-fn channel cur-step slice-lim)))))
                 (lambda (chunk)
                   (emit-chunk-fn chunk))
                 (lambda (_final-step)
                   (if (procedure? tail-fn) (tail-fn) #f)))))
          (values ptoks saved-toks steps ch))))))

;; ============================================================================
;; Lock-Free CAS-Serialized Single-Drainer Span Emitter Queue (ZERO `write-mu`)
;; ============================================================================

(def (create-lock-free-span-drain (max-buffered : :fixnum := 4096)) => lock-free-span-drain
  (make-lock-free-span-drain
    (create-decoupled-sse-channel (fxmax 16 max-buffered))
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (lock-free-span-drain-closed? (sd : lock-free-span-drain)) => :boolean
  (decoupled-sse-channel-closed? (:- (lock-free-span-drain-channel sd) decoupled-sse-channel)))

;; Non-blocking single-drainer loop: if another thread currently owns the
;; `draining-b` flag (e.g., flushed slowly to a TCP socket), callers return
;; immediately after CAS-enqueuing their frame; the active drainer re-checks
;; the inbox before releasing `draining-b`, guaranteeing progress without
;; mutex contention or lost frames.
(def (%try-drain-span-queue! (sd : lock-free-span-drain)
                             (emit-fn : :procedure)
                             (lock-held? : :boolean := #f)) => :fixnum
  (when lock-held?
    (atomic-fxbox-fetch-add! (lock-free-span-drain-lock-io-b sd) 1 (memory-order release))
    (error "REQ-DELC-66 VIOLATION: lock-free span drain attempted while holding runtime lock"))
  (let ((db (lock-free-span-drain-draining-b sd))
        (ch (:- (lock-free-span-drain-channel sd) decoupled-sse-channel)))
    (if (not (fx= (atomic-fxbox-compare-and-swap! db 0 1 (memory-order acquire-release)) 0))
      0
      (let ((total 0))
        (dynamic-wind
          void
          (lambda ()
            (atomic-fxbox-fetch-add! (lock-free-span-drain-drain-runs-b sd) 1 (memory-order relaxed))
            (let lp ()
              (let-values (((cnt _done?) (decoupled-sse-drain-pending! ch emit-fn #f)))
                (set! total (fx+ total cnt))
                (when (fx> cnt 0)
                  (lp)))))
          (lambda ()
            (atomic-fxbox-set! db 0 (memory-order release))))
        ;; Re-check once after releasing `draining-b` to close the concurrent-enqueue window.
        (let ((rem (cdr (assq 'pending (decoupled-sse-channel-stats ch)))))
          (if (fx> rem 0)
            (fx+ total (%try-drain-span-queue! sd emit-fn #f))
            total))))))

;; Enqueue a span frame closure `(lambda () -> written-bytes)` and attempt
;; lock-free drain. Fail-closed after `DONE` (returns 0 without executing).
(def (lock-free-span-drain-submit! (sd : lock-free-span-drain)
                                   (kind : :symbol)
                                   (write-thunk : :procedure)
                                   (lock-held? : :boolean := #f)) => :fixnum
  (let ((ch (:- (lock-free-span-drain-channel sd) decoupled-sse-channel)))
    (if (not (decoupled-sse-enqueue-chunk! ch kind write-thunk))
      0
      (let ((acc 0))
        (%try-drain-span-queue!
          sd
          (lambda (chunk)
            (let ((fn (decoupled-sse-chunk-payload chunk)))
              (when (procedure? fn)
                (let ((nb (fn)))
                  (when (fixnum? nb)
                    (set! acc (fx+ acc nb)))))))
          lock-held?)
        acc))))

;; Exact-once terminal `DONE` fence + drain. Returns bytes written by `done-thunk`
;; (0 if already finished).
(def (lock-free-span-drain-finish! (sd : lock-free-span-drain)
                                   (done-thunk : :procedure)
                                   (lock-held? : :boolean := #f)) => :fixnum
  (let ((ch (:- (lock-free-span-drain-channel sd) decoupled-sse-channel)))
    (if (not (decoupled-sse-finish! ch done-thunk))
      0
      (let ((acc 0))
        (%try-drain-span-queue!
          sd
          (lambda (chunk)
            (let ((fn (decoupled-sse-chunk-payload chunk)))
              (when (procedure? fn)
                (let ((nb (fn)))
                  (when (fixnum? nb)
                    (set! acc (fx+ acc nb)))))))
          lock-held?)
        acc))))

(def (lock-free-span-drain-stats (sd : lock-free-span-drain)) => :list
  (let ((ch (:- (lock-free-span-drain-channel sd) decoupled-sse-channel)))
    (append
      (decoupled-sse-channel-stats ch)
      (list (cons 'drain-runs (atomic-fxbox-ref (lock-free-span-drain-drain-runs-b sd) (memory-order acquire)))
            (cons 'lock-held-io-violations (atomic-fxbox-ref (lock-free-span-drain-lock-io-b sd) (memory-order acquire)))))))

(def EscalationStreamExports
  (.o (feature := 'escalation-stream)
      (implementation := 'off-lock-sliced-escalation-and-cas-span-drain)
      (library := 'tao3k/kontinuum/server/http-plane/features/escalation-stream/interface)
      (base-policy := EscalationStreamPolicyBase.)
      (unified-policy := UnifiedEscalationStreamPolicy.)
      (resolve-tier-label := resolve-decision-tier-label)
      (execute-off-lock-l2-escalation! := execute-off-lock-l2-escalation!)
      (create-span-drain := create-lock-free-span-drain)
      (span-drain-submit! := lock-free-span-drain-submit!)
      (span-drain-finish! := lock-free-span-drain-finish!)
      (span-drain-stats := lock-free-span-drain-stats)))

(def (EnableEscalationStream (inherited :~ object?))
  (.o (:: self inherited)
      (escalation-stream := EscalationStreamExports)))
