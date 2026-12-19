;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
;;; Feature:   DecoupledDecisionStream (`REQ-DELC-63`)
;;;
;;; 1. Lock-free atomic-box COW registry of `:clan/poo` model architecture
;;;    profiles (`resolve-model-architecture-profile`, `register-model-architecture-profile!`).
;;; 2. Wait-free CAS MPSC `decoupled-sse-channel` backed by `EventLatch`
;;;    (ZERO mutexes, ZERO `make-condition-variable`, ZERO `thread-sleep!`,
;;;    exact-once DONE emission fence).
;;; 3. Lock-free-IO sliced streaming driver (`execute-decoupled-step-stream!`)
;;;    that acquires the runtime/device mutex ONLY for a bounded compute slice,
;;;    releases it BEFORE `thread-yield!` and BEFORE any TCP/SSE socket flush.
;;;
;;; Matches `DecoupledDecisionStreamSafety.lean` and
;;; `decoupled_decision_stream_spec.qnt` 1:1.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :clan/poo/object .o .@ object? force-object)
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-signal!
                 event-latch-wait-predicate!
                 event-latch-close!)
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  register-model-architecture-profile!
  resolve-model-architecture-profile
  registered-model-architecture-families
  profile-eos-token-id
  profile-think-end-token-id
  profile-max-options
  profile-max-sessions
  profile-max-chat-tokens
  profile-vsync-bounds
  create-decoupled-sse-channel
  decoupled-sse-channel-closed?
  decoupled-sse-enqueue-chunk!
  decoupled-sse-finish!
  decoupled-sse-drain-pending!
  decoupled-sse-wait-next!
  decoupled-sse-channel-stats
  execute-decoupled-step-stream!
  DecisionStreamExports
  EnableDecisionStream
  decision-stream-vsync-bounds-valid?
  decision-stream-channel-capacity-valid?
  decision-stream-objects-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Lock-Free COW Model Architecture Profile Registry
;; ============================================================================

(def *arch-profile-registry-box*
  (make-atomic-box
    (list (cons 'qwen    QwenArchitectureProfile.)
          (cons 'gemma   GemmaArchitectureProfile.)
          (cons 'llama   LlamaArchitectureProfile.)
          (cons 'generic ModelArchitectureProfileBase.))))

(def (register-model-architecture-profile! (family : :symbol) (profile :~ object?)) => :void
  (let lp ()
    (let* ((cur  (atomic-box-ref *arch-profile-registry-box* (memory-order acquire)))
           (next (cons (cons family profile)
                       (filter (lambda (kv) (not (eq? (car kv) family))) cur))))
      (if (eq? (atomic-box-compare-and-swap! *arch-profile-registry-box* cur next (memory-order acquire-release)) cur)
        (void)
        (lp)))))

(def (registered-model-architecture-families) => :list
  (map car (atomic-box-ref *arch-profile-registry-box* (memory-order acquire))))

(def (%normalize-family-hint hint) => :symbol
  (cond
    ((symbol? hint) hint)
    ((string? hint)
     (let ((lc (string-downcase hint)))
       (cond
         ((or (str-find-sub lc "gemma") (str-find-sub lc "paligemma")) 'gemma)
         ((or (str-find-sub lc "llama") (str-find-sub lc "mistral"))   'llama)
         ((or (str-find-sub lc "qwen")  (str-find-sub lc "openjev"))   'qwen)
         (else 'generic))))
    (else 'generic)))

(def (resolve-model-architecture-profile (hint #f))
  (let* ((fam (if hint (%normalize-family-hint hint) 'generic))
         (reg (atomic-box-ref *arch-profile-registry-box* (memory-order acquire)))
         (hit (assq fam reg)))
    (if hit
      (cdr hit)
      (let ((gen (assq 'generic reg)))
        (if gen (cdr gen) ModelArchitectureProfileBase.)))))

(def (profile-eos-token-id (prof #f)) => :fixnum
  (let ((p (if (object? prof) prof (resolve-model-architecture-profile prof))))
    (:- (.@ p eos-token-id) :fixnum)))

(def (profile-think-end-token-id (prof #f)) => :fixnum
  (let ((p (if (object? prof) prof (resolve-model-architecture-profile prof))))
    (:- (.@ p think-end-token-id) :fixnum)))

(def (profile-max-options (prof #f)) => :fixnum
  (let ((p (if (object? prof) prof (resolve-model-architecture-profile prof))))
    (fxmax 1 (:- (.@ p max-options) :fixnum))))

(def (profile-max-sessions (prof #f)) => :fixnum
  (let ((p (if (object? prof) prof (resolve-model-architecture-profile prof))))
    (fxmax 1 (:- (.@ p max-sessions) :fixnum))))

(def (profile-max-chat-tokens (prof #f)) => :fixnum
  (let ((p (if (object? prof) prof (resolve-model-architecture-profile prof))))
    (fxmax 1 (:- (.@ p max-chat-tokens) :fixnum))))

(def (decision-stream-vsync-bounds-valid? min-us max-us stride) => :boolean
  (if (and (fixnum? min-us) (fixnum? max-us) (fixnum? stride)
           (fx>= min-us 100) (fx>= max-us 200) (fx>= max-us min-us) (fx>= stride 1))
    #t #f))

(def (decision-stream-channel-capacity-valid? max-buffered) => :boolean
  (if (and (fixnum? max-buffered) (fx>= max-buffered 1) (fx<= max-buffered 1048576))
    #t #f))

(def (profile-vsync-bounds (prof #f))
  (let* ((p  (if (object? prof) prof (resolve-model-architecture-profile prof)))
         (mn (fxmax 100 (:- (.@ p vsync-min-slice-us) :fixnum)))
         (mx (fxmax mn (fxmax 200 (:- (.@ p vsync-max-slice-us) :fixnum))))
         (st (fxmax 1   (:- (.@ p vsync-check-stride) :fixnum))))
    (values mn mx st)))

;; ============================================================================
;; 2. Wait-Free CAS MPSC Decoupled SSE Frame Channel (`EventLatch`-backed)
;; ============================================================================

(def (create-decoupled-sse-channel (max-buffered : :fixnum := 4096)) => decoupled-sse-channel
  (unless (decision-stream-channel-capacity-valid? max-buffered)
    (error "create-decoupled-sse-channel: invalid max-buffered capacity" max-buffered))
  (make-decoupled-sse-channel
    (make-atomic-box '())
    (create-event-latch 'kont-decoupled-sse)
    max-buffered
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (decoupled-sse-channel-closed? (ch : decoupled-sse-channel)) => :boolean
  (not (fx= (atomic-fxbox-ref (decoupled-sse-channel-closed-box ch) (memory-order acquire)) 0)))

(def (%try-reserve-pending-slot! (ch : decoupled-sse-channel)) => :boolean
  (let ((pb  (decoupled-sse-channel-pending-box ch))
        (cap (decoupled-sse-channel-max-buffered ch)))
    (let lp ()
      (let ((cur (atomic-fxbox-ref pb (memory-order acquire))))
        (if (fx>= cur cap)
          #f
          (if (fx= (atomic-fxbox-compare-and-swap! pb cur (fx+ cur 1) (memory-order acquire-release)) cur)
            #t
            (lp)))))))

(def (%push-chunk-cas! (ch : decoupled-sse-channel) (chunk : decoupled-sse-chunk) (inc-pending? : :boolean)) => :void
  (let ((ib (decoupled-sse-channel-inbox-box ch)))
    (let lp ()
      (let* ((cur  (atomic-box-ref ib (memory-order acquire)))
             (next (cons chunk cur)))
        (if (eq? (atomic-box-compare-and-swap! ib cur next (memory-order acquire-release)) cur)
          (begin
            (when inc-pending?
              (atomic-fxbox-fetch-add! (decoupled-sse-channel-pending-box ch) 1 (memory-order release)))
            (atomic-fxbox-fetch-add! (decoupled-sse-channel-enqueued-box ch) 1 (memory-order relaxed))
            (event-latch-signal! (decoupled-sse-channel-latch ch))
            (void))
          (lp))))))

;; Enqueue a non-terminal chunk strictly fail-closed after channel close, invalid kind, or overflow.
;; Wait-free CAS slot reservation prevents multicore capacity overshoot. Never performs socket I/O.
(def (decoupled-sse-enqueue-chunk! (ch : decoupled-sse-channel)
                                   (kind : :symbol)
                                   payload) => :boolean
  (cond
    ((or (decoupled-sse-channel-closed? ch)
         (eq? kind 'done)
         (not (decoupled-sse-chunk-kind-valid? kind)))
     (atomic-fxbox-fetch-add! (decoupled-sse-channel-dropped-box ch) 1 (memory-order relaxed))
     #f)
    ((not (%try-reserve-pending-slot! ch))
     (atomic-fxbox-fetch-add! (decoupled-sse-channel-dropped-box ch) 1 (memory-order relaxed))
     #f)
    ((decoupled-sse-channel-closed? ch)
     (atomic-fxbox-fetch-add! (decoupled-sse-channel-pending-box ch) -1 (memory-order release))
     (atomic-fxbox-fetch-add! (decoupled-sse-channel-dropped-box ch) 1 (memory-order relaxed))
     #f)
    (else
     (let* ((seq   (atomic-fxbox-fetch-add! (decoupled-sse-channel-seq-box ch) 1 (memory-order acquire-release)))
            (chunk (make-decoupled-sse-chunk kind seq payload)))
       (%push-chunk-cas! ch chunk #f)
       #t))))

;; Exact-once channel close + terminal `'done` sentinel enqueue.
(def (decoupled-sse-finish! (ch : decoupled-sse-channel) (tail-payload #f)) => :boolean
  (let ((prev (atomic-fxbox-compare-and-swap!
                (decoupled-sse-channel-closed-box ch) 0 1 (memory-order acquire-release))))
    (if (not (fx= prev 0))
      #f
      (let* ((seq   (atomic-fxbox-fetch-add! (decoupled-sse-channel-seq-box ch) 1 (memory-order acquire-release)))
             (chunk (make-decoupled-sse-chunk 'done seq tail-payload)))
        (%push-chunk-cas! ch chunk #t)
        (event-latch-close! (decoupled-sse-channel-latch ch))
        #t))))

;; Atomically pop all queued chunks in FIFO order and deliver to `emit-fn`
;; strictly OFF any runtime/device mutex. Enforces exact-once `'done` delivery
;; and decrements `pending` immediately upon atomic pop so exceptions never leak slots.
;; Returns `(values drained-count done-now?)`.
(def (decoupled-sse-drain-pending! (ch : decoupled-sse-channel)
                                   (emit-fn : :procedure)
                                   (lock-held? : :boolean := #f))
  (when lock-held?
    (atomic-fxbox-fetch-add! (decoupled-sse-channel-lock-held-io-box ch) 1 (memory-order release))
    (error "REQ-DELC-63 VIOLATION: decoupled SSE drain attempted while holding runtime mutex"))
  (let ((ib (decoupled-sse-channel-inbox-box ch)))
    (let ((rev-batch
           (let lp ()
             (let ((cur (atomic-box-ref ib (memory-order acquire))))
               (if (null? cur)
                 '()
                 (if (eq? (atomic-box-compare-and-swap! ib cur '() (memory-order acquire-release)) cur)
                   cur
                   (lp)))))))
      (if (null? rev-batch)
        (values 0 (not (fx= (atomic-fxbox-ref (decoupled-sse-channel-done-emitted-box ch) (memory-order acquire)) 0)))
        (let* ((batch-n (length rev-batch))
               (fifo    (reverse rev-batch)))
          (atomic-fxbox-fetch-add! (decoupled-sse-channel-pending-box ch) (fx- 0 batch-n) (memory-order release))
          (let lp ((xs fifo) (cnt 0) (done-now? #f))
            (if (null? xs)
              (begin
                (when (fx> cnt 0)
                  (atomic-fxbox-fetch-add! (decoupled-sse-channel-drained-box ch) cnt (memory-order relaxed)))
                (values cnt done-now?))
              (let* ((c    (car xs))
                     (kind (decoupled-sse-chunk-kind c)))
                (if (eq? kind 'done)
                  (let ((prev (atomic-fxbox-compare-and-swap!
                                (decoupled-sse-channel-done-emitted-box ch) 0 1 (memory-order acquire-release))))
                    (when (fx= prev 0)
                      (emit-fn c))
                    (lp (cdr xs) (fx+ cnt 1) #t))
                  (begin
                    (emit-fn c)
                    (lp (cdr xs) (fx+ cnt 1) done-now?)))))))))))

;; Block without spinning (`EventLatch`) until a new chunk or close arrives.
(def (decoupled-sse-wait-next! (ch : decoupled-sse-channel) (timeout-s #f)) => :symbol
  (let ((ib (decoupled-sse-channel-inbox-box ch)))
    (cond
      ((pair? (atomic-box-ref ib (memory-order acquire))) 'ready)
      ((decoupled-sse-channel-closed? ch)                 'closed)
      (else
       (let ((ok? (event-latch-wait-predicate!
                    (decoupled-sse-channel-latch ch)
                    (lambda ()
                      (or (pair? (atomic-box-ref ib (memory-order acquire)))
                          (decoupled-sse-channel-closed? ch)))
                    timeout-s)))
         (cond
           ((pair? (atomic-box-ref ib (memory-order acquire))) 'ready)
           ((decoupled-sse-channel-closed? ch)                 'closed)
           (ok?                                                'ready)
           (else                                               'timeout)))))))

(def (decoupled-sse-channel-stats (ch : decoupled-sse-channel)) => :list
  (list (cons 'enqueued      (atomic-fxbox-ref (decoupled-sse-channel-enqueued-box ch) (memory-order acquire)))
        (cons 'drained       (atomic-fxbox-ref (decoupled-sse-channel-drained-box ch) (memory-order acquire)))
        (cons 'pending       (atomic-fxbox-ref (decoupled-sse-channel-pending-box ch) (memory-order acquire)))
        (cons 'dropped       (atomic-fxbox-ref (decoupled-sse-channel-dropped-box ch) (memory-order acquire)))
        (cons 'closed?       (decoupled-sse-channel-closed? ch))
        (cons 'done-emitted? (not (fx= (atomic-fxbox-ref (decoupled-sse-channel-done-emitted-box ch) (memory-order acquire)) 0)))
        (cons 'lock-held-io  (atomic-fxbox-ref (decoupled-sse-channel-lock-held-io-box ch) (memory-order acquire)))))

;; ============================================================================
;; 3. Lock-Free-IO Sliced Streaming Orchestrator (`REQ-DELC-63`)
;; ============================================================================
;;
;; Executes a bounded step-compute loop where:
;;   - `acquire-step-slice!` runs a small batch of `slice-steps` decode steps
;;     under the caller's short-lived runtime/device lock and enqueues text
;;     chunks into `ch` (returning `(values continue? should-yield? steps-done)`).
;;   - Strictly AFTER releasing the runtime/device lock:
;;       1. Drains queued chunks from `ch` into `emit-chunk-off-lock!` (TCP SSE I/O),
;;       2. Performs cooperative `thread-yield!` if `should-yield?` was flagged!
;;   - Guarantees ZERO lock-held TCP writes and ZERO lock-held yields.
(def (execute-decoupled-step-stream! (ch : decoupled-sse-channel)
                                     (max-steps : :fixnum)
                                     (acquire-step-slice! : :procedure)
                                     (emit-chunk-off-lock! : :procedure)
                                     (tail-payload-fn : :procedure)) => :fixnum
  (unless (fx>= max-steps 0)
    (error "execute-decoupled-step-stream!: negative max-steps" max-steps))
  (let ((final-step 0))
    (unwind-protect
      (let lp ((step 0))
        (set! final-step step)
        (if (fx>= step max-steps)
          step
          (let-values (((continue? should-yield? delta) (acquire-step-slice! ch step)))
            ;; Strictly OFF lock: flush newly enqueued chunks to network socket.
            (decoupled-sse-drain-pending! ch emit-chunk-off-lock! #f)
            (when should-yield?
              (host-thread-yield!))
            (let* ((progressed? (fx> delta 0))
                   (next-step   (fx+ step (if progressed? delta 0))))
              (set! final-step next-step)
              ;; Enforce strict forward progress so zero-delta continue? cannot livelock.
              (if (and continue? progressed? (fx< next-step max-steps))
                (lp next-step)
                next-step)))))
      (begin
        (decoupled-sse-finish! ch (tail-payload-fn final-step))
        (decoupled-sse-drain-pending! ch emit-chunk-off-lock! #f)))
    final-step))

;; ============================================================================
;; 4. Yuanxu Feature Exports & Refinement
;; ============================================================================

(def DecisionStreamExports
  (.o (feature := 'decision-stream)
      (implementation := 'decoupled-lockfree-decision-stream)
      (library := 'tao3k/kontinuum/server/http-plane/features/decision-stream/interface)
      (base-profile := ModelArchitectureProfileBase.)
      (qwen-profile := QwenArchitectureProfile.)
      (gemma-profile := GemmaArchitectureProfile.)
      (llama-profile := LlamaArchitectureProfile.)
      (policy := DecisionStreamPolicyBase.)
      (register-profile! := register-model-architecture-profile!)
      (resolve-profile := resolve-model-architecture-profile)
      (make-channel := create-decoupled-sse-channel)
      (enqueue-chunk! := decoupled-sse-enqueue-chunk!)
      (finish-channel! := decoupled-sse-finish!)
      (drain-pending! := decoupled-sse-drain-pending!)
      (wait-next! := decoupled-sse-wait-next!)
      (channel-stats := decoupled-sse-channel-stats)
      (execute-step-stream! := execute-decoupled-step-stream!)))

(def (EnableDecisionStream (inherited :~ object?))
  (.o (:: self inherited)
      (decision-stream := DecisionStreamExports)))

(def %decision-stream-objects-sealed?
  (begin
    (for-each force-object
              (list ModelArchitectureProfileBase.
                    QwenArchitectureProfile.
                    GemmaArchitectureProfile.
                    LlamaArchitectureProfile.
                    DecisionStreamPolicyBase.
                    DecisionStreamExports))
    #t))

(def (decision-stream-objects-sealed?) => :boolean
  %decision-stream-objects-sealed?)
