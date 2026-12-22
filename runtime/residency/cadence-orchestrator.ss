;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Open Multi-Cadence Orchestrator Runtime
;;; (`runtime/residency/cadence-orchestrator.ss`, ADR-0074 ).
;;;
;;; Pure domain orchestrator (ZERO `server/` imports, ZERO hardcoded cadence count):
;;;   Composes ANY `N >= 1` autonomous `:clan/poo/object` cadence stages
;;;   (`CadenceStageProto.`) dynamically into a single `CadenceOrchestratorProto.`:
;;;     - Stages are registered/unregistered dynamically at runtime with either
;;;       periodic (`trigger-every:`) or arbitrary predicate (`should-fire?:`) rules.
;;;     - Built-in stage factories (`make-wave-meter-stage`, `make-evolution-stage`,
;;;       `make-default-cadence-orchestrator`) are ordinary composable stages —
;;;       zero privileged "3-tier" hardcoding; callers may run 1, 2, 3, 4, 5, ...
;;;       stages (e.g. federated peer gossip, thermal guard, KV offload, archival).
;;;     - Dynamically aggregates telemetry snapshots from all active stages for
;;;       `/metrics` JSON & Prometheus exposition (`overclock-telemetry.ss`).

(import (only-in :clan/poo/object .def .o .@ .call .mix force-object)
        :std/sync/atomic
        :std/sync/channel
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/protocols/objects CadenceStageProto.)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/wave-window-meter
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-fxbox-update!))

(export (import: :tao3k/kontinuum/reasoning/evolution/wave-window-meter)
        CadenceStageProto.
        CadenceOrchestratorProto.
        make-cadence-orchestrator
        make-wave-meter-stage
        make-adaptive-cadence-controller
        make-evolution-stage
        make-controller-evolution-stage
        make-host-lane-actuator-stage
        make-default-cadence-orchestrator
        install-cadence-orchestrator!
        current-cadence-orchestrator
        shutdown-cadence-orchestrator!
        cadence-orchestrator-fault-count
        reset-cadence-orchestrator-fault-count!)

(def %cadence-orchestrator-faults (make-atomic-fxbox 0))

(def (cadence-orchestrator-fault-count) => :fixnum
  (atomic-fxbox-ref %cadence-orchestrator-faults (memory-order acquire)))

(def (reset-cadence-orchestrator-fault-count!) => :void
  (atomic-fxbox-set! %cadence-orchestrator-faults 0 (memory-order release))
  (void))

(def (%cadence-fault-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %cadence-orchestrator-faults 1 (memory-order acquire-release))
      (display (string-append "[cadence-orchestrator] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

;;; =========================================================================
;;; 1. Open N-Stage Multi-Cadence Orchestrator (`CadenceOrchestratorProto.`)
;;;    (`CadenceStageProto.` lives in `std/protocols/objects.ss`.)
;;; =========================================================================

(.def (CadenceOrchestratorProto. self [])
  governor: #f
  stages-b: #f
  event-seq-b: #f
  closed-b: #f
  mu: #f

  .closed?:
    (lambda ()
      (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0)))

  .register-stage!:
    (lambda (stage)
      (if (.call self .closed?)
        #f
        (let ((m (.@ self mu))
              (sn (:- (.@ stage name) :symbol)))
          (with-completion-fifo-gate m
            (if (.call self .closed?)
              #f
              (let ((kept (filter (lambda (st) (not (eq? (:- (.@ st name) :symbol) sn)))
                                  (atomic-box-ref (.@ self stages-b) (memory-order acquire)))))
                (atomic-box-set! (.@ self stages-b) (append kept (list stage)) (memory-order release))
                stage))))))

  .unregister-stage!:
    (lambda ((stage-name : :symbol))
      (let ((m (.@ self mu)))
        (with-completion-fifo-gate m
          (atomic-box-update! (.@ self stages-b) (lambda (cur) (filter (lambda (st) (not (eq? (:- (.@ st name) :symbol) stage-name)))
                                   cur)))
          (void))))

  .stage-names:
    (lambda ()
      (with-completion-fifo-gate (.@ self mu)
        (map (lambda (st) (:- (.@ st name) :symbol))
             (atomic-box-ref (.@ self stages-b) (memory-order acquire)))))

  .find-stage:
    (lambda ((stage-name : :symbol))
      (with-completion-fifo-gate (.@ self mu)
        (let lp ((xs (atomic-box-ref (.@ self stages-b) (memory-order acquire))))
          (cond
           ((null? xs) #f)
           ((eq? (:- (.@ (car xs) name) :symbol) stage-name) (car xs))
           (else (lp (cdr xs)))))))

  ;; Dispatch an arbitrary event context across ALL registered cadence stages in order.
  ;; Fails closed (`'()`) after `.shutdown!`.
  .dispatch-event!:
    (lambda (ctx)
      (if (.call self .closed?)
        '()
        (let* ((seq    (fx+ 1 (atomic-fxbox-fetch-add! (.@ self event-seq-b) 1 (memory-order acquire-release))))
               (stages (with-completion-fifo-gate (.@ self mu)
                         (atomic-box-ref (.@ self stages-b) (memory-order acquire))))
               (fired  '()))
          (for-each
            (lambda (st)
              (when (and (not (.call self .closed?)) (.call st .should-fire? ctx seq))
                (let ((res (.call st .on-fire! ctx)))
                  (set! fired (cons (cons (:- (.@ st name) :symbol) res) fired)))))
            stages)
          (reverse fired))))

  ;; Convenience wave dispatcher building a standard event hash for all active stages.
  .observe-wave!:
    (lambda ((tokens-decoded : :fixnum)
             (wave-us : :fixnum)
             (extra-candidates : :list := '())
             (extra-metrics #f))
      (let ((ctx (hash ("tokens_decoded"   tokens-decoded)
                       ("wave_us"          wave-us)
                       ("extra_candidates" extra-candidates)
                       ("extra_metrics"    extra-metrics))))
        (.call self .dispatch-event! ctx)))

  ;; Dynamically aggregates live host/C11 substrate telemetry + snapshots from ALL N stages!
  .telemetry-snapshot:
    (lambda ()
      (let* ((gov      (.@ self governor))
             (stages   (atomic-box-ref (.@ self stages-b) (memory-order acquire)))
             (st-hash  (make-hash-table))
             (base     (make-hash-table)))
        (for-each
          (lambda (st)
            (let ((nm (symbol->string (:- (.@ st name) :symbol)))
                  (sn (.call st .snapshot)))
              (hash-put! st-hash nm sn)))
          stages)
        (hash-put! base "enabled" #t)
        (hash-put! base "event_seq" (atomic-fxbox-ref (.@ self event-seq-b) (memory-order acquire)))
        (hash-put! base "stage_count" (length stages))
        (hash-put! base "orchestrator_faults" (cadence-orchestrator-fault-count))
        (hash-put! base "stages" st-hash)
        (when gov
          (let-values (((host-avail host-pressure) (.call gov .probe-host)))
            (let* ((h     (.@ gov handle))
                   (tel   (c4-lazy-handle-telemetry h))
                   (us    (hash-get tel "usable_bytes"))
                   (fl    (hash-get tel "floor_bytes"))
                   (res-b (.call gov .current-host-reserve))
                   (hsafe (compute-host-safe-headroom-bytes us fl host-avail res-b host-pressure)))
              (hash-put! base "usable_bytes" us)
              (hash-put! base "floor_bytes" fl)
              (hash-put! base "host_avail_bytes" host-avail)
              (hash-put! base "host_pressure_level" host-pressure)
              (hash-put! base "host_reserve_bytes" res-b)
              (hash-put! base "host_safe_headroom" hsafe)
              (hash-put! base "cluster_safe_headroom" hsafe)
              (hash-put! base "hot_pool_bytes" (hash-get tel "hot_pool_bytes"))
              (hash-put! base "hot_pool_slots" (hash-get tel "hot_pool_slots"))
              (hash-put! base "hot_pool_dispatch_hits" (hash-get tel "hot_pool_dispatch_hits"))
              (hash-put! base "c11_cooldown_epochs" (c4-lazy-handle-cooldown-epochs h))
              (hash-put! base "self_evolution" (.call gov .evolution-snapshot)))))
        (let ((evo-sn (hash-get st-hash "self-evolution"))
              (act-sn (hash-get st-hash "host-lane-actuators"))
              (fed-sn (hash-get st-hash "federated-strategy-gossip")))
          (when (and (not gov) (hash-table? evo-sn))
            (hash-put! base "self_evolution" evo-sn))
          (when (and (not gov) (hash-table? act-sn))
            (let ((hsafe (or (hash-get act-sn "safe_headroom_bytes") 0)))
              (hash-put! base "usable_bytes" (or (hash-get act-sn "usable_bytes") 0))
              (hash-put! base "floor_bytes" (or (hash-get act-sn "floor_bytes") 0))
              (hash-put! base "host_avail_bytes" (or (hash-get act-sn "host_avail_bytes") 0))
              (hash-put! base "host_pressure_level" (or (hash-get act-sn "host_pressure_level") 0))
              (hash-put! base "host_reserve_bytes" (or (hash-get act-sn "host_reserve_bytes") 0))
              (hash-put! base "host_safe_headroom" hsafe)
              (hash-put! base "cluster_safe_headroom" hsafe)))
          (when (and (hash-table? act-sn) (hash-table? (hash-get act-sn "actuators")))
            (hash-put! base "lane_actuators" (hash-get act-sn "actuators")))
          (when (hash-table? fed-sn)
            (hash-put! base "federated_gossip" fed-sn)))
        base))

  .shutdown!:
    (lambda ()
      (when (fx= (atomic-fxbox-compare-and-swap! (.@ self closed-b) 0 1 (memory-order acquire-release)) 0)
        (register-overclock-telemetry-provider! #f)
        (let ((stages (with-completion-fifo-gate (.@ self mu)
                        (atomic-box-ref (.@ self stages-b) (memory-order acquire)))))
          (for-each (lambda (st) (%cadence-fault-step! "stage-shutdown" (lambda () (.call st .shutdown!))))
                    (reverse stages))))
      (void)))
(force-object CadenceOrchestratorProto.)

(def (make-cadence-orchestrator (gov #f) (initial-stages : :list := '()) (wire-metrics? : :boolean := #t))
  (let* ((deduped (let lp ((xs initial-stages) (acc '()))
                    (if (null? xs)
                      acc
                      (let* ((st (car xs))
                             (sn (:- (.@ st name) :symbol))
                             (kept (filter (lambda (x) (not (eq? (:- (.@ x name) :symbol) sn))) acc)))
                        (lp (cdr xs) (append kept (list st)))))))
         (sb  (make-atomic-box deduped))
         (eb  (make-atomic-fxbox 0))
         (cb  (make-atomic-fxbox 0))
         (m   (make-completion-fifo-gate 'kont-cadence-orch))
         (rt  (.mix (.o governor: gov
                        stages-b: sb
                        event-seq-b: eb
                        closed-b: cb
                        mu: m)
                    CadenceOrchestratorProto.)))
    (force-object rt)
    (when wire-metrics?
      (register-overclock-telemetry-provider! (lambda () (.call rt .telemetry-snapshot))))
    rt))

;;; =========================================================================
;;; 3. Composable Built-In Stage Factories (Zero Privileged Hardcoding)
;;; =========================================================================

(def (make-wave-meter-stage (stage-name : :symbol := 'wave-meter))
  (let* ((wm (new-wave-window-meter))
         (st (.mix (.o name: stage-name
                       trigger-every: 1
                       meter: wm
                       .on-fire!:
                         (lambda (ctx)
                           (let ((tok (or (and (hash-table? ctx) (hash-get ctx "tokens_decoded")) 0))
                                 (us  (or (and (hash-table? ctx) (hash-get ctx "wave_us")) 0)))
                             (wave-meter-record-wave! wm (:- tok :fixnum) (:- us :fixnum))))
                       .snapshot:
                         (lambda () (wave-meter-stats wm)))
                   CadenceStageProto.)))
    (force-object st)
    st))

(def (make-evolution-stage gov
                           (wm : wave-window-meter)
                           (cadence-events : :fixnum := 4)
                           (persist-path #f)
                           (stage-name : :symbol := 'self-evolution)
                           (trigger-pred #f))
  (let* ((ctrl   (:- (.@ gov evo-controller) self-evolution-controller))
         (apply! (lambda (s) (.call gov .apply-evolved-strategy! s)))
         (warm?  (if (string? persist-path)
                   (self-evolution-restore-lineage! ctrl persist-path apply!)
                   #f))
         (dm     (start-self-evolution-daemon! ctrl apply!))
         (last-b (make-atomic-box #f))
         (cad    (if (fx> cadence-events 1) cadence-events 1))
         (st     (.mix (.o name: stage-name
                           trigger-every: cad
                           should-fire?: trigger-pred
                           governor: gov
                           meter: wm
                           daemon: dm
                           lineage-path: persist-path
                           warm-started?: warm?
                           last-result-b: last-b
                           .on-fire!:
                             (lambda (ctx)
                               (let* ((h     (.@ gov handle))
                                      (tel   (c4-lazy-handle-telemetry h))
                                      (ulp?  (c4-lazy-handle-verify-hot-pool-0ulp? h))
                                      (extra (or (and (hash-table? ctx) (hash-get ctx "extra_candidates")) '()))
                                      (mets  (and (hash-table? ctx) (hash-get ctx "extra_metrics"))))
                                 (let-values (((host-avail host-pressure) (.call gov .probe-host)))
                                   (let* ((win (wave-meter-harvest-window! wm tel host-avail host-pressure ulp?))
                                          (res (trigger-self-evolution-tick! dm win extra mets)))
                                     (atomic-box-set! last-b res (memory-order release))
                                     (when (and (string? persist-path)
                                                (memq (self-evolution-step-result-action res)
                                                      '(pareto-promoted promotion-confirmed regression-rollback)))
                                       (self-evolution-save-lineage! ctrl persist-path))
                                     res))))
                           .snapshot:
                             (lambda ()
                               (let ((sn (.call gov .evolution-snapshot)))
                                 (hash-put! sn "warm_started" warm?)
                                 sn))
                           .shutdown!:
                             (lambda ()
                               (stop-self-evolution-daemon! dm)
                               (when (string? persist-path)
                                 (%cadence-fault-step! "lineage-save"
                                   (lambda () (self-evolution-save-lineage! ctrl persist-path))))
                               (void)))
                       CadenceStageProto.)))
    (force-object st)
    st))

;; Open adaptive cadence dilation controller (`FederatedConsensusAndAdaptiveCadence.lean` Thm 3):
;; dilates period exponentially under consecutive steady `'keep-incumbent` ticks (slashing idle
;; overhead up to `max-every / base-every`), and snaps back immediately to `base-every` on any
;; active promotion, confirmation, or rollback.
(def (make-adaptive-cadence-controller (base-every : :fixnum := 4)
                                       (max-every : :fixnum := 32))
  (let* ((base       (if (fx> base-every 1) base-every 1))
         (hi         (if (fx>= max-every base) max-every base))
         (streak-b   (make-atomic-fxbox 0))
         (period-b   (make-atomic-fxbox base))
         (next-b     (make-atomic-fxbox base))
         (last-seq-b (make-atomic-fxbox 0))
         (ctrl       (.o base-every: base
                         max-every: hi
                         .should-fire?:
                           (lambda (_ctx (seq : :fixnum))
                             (if (fx>= seq (atomic-fxbox-ref next-b (memory-order acquire)))
                               (begin
                                 (atomic-fxbox-set! last-seq-b seq (memory-order release))
                                 #t)
                               #f))
                         .record-action!:
                           (lambda ((action : :symbol))
                             (let* ((streak (if (eq? action 'keep-incumbent)
                                              (atomic-fxbox-update! streak-b (lambda (cur) (fx+ cur 1)))
                                              (begin
                                                (atomic-fxbox-set! streak-b 0 (memory-order release))
                                                0)))
                                    (period (compute-adaptive-cadence-period base streak hi))
                                    (seq    (atomic-fxbox-ref last-seq-b (memory-order acquire))))
                               (atomic-fxbox-set! period-b period (memory-order release))
                               (atomic-fxbox-set! next-b (fx+ seq period) (memory-order release))
                               period))
                         .snapshot:
                           (lambda ()
                             (hash ("base_every"     base)
                                   ("max_every"      hi)
                                   ("current_period" (atomic-fxbox-ref period-b (memory-order acquire)))
                                   ("steady_streak"  (atomic-fxbox-ref streak-b (memory-order acquire)))
                                   ("next_fire_seq"  (atomic-fxbox-ref next-b (memory-order acquire))))))))
    (force-object ctrl)
    ctrl))

;; Model-agnostic autonomous self-evolution stage driven by ANY `self-evolution-controller`
;; (works identically on dense AND MoE servers with or without a C4 lazy-slab handle).
(def (make-controller-evolution-stage (ctrl : self-evolution-controller)
                                      (wm : wave-window-meter)
                                      (apply-fn! : :procedure)
                                      (cadence-events : :fixnum := 8)
                                      (persist-path #f)
                                      (probe-fn #f)
                                      (telemetry-fn #f)
                                      (ulp0-fn #f)
                                      (stage-name : :symbol := 'self-evolution)
                                      (trigger-pred #f)
                                      (extra-metrics-fn #f)
                                      (adaptive-ctrl #f)
                                      (regime-mem #f))
  (let* ((warm?    (if (string? persist-path)
                     (self-evolution-restore-lineage! ctrl persist-path apply-fn!)
                     #f))
         (reg-path (and (string? persist-path) (string-append persist-path ".regimes.json")))
         (init-sn  (self-evolution-controller-snapshot ctrl))
         (init-mr  (let ((v (hash-get init-sn "min_reserve_bytes")))
                     (if (integer? v) v 0)))
         (_reg-w   (when (and regime-mem reg-path)
                     (.call regime-mem .load-json! reg-path init-mr 1)))
         (dm       (start-self-evolution-daemon! ctrl apply-fn!))
         (last-b   (make-atomic-box #f))
         (prom-b   (make-atomic-box #f))
         (on-rb-b  (make-atomic-box #f))
         (cad      (if (fx> cadence-events 1) cadence-events 1))
         (eff-pred (or trigger-pred
                       (and adaptive-ctrl
                            (lambda (ctx seq) (.call adaptive-ctrl .should-fire? ctx seq)))))
         (empty-tel (hash))
         (st (.mix (.o name: stage-name
                       trigger-every: cad
                       should-fire?: eff-pred
                       controller: ctrl
                       meter: wm
                       daemon: dm
                       lineage-path: persist-path
                       warm-started?: warm?
                       last-result-b: last-b
                       adaptive-cadence: adaptive-ctrl
                       .set-on-rollback!:
                         (lambda (fn)
                           (atomic-box-set! on-rb-b (if (procedure? fn) fn #f) (memory-order release))
                           (void))
                       .on-fire!:
                         (lambda (ctx)
                           (let* ((tel   (if (procedure? telemetry-fn) (telemetry-fn) empty-tel))
                                  (ulp?  (if (procedure? ulp0-fn) (and (ulp0-fn) #t) #t))
                                  (extra (or (and (hash-table? ctx) (hash-get ctx "extra_candidates")) '()))
                                  (c-met (and (hash-table? ctx) (hash-get ctx "extra_metrics")))
                                  (s-met (and (procedure? extra-metrics-fn) (extra-metrics-fn)))
                                  (wm-st (wave-meter-stats wm))
                                  (w-cnt (:- (or (hash-get wm-st "window_waves") 0) :integer))
                                  (w-us  (:- (or (hash-get wm-st "window_us") 0) :integer))
                                  (avg-u (if (> w-cnt 0) (quotient w-us w-cnt) 0))
                                  (mets  (let ((merged (make-hash-table)))
                                           (hash-put! merged "avg_wave_us" avg-u)
                                           (when (hash-table? s-met)
                                             (for-each (lambda (k) (hash-put! merged k (hash-get s-met k)))
                                                       (hash-keys s-met)))
                                           (when (hash-table? c-met)
                                             (for-each (lambda (k) (hash-put! merged k (hash-get c-met k)))
                                                       (hash-keys c-met)))
                                           merged)))
                             (let-values (((host-avail host-pressure)
                                           (if (procedure? probe-fn)
                                             (probe-fn)
                                             (values (:- (host-hw-available-ram-bytes) :integer)
                                                     (:- (host-hw-vm-pressure-level) :fixnum)))))
                               (let* ((win (wave-meter-harvest-window! wm tel host-avail host-pressure ulp?))
                                      (res (trigger-self-evolution-tick! dm win extra mets)))
                                 (atomic-box-set! last-b res (memory-order release))
                                 (let ((act (self-evolution-step-result-action res)))
                                   (when adaptive-ctrl
                                     (.call adaptive-ctrl .record-action! act))
                                   (cond
                                    ((eq? act 'pareto-promoted)
                                     (atomic-box-set! prom-b (self-evolution-step-result-active-strategy res) (memory-order release)))
                                    ((eq? act 'promotion-confirmed)
                                     (atomic-box-set! prom-b #f (memory-order release))
                                     (when regime-mem
                                       (let* ((st   (self-evolution-step-result-active-strategy res))
                                              (sn   (self-evolution-controller-snapshot ctrl))
                                              (umap (hash-get sn "empirical_utility"))
                                              (nms  (symbol->string (:- (.@ st name) :symbol)))
                                              (cak  (string-append nms "@" (canonical-lane-weights-key (strategy-lane-weights st))))
                                              (u    (let ((v (and (hash-table? umap)
                                                                  (or (hash-get umap cak) (hash-get umap nms)))))
                                                      (if (integer? v) (:- v :integer) 100))))
                                         (.call regime-mem .record-confirmed! st mets u init-mr))))
                                    ((memq act '(regression-rollback fail-closed-rollback))
                                     (let ((failed (atomic-box-swap! prom-b #f (memory-order acquire-release)))
                                           (rb-fn  (atomic-box-ref on-rb-b (memory-order acquire))))
                                       (when (and regime-mem failed)
                                         (.call regime-mem .invalidate-on-rollback! failed mets))
                                       (when (and (procedure? rb-fn) failed)
                                         (let ((rs (if regime-mem (.call regime-mem .classify mets) "")))
                                           (rb-fn failed rs))))))
                                   (when (and (string? persist-path)
                                              (memq act '(pareto-promoted promotion-confirmed regression-rollback fail-closed-rollback)))
                                     (self-evolution-save-lineage! ctrl persist-path)
                                     (when (and regime-mem reg-path)
                                       (%cadence-fault-step! "regime-memory-save"
                                         (lambda () (.call regime-mem .save-json! reg-path))))))
                                 res))))
                       .snapshot:
                         (lambda ()
                           (let ((sn (self-evolution-controller-snapshot ctrl)))
                             (hash-put! sn "warm_started" warm?)
                             (when adaptive-ctrl
                               (hash-put! sn "adaptive_cadence" (.call adaptive-ctrl .snapshot)))
                             (when regime-mem
                               (hash-put! sn "regime_memory" (.call regime-mem .snapshot)))
                             sn))
                       .shutdown!:
                         (lambda ()
                           (stop-self-evolution-daemon! dm)
                           (when (string? persist-path)
                             (%cadence-fault-step! "lineage-save"
                               (lambda () (self-evolution-save-lineage! ctrl persist-path))))
                           (when (and regime-mem reg-path)
                             (%cadence-fault-step! "regime-memory-shutdown-save"
                               (lambda () (.call regime-mem .save-json! reg-path))))
                           (void)))
                   CadenceStageProto.)))
    (force-object st)
    st))

;; Open host-safe physical lane actuator stage: computes live C11 `host_safe_headroom`
;; and dispatches conserved byte shares across ALL registered `LaneActuatorProto.`
;; instances (e.g. `make-kv-dram-lane-actuator` driving live C11 KV Arena DRAM caps).
(def (make-host-lane-actuator-stage (actuators : :list)
                                    (usable-bytes-fn : :procedure)
                                    (floor-bytes-fn : :procedure)
                                    (lane-weights-fn : :procedure)
                                    (reserve-bytes-fn : :procedure)
                                    (probe-fn #f)
                                    (every-events : :fixnum := 1)
                                    (stage-name : :symbol := 'host-lane-actuators)
                                    (trigger-pred #f))
  (let* ((acts-b       (make-atomic-box actuators))
         (dispatch-b   (make-atomic-fxbox 0))
         (last-usable-b (make-atomic-box 0))
         (last-floor-b  (make-atomic-box 0))
         (last-res-b    (make-atomic-box 0))
         (last-hsafe-b (make-atomic-box 0))
         (last-avail-b (make-atomic-box 0))
         (last-press-b (make-atomic-fxbox 0))
         (cad          (if (fx> every-events 1) every-events 1))
         (st (.mix (.o name: stage-name
                       trigger-every: cad
                       should-fire?: trigger-pred
                       actuators-box: acts-b
                       .on-fire!:
                         (lambda (_ctx)
                           (let-values (((host-avail host-pressure)
                                         (if (procedure? probe-fn)
                                           (probe-fn)
                                           (values (:- (host-hw-available-ram-bytes) :integer)
                                                   (:- (host-hw-vm-pressure-level) :fixnum)))))
                             (let* ((usable  (:- (usable-bytes-fn) :integer))
                                    (fl      (:- (floor-bytes-fn) :integer))
                                    (res-b   (:- (reserve-bytes-fn) :integer))
                                    (hsafe   (compute-host-safe-headroom-bytes
                                               usable fl host-avail res-b host-pressure))
                                    (lw      (:- (lane-weights-fn) :list))
                                    (applied (dispatch-named-lane-actuators!
                                               (atomic-box-ref acts-b (memory-order acquire))
                                               lw hsafe host-pressure)))
                               (atomic-box-set! last-usable-b usable (memory-order release))
                               (atomic-box-set! last-floor-b fl (memory-order release))
                               (atomic-box-set! last-res-b res-b (memory-order release))
                               (atomic-box-set! last-hsafe-b hsafe (memory-order release))
                               (atomic-box-set! last-avail-b host-avail (memory-order release))
                               (atomic-fxbox-set! last-press-b (:- host-pressure :fixnum) (memory-order release))
                               (atomic-fxbox-fetch-add! dispatch-b 1 (memory-order relaxed))
                               applied)))
                       .snapshot:
                         (lambda ()
                           (let ((amap (make-hash-table)))
                             (for-each
                               (lambda (act)
                                 (hash-put! amap (symbol->string (:- (.@ act lane-id) :symbol))
                                            (.call act .snapshot)))
                               (atomic-box-ref acts-b (memory-order acquire)))
                             (hash ("dispatch_count"      (atomic-fxbox-ref dispatch-b (memory-order acquire)))
                                   ("usable_bytes"        (atomic-box-ref last-usable-b (memory-order acquire)))
                                   ("floor_bytes"         (atomic-box-ref last-floor-b (memory-order acquire)))
                                   ("host_reserve_bytes"  (atomic-box-ref last-res-b (memory-order acquire)))
                                   ("safe_headroom_bytes" (atomic-box-ref last-hsafe-b (memory-order acquire)))
                                   ("host_avail_bytes"    (atomic-box-ref last-avail-b (memory-order acquire)))
                                   ("host_pressure_level" (atomic-fxbox-ref last-press-b (memory-order acquire)))
                                   ("actuators"           amap)))))
                   CadenceStageProto.)))
    (force-object st)
    st))

;; Convenience builder composing wave-meter + evolution stages; callers freely add/remove
;; any number of additional stages via `.register-stage!` / `.unregister-stage!`.
(def (make-default-cadence-orchestrator gov
                                        (evolve-every-events : :fixnum := 4)
                                        (persist-path #f)
                                        (wire-metrics? : :boolean := #t)
                                        (extra-stages : :list := '()))
  (let* ((wm-st  (make-wave-meter-stage 'wave-meter))
         (evo-st (make-evolution-stage gov (:- (.@ wm-st meter) wave-window-meter)
                                       evolve-every-events persist-path 'self-evolution)))
    (make-cadence-orchestrator gov (append (list wm-st evo-st) extra-stages) wire-metrics?)))

;;; =========================================================================
;;; 4. Idempotent Process-Wide Lifecycle Hosting (`FederatedEvolutionShadowSafety.lean` Thm 4)
;;; =========================================================================

(defstruct cadence-teardown-hooks (unreg stop!) final: #t)

(def *cadence-lifecycle-mu* (make-completion-fifo-gate 'kont-cadence-lifecycle))
(def *cadence-orchestrator* (make-atomic-box #f))
(def *cadence-teardown-ab*  (make-atomic-box #f))

(def (current-cadence-orchestrator)
  (atomic-box-ref *cadence-orchestrator* (memory-order acquire)))

;; Spawn a dedicated off-hot-path control-plane actor (`INV-ZERO-HOTPATH-CONTROL-STALL`)
;; over bounded `:std/sync/channel` (ZERO raw mutexes) so GPU decode waves enqueue
;; `(bs . us)` non-blockingly in <2 us without ever stalling on POO stages or syscalls.
(def (%spawn-async-wave-observer orch)
  (let* ((ch     (make-channel 64))
         (stop-b (make-atomic-fxbox 0))
         (worker
           (host-thread-spawn/name 'kont-cadence-ctrl
             (lambda ()
               (let lp ()
                 (let ((ev (channel-get ch)))
                   (unless (eof-object? ev)
                     (when (pair? ev)
                       (with-catch
                         (lambda (e)
                           (display "[cadence-orchestrator] async wave observer fault: " (host-console-error-port))
                           (write e (host-console-error-port))
                           (newline (host-console-error-port)))
                         (lambda () (.call orch .observe-wave! (car ev) (cdr ev)))))
                     (lp)))))))
         (enqueue!
           (lambda (bs us)
             (when (fx= (atomic-fxbox-ref stop-b (memory-order acquire)) 0)
               (%cadence-fault-step! "async-wave-enqueue" (lambda () (channel-try-put ch (cons bs us)))))
             (void)))
         (stop!
           (lambda ()
             (when (fx= (atomic-fxbox-compare-and-swap! stop-b 0 1 (memory-order acquire-release)) 0)
               (%cadence-fault-step! "async-channel-close" (lambda () (channel-close ch)))
               (%cadence-fault-step! "async-worker-join" (lambda () (host-thread-join! worker 1.0 #f))))
             (void))))
    (values enqueue! stop!)))

;; Atomically install an autonomous `CadenceOrchestratorProto.` for the current
;; server process, optionally binding a wave-observer installer (e.g.
;; `register-wave-observer!`) while preserving `RUNTIME_IMPORTS_SERVER=0`.
(def (install-cadence-orchestrator! orch (register-wave-obs! #f)
                                         async?: (async? : :boolean := #f))
  (with-completion-fifo-gate *cadence-lifecycle-mu*
    (%shutdown-cadence-locked!)
    (atomic-box-set! *cadence-orchestrator* orch (memory-order release))
    (register-overclock-telemetry-provider! (lambda () (.call orch .telemetry-snapshot)))
    (when (procedure? register-wave-obs!)
      (if async?
        (let-values (((enqueue! stop!) (%spawn-async-wave-observer orch)))
          (atomic-box-set! *cadence-teardown-ab*
                           (make-cadence-teardown-hooks #f stop!)
                           (memory-order release))
          (register-wave-obs! enqueue!)
          (atomic-box-set! *cadence-teardown-ab*
                           (make-cadence-teardown-hooks (lambda () (register-wave-obs! #f)) stop!)
                           (memory-order release)))
        (begin
          (register-wave-obs! (lambda (bs us) (.call orch .observe-wave! bs us)))
          (atomic-box-set! *cadence-teardown-ab*
                           (make-cadence-teardown-hooks (lambda () (register-wave-obs! #f)) #f)
                           (memory-order release)))))
    orch))

(def (%shutdown-cadence-locked!) => :void
  (let* ((hooks (atomic-box-swap! *cadence-teardown-ab* #f (memory-order acquire-release)))
         (unreg (and hooks (cadence-teardown-hooks-unreg hooks)))
         (stop! (and hooks (cadence-teardown-hooks-stop! hooks)))
         (orch  (atomic-box-swap! *cadence-orchestrator* #f (memory-order acquire-release))))
    (when (procedure? unreg) (%cadence-fault-step! "teardown-unreg" unreg))
    (when (procedure? stop!) (%cadence-fault-step! "teardown-stop" stop!))
    (when orch (%cadence-fault-step! "teardown-orch-shutdown" (lambda () (.call orch .shutdown!))))
    (register-overclock-telemetry-provider! #f)
    (void)))

;; Strictly idempotent zero-leak teardown (Lean 4 Theorem 4): unregisters wave
;; observer, stops async control-plane actor, shuts down all stages in reverse
;; order, and clears `/metrics` provider.
(def (shutdown-cadence-orchestrator!) => :void
  (with-completion-fifo-gate *cadence-lifecycle-mu*
    (%shutdown-cadence-locked!)))
