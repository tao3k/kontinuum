;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Native `:std/actor` (`spawn-actor` + eager `actor-local-state`) supervisor
;;; facade for the unified 5-tier entropy-law serving convergence mesh:
;;;   - Derives coordinator and background distiller shard counts from live host
;;;     hardware telemetry (`resolve-adaptive-serving-mesh-shards`, zero hardcoded
;;;     core counts).
;;;   - Gates coordinator startup on an explicit `sup-ready` completion barrier.
;;;   - Eliminates per-turn `live-conv-turn-worker` thread spawns via a
;;;     persistent hardware-adaptive `native-actor-dispatch-pool`.
;;;   - Enforces strict 4-step Drain-Before-Stop ordering: drain dispatch pool
;;;     -> flush & stop Lane-B distillers -> stop coordinators -> close ledger
;;;     and owned child supervisors.

(import :gerbil/runtime/thread
        :std/actor
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-turn
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  proto:/kontinuum-live-convergence
  proto:/kontinuum-lane-b-distiller
  (struct-out live-convergence-supervisor)
  (struct-out live-convergence-turn-request)
  (struct-out live-convergence-turn-receipt)
  start-live-convergence-supervisor!
  stop-live-convergence-supervisor!
  live-convergence-supervisor-closed?
  live-convergence-supervisor-shard-count
  live-convergence-lane-b-shard-count
  live-convergence-supervisor-stats
  live-convergence-observe-completion-async!
  live-convergence-flush-lane-b!
  live-convergence-on-fact-mutation!
  live-convergence-on-causal-rewind!
  live-convergence-guarded-rewind!
  execute-live-convergence-turn-direct!
  serve-live-convergence-turn!
  default-live-convergence-telemetry-sink
  LiveConvergenceActorCollector.
  live-convergence-telemetry-snapshot
  reset-live-convergence-telemetry!)

;; ============================================================================
;; 1. Telemetry Collector & Snapshot
;; ============================================================================

(.def (LiveConvergenceActorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'live-convergence-actor-telemetry
  implementation-name: 'still-slab-backed-live-convergence-actor-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-live-convergence-telemetry-sink)

(force-object LiveConvergenceActorCollector.)

(def (reset-live-convergence-telemetry!) => :void
  (telemetry-sink-reset! default-live-convergence-telemetry-sink)
  (void))

(def (live-convergence-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-live-convergence-telemetry-sink idx)))
                s))))
    `((tier0-l0-hits           . ,(rd 0))
      (tier1-fastweight-hits   . ,(rd 1))
      (tier2-mcone-hits        . ,(rd 2))
      (tier3-dfa-span-turns    . ,(rd 3))
      (tier4-kbp-prog-turns    . ,(rd 4))
      (lane-b-async-enqueued   . ,(rd 5))
      (lane-b-distill-admitted . ,(rd 6))
      (lane-b-stale-rejected   . ,(rd 7))
      (dred-fact-evictions     . ,(rd 8))
      (causal-rewind-evictions . ,(rd 9))
      (refinement-ok           . ,(rd 10))
      (refinement-fail         . ,(rd 11))
      (dred-aborted-turns      . ,(rd 12))
      (shutdown-faults         . ,(rd 13)))))

;; ============================================================================
;; 2. Hardware-Adaptive Native `:std/actor` Supervisor Mesh & Dispatch Pool
;; ============================================================================

(def (start-live-convergence-supervisor! (bridge-opt #f)
                                         (span-sup-opt #f)
                                         (bitplane-fw-sup-opt #f))
  => live-convergence-supervisor
  (let-values (((nshards nlb hw) (resolve-adaptive-serving-mesh-shards)))
    (let* ((owns-br?  (not (epistemic-bridge? bridge-opt)))
           (br        (if owns-br? (epistemic-bridge-create) (:- bridge-opt epistemic-bridge)))
           (_boot     (unless (epistemic-serving-online? br)
                        (epistemic-boot-serving-plane! br 1)))
           (owns-sp?  (not (span-kernel-supervisor? span-sup-opt)))
           (sp-sup    (if owns-sp?
                        (start-span-kernel-supervisor! total-4d-vec: '(16777216 16777216 16777216 1048576))
                        (:- span-sup-opt span-kernel-supervisor)))
           (owns-wf?  (not (bitplane-fw-kernel-supervisor? bitplane-fw-sup-opt)))
           (wf-sup    (if owns-wf?
                        (start-bitplane-fw-kernel-supervisor! #f #f '(16777216 16777216 16777216 1048576))
                        (:- bitplane-fw-sup-opt bitplane-fw-kernel-supervisor)))
           (ledger    (make-lease-ledger
                        '(16777216 16777216 16777216 1048576) LeasePolicyBase. #f 'live-convergence-ledger))
           (lg-if     (cast LeaseLedgerIface ledger))
           (dpool     (make-serving-supervisor-dispatch-pool "live-conv-turn" NativeServingSupervisorPolicy. hw))
           (s-peers   (make-vector nshards #f))
           (s-ths     (make-vector nshards #f))
           (s-rdys    (make-vector nshards #f))
           (lb-peers  (make-vector nlb #f))
           (lb-ths    (make-vector nlb #f))
           (lb-rdys   (make-vector nlb #f))
           (rr-b      (make-atomic-fxbox 0))
           (lb-rr-b   (make-atomic-fxbox 0))
           (turns-b   (make-atomic-fxbox 0))
           (enq-b     (make-atomic-fxbox 0))
           (done-b    (make-atomic-fxbox 0))
           (stale-b   (make-atomic-fxbox 0))
           (admit-b   (make-atomic-fxbox 0))
           (cls-b     (make-atomic-fxbox 0))
           (sup-box   (box #f))
           (sup-ready (make-completion 'live-conv-sup-published))
           ;; Hardware-adaptive native `spawn-actor` Lane-B distillation mesh
           (spawn-lb!
            (lambda ((lid : :fixnum))
              (let* ((rdy (make-completion))
                     (th  (spawn-actor
                            (lambda ()
                              (actor-local-state)
                              (completion-post! rdy #t)
                              (let loop ()
                                (<- protocol: proto:/kontinuum-lane-b-distiller
                                  (['distill-obs reg-sym p-str o-str cmask s-wep s-pep s-rep]
                                   (let-values (((c-wep c-pep c-rep) (epistemic-bridge-epochs br)))
                                     (if (and (fx= s-wep c-wep) (fx= s-pep c-pep) (fx= s-rep c-rep))
                                       (let ((res (with-catch
                                                    (lambda (_e) (cons #f 'distill-error))
                                                    (lambda ()
                                                      (execute-bitplane-fw-distill-observation!
                                                        wf-sup reg-sym p-str o-str cmask 101 202)))))
                                         (when (and (pair? res) (car res))
                                           (atomic-fxbox-fetch-add! admit-b 1 (memory-order relaxed))
                                           (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 6 1)))
                                       (begin
                                         (atomic-fxbox-fetch-add! stale-b 1 (memory-order relaxed))
                                         (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 7 1))))
                                   (atomic-fxbox-fetch-add! done-b 1 (memory-order relaxed))
                                   (loop))
                                  (['flush]
                                   (--> `((enqueued . ,(atomic-fxbox-ref enq-b (memory-order acquire)))
                                          (processed . ,(atomic-fxbox-ref done-b (memory-order acquire)))
                                          (admitted . ,(atomic-fxbox-ref admit-b (memory-order acquire)))
                                          (stale-rejected . ,(atomic-fxbox-ref stale-b (memory-order acquire)))))
                                   (loop))
                                  (['shutdown]
                                   (--> 'lane-b-stopped)))))
                            '() (string-append "live-conv-lane-b-" (number->string lid)) #f)))
                (vector-set! lb-ths lid th)
                (vector-set! lb-peers lid (LocalActor th))
                (vector-set! lb-rdys lid rdy))))
           (_init-lb
            (let lp ((i 0))
              (when (fx< i nlb)
                (spawn-lb! i)
                (lp (fx+ i 1)))))
           (lb-th   (vector-ref lb-ths 0))
           (lb-peer (vector-ref lb-peers 0))
           ;; Hardware-adaptive native `spawn-actor` coordinator mesh with `sup-ready` barrier
           (spawn-coord!
            (lambda ((sid : :fixnum))
              (let* ((rdy (make-completion))
                     (th  (spawn-actor
                            (lambda ()
                              (actor-local-state)
                              (completion-post! rdy #t)
                              (completion-wait! sup-ready)
                              (let ((sp (:- (unbox sup-box) live-convergence-supervisor)))
                                (let loop ()
                                  (<- protocol: proto:/kontinuum-live-convergence
                                    (['serve-turn treq]
                                     (let ((env @envelope))
                                       (native-actor-dispatch-pool-submit-reply!
                                         dpool env
                                         (lambda ()
                                           (%execute-five-tier-turn!
                                             sp (:- treq live-convergence-turn-request)))
                                         on-error: (lambda (e) (cons 'error (error-message e)))
                                         closed-reply: (cons 'error "supervisor-closed")))
                                     (loop))
                                    (['fact-mutation fid valid?]
                                     (let* ((cmask (if (and (string? fid) (fx> (string-length fid) 0))
                                                     (fact-id->cone-mask (:- fid :string))
                                                     1))
                                            (_br   (epistemic-on-fact-mutation! br (:- fid :string) (and valid? #t))))
                                       (--> (cons cmask 'evicted)))
                                     (loop))
                                    (['causal-rewind]
                                     (let* ((all-mask #x000FFFFFFFFFFFFF)
                                            (_br      (epistemic-guarded-rewind! br 0 0 all-mask))
                                            (wfres    (bitplane-fw-supervisor-trigger-dred-invalidation! wf-sup all-mask)))
                                       (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 9 1)
                                       (--> wfres))
                                     (loop))
                                    (['guarded-rewind target-pos sse-flushed-pos rmask]
                                     (let* ((tp   (:- target-pos :fixnum))
                                            (sf   (:- sse-flushed-pos :fixnum))
                                            (mask (:- rmask :fixnum))
                                            (ok?  (epistemic-guarded-rewind! br tp sf mask)))
                                       (when ok?
                                         (bitplane-fw-supervisor-trigger-dred-invalidation! wf-sup mask)
                                         (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 9 1))
                                       (--> ok?))
                                     (loop))
                                    (['stats]
                                     (let-values (((wep pep rep) (epistemic-bridge-epochs br)))
                                       (--> `((turns-served       . ,(atomic-fxbox-ref turns-b (memory-order acquire)))
                                              (coordinator-shards . ,nshards)
                                              (lane-b-shards      . ,nlb)
                                              (dispatch-workers   . ,(native-actor-dispatch-pool-worker-count dpool))
                                              (lane-b-enqueued    . ,(atomic-fxbox-ref enq-b (memory-order acquire)))
                                              (lane-b-processed   . ,(atomic-fxbox-ref done-b (memory-order acquire)))
                                              (lane-b-admitted    . ,(atomic-fxbox-ref admit-b (memory-order acquire)))
                                              (lane-b-stale-rej   . ,(atomic-fxbox-ref stale-b (memory-order acquire)))
                                              (world-epoch        . ,wep)
                                              (policy-epoch       . ,pep)
                                              (rewind-epoch       . ,rep)
                                              (lease-conserved?   . ,(lease-ledger-conserved? ledger)))))
                                     (loop))
                                    (['shutdown]
                                     (atomic-fxbox-set! cls-b 1 (memory-order release))
                                     (--> 'shutdown-ok))))))
                            '() (string-append "live-conv-coordinator-" (number->string sid)) #f)))
                (vector-set! s-ths sid th)
                (vector-set! s-peers sid (LocalActor th))
                (vector-set! s-rdys sid rdy))))
           (_init-shards
            (let lp ((i 0))
              (when (fx< i nshards)
                (spawn-coord! i)
                (lp (fx+ i 1)))))
           (co-th   (vector-ref s-ths 0))
           (co-peer (vector-ref s-peers 0))
           (sup (make-live-convergence-supervisor
                  co-peer co-th s-peers s-ths rr-b lb-peer lb-th lb-peers lb-ths lb-rr-b
                  br owns-br? sp-sup owns-sp? wf-sup owns-wf?
                  ledger lg-if turns-b enq-b done-b stale-b admit-b cls-b dpool)))
      (set-box! sup-box sup)
      (completion-try-post! sup-ready #t)
      (epistemic-register-bridge-observer!
        br 'live-convergence-dred-sync
        (lambda (op mask _fact-id _wep)
          (unless (bitplane-fw-kernel-supervisor-closed? wf-sup)
            (cond
              ((eq? op 'retract)
               (bitplane-fw-supervisor-trigger-dred-invalidation! wf-sup (if (and (fixnum? mask) (fx> mask 0)) mask 1))
               (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 8 1))
              ((eq? op 'policy-bump)
               (bitplane-fw-supervisor-trigger-dred-invalidation! wf-sup #x000FFFFFFFFFFFFF)
               (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 9 1))))))
      (let wait-lb ((i 0))
        (when (fx< i nlb)
          (completion-wait! (vector-ref lb-rdys i))
          (wait-lb (fx+ i 1))))
      (let wait-lp ((i 0))
        (when (fx< i nshards)
          (completion-wait! (vector-ref s-rdys i))
          (wait-lp (fx+ i 1))))
      sup)))

(def (live-convergence-supervisor-shard-count (sup : live-convergence-supervisor)) => :fixnum
  (vector-length (live-convergence-supervisor-serve-peers sup)))

(def (live-convergence-lane-b-shard-count (sup : live-convergence-supervisor)) => :fixnum
  (vector-length (live-convergence-supervisor-lane-b-peers sup)))

(def (stop-live-convergence-supervisor! (sup : live-convergence-supervisor)) => :void
  (unless (live-convergence-supervisor-closed? sup)
    (epistemic-unregister-bridge-observer!
      (live-convergence-supervisor-bridge sup) 'live-convergence-dred-sync)
    ;; Step 1: Drain-Before-Stop on persistent turn dispatch pool FIRST
    ;; (prevents any in-flight turn from observing closed Lane-B/ledger/children).
    (let ((dpool (live-convergence-supervisor-dispatch-pool sup)))
      (when (native-actor-dispatch-pool? dpool)
        (native-actor-dispatch-pool-close! (:- dpool native-actor-dispatch-pool))))
    ;; Step 2: Flush and shut down all Lane-B background distiller shards.
    (with-catch
      (lambda (e)
        (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 13 1)
        (display (string-append "[serving-convergence] shutdown lane-b flush fault: "
                                (error-message e) "\n")
                 (host-console-error-port)))
      (lambda () (live-convergence-flush-lane-b! sup 5.0)))
    (let* ((lpeers (live-convergence-supervisor-lane-b-peers sup))
           (nl     (vector-length lpeers)))
      (let lp ((i 0))
        (when (fx< i nl)
          (with-catch
            (lambda (e)
              (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 13 1)
              (display (string-append "[serving-convergence] shutdown lane-b shard fault: "
                                      (error-message e) "\n")
                       (host-console-error-port)))
            (lambda ()
              (native-actor-direct-call (:- (vector-ref lpeers i) Peer)
                                        (list 'shutdown) proto:/kontinuum-lane-b-distiller timeout: 5.0)))
          (lp (fx+ i 1)))))
    ;; Step 3: Shut down all coordinator shards and mark supervisor closed.
    (let* ((peers (live-convergence-supervisor-serve-peers sup))
           (n     (vector-length peers)))
      (let lp ((i 0))
        (when (fx< i n)
          (with-catch
            (lambda (e)
              (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 13 1)
              (display (string-append "[serving-convergence] shutdown coordinator shard fault: "
                                      (error-message e) "\n")
                       (host-console-error-port)))
            (lambda ()
              (native-actor-direct-call (:- (vector-ref peers i) Peer)
                                        (list 'shutdown) proto:/kontinuum-live-convergence timeout: 5.0)))
          (lp (fx+ i 1)))))
    (atomic-fxbox-set! (live-convergence-supervisor-closed-box sup) 1 (memory-order release))
    ;; Step 4: Tear down lease ledger, child supervisors, and owned bridge.
    (lease-ledger-close! (live-convergence-supervisor-lease-ledger-raw sup))
    (when (live-convergence-supervisor-owns-bitplane-fw-sup? sup)
      (stop-bitplane-fw-kernel-supervisor! (live-convergence-supervisor-bitplane-fw-sup sup)))
    (when (live-convergence-supervisor-owns-span-sup? sup)
      (stop-span-kernel-supervisor! (live-convergence-supervisor-span-sup sup)))
    (when (live-convergence-supervisor-owns-bridge? sup)
      (epistemic-bridge-close! (live-convergence-supervisor-bridge sup))))
  (void))

(def (live-convergence-supervisor-stats (sup : live-convergence-supervisor)) => :list
  (:- (native-actor-direct-call (:- (live-convergence-supervisor-peer sup) Peer)
                                (list 'stats) proto:/kontinuum-live-convergence timeout: 5.0)
      :list))

(def (live-convergence-on-fact-mutation! (sup : live-convergence-supervisor)
                                         (fact-id : :string)
                                         (valid? : :boolean := #f))
  (native-actor-direct-call (:- (live-convergence-supervisor-peer sup) Peer)
                            (list 'fact-mutation fact-id valid?)
                            proto:/kontinuum-live-convergence timeout: 5.0))

(def (live-convergence-on-causal-rewind! (sup : live-convergence-supervisor))
  (native-actor-direct-call (:- (live-convergence-supervisor-peer sup) Peer)
                            (list 'causal-rewind)
                            proto:/kontinuum-live-convergence timeout: 5.0))

(def (live-convergence-guarded-rewind! (sup : live-convergence-supervisor)
                                       (target-pos : :fixnum)
                                       (sse-flushed-pos : :fixnum)
                                       (rewind-mask : :fixnum := #x000FFFFFFFFFFFFF)) => :boolean
  (and (native-actor-direct-call (:- (live-convergence-supervisor-peer sup) Peer)
                                 (list 'guarded-rewind target-pos sse-flushed-pos rewind-mask)
                                 proto:/kontinuum-live-convergence timeout: 5.0)
       #t))

(def (execute-live-convergence-turn-direct! (sup : live-convergence-supervisor)
                                            (treq : live-convergence-turn-request))
  => live-convergence-turn-receipt
  (%execute-five-tier-turn! sup treq))

(def (serve-live-convergence-turn! (sup : live-convergence-supervisor)
                                   (treq : live-convergence-turn-request)
                                   (timeout-s : :real := 15.0))
  => live-convergence-turn-receipt
  (let* ((peers (live-convergence-supervisor-serve-peers sup))
         (idx   (fxmodulo (atomic-fxbox-fetch-add!
                            (live-convergence-supervisor-rr-box sup) 1 (memory-order relaxed))
                          (vector-length peers)))
         (ans   (native-actor-direct-call (:- (vector-ref peers idx) Peer)
                                          (list 'serve-turn treq)
                                          proto:/kontinuum-live-convergence timeout: timeout-s)))
    (if (live-convergence-turn-receipt? ans)
      (:- ans live-convergence-turn-receipt)
      (error "serve-live-convergence-turn!: unexpected reply" ans))))
