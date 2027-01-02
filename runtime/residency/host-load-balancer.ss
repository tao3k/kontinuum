;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: Host-Safe N-Lane Overclock Load
;;; Balancer & Causal-ASCENT-Self-Evolution Governor
;;; (`runtime/residency/host-load-balancer.ss`).
;;;
;;; Cleanly composes independent runtime domain modules:
;;;   - `:tao3k/kontinuum/runtime/residency/stratum-lazy-loader` (C11/Metal substrate)
;;;   - `:tao3k/kontinuum/runtime/wavefront/expert-trigger` (Causal-ASCENT)
;;;   - `:tao3k/kontinuum/reasoning/evolution/self-evolution-loop` (Pluggable Self-Evolution)
;;; ZERO HTTP/SSE/server coupling and ZERO hardcoded lane-count limits!

(import :std/sync/atomic :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/wavefront/expert-trigger
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/lane-actuators
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export (import: :tao3k/kontinuum/runtime/wavefront/expert-trigger)
        (import: :tao3k/kontinuum/reasoning/evolution/overclock-pareto)
        (import: :tao3k/kontinuum/reasoning/evolution/self-evolution-loop)
        (import: :tao3k/kontinuum/runtime/residency/lane-actuators)
        default-c11-lane-bindings
        rebalance-named-lanes
        rebalance-overclock-lanes
        compute-host-safe-headroom-bytes
        CausalAscentGovernorProto.
        make-causal-ascent-governor-proto)

;;; =========================================================================
;;; 1. Open N-Lane Host-Safe Overclock Load Balancing Math (Lean 4 Thm 29)
;;; =========================================================================

(def (compute-host-safe-headroom-bytes (usable-bytes : :integer)
                                       (floor-bytes : :integer)
                                       (host-avail-bytes : :integer)
                                       (host-reserve-bytes : :integer)
                                       (vm-pressure-level : :fixnum))
  => :integer
  (:- (lazy-host-safe-headroom
        usable-bytes floor-bytes host-avail-bytes host-reserve-bytes vm-pressure-level)
      :integer))

;; Default symbol -> C11 substrate lane slot table (extensible per governor via `lane-c11-bindings:`).
(def default-c11-lane-bindings
  (list (cons 'amx-pretrans   +oc-lane-amx-pretrans+)
        (cons 'spec-tree      +oc-lane-spec-tree+)
        (cons 'cow-prefix     +oc-lane-cow-prefix+)
        (cons 'lookahead-ring +oc-lane-lookahead+)))

;; Open N-lane marginal-return load balancer: accepts ANY `((lane-id . score) ...)`
;; alist (`N >= 1`) and returns `((lane-id . pct) ...)` summing to 100 (Lean Thm 29).
(def (rebalance-named-lanes (scores-alist : :list) (min-floor-pct : :fixnum := 5)) => :list
  (normalize-named-lane-weights scores-alist min-floor-pct))

;; Convenience 4-score wrapper delegating directly to `rebalance-named-lanes`.
(def (rebalance-overclock-lanes (amx-score : :fixnum)
                                (spec-score : :fixnum)
                                (prefix-score : :fixnum)
                                (miss-score : :fixnum))
  => :list
  (let* ((scores (list (cons 'amx-pretrans amx-score)
                       (cons 'spec-tree spec-score)
                       (cons 'cow-prefix prefix-score)
                       (cons 'lookahead-ring miss-score)))
         (tot    (+ (max 0 amx-score) (max 0 spec-score)
                    (max 0 prefix-score) (max 0 miss-score))))
    (if (<= tot 0)
      '(45 20 25 10)
      (map cdr (rebalance-named-lanes scores 5)))))

;;; =========================================================================
;;; 2. Native Prototype `CausalAscentGovernorProto. @ HeadroomGovernorProto.`
;;; =========================================================================

(def (%floor-ids-from-stratum stratum-proto) => :list
  (map car (:- (.@ stratum-proto floor-strata) :list)))

(def (%all-ids-from-stratum stratum-proto) => :list
  (map car (:- (.call stratum-proto .load-plan) :list)))

(def (%workload->named-scores workload) => :list
  (cond
   ((and (pair? workload) (pair? (car workload))) (:- workload :list))
   ((and (list? workload) (= (length workload) 4))
    (list (cons 'amx-pretrans   (list-ref workload 0))
          (cons 'spec-tree      (list-ref workload 1))
          (cons 'cow-prefix     (list-ref workload 2))
          (cons 'lookahead-ring (list-ref workload 3))))
   (else '((amx-pretrans . 45) (spec-tree . 20) (cow-prefix . 25) (lookahead-ring . 10)))))

(def (%blend-named-scores (workload-alist : :list) (bias-alist : :list)) => :list
  (if (not (and (pair? bias-alist) (pair? (car bias-alist))))
    workload-alist
    (let* ((base
            (map (lambda (e)
                   (let ((bp (assq (car e) bias-alist)))
                     (cons (car e) (+ (cdr e) (if bp (cdr bp) 0)))))
                 workload-alist))
           (extras
            (filter (lambda (be) (not (assq (car be) workload-alist))) bias-alist)))
      (append base extras))))

(def (%resolve-or-bind-c11-lane! reg-box (lane-id : :symbol))
  (let lp ()
    (let* ((al  (:- (atomic-box-ref reg-box) :list))
           (hit (assq lane-id al)))
      (if hit
        (cdr hit)
        (let ((next-slot (length al)))
          (if (fx< next-slot +oc-max-lanes+)
            (let ((nxt (append al (list (cons lane-id next-slot)))))
              (if (eq? (atomic-box-compare-and-swap! reg-box al nxt (memory-order acquire-release)) al)
                next-slot
                (lp)))
            #f))))))

(.def (CausalAscentGovernorProto. self [HeadroomGovernorProto.])
  host-reserve-bytes: (* 4 1024 1048576)
  host-reserve-box: #f
  lane-bias-box: #f
  lane-c11-registry-box: #f
  lane-actuators-box: #f
  lane-c11-bindings: default-c11-lane-bindings
  evo-controller: #f
  host-probe: #f
  active-strategy: OverclockStrategyCandidate.
  .register-lane-actuator!:
    (lambda (actuator)
      (let ((ab (.@ self lane-actuators-box)))
        (when (atomic-box? ab)
          (atomic-box-update! ab (lambda (cur) (append cur (list actuator)))))
        actuator))
  .current-host-reserve:
    (lambda ()
      (let ((rb (.@ self host-reserve-box)))
        (if (atomic-box? rb) (:- (atomic-box-ref rb) :integer) (:- (.@ self host-reserve-bytes) :integer))))
  .probe-host:
    (lambda ()
      (let ((p (.@ self host-probe)))
        (if p
          (p)
          (values (:- (host-hw-available-ram-bytes) :integer)
                  (:- (host-hw-vm-pressure-level) :fixnum)))))
  .analyze-causal-triggers:
    (lambda (pinned-ids causal-edges active-seeds retracted-seeds stable-hot-ids)
      (let ((sp (.@ self stratum)))
        (ascent-analyze-causal-experts
          (%all-ids-from-stratum sp)
          (%floor-ids-from-stratum sp)
          pinned-ids causal-edges active-seeds retracted-seeds stable-hot-ids)))
  .rebalance-named-lanes:
    (lambda (scores-alist (min-floor 5))
      (rebalance-named-lanes scores-alist min-floor))
  .rebalance-lanes:
    (lambda (amx-score spec-score prefix-score miss-score)
      (rebalance-overclock-lanes amx-score spec-score prefix-score miss-score))
  .evolve-strategy:
    (lambda (candidates)
      (evolve-overclock-strategy
        (.@ self active-strategy)
        candidates
        (.call self .current-host-reserve)))
  ;; Live Actuator: commits evolved N-lane strategy into Plane-3 C11 `cooldown_epochs`,
  ;; live `host-reserve-box` (clamped >= floor), and open N-lane named bias map!
  .apply-evolved-strategy!:
    (lambda (strat)
      (let* ((h       (.@ self handle))
             (min-res (:- (.@ self host-reserve-bytes) :integer))
             (new-cd  (max 1 (:- (.@ strat cooldown-epochs) :fixnum)))
             (new-res (max min-res (:- (.@ strat host-reserve-bytes) :integer)))
             (new-lw  (strategy-lane-weights strat)))
        (c4-lazy-handle-set-cooldown-epochs! h new-cd)
        (let ((rb (.@ self host-reserve-box)))
          (when (atomic-box? rb) (atomic-box-set! rb new-res)))
        (let ((lb (.@ self lane-bias-box)))
          (when (atomic-box? lb) (atomic-box-set! lb new-lw)))
        (hash ("applied_name"       (:- (.@ strat name) :symbol))
              ("cooldown_epochs"    (c4-lazy-handle-cooldown-epochs h))
              ("host_reserve_bytes" new-res)
              ("lane_weights"       new-lw)
              ("lane_bias_pct"      (map cdr new-lw)))))
  .sample-telemetry-window:
    (lambda ((obs-tok-s : :integer) (override-ulp0? 'auto))
      (let-values (((host-avail host-pressure) (.call self .probe-host)))
        (let* ((h    (.@ self handle))
               (tel  (c4-lazy-handle-telemetry h))
               (ulp? (if (eq? override-ulp0? 'auto)
                       (c4-lazy-handle-verify-hot-pool-0ulp? h)
                       (and override-ulp0? #t))))
          (make-overclock-telemetry-window
            obs-tok-s
            (hash-get tel "hot_pool_dispatch_hits")
            (hash-get tel "hot_pool_evictions")
            (hash-get tel "lazy_loads")
            (hash-get tel "hysteresis_skips")
            (hash-get tel "oc_shed_events")
            host-avail
            host-pressure
            ulp?))))
  .run-self-evolution-step!:
    (lambda ((obs-tok-s : :integer) (extra-candidates : :list := '())
             (override-ulp0? 'auto) (extra-metrics #f))
      (let* ((ctrl (:- (.@ self evo-controller) self-evolution-controller))
             (win  (.call self .sample-telemetry-window obs-tok-s override-ulp0?)))
        (self-evolution-step!
          ctrl win extra-candidates
          (lambda (s) (.call self .apply-evolved-strategy! s))
          extra-metrics)))
  .evolution-snapshot:
    (lambda ()
      (let* ((ctrl (:- (.@ self evo-controller) self-evolution-controller))
             (h    (.@ self handle))
             (lb   (.@ self lane-bias-box))
             (lw   (and (atomic-box? lb) (atomic-box-ref lb)))
             (snap (self-evolution-controller-snapshot ctrl)))
        (hash-put! snap "live_c11_cooldown_epochs" (c4-lazy-handle-cooldown-epochs h))
        (hash-put! snap "live_host_reserve_bytes"  (.call self .current-host-reserve))
        (hash-put! snap "live_lane_bias_pct"
                   (if (and (pair? lw) (pair? (car lw)))
                     (map cdr lw)
                     '(45 20 25 10)))
        snap))
  .reconcile-causal-cycle!:
    (lambda (cpu-ep gpu-ep pinned-ids causal-edges active-seeds retracted-seeds
             stable-hot-ids workload-scores (min-pk +lazy-no-parked-epoch+))
      (let-values (((host-avail host-pressure) (.call self .probe-host)))
        (let* ((h           (.@ self handle))
               (tel0        (c4-lazy-handle-telemetry h))
               (eff-gpu-ep  (if (and gpu-ep (>= gpu-ep 0)) gpu-ep (hash-get tel0 "gpu_fence_epoch")))
               (usable      (hash-get tel0 "usable_bytes"))
               (floor-b     (hash-get tel0 "floor_bytes"))
               (hot0        (hash-get tel0 "hot_expert_bytes"))
               (oc0         (hash-get tel0 "overclock_total_bytes"))
               (reserve-b   (.call self .current-host-reserve))
               (lb-box      (.@ self lane-bias-box))
               (named-in    (%workload->named-scores workload-scores))
               (eff-scores  (if (and (atomic-box? lb-box) (pair? (atomic-box-ref lb-box)))
                              (%blend-named-scores named-in (atomic-box-ref lb-box))
                              named-in))
               (h-safe      (compute-host-safe-headroom-bytes
                              usable floor-b host-avail reserve-b host-pressure))
               (lane-alist  (rebalance-named-lanes eff-scores 5))
               (lane-pcts   (map cdr lane-alist))
               (reg-box     (or (.@ self lane-c11-registry-box)
                                (make-atomic-box (:- (.@ self lane-c11-bindings) :list))))
               (trig        (.call self .analyze-causal-triggers
                                   pinned-ids causal-edges active-seeds retracted-seeds stable-hot-ids))
               (prefetched  '())
               (evicted     '())
               (shed-b      0)
               (added-b     0)
               (action      'steady))
          (let ((used-hd (+ hot0 oc0)))
            (when (> used-hd h-safe)
              (set! shed-b (c4-lazy-handle-shed-overclock! h (- used-hd h-safe)))
              (set! action (if (>= host-pressure 2) 'host-crit-yield 'host-yield))))
          (let ((safe-set  (make-hash-table-eq))
                (temp-pins '()))
            (for-each (lambda (id) (hash-put! safe-set id #t))
                      (causal-expert-trigger-report-safe-evict trig))
            (when (or (pair? retracted-seeds)
                      (> (+ (hash-get (c4-lazy-handle-telemetry h) "hot_expert_bytes")
                            (hash-get (c4-lazy-handle-telemetry h) "overclock_total_bytes"))
                         h-safe))
              (dynamic-wind
                (lambda ()
                  (for-each
                    (lambda (id)
                      (when (and (c4-lazy-handle-has-node? h id)
                                 (not (hash-key? safe-set id))
                                 (c4-lazy-handle-pin! h id))
                        (set! temp-pins (cons id temp-pins))))
                    (c4-lazy-handle-load-order h)))
                (lambda ()
                  (let evict-lp ()
                    (let ((vid (c4-lazy-handle-begin-drain! h #t)))
                      (when vid
                        (when (c4-lazy-handle-complete-drain! h vid cpu-ep eff-gpu-ep min-pk #f)
                          (set! evicted (cons vid evicted))
                          (evict-lp))))))
                (lambda ()
                  (for-each (lambda (id) (c4-lazy-handle-unpin! h id)) temp-pins)))))
          (for-each
            (lambda (id)
              (let* ((tc   (c4-lazy-handle-telemetry h))
                     (uh   (+ (hash-get tc "hot_expert_bytes") (hash-get tc "overclock_total_bytes"))))
                (when (and (< uh h-safe)
                           (c4-lazy-handle-has-node? h id)
                           (not (fx= (c4-lazy-handle-node-state h id) +lazy-state-hot-resident+)))
                  (when (c4-lazy-handle-load-node! h id)
                    (set! prefetched (cons id prefetched))))))
            (causal-expert-trigger-report-trigger-prefetch trig))
          (let* ((tc   (c4-lazy-handle-telemetry h))
                 (uh   (+ (hash-get tc "hot_expert_bytes") (hash-get tc "overclock_total_bytes")))
                 (room (max 0 (- h-safe uh))))
            (when (and (> room 0) (= host-pressure 0))
              (for-each
                (lambda (ln)
                  (let ((slot (%resolve-or-bind-c11-lane! reg-box (car ln))))
                    (when slot
                      (let ((d (quotient (* room (cdr ln)) 100)))
                        (when (and (> d 0) (c4-lazy-handle-alloc-overclock! h slot d))
                          (set! added-b (+ added-b d)))))))
                lane-alist)
              (when (and (> added-b 0) (eq? action 'steady))
                (set! action 'balanced-overclock-up))))
          (let* ((sync-n   (c4-lazy-handle-sync-hot-pool! h))
                 (t-end    (c4-lazy-handle-telemetry h))
                 (lane-map (let ((m (make-hash-table)))
                             (for-each
                               (lambda (b)
                                 (hash-put! m (symbol->string (car b))
                                            (c4-lazy-handle-oc-lane-bytes h (cdr b))))
                               (atomic-box-ref reg-box))
                             m))
                 (act-map  (let ((am (make-hash-table))
                                 (ab (.@ self lane-actuators-box)))
                             (when (atomic-box? ab)
                               (for-each
                                 (lambda (act)
                                   (let* ((lid  (:- (.@ act lane-id) :symbol))
                                          (bind (assq lid (atomic-box-ref reg-box)))
                                          (lb   (if bind (c4-lazy-handle-oc-lane-bytes h (cdr bind)) 0))
                                          (res  (.call act .actuate! lb host-pressure)))
                                     (hash-put! am (symbol->string lid) res)))
                                 (atomic-box-ref ab)))
                             am)))
            (hash ("action"                 action)
                  ("host_avail_bytes"       host-avail)
                  ("host_pressure_level"    host-pressure)
                  ("host_safe_headroom"     h-safe)
                  ("host_reserve_bytes"     reserve-b)
                  ("c11_cooldown_epochs"    (c4-lazy-handle-cooldown-epochs h))
                  ("c11_active_lanes"       (c4-lazy-handle-active-oc-lanes h))
                  ("c11_lane_bytes_map"     lane-map)
                  ("lane_actuators_applied" act-map)
                  ("lane_weights_pct"       lane-pcts)
                  ("lane_weights_alist"     lane-alist)
                  ("prefetched_ids"         (reverse prefetched))
                  ("early_evicted_ids"      (reverse evicted))
                  ("trigger_prefetch_plan"  (causal-expert-trigger-report-trigger-prefetch trig))
                  ("promote_tier1_plan"     (causal-expert-trigger-report-promote-tier1 trig))
                  ("safe_evict_plan"        (causal-expert-trigger-report-safe-evict trig))
                  ("retracted_cone"         (causal-expert-trigger-report-retracted-cone trig))
                  ("shed_bytes"             shed-b)
                  ("overclock_added_bytes"  added-b)
                  ("hot_pool_sync_actions"  sync-n)
                  ("hot_pool_slots"         (hash-get t-end "hot_pool_slots"))
                  ("hot_pool_bytes"         (hash-get t-end "hot_pool_bytes"))
                  ("hot_pool_dispatch_hits" (hash-get t-end "hot_pool_dispatch_hits"))
                  ("overclock_total_bytes"  (hash-get t-end "overclock_total_bytes"))))))))

(def (make-causal-ascent-governor-proto model
                                        stratum-proto
                                        (usable-bytes : :integer)
                                        (reserve-bytes : :integer := (* 4 1024 1048576))
                                        (probe-fn #f)
                                        (rolling-window-layers : :fixnum := 0)
                                        (active-batch-cap : :fixnum := 1)
                                        (cooldown-epochs : :fixnum := 2)
                                        (mutators : :list := default-evolution-mutators)
                                        (guards : :list := '()))
  (let* ((h       (c4-model-lazy-attach-stratum!
                    model stratum-proto usable-bytes
                    rolling-window-layers active-batch-cap cooldown-epochs))
         (init-cd (max 1 cooldown-epochs))
         (init    (.mix (.o name: 'baseline
                            cooldown-epochs: init-cd
                            host-reserve-bytes: reserve-bytes
                            predicted-host-avail-bytes: (max reserve-bytes usable-bytes))
                        OverclockStrategyCandidate.))
         (ctrl    (new-self-evolution-controller init reserve-bytes 1 mutators guards))
         (rbox    (make-atomic-box reserve-bytes))
         (lbbox   (make-atomic-box #f))
         (regbox  (make-atomic-box default-c11-lane-bindings))
         (actbox  (make-atomic-box '())))
    (.mix (.o stratum: stratum-proto
              handle: h
              host-reserve-bytes: reserve-bytes
              host-reserve-box: rbox
              lane-bias-box: lbbox
              lane-c11-registry-box: regbox
              lane-actuators-box: actbox
              evo-controller: ctrl
              active-strategy: init
              host-probe: probe-fn)
          CausalAscentGovernorProto.)))
