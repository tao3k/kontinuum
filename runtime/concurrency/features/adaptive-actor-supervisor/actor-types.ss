;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Concurrency
;;; Feature:   ActorZeroAllocProtocol
;;;
;;; Inline MOP Atomic Structs, Cache-Line Isolated Shards, Release-Before-Reply
;;; Primitives & Native `:std/control` Algebraic Effects / O(1) Capabilities
;;; (`formal contract`).
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw mutex ops.

(import :std/actor
        :std/actor/state
        :std/control
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :gerbil/runtime/thread
        :gerbil/runtime/util
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan)

(export
  (struct-out unchecked: #t adaptive-actor-shard)
  (struct-out unchecked: #t adaptive-actor-supervisor)
  (struct-out unchecked: #t actor-pool-msg)
  (struct-out unchecked: #t actor-boxed-reply)
  (struct-out unchecked: #t adaptive-actor-future)
  %MSG-BIT-RELEASED
  %MSG-BIT-REPLIED
  %MSG-BITS-DONE
  %struct-fx-add!
  %struct-fx-inc-relaxed!
  %reduce-cap-mark-key
  fx-actor-reduce
  fx-actor-backpressure
  fx-actor-rpc
  fx-actor-telemetry
  current-actor-reduce-capability
  actor-reduce-step!
  actor-reduce-cap-step!
  %shard-reduce-step!
  with-adaptive-actor-effects
  with-adaptive-actor-backpressure-handler
  %shard-try-reserve-slot!
  %msg-release-credit-once!
  %msg-release-and-reply-once!
  %wrap-ok-reply
  %unwrap-ok-reply
  %pick-least-loaded-shard
  %pick-least-loaded-other-shard
  adaptive-actor-supervisor-closed?
  adaptive-actor-supervisor-escalated?
  adaptive-actor-supervisor-plan
  adaptive-actor-supervisor-inflight
  adaptive-actor-supervisor-max-inflight
  adaptive-actor-supervisor-restarts-total
  adaptive-actor-supervisor-fault-replies
  adaptive-actor-supervisor-shed-total
  adaptive-actor-supervisor-reroutes-total
  adaptive-actor-supervisor-yields-total
  adaptive-actor-shard-depth
  adaptive-actor-shard-epoch
  make-completion-fifo-gate
  call-with-completion-fifo-gate
  with-completion-fifo-gate)

;; ============================================================================
;; 1. Inline MOP Atomic Structs (`final: #t`, 128B Cache-Line Isolated Shards)
;; ============================================================================

(defstruct adaptive-actor-shard
  ((index         :- :fixnum)
   (peer-slot     :- :t)       ;; inline atomic LocalActor
   (depth-slot    :- :fixnum)  ;; inline atomic bounded mailbox depth
   (max-depth     :- :fixnum)  ;; inline atomic per-shard high-watermark
   (epoch-slot    :- :fixnum)  ;; inline atomic monotonic restart epoch
   (budget-slot   :- :fixnum)  ;; shard-owned mutable reduction budget
   (calls-ok-slot :- :fixnum)  ;; shard-owned non-atomic completed call counter
   (pad-a         :- :fixnum)
   (pad-b         :- :fixnum)
   (pad-c         :- :fixnum)
   (pad-d         :- :fixnum)
   (pad-e         :- :fixnum)
   (pad-f         :- :fixnum)
   (pad-g         :- :fixnum)
   (pad-h         :- :fixnum)
   (pad-i         :- :fixnum))
  final: #t)

(defstruct adaptive-actor-supervisor
  ((policy              : :t)
   (tgroup              : :t)
   (shards-vec          : :vector)
   (max-shards          : :fixnum)
   (plan-slot           : :t)       ;; inline atomic immutable adaptive-actor-plan
   (restarts-total-slot :- :fixnum) ;; inline atomic cumulative shard restarts
   (fault-replies-slot  :- :fixnum) ;; inline atomic cumulative fail-fast fault replies
   (shed-total-slot     :- :fixnum) ;; inline atomic cumulative backpressure sheds
   (reroutes-total-slot :- :fixnum) ;; inline atomic cumulative backpressure reroutes
   (yields-total-slot   :- :fixnum) ;; inline atomic cumulative reduction yields
   (escalated-slot      :- :fixnum) ;; inline atomic (0=healthy, 1=escalated fail-closed)
   (closed-slot         :- :fixnum) ;; inline atomic (0=open, 1=closed)
   (restart-hist-slot   : :t)       ;; inline atomic CAS immutable fault-timestamp list (ms)
   (strategy            : :symbol)
   (max-restarts        : :fixnum)
   (restart-window-ms   : :fixnum))
  final: #t)

;; Sealed zero-closure protocol envelope with 2-bit inline atomic state word:
;;   bit 0 (#x1) = credit released (`shard.depth-slot` decremented)
;;   bit 1 (#x2) = reply published on DirectReplyPeer
(def %MSG-BIT-RELEASED 1)
(def %MSG-BIT-REPLIED  2)
(def %MSG-BITS-DONE    3)

(defstruct actor-pool-msg
  ((kind       :- :symbol)   ;; 'exec-call | 'exec-task | 'exec-cast
   (thunk      :- :procedure)
   (shard      :- adaptive-actor-shard)
   (ctx        :- :t)
   (pctx       :- :t)
   (state-slot :- :fixnum))
  final: #t)

(defstruct actor-boxed-reply
  ((value : :t))
  final: #t)

(defstruct adaptive-actor-future
  ((completion : :t)
   (immediate  : :t)
   (msg        : :t)
   (supervisor : :t))
  final: #t)

(defrule (%struct-fx-add! type obj field delta)
  (let ()
    (declare (not interrupts-enabled))
    (let lp ()
      (let ((cur (:- (struct-atomic-ref type obj field acquire) :fixnum)))
        (if (##fx= (:- (struct-atomic-cas! type obj field cur (##fx+ cur delta) acquire-release) :fixnum) cur)
          cur
          (begin
            (__cpu-relax!)
            (lp)))))))

(defrule (%struct-fx-inc-relaxed! type obj field)
  (let ()
    (declare (not interrupts-enabled))
    (let lp ()
      (let ((cur (:- (struct-atomic-ref type obj field relaxed) :fixnum)))
        (if (##fx= (:- (struct-atomic-cas! type obj field cur (##fx+ cur 1) relaxed) :fixnum) cur)
          cur
          (begin
            (__cpu-relax!)
            (lp)))))))

;; ============================================================================
;; 2. Wait-Free Public Inline Atomic Accessors
;; ============================================================================

(def (adaptive-actor-supervisor-closed? (sup : adaptive-actor-supervisor)) => :boolean
  (not (##fx= (:- (struct-atomic-ref adaptive-actor-supervisor sup closed-slot acquire) :fixnum) 0)))

(def (adaptive-actor-supervisor-escalated? (sup : adaptive-actor-supervisor)) => :boolean
  (not (##fx= (:- (struct-atomic-ref adaptive-actor-supervisor sup escalated-slot acquire) :fixnum) 0)))

(def (adaptive-actor-supervisor-plan (sup : adaptive-actor-supervisor)) => adaptive-actor-plan
  (:- (struct-atomic-ref adaptive-actor-supervisor sup plan-slot acquire) adaptive-actor-plan))

(def (adaptive-actor-supervisor-inflight (sup : adaptive-actor-supervisor)) => :fixnum
  (let* ((sv (&adaptive-actor-supervisor-shards-vec sup))
         (n  (##vector-length sv)))
    (let lp ((i 0) (acc 0))
      (if (##fx>= i n)
        acc
        (lp (##fx+ i 1)
            (##fx+ acc (:- (struct-atomic-ref adaptive-actor-shard (##vector-ref sv i) depth-slot acquire) :fixnum)))))))

(def (adaptive-actor-supervisor-max-inflight (sup : adaptive-actor-supervisor)) => :fixnum
  (let* ((sv (&adaptive-actor-supervisor-shards-vec sup))
         (n  (##vector-length sv)))
    (let lp ((i 0) (acc 0))
      (if (##fx>= i n)
        acc
        (lp (##fx+ i 1)
            (##fx+ acc (:- (struct-atomic-ref adaptive-actor-shard (##vector-ref sv i) max-depth acquire) :fixnum)))))))

(def (adaptive-actor-supervisor-restarts-total (sup : adaptive-actor-supervisor)) => :fixnum
  (:- (struct-atomic-ref adaptive-actor-supervisor sup restarts-total-slot acquire) :fixnum))

(def (adaptive-actor-supervisor-fault-replies (sup : adaptive-actor-supervisor)) => :fixnum
  (:- (struct-atomic-ref adaptive-actor-supervisor sup fault-replies-slot acquire) :fixnum))

(def (adaptive-actor-supervisor-shed-total (sup : adaptive-actor-supervisor)) => :fixnum
  (:- (struct-atomic-ref adaptive-actor-supervisor sup shed-total-slot acquire) :fixnum))

(def (adaptive-actor-supervisor-reroutes-total (sup : adaptive-actor-supervisor)) => :fixnum
  (:- (struct-atomic-ref adaptive-actor-supervisor sup reroutes-total-slot acquire) :fixnum))

(def (adaptive-actor-supervisor-yields-total (sup : adaptive-actor-supervisor)) => :fixnum
  (:- (struct-atomic-ref adaptive-actor-supervisor sup yields-total-slot acquire) :fixnum))

(def (adaptive-actor-shard-depth (sh : adaptive-actor-shard)) => :fixnum
  (:- (struct-atomic-ref adaptive-actor-shard sh depth-slot acquire) :fixnum))

(def (adaptive-actor-shard-epoch (sh : adaptive-actor-shard)) => :fixnum
  (:- (struct-atomic-ref adaptive-actor-shard sh epoch-slot acquire) :fixnum))

;; ============================================================================
;; 3. Native `:std/control` Algebraic Effects & O(1) Lexical Capabilities
;; ============================================================================

(define-effect fx-actor-reduce)
(define-effect fx-actor-backpressure)
(define-effect fx-actor-rpc)
(define-effect fx-actor-telemetry)

(def %reduce-cap-mark-key (make-continuation-mark-key 'kontinuum-actor-reduce-cap))

(def (current-actor-reduce-capability)
  (continuation-mark-set-first (current-continuation-marks) %reduce-cap-mark-key #f))

(def (actor-reduce-step! (cost : :fixnum := 1))
  (perform fx-actor-reduce cost))

(def (actor-reduce-cap-step! cap (cost : :fixnum := 1))
  (if (effect-capability? cap)
    (perform-cap cap cost)
    (perform fx-actor-reduce cost)))

(def (%shard-reduce-step! (sup :- adaptive-actor-supervisor)
                          (sh :- adaptive-actor-shard)
                          cost)
  (let* ((c (if (##fixnum? cost) (##fxmax 1 cost) 1))
         (r (##fx- (&adaptive-actor-shard-budget-slot sh) c)))
    (if (##fx<= r 0)
      (let ((q (adaptive-actor-plan-reduction-quantum (adaptive-actor-supervisor-plan sup))))
        (set! (&adaptive-actor-shard-budget-slot sh) q)
        (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup yields-total-slot)
        (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 8 1)
        (thread-yield!)
        'yielded)
      (begin
        (set! (&adaptive-actor-shard-budget-slot sh) r)
        'ok))))

(def (with-adaptive-actor-effects
       (sup : adaptive-actor-supervisor)
       (thunk : :procedure)
       quantum: (quantum-opt :? :fixnum := #f)
       context: (ctx-bindings : :list := '()))
  (let* ((plan    (adaptive-actor-supervisor-plan sup))
         (q       (fxmax 1 (or quantum-opt (adaptive-actor-plan-reduction-quantum plan))))
         (rem-box (box q))
         (body
          (lambda ()
            (with-handler
              ((tail: (fx-actor-reduce cost)
                 (let* ((c (if (##fixnum? cost) (##fxmax 1 cost) 1))
                        (r (##fx- (unbox rem-box) c)))
                   (if (##fx<= r 0)
                     (begin
                       (set-box! rem-box q)
                       (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup yields-total-slot)
                       (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 8 1)
                       (thread-yield!)
                       'yielded)
                     (begin
                       (set-box! rem-box r)
                       'ok))))
               (tail: (fx-actor-telemetry slot delta)
                 (when (and (fixnum? slot) (fx>= slot 0) (fx< slot 12))
                   (telemetry-sink-record-slot!
                     default-adaptive-actor-telemetry-sink slot
                     (if (fixnum? delta) delta 1)))
                 'recorded)
               (tail: (fx-actor-rpc peer msg proto timeo)
                 (let ((r (##fx- (unbox rem-box) 1)))
                   (if (##fx<= r 0)
                     (begin
                       (set-box! rem-box q)
                       (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup yields-total-slot)
                       (thread-yield!))
                     (set-box! rem-box r)))
                 (native-actor-direct-call (:- peer Peer) msg (:- proto :string)
                                           timeout: (if (real? timeo) timeo 10.0))))
              (thunk)))))
    (if (pair? ctx-bindings)
      (with-actor-context ctx-bindings body)
      (body))))

(def (with-adaptive-actor-backpressure-handler
       (sup : adaptive-actor-supervisor)
       (thunk : :procedure))
  (with-handler
    (((fx-actor-backpressure k shard-idx depth cap attempts)
      (let* ((plan (adaptive-actor-supervisor-plan sup))
             (pol  (adaptive-actor-plan-overload-policy plan))
             (nsh  (fxmin (&adaptive-actor-supervisor-max-shards sup)
                          (adaptive-actor-plan-shard-count plan))))
        (cond
         ((adaptive-actor-supervisor-escalated? sup)
          (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup shed-total-slot)
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
          (make-actor-backpressure-shed 'escalated shard-idx depth cap))
         ((and (eq? pol 'reroute-least-loaded) (fx< attempts 3) (fx> nsh 1))
          (let ((alt (%pick-least-loaded-other-shard sup shard-idx nsh)))
            (if alt
              (begin
                (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup reroutes-total-slot)
                (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 6 1)
                (resume k (cons 'reroute alt)))
              (begin
                (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup shed-total-slot)
                (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
                (make-actor-backpressure-shed 'mailbox-saturated shard-idx depth cap)))))
         ((and (eq? pol 'yield-and-retry) (fx< attempts 4))
          (thread-yield!)
          (resume k (cons 'retry shard-idx)))
         (else
          (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup shed-total-slot)
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
          (make-actor-backpressure-shed 'mailbox-saturated shard-idx depth cap))))))
    (thunk)))

;; ============================================================================
;; 4. Zero-Global-Bounce Per-Shard Admission & Release-Before-Reply Primitives
;; ============================================================================

(def (%shard-try-reserve-slot! (sh :- adaptive-actor-shard) (cap : :fixnum))
  => :boolean
  (let ()
    (declare (not interrupts-enabled))
    (let lp ()
      (let ((cur (:- (struct-atomic-ref adaptive-actor-shard sh depth-slot acquire) :fixnum)))
        (if (##fx>= cur cap)
          #f
          (let ((nxt (##fx+ cur 1)))
            (if (##fx= (:- (struct-atomic-cas! adaptive-actor-shard sh depth-slot cur nxt acquire-release) :fixnum) cur)
              (let ((pm (:- (struct-atomic-ref adaptive-actor-shard sh max-depth relaxed) :fixnum)))
                (when (##fx> nxt pm)
                  (struct-atomic-cas! adaptive-actor-shard sh max-depth pm nxt relaxed))
                #t)
              (begin
                (__cpu-relax!)
                (lp)))))))))

(def (%msg-release-credit-once! (m :- actor-pool-msg)) => :void
  (let ()
    (declare (not interrupts-enabled))
    (let lp ()
      (let ((cur (:- (struct-atomic-ref actor-pool-msg m state-slot acquire) :fixnum)))
        (when (##fx= (##fxand cur %MSG-BIT-RELEASED) 0)
          (if (##fx= (:- (struct-atomic-cas! actor-pool-msg m state-slot cur (##fxior cur %MSG-BIT-RELEASED) acquire-release) :fixnum) cur)
            (%struct-fx-add! adaptive-actor-shard (&actor-pool-msg-shard m) depth-slot -1)
            (begin
              (__cpu-relax!)
              (lp)))))))
  (void))

(def (%msg-release-and-reply-once! (m :- actor-pool-msg) val in-reply) => :void
  (let ((fast-prev (:- (struct-atomic-cas! actor-pool-msg m state-slot 0 %MSG-BITS-DONE acquire-release) :fixnum)))
    (if (##fx= fast-prev 0)
      (begin
        (%struct-fx-add! adaptive-actor-shard (&actor-pool-msg-shard m) depth-slot -1)
        (with-catch void (lambda () (send-reply! val in-reply))))
      (begin
        (%msg-release-credit-once! m)
        (let ((won?
               (let ()
                 (declare (not interrupts-enabled))
                 (let lp ()
                   (let ((cur (:- (struct-atomic-ref actor-pool-msg m state-slot acquire) :fixnum)))
                     (if (##fx= (##fxand cur %MSG-BIT-REPLIED) 0)
                       (if (##fx= (:- (struct-atomic-cas! actor-pool-msg m state-slot cur (##fxior cur %MSG-BIT-REPLIED) acquire-release) :fixnum) cur)
                         #t
                         (begin
                           (__cpu-relax!)
                           (lp)))
                       #f))))))
          (when won?
            (with-catch void (lambda () (send-reply! val in-reply))))))))
  (void))

(def (%wrap-ok-reply res)
  (if (or (actor-fault-reply? res)
          (actor-backpressure-shed? res)
          (actor-boxed-reply? res))
    (make-actor-boxed-reply res)
    res))

(def (%unwrap-ok-reply reply)
  (if (actor-boxed-reply? reply)
    (actor-boxed-reply-value reply)
    reply))

(def (%pick-least-loaded-shard (sup :- adaptive-actor-supervisor) (nsh : :fixnum)) => :fixnum
  (if (##fx<= nsh 1)
    0
    (let* ((st  (actor-local-state))
           (seq (##fxwrap+ (&ActorState-inbox-seq st) 1))
           (_   (set! (&ActorState-inbox-seq st) seq))
           (c   (##fxand (##fxwrap+ seq (##eq?-hash (current-thread))) #x3fffffff))
           (s-a (##fxmodulo c nsh))
           (s-b (##fxmodulo (##fx+ s-a 1 (##fxmodulo (##fxquotient c nsh) (##fxmax 1 (##fx- nsh 1)))) nsh))
           (sv  (&adaptive-actor-supervisor-shards-vec sup))
           (d-a (:- (struct-atomic-ref adaptive-actor-shard (##vector-ref sv s-a) depth-slot relaxed) :fixnum))
           (d-b (:- (struct-atomic-ref adaptive-actor-shard (##vector-ref sv s-b) depth-slot relaxed) :fixnum)))
      (if (##fx<= d-a d-b) s-a s-b))))

(def (%pick-least-loaded-other-shard (sup :- adaptive-actor-supervisor) (exclude-idx : :fixnum) (nsh : :fixnum))
  (let* ((sv  (&adaptive-actor-supervisor-shards-vec sup))
         (cap (adaptive-actor-plan-mailbox-capacity (adaptive-actor-supervisor-plan sup))))
    (let lp ((i 0) (best-i #f) (best-d cap))
      (if (fx>= i nsh)
        best-i
        (if (fx= i exclude-idx)
          (lp (fx+ i 1) best-i best-d)
          (let ((d (:- (struct-atomic-ref adaptive-actor-shard (##vector-ref sv i) depth-slot acquire) :fixnum)))
            (if (fx< d best-d)
              (lp (fx+ i 1) i d)
              (lp (fx+ i 1) best-i best-d))))))))

;; ============================================================================
;; 5. Canonical Cancellable CLH FIFO Completion Gate (Zero Mutexes, Escape-Safe)
;; ============================================================================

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
