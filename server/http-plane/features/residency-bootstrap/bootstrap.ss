;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/residency-bootstrap/bootstrap
;;; Feature:   Single-Machine Low-Memory Floor & Dual-Track Co-Residency Bootstrap
;;;            (`REQ-DELC-26`):
;;;   - Probes real host physical RAM & available headroom via `host-os-probe`.
;;;   - Creates the single-authority `MemoryFloorGovernor`, admits the primary
;;;     generative track (`'primary-gen`), binds `memory-governor`, `delc-session`,
;;;     and process default telemetry to the SAME governor instance.
;;;   - Gates auxiliary decision-head track mounting AND external draft mounting
;;;     strictly through `MemoryFloorGovernor` admission BEFORE allocating a second
;;;     Metal session; fails closed cleanly without OOM/swap thrash when host RAM
;;;     or the 5 GiB floor cannot safely co-host two models.
;;; Strictly ZERO direct C/FFI imports, ZERO unguarded mutex locks, ZERO `:t`/`Any`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/mixed-precision-expert-pool
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/runtime/residency/cold-kv-subbit-compactor
        :tao3k/kontinuum/runtime/residency/active-dram-fabric
        :tao3k/kontinuum/runtime/residency/dram-compositional-frame-fabric
        :tao3k/kontinuum/runtime/residency/dram-tier-cascade-coordinator
        :tao3k/kontinuum/runtime/residency/device-shadow-anchor-bridge
        :tao3k/kontinuum/runtime/residency/dual-track-orchestrator
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-hybrid-make-offload-router
                 substrate-floor-gov?
                 substrate-floor-gov-effective-floor-mib
                 substrate-floor-verdict-admitted?
                 substrate-floor-verdict-reason
                 substrate-floor-admit-model!
                 substrate-floor-release-model!
                 substrate-floor-register-model-actuator!
                 substrate-floor-install-process-default!
                 substrate-floor-close!)
        :tao3k/kontinuum/runtime/residency/features/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/http-plane/features/decision-head/runtime
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-storage-file-exists? host-storage-file-info)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export (struct-out single-machine-residency-binding)
        bootstrap-single-machine-residency!
        attach-primary-moe-lazy-residency!
        admit-and-install-aux-decision-track!
        shutdown-single-machine-residency!
        residency-bootstrap-teardown-fault-count
        reset-residency-bootstrap-teardown-fault-count! single-machine-residency-bootstrap-fault-count reset-single-machine-residency-bootstrap-fault-count!)
(def *single-machine-residency-bootstrap-fault-count* (make-atomic-fxbox 0)) (def (single-machine-residency-bootstrap-fault-count) => :fixnum (atomic-fxbox-ref *single-machine-residency-bootstrap-fault-count* (memory-order acquire))) (def (reset-single-machine-residency-bootstrap-fault-count!) => :void (atomic-fxbox-set! *single-machine-residency-bootstrap-fault-count* 0 (memory-order release)) (void)) (def (%single-machine-residency-bootstrap-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *single-machine-residency-bootstrap-fault-count* 1 (memory-order relaxed)) 0)

(def %residency-bootstrap-teardown-faults (make-atomic-fxbox 0))

(def (residency-bootstrap-teardown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %residency-bootstrap-teardown-faults (memory-order acquire)) :fixnum))

(def (reset-residency-bootstrap-teardown-fault-count!) => :void
  (atomic-fxbox-set! %residency-bootstrap-teardown-faults 0 (memory-order release))
  (void))

(def (%residency-teardown-step! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %residency-bootstrap-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda ()
      (thunk)
      (void))))

(defstruct single-machine-residency-binding
  (floor-gov
   track-switcher
   lazy-handle
   mp-pool
   arbitrator
   kv-compactor
   dram-fabric
   comp-fabric
   tier-cascade
   hybrid-router
   (host-total-mib  : :fixnum)
   (host-avail-mib  : :fixnum)
   (host-pressure   : :symbol)
   (primary-admitted? : :boolean)
   (primary-reason  : :symbol)
   (aux-admitted?   : :boolean)
   (aux-reason      : :symbol)
   shadow-anchor-coord
   gate)
  final: #t)

(def (%file-size-bytes-safe (p : :string)) => :integer
  (with-catch
    %single-machine-residency-bootstrap-record-fault-zero!
    (lambda ()
      (if (and (string? p) (host-storage-file-exists? p))
        (host-file-info-size (host-storage-file-info p))
        0))))

;; Bootstrap single-authority `MemoryFloorGovernor`, admit `'primary-gen`, and wire
;; serving-plane `memory-governor` + `delc-session` + process default telemetry.
(def (bootstrap-single-machine-residency! (mmap-bytes : :integer)
                                          (arena-and-ssm-mib : :fixnum)
                                          (n-layers : :fixnum)
                                          (rolling-cold-layers : :fixnum)
                                          (requested-budget-mib : :fixnum)
                                          (evict-slices-fn #f))
  => single-machine-residency-binding
  (let-values (((fg reason host-tot host-avail host-pres)
                (make-host-probed-memory-floor-governor requested-budget-mib)))
    (if (not (substrate-floor-gov? fg))
      (make-single-machine-residency-binding #f #f #f #f #f #f #f #f #f #f host-tot host-avail host-pres #f reason #f 'unmounted #f
                                             (make-completion-fifo-gate 'single-machine-residency-binding))
      (let* ((eff-fl   (substrate-floor-gov-effective-floor-mib fg))
             (mmap-mib (fxmax 64 (quotient (+ (max 0 mmap-bytes) (* 1024 1024) -1) (* 1024 1024))))
             (pri-spec (derive-streaming-model-floor-spec
                         'primary-gen mmap-mib arena-and-ssm-mib n-layers rolling-cold-layers eff-fl))
             (verdict  (substrate-floor-admit-model! fg pri-spec))
             (ok?      (substrate-floor-verdict-admitted? verdict))
             (sw       (make-single-active-track-switcher fg))
             ;; Bootstrap floor-conserved `CrossPlaneMemoryArbitrator` +
             ;; `ColdKvSubbitCompactor` for BOTH dense AND MoE models immediately!
             (usable-b (* (max 64 eff-fl) 1048576))
             (base-b   (quotient usable-b 3))
             (kv-b     (quotient usable-b 3))
             (exp-b    (max 0 (- usable-b base-b kv-b)))
             (arb0     (make-cross-plane-memory-arbitrator usable-b base-b kv-b exp-b))
             (cmp0     (make-cold-kv-subbit-compactor arbitrator: arb0 sink-count: 4))
             (df0      (make-active-dram-fabric
                         floor-budget-bytes: kv-b
                         double-buffer-bank-bytes: (max 65536 (quotient kv-b 8))
                         sink-count: 4
                         arbitrator: arb0))
             (cf0      (make-dram-compositional-frame-fabric
                         floor-budget-bytes: kv-b
                         arbitrator: arb0))
             (tc0      (make-dram-tier-cascade-coordinator
                         floor-budget-bytes: kv-b
                         bank-bytes: (max 65536 (quotient kv-b 8))
                         arbitrator: arb0))
             (sc0      (make-metal-shadow-anchor-coordinator
                         comp-fabric: cf0
                         tier-cascade: tc0
                         floor-budget-bytes: kv-b)))
        (when (and ok? (procedure? evict-slices-fn))
          (substrate-floor-register-model-actuator! fg 'primary-gen evict-slices-fn: evict-slices-fn))
        (when ok?
          (track-switcher-register-track!
            sw 'primary-gen 'primary
            (lambda ()
              (when (procedure? evict-slices-fn) (evict-slices-fn eff-fl))
              #t)
            (lambda () #t)
            (and (procedure? evict-slices-fn) (lambda () (evict-slices-fn eff-fl)))
            #t))
        (substrate-floor-install-process-default! fg)
        (memory-governor-attach-floor-governor! fg)
        (residency-wave-guard-attach-floor-governor! fg 'primary-gen sw)
        (residency-wave-guard-ensure-host-circuit-breaker! 60)
        (memory-governor-attach-arbitrator! arb0)
        (memory-governor-attach-kv-compactor! cmp0)
        (memory-governor-attach-dram-fabric! df0)
        (memory-governor-attach-compositional-fabric! cf0)
        (memory-governor-attach-tier-cascade! tc0)
        (memory-governor-attach-shadow-anchor-coord! sc0)
        (let ((dto0 (make-dual-track-headroom-orchestrator
                      floor-gov: fg
                      track-switcher: sw
                      shadow-coord: sc0
                      breaker: (residency-wave-guard-circuit-breaker)
                      initial-arb-gen: 1)))
          (memory-governor-attach-dual-track-orchestrator! dto0))
        (delc-session-attach-floor-governor! fg 'delc-session)
        (make-single-machine-residency-binding
          fg sw #f #f arb0 cmp0 df0 cf0 tc0 #f host-tot host-avail host-pres ok?
          (substrate-floor-verdict-reason verdict) #f 'unmounted sc0
          (make-completion-fifo-gate 'single-machine-residency-binding))))))

;; Attach a C4-linearized `:clan/poo` `ResidencyStratum.` lazy expert loader AND
;; the unified low-memory killer stack (`MixedPrecisionExpertPool`,
;; `CrossPlaneMemoryArbitrator`, `HybridComputeOffloadRouter`) to a live MoE model
;; backed by multi-shard GGUF extents and bounded strictly by `MemoryFloorGovernor`'s floor.
(def (attach-primary-moe-lazy-residency! (binding : single-machine-residency-binding)
                                         model
                                         (rolling-window-layers : :fixnum := 0))
  (let ((fg (single-machine-residency-binding-floor-gov binding))
        (ne (if model (c-kont-model-n-routed-experts model) 0)))
    (if (or (not (substrate-floor-gov? fg)) (fx<= ne 0))
      #f
      (let* ((nl      (fxmax 1 (c-kont-model-n-layers model)))
             (tk      (fxmax 1 (fxmin ne (c-kont-model-n-experts-per-tok model))))
             (stratum (build-model-expert-stratum nl ne tk))
             (usable  (* (substrate-floor-gov-effective-floor-mib fg) 1048576))
             (lh      (with-catch
                        (lambda (e)
                          (display "[residency-bootstrap] c4-model-lazy-attach-stratum! unavailable: " (host-console-error-port))
                          (write e (host-console-error-port))
                          (newline (host-console-error-port))
                          #f)
                        (lambda ()
                          (c4-model-lazy-attach-stratum! model stratum usable rolling-window-layers 1 2)))))
        (when (c4-lazy-handle? lh)
          (c4-lazy-handle-bootstrap-floor! lh)
          ;; Swap lazy-handle atomically under leaf gate and destroy superseded handle outside gate.
          (let ((old-lh (with-completion-fifo-gate (single-machine-residency-binding-gate binding)
                          (let ((prev (single-machine-residency-binding-lazy-handle binding)))
                            (set! (single-machine-residency-binding-lazy-handle binding) lh)
                            prev))))
            (when (and (c4-lazy-handle? old-lh) (not (eq? old-lh lh)))
              (%residency-teardown-step! (lambda () (c4-lazy-handle-destroy! old-lh)))))
          ;; Wire floor-conserved MixedPrecisionExpertPool + CrossPlaneMemoryArbitrator +
          ;; HybridComputeOffloadRouter AND atomically rebind ALL 5 dependent DRAM/KV/Shadow
          ;; fabrics onto the SAME live `arb` BEFORE closing `old-arb`!
          (let* ((rep   (c4-model-physical-floor-report model 0 1))
                 (q4b   (max 65536 (if (and (hash-table? rep) (> (or (hash-get rep "per_expert_bytes") 0) 0))
                                     (hash-get rep "per_expert_bytes")
                                     2867200)))
                 (p0b   (max 1 (quotient (* q4b 10) 18)))
                 (p1b   (max 1 (- q4b p0b)))
                 (base-b (quotient usable 3))
                 (kv-b   (quotient usable 4))
                 (exp-b  (max 0 (- usable base-b kv-b)))
                 (mp     (make-mixed-precision-expert-pool nl ne q4b exp-b))
                 (arb    (make-cross-plane-memory-arbitrator usable base-b kv-b exp-b expert-pool: mp))
                 (hr     (substrate-hybrid-make-offload-router nl ne p0b p1b exp-b))
                 (cmp1   (make-cold-kv-subbit-compactor arbitrator: arb sink-count: 4))
                 (df1    (make-active-dram-fabric
                           floor-budget-bytes: kv-b
                           double-buffer-bank-bytes: (max 65536 (quotient kv-b 8))
                           sink-count: 4 arbitrator: arb))
                 (cf1    (make-dram-compositional-frame-fabric
                           floor-budget-bytes: kv-b arbitrator: arb))
                 (tc1    (make-dram-tier-cascade-coordinator
                           floor-budget-bytes: kv-b
                           bank-bytes: (max 65536 (quotient kv-b 8)) arbitrator: arb))
                 (sc1    (make-metal-shadow-anchor-coordinator
                           comp-fabric: cf1 tier-cascade: tc1 floor-budget-bytes: kv-b)))
            ;; Stage 1: Atomically swap ALL live handles under leaf gate BEFORE closing old!
            (let-values (((old-sc old-tc old-cf old-df old-cmp old-arb old-mp)
                          (with-completion-fifo-gate (single-machine-residency-binding-gate binding)
                            (let ((p-sc  (single-machine-residency-binding-shadow-anchor-coord binding))
                                  (p-tc  (single-machine-residency-binding-tier-cascade binding))
                                  (p-cf  (single-machine-residency-binding-comp-fabric binding))
                                  (p-df  (single-machine-residency-binding-dram-fabric binding))
                                  (p-cmp (single-machine-residency-binding-kv-compactor binding))
                                  (p-arb (single-machine-residency-binding-arbitrator binding))
                                  (p-mp  (single-machine-residency-binding-mp-pool binding)))
                              (set! (single-machine-residency-binding-mp-pool binding) mp)
                              (set! (single-machine-residency-binding-arbitrator binding) arb)
                              (set! (single-machine-residency-binding-kv-compactor binding) cmp1)
                              (set! (single-machine-residency-binding-dram-fabric binding) df1)
                              (set! (single-machine-residency-binding-comp-fabric binding) cf1)
                              (set! (single-machine-residency-binding-tier-cascade binding) tc1)
                              (set! (single-machine-residency-binding-shadow-anchor-coord binding) sc1)
                              (set! (single-machine-residency-binding-hybrid-router binding) hr)
                              (values p-sc p-tc p-cf p-df p-cmp p-arb p-mp)))))
              (memory-governor-attach-arbitrator! arb)
              (memory-governor-attach-kv-compactor! cmp1)
              (memory-governor-attach-dram-fabric! df1)
              (memory-governor-attach-compositional-fabric! cf1)
              (memory-governor-attach-tier-cascade! tc1)
              (memory-governor-attach-shadow-anchor-coord! sc1)
              (moe-strata-attach-low-memory-stack! mp arb hr)
              (let ((dto (memory-governor-dual-track-orchestrator)))
                (when (dual-track-headroom-orchestrator? dto)
                  (.call dto .record-atomic-arbitrator-rebind! (fx+ (.call dto .arb-gen) 1))))
              ;; Stage 2: Close superseded handles cleanly OUTSIDE gate AFTER rebind is globally visible!
              (when old-sc  (%residency-teardown-step! (lambda () (.call old-sc .close!))))
              (when old-tc  (%residency-teardown-step! (lambda () (.call old-tc .close!))))
              (when old-cf  (%residency-teardown-step! (lambda () (.call old-cf .close!))))
              (when old-df  (%residency-teardown-step! (lambda () (.call old-df .close!))))
              (when old-cmp (%residency-teardown-step! (lambda () (.call old-cmp .close!))))
              (when old-arb (%residency-teardown-step! (lambda () (.call old-arb .close!))))
              (when old-mp  (%residency-teardown-step! (lambda () (.call old-mp .close!)))))))
        lh))))

;; Gate `install-decision-head-runtime!` strictly through `MemoryFloorGovernor`.
;; Returns `(values rt-or-#f admitted? reason)`.
(def (admit-and-install-aux-decision-track! (binding : single-machine-residency-binding)
                                            (model-dir : :string)
                                            decision-head
                                            (dtype-req : :string := "q4_0")
                                            (max-seq : :fixnum := 4096)
                                            (gdn-slots : :fixnum := 12))
  (let ((fg (single-machine-residency-binding-floor-gov binding)))
    (cond
      ((not (decision-head? decision-head))
       (values #f #f 'no-decision-head))
      ((or (not (substrate-floor-gov? fg))
           (not (single-machine-residency-binding-primary-admitted? binding)))
       (with-completion-fifo-gate (single-machine-residency-binding-gate binding)
         (set! (single-machine-residency-binding-aux-admitted? binding) #f)
         (set! (single-machine-residency-binding-aux-reason binding) 'residency-guard-unavailable))
       (values #f #f 'residency-guard-unavailable))
      (else
       (let-values (((gguf _tok) (discover-decision-head-gguf-and-tok model-dir dtype-req)))
         (if (not (and (string? gguf) (host-storage-file-exists? gguf)))
           (begin
             (with-completion-fifo-gate (single-machine-residency-binding-gate binding)
               (set! (single-machine-residency-binding-aux-admitted? binding) #f)
               (set! (single-machine-residency-binding-aux-reason binding) 'aux-gguf-missing))
             (values #f #f 'aux-gguf-missing))
           (let* ((gbytes (if (fx> (%file-size-bytes-safe gguf) 0) (%file-size-bytes-safe gguf) (* 512 1024 1024)))
                  (aspec  (derive-aux-decision-floor-spec 'aux-decision gbytes gdn-slots max-seq))
                  (rt     (install-decision-head-runtime!
                            model-dir decision-head dtype-req max-seq
                            floor-gov: fg model-spec: aspec)))
             (if (decision-head-runtime? rt)
               (begin
                 ;; Register admitted aux track into `track-switcher` so single-active
                 ;; hibernation & shadow-preserved track switching see the live aux track!
                 (let ((sw (single-machine-residency-binding-track-switcher binding)))
                   (when (track-switch-coordinator? sw)
                     (track-switcher-register-track!
                       sw 'aux-decision 'aux
                       (lambda () (decision-head-runtime-hibernate! rt))
                       (lambda () (decision-head-runtime-rehydrate! rt))
                       #f #f)))
                 (with-completion-fifo-gate (single-machine-residency-binding-gate binding)
                   (set! (single-machine-residency-binding-aux-admitted? binding) #t)
                   (set! (single-machine-residency-binding-aux-reason binding) 'admitted))
                 (values rt #t 'admitted))
               (begin
                 (with-completion-fifo-gate (single-machine-residency-binding-gate binding)
                   (set! (single-machine-residency-binding-aux-admitted? binding) #f)
                   (set! (single-machine-residency-binding-aux-reason binding) 'blocked-by-single-machine-floor))
                 (values #f #f 'blocked-by-single-machine-floor))))))))))

(def (shutdown-single-machine-residency! binding) => :void
  (when (single-machine-residency-binding? binding)
    ;; Claim and clear all live handles exclusively under leaf gate so concurrent
    ;; shutdown callers never double-close any fabric, pool, or lazy handle.
    (let-values (((fg sw lh mp arb cmp df cf tc sc)
                  (with-completion-fifo-gate (single-machine-residency-binding-gate binding)
                    (let ((fg0  (single-machine-residency-binding-floor-gov binding))
                          (sw0  (single-machine-residency-binding-track-switcher binding))
                          (lh0  (single-machine-residency-binding-lazy-handle binding))
                          (mp0  (single-machine-residency-binding-mp-pool binding))
                          (arb0 (single-machine-residency-binding-arbitrator binding))
                          (cmp0 (single-machine-residency-binding-kv-compactor binding))
                          (df0  (single-machine-residency-binding-dram-fabric binding))
                          (cf0  (single-machine-residency-binding-comp-fabric binding))
                          (tc0  (single-machine-residency-binding-tier-cascade binding))
                          (sc0  (single-machine-residency-binding-shadow-anchor-coord binding)))
                      (set! (single-machine-residency-binding-shadow-anchor-coord binding) #f)
                      (set! (single-machine-residency-binding-tier-cascade binding) #f)
                      (set! (single-machine-residency-binding-comp-fabric binding) #f)
                      (set! (single-machine-residency-binding-dram-fabric binding) #f)
                      (set! (single-machine-residency-binding-kv-compactor binding) #f)
                      (set! (single-machine-residency-binding-arbitrator binding) #f)
                      (set! (single-machine-residency-binding-mp-pool binding) #f)
                      (set! (single-machine-residency-binding-hybrid-router binding) #f)
                      (set! (single-machine-residency-binding-lazy-handle binding) #f)
                      (set! (single-machine-residency-binding-track-switcher binding) #f)
                      (set! (single-machine-residency-binding-floor-gov binding) #f)
                      (values fg0 sw0 lh0 mp0 arb0 cmp0 df0 cf0 tc0 sc0)))))
      (moe-strata-attach-low-memory-stack! #f #f #f)
      (let ((dto (memory-governor-dual-track-orchestrator)))
        (memory-governor-attach-dual-track-orchestrator! #f)
        (when (dual-track-headroom-orchestrator? dto)
          (%residency-teardown-step! (lambda () (.call dto .close!)))))
      (memory-governor-attach-shadow-anchor-coord! #f)
      (memory-governor-attach-tier-cascade! #f)
      (memory-governor-attach-compositional-fabric! #f)
      (memory-governor-attach-dram-fabric! #f)
      (memory-governor-attach-kv-compactor! #f)
      (memory-governor-attach-arbitrator! #f)
      (when sc  (%residency-teardown-step! (lambda () (.call sc .close!))))
      (when tc  (%residency-teardown-step! (lambda () (.call tc .close!))))
      (when cf  (%residency-teardown-step! (lambda () (.call cf .close!))))
      (when df  (%residency-teardown-step! (lambda () (.call df .close!))))
      (when cmp (%residency-teardown-step! (lambda () (.call cmp .close!))))
      (when arb (%residency-teardown-step! (lambda () (.call arb .close!))))
      (when mp  (%residency-teardown-step! (lambda () (.call mp .close!))))
      (when (track-switch-coordinator? sw)
        (track-switcher-close! sw))
      (when (c4-lazy-handle? lh)
        (c4-lazy-handle-destroy! lh))
      (decision-head-runtime-attach-floor-governor! #f)
      (delc-session-attach-floor-governor! #f)
      (residency-wave-guard-attach-circuit-breaker! #f)
      (residency-wave-guard-attach-floor-governor! #f)
      (memory-governor-attach-floor-governor! #f)
      (substrate-floor-install-process-default! #f)
      (when (substrate-floor-gov? fg)
        (substrate-floor-release-model! fg 'aux-decision)
        (substrate-floor-release-model! fg 'aux-draft)
        (substrate-floor-release-model! fg 'primary-gen)
        (substrate-floor-close! fg))))
  (void))
