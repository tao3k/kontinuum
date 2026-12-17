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
        (only-in :clan/poo/object .o .@ .slot? object? force-object)
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
        "types.ss")

(export
  escalation-stream-policy-valid?
  span-drain-capacity-valid?
  escalation-stream-objects-sealed?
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

;; O(1) fail-closed policy and capacity validators.
(def (escalation-stream-policy-valid? policy) => :boolean
  (if (and (object? policy)
           (.slot? policy 'max-slice-tokens)
           (.slot? policy 'max-escalation-tokens)
           (.slot? policy 'default-max-buffered))
    (let ((ms  (.@ policy max-slice-tokens))
          (me  (.@ policy max-escalation-tokens))
          (mb  (.@ policy default-max-buffered)))
      (and (fixnum? ms) (fx>= ms 1)
           (fixnum? me) (fx>= me ms)
           (fixnum? mb) (fx>= mb 16)))
    #f))

(def (span-drain-capacity-valid? cap) => :boolean
  (if (and (fixnum? cap) (fx>= cap 16)) #t #f))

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
  (unless (escalation-stream-policy-valid? policy)
    (error "invalid escalation stream policy" policy))
  (let* ((max-slice (:- (.@ policy max-slice-tokens) :fixnum))
         (max-esc   (:- (.@ policy max-escalation-tokens) :fixnum))
         (max-buf   (:- (.@ policy default-max-buffered) :fixnum)))
    (let-values (((ptoks saved-toks raw-lim)
                  (with-compute-lock-fn begin-fn)))
      (unless (and (fixnum? ptoks) (fx>= ptoks 0)
                   (fixnum? saved-toks) (fx>= saved-toks 0)
                   (fixnum? raw-lim) (fx>= raw-lim 0))
        (error "invalid escalation begin bounds" ptoks saved-toks raw-lim))
      (let* ((lim (fxmin max-esc raw-lim))
             (ch  (create-decoupled-sse-channel (fxmax max-buf (fx+ lim 16)))))
        (let ((steps
               (execute-decoupled-step-stream!
                 ch
                 lim
                 (lambda (channel cur-step)
                   (let ((slice-lim (fxmin max-slice (fx- lim cur-step))))
                     (let-values (((cont? yield? stepped)
                                   (with-compute-lock-fn
                                     (lambda ()
                                       (step-slice-fn channel cur-step slice-lim)))))
                       (unless (and (fixnum? stepped) (fx>= stepped 0) (fx<= stepped slice-lim))
                         (error "REQ-DELC-66 VIOLATION: compute slice exceeded max-slice-tokens"
                                stepped slice-lim))
                       (values cont? yield? stepped))))
                 (lambda (chunk)
                   (emit-chunk-fn chunk))
                 (lambda (_final-step)
                   (if (procedure? tail-fn) (tail-fn) #f)))))
          (values ptoks saved-toks steps ch))))))

;; ============================================================================
;; Lock-Free CAS-Serialized Single-Drainer Span Emitter Queue (ZERO `write-mu`)
;; ============================================================================

(def (create-lock-free-span-drain (max-buffered : :fixnum := 4096)) => lock-free-span-drain
  (unless (span-drain-capacity-valid? max-buffered)
    (error "lock-free-span-drain max-buffered must be >= 16" max-buffered))
  (make-lock-free-span-drain
    (create-decoupled-sse-channel max-buffered)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (lock-free-span-drain-closed? (sd : lock-free-span-drain)) => :boolean
  (decoupled-sse-channel-closed? (:- (lock-free-span-drain-channel sd) decoupled-sse-channel)))

(def (%record-lock-held-violation! (sd : lock-free-span-drain))
  (atomic-fxbox-fetch-add! (lock-free-span-drain-lock-io-b sd) 1 (memory-order release))
  (error "REQ-DELC-66 VIOLATION: lock-free span drain attempted while holding runtime lock"))

;; Non-blocking single-drainer loop: if another thread currently owns the
;; `draining-b` flag (e.g., flushed slowly to a TCP socket), callers return
;; immediately after CAS-enqueuing their frame; the active drainer re-checks
;; the atomic pending counter (O(1) zero-alloc) before releasing `draining-b`,
;; guaranteeing progress without mutex contention or lost frames.
(def (%try-drain-span-queue! (sd : lock-free-span-drain)
                             (emit-fn : :procedure)
                             (lock-held? : :boolean := #f)) => :fixnum
  (when lock-held?
    (%record-lock-held-violation! sd))
  (let* ((db   (lock-free-span-drain-draining-b sd))
         (ch   (:- (lock-free-span-drain-channel sd) decoupled-sse-channel))
         (pbox (decoupled-sse-channel-pending-box ch)))
    (if (not (fx= (atomic-fxbox-compare-and-swap! db 0 1 (memory-order acquire-release)) 0))
      0
      (let ((total 0))
        (unwind-protect
          (begin
            (atomic-fxbox-fetch-add! (lock-free-span-drain-drain-runs-b sd) 1 (memory-order relaxed))
            (let-values (((cnt _done?) (decoupled-sse-drain-pending! ch emit-fn #f)))
              (set! total cnt)))
          (atomic-fxbox-set! db 0 (memory-order release)))
        ;; O(1) zero-allocation re-check after releasing `draining-b` to close concurrent-enqueue window.
        (if (fx> (atomic-fxbox-ref pbox (memory-order acquire)) 0)
          (fx+ total (%try-drain-span-queue! sd emit-fn #f))
          total)))))

;; Enqueue a span frame closure `(lambda () -> written-bytes)` and attempt
;; lock-free drain. Fail-closed on `lock-held?`, invalid kind, or after `DONE`.
(def (lock-free-span-drain-submit! (sd : lock-free-span-drain)
                                   (kind : :symbol)
                                   (write-thunk : :procedure)
                                   (lock-held? : :boolean := #f)) => :fixnum
  (when lock-held?
    (%record-lock-held-violation! sd))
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
          #f)
        acc))))

;; Exact-once terminal `DONE` fence + drain. Fail-closed on `lock-held?` BEFORE
;; closing channel. Returns bytes written by `done-thunk` (0 if already finished).
(def (lock-free-span-drain-finish! (sd : lock-free-span-drain)
                                   (done-thunk : :procedure)
                                   (lock-held? : :boolean := #f)) => :fixnum
  (when lock-held?
    (%record-lock-held-violation! sd))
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
          #f)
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
      (policy-valid? := escalation-stream-policy-valid?)
      (capacity-valid? := span-drain-capacity-valid?)
      (resolve-tier-label := resolve-decision-tier-label)
      (execute-off-lock-l2-escalation! := execute-off-lock-l2-escalation!)
      (create-span-drain := create-lock-free-span-drain)
      (span-drain-submit! := lock-free-span-drain-submit!)
      (span-drain-finish! := lock-free-span-drain-finish!)
      (span-drain-stats := lock-free-span-drain-stats)))

(force-object EscalationStreamExports)

(def (EnableEscalationStream (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (escalation-stream := EscalationStreamExports))))
    (force-object obj)
    obj))

(def (escalation-stream-objects-sealed?) => :boolean
  (if (and (object? EscalationStreamExports)
           (escalation-stream-policy-valid? EscalationStreamPolicyBase.)
           (escalation-stream-policy-valid? UnifiedEscalationStreamPolicy.))
    #t
    #f))
