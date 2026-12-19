;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Concurrency
;;; Feature:   ActorZeroAllocProtocol
;;;
;;; Native Gerbil runtime Zero-Allocation Supervised `:std/actor` Pool Runtime
;;; (`formal contract`, `formal contract`):
;;;   - Shard-persistent tail-resumptive effect handler & O(1) lexical capability
;;;     installed once per shard Actor epoch.
;;;   - Zero-capture uncontended admission, Release-Before-Reply linearizability,
;;;     retiring-shard envelope forwarding, `one-for-one` / `rest-for-one` sliding
;;;     restart-intensity supervision, and pipelined zero-hop `actor-call-async`
;;;     scatter-gather.
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw mutex ops.

(import :std/actor
        :std/control
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :gerbil/runtime/util
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        "./actor-types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-current host-thread-make host-thread-start!))

(export
  (import: :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan)
  (struct-out adaptive-actor-shard)
  (struct-out adaptive-actor-supervisor)
  (struct-out adaptive-actor-future)
  start-adaptive-actor-supervisor!
  stop-adaptive-actor-supervisor!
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
  adaptive-actor-supervisor-stats
  adaptive-actor-reconfigure-from-hardware!
  adaptive-actor-reconfigure-from-metrics!
  adaptive-actor-dispatch-call!
  adaptive-actor-dispatch-call-async!
  adaptive-actor-dispatch-batch!
  adaptive-actor-future-ready?
  adaptive-actor-future-await!
  adaptive-actor-future-cancel!
  adaptive-actor-dispatch-task!
  adaptive-actor-dispatch-cast!
  adaptive-actor-trigger-shard-fault!
  fx-actor-reduce
  fx-actor-backpressure
  fx-actor-rpc
  fx-actor-telemetry
  current-actor-reduce-capability
  with-adaptive-actor-effects
  with-adaptive-actor-backpressure-handler
  actor-reduce-step!
  actor-reduce-cap-step!
  adaptive-actor-nursery-fanout! adaptive-actor-supervisor-fault-count reset-adaptive-actor-supervisor-fault-count!)

(def *adaptive-actor-supervisor-fault-count* (make-atomic-fxbox 0))
(def (adaptive-actor-supervisor-fault-count) => :fixnum (atomic-fxbox-ref *adaptive-actor-supervisor-fault-count* (memory-order acquire)))
(def (reset-adaptive-actor-supervisor-fault-count!) => :void (atomic-fxbox-set! *adaptive-actor-supervisor-fault-count* 0 (memory-order release)) (void))
(def (%adaptive-actor-supervisor-record-fault! _e) (atomic-fxbox-fetch-add! *adaptive-actor-supervisor-fault-count* 1 (memory-order relaxed)) (void))

(def (%now-ms) => :fixnum
  (:- (##flonum->fixnum (##flfloor (##fl* (host-clock-now-s) 1000.0))) :fixnum))

(def (%spawn-in-tgroup name (thunk : :procedure) tgroup)
  (let ((th (host-thread-make thunk name tgroup)))
    (host-thread-start! th)
    th))

;; ============================================================================
;; 1. Persistent Shard Actor Loops, Retiring Envelope Forwarding & Restart Tree
;; ============================================================================

(def (%run-shard-call-fast! (sup :- adaptive-actor-supervisor)
                            (sh :- adaptive-actor-shard)
                            (idx : :fixnum)
                            (epoch : :fixnum)
                            (m :- actor-pool-msg)
                            in-reply)
  => :boolean
  (let ((q   (adaptive-actor-plan-reduction-quantum (adaptive-actor-supervisor-plan sup)))
        (ctx (&actor-pool-msg-ctx m))
        (fn  (&actor-pool-msg-thunk m)))
    (set! (&adaptive-actor-shard-budget-slot sh) q)
    (with-catch
      (lambda (ex)
        (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup fault-replies-slot)
        (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 3 1)
        (%msg-release-and-reply-once! m (make-actor-fault-reply idx epoch ex) in-reply)
        (%supervisor-handle-shard-fault! sup idx ex)
        #t)
      (lambda ()
        (let* ((res (if (pair? ctx)
                      (with-actor-context ctx fn)
                      (fn)))
               (n   (##fx+ (&adaptive-actor-shard-calls-ok-slot sh) 1)))
          (set! (&adaptive-actor-shard-calls-ok-slot sh) n)
          (when (##fx= (##fxand n 255) 0)
            (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 0 256))
          (%msg-release-and-reply-once! m (%wrap-ok-reply res) in-reply)
          #f)))))

(def (%run-isolated-task-work! (sup :- adaptive-actor-supervisor)
                               (idx : :fixnum)
                               (epoch : :fixnum)
                               (m :- actor-pool-msg)
                               in-reply)
  => :void
  (let ((fn   (&actor-pool-msg-thunk m))
        (ctx  (&actor-pool-msg-ctx m))
        (pctx (&actor-pool-msg-pctx m)))
    (dynamic-wind
      void
      (lambda ()
        (with-catch
          (lambda (ex)
            (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup fault-replies-slot)
            (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 3 1)
            (%msg-release-and-reply-once! m (make-actor-fault-reply idx epoch ex) in-reply)
            (%supervisor-handle-shard-fault! sup idx ex))
          (lambda ()
            (let* ((exec (lambda () (with-adaptive-actor-effects sup fn context: ctx)))
                   (res  (if pctx
                           (call-with-parallel-control-context pctx exec)
                           (exec))))
              (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 1 1)
              (%msg-release-and-reply-once! m (%wrap-ok-reply res) in-reply)))))
      (lambda ()
        (let ((st (:- (struct-atomic-ref actor-pool-msg m state-slot acquire) :fixnum)))
          (when (##fx= (##fxand st %MSG-BIT-REPLIED) 0)
            (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 9 1)
            (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup fault-replies-slot)
            (%msg-release-and-reply-once! m (make-actor-fault-reply idx epoch 'continuation-escape) in-reply))))))
  (void))

(def (%forward-or-fail-envelope! (sup :- adaptive-actor-supervisor)
                                 (sh :- adaptive-actor-shard)
                                 (m :- actor-pool-msg)
                                 env
                                 reply-expected?)
  => :void
  (let ((new-peer (struct-atomic-ref adaptive-actor-shard sh peer-slot acquire)))
    (if (and (LocalActor? new-peer)
             (not (eq? (LocalActor-thread new-peer) (host-thread-current)))
             (not (adaptive-actor-supervisor-closed? sup))
             (not (adaptive-actor-supervisor-escalated? sup)))
      (with-catch
        (lambda (_ex)
          (if reply-expected?
            (%msg-release-and-reply-once! m (make-actor-fault-reply (&adaptive-actor-shard-index sh) 0 'shard-forward-failed) env)
            (%msg-release-credit-once! m)))
        (lambda ()
          (send-message!
            (Envelope source:   (Envelope-source env)
                      dest:     new-peer
                      message:  (Envelope-message env)
                      protocol: (Envelope-protocol env)
                      continue: (Envelope-continue env)
                      options:  (Envelope-options env)))))
      (if reply-expected?
        (%msg-release-and-reply-once! m (make-actor-fault-reply (&adaptive-actor-shard-index sh) 0 'shard-retired) env)
        (%msg-release-credit-once! m))))
  (void))

(def (%drain-retiring-shard! (sup :- adaptive-actor-supervisor) (sh :- adaptive-actor-shard))
  => :void
  (with-catch %adaptive-actor-supervisor-record-fault!
    (lambda ()
      (let drain ()
        (<- protocol: proto:/kontinuum-adaptive-actor-pool
            timeout: 0.02
            ((? actor-pool-msg? m)
             (let ((k (&actor-pool-msg-kind m)))
               (%forward-or-fail-envelope! sup sh m @envelope (not (eq? k 'exec-cast))))
             (drain))
            ('retire
             (drain))
            ('stop
             (--> 'stopped)
             (drain))))))
  (void))

(def (%spawn-shard-actor! (sup :- adaptive-actor-supervisor)
                          (sh :- adaptive-actor-shard)
                          (epoch : :fixnum))
  (let* ((idx   (&adaptive-actor-shard-index sh))
         (ready (make-completion 'adaptive-actor-shard-ready))
         (name  (string->symbol (string-append "adaptive-actor-shard-" (number->string idx) "-ep-" (number->string epoch))))
         (th
          (%spawn-in-tgroup
            name
            (lambda ()
              (completion-try-post! ready #t)
              (call-with-tail-capability
                (lambda (cost) (%shard-reduce-step! sup sh cost))
                (lambda (reduce-cap)
                  (call-with-continuation-mark
                    %reduce-cap-mark-key reduce-cap
                    (lambda ()
                      (with-handler
                        ((tail: (fx-actor-reduce cost)
                           (%shard-reduce-step! sup sh cost))
                         (tail: (fx-actor-telemetry slot delta)
                           (when (and (fixnum? slot) (fx>= slot 0) (fx< slot 12))
                             (telemetry-sink-record-slot!
                               default-adaptive-actor-telemetry-sink slot
                               (if (fixnum? delta) delta 1)))
                           'recorded)
                         (tail: (fx-actor-rpc peer msg proto timeo)
                           (%shard-reduce-step! sup sh 1)
                           (actor-direct-call (:- peer Peer) msg (:- proto :string)
                                                     timeout: (if (real? timeo) timeo 10.0))))
                        (let serve ()
                          (<- protocol: proto:/kontinuum-adaptive-actor-pool
                              ((? actor-pool-msg? m)
                               (let ((k (&actor-pool-msg-kind m)))
                                 (cond
                                  ((eq? k 'exec-call)
                                   (let ((faulted? (%run-shard-call-fast! sup sh idx epoch m @envelope)))
                                     (if faulted?
                                       (%drain-retiring-shard! sup sh)
                                       (serve))))
                                  ((eq? k 'exec-task)
                                   (let ((in-reply @envelope))
                                     (%spawn-in-tgroup
                                       'adaptive-actor-supervised-task
                                       (lambda ()
                                         (%run-isolated-task-work! sup idx epoch m in-reply))
                                       (&adaptive-actor-supervisor-tgroup sup)))
                                   (serve))
                                  (else
                                   (%spawn-in-tgroup
                                     'adaptive-actor-supervised-cast
                                     (lambda ()
                                       (let ((fn   (&actor-pool-msg-thunk m))
                                             (ctx  (&actor-pool-msg-ctx m))
                                             (pctx (&actor-pool-msg-pctx m)))
                                         (dynamic-wind
                                           void
                                           (lambda ()
                                             (with-catch
                                               (lambda (ex) (%supervisor-handle-shard-fault! sup idx ex))
                                               (lambda ()
                                                 (let ((exec (lambda () (with-adaptive-actor-effects sup fn context: ctx))))
                                                   (if pctx
                                                     (call-with-parallel-control-context pctx exec)
                                                     (exec))))))
                                           (lambda () (%msg-release-credit-once! m)))))
                                     (&adaptive-actor-supervisor-tgroup sup))
                                   (serve)))))
                              ('retire
                               (%drain-retiring-shard! sup sh))
                              ('stop
                               (--> 'stopped))))))))))
            (&adaptive-actor-supervisor-tgroup sup))))
    (completion-wait! ready)
    (let ((peer (LocalActor th)))
      (struct-atomic-set! adaptive-actor-shard sh peer-slot peer release)
      peer)))

(def (%restart-shard-indices! (sup :- adaptive-actor-supervisor) (indices : :list)) => :void
  (let ((sv (&adaptive-actor-supervisor-shards-vec sup)))
    (for-each
      (lambda (i)
        (when (and (fx>= i 0) (fx< i (vector-length sv)))
          (let* ((sh       (vector-ref sv i))
                 (old-peer (struct-atomic-ref adaptive-actor-shard sh peer-slot acquire))
                 (new-ep   (fx+ (%struct-fx-add! adaptive-actor-shard sh epoch-slot 1) 1)))
            (%spawn-shard-actor! sup sh new-ep)
            (when (LocalActor? old-peer)
              (with-catch
                (lambda (_e) (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 14 1))
                (lambda () (-> old-peer 'retire proto:/kontinuum-adaptive-actor-pool)))))))
      indices))
  (void))

;; Lock-free CAS sliding-window restart budget (`formal contract`, zero mutexes).
(def (%supervisor-handle-shard-fault! (sup :- adaptive-actor-supervisor)
                                      (shard-idx : :fixnum)
                                      _reason)
  => :symbol
  (let* ((max-r  (&adaptive-actor-supervisor-max-restarts sup))
         (win-ms (&adaptive-actor-supervisor-restart-window-ms sup))
         (decision
          (let cas-lp ()
            (if (or (adaptive-actor-supervisor-closed? sup)
                    (adaptive-actor-supervisor-escalated? sup))
              'escalated
              (let* ((now-ms (%now-ms))
                     (cutoff (fx- now-ms win-ms))
                     (cur    (:- (struct-atomic-ref adaptive-actor-supervisor sup restart-hist-slot acquire) :list))
                     (active (filter (lambda (ts) (fx>= ts cutoff)) cur)))
                (if (fx< (length active) max-r)
                  (let ((prev (struct-atomic-cas! adaptive-actor-supervisor sup restart-hist-slot
                                                  cur (cons now-ms active) acquire-release)))
                    (if (eq? prev cur) 'restart (cas-lp)))
                  (let ((prev (struct-atomic-cas! adaptive-actor-supervisor sup restart-hist-slot
                                                  cur active acquire-release)))
                    (if (eq? prev cur)
                      (begin
                        (when (fx= (:- (struct-atomic-cas! adaptive-actor-supervisor sup escalated-slot
                                                           0 1 acquire-release) :fixnum) 0)
                          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 5 1))
                        'escalated)
                      (cas-lp)))))))))
    (if (eq? decision 'restart)
      (let* ((strat (&adaptive-actor-supervisor-strategy sup))
             (nsh   (&adaptive-actor-supervisor-max-shards sup))
             (idxs  (if (eq? strat 'rest-for-one)
                      (let lp ((k shard-idx) (acc '()))
                        (if (fx>= k nsh) (reverse acc) (lp (fx+ k 1) (cons k acc))))
                      (list shard-idx))))
        (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup restarts-total-slot)
        (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 4 1)
        (%restart-shard-indices! sup idxs)
        'restarted)
      'escalated)))

;; ============================================================================
;; 2. Public Lifecycle, Live Hardware Rescaling & Wait-Free Stats API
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
         (q      (adaptive-actor-plan-reduction-quantum plan))
         (strat  (adaptive-actor-plan-strategy plan))
         (max-r  (fxmax 1 (or max-r-opt (:- (.@ pol max-restarts) :fixnum))))
         (win-ms (fxmax 10 (or win-opt (:- (.@ pol restart-window-ms) :fixnum))))
         (tg     (make-detached-thread-group 'adaptive-actor-supervisor))
         (sv     (make-vector nsh #f))
         (sup    (make-adaptive-actor-supervisor
                   pol tg sv nsh plan 0 0 0 0 0 0 0 '() strat max-r win-ms)))
    (do ((i 0 (fx+ i 1))) ((fx>= i nsh))
      (let ((sh (make-adaptive-actor-shard i #f 0 0 1 q 0 0 0 0 0 0 0 0 0 0)))
        (vector-set! sv i sh)
        (%spawn-shard-actor! sup sh 1)))
    sup))

(def (adaptive-actor-reconfigure-from-metrics!
       (sup : adaptive-actor-supervisor)
       (pcores : :fixnum)
       (ecores : :fixnum)
       (avail-mib : :fixnum)
       (cache-kb : :fixnum)
       (pressure-level : :fixnum)
       overload-policy: (ov-opt :? :symbol := #f))
  => adaptive-actor-plan
  ;; Wait-free CAS loop guarantees strictly monotonic `plan.gen` under concurrent rescaling.
  (let cas-lp ()
    (let* ((old      (adaptive-actor-supervisor-plan sup))
           (raw-plan (compute-adaptive-actor-plan
                       pcores ecores avail-mib cache-kb pressure-level
                       gen: (fx+ (adaptive-actor-plan-gen old) 1)
                       policy: (&adaptive-actor-supervisor-policy sup)
                       tier: (adaptive-actor-plan-scheduler-tier old)
                       strategy: (&adaptive-actor-supervisor-strategy sup)
                       overload: (or ov-opt (adaptive-actor-plan-overload-policy old))))
           (clamped-sh (fxmin (&adaptive-actor-supervisor-max-shards sup)
                              (adaptive-actor-plan-shard-count raw-plan)))
           (new-plan (make-adaptive-actor-plan
                       (adaptive-actor-plan-gen raw-plan) (adaptive-actor-plan-pcores raw-plan)
                       (adaptive-actor-plan-ecores raw-plan) (adaptive-actor-plan-avail-mib raw-plan)
                       (adaptive-actor-plan-cache-kb raw-plan) (adaptive-actor-plan-pressure-level raw-plan)
                       (adaptive-actor-plan-active-cores raw-plan) clamped-sh
                       (adaptive-actor-plan-mailbox-capacity raw-plan)
                       (fx* clamped-sh (adaptive-actor-plan-mailbox-capacity raw-plan))
                       (adaptive-actor-plan-reduction-quantum raw-plan) (adaptive-actor-plan-wave-size raw-plan)
                       (adaptive-actor-plan-scheduler-tier raw-plan) (adaptive-actor-plan-overload-policy raw-plan)
                       (adaptive-actor-plan-strategy raw-plan)))
           (prev (struct-atomic-cas! adaptive-actor-supervisor sup plan-slot old new-plan acquire-release)))
      (if (eq? prev old)
        (begin
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 10 1)
          new-plan)
        (cas-lp)))))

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
  (if (##fx= (:- (struct-atomic-cas! adaptive-actor-supervisor sup closed-slot 0 1 acquire-release) :fixnum) 0)
    (let ((sv (&adaptive-actor-supervisor-shards-vec sup)))
      (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length sv)))
        (let* ((sh   (vector-ref sv i))
               (peer (and sh (struct-atomic-ref adaptive-actor-shard sh peer-slot acquire))))
          (when (LocalActor? peer)
            (with-catch
              (lambda (_e) (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 14 1))
              (lambda () (actor-direct-call peer 'stop proto:/kontinuum-adaptive-actor-pool timeout: 2.0))))))
      #t)
    #f))

(def (adaptive-actor-supervisor-stats (sup : adaptive-actor-supervisor)) => :list
  (let* ((plan (adaptive-actor-supervisor-plan sup))
         (sv   (&adaptive-actor-supervisor-shards-vec sup))
         (nsh  (vector-length sv))
         (epochs
          (let lp ((i 0) (acc '()))
            (if (fx>= i nsh)
              (reverse acc)
              (lp (fx+ i 1)
                  (cons (adaptive-actor-shard-epoch (vector-ref sv i)) acc)))))
         (calls-ok
          (let lp ((i 0) (acc 0))
            (if (fx>= i nsh)
              acc
              (lp (fx+ i 1)
                  (fx+ acc (&adaptive-actor-shard-calls-ok-slot (vector-ref sv i))))))))
    `((protocol . ,proto:/kontinuum-adaptive-actor-pool)
      (closed? . ,(adaptive-actor-supervisor-closed? sup))
      (escalated? . ,(adaptive-actor-supervisor-escalated? sup))
      (strategy . ,(&adaptive-actor-supervisor-strategy sup))
      (max-shards-allocated . ,(&adaptive-actor-supervisor-max-shards sup))
      (inflight . ,(adaptive-actor-supervisor-inflight sup))
      (max-inflight-observed . ,(adaptive-actor-supervisor-max-inflight sup))
      (calls-ok-total . ,calls-ok)
      (restarts-total . ,(adaptive-actor-supervisor-restarts-total sup))
      (fault-replies . ,(adaptive-actor-supervisor-fault-replies sup))
      (shed-total . ,(adaptive-actor-supervisor-shed-total sup))
      (reroutes-total . ,(adaptive-actor-supervisor-reroutes-total sup))
      (yields-total . ,(adaptive-actor-supervisor-yields-total sup))
      (shard-epochs . ,epochs)
      (plan . ,(adaptive-actor-plan->alist plan))
      (telemetry . ,(adaptive-actor-telemetry-snapshot)))))

;; ============================================================================
;; 3. Zero-Capture Admission, Direct Sync/Async Dispatch & Pipelined Batching
;; ============================================================================

(def (%reserve-shard-backpressure-slow! (sup :- adaptive-actor-supervisor)
                                        (first-idx : :fixnum)
                                        (cap : :fixnum))
  (with-adaptive-actor-backpressure-handler
    sup
    (lambda ()
      (let ((sv (&adaptive-actor-supervisor-shards-vec sup)))
        (let lp ((idx first-idx) (attempts 0))
          (let ((sh (##vector-ref sv idx)))
            (if (%shard-try-reserve-slot! sh cap)
              sh
              (let* ((d   (adaptive-actor-shard-depth sh))
                     (act (perform fx-actor-backpressure idx d cap attempts)))
                (if (pair? act)
                  (lp (cdr act) (fx+ attempts 1))
                  act)))))))))

(def (%reserve-shard-fast! (sup :- adaptive-actor-supervisor))
  (let* ((plan (adaptive-actor-supervisor-plan sup))
         (cap  (adaptive-actor-plan-mailbox-capacity plan)))
    (cond
     ((adaptive-actor-supervisor-closed? sup)
      (make-actor-backpressure-shed 'supervisor-closed -1 0 cap))
     ((adaptive-actor-supervisor-escalated? sup)
      (%struct-fx-inc-relaxed! adaptive-actor-supervisor sup shed-total-slot)
      (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 7 1)
      (make-actor-backpressure-shed 'escalated -1 0 cap))
     (else
      (let* ((nsh (##fxmin (&adaptive-actor-supervisor-max-shards sup)
                           (adaptive-actor-plan-shard-count plan)))
             (idx (%pick-least-loaded-shard sup nsh))
             (sh  (##vector-ref (&adaptive-actor-supervisor-shards-vec sup) idx)))
        (if (%shard-try-reserve-slot! sh cap)
          sh
          (%reserve-shard-backpressure-slow! sup idx cap)))))))

(def (%dispatch-sync-kind! (sup :- adaptive-actor-supervisor)
                           (kind : :symbol)
                           (thunk : :procedure)
                           (timeo : :real)
                           (ctx-bindings : :list))
  (let ((reserved (%reserve-shard-fast! sup)))
    (if (actor-backpressure-shed? reserved)
      reserved
      (let* ((sh   (:- reserved adaptive-actor-shard))
             (peer (struct-atomic-ref adaptive-actor-shard sh peer-slot acquire))
             (pctx (if (eq? kind 'exec-call) #f (capture-parallel-control-context)))
             (m    (make-actor-pool-msg kind thunk sh ctx-bindings pctx 0)))
        (if (not (LocalActor? peer))
          (begin
            (%msg-release-credit-once! m)
            (make-actor-fault-reply (&adaptive-actor-shard-index sh)
                                    (adaptive-actor-shard-epoch sh)
                                    'shard-peer-unavailable))
          (with-catch
            (lambda (ex)
              (%msg-release-credit-once! m)
              (make-actor-fault-reply (&adaptive-actor-shard-index sh)
                                      (adaptive-actor-shard-epoch sh)
                                      ex))
            (lambda ()
              (%unwrap-ok-reply
                (actor-direct-call peer m proto:/kontinuum-adaptive-actor-pool timeout: timeo)))))))))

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

(def (adaptive-actor-dispatch-call-async! (sup : adaptive-actor-supervisor)
                                          (thunk : :procedure)
                                          timeout: (timeo : :real := 30.0)
                                          context: (ctx-bindings : :list := '()))
  => adaptive-actor-future
  (let ((reserved (%reserve-shard-fast! sup)))
    (if (actor-backpressure-shed? reserved)
      (make-adaptive-actor-future #f reserved #f sup)
      (let* ((sh   (:- reserved adaptive-actor-shard))
             (peer (struct-atomic-ref adaptive-actor-shard sh peer-slot acquire))
             (m    (make-actor-pool-msg 'exec-call thunk sh ctx-bindings #f 0)))
        (if (not (LocalActor? peer))
          (begin
            (%msg-release-credit-once! m)
            (make-adaptive-actor-future
              #f
              (make-actor-fault-reply (&adaptive-actor-shard-index sh)
                                      (adaptive-actor-shard-epoch sh)
                                      'shard-peer-unavailable)
              m sup))
          (with-catch
            (lambda (ex)
              (%msg-release-credit-once! m)
              (make-adaptive-actor-future
                #f
                (make-actor-fault-reply (&adaptive-actor-shard-index sh)
                                        (adaptive-actor-shard-epoch sh)
                                        ex)
                m sup))
            (lambda ()
              (let ((compl (actor-direct-call-async peer m proto:/kontinuum-adaptive-actor-pool timeout: timeo)))
                (make-adaptive-actor-future compl #f m sup)))))))))

(def (adaptive-actor-future-ready? (fut : adaptive-actor-future)) => :boolean
  (let ((c (&adaptive-actor-future-completion fut)))
    (if c (completion-ready? (:- c Completion)) #t)))

(def (adaptive-actor-future-cancel! (fut : adaptive-actor-future)) => :void
  (let ((c (&adaptive-actor-future-completion fut)))
    (when c (completion-try-abandon! (:- c Completion))))
  (void))

(def (adaptive-actor-future-await! (fut : adaptive-actor-future))
  (let ((c (&adaptive-actor-future-completion fut)))
    (if (not c)
      (&adaptive-actor-future-immediate fut)
      (with-catch
        (lambda (ex)
          (let ((m (&adaptive-actor-future-msg fut)))
            (completion-try-abandon! (:- c Completion))
            (when (actor-pool-msg? m) (%msg-release-credit-once! m))
            (make-actor-fault-reply
              (if (actor-pool-msg? m) (&adaptive-actor-shard-index (&actor-pool-msg-shard m)) -1)
              0 ex)))
        (lambda () (%unwrap-ok-reply (completion-wait! (:- c Completion))))))))

(def (adaptive-actor-dispatch-batch! (sup : adaptive-actor-supervisor)
                                     (thunks : :list)
                                     timeout: (timeo : :real := 30.0)
                                     context: (ctx-bindings : :list := '()))
  => :vector
  (let* ((plan (adaptive-actor-supervisor-plan sup))
         (wave-sz (fxmax 1 (adaptive-actor-plan-wave-size plan)))
         (vec (list->vector thunks))
         (n (vector-length vec))
         (out (make-vector n #f)))
    (let wave-lp ((start 0))
      (when (fx< start n)
        (let* ((end (fxmin n (fx+ start wave-sz)))
               (cnt (fx- end start))
               (futs (make-vector cnt #f)))
          (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
            (vector-set! futs i
              (adaptive-actor-dispatch-call-async!
                sup (vector-ref vec (fx+ start i)) timeout: timeo context: ctx-bindings)))
          (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
            (vector-set! out (fx+ start i) (adaptive-actor-future-await! (vector-ref futs i))))
          (wave-lp end))))
    out))

(def (adaptive-actor-dispatch-cast! (sup : adaptive-actor-supervisor)
                                    (thunk : :procedure)
                                    context: (ctx-bindings : :list := '()))
  (let ((reserved (%reserve-shard-fast! sup)))
    (if (actor-backpressure-shed? reserved)
      reserved
      (let* ((sh   (:- reserved adaptive-actor-shard))
             (peer (struct-atomic-ref adaptive-actor-shard sh peer-slot acquire))
             (pctx (capture-parallel-control-context))
             (m    (make-actor-pool-msg 'exec-cast thunk sh ctx-bindings pctx 0)))
        (if (LocalActor? peer)
          (with-catch
            (lambda (_ex) (%adaptive-actor-supervisor-record-fault! _ex)
              (%msg-release-credit-once! m)
              #f)
            (lambda ()
              (-> peer m proto:/kontinuum-adaptive-actor-pool)
              (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 2 1)
              #t))
          (begin (%msg-release-credit-once! m) #f))))))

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
  (let* ((plan (adaptive-actor-supervisor-plan sup))
         (wave-sz (fxmax 1 (adaptive-actor-plan-wave-size plan)))
         (vec (list->vector items))
         (n (vector-length vec))
         (out (make-vector n #f)))
    (let wave-lp ((start 0))
      (when (fx< start n)
        (let ((end (fxmin n (fx+ start wave-sz))))
          (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 11 1)
          (with-actor-nursery
            (lambda (nursery)
              (do ((i start (fx+ i 1))) ((fx>= i end))
                (let ((idx i) (item (vector-ref vec i)))
                  (nursery-spawn-actor/name nursery 'adaptive-actor-wave-worker
                    (lambda ()
                      (vector-set! out idx
                        (with-adaptive-actor-effects sup (lambda () (fn item)) context: ctx-bindings))))))))
          (wave-lp end))))
    out))
