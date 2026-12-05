;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: Two-Level Host-Safe Overclock Load
;;; Balancer & Live Three-Cadence Causal-ASCENT-Self-Evolution Governor
;;; (`runtime/residency/host-load-balancer.ss`).
;;;
;;; Cleanly composes three independent runtime domain modules:
;;;   1. `:tao3k/kontinuum/runtime/residency/c4-lazy-loader` (Fast C11/Metal substrate)
;;;   2. `:tao3k/kontinuum/runtime/temporal-causality/expert-trigger` (Medium Cadence)
;;;   3. `:tao3k/kontinuum/runtime/evolution/self-evolution-loop` (Slow Self-Evolution)
;;; ZERO HTTP/SSE/server coupling!

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/runtime/temporal-causality/expert-trigger
        :tao3k/kontinuum/runtime/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop
        :tao3k/kontinuum/runtime/residency/c4-lazy-loader)

(export (import: :tao3k/kontinuum/runtime/temporal-causality/expert-trigger)
        (import: :tao3k/kontinuum/runtime/evolution/overclock-pareto)
        (import: :tao3k/kontinuum/runtime/evolution/self-evolution-loop)
        rebalance-overclock-lanes
        compute-host-safe-headroom-bytes
        CausalAscentGovernorProto.
        make-causal-ascent-governor-proto)

;;; =========================================================================
;;; 1. Outer & Inner Host-Safe Overclock Load Balancing Math
;;; =========================================================================

(def (compute-host-safe-headroom-bytes (usable-bytes : :integer)
                                       (floor-bytes : :integer)
                                       (host-avail-bytes : :integer)
                                       (host-reserve-bytes : :integer)
                                       (vm-pressure-level : :fixnum))
  => :integer
  (:- (c-kont-lazy-host-safe-headroom
        usable-bytes floor-bytes host-avail-bytes host-reserve-bytes vm-pressure-level)
      :integer))

;; Inner-loop 4-lane marginal-return load balancer (5% base floor/lane + 80% proportional; sum == 100%).
(def (rebalance-overclock-lanes (amx-score : :fixnum)
                                (spec-score : :fixnum)
                                (prefix-score : :fixnum)
                                (miss-score : :fixnum))
  => :list
  (let* ((s0  (max 0 amx-score))
         (s1  (max 0 spec-score))
         (s2  (max 0 prefix-score))
         (s3  (max 0 miss-score))
         (tot (+ s0 s1 s2 s3)))
    (if (<= tot 0)
      '(45 20 25 10)
      (let* ((d0  (quotient (* s0 80) tot))
             (d1  (quotient (* s1 80) tot))
             (d2  (quotient (* s2 80) tot))
             (d3  (quotient (* s3 80) tot))
             (rem (- 80 (+ d0 d1 d2 d3))))
        (list (+ 5 d0 rem) (+ 5 d1) (+ 5 d2) (+ 5 d3))))))

;;; =========================================================================
;;; 2. Native Prototype `CausalAscentGovernorProto. @ HeadroomGovernorProto.`
;;; =========================================================================

(def (%floor-ids-from-stratum stratum-proto) => :list
  (map car (:- (.@ stratum-proto floor-strata) :list)))

(def (%all-ids-from-stratum stratum-proto) => :list
  (map car (:- (.call stratum-proto .load-plan) :list)))

(def (%blend-scores (workload : :list) (evolved-bias : :list)) => :list
  (if (and (list? evolved-bias) (= (length evolved-bias) 4))
    (list (+ (list-ref workload 0) (list-ref evolved-bias 0))
          (+ (list-ref workload 1) (list-ref evolved-bias 1))
          (+ (list-ref workload 2) (list-ref evolved-bias 2))
          (+ (list-ref workload 3) (list-ref evolved-bias 3)))
    workload))

(.def (CausalAscentGovernorProto. self [HeadroomGovernorProto.])
  host-reserve-bytes: (* 4 1024 1048576)
  host-reserve-box: #f
  lane-bias-box: #f
  evo-controller: #f
  host-probe: #f
  active-strategy: OverclockStrategyCandidate.
  .current-host-reserve:
    (lambda ()
      (let ((rb (.@ self host-reserve-box)))
        (if (box? rb) (:- (unbox rb) :integer) (:- (.@ self host-reserve-bytes) :integer))))
  .probe-host:
    (lambda ()
      (let ((p (.@ self host-probe)))
        (if p
          (p)
          (values (:- (c-kont-hw-available-ram-bytes) :integer)
                  (:- (c-kont-hw-vm-pressure-level) :fixnum)))))
  .analyze-causal-triggers:
    (lambda (pinned-ids causal-edges active-seeds retracted-seeds stable-hot-ids)
      (let ((sp (.@ self stratum)))
        (ascent-analyze-causal-experts
          (%all-ids-from-stratum sp)
          (%floor-ids-from-stratum sp)
          pinned-ids causal-edges active-seeds retracted-seeds stable-hot-ids)))
  .rebalance-lanes:
    (lambda (amx-score spec-score prefix-score miss-score)
      (rebalance-overclock-lanes amx-score spec-score prefix-score miss-score))
  .evolve-strategy:
    (lambda (candidates)
      (evolve-overclock-strategy
        (.@ self active-strategy)
        candidates
        (.call self .current-host-reserve)))
  ;; Live Slow-Cadence Actuator: commits evolved strategy directly into Plane-3 C11
  ;; `cooldown_epochs` + live `host-reserve-box` (clamped >= floor) + live 4-lane bias!
  .apply-evolved-strategy!:
    (lambda (strat)
      (let* ((h       (.@ self handle))
             (min-res (:- (.@ self host-reserve-bytes) :integer))
             (new-cd  (max 1 (:- (.@ strat cooldown-epochs) :fixnum)))
             (new-res (max min-res (:- (.@ strat host-reserve-bytes) :integer)))
             (new-lb  (list (:- (.@ strat amx-pretrans-pct) :fixnum)
                            (:- (.@ strat spec-tree-pct) :fixnum)
                            (:- (.@ strat cow-prefix-pct) :fixnum)
                            (:- (.@ strat lookahead-ring-pct) :fixnum))))
        (c4-lazy-handle-set-cooldown-epochs! h new-cd)
        (let ((rb (.@ self host-reserve-box)))
          (when (box? rb) (set-box! rb new-res)))
        (let ((lb (.@ self lane-bias-box)))
          (when (box? lb) (set-box! lb new-lb)))
        (hash ("applied_name"       (:- (.@ strat name) :symbol))
              ("cooldown_epochs"    (c4-lazy-handle-cooldown-epochs h))
              ("host_reserve_bytes" new-res)
              ("lane_bias_pct"      new-lb))))
  ;; Build a real live Fast+Medium `overclock-telemetry-window` directly from Plane-3 C11 + OS host probe!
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
  ;; Execute one full Slow-Cadence Self-Evolution closed-loop step against live Plane-3 C11!
  .run-self-evolution-step!:
    (lambda ((obs-tok-s : :integer) (extra-candidates : :list := '()) (override-ulp0? 'auto))
      (let* ((ctrl (:- (.@ self evo-controller) self-evolution-controller))
             (win  (.call self .sample-telemetry-window obs-tok-s override-ulp0?)))
        (self-evolution-step!
          ctrl win extra-candidates
          (lambda (s) (.call self .apply-evolved-strategy! s)))))
  .evolution-snapshot:
    (lambda ()
      (let* ((ctrl (:- (.@ self evo-controller) self-evolution-controller))
             (h    (.@ self handle))
             (snap (self-evolution-controller-snapshot ctrl)))
        (hash-put! snap "live_c11_cooldown_epochs" (c4-lazy-handle-cooldown-epochs h))
        (hash-put! snap "live_host_reserve_bytes"  (.call self .current-host-reserve))
        (hash-put! snap "live_lane_bias_pct"       (let ((lb (.@ self lane-bias-box)))
                                                     (if (box? lb) (unbox lb) '(45 20 25 10))))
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
               (eff-scores  (if (and (box? lb-box) (list? (unbox lb-box)))
                              (%blend-scores workload-scores (unbox lb-box))
                              workload-scores))
               (h-safe      (compute-host-safe-headroom-bytes
                              usable floor-b host-avail reserve-b host-pressure))
               (lane-pcts   (rebalance-overclock-lanes
                              (list-ref eff-scores 0) (list-ref eff-scores 1)
                              (list-ref eff-scores 2) (list-ref eff-scores 3)))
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
              (let ((lanes (list (cons +oc-lane-amx-pretrans+ (list-ref lane-pcts 0))
                                 (cons +oc-lane-spec-tree+    (list-ref lane-pcts 1))
                                 (cons +oc-lane-cow-prefix+   (list-ref lane-pcts 2))
                                 (cons +oc-lane-lookahead+    (list-ref lane-pcts 3)))))
                (for-each
                  (lambda (ln)
                    (let ((d (quotient (* room (cdr ln)) 100)))
                      (when (and (> d 0) (c4-lazy-handle-alloc-overclock! h (car ln) d))
                        (set! added-b (+ added-b d)))))
                  lanes))
              (when (and (> added-b 0) (eq? action 'steady))
                (set! action 'balanced-overclock-up))))
          (let* ((sync-n (c4-lazy-handle-sync-hot-pool! h))
                 (t-end  (c4-lazy-handle-telemetry h)))
            (hash ("action"                 action)
                  ("host_avail_bytes"       host-avail)
                  ("host_pressure_level"    host-pressure)
                  ("host_safe_headroom"     h-safe)
                  ("host_reserve_bytes"     reserve-b)
                  ("c11_cooldown_epochs"    (c4-lazy-handle-cooldown-epochs h))
                  ("lane_weights_pct"       lane-pcts)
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
                                        (cooldown-epochs : :fixnum := 2))
  (let* ((h     (c4-model-lazy-attach-stratum!
                  model stratum-proto usable-bytes
                  rolling-window-layers active-batch-cap cooldown-epochs))
         (init-cd (max 1 cooldown-epochs))
         (init  (.mix (.o name: 'baseline
                          cooldown-epochs: init-cd
                          host-reserve-bytes: reserve-bytes
                          predicted-host-avail-bytes: (max reserve-bytes usable-bytes))
                      OverclockStrategyCandidate.))
         (ctrl  (new-self-evolution-controller init reserve-bytes 1))
         (rbox  (box reserve-bytes))
         (lbbox (box #f)))
    (.mix (.o stratum: stratum-proto
              handle: h
              host-reserve-bytes: reserve-bytes
              host-reserve-box: rbox
              lane-bias-box: lbbox
              evo-controller: ctrl
              active-strategy: init
              host-probe: probe-fn)
          CausalAscentGovernorProto.)))
