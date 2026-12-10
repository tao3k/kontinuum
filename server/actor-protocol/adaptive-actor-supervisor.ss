;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.ActorProtocol
;;; Feature:   AdaptiveSupervisedActorProtocol
;;;
;;; Native Scheme Hardware-Adaptive Supervised `:std/actor` Pool & `:std/control`
;;; Algebraic Effect Runtime (`REQ-ASAP-2..5`):
;;;   - Supervised sharded `LocalActor` workers speaking
;;;     `proto:/tao3k/kontinuum/adaptive-actor-pool/v1` with wait-free
;;;     Power-of-Two-Choices least-loaded routing and bounded CAS mailboxes.
;;;   - `one-for-one` and `rest-for-one` restart trees bounded by a sliding
;;;     restart-intensity window (`max-restarts` / `restart-window-ms`),
;;;     fail-fast `actor-fault-reply` delivery, and fail-closed escalation.
;;;   - Native `:std/control` tail-resumptive zero-capture reduction yielding
;;;     (`fx-actor-reduce`) & telemetry (`fx-actor-telemetry`), suspending
;;;     backpressure (`fx-actor-backpressure`), SRFI-226 `with-actor-context`,
;;;     atomic exactly-once credit unwind, and cache-resident `with-actor-nursery`
;;;     zero-orphan fan-out.
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw mutex ops,
;;; eager sync-slot allocation (zero cross-core POO lazy-slot first-touch races).

(import :std/actor
        :std/control
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/mutex-guard
        :std/sync/threads
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/server/actor-protocol/adaptive-actor-plan)

(export
  (import: :tao3k/kontinuum/server/actor-protocol/adaptive-actor-plan)
  (struct-out adaptive-actor-shard)
  (struct-out adaptive-actor-supervisor)
  start-adaptive-actor-supervisor!
  stop-adaptive-actor-supervisor!
  adaptive-actor-supervisor-closed?
  adaptive-actor-supervisor-escalated?
  adaptive-actor-supervisor-plan
  adaptive-actor-supervisor-stats
  adaptive-actor-reconfigure-from-hardware!
  adaptive-actor-reconfigure-from-metrics!
  adaptive-actor-dispatch-call!
  adaptive-actor-dispatch-task!
  adaptive-actor-dispatch-cast!
  adaptive-actor-trigger-shard-fault!
  fx-actor-reduce
  fx-actor-backpressure
  fx-actor-rpc
  fx-actor-telemetry
  with-adaptive-actor-effects
  with-adaptive-actor-backpressure-handler
  actor-reduce-step!
  adaptive-actor-nursery-fanout!)

;; ============================================================================
;; 1. Sealed Supervisor & Shard Structs (`final: #t`, Eager Sync Allocation)
;; ============================================================================

(defstruct adaptive-actor-shard
  ((index   : :fixnum)
   (peer-b  : :t)   ;; atomic-box holding LocalActor
   (depth-b : :t)   ;; atomic-fxbox current bounded mailbox depth
   (epoch-b : :t))  ;; atomic-fxbox monotonic restart epoch
  final: #t)

(defstruct adaptive-actor-supervisor
  ((policy            : :t)
   (tgroup            : :t)   ;; detached thread-group for shard & task Actors
   (shards-vec        : :vector)
   (max-shards        : :fixnum)
   (plan-b            : :t)   ;; atomic-box holding immutable adaptive-actor-plan
   (cursor-b          : :t)   ;; atomic-fxbox routing cursor
   (inflight-b        : :t)   ;; atomic-fxbox pool-wide active inflight count
   (max-inflight-b    : :t)   ;; atomic-fxbox observed high-watermark
   (restarts-total-b  : :t)   ;; atomic-fxbox cumulative shard restarts
   (fault-replies-b   : :t)   ;; atomic-fxbox cumulative fail-fast fault replies
   (shed-total-b      : :t)   ;; atomic-fxbox cumulative backpressure sheds
   (reroutes-total-b  : :t)   ;; atomic-fxbox cumulative backpressure reroutes
   (yields-total-b    : :t)   ;; atomic-fxbox cumulative reduction yields
   (escalated-b       : :t)   ;; atomic-fxbox (0=healthy, 1=escalated fail-closed)
   (closed-b          : :t)   ;; atomic-fxbox (0=open, 1=closed)
   (restart-mu        : :t)   ;; mutex guarded strictly via with-owned-mutex-wait
   (restart-hist-box  : :t)   ;; box of recent fault timestamps in ms
   (strategy          : :symbol)
   (max-restarts      : :fixnum)
   (restart-window-ms : :fixnum))
  final: #t)

(def (%now-ms) => :fixnum
  (:- (##flonum->fixnum (##flfloor (##fl* (##current-time-point) 1000.0))) :fixnum))

(def (%spawn-in-tgroup name (thunk : :procedure) tgroup)
  (let ((th (make-thread thunk name tgroup)))
    (thread-start! th)
    th))

;; ============================================================================
;; 2. Native `:std/control` Algebraic Effect Protocol
;; ============================================================================

(define-effect fx-actor-reduce)
(define-effect fx-actor-backpressure)
(define-effect fx-actor-rpc)
(define-effect fx-actor-telemetry)

(def (actor-reduce-step! (cost : :fixnum := 1))
  (perform fx-actor-reduce cost))

;; Tail-Resumptive Fast Path (`tail:` -> zero prompt, zero continuation capture).
(def (with-adaptive-actor-effects
       (sup : adaptive-actor-supervisor)
       (thunk : :procedure)
       quantum: (quantum-opt :? :fixnum := #f)
       context: (ctx-bindings : :list := '()))
  (let* ((plan    (adaptive-actor-supervisor-plan sup))
         (q       (fxmax 1 (or quantum-opt (adaptive-actor-plan-reduction-quantum plan))))
         (rem-box (box q))
         (yb      (adaptive-actor-supervisor-yields-total-b sup))
         (body
          (lambda ()
            (with-handler
              ((tail: (fx-actor-reduce cost)
                 (let* ((c (if (fixnum? cost) (fxmax 1 cost) 1))
                        (r (fx- (unbox rem-box) c)))
                   (if (fx<= r 0)
                     (begin
                       (set-box! rem-box q)
                       (atomic-fxbox-fetch-add! yb 1 (memory-order relaxed))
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
                 (let ((r (fx- (unbox rem-box) 1)))
                   (if (fx<= r 0)
                     (begin
                       (set-box! rem-box q)
                       (atomic-fxbox-fetch-add! yb 1 (memory-order relaxed))
                       (thread-yield!))
                     (set-box! rem-box r)))
                 (actor-call (:- peer Peer) msg (:- proto :string)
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
             (nsh  (fxmin (adaptive-actor-supervisor-max-shards sup)
                          (adaptive-actor-plan-shard-count plan))))
        (cond
         ((adaptive-actor-supervisor-escalated? sup)
          (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-shed-total-b sup) 1 (memory-order relaxed))
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
          (make-actor-backpressure-shed 'escalated shard-idx depth cap))
         ((and (eq? pol 'reroute-least-loaded) (fx< attempts 3) (fx> nsh 1))
          (let ((alt (%pick-least-loaded-other-shard sup shard-idx nsh)))
            (if alt
              (begin
                (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-reroutes-total-b sup) 1 (memory-order relaxed))
                (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 6 1)
                (resume k (cons 'reroute alt)))
              (begin
                (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-shed-total-b sup) 1 (memory-order relaxed))
                (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
                (make-actor-backpressure-shed 'mailbox-saturated shard-idx depth cap)))))
         ((and (eq? pol 'yield-and-retry) (fx< attempts 4))
          (thread-yield!)
          (resume k (cons 'retry shard-idx)))
         (else
          (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-shed-total-b sup) 1 (memory-order relaxed))
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
          (make-actor-backpressure-shed 'mailbox-saturated shard-idx depth cap))))))
    (thunk)))

;; ============================================================================
;; 3. Wait-Free Bounded Mailbox Admission, Credit Accounting & Shard Loops
;; ============================================================================

(def (%record-max-inflight! (sup :- adaptive-actor-supervisor) (cur : :fixnum)) => :void
  (let ((mb (adaptive-actor-supervisor-max-inflight-b sup)))
    (let lp ()
      (let ((prev (atomic-fxbox-ref mb (memory-order acquire))))
        (when (fx> cur prev)
          (unless (fx= (atomic-fxbox-compare-and-swap! mb prev cur (memory-order acquire-release)) prev)
            (lp))))))
  (void))

(def (%shard-try-reserve-slot! (sup :- adaptive-actor-supervisor)
                               (sh :- adaptive-actor-shard)
                               (cap : :fixnum))
  => :boolean
  (let ((db (adaptive-actor-shard-depth-b sh)))
    (let lp ()
      (let ((cur (atomic-fxbox-ref db (memory-order acquire))))
        (if (fx>= cur cap)
          #f
          (if (fx= (atomic-fxbox-compare-and-swap! db cur (fx+ cur 1) (memory-order acquire-release)) cur)
            (let ((tot (fx+ (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-inflight-b sup) 1
                                                     (memory-order acquire-release))
                            1)))
              (%record-max-inflight! sup tot)
              #t)
            (lp)))))))

(def (%make-credit-release-once (sup :- adaptive-actor-supervisor) (sh :- adaptive-actor-shard))
  (let ((tok-b (make-atomic-fxbox 0)))
    (lambda ()
      (when (fx= (atomic-fxbox-compare-and-swap! tok-b 0 1 (memory-order acquire-release)) 0)
        (atomic-fxbox-fetch-add! (adaptive-actor-shard-depth-b sh) -1 (memory-order acquire-release))
        (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-inflight-b sup) -1 (memory-order acquire-release))))))

(def (%pick-least-loaded-shard (sup :- adaptive-actor-supervisor) (nsh : :fixnum)) => :fixnum
  (if (fx<= nsh 1)
    0
    (let* ((c   (fxand (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-cursor-b sup) 1 (memory-order relaxed))
                       #x3fffffff))
           (s-a (fxmodulo c nsh))
           (s-b (fxmodulo (fx+ s-a 1 (fxmodulo (fxquotient c nsh) (fxmax 1 (fx- nsh 1)))) nsh))
           (sv  (adaptive-actor-supervisor-shards-vec sup))
           (d-a (atomic-fxbox-ref (adaptive-actor-shard-depth-b (vector-ref sv s-a)) (memory-order acquire)))
           (d-b (atomic-fxbox-ref (adaptive-actor-shard-depth-b (vector-ref sv s-b)) (memory-order acquire))))
      (if (fx<= d-a d-b) s-a s-b))))

(def (%pick-least-loaded-other-shard (sup :- adaptive-actor-supervisor) (exclude-idx : :fixnum) (nsh : :fixnum))
  (let* ((sv  (adaptive-actor-supervisor-shards-vec sup))
         (cap (adaptive-actor-plan-mailbox-capacity (adaptive-actor-supervisor-plan sup))))
    (let lp ((i 0) (best-i #f) (best-d cap))
      (if (fx>= i nsh)
        best-i
        (if (fx= i exclude-idx)
          (lp (fx+ i 1) best-i best-d)
          (let ((d (atomic-fxbox-ref (adaptive-actor-shard-depth-b (vector-ref sv i)) (memory-order acquire))))
            (if (fx< d best-d)
              (lp (fx+ i 1) i d)
              (lp (fx+ i 1) best-i best-d))))))))

(def (%run-isolated-reply-work! (sup :- adaptive-actor-supervisor)
                                (idx : :fixnum)
                                (epoch : :fixnum)
                                (slot-ok : :fixnum)
                                (thunk : :procedure)
                                (release! : :procedure)
                                (ctx-bindings : :list)
                                in-reply)
  => :boolean
  (let* ((replied-b (make-atomic-fxbox 0))
         (faulted?  #f)
         (send-once!
          (lambda (val)
            (when (fx= (atomic-fxbox-compare-and-swap! replied-b 0 1 (memory-order acquire-release)) 0)
              (with-catch void (lambda () (send-reply! val in-reply)))))))
    (dynamic-wind
      void
      (lambda ()
        (with-catch
          (lambda (ex)
            (set! faulted? #t)
            (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-fault-replies-b sup) 1 (memory-order relaxed))
            (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 3 1)
            (send-once! (make-actor-fault-reply idx epoch ex))
            (%supervisor-handle-shard-fault! sup idx ex))
          (lambda ()
            (let ((res (with-adaptive-actor-effects sup thunk context: ctx-bindings)))
              (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink slot-ok 1)
              (send-once! (cons 'ok res))))))
      (lambda ()
        (release!)
        (when (fx= (atomic-fxbox-ref replied-b (memory-order acquire)) 0)
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 9 1)
          (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-fault-replies-b sup) 1 (memory-order relaxed))
          (send-once! (make-actor-fault-reply idx epoch 'continuation-escape)))))
    faulted?))

(def (%forward-or-fail-envelope! (sup :- adaptive-actor-supervisor)
                                 (sh :- adaptive-actor-shard)
                                 (release! : :procedure)
                                 env
                                 reply-expected?)
  => :void
  (let ((new-peer (atomic-box-ref (adaptive-actor-shard-peer-b sh) (memory-order acquire))))
    (if (and (LocalActor? new-peer)
             (not (eq? (LocalActor-thread new-peer) (current-thread)))
             (not (adaptive-actor-supervisor-closed? sup))
             (not (adaptive-actor-supervisor-escalated? sup)))
      (with-catch
        (lambda (_ex)
          (release!)
          (when reply-expected?
            (with-catch void
              (lambda ()
                (send-reply! (make-actor-fault-reply (adaptive-actor-shard-index sh) 0 'shard-forward-failed) env)))))
        (lambda ()
          (send-message!
            (Envelope source:   (Envelope-source env)
                      dest:     new-peer
                      message:  (Envelope-message env)
                      protocol: (Envelope-protocol env)
                      continue: (Envelope-continue env)
                      options:  (Envelope-options env)))))
      (begin
        (release!)
        (when reply-expected?
          (with-catch void
            (lambda ()
              (send-reply! (make-actor-fault-reply (adaptive-actor-shard-index sh) 0 'shard-retired) env)))))))
  (void))

(def (%drain-retiring-shard! (sup :- adaptive-actor-supervisor) (sh :- adaptive-actor-shard))
  => :void
  (with-catch
    (lambda (_timeout-ex) (void))
    (lambda ()
      (let drain ()
        (<- protocol: proto:/kontinuum-adaptive-actor-pool
            timeout: 0.02
            (['exec-call _thunk release! _ctx]
             (%forward-or-fail-envelope! sup sh release! @envelope #t)
             (drain))
            (['exec-task _thunk release! _ctx]
             (%forward-or-fail-envelope! sup sh release! @envelope #t)
             (drain))
            (['exec-cast _thunk release! _ctx]
             (%forward-or-fail-envelope! sup sh release! @envelope #f)
             (drain))
            (['retire]
             (drain))
            ('stop
             (--> 'stopped)
             (drain))))))
  (void))

(def (%spawn-shard-actor! (sup :- adaptive-actor-supervisor)
                          (sh :- adaptive-actor-shard)
                          (epoch : :fixnum))
  (let* ((idx   (adaptive-actor-shard-index sh))
         (ready (make-completion 'adaptive-actor-shard-ready))
         (name  (string->symbol (string-append "adaptive-actor-shard-" (number->string idx) "-ep-" (number->string epoch))))
         (th
          (%spawn-in-tgroup
            name
            (lambda ()
              (completion-try-post! ready #t)
              (let serve ()
                (<- protocol: proto:/kontinuum-adaptive-actor-pool
                    (['exec-call thunk release! ctx-bindings]
                     (let ((faulted? (%run-isolated-reply-work! sup idx epoch 0 thunk release! ctx-bindings @envelope)))
                       (if faulted?
                         (%drain-retiring-shard! sup sh)
                         (serve))))
                    (['exec-task thunk release! ctx-bindings]
                     (let ((in-reply @envelope))
                       (%spawn-in-tgroup
                         'adaptive-actor-supervised-task
                         (lambda ()
                           (%run-isolated-reply-work! sup idx epoch 1 thunk release! ctx-bindings in-reply))
                         (adaptive-actor-supervisor-tgroup sup)))
                     (serve))
                    (['exec-cast thunk release! ctx-bindings]
                     (%spawn-in-tgroup
                       'adaptive-actor-supervised-cast
                       (lambda ()
                         (dynamic-wind
                           void
                           (lambda ()
                             (with-catch
                               (lambda (ex) (%supervisor-handle-shard-fault! sup idx ex))
                               (lambda () (with-adaptive-actor-effects sup thunk context: ctx-bindings))))
                           (lambda () (release!))))
                       (adaptive-actor-supervisor-tgroup sup))
                     (serve))
                    (['retire]
                     (%drain-retiring-shard! sup sh))
                    ('stop
                     (--> 'stopped)))))
            (adaptive-actor-supervisor-tgroup sup))))
    (completion-wait! ready)
    (let ((peer (LocalActor th)))
      (atomic-box-set! (adaptive-actor-shard-peer-b sh) peer (memory-order release))
      peer)))

(def (%restart-shard-indices! (sup :- adaptive-actor-supervisor) (indices : :list)) => :void
  (let ((sv (adaptive-actor-supervisor-shards-vec sup)))
    (for-each
      (lambda (i)
        (when (and (fx>= i 0) (fx< i (vector-length sv)))
          (let* ((sh       (vector-ref sv i))
                 (old-peer (atomic-box-ref (adaptive-actor-shard-peer-b sh) (memory-order acquire)))
                 (new-ep   (fx+ (atomic-fxbox-fetch-add! (adaptive-actor-shard-epoch-b sh) 1
                                                         (memory-order acquire-release))
                                1)))
            (%spawn-shard-actor! sup sh new-ep)
            (when (LocalActor? old-peer)
              (with-catch void (lambda () (-> old-peer ['retire] proto:/kontinuum-adaptive-actor-pool)))))))
      indices))
  (void))

(def (%supervisor-handle-shard-fault! (sup :- adaptive-actor-supervisor)
                                      (shard-idx : :fixnum)
                                      _reason)
  => :symbol
  (let ((decision
         (with-owned-mutex-wait (adaptive-actor-supervisor-restart-mu sup)
           (if (or (adaptive-actor-supervisor-closed? sup)
                   (adaptive-actor-supervisor-escalated? sup))
             'escalated
             (let* ((now-ms   (%now-ms))
                    (cutoff   (fx- now-ms (adaptive-actor-supervisor-restart-window-ms sup)))
                    (hist-box (adaptive-actor-supervisor-restart-hist-box sup))
                    (active   (filter (lambda (ts) (fx>= ts cutoff)) (unbox hist-box))))
               (if (fx< (length active) (adaptive-actor-supervisor-max-restarts sup))
                 (begin
                   (set-box! hist-box (cons now-ms active))
                   'restart)
                 (begin
                   (set-box! hist-box active)
                   (atomic-fxbox-set! (adaptive-actor-supervisor-escalated-b sup) 1 (memory-order release))
                   (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 5 1)
                   'escalated)))))))
    (if (eq? decision 'restart)
      (let* ((strat (adaptive-actor-supervisor-strategy sup))
             (nsh   (adaptive-actor-supervisor-max-shards sup))
             (idxs  (if (eq? strat 'rest-for-one)
                      (let lp ((k shard-idx) (acc '()))
                        (if (fx>= k nsh) (reverse acc) (lp (fx+ k 1) (cons k acc))))
                      (list shard-idx))))
        (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-restarts-total-b sup) 1 (memory-order relaxed))
        (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 4 1)
        (%restart-shard-indices! sup idxs)
        'restarted)
      'escalated)))

;; ============================================================================
;; 4. Public Lifecycle, Live Hardware Rescaling & Dispatch API
;; ============================================================================

(def (start-adaptive-actor-supervisor!
       policy:            (pol : :t := AdaptiveActorPolicy.)
       hardware-sample:   (hw-opt :? adaptive-hardware-sample := #f)
       scheduler-tier:    (tier-opt :? :symbol := #f)
       strategy:          (strat-opt :? :symbol := #f)
       overload-policy:   (ov-opt :? :symbol := #f)
       max-restarts:      (max-r-opt :? :fixnum := #f)
       restart-window-ms: (win-opt :? :fixnum := #f))
  => adaptive-actor-supervisor
  (let* ((hw     (or hw-opt (probe-adaptive-actor-hardware)))
         (plan   (compute-adaptive-actor-plan
                   (adaptive-hardware-sample-pcores hw)
                   (adaptive-hardware-sample-ecores hw)
                   (adaptive-hardware-sample-avail-mib hw)
                   (adaptive-hardware-sample-cache-kb hw)
                   (adaptive-hardware-sample-pressure-level hw)
                   gen: 1 policy: pol tier: tier-opt strategy: strat-opt overload: ov-opt))
         (nsh    (adaptive-actor-plan-shard-count plan))
         (strat  (adaptive-actor-plan-strategy plan))
         (max-r  (fxmax 1 (or max-r-opt (:- (.@ pol max-restarts) :fixnum))))
         (win-ms (fxmax 10 (or win-opt (:- (.@ pol restart-window-ms) :fixnum))))
         (tg     (make-detached-thread-group 'adaptive-actor-supervisor))
         (sv     (make-vector nsh #f))
         (sup    (make-adaptive-actor-supervisor
                   pol tg sv nsh
                   (make-atomic-box plan)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-mutex 'adaptive-actor-restart-window)
                   (box '())
                   strat max-r win-ms)))
    (do ((i 0 (fx+ i 1))) ((fx>= i nsh))
      (let ((sh (make-adaptive-actor-shard i (make-atomic-box #f) (make-atomic-fxbox 0) (make-atomic-fxbox 1))))
        (vector-set! sv i sh)
        (%spawn-shard-actor! sup sh 1)))
    sup))

(def (adaptive-actor-supervisor-closed? (sup : adaptive-actor-supervisor)) => :boolean
  (not (fx= (atomic-fxbox-ref (adaptive-actor-supervisor-closed-b sup) (memory-order acquire)) 0)))

(def (adaptive-actor-supervisor-escalated? (sup : adaptive-actor-supervisor)) => :boolean
  (not (fx= (atomic-fxbox-ref (adaptive-actor-supervisor-escalated-b sup) (memory-order acquire)) 0)))

(def (adaptive-actor-supervisor-plan (sup : adaptive-actor-supervisor)) => adaptive-actor-plan
  (:- (atomic-box-ref (adaptive-actor-supervisor-plan-b sup) (memory-order acquire)) adaptive-actor-plan))

(def (adaptive-actor-reconfigure-from-metrics!
       (sup : adaptive-actor-supervisor)
       (pcores : :fixnum)
       (ecores : :fixnum)
       (avail-mib : :fixnum)
       (cache-kb : :fixnum)
       (pressure-level : :fixnum)
       overload-policy: (ov-opt :? :symbol := #f))
  => adaptive-actor-plan
  (let* ((old      (adaptive-actor-supervisor-plan sup))
         (raw-plan (compute-adaptive-actor-plan
                     pcores ecores avail-mib cache-kb pressure-level
                     gen: (fx+ (adaptive-actor-plan-gen old) 1)
                     policy: (adaptive-actor-supervisor-policy sup)
                     tier: (adaptive-actor-plan-scheduler-tier old)
                     strategy: (adaptive-actor-supervisor-strategy sup)
                     overload: (or ov-opt (adaptive-actor-plan-overload-policy old))))
         (clamped-sh (fxmin (adaptive-actor-supervisor-max-shards sup)
                            (adaptive-actor-plan-shard-count raw-plan)))
         (new-plan (make-adaptive-actor-plan
                     (adaptive-actor-plan-gen raw-plan)
                     (adaptive-actor-plan-pcores raw-plan)
                     (adaptive-actor-plan-ecores raw-plan)
                     (adaptive-actor-plan-avail-mib raw-plan)
                     (adaptive-actor-plan-cache-kb raw-plan)
                     (adaptive-actor-plan-pressure-level raw-plan)
                     (adaptive-actor-plan-active-cores raw-plan)
                     clamped-sh
                     (adaptive-actor-plan-mailbox-capacity raw-plan)
                     (fx* clamped-sh (adaptive-actor-plan-mailbox-capacity raw-plan))
                     (adaptive-actor-plan-reduction-quantum raw-plan)
                     (adaptive-actor-plan-wave-size raw-plan)
                     (adaptive-actor-plan-scheduler-tier raw-plan)
                     (adaptive-actor-plan-overload-policy raw-plan)
                     (adaptive-actor-plan-strategy raw-plan))))
    (atomic-box-set! (adaptive-actor-supervisor-plan-b sup) new-plan (memory-order release))
    (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 10 1)
    new-plan))

(def (adaptive-actor-reconfigure-from-hardware! (sup : adaptive-actor-supervisor)) => adaptive-actor-plan
  (let ((hw (probe-adaptive-actor-hardware)))
    (adaptive-actor-reconfigure-from-metrics!
      sup
      (adaptive-hardware-sample-pcores hw)
      (adaptive-hardware-sample-ecores hw)
      (adaptive-hardware-sample-avail-mib hw)
      (adaptive-hardware-sample-cache-kb hw)
      (adaptive-hardware-sample-pressure-level hw))))

(def (stop-adaptive-actor-supervisor! (sup : adaptive-actor-supervisor)) => :boolean
  (if (fx= (atomic-fxbox-compare-and-swap! (adaptive-actor-supervisor-closed-b sup) 0 1 (memory-order acquire-release)) 0)
    (let ((sv (adaptive-actor-supervisor-shards-vec sup)))
      (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length sv)))
        (let* ((sh   (vector-ref sv i))
               (peer (and sh (atomic-box-ref (adaptive-actor-shard-peer-b sh) (memory-order acquire)))))
          (when (LocalActor? peer)
            (with-catch void
              (lambda () (actor-call peer 'stop proto:/kontinuum-adaptive-actor-pool timeout: 2.0))))))
      #t)
    #f))

(def (adaptive-actor-supervisor-stats (sup : adaptive-actor-supervisor)) => :list
  (let* ((plan (adaptive-actor-supervisor-plan sup))
         (sv   (adaptive-actor-supervisor-shards-vec sup))
         (nsh  (vector-length sv))
         (epochs
          (let lp ((i 0) (acc '()))
            (if (fx>= i nsh)
              (reverse acc)
              (lp (fx+ i 1)
                  (cons (atomic-fxbox-ref (adaptive-actor-shard-epoch-b (vector-ref sv i)) (memory-order acquire))
                        acc))))))
    `((protocol . ,proto:/kontinuum-adaptive-actor-pool)
      (closed? . ,(adaptive-actor-supervisor-closed? sup))
      (escalated? . ,(adaptive-actor-supervisor-escalated? sup))
      (strategy . ,(adaptive-actor-supervisor-strategy sup))
      (max-shards-allocated . ,(adaptive-actor-supervisor-max-shards sup))
      (inflight . ,(atomic-fxbox-ref (adaptive-actor-supervisor-inflight-b sup) (memory-order acquire)))
      (max-inflight-observed . ,(atomic-fxbox-ref (adaptive-actor-supervisor-max-inflight-b sup) (memory-order acquire)))
      (restarts-total . ,(atomic-fxbox-ref (adaptive-actor-supervisor-restarts-total-b sup) (memory-order acquire)))
      (fault-replies . ,(atomic-fxbox-ref (adaptive-actor-supervisor-fault-replies-b sup) (memory-order acquire)))
      (shed-total . ,(atomic-fxbox-ref (adaptive-actor-supervisor-shed-total-b sup) (memory-order acquire)))
      (reroutes-total . ,(atomic-fxbox-ref (adaptive-actor-supervisor-reroutes-total-b sup) (memory-order acquire)))
      (yields-total . ,(atomic-fxbox-ref (adaptive-actor-supervisor-yields-total-b sup) (memory-order acquire)))
      (shard-epochs . ,epochs)
      (plan . ,(adaptive-actor-plan->alist plan))
      (telemetry . ,(adaptive-actor-telemetry-snapshot)))))

(def (%reserve-shard-via-backpressure! (sup :- adaptive-actor-supervisor))
  (with-adaptive-actor-backpressure-handler
    sup
    (lambda ()
      (let* ((plan (adaptive-actor-supervisor-plan sup))
             (nsh  (fxmin (adaptive-actor-supervisor-max-shards sup)
                          (adaptive-actor-plan-shard-count plan)))
             (cap  (adaptive-actor-plan-mailbox-capacity plan))
             (sv   (adaptive-actor-supervisor-shards-vec sup)))
        (cond
         ((adaptive-actor-supervisor-closed? sup)
          (make-actor-backpressure-shed 'supervisor-closed -1 0 cap))
         ((adaptive-actor-supervisor-escalated? sup)
          (atomic-fxbox-fetch-add! (adaptive-actor-supervisor-shed-total-b sup) 1 (memory-order relaxed))
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
          (make-actor-backpressure-shed 'escalated -1 0 cap))
         (else
          (let lp ((idx (%pick-least-loaded-shard sup nsh)) (attempts 0))
            (let ((sh (vector-ref sv idx)))
              (if (%shard-try-reserve-slot! sup sh cap)
                sh
                (let* ((d   (atomic-fxbox-ref (adaptive-actor-shard-depth-b sh) (memory-order acquire)))
                       (act (perform fx-actor-backpressure idx d cap attempts)))
                  (if (pair? act)
                    (lp (cdr act) (fx+ attempts 1))
                    act)))))))))))

(def (%dispatch-sync-kind! (sup :- adaptive-actor-supervisor)
                           (kind : :symbol)
                           (thunk : :procedure)
                           (timeo : :real)
                           (ctx-bindings : :list))
  (let ((reserved (%reserve-shard-via-backpressure! sup)))
    (if (actor-backpressure-shed? reserved)
      reserved
      (let* ((sh       (:- reserved adaptive-actor-shard))
             (release! (%make-credit-release-once sup sh))
             (peer     (atomic-box-ref (adaptive-actor-shard-peer-b sh) (memory-order acquire))))
        (if (not (LocalActor? peer))
          (begin
            (release!)
            (make-actor-fault-reply (adaptive-actor-shard-index sh)
                                    (atomic-fxbox-ref (adaptive-actor-shard-epoch-b sh) (memory-order acquire))
                                    'shard-peer-unavailable))
          (with-catch
            (lambda (ex)
              (release!)
              (make-actor-fault-reply (adaptive-actor-shard-index sh)
                                      (atomic-fxbox-ref (adaptive-actor-shard-epoch-b sh) (memory-order acquire))
                                      ex))
            (lambda ()
              (let ((reply (actor-call peer (list kind thunk release! ctx-bindings)
                                       proto:/kontinuum-adaptive-actor-pool
                                       timeout: timeo)))
                (if (and (pair? reply) (eq? (car reply) 'ok))
                  (cdr reply)
                  reply)))))))))

(def (adaptive-actor-dispatch-call! (sup : adaptive-actor-supervisor)
                                    (thunk : :procedure)
                                    timeout: (timeo : :real := 30.0)
                                    context: (ctx-bindings : :list := '()))
  (%dispatch-sync-kind! sup 'exec-call thunk timeo ctx-bindings))

(def (adaptive-actor-dispatch-task! (sup : adaptive-actor-supervisor)
                                    (thunk : :procedure)
                                    timeout: (timeo : :real := 30.0)
                                    context: (ctx-bindings : :list := '()))
  (%dispatch-sync-kind! sup 'exec-task thunk timeo ctx-bindings))

(def (adaptive-actor-dispatch-cast! (sup : adaptive-actor-supervisor)
                                    (thunk : :procedure)
                                    context: (ctx-bindings : :list := '()))
  (let ((reserved (%reserve-shard-via-backpressure! sup)))
    (if (actor-backpressure-shed? reserved)
      reserved
      (let* ((sh       (:- reserved adaptive-actor-shard))
             (release! (%make-credit-release-once sup sh))
             (peer     (atomic-box-ref (adaptive-actor-shard-peer-b sh) (memory-order acquire))))
        (if (LocalActor? peer)
          (begin
            (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 2 1)
            (-> peer (list 'exec-cast thunk release! ctx-bindings)
                proto:/kontinuum-adaptive-actor-pool)
            #t)
          (begin
            (release!)
            #f))))))

(def (adaptive-actor-trigger-shard-fault! (sup : adaptive-actor-supervisor)
                                          (shard-idx : :fixnum)
                                          (reason : :t := 'injected-shard-fault))
  => :symbol
  (%supervisor-handle-shard-fault! sup shard-idx reason))

(def (adaptive-actor-nursery-fanout! (sup : adaptive-actor-supervisor)
                                     (items : :list)
                                     (fn : :procedure)
                                     context: (ctx-bindings : :list := '()))
  => :vector
  (let* ((plan    (adaptive-actor-supervisor-plan sup))
         (wave-sz (fxmax 1 (adaptive-actor-plan-wave-size plan)))
         (vec     (list->vector items))
         (n       (vector-length vec))
         (out     (make-vector n #f)))
    (let wave-lp ((start 0))
      (when (fx< start n)
        (let ((end (fxmin n (fx+ start wave-sz))))
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 11 1)
          (with-actor-nursery
            (lambda (nursery)
              (do ((i start (fx+ i 1))) ((fx>= i end))
                (let ((idx i)
                      (item (vector-ref vec i)))
                  (nursery-spawn-actor/name
                    nursery
                    'adaptive-actor-wave-worker
                    (lambda ()
                      (let ((res (with-adaptive-actor-effects
                                   sup
                                   (lambda () (fn item))
                                   context: ctx-bindings)))
                        (vector-set! out idx res))))))))
          (wave-lp end))))
    out))
