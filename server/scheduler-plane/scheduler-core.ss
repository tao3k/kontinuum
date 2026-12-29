;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/scheduler-core
;;; Feature:   Modular continuous-batching GPU/CPU scheduler orchestrator
;;;            combining native `:std/sync/mutex-guard` ingress & credit-conserved
;;;            admission (`scheduler-ingress-admit.ss`), bounds-checked VSync
;;;            micro-quantum wave execution (`scheduler-wave-exec.ss`), plain
;;;            and general decode overlap (`scheduler-admission.ss`), tracked
;;;            CLOS-MOP `SchedulerCoreEngine.`, `SchedulerCoreTelemetryCollector.`,
;;;            and `SchedulerDispatchPipeline.`.
;;;
;;; Strictly ZERO `Any` / `:t` types and ZERO custom fan-out lock abstractions.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .call force-object)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/multi-choice
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/server/scheduler-plane/scheduler-admission
        :tao3k/kontinuum/server/scheduler-plane/scheduler-ingress-admit
        :tao3k/kontinuum/server/scheduler-plane/scheduler-wave-exec
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        (only-in :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
                 preempt-low-priority-reqs-on-pressure!)
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-core
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/rollback-engine
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/actor
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 create-kont-actor-scheduler
                 actor-exec-continuation-scheduler-close!)
        :tao3k/kontinuum/runtime/concurrency/staged-device-pipeline
        (only-in :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
                 superwave-dispatch-cache-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
                 spec-persistent-layer-wave-plan
                 spec-vsync-persistent-layer-plan)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export compute-idle-coalesce-target
        compute-idle-coalesce-wait-s
        scheduler-decode-step-bounds-valid?
        scheduler-estimate-wave-slice-us
        scheduler-vsync-admit-wave!
        scheduler-complete-release-waiters!
        scheduler-admit-single-req-with-credit!
        scheduler-drain-pending-on-teardown!
        scheduler-exec-cooperative-wave-batch!
        scheduler-ingress-guard-telemetry
        scheduler-wave-vsync-metrics
        scheduler-core-telemetry-snapshot
        scheduler-plan-persistent-layer-wave
        scheduler-loop!
        SchedulerCoreEngine.
        SchedulerCoreTelemetryCollector.
        SchedulerAdmissionStage.
        SchedulerWaveGuardStage.
        SchedulerSuperwavePlanStage.
        SchedulerDispatchPipeline.)

;; Single-pass zero-alloc active sweep checking cancel/timeout/fact-invalidation
;; and classifying whether the entire wave qualifies for the plain-decode lane.
;; Returns `(values any-dropped? has-fanout? has-need-pf? has-sf-wait? all-plain-dec? n-act)`.
(def (%scan-active-wave (s : server-state)
                        (active : :list)
                        (now-step-ms : :integer)
                        (moe-active? : :boolean)
                        (loop-passes : :fixnum))
  (let ((any-dropped? #f)
        (has-fanout? #f)
        (has-need-pf? #f)
        (has-sf-wait? #f)
        (all-plain-dec? (and (pair? active)
                             (not moe-active?)
                             (not (server-shutting-down?))
                             (not (self-spec-enabled?))
                             (fx<= loop-passes 1)
                             (fx<= (memory-governor-rolling-cold-layers) 0)))
        (n-act 0))
    (let chk-lp ((xs active :- :list))
      (when (pair? xs)
        (using (r (car xs) :- gen-req)
          (let ((dl r.deadline-ms))
            (if (or (req-cancelled-now? r)
                    (and dl (>= now-step-ms dl))
                    (fx> (atomic-fxbox-ref r.fact-inv-flag (memory-order acquire)) 0))
              (begin (set! any-dropped? #t) (set! all-plain-dec? #f))
              (begin
                (set! n-act (fx+ n-act 1))
                (when r.fanout (set! has-fanout? #t))
                (when (fx< r.prefill-pos r.plen) (set! has-need-pf? #t))
                (when (req-single-flight-waiting? r) (set! has-sf-wait? #t))
                (when (and all-plain-dec?
                           (not (and r.seq
                                     (fx>= r.prefill-pos r.plen)
                                     (fx< (fx+ r.plen r.decode-step -1) s.max-seq-len)
                                     (not r.contract) (not r.dfa) (not r.bitset)
                                     (null? r.repair-rules) (not r.fanout)
                                     (not r.verify-logits?)
                                     (not (req-needs-host-sampler? r))
                                     (fx= r.speculative-w 0)
                                     (fx<= r.spec-branches 1)
                                     (not (req-single-flight-waiting? r)))))
                  (set! all-plain-dec? #f))))))
        (chk-lp (cdr xs))))
    (values any-dropped? has-fanout? has-need-pf? has-sf-wait? all-plain-dec? n-act)))

(def (scheduler-loop! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((active '())
          (reclaimed-since-active? #t)
          (coalesced-this-idle? #f)
          (ds-pipe (ensure-default-dual-slot-pipeline!))
          (wave-actor-sched (create-kont-actor-scheduler 'kont-scheduler-core-wave-mux 256))
          (moe-tbl (ensure-default-moe-strata! s.model (memory-governor-budget-mb)))
          (_attach-reg (moe-strata-attach-continuation-registry! (default-continuation-registry)))
          (_attach-fib (moe-strata-attach-actor-min-epoch-probe! live-slice-actor-min-parked-epoch))
          (_init-cred  (server-credit-ensure! s))
          (moe-tick 0)
          (next-sweep-ms 0)
          (prev-regime #f)
          (regime-stable 0)
          (eos (c-kont-tok-eos-id s.tok))
          (ssm-decoupled? (fx= (c-kont-model-ssm-decoupled s.model) 1))
          (n-layers (c-kont-model-n-layers s.model))
          (vocab-size (c-kont-model-vocab-size s.model))
          (has-async-pipe? (fx> (c-kont-engine-supports-async-pipeline s.engine) 0))
          (loop-passes (c-kont-model-loop-passes s.model))
          (pf-chunk-blks (fxquotient s.prefill-chunk (fxmax 1 s.tokens-per-block))))
      (dynamic-wind
        void
        (lambda ()
          (with-continuation-registry
            (default-continuation-registry)
            (lambda ()
              (let loop ()
                (kv-disk-drain-completed-snaps!)
                (if (pair? active)
                  (begin
                    (set! reclaimed-since-active? #f)
                    (set! coalesced-this-idle? #f))
                  (when (not reclaimed-since-active?)
                    (when ssm-decoupled?
                      (c-kont-engine-reclaim-idle-gpu-mem s.engine)
                      (when s.bctx    (c-kont-batch-advise-spec-ssm-ring-idle s.bctx    s.model 0))
                      (when s.bctx-pf (c-kont-batch-advise-spec-ssm-ring-idle s.bctx-pf s.model 0)))
                    (when moe-tbl
                      (moe-strata-reclaim-idle! (:- moe-tbl moe-strata-table) s.model))
                    (set! reclaimed-since-active? #t)))
                (let* ((step-t0-s (now-s))
                       (now-step-ms (inexact->exact (floor (* step-t0-s 1000.0))))
                       (step-gpu-ms 0.0)
                       (step-pf-ms 0.0)
                       (pure-dec-wave? #f))
                  (set! active (scheduler-governor-and-preemption-tick! s active now-step-ms))
                  ;; 1. Native `:std/sync/mutex-guard` ingress wait, unwind-safe waiter
                  ;;    completion, outside-lock exclusive/VM drain & credit-conserved admission.
                  (let-values (((next-act next-sw t0-s ms-now coal?)
                                (scheduler-ingress-and-admit-step!
                                  s active next-sweep-ms step-t0-s now-step-ms
                                  coalesced-this-idle? ssm-decoupled?)))
                    (set! active next-act)
                    (set! next-sweep-ms next-sw)
                    (set! step-t0-s t0-s)
                    (set! now-step-ms ms-now)
                    (set! coalesced-this-idle? coal?))
                  ;; 2. Graceful shutdown exit once active requests and cooperative VM drain.
                  (if (and (server-shutting-down?)
                           (null? active)
                           (not (has-scheduler-wave-quantum? s))
                           (not (has-active-vm-programs? s)))
                    (begin
                      (kv-disk-drain-all-prefetches!)
                      (kv-disk-drain-all-persists!)
                      (atomic-fxbox-set! s.active-reqs 0 (memory-order release))
                      (void))
                    (begin
                      (let-values (((any-dropped? has-fanout? has-need-pf? has-sf-wait? all-plain-dec? n-act)
                                    (%scan-active-wave s active now-step-ms (and moe-tbl #t) loop-passes)))
                        (when any-dropped?
                          (let-values (((surv na hf hnp hsf) (scheduler-sweep-dropped-active! s active now-step-ms)))
                            (set! active surv) (set! n-act na)
                            (set! has-fanout? hf) (set! has-need-pf? hnp) (set! has-sf-wait? hsf)))
                        (when (fx> n-act 0)
                          (let ((wave-need (fx+ pf-chunk-blks n-act 4)))
                            (when (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) wave-need)
                              (offload-cold-kv-for-headroom! s wave-need))))
                        (drive-async-prefetches! s active)
                        (atomic-fxbox-set! s.active-reqs n-act (memory-order release))
                        (let ((handle-wave-deny!
                               (lambda (deny-reason)
                                 ;; Eliminate legacy busy-spin livelock on breaker/pressure
                                 ;; denial — proactively shed cold KV to Shadow-DRAM, preempt
                                 ;; low-priority active requests, latch drain-lock exit, then yield.
                                 (let* ((arb (default-wave-residency-arbiter))
                                        (rsn (if (symbol? deny-reason) deny-reason 'residency-pressure-critical))
                                        (vcap (.call arb last-vsync-cap-us)))
                                   (let-values (((shed-kv? preempt-lvl _force-drain?)
                                                 (wave-arbiter-denial-plan rsn n-act vcap)))
                                     (.call arb record-breaker-shed!)
                                     (when shed-kv?
                                       (offload-cold-kv-for-headroom! s (fxmax 16 n-act)))
                                     (when (and (fx> preempt-lvl 0) (pair? active) (not (server-shutting-down?)))
                                       (set! active (preempt-low-priority-reqs-on-pressure! active preempt-lvl)))
                                     (host-thread-yield!))))))
                        (if (and all-plain-dec? (fx> n-act 0))
                          ;; Zero-alloc plain-decode lane guarded by single-machine RAII
                          ;; `'primary-gen` wave borrow + VSync desktop smoothness pacer.
                          (residency-wave-guard-execute!
                            (lambda ()
                              (if (and (eq? prev-regime 'decode) (fx>= regime-stable 3))
                                (scheduler-steady-lane-record-dag-skip!)
                                (begin
                                  (sync-server-dag-regime! s 'decode)
                                  (if (eq? prev-regime 'decode)
                                    (set! regime-stable (fx+ regime-stable 1))
                                    (begin (set! prev-regime 'decode) (set! regime-stable 1)))))
                              (let-values (((next-act dc-ms)
                                            (scheduler-exec-plain-decode-wave! s ds-pipe active n-act eos)))
                                (set! active next-act)
                                (set! step-gpu-ms dc-ms)
                                (set! pure-dec-wave? #t)))
                            handle-wave-deny!)
                          ;; General continuous-batching lane (prefill, fanout, DFA/contract, spec, MoE, sliced)
                          ;; guarded by RAII `'primary-gen` wave borrow whenever active GPU work exists.
                          (let ((run-general-wave!
                                 (lambda ()
                                   (let ((just-fanned (if (and has-fanout? (not (server-shutting-down?)))
                                                        (fanout-check-leaders! s active finish-req!)
                                                        '())))
                                     (when has-sf-wait? (resolve-single-flight-waiters! s active))
                                     (let ((pf-slot-active? #f)
                                           (dec-slot-active? #f)
                                           (dec-slot-exec? #f)
                                           (stage-decode-called? #f)
                                           (moe-pinned-ev (if (and moe-tbl (pair? active))
                                                            (begin
                                                              (set! moe-tick (fx+ moe-tick 1))
                                                              (moe-strata-begin-wave!
                                                                (:- moe-tbl moe-strata-table) moe-tick))
                                                            #f))
                                           (moe-completed? #f))
                                       (dynamic-wind
                                void
                                (lambda ()
                                  (with-continuation-epoch
                                    (if moe-tbl (moe-strata-current-epoch (:- moe-tbl moe-strata-table)) 0)
                                    (lambda ()
                                      (let-values (((pf-entries pf-rows pf-fin-logits? pf-ticket act-pf)
                                                    (if has-need-pf?
                                                      (stage-coalesced-prefill-wave! s active finish-req!)
                                                      (values '() 0 #f #f active))))
                                        (set! active act-pf)
                                        (when pf-ticket
                                          (dual-slot-begin! ds-pipe 0)
                                          (dual-slot-exec! ds-pipe 0 #f)
                                          (set! pf-slot-active? #t))
                                        (when (and pf-ticket
                                                   (or (fixnum? pf-ticket)
                                                       (and pf-fin-logits? (not has-async-pipe?))))
                                          (let ((t-pf0 (now-s)))
                                            (set! active
                                                  (retire-coalesced-prefill-wave!
                                                    s pf-entries pf-rows pf-ticket active eos
                                                    finish-req! maybe-pin-radix-ttl!))
                                            (set! step-pf-ms (+ step-pf-ms (* (- (now-s) t-pf0) 1000.0))))
                                          (when pf-slot-active?
                                            (dual-slot-retire! ds-pipe 0)
                                            (set! pf-slot-active? #f))
                                          (resolve-single-flight-waiters! s active)
                                          (when has-fanout?
                                            (let ((nf (fanout-check-leaders! s active finish-req!)))
                                              (when (pair? nf) (set! just-fanned (append nf just-fanned)))))
                                          (set! pf-entries '())
                                          (set! pf-ticket #f))
                                        (let ((ordered-wave '())
                                              (wlen 0)
                                              (dec-retire-thunk #f)
                                              (dec-async-overlap? #f)
                                              (dec-submit-s 0.0))
                                          (let ((stage-decode!
                                                 (lambda ((cands :- :list))
                                                   (set! stage-decode-called? #t)
                                                   (let-values (((na ow wl rt ov sub-s sa se)
                                                                 (scheduler-stage-decode-wave!
                                                                   s ds-pipe cands active
                                                                   (and pf-ticket #t) dec-slot-active?
                                                                   n-layers vocab-size loop-passes)))
                                                     (set! active na)
                                                     (when (fx> wl 0)
                                                       (set! ordered-wave ow)
                                                       (set! wlen wl)
                                                       (set! dec-retire-thunk rt)
                                                       (set! dec-async-overlap? ov)
                                                       (set! dec-submit-s sub-s)
                                                       (set! dec-slot-active? sa)
                                                       (set! dec-slot-exec? se))))))
                                            (let ((in-pf?
                                                   (lambda (r)
                                                     (let lp ((es pf-entries :- :list))
                                                       => :boolean
                                                       (cond
                                                        ((null? es) #f)
                                                        ((eq? (vector-ref (car es) 0) r) #t)
                                                        (else (lp (cdr es)))))))
                                                  (ready '()))
                                              (for-each
                                                (lambda ((r :- gen-req))
                                                  (let ((lim (if (or r.contract r.dfa
                                                                     (req-needs-host-sampler? r)
                                                                     (fanout-req-is-leader? r))
                                                               (fx- r.plen 1)
                                                               r.plen)))
                                                    (when (and r.seq
                                                               (not (req-single-flight-waiting? r))
                                                               (not (in-pf? r))
                                                               (not (fanout-req-is-leader? r))
                                                               (not (memq r just-fanned))
                                                               (fx>= r.prefill-pos lim))
                                                      (set! ready (cons r ready)))))
                                                active)
                                              (let ((wave-regime (cond
                                                                   ((and pf-ticket (pair? ready)) 'mixed)
                                                                   (pf-ticket                     'prefill)
                                                                   ((pair? ready)                 'decode)
                                                                   (else                          #f))))
                                                (when wave-regime
                                                  (if (and (eq? prev-regime wave-regime) (fx>= regime-stable 3))
                                                    (scheduler-steady-lane-record-dag-skip!)
                                                    (begin
                                                      (sync-server-dag-regime! s wave-regime)
                                                      (if (eq? prev-regime wave-regime)
                                                        (set! regime-stable (fx+ regime-stable 1))
                                                        (begin (set! prev-regime wave-regime) (set! regime-stable 1)))))))
                                              (when (pair? ready)
                                                (dual-slot-begin! ds-pipe 1)
                                                (set! dec-slot-active? #t))
                                              (set! active
                                                    (dispatch-decode-wave!
                                                      s (reverse ready) (and pf-ticket #t)
                                                      active eos finish-req! stage-decode!))
                                              (when (and dec-slot-active? (not dec-slot-exec?))
                                                (if stage-decode-called?
                                                  (dual-slot-abort! ds-pipe 1)
                                                  (begin
                                                    (dual-slot-exec! ds-pipe 1 (and pf-ticket #t))
                                                    (dual-slot-retire! ds-pipe 1)))
                                                (set! dec-slot-active? #f))
                                              (when (and pf-ticket pf-fin-logits? dec-async-overlap?)
                                                (record-dual-slot-logits-overlap!)))
                                            (when pf-ticket
                                              (let ((t-pf0 (now-s)))
                                                (set! active
                                                      (retire-coalesced-prefill-wave!
                                                        s pf-entries pf-rows pf-ticket active eos
                                                        finish-req! maybe-pin-radix-ttl!))
                                                (set! step-pf-ms (+ step-pf-ms (* (- (now-s) t-pf0) 1000.0))))
                                              (when pf-slot-active?
                                                (dual-slot-retire! ds-pipe 0)
                                                (set! pf-slot-active? #f))
                                              (resolve-single-flight-waiters! s active)
                                              (when has-fanout?
                                                (let ((nf (fanout-check-leaders! s active finish-req!)))
                                                  (when (pair? nf) (set! just-fanned (append nf just-fanned))))))
                                            (when (and (pair? pf-entries) (not dec-retire-thunk))
                                              (let ((c-ready '()))
                                                (for-each
                                                  (lambda (e)
                                                    (let ((r (vector-ref e 0)))
                                                      (when (and (memq r active)
                                                                 (not (fanout-req-is-leader? r))
                                                                 (not (memq r just-fanned))
                                                                 (using (rr r :- gen-req)
                                                                   (and (or rr.contract rr.dfa
                                                                            (req-needs-host-sampler? rr))
                                                                        (fx>= rr.prefill-pos (fx- rr.plen 1)))))
                                                        (set! c-ready (cons r c-ready)))))
                                                  pf-entries)
                                                (when (pair? c-ready) (stage-decode! (reverse c-ready)))))
                                            (let-values (((next-act dc-ms)
                                                          (scheduler-retire-decode-wave!
                                                            s ds-pipe ordered-wave wlen
                                                            dec-retire-thunk dec-async-overlap?
                                                            (and pf-ticket #t) dec-submit-s
                                                            dec-slot-active? eos active)))
                                              (set! active next-act)
                                              (when dec-retire-thunk
                                                (set! step-gpu-ms (+ step-gpu-ms dc-ms))
                                                (set! dec-slot-active? #f)
                                                (set! dec-slot-exec? #f)))))
                                        (set! moe-completed? #t)))))
                                (lambda ()
                                  (when (and moe-tbl moe-pinned-ev)
                                    (moe-strata-end-wave!
                                      (:- moe-tbl moe-strata-table)
                                      (:- moe-pinned-ev :vector)
                                      (not moe-completed?))
                                    (set! moe-pinned-ev #f))
                                  (when pf-slot-active?
                                    (dual-slot-abort! ds-pipe 0)
                                    (set! pf-slot-active? #f))
                                  (when dec-slot-active?
                                    (dual-slot-abort! ds-pipe 1)
                                    (set! dec-slot-active? #f)
                                    (set! dec-slot-exec? #f)))))))))
                            (if (fx> n-act 0)
                              (residency-wave-guard-execute!
                                run-general-wave!
                                handle-wave-deny!)
                              (run-general-wave!)))))
                      (when (and (or (pair? active) pure-dec-wave?) (> step-gpu-ms 0.0))
                        (let* ((tot-ms (* (- (now-s) step-t0-s) 1000.0))
                               (host-us (inexact->exact (round (* (max 0.0 (- tot-ms step-gpu-ms step-pf-ms)) 1000.0)))))
                          (scheduler-steady-lane-record-host-us! host-us)
                          (when pure-dec-wave?
                            (scheduler-steady-lane-record-decode-host-us! host-us))))
                      (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))
                      (let* ((arb     (default-wave-residency-arbiter))
                             (rwg-bud (residency-wave-guard-snapshot-budget))
                             (vcap-us (residency-wave-budget-vsync-cap-us rwg-bud))
                             (gpu-us  (if (> step-gpu-ms 0.0) (inexact->exact (round (* step-gpu-ms 1000.0))) 0))
                             (plvl    (memory-governor-pressure-code))
                             (hp-flag (wave-arbiter-vsync-pressure-flag gpu-us vcap-us plvl)))
                        (.call arb observe-vsync-cap-us! vcap-us)
                        (epistemic-scheduler-tick!
                          (default-epistemic-bridge) step-gpu-ms (length active) (length s.pending-reqs))
                        (vsync-pre-wave-begin-frame!
                          (default-vsync-pre-wave-guard)
                          (if (or (pair? active) (pair? s.pending-reqs)) 1 0)
                          hp-flag))
                      (loop)))))))))
        (lambda ()
          (scheduler-drain-pending-on-teardown! s active)
          (actor-exec-continuation-scheduler-close! wave-actor-sched)
          (moe-strata-attach-actor-min-epoch-probe! #f)
          (shutdown-default-moe-strata! s.model)
          (shutdown-default-dual-slot-pipeline!))))))

;; Wait-free zero-GC cooperative wave-mux counters for `SchedulerCoreEngine.`.
(def %sched-coop-batches-b         (make-atomic-fxbox 0))
(def %sched-coop-yields-b          (make-atomic-fxbox 0))
(def %sched-coop-resumes-b         (make-atomic-fxbox 0))
(def %sched-coop-hot-before-cold-b (make-atomic-fxbox 0))

;; Run a batch of mixed cold-staging / pending-ticket / hot request wave thunks
;; inside Kontinuum's zero-GC `actor-continuation-lane` multiplexer (`~5.8 us, 0 GC`),
;; recording wait-free server telemetry and preserving canonical `0..k-1` order.
(def (scheduler-exec-cooperative-wave-batch! wave-thunks
                                             scheduler: (sched-opt #f)
                                             priority-fn: (priority-fn #f))
  => cooperative-wave-mux-receipt
  (let ((rec (run-cooperative-actor-wave-mux! wave-thunks
                                              scheduler: sched-opt
                                              priority-fn: priority-fn)))
    (atomic-fxbox-fetch-add! %sched-coop-batches-b 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! %sched-coop-yields-b
                             (cooperative-wave-mux-receipt-yields-total rec)
                             (memory-order relaxed))
    (atomic-fxbox-fetch-add! %sched-coop-resumes-b
                             (cooperative-wave-mux-receipt-resumes-total rec)
                             (memory-order relaxed))
    (atomic-fxbox-fetch-add! %sched-coop-hot-before-cold-b
                             (cooperative-wave-mux-receipt-hot-before-cold rec)
                             (memory-order relaxed))
    rec))

(def (%scheduler-coop-mux-metrics) => :object
  (let ((h (make-hash-table)))
    (hash-put! h "batches"         (atomic-fxbox-ref %sched-coop-batches-b (memory-order acquire)))
    (hash-put! h "yields"          (atomic-fxbox-ref %sched-coop-yields-b (memory-order acquire)))
    (hash-put! h "resumes"         (atomic-fxbox-ref %sched-coop-resumes-b (memory-order acquire)))
    (hash-put! h "hot_before_cold" (atomic-fxbox-ref %sched-coop-hot-before-cold-b (memory-order acquire)))
    h))

;; Wait-free snapshot combining ingress guard, VSync wave, zero-GC coop wave-mux,
;; and certified S-Tile-Lang persistent super-wave cache metrics.
(def (scheduler-core-telemetry-snapshot) => :object
  (let ((h (make-hash-table)))
    (hash-put! h "ingress_guards" (scheduler-ingress-guard-telemetry))
    (hash-put! h "wave_vsync" (scheduler-wave-vsync-metrics))
    (hash-put! h "steady_lane" (scheduler-steady-lane-metrics))
    (hash-put! h "coop_wave_mux" (%scheduler-coop-mux-metrics))
    (hash-put! h "superwave_dispatch_cache" (superwave-dispatch-cache-stats))
    h))

;; Certified S-Tile-Lang persistent decoder-layer wave planner gated by the
;; scheduler's active 120Hz VSync micro-quantum slice estimator.
(def (scheduler-plan-persistent-layer-wave (layer-arch : :symbol)
                                           dtype-or-id
                                           (wlen : :fixnum)
                                           (N : :fixnum := 128)
                                           (K : :fixnum := 256)
                                           need-dense?: (need-dense? : :boolean := #f)
                                           overlapped-pf?: (overlapped-pf? : :boolean := #f)
                                           n-layers: (n-layers : :fixnum := 32)
                                           profile: (profile #f)
                                           npu-profile: (npu-prof-opt #f))
  (let ((slice-us (scheduler-estimate-wave-slice-us wlen need-dense? overlapped-pf?)))
    (spec-vsync-persistent-layer-plan
      layer-arch dtype-or-id (fxmax 1 wlen) N K
      profile: profile
      n-layers: n-layers
      requested-slice-us: slice-us
      npu-profile: npu-prof-opt)))

;;; =========================================================================
;;; POO, Tracked CLOS-MOP, Std.Telemetry & Std.Pipelines Integration
;;; =========================================================================

(.def (SchedulerCoreEngine. self [AlgorithmEngineBase.])
  feature-name:           'scheduler-core-sync-vsync-lifecycle
  implementation-name:    'modular-native-mutex-guard-and-vsync-scheduler
  zero-ulp-exact?:        #t
  decode-bounds-valid?:   scheduler-decode-step-bounds-valid?
  estimate-wave-slice-us: scheduler-estimate-wave-slice-us
  admit-wave-vsync!:      scheduler-vsync-admit-wave!
  complete-waiters!:      scheduler-complete-release-waiters!
  admit-with-credit!:     scheduler-admit-single-req-with-credit!
  drain-teardown!:        scheduler-drain-pending-on-teardown!
  run-coop-wave-batch!:   scheduler-exec-cooperative-wave-batch!
  plan-persistent-layer:  spec-persistent-layer-wave-plan
  plan-vsync-layer-wave:  scheduler-plan-persistent-layer-wave
  superwave-cache-stats:  superwave-dispatch-cache-stats
  telemetry:              scheduler-core-telemetry-snapshot)

(defmethod/tracked (engine-contract-admissible? (eng (prototype SchedulerCoreEngine.)) ctx)
  (qualifier contract-and)
  (let* ((w-pair   (and (list? ctx) (assq 'wlen ctx)))
         (d-pair   (and (list? ctx) (assq 'need-dense ctx)))
         (p-pair   (and (list? ctx) (assq 'overlapped-pf ctx)))
         (b-pair   (and (list? ctx) (assq 'decode-bounds ctx)))
         (wlen     (if (and w-pair (fixnum? (cdr w-pair))) (cdr w-pair) 1))
         (dense?   (and d-pair (cdr d-pair) #t))
         (pf?      (and p-pair (cdr p-pair) #t))
         (slice-us (scheduler-estimate-wave-slice-us wlen dense? pf?)))
    (and (fx>= slice-us 800)
         (fx<= slice-us 1500)
         (or (not b-pair)
             (let ((bd (cdr b-pair)))
               (and (list? bd)
                    (fx= (length bd) 6)
                    (apply scheduler-decode-step-bounds-valid? bd)))))))

(defmethod/tracked (engine-capabilities (eng (prototype SchedulerCoreEngine.)))
  (qualifier policy-append)
  '(native-mutex-guard-queue-sync
    unwind-safe-sleeping-flag
    outside-lock-exclusive-and-vm-drain
    unwind-guaranteed-completion-waiters
    credit-conserved-admission-rollback
    decode-step-bounds-firewall
    unified-plain-and-general-vsync-admission
    zero-gc-cooperative-actor-wave-mux
    certified-persistent-superwave-dispatch
    abnormal-teardown-drain))

(defmethod/tracked (engine-specialize (eng (prototype SchedulerCoreEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-mutex-guard-vsync-micro-quantum-scheduler)
        (cons 'vsync-min-slice-us 800)
        (cons 'vsync-max-slice-us 1500)
        (cons 'plain-lane-vsync-gated? #t)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype SchedulerCoreEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-bounded-vsync-scheduler)
        (cons 'vsync-min-slice-us 800)
        (cons 'vsync-max-slice-us 1500)
        (cons 'plain-lane-vsync-gated? #t)
        (cons 'native-sync-convergence? #t)))

(.def (SchedulerCoreTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'scheduler-core-telemetry
  implementation-name: 'wait-free-scheduler-core-telemetry-collector
  collect:             (lambda () (scheduler-core-telemetry-snapshot)))

(define-pipeline-stage SchedulerAdmissionStage. (GuardStageMixin.)
  (feature: 'scheduler-core-admission-stage)
  (implementation: 'guard-stage-decode-bounds-and-credit-firewall)
  (stage-name: 'scheduler-core-admission)
  (guard: (ctx)
    (let ((b-pair (and (list? ctx) (assq 'decode-bounds ctx))))
      (or (not b-pair)
          (let ((bd (cdr b-pair)))
            (and (list? bd)
                 (fx= (length bd) 6)
                 (apply scheduler-decode-step-bounds-valid? bd))))))
  (step: (ctx _escape!)
    (cons (cons 'bounds-checked #t)
          (if (list? ctx) ctx '()))))

(define-pipeline-stage SchedulerWaveGuardStage. (GuardStageMixin.)
  (feature: 'scheduler-core-vsync-wave-guard-stage)
  (implementation: 'guard-stage-pareto-vsync-micro-quantum-clamp)
  (stage-name: 'scheduler-core-vsync-wave-guard)
  (guard: (ctx)
    (let* ((w-pair (and (list? ctx) (assq 'wlen ctx)))
           (wlen   (if (and w-pair (fixnum? (cdr w-pair))) (cdr w-pair) 0)))
      (fx> wlen 0)))
  (step: (ctx _escape!)
    (let* ((w-pair (and (list? ctx) (assq 'wlen ctx)))
           (d-pair (and (list? ctx) (assq 'need-dense ctx)))
           (p-pair (and (list? ctx) (assq 'overlapped-pf ctx)))
           (wlen   (if (and w-pair (fixnum? (cdr w-pair))) (cdr w-pair) 1))
           (dense? (and d-pair (cdr d-pair) #t))
           (pf?    (and p-pair (cdr p-pair) #t))
           (slice  (scheduler-estimate-wave-slice-us wlen dense? pf?)))
      (cons (cons 'vsync-slice-us slice)
            (if (list? ctx) ctx '())))))

(define-pipeline-stage SchedulerSuperwavePlanStage. (GuardStageMixin.)
  (feature: 'scheduler-core-superwave-plan-stage)
  (implementation: 'guard-stage-certified-persistent-superwave-dispatch)
  (stage-name: 'scheduler-core-superwave-plan)
  (guard: (ctx)
    (let* ((w-pair (and (list? ctx) (assq 'wlen ctx)))
           (wlen   (if (and w-pair (fixnum? (cdr w-pair))) (cdr w-pair) 0)))
      (fx> wlen 0)))
  (step: (ctx _escape!)
    (let* ((w-pair  (and (list? ctx) (assq 'wlen ctx)))
           (l-pair  (and (list? ctx) (assq 'layer-arch ctx)))
           (dt-pair (and (list? ctx) (assq 'quant-dtype ctx)))
           (d-pair  (and (list? ctx) (assq 'need-dense ctx)))
           (p-pair  (and (list? ctx) (assq 'overlapped-pf ctx)))
           (wlen    (if (and w-pair (fixnum? (cdr w-pair))) (cdr w-pair) 1))
           (larch   (if (and l-pair (symbol? (cdr l-pair))) (cdr l-pair) 'hybrid-gdn-moe))
           (qdt     (if (and dt-pair (symbol? (cdr dt-pair))) (cdr dt-pair) 'q4_0))
           (dense?  (and d-pair (cdr d-pair) #t))
           (pf?     (and p-pair (cdr p-pair) #t))
           (dec     (scheduler-plan-persistent-layer-wave
                      larch qdt wlen 128 256
                      need-dense?: dense? overlapped-pf?: pf?)))
      (cons (cons 'persistent-layer-decision dec)
            (if (list? ctx) ctx '())))))

(define-composed-pipeline SchedulerDispatchPipeline.
  (feature: 'scheduler-core-composed-dispatch)
  (implementation: 'bounds-vsync-and-superwave-guarded-scheduler-dispatch-pipeline)
  (stages: SchedulerAdmissionStage. SchedulerWaveGuardStage. SchedulerSuperwavePlanStage.))

(for-each force-object
          (list SchedulerCoreEngine.
                SchedulerCoreTelemetryCollector.))
