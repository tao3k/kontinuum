;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production `kontinuum-serve` Live Open-Cadence Self-Evolution, Physical
;;; KV-DRAM Lane Actuator, Turn-Quiescent Tile-Crucible Calibration & Ensemble
;;; mTLS Federated Bootstrap (`server/scheduler-plane/cadence-evolution-bootstrap.ss`,
;;; ADR-0074 ).
;;;
;;; Unifies on EVERY running `kontinuum-serve` instance (dense OR MoE):
;;;   1. Lock-free `wave-meter` receiving every decode wave from `scheduler-core.ss`
;;;      via `register-wave-observer!`.
;;;   2. Autonomous `self-evolution` stage (`make-controller-evolution-stage`) with
;;;      optional cross-restart fail-closed JSON lineage recovery
;;;      (`KONTINUUM_EVOLUTION_LINEAGE_PATH`).
;;;   3. Open `host-lane-actuators` stage (`make-host-lane-actuator-stage`) wired
;;;      to live C11 KV Arena (`make-kv-dram-lane-actuator`) scaling DRAM KV block
;;;      caps dynamically from evolved `'kv-paged` weights & host-safe headroom.
;;;   4. Optional `crucible-pareto-calibration` stage (`make-crucible-pareto-cadence-stage`)
;;;      observing batch-regime Pareto drift, running shadow `Kernel.tile-crucible`
;;;      adaptation off the GPU hot path, promoting strictly at turn-quiescent
;;;      boundaries, and coupling `.set-on-rollback!` with `quiescent-coord-rollback!`.
;;;   5. Optional encrypted mTLS federated strategy shadow-eval + gossip stage AND
;;;      `R2-2` homogeneous-silicon FNV-1a-sealed `tile-catalog` capsule gossip stage
;;;      when a `serve-ensemble-handle` (or `crucible-federated-inbox`) is active.
;;; ZERO hardcoded machine specs, GiB floors, model names, or fixed cadence counts.

(import (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        (only-in :clan/poo/object .o .@ .call .mix .has? object?)
        :std/sync/atomic
        :std/time/time
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        (only-in :tao3k/kontinuum/std/contracts/evolution-controller-capability
                 make-evolution-controller-capability
                 register-evolution-controller-capability!
                 unregister-evolution-controller-capability!
                 active-evolution-controller-handle)
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/workload-feedback-mutator
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/reasoning/temporal-causality/store
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-serve-dynamic-config-runtime)
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/stage
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/gossip
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-core
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export default-server-lane-weights
        compute-dynamic-host-reserve-bytes
        build-server-cadence-orchestrator
        start-server-cadence-evolution!
        server-evolution-controller
        shutdown-server-cadence-evolution!)

;; Open baseline 5-lane allocation including physical `'kv-paged` lane (sums to 100).
(def default-server-lane-weights
  '((amx-pretrans   . 35)
    (spec-tree      . 15)
    (cow-prefix     . 20)
    (lookahead-ring . 10)
    (kv-paged       . 20)))

(def (server-evolution-controller)
  (active-evolution-controller-handle))

(def *cadence-evolution-enabled* (make-parameter #t))
(def *cadence-async-enabled* (make-parameter #t))
(def *crucible-cadence-enabled* (make-parameter #t))
(def *host-reserve-override-mb* (make-parameter 0))
(def *evolution-cadence-waves* (make-parameter 8))
(def *evolution-actuator-every* (make-parameter 8))
(def *evolution-max-wave-us* (make-parameter 0))
(def *evolution-adaptive-max-waves* (make-parameter 0))
(def *evolution-ema-alpha-x100* (make-parameter 100))
(def *kv-dram-lane-min-blocks* (make-parameter 4))
(def *kv-dram-lane-max-blocks* (make-parameter 0))

;; Hardware-derived default host reserve (15% of live detected unified RAM,
;; or explicit `override-mb` / `*host-reserve-override-mb*` — ZERO hardcoded GiB floor!).
(def (compute-dynamic-host-reserve-bytes (override-mb : :integer := 0)) => :integer
  (let* ((param-mb (let ((v (*host-reserve-override-mb*)))
                     (if (and (integer? v) (> v 0)) (:- v :integer) 0)))
         (env-mb (if (> override-mb 0) override-mb param-mb))
         (mib    1048576))
    (if (> env-mb 0)
      (* env-mb mib)
      (let* ((ram-mb (:- (host-hw-ram-mb) :integer))
             (eff-mb (if (> ram-mb 0) ram-mb 4096))
             (min-b  (* 256 mib))
             (pct-b  (quotient (* eff-mb mib 15) 100)))
        (if (> pct-b min-b) pct-b min-b)))))

;; Construct an autonomous, zero-hardcode `CadenceOrchestratorProto.` +
;; `self-evolution-controller` bound to a live `server-state` (or explicit arena
;; + probes for isolated multi-instance tests). Returns `(values orch ctrl)`.
(def (build-server-cadence-orchestrator
       (st : server-state)
       (ens-hdl #f)
       cadence-waves:    (cadence-waves #f)
       actuator-every:   (actuator-every 1)
       lineage-path:     (lineage-path #f)
       reserve-bytes:    (reserve-bytes #f)
       kv-min-blocks:    (kv-min-blocks #f)
       kv-max-blocks:    (kv-max-blocks #f)
       radix-bytes-per-entry: (radix-bytes-per-entry #f)
       radix-min-entries:     (radix-min-entries 0)
       radix-max-entries:     (radix-max-entries 256)
       spec-bytes-per-token:  (spec-bytes-per-token #f)
       spec-min-window:       (spec-min-window 1)
       spec-max-window:       (spec-max-window 15)
       on-spec-window-update!: (on-spec-window-update! #f)
       lookahead-bytes-per-slab:    (lookahead-bytes-per-slab #f)
       lookahead-min-slabs:         (lookahead-min-slabs 8)
       lookahead-max-slabs:         (lookahead-max-slabs 256)
       on-lookahead-slabs-update!:  (on-lookahead-slabs-update! #f)
       amx-bytes-per-token:         (amx-bytes-per-token #f)
       amx-min-chunk:               (amx-min-chunk 32)
       amx-max-chunk:               (amx-max-chunk 256)
       on-amx-chunk-update!:        (on-amx-chunk-update! #f)
       probe-fn:         (probe-fn #f)
       usable-bytes-fn:  (usable-bytes-fn #f)
       floor-bytes-fn:   (floor-bytes-fn #f)
       mutators:         (mutators (append default-evolution-mutators
                                           (list (make-default-tri-subsystem-mutator))))
       extra-metrics-fn: (extra-metrics-fn #f)
       emmu-vm-stats-fn: (emmu-vm-stats-fn #f)
       emmu-vm:          (emmu-vm #f)
       emmu-vm-epoch-fn: (emmu-vm-epoch-fn #f)
       emmu-min-budget-bytes: (emmu-min-budget-bytes 0)
       emmu-max-budget-bytes: (emmu-max-budget-bytes 0)
       emmu-base-stratum-bps: (emmu-base-stratum-bps 2000)
       on-emmu-budget-update!: (on-emmu-budget-update! #f)
       on-stratum-threshold-update!: (on-stratum-threshold-update! #f)
       vpt-migration-stage: (vpt-migration-stage #f)
       enable-crucible-cadence?: (enable-crucible-cadence? #f)
       crucible-coordinator:     (crucible-coordinator #f)
       crucible-cadence-every:   (crucible-cadence-every #f)
       crucible-drift-bps:       (crucible-drift-bps 11500)
       crucible-hysteresis:      (crucible-hysteresis 2)
       crucible-cooldown:        (crucible-cooldown 4)
       crucible-expected-us-fn:  (crucible-expected-us-fn #f)
       crucible-preset-selector: (crucible-preset-selector default-regime-crucible-preset)
       crucible-actuator:           (crucible-actuator #f)
       crucible-persist-bundle-dir: (crucible-persist-bundle-dir #f)
       crucible-dynamic-config:     (crucible-dynamic-config #f)
       crucible-federated-inbox:    (crucible-federated-inbox #f)
       crucible-federated-broadcast-fn: (crucible-federated-broadcast-fn #f)
       lane-weights:     (lane-weights #f)
       ema-alpha-x100:   (ema-alpha-x100 #f)
       max-wave-us:      (max-wave-us #f)
       adaptive-max-waves: (adaptive-max-waves #f)
       regime-memory?:   (regime-memory? #t)
       guards:           (guards '())
       extra-actuators:  (extra-actuators '())
       peer-dids:        (peer-dids '())
       epoch-fn:         (epoch-fn #f)
       gossip-every:     (gossip-every 1)
       wire-metrics?:    (wire-metrics? #f))
  (using (s st :- server-state)
    (let* ((mib          1048576)
           (min-res      (if (and (integer? reserve-bytes) (> reserve-bytes 0))
                           (:- reserve-bytes :integer)
                           (compute-dynamic-host-reserve-bytes)))
           (eff-cad      (if (and (fixnum? cadence-waves) (fx> cadence-waves 0))
                           cadence-waves
                           (let ((v (*evolution-cadence-waves*)))
                             (if (and (fixnum? v) (fx> v 0)) v 8))))
           (eff-lin      (or lineage-path
                             (let ((p (host-env-get "KONTINUUM_EVOLUTION_LINEAGE_PATH" #f)))
                               (and (string? p) (fx> (string-length p) 0) p))))
           (eff-min-blk  (if (and (integer? kv-min-blocks) (> kv-min-blocks 0))
                           (:- kv-min-blocks :integer)
                           (let ((v (*kv-dram-lane-min-blocks*)))
                             (if (and (integer? v) (> v 0)) (:- v :integer) 4))))
           (eff-max-blk  (if (and (integer? kv-max-blocks) (> kv-max-blocks 0))
                           (:- kv-max-blocks :integer)
                           (let ((v (*kv-dram-lane-max-blocks*)))
                             (if (and (integer? v) (> v 0))
                               (:- v :integer)
                               (max 64 (* 4 s.arena-blocks))))))
           (eff-radix-bpe (if (and (integer? radix-bytes-per-entry) (> radix-bytes-per-entry 0))
                            (:- radix-bytes-per-entry :integer)
                            (max 4096 (* 4 s.bytes-per-block))))
           (eff-spec-bpt  (if (and (integer? spec-bytes-per-token) (> spec-bytes-per-token 0))
                            (:- spec-bytes-per-token :integer)
                            (max 4096 (* 2 s.bytes-per-block))))
           (eff-spec-cb   (or on-spec-window-update!
                              (lambda ((w : :fixnum))
                                (unless (string=? (self-spec-mode) "off")
                                  (set-self-spec-window-cap! w)))))
           (eff-la-bps    (if (and (integer? lookahead-bytes-per-slab) (> lookahead-bytes-per-slab 0))
                            (:- lookahead-bytes-per-slab :integer)
                            (max 4096 s.bytes-per-block)))
           (eff-la-cb     (or on-lookahead-slabs-update!
                              (lambda ((sl : :fixnum))
                                (when (kv-async-prefetch-enabled?)
                                  (set-kv-slice-slabs-cap! sl)))))
           (eff-amx-bpt   (if (and (integer? amx-bytes-per-token) (> amx-bytes-per-token 0))
                            (:- amx-bytes-per-token :integer)
                            (max 4096 s.bytes-per-block)))
           (eff-amx-cb    (or on-amx-chunk-update!
                              (lambda ((ck : :fixnum))
                                (set-adaptive-prefill-chunk-cap! ck))))
           (eff-usable   (or usable-bytes-fn
                             (lambda ()
                               (let ((bmb (memory-governor-budget-mb)))
                                 (if (fx> bmb 0)
                                   (* bmb mib)
                                   (* (max 1024 (:- (host-hw-ram-mb) :integer)) mib))))))
           (eff-floor    (or floor-bytes-fn
                             (lambda ()
                               (+ (* (host-process-rss-kb) 1024)
                                  (if s.engine
                                    (* (c-kont-engine-mmap-resident-kb s.engine) 1024)
                                    0)))))
           (eff-epoch    (or epoch-fn
                             (lambda () (inexact->exact (floor (host-clock-now-s))))))
           (init-lw      (cond
                          ((pair? lane-weights) lane-weights)
                          (emmu-vm '((amx-pretrans   . 25)
                                     (spec-tree      . 15)
                                     (cow-prefix     . 15)
                                     (lookahead-ring . 15)
                                     (kv-paged       . 15)
                                     (emmu-vm        . 15)))
                          (else default-server-lane-weights)))
           (active-lw-b  (make-atomic-box init-lw))
           (active-res-b (make-atomic-box min-res))
           (init-strat   (.mix (.o name: 'live-server-baseline
                                   lane-weights: init-lw
                                   cooldown-epochs: 2
                                   host-reserve-bytes: min-res
                                   predicted-host-avail-bytes: (max min-res (eff-usable)))
                               OverclockStrategyCandidate.))
           (eff-max-wus  (if (and (integer? max-wave-us) (> max-wave-us 0))
                           (:- max-wave-us :integer)
                           (let ((v (*evolution-max-wave-us*)))
                             (if (and (integer? v) (> v 0)) (:- v :integer) 0))))
           (eff-guards   (if (> eff-max-wus 0)
                           (append guards (list (make-wave-latency-sla-guard eff-max-wus)))
                           guards))
           (eff-ad-max   (if (and (fixnum? adaptive-max-waves) (fx> adaptive-max-waves 0))
                           adaptive-max-waves
                           (let ((v (*evolution-adaptive-max-waves*)))
                             (if (and (fixnum? v) (fx> v 0)) v 0))))
           (adapt-ctrl   (and (fx> eff-ad-max eff-cad)
                              (make-adaptive-cadence-controller eff-cad eff-ad-max)))
           (reg-rules    (let lp ((ms mutators))
                           (cond
                            ((null? ms) '())
                            ((and (object? (car ms)) (.has? (car ms) rules) (pair? (.@ (car ms) rules)))
                             (:- (.@ (car ms) rules) :list))
                            (else (lp (cdr ms))))))
           (regime-mem   (and regime-memory? (pair? reg-rules)
                              (make-regime-champion-memory reg-rules)))
           (eff-mutators (if regime-mem
                           (append mutators (list regime-mem))
                           mutators))
           (ctrl         (new-self-evolution-controller init-strat min-res 1 eff-mutators eff-guards))
           (apply-fn!    (lambda (strat)
                           (let ((nr (max min-res (:- (.@ strat host-reserve-bytes) :integer)))
                                 (lw (strategy-lane-weights strat)))
                             (atomic-box-set! active-res-b nr (memory-order release))
                             (when (pair? lw) (atomic-box-set! active-lw-b lw (memory-order release)))
                             (hash ("applied_name"       (:- (.@ strat name) :symbol))
                                   ("host_reserve_bytes" nr)
                                   ("lane_weights"       lw)))))
           (wm-stage     (make-wave-meter-stage 'wave-meter))
           (kv-act       (make-kv-dram-lane-actuator
                           s.arena s.bytes-per-block eff-min-blk eff-max-blk 'kv-paged))
           (radix-act    (make-cow-prefix-radix-actuator
                           s.radix eff-radix-bpe radix-min-entries radix-max-entries 'cow-prefix))
           (spec-act     (make-spec-tree-budget-actuator
                           eff-spec-bpt eff-spec-cb spec-min-window spec-max-window 'spec-tree))
           (la-act       (make-lookahead-prefetch-actuator
                           eff-la-bps eff-la-cb lookahead-min-slabs lookahead-max-slabs 'lookahead-ring))
           (amx-act      (make-amx-prefill-chunk-actuator
                           eff-amx-bpt eff-amx-cb amx-min-chunk amx-max-chunk 'amx-pretrans))
           (emmu-st14    (and emmu-vm (make-u64vector 14 0)))
           (emmu-read!   (lambda ()
                           (if (and emmu-vm emmu-st14 (= (residency-vm-stats! emmu-vm emmu-st14) 1))
                             emmu-st14
                             #f)))
           (emmu-pin-fn  (lambda ()
                           (let ((v (emmu-read!)))
                             (if v (:- (u64vector-ref v 4) :integer) 0))))
           (eff-emmu-max (cond
                          ((and (integer? emmu-max-budget-bytes) (> emmu-max-budget-bytes 0))
                           (:- emmu-max-budget-bytes :integer))
                          (emmu-vm (max 1 (eff-usable)))
                          (else 0)))
           (eff-emmu-cb  (lambda ((budget : :integer) (pressure : :fixnum))
                           (when emmu-vm
                             (let* ((pin   (emmu-pin-fn))
                                    (exp-b (if (> budget pin) (- budget pin) 0)))
                               (let-values (((cpu-ep gpu-ep)
                                             (if (procedure? emmu-vm-epoch-fn)
                                               (emmu-vm-epoch-fn)
                                               (values 1 1))))
                                 (residency-vm-set-budget! emmu-vm exp-b cpu-ep gpu-ep))))
                           (when (procedure? on-emmu-budget-update!)
                             (on-emmu-budget-update! budget pressure))))
           (eff-stratum-cb (lambda ((abps : :integer) (pressure : :fixnum))
                             (let ((vpt-bps 0))
                               (when vpt-migration-stage
                                 (.call vpt-migration-stage .update-pressure! abps pressure)
                                 (let ((vs (and (object? vpt-migration-stage)
                                                (.has? vpt-migration-stage .snapshot)
                                                (.call vpt-migration-stage .snapshot))))
                                   (when (hash-table? vs)
                                     (set! vpt-bps
                                       (compute-vpt-demote-pressure-bps
                                         (:- (or (hash-get vs "demotions_to_compact_total") 0) :fixnum)
                                         (:- (or (hash-get vs "promotions_to_hot_total") 0) :fixnum)
                                         (:- (or (hash-get vs "runs_total") 0) :fixnum))))))
                               (publish-het-spillover-signal! pressure vpt-bps))
                             (when (procedure? on-stratum-threshold-update!)
                               (on-stratum-threshold-update! abps pressure))))
           (emmu-act     (and emmu-vm
                              (make-emmu-expert-vm-budget-actuator
                                emmu-pin-fn eff-emmu-cb
                                (if (and (integer? emmu-min-budget-bytes) (> emmu-min-budget-bytes 0))
                                  (:- emmu-min-budget-bytes :integer)
                                  0)
                                eff-emmu-max
                                'emmu-vm
                                (if (and (integer? emmu-base-stratum-bps) (> emmu-base-stratum-bps 0))
                                  (:- emmu-base-stratum-bps :integer)
                                  2000)
                                eff-stratum-cb)))
           (eff-emmu-fn  (or emmu-vm-stats-fn
                             (and emmu-vm
                                  (lambda ()
                                    (let ((v (emmu-read!)))
                                      (if v
                                        (hash ("emmu_vm_prefetch_hits" (u64vector-ref v 12))
                                              ("emmu_vm_evictions"     (u64vector-ref v 13)))
                                        #f))))))
           (cum-keys     '("kv_dram_hits"
                           "kv_dram_misses"
                           "radix_evicted_total"
                           "spec_drafted_tokens"
                           "spec_accepted_tokens"
                           "causal_kv_invalidations"
                           "kv_pf_partial_waits"
                           "kv_pf_zero_stall_hits"
                           "prefill_chunk_clamped_waves"
                           "emmu_vm_evictions"
                           "emmu_vm_prefetch_hits"
                           "vpt_demotions_to_compact"
                           "vpt_promotions_to_hot"
                           "vpt_hysteresis_blocks"))
           (eff-alpha    (if (and (integer? ema-alpha-x100) (> ema-alpha-x100 0))
                           (:- ema-alpha-x100 :integer)
                           (let ((v (*evolution-ema-alpha-x100*)))
                             (if (and (integer? v) (> v 0)) (:- v :integer) 100))))
           (base-xmet    (or extra-metrics-fn
                             (make-delta-metrics-sampler
                               (lambda ()
                                 (let* ((sm  (self-spec-metrics))
                                        (pf  (prefill-coalescer-metrics))
                                        (rx  (:- (.call radix-act .snapshot) :t))
                                        (em  (and (procedure? eff-emmu-fn)
                                                  (eff-emmu-fn)))
                                        (em-ev (if (hash-table? em) (or (hash-get em "emmu_vm_evictions") 0) 0))
                                        (em-ph (if (hash-table? em) (or (hash-get em "emmu_vm_prefetch_hits") 0) 0))
                                        (vs  (and (object? vpt-migration-stage)
                                                  (.has? vpt-migration-stage .snapshot)
                                                  (.call vpt-migration-stage .snapshot)))
                                        (vd  (if (hash-table? vs) (or (hash-get vs "demotions_to_compact_total") 0) 0))
                                        (vp  (if (hash-table? vs) (or (hash-get vs "promotions_to_hot_total") 0) 0))
                                        (vh  (if (hash-table? vs) (or (hash-get vs "hysteresis_blocks_total") 0) 0)))
                                   (hash ("kv_dram_hits"                (emmu-arena-dram-pool-hits s.arena))
                                         ("kv_dram_misses"              (emmu-arena-dram-pool-misses s.arena))
                                         ("radix_live_entries"          (radix-live-entries s.radix))
                                         ("radix_evicted_total"         (or (and (hash-table? rx)
                                                                                 (hash-get rx "evicted_total"))
                                                                            0))
                                         ("spec_drafted_tokens"         (or (hash-get sm "drafted_tokens") 0))
                                         ("spec_accepted_tokens"        (or (hash-get sm "accepted_tokens") 0))
                                         ("causal_kv_invalidations"     (fact-store-selective-invalidations s.facts))
                                         ("kv_pf_partial_waits"         (atomic-fxbox-ref *kv-pf-partial-waits* (memory-order acquire)))
                                         ("kv_pf_zero_stall_hits"       (atomic-fxbox-ref *kv-pf-zero-stall-hits* (memory-order acquire)))
                                         ("prefill_chunk_clamped_waves" (or (and (hash-table? pf)
                                                                                 (hash-get pf "adaptive_chunk_waves_clamped"))
                                                                            0))
                                         ("emmu_vm_evictions"           em-ev)
                                         ("emmu_vm_prefetch_hits"       em-ph)
                                         ("vpt_demotions_to_compact"    vd)
                                         ("vpt_promotions_to_hot"       vp)
                                         ("vpt_hysteresis_blocks"       vh))))
                               cum-keys)))
           (eff-xmetrics (if (< eff-alpha 100)
                           (make-ema-metrics-filter base-xmet eff-alpha cum-keys)
                           base-xmet))
           (evo-stage    (make-controller-evolution-stage
                           ctrl (:- (.@ wm-stage meter) wave-window-meter)
                           apply-fn! eff-cad eff-lin probe-fn #f
                           (lambda () s.linear-0ulp?) 'self-evolution #f eff-xmetrics adapt-ctrl regime-mem))
           (base-acts    (if emmu-act
                           (list kv-act radix-act spec-act la-act amx-act emmu-act)
                           (list kv-act radix-act spec-act la-act amx-act)))
           (act-stage    (make-host-lane-actuator-stage
                           (append base-acts extra-actuators)
                           eff-usable eff-floor
                           (lambda () (atomic-box-ref active-lw-b (memory-order acquire)))
                           (lambda () (atomic-box-ref active-res-b (memory-order acquire)))
                           probe-fn actuator-every 'host-lane-actuators))
           (eff-cr-en?   (if enable-crucible-cadence? #t #f))
           (eff-cr-cad   (if (and (fixnum? crucible-cadence-every) (fx> crucible-cadence-every 0))
                           crucible-cadence-every
                           eff-cad))
           (eff-cr-dcfg  (or crucible-dynamic-config
                             (active-serve-dynamic-config-runtime)))
           (_sync-cr-cfg (when (and eff-cr-en? eff-cr-dcfg)
                           (with-catch
                             (lambda (e)
                               (display (string-append "[cadence-bootstrap] crucible config sync fault: "
                                                       (error-message e) "\n")
                                        (host-console-error-port)))
                             (lambda ()
                               (sync-quiescent-crucible-from-config-runtime!
                                 eff-cr-dcfg
                                 coordinator:  crucible-coordinator
                                 override-dir: crucible-persist-bundle-dir)))))
           (cruc-stage   (and eff-cr-en?
                              (make-crucible-pareto-cadence-stage
                                coordinator:            crucible-coordinator
                                cadence-events:         eff-cr-cad
                                drift-threshold-bps:    crucible-drift-bps
                                hysteresis-windows:     crucible-hysteresis
                                cooldown-windows:       crucible-cooldown
                                expected-wave-us-fn:    crucible-expected-us-fn
                                probe-fn:               probe-fn
                                regime-preset-selector: crucible-preset-selector
                                actuator:               crucible-actuator
                                persist-bundle-dir:     crucible-persist-bundle-dir
                                dynamic-config-rt:      eff-cr-dcfg)))
           (_bind-rb     (when cruc-stage
                           (bind-evolution-rollback-to-crucible! evo-stage cruc-stage)))
           (eff-fc-inbox (cond
                           ((federated-tile-catalog-inbox? crucible-federated-inbox)
                            crucible-federated-inbox)
                           ((and eff-cr-en? (serve-ensemble-handle? ens-hdl))
                            (make-federated-tile-catalog-inbox
                              (serve-ensemble-handle-did ens-hdl) 16))
                           (else #f)))
           (eff-peers    (if (pair? peer-dids)
                           peer-dids
                           (parse-ensemble-federated-peers-env)))
           (fc-stage     (and eff-fc-inbox
                              (make-crucible-federated-gossip-stage
                                eff-fc-inbox
                                coordinator:       crucible-coordinator
                                dynamic-config-rt: eff-cr-dcfg
                                trusted-peer-dids: eff-peers
                                cadence-events:    (fxmax 1 gossip-every)
                                broadcast-fn:      crucible-federated-broadcast-fn)))
           (stages-1     (if vpt-migration-stage
                           (list wm-stage evo-stage act-stage vpt-migration-stage)
                           (list wm-stage evo-stage act-stage)))
           (stages-2     (if cruc-stage
                           (append stages-1 (list cruc-stage))
                           stages-1))
           (init-stages  (if fc-stage
                           (append stages-2 (list fc-stage))
                           stages-2))
           (orch         (make-cadence-orchestrator
                           #f init-stages wire-metrics?)))
      (when (serve-ensemble-handle? ens-hdl)
        (attach-ensemble-federated-evolution!
          ens-hdl ctrl orch peer-dids eff-epoch gossip-every regime-mem))
      (values orch ctrl))))

;; Production `bin/kontinuum-serve.ss` startup hook: installs live wave-meter +
;; self-evolution + KV DRAM physical lane actuator + optional mTLS federation,
;; and binds `register-wave-observer!` + `/metrics` atomically.
(def (start-server-cadence-evolution! (st : server-state) (ens-hdl #f))
  (if (not (*cadence-evolution-enabled*))
    #f
    (let* ((act-raw   (*evolution-actuator-every*))
           (act-every (if (and (integer? act-raw) (> act-raw 0)) (:- act-raw :integer) 8))
           (async?    (if (*cadence-async-enabled*) #t #f))
           (cruc-en?  (if (*crucible-cadence-enabled*) #t #f)))
      (let-values (((orch ctrl)
                    (build-server-cadence-orchestrator
                      st ens-hdl
                      actuator-every:           act-every
                      enable-crucible-cadence?: cruc-en?
                      wire-metrics?:            #t)))
        (register-evolution-controller-capability!
          (make-evolution-controller-capability 'server.cadence-evolution ctrl))
        (install-cadence-orchestrator! orch register-wave-observer! async?: async?)
        orch))))

;; Strictly idempotent zero-leak teardown called BEFORE `c-kont-arena-destroy`.
(def (shutdown-server-cadence-evolution!) => :void
  (unregister-evolution-controller-capability!)
  (reset-het-spillover-signal!)
  (shutdown-cadence-orchestrator!)
  (void))
