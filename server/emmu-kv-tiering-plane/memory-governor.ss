;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/emmu-kv-tiering-plane/memory-governor
;;; Feature:   Closed-loop three-tier unified memory stability governor backed
;;;            by atomic immutable policy snapshots, lock-free CAS monotonic-max
;;;            credit tracking, exact distinct-page cold-tail sizing, sound
;;;            active-weight bounds, and antitone pressure-to-thermal TDP
;;;            coupling into `lowmem-energy-store`.
;;;
;;; Strictly ZERO `Any` / `:t` types, ZERO `(thread-sleep!`, ZERO unlocked boxes.

(import :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :std/sync/atomic
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/layer-slice-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/cold-kv-subbit-compactor
        :tao3k/kontinuum/runtime/residency/active-dram-fabric
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/emmu-kv-tiering-plane/kv-tiering
        :tao3k/kontinuum/server/emmu-kv-tiering-plane/kv-disk-store
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy)

(export reset-memory-governor!
        configure-memory-governor!
        apply-memory-envelope-policy!
        compute-budgeted-pool-caps
        compute-analytic-rolling-cold-layers
        compute-exact-rolling-cold-layers
        safe-active-weight-charge-mb
        hard-admission-settled-safe?
        critical-admission-settled-safe?
        evaluate-memory-pressure-level
        memory-governor-budget-mb
        memory-governor-hard-headroom-mb
        decoupled-ssm-admission-fits?
        memory-governor-pressure-code
        memory-governor-pressure-level
        memory-governor-preempt-on-hard?
        memory-governor-rolling-cold-layers
        memory-governor-reclaimable-cold-mb
        memory-governor-set-reclaimable-cold-bytes!
        memory-governor-record-reclaimable-cold-bytes!
        memory-governor-admit-allowed?
        memory-governor-attach-floor-governor!
        memory-governor-floor-governor
        memory-governor-attach-arbitrator!
        memory-governor-arbitrator
        memory-governor-attach-kv-compactor!
        memory-governor-kv-compactor
        memory-governor-attach-dram-fabric!
        memory-governor-dram-fabric
        memory-governor-attach-compositional-fabric!
        memory-governor-compositional-fabric
        memory-governor-attach-tier-cascade!
        memory-governor-tier-cascade
        memory-governor-attach-shadow-anchor-coord!
        memory-governor-shadow-anchor-coord
        memory-governor-attach-dual-track-orchestrator!
        memory-governor-dual-track-orchestrator
        memory-governor-compact-cold-kv!
        memory-governor-rehydrate-cold-kv
        memory-governor-run-low-memory-arbitrage!
        memory-governor-set-test-probe!
        memory-governor-tick!
        memory-governor-record-reject!
        memory-governor-metrics
        ;; Atomic snapshot, lifecycle, thermal-coupling & CLOS-MOP surface
        (struct-out memory-envelope-snapshot)
        memory-policy-snapshot-valid?
        memory-governor-policy-snapshot
        memory-governor-policy-epoch
        memory-governor-closed?
        memory-governor-close!
        memory-governor-pressure->thermal-cap-mw
        memory-governor-bind-lowmem-store!
        memory-governor-lowmem-store
        memory-governor-apply-pressure-thermal!
        memory-governor-policy-summary
        default-memory-governor-telemetry-sink
        MemoryGovernorTelemetryCollector.
        MemoryGovernorEngine.)

;; RT-18 & RT-97: Lock-free atomic slots binding serving-plane governor to
;; `MemoryFloorGovernor`, `CrossPlaneMemoryArbitrator`, and `ColdKvSubbitCompactor`.
(def %gov-floor-gov    (make-atomic-box #f))
(def %gov-arbitrator   (make-atomic-box #f))
(def %gov-kv-compactor (make-atomic-box #f))
(def %gov-dram-fabric  (make-atomic-box #f))
(def %gov-comp-fabric  (make-atomic-box #f))
(def %gov-tier-cascade (make-atomic-box #f))
(def %gov-shadow-anchor (make-atomic-box #f))
(def %gov-dual-track-orch (make-atomic-box #f))

(def (reset-memory-governor!) => :void
  (memory-governor-reset-policy-state!)
  (atomic-box-set! %gov-floor-gov #f (memory-order release))
  (atomic-box-set! %gov-arbitrator #f (memory-order release))
  (atomic-box-set! %gov-kv-compactor #f (memory-order release))
  (atomic-box-set! %gov-dram-fabric #f (memory-order release))
  (atomic-box-set! %gov-comp-fabric #f (memory-order release))
  (atomic-box-set! %gov-tier-cascade #f (memory-order release))
  (atomic-box-set! %gov-shadow-anchor #f (memory-order release))
  (atomic-box-set! %gov-dual-track-orch #f (memory-order release))
  (kv-offload-set-dram-floor-cap-bytes! 0)
  (kv-disk-set-floor-pressure-fn! #f)
  (void))

;; Direct module-local bindings preserving binary AOT ABI for all downstream callers.
(def (evaluate-memory-pressure-level (true-unified-mb : :fixnum)
                                     (budget-mb : :fixnum)
                                     (soft-pct : :fixnum := 80)
                                     (hard-pct : :fixnum := 92)
                                     (crit-pct : :fixnum := 98)) => :fixnum
  (gov-policy-evaluate-pressure-level true-unified-mb budget-mb soft-pct hard-pct crit-pct))

(def (memory-governor-budget-mb) => :fixnum
  (gov-policy-budget-mb))

(def (memory-governor-hard-headroom-mb)
  (gov-policy-hard-headroom-mb))

(def (memory-governor-pressure-code) => :fixnum
  (gov-policy-pressure-code))

(def (memory-governor-pressure-level) => :string
  (gov-policy-pressure-level))

(def (memory-governor-preempt-on-hard?) => :boolean
  (gov-policy-preempt-on-hard?))

(def (memory-governor-rolling-cold-layers) => :fixnum
  (gov-policy-rolling-cold-layers))

(def (memory-governor-reclaimable-cold-mb) => :fixnum
  (gov-policy-reclaimable-cold-mb))

(def (memory-governor-set-reclaimable-cold-bytes! (bytes : :fixnum)) => :void
  (gov-policy-set-reclaimable-cold-bytes! bytes))

(def (memory-governor-record-reclaimable-cold-bytes! (bytes : :fixnum)) => :void
  (gov-policy-record-reclaimable-cold-bytes! bytes))

;; RT-18: Single-authority serving-plane bridge to `MemoryFloorGovernor`.
(def (memory-governor-attach-floor-governor! fg) => :boolean
  (cond
    ((not fg)
     (atomic-box-set! %gov-floor-gov #f (memory-order release))
     (kv-disk-set-floor-pressure-fn! #f)
     (unless (atomic-box-ref %gov-dram-fabric (memory-order acquire))
       (kv-offload-set-dram-floor-cap-bytes! 0))
     #t)
    ((memory-floor-governor? fg)
     (atomic-box-set! %gov-floor-gov fg (memory-order release))
     ;; RT-117: Gate Tier-3 NVMe->HBM async prefetch on live governor pressure!
     (kv-disk-set-floor-pressure-fn! memory-governor-pressure-code)
     ;; RT-105: Bound `kv-tiering-dram-cap` immediately to 1/3 of effective single-machine floor.
     (let ((cap-b (max (* 16 1048576)
                       (quotient (* (max 64 (memory-floor-gov-effective-floor-mib fg)) 1048576) 3))))
       (kv-offload-set-dram-floor-cap-bytes! cap-b))
     #t)
    (else #f)))

(def (memory-governor-floor-governor)
  (atomic-box-ref %gov-floor-gov (memory-order acquire)))

;; RT-97 / RT-100 / RT-102 / RT-105: Single-authority live bindings for `CrossPlaneMemoryArbitrator`,
;; `ColdKvSubbitCompactor`, and `ActiveDramFabric` (active for BOTH dense and MoE models!).
(def (memory-governor-attach-arbitrator! arb) => :boolean
  (atomic-box-set! %gov-arbitrator arb (memory-order release))
  (let ((cmp (atomic-box-ref %gov-kv-compactor (memory-order acquire)))
        (df  (atomic-box-ref %gov-dram-fabric (memory-order acquire))))
    (when cmp
      (with-catch void (lambda () (.call cmp .set-arbitrator! arb))))
    (when df
      (with-catch void (lambda () (.call df .set-arbitrator! arb)))))
  #t)

(def (memory-governor-arbitrator)
  (atomic-box-ref %gov-arbitrator (memory-order acquire)))

(def (memory-governor-attach-kv-compactor! cmp) => :boolean
  (atomic-box-set! %gov-kv-compactor cmp (memory-order release))
  (when cmp
    (let ((arb (atomic-box-ref %gov-arbitrator (memory-order acquire))))
      (when arb
        (with-catch void (lambda () (.call cmp .set-arbitrator! arb))))))
  #t)

(def (memory-governor-kv-compactor)
  (atomic-box-ref %gov-kv-compactor (memory-order acquire)))

(def (memory-governor-attach-dram-fabric! df) => :boolean
  (atomic-box-set! %gov-dram-fabric df (memory-order release))
  (if df
    (let ((arb (atomic-box-ref %gov-arbitrator (memory-order acquire))))
      (when arb
        (with-catch void (lambda () (.call df .set-arbitrator! arb))))
      (with-catch void
        (lambda ()
          (kv-offload-set-dram-floor-cap-bytes! (.call df .floor-budget-bytes)))))
    (let ((fg (atomic-box-ref %gov-floor-gov (memory-order acquire))))
      (kv-offload-set-dram-floor-cap-bytes!
        (if fg
          (max (* 16 1048576)
               (quotient (* (max 64 (memory-floor-gov-effective-floor-mib fg)) 1048576) 3))
          0))))
  #t)

(def (memory-governor-dram-fabric)
  (atomic-box-ref %gov-dram-fabric (memory-order acquire)))

(def (memory-governor-attach-compositional-fabric! cf) => :boolean
  (atomic-box-set! %gov-comp-fabric cf (memory-order release))
  #t)

(def (memory-governor-compositional-fabric)
  (atomic-box-ref %gov-comp-fabric (memory-order acquire)))

(def (memory-governor-attach-tier-cascade! tc) => :boolean
  (atomic-box-set! %gov-tier-cascade tc (memory-order release))
  #t)

(def (memory-governor-tier-cascade)
  (atomic-box-ref %gov-tier-cascade (memory-order acquire)))

(def (memory-governor-attach-shadow-anchor-coord! sc) => :boolean
  (atomic-box-set! %gov-shadow-anchor sc (memory-order release))
  #t)

(def (memory-governor-shadow-anchor-coord)
  (atomic-box-ref %gov-shadow-anchor (memory-order acquire)))

;; RT-131: Single-authority `DualTrackHeadroomOrchestrator` attachment.
(def (memory-governor-attach-dual-track-orchestrator! orch) => :boolean
  (atomic-box-set! %gov-dual-track-orch (and orch orch) (memory-order release)) #t)

(def (memory-governor-dual-track-orchestrator)
  (atomic-box-ref %gov-dual-track-orch (memory-order acquire)))

;; Live cold-KV sub-bit compaction (`RT-97`, `RT-100`): enforces attention-sink
;; protection (`token-pos < sink-count`) and selects 3.0-bit TurboQuant QJL (soft)
;; or 1.58-bit Hadamard ternary (hard/critical), never compressing sinks.
(def (memory-governor-compact-cold-kv! slab-id (vec-f32 : :f32vector)
                                       (token-pos : :fixnum)
                                       (epoch : :integer)
                                       (seed : :fixnum)
                                       pressure-level: (pl #f)
                                       sink-count: (sc #f)
                                       explicit-anchor?: (anchor? #f))
  (let ((cmp (atomic-box-ref %gov-kv-compactor (memory-order acquire))))
    (if (not cmp)
      #f
      (let* ((eff-p (if (fixnum? pl) pl (memory-governor-pressure-code)))
             (res   (.call cmp .compress-cold-slab!
                           slab-id vec-f32 token-pos epoch seed eff-p
                           sink-count: sc explicit-anchor?: anchor?)))
        (when (.@ res compressed?)
          (let ((freed (.@ res freed-bytes)))
            (when (and (fixnum? freed) (fx> freed 0))
              (memory-governor-record-reclaimable-cold-bytes! freed))))
        res))))

;; Fail-closed verified rehydration (`RT-100`): rejects epoch/seed/header mismatch.
(def (memory-governor-rehydrate-cold-kv slab-id (q-f32 : :f32vector)
                                        (expected-epoch : :integer)
                                        (expected-seed : :fixnum))
  (let ((cmp (atomic-box-ref %gov-kv-compactor (memory-order acquire))))
    (if (not cmp)
      #f
      (.call cmp .rehydrate-inner-product slab-id q-f32 expected-epoch expected-seed))))

;; Live pressure-triggered cross-plane arbitrage (`RT-101`, `RT-102`): executes
;; two-phase KV -> Expert arbitrage via `CrossPlaneMemoryArbitrator` strictly
;; outside any governor lock (zero transient floor overshoot).
(def (memory-governor-run-low-memory-arbitrage! (req-bytes : :integer)
                                                (expert-voi-us-per-mib : :integer := 4000)
                                                fold-result: (fold-res #f)
                                                hysteresis-us-per-mib: (hyst-us 500))
  (let ((cmp (atomic-box-ref %gov-kv-compactor (memory-order acquire)))
        (arb (atomic-box-ref %gov-arbitrator (memory-order acquire))))
    (cond
      ((<= req-bytes 0) (values 'noop 0))
      (cmp
       (.call cmp .run-pressure-arbitrage!
              req-bytes expert-voi-us-per-mib
              fold-result: fold-res hysteresis-us-per-mib: hyst-us))
      (arb
       (with-catch
         (lambda (_e) (values 'error 0))
         (lambda ()
           (.call arb .arbitrage-kv-to-experts!
                  req-bytes expert-voi-us-per-mib
                  hysteresis-us-per-mib: hyst-us fold-result: fold-res))))
      (else (values 'unattached 0)))))

(def (memory-governor-admit-allowed?) => :boolean
  (let ((fg (atomic-box-ref %gov-floor-gov (memory-order acquire))))
    (and (gov-policy-admit-allowed?)
         (or (not fg) (floor-governor-admit-allowed? fg)))))

(def (memory-governor-record-reject!) => :void
  (gov-policy-record-reject!))

(def (configure-memory-governor! (budget-mb : :fixnum)
                                 (soft-pct : :fixnum := 0)
                                 (hard-pct : :fixnum := 0)
                                 (crit-pct : :fixnum := 0)
                                 (probe-ms : :fixnum := 0)) => :void
  (unless (memory-governor-closed?)
    (let* ((eff-soft (if (fx> soft-pct 0) soft-pct (env-int "KONTINUUM_MEM_SOFT_PCT" 80)))
           (eff-hard (if (fx> hard-pct 0) hard-pct (env-int "KONTINUUM_MEM_HARD_PCT" 92)))
           (eff-crit (if (fx> crit-pct 0) crit-pct (env-int "KONTINUUM_MEM_CRIT_PCT" 98)))
           (eff-pms  (if (fx> probe-ms 0) probe-ms (env-int "KONTINUUM_MEM_PROBE_MS" 250)))
           (snap     (memory-governor-policy-snapshot)))
      (memory-governor-publish-snapshot!
        budget-mb eff-soft eff-hard eff-crit eff-pms
        (memory-envelope-snapshot-preempt-hard? snap)
        (memory-envelope-snapshot-rolling-cold-layers snap)
        #t)
      (kv-offload-set-host-budget-mb! budget-mb)
      (atomic-fxbox-set! %gov-level 0 (memory-order release))
      (memory-governor-apply-pressure-thermal! 0)
      (memory-governor-set-last-probe-ms! 0)))
  (void))

;; Atomically publish a POO-compiled `memory-envelope-desc` (startup or live hot-swap).
(def (apply-memory-envelope-policy! (env : memory-envelope-desc)) => :void
  (unless (memory-governor-closed?)
    (using (e env :- memory-envelope-desc)
      (memory-governor-publish-snapshot!
        e.max-unified-mb e.soft-pct e.hard-pct e.crit-pct
        e.probe-interval-ms e.preempt-on-hard? e.rolling-cold-layers
        (fx> e.max-unified-mb 0))
      (kv-offload-set-host-budget-mb! e.max-unified-mb)))
  (void))

(def (memory-governor-set-test-probe! fn) => :void
  (memory-governor-set-test-probe-fn! fn)
  (void))

;; Budget-aware startup auto-sizing returning `(values capped-arena-blocks capped-ssm-slots)`.
(def (compute-budgeted-pool-caps (max-mem-mb : :fixnum)
                                 (ssm-decoupled : :fixnum)
                                 (kv-bytes : :fixnum)
                                 (ssm-slot-bytes : :fixnum)
                                 (raw-arena-blocks : :fixnum)
                                 (raw-ssm-slots : :fixnum)
                                 (min-ctx-blks : :fixnum))
  (if (fx<= max-mem-mb 0)
    (values raw-arena-blocks raw-ssm-slots)
    (let* ((dyn-budget-bytes (* (quotient (* max-mem-mb 20) 100) 1024 1024))
           (kv-budget-bytes  (if (fx= ssm-decoupled 1)
                               (quotient dyn-budget-bytes 2)
                               dyn-budget-bytes))
           (ssm-budget-bytes (if (fx= ssm-decoupled 1)
                               (quotient dyn-budget-bytes 2)
                               0))
           (kv-cap-blks      (fxmax min-ctx-blks
                                    (quotient kv-budget-bytes (fxmax 1 kv-bytes))))
           (capped-arena     (fxmin raw-arena-blocks kv-cap-blks))
           (capped-ssm       (if (and (fx= ssm-decoupled 1) (fx> ssm-slot-bytes 0))
                               (let ((ssm-cap (fxmax 2 (quotient ssm-budget-bytes ssm-slot-bytes))))
                                 (fxmin raw-ssm-slots ssm-cap))
                               raw-ssm-slots)))
      (values capped-arena capped-ssm))))

;; Analytic derivation of minimal cold-tail layer count within 45% tail cap.
(def (compute-analytic-rolling-cold-layers (phys-mb : :fixnum)
                                           (mmap-total-mb : :fixnum)
                                           (n-layers : :fixnum)
                                           (budget-mb : :fixnum)
                                           (target-pct : :fixnum := 90)) => :fixnum
  (if (or (fx<= budget-mb 0) (fx<= mmap-total-mb 0) (fx< n-layers 4))
    0
    (let* ((target-mb (quotient (* budget-mb (fxmax 50 (fxmin 98 target-pct))) 100))
           (raw-mb    (+ phys-mb mmap-total-mb)))
      (if (<= raw-mb target-mb)
        0
        (let* ((excess-mb   (- raw-mb target-mb))
               (layer-mb    (fxmax 1 (quotient (* mmap-total-mb 85) (* n-layers 100))))
               (need-layers (quotient (+ excess-mb (- layer-mb 1)) layer-mb))
               (max-rc      (fxmax 1 (quotient (* n-layers 45) 100))))
          (fxmin max-rc (fxmax 1 need-layers)))))))

;; Exact distinct-page cold-tail solver with analytic fallback for non-mmap models.
(def (compute-exact-rolling-cold-layers model
                                        (phys-mb : :fixnum)
                                        (mmap-total-mb : :fixnum)
                                        (n-layers : :fixnum)
                                        (budget-mb : :fixnum)
                                        (target-pct : :fixnum := 90)) => :fixnum
  (if (or (fx<= budget-mb 0) (fx<= mmap-total-mb 0) (fx< n-layers 4))
    0
    (let* ((target-mb (quotient (* budget-mb (fxmax 50 (fxmin 98 target-pct))) 100))
           (raw-mb    (+ phys-mb mmap-total-mb)))
      (if (<= raw-mb target-mb)
        0
        (let* ((excess-mb (- raw-mb target-mb))
               (max-rc    (fxmax 1 (quotient (* n-layers 45) 100)))
               (ce        (if (and model (fx> (c-kont-model-loop-passes model) 1))
                            (c-kont-model-loop-core-end model)
                            0))
               (eff-max   (if (and (fx> ce 0) (fx< ce n-layers))
                            (fxmin max-rc (fx- n-layers ce))
                            max-rc))
               (exact-rc  (if (and model (> (c-kont-model-mmap-bytes model) 0) (fx> eff-max 0))
                            (model-min-cold-tail-layers model (* excess-mb 1024 1024) eff-max)
                            0)))
          (if (fx> exact-rc 0)
            exact-rc
            (compute-analytic-rolling-cold-layers phys-mb mmap-total-mb n-layers budget-mb target-pct)))))))

;; Sound upper endpoint of active non-cold resident weight pages: `min(R, max(0, U - C))`.
(def (safe-active-weight-charge-mb (resident-mb : :fixnum)
                                   (extent-mb : :fixnum)
                                   (cold-mb : :fixnum)) => :fixnum
  (let* ((u (fxmax 0 (fxmax extent-mb resident-mb)))
         (c (fxmax 0 (fxmin u cold-mb))))
    (fxmin (fxmax 0 resident-mb) (fxmax 0 (fx- u c)))))

;; Zero-syscall critical admission shortcut: `other + (U - C) < crit_mb`.
(def (critical-admission-settled-safe? (other-mb : :fixnum)
                                       (extent-mb : :fixnum)
                                       (cold-mb : :fixnum)
                                       (budget-mb : :fixnum)
                                       (crit-pct : :fixnum := 98)) => :boolean
  (if (fx<= budget-mb 0)
    #t
    (let* ((u      (fxmax 0 extent-mb))
           (c      (fxmax 0 (fxmin u cold-mb)))
           (hi-mb  (+ (fxmax 0 other-mb) (fxmax 0 (fx- u c))))
           (crit-t (memory-governor-watermark-threshold-mb budget-mb crit-pct)))
      (< hi-mb crit-t))))

;; Zero-syscall hard-watermark shortcut: `other + (U - C) < hard_mb`.
(def (hard-admission-settled-safe? (other-mb : :fixnum)
                                   (extent-mb : :fixnum)
                                   (cold-mb : :fixnum)
                                   (budget-mb : :fixnum)
                                   (hard-pct : :fixnum := 92)) => :boolean
  (critical-admission-settled-safe? other-mb extent-mb cold-mb budget-mb hard-pct))

;; Tight-budget decoupled-SSM active-concurrency admission gate (deadlock-free for n-active <= 0).
(def (decoupled-ssm-admission-fits? (n-active : :fixnum)
                                    (unmat-active : :fixnum)
                                    (slot-mb : :fixnum)
                                    (hard-headroom-mb : :fixnum)
                                    (sf-follower? : :boolean := #f)) => :boolean
  (cond
    ((fx<= n-active 0) #t)
    (sf-follower? #t)
    ((fx<= slot-mb 0) #t)
    ((and (fx= n-active 1) (fx>= hard-headroom-mb 36)) #t)
    (else
     (let* ((eff-slot-mb (fxmax 1 (fxquotient (fx+ (fx* slot-mb 2) 2) 3)))
            (need-slots  (fx+ (fxmax 0 unmat-active) 1))
            (need-mb     (fx* need-slots eff-slot-mb)))
       (fx>= hard-headroom-mb need-mb)))))

;; Probe unified RAM against a single consistent atomic policy snapshot.
(def (probe-unified-memory-mb! engine (exact? : :boolean := #f) (hard-only? : :boolean := #f))
  (let* ((snap     (memory-governor-policy-snapshot))
         (override (memory-governor-test-probe-fn))
         (rc       (memory-envelope-snapshot-rolling-cold-layers snap))
         (cold-raw (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))
         (budget   (memory-envelope-snapshot-budget-mb snap))
         (soft-p   (memory-envelope-snapshot-soft-pct snap))
         (hard-p   (memory-envelope-snapshot-hard-pct snap))
         (crit-p   (memory-envelope-snapshot-crit-pct snap)))
    (let-values (((phys-mb mmap-mb extent-mb)
                  (if (procedure? override)
                    (let-values (((p m) (override)))
                      (values p m 0))
                    (let* ((phys-kb (host-process-rss-kb))
                           (ext-kb  (c-kont-engine-mmap-extent-kb engine))
                           (ext-mb  (quotient (+ ext-kb 1023) 1024))
                           (rec-kb  (if (and (fx> rc 0) (fx> cold-raw 0))
                                      (* cold-raw 1024)
                                      0))
                           (res-kb
                            (if (and (not exact?) (fx> budget 0) (> ext-kb 0))
                              (let* ((s-kb (if hard-only?
                                             0
                                             (* (memory-governor-watermark-threshold-mb budget soft-p) 1024)))
                                     (h-kb (* (memory-governor-watermark-threshold-mb budget hard-p) 1024))
                                     (c-kb (* (memory-governor-watermark-threshold-mb budget crit-p) 1024))
                                     (rk   (c-kont-engine-mmap-resident-bounded-kb engine phys-kb rec-kb s-kb h-kb c-kb))
                                     (pr   (c-kont-mincore-last-chunks-probed))
                                     (tot  (c-kont-mincore-last-chunks-total)))
                                (when (fx> tot pr)
                                  (atomic-fxbox-fetch-add! %gov-probe-chunks-saved (fx- tot pr) (memory-order relaxed)))
                                (when (and (fx> tot 0) (fx= pr 0))
                                  (atomic-fxbox-fetch-add! %gov-zero-syscall-skips 1 (memory-order relaxed)))
                                rk)
                              (c-kont-engine-mmap-resident-kb engine))))
                      (values (quotient phys-kb 1024)
                              (quotient res-kb 1024)
                              ext-mb)))))
      (let* ((mmap-peak  (memory-governor-atomic-max! %gov-mmap-peak-mb mmap-mb))
             (mmap-u     (fxmax mmap-peak extent-mb))
             (reclaim-mb (if (fx> rc 0)
                           (fxmin mmap-u (fxmax 0 cold-raw))
                           0))
             (eff-mmap   (if (fx> reclaim-mb 0)
                           (safe-active-weight-charge-mb mmap-mb mmap-u reclaim-mb)
                           mmap-mb))
             (raw-uni    (+ phys-mb mmap-mb))
             (unified-mb (+ phys-mb eff-mmap)))
        (atomic-fxbox-set! %gov-phys-mb phys-mb (memory-order release))
        (atomic-fxbox-set! %gov-mmap-res-mb mmap-mb (memory-order release))
        (atomic-fxbox-set! %gov-raw-unified-mb raw-uni (memory-order release))
        (atomic-fxbox-set! %gov-unified-mb unified-mb (memory-order release))
        (values phys-mb mmap-mb unified-mb)))))

;; Evict up to `rc` cold weight layers while strictly keeping any looped core resident.
(def (evict-rolling-cold-layers! engine model (rc : :fixnum)) => :integer
  (let ((nl (c-kont-model-n-layers model)))
    (if (or (fx<= rc 0) (fx>= rc nl))
      0
      (let* ((looped?    (fx> (c-kont-model-loop-passes model) 1))
             (core-start (if looped? (c-kont-model-loop-core-start model) 0))
             (core-end   (if looped? (c-kont-model-loop-core-end model) 0))
             (ev-ls      (fxmax core-end (fx- nl rc)))
             (ev-coda    (if (fx< ev-ls nl)
                           (engine-evict-layer-range engine ev-ls nl)
                           0))
             (coda-cnt   (if (fx< ev-ls nl) (fx- nl ev-ls) 0))
             (extra      (if (and looped? (fx> rc coda-cnt) (fx> core-start 0))
                           (fxmin core-start (fx- rc coda-cnt))
                           0))
             (ev-pre     (if (fx> extra 0)
                           (engine-evict-layer-range engine 0 extra)
                           0)))
        (+ (if (and (integer? ev-coda) (> ev-coda 0)) ev-coda 0)
           (if (and (integer? ev-pre) (> ev-pre 0)) ev-pre 0))))))

(def (%commit-pressure-level! (lvl : :fixnum)) => :fixnum
  (let ((clamped (fxmax 0 (fxmin 3 lvl))))
    (atomic-fxbox-set! %gov-level clamped (memory-order release))
    (memory-governor-apply-pressure-thermal! clamped)
    clamped))

;; Closed-loop scheduler tick with atomic snapshot consistency and pressure-thermal coupling.
(def (memory-governor-tick! (st : server-state)
                            (active : :list)
                            (now : :integer)
                            (sweep-sessions-fn : :procedure)
                            (force-probe? : :boolean := #f)) => :fixnum
  (if (memory-governor-closed?)
    (memory-governor-pressure-code)
    (using (s st :- server-state)
      (let* ((snap     (memory-governor-policy-snapshot))
             (budget   (memory-envelope-snapshot-budget-mb snap))
             (soft-p   (memory-envelope-snapshot-soft-pct snap))
             (hard-p   (memory-envelope-snapshot-hard-pct snap))
             (crit-p   (memory-envelope-snapshot-crit-pct snap))
             (interval (memory-envelope-snapshot-probe-ms snap))
             (cur-lvl  (memory-governor-pressure-code))
             (last-ms  (memory-governor-last-probe-ms)))
        (if (and (not force-probe?)
                 (fx<= cur-lvl 1)
                 (> last-ms 0)
                 (< (- now last-ms) interval))
          cur-lvl
          (begin
            (memory-governor-set-last-probe-ms! now)
            (let* ((cold-now   (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))
                   (hard-only? (and (not force-probe?)
                                    (fx> cold-now 0)
                                    (or (pair? active) (fx= cur-lvl 1)))))
              (let-values (((phys-mb mmap-mb unified-mb) (probe-unified-memory-mb! s.engine #f hard-only?)))
                (let ((lvl (evaluate-memory-pressure-level unified-mb budget soft-p hard-p crit-p))
                      (fg  (atomic-box-ref %gov-floor-gov (memory-order acquire))))
                  ;; RT-18 & RT-66a: Combine REAL host OS available RAM (including all other
                  ;; single-machine apps) with process unified footprint so desktop apps are
                  ;; NEVER blind-sided by `total_ram - this_process_mb` hallucination.
                  (when (and fg (memory-floor-governor? fg))
                    (let-values (((_h-tot host-av host-pres) (host-os-memory-headroom-snapshot)))
                      (let* ((tot-r    (memory-floor-gov-total-ram-mib fg))
                             (os-rsv   (memory-floor-gov-os-reserve-mib fg))
                             (proc-av  (fxmax 0 (fx- tot-r unified-mb)))
                             (real-av  (if (and (fixnum? host-av) (fx>= host-av 0))
                                         (fxmin host-av proc-av)
                                         proc-av))
                             (p-sym    (cond
                                         ((or (fx>= lvl 3) (eq? host-pres 'critical) (fx< real-av os-rsv)) 'critical)
                                         ((or (fx= lvl 2)  (eq? host-pres 'warn)) 'warn)
                                         (else 'nominal)))
                             (bud-def  (if (and (fx>= lvl 2) (fx> budget 0))
                                         (fxmax 0 (fx- unified-mb (memory-governor-watermark-threshold-mb budget hard-p)))
                                         0))
                             (os-def   (fxmax 0 (fx- os-rsv real-av)))
                             (def-mb   (fxmax bud-def os-def)))
                        (floor-governor-update-live-telemetry! fg real-av p-sym)
                        (when (or (fx>= lvl 2) (not (eq? p-sym 'nominal)))
                          (when (fx> def-mb 0)
                            (floor-governor-run-reclaim-ladder!
                              fg def-mb (or (fx>= lvl 3) (eq? p-sym 'critical))))))))
                  ;; Proactive cold-tail sizing and idle eviction before waves begin.
                  (let ((mmap-b0 (c-kont-model-mmap-bytes s.model)))
                    (when (and (fx> budget 0) (> mmap-b0 0))
                      (let* ((nl0     (c-kont-model-n-layers s.model))
                             (tot-mb0 (fxmax mmap-mb (quotient mmap-b0 (* 1024 1024))))
                             (ring-rsv (if (and (fx<= budget 5120)
                                                (fx= (c-kont-model-state-kind s.model) 2)
                                                (fx> (c-kont-model-loop-passes s.model) 1))
                                         (if (fx<= budget 4700) 240 160)
                                         0))
                             (auto0   (compute-exact-rolling-cold-layers
                                        s.model (fx+ phys-mb ring-rsv) tot-mb0 nl0 budget (fxmax 70 (fx- hard-p 2))))
                             (rc-eff  (memory-governor-raise-rolling-floor! auto0)))
                        (when (and (null? active)
                                   (fx> rc-eff 0)
                                   (fx< rc-eff nl0)
                                   (fx= (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)) 0))
                          (let ((ev0 (evict-rolling-cold-layers! s.engine s.model rc-eff)))
                            (when (> ev0 0)
                              (memory-governor-record-reclaimable-cold-bytes! ev0)
                              (set! unified-mb
                                (let-values (((_p0 _m0 u0) (probe-unified-memory-mb! s.engine #f #t))) u0))
                              (set! lvl (evaluate-memory-pressure-level unified-mb budget soft-p hard-p crit-p))))))))
                  (cond
                    ((fx= lvl 0)
                     (%commit-pressure-level! 0))
                    ((fx= lvl 1)
                     (atomic-fxbox-fetch-add! %gov-soft-triggers 1 (memory-order relaxed))
                     (when (or (atomic-box-ref %gov-kv-compactor (memory-order acquire))
                               (atomic-box-ref %gov-arbitrator (memory-order acquire)))
                       (let-values (((_ast afreed)
                                     (memory-governor-run-low-memory-arbitrage! (* 16 1048576) 4000)))
                         (when (> afreed 0)
                           (memory-governor-record-reclaimable-cold-bytes! (:- (min afreed 1073741824) :fixnum)))))
                     (let ((df (atomic-box-ref %gov-dram-fabric (memory-order acquire))))
                       (when df
                         (let-values (((_dst dfreed)
                                       (with-catch (lambda (_e) (values 'error 0))
                                         (lambda () (.call df .compact-under-pressure! (* 16 1048576) 1)))))
                           (when (> dfreed 0)
                             (memory-governor-record-reclaimable-cold-bytes! (:- (min dfreed 1073741824) :fixnum))))))
                     (let ((tc (atomic-box-ref %gov-tier-cascade (memory-order acquire)))
                           (cf (atomic-box-ref %gov-comp-fabric (memory-order acquire))))
                       (when tc
                         (let-values (((_tst tfreed)
                                       (with-catch (lambda (_e) (values 'error 0))
                                         (lambda () (.call tc .reclaim-dram-under-pressure! (* 16 1048576))))))
                           (when (> tfreed 0)
                             (memory-governor-record-reclaimable-cold-bytes! (:- (min tfreed 1073741824) :fixnum)))))
                       (when cf
                         (let-values (((_cst cfreed)
                                       (with-catch (lambda (_e) (values 'error 0))
                                         (lambda () (.call cf .evict-under-pressure! (* 16 1048576))))))
                           (when (> cfreed 0)
                             (memory-governor-record-reclaimable-cold-bytes! (:- (min cfreed 1073741824) :fixnum))))))
                     (sweep-sessions-fn s #f)
                     (if (null? active)
                       (let ((adv-kb (c-kont-engine-advise-cold-weights s.engine 1)))
                         (memory-governor-add-advised-kb! adv-kb)
                         (atomic-fxbox-fetch-add! %gov-idle-reclaims 1 (memory-order relaxed))
                         (let* ((off-n (offload-cold-kv-for-headroom! s (fxmax 8 (fxquotient s.arena-blocks 4))))
                                (fast-reprobe? (and (not force-probe?)
                                                    (= adv-kb 0)
                                                    (fx> (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)) 0))))
                           (let-values (((_p2 _m2 u2)
                                         (probe-unified-memory-mb! s.engine #f
                                           (and fast-reprobe? (or (not (fixnum? off-n)) (fx= off-n 0))))))
                             (%commit-pressure-level!
                               (evaluate-memory-pressure-level u2 budget soft-p hard-p crit-p)))))
                       (%commit-pressure-level! 1)))
                    (else
                     (if (fx>= lvl 3)
                       (atomic-fxbox-fetch-add! %gov-crit-triggers 1 (memory-order relaxed))
                       (atomic-fxbox-fetch-add! %gov-hard-triggers 1 (memory-order relaxed)))
                     (when (or (atomic-box-ref %gov-kv-compactor (memory-order acquire))
                               (atomic-box-ref %gov-arbitrator (memory-order acquire)))
                       (let-values (((_ast afreed)
                                     (memory-governor-run-low-memory-arbitrage! (* 64 1048576) 8000)))
                         (when (> afreed 0)
                           (memory-governor-record-reclaimable-cold-bytes! (:- (min afreed 1073741824) :fixnum)))))
                     (let ((df (atomic-box-ref %gov-dram-fabric (memory-order acquire))))
                       (when df
                         (let-values (((_dst dfreed)
                                       (with-catch (lambda (_e) (values 'error 0))
                                         (lambda () (.call df .compact-under-pressure! (* 64 1048576) lvl)))))
                           (when (> dfreed 0)
                             (memory-governor-record-reclaimable-cold-bytes! (:- (min dfreed 1073741824) :fixnum))))))
                     (let ((tc (atomic-box-ref %gov-tier-cascade (memory-order acquire)))
                           (cf (atomic-box-ref %gov-comp-fabric (memory-order acquire))))
                       (when tc
                         (let-values (((_tst tfreed)
                                       (with-catch (lambda (_e) (values 'error 0))
                                         (lambda () (.call tc .reclaim-dram-under-pressure! (* 64 1048576))))))
                           (when (> tfreed 0)
                             (memory-governor-record-reclaimable-cold-bytes! (:- (min tfreed 1073741824) :fixnum)))))
                       (when cf
                         (let-values (((_cst cfreed)
                                       (with-catch (lambda (_e) (values 'error 0))
                                         (lambda () (.call cf .evict-under-pressure! (* 64 1048576))))))
                           (when (> cfreed 0)
                             (memory-governor-record-reclaimable-cold-bytes! (:- (min cfreed 1073741824) :fixnum))))))
                     (sweep-sessions-fn s #t)
                     (when (null? active)
                       (sweep-global-spines! s now #t))
                     (let* ((nl     (c-kont-model-n-layers s.model))
                            (mmap-b (c-kont-model-mmap-bytes s.model))
                            (rc     (if (and (fx> budget 0) (> mmap-b 0) (fx>= nl 4))
                                      (let* ((tot-mb  (fxmax mmap-mb (quotient mmap-b (* 1024 1024))))
                                             (auto-rc (compute-exact-rolling-cold-layers
                                                        s.model phys-mb tot-mb nl budget (fxmax 70 (fx- hard-p 2)))))
                                        (memory-governor-raise-rolling-floor! auto-rc))
                                      (memory-governor-rolling-cold-layers))))
                       (when (and (fx> rc 0) (fx< rc nl))
                         (let ((ev-bytes (evict-rolling-cold-layers! s.engine s.model rc)))
                           (when (> ev-bytes 0)
                             (memory-governor-record-reclaimable-cold-bytes! ev-bytes)))))
                     (when (null? active)
                       (when s.bctx    (c-kont-batch-advise-spec-ssm-ring-idle s.bctx    s.model 0))
                       (when s.bctx-pf (c-kont-batch-advise-spec-ssm-ring-idle s.bctx-pf s.model 0)))
                     (memory-governor-add-advised-kb! (c-kont-engine-advise-cold-weights s.engine 2))
                     (atomic-fxbox-fetch-add! %gov-idle-reclaims 1 (memory-order relaxed))
                     (let-values (((_p2 _m2 u2) (probe-unified-memory-mb! s.engine)))
                       (%commit-pressure-level!
                         (evaluate-memory-pressure-level u2 budget soft-p hard-p crit-p))))))))))))))

(def (memory-governor-metrics (st : server-state))
  (using (s st :- server-state)
    (let-values (((phys-mb mmap-res-mb unified-mb) (probe-unified-memory-mb! s.engine #t)))
      (let* ((snap   (memory-governor-policy-snapshot))
             (budget (memory-envelope-snapshot-budget-mb snap))
             (soft-p (memory-envelope-snapshot-soft-pct snap))
             (hard-p (memory-envelope-snapshot-hard-pct snap))
             (crit-p (memory-envelope-snapshot-crit-pct snap))
             (lvl    (evaluate-memory-pressure-level unified-mb budget soft-p hard-p crit-p))
             (zc-mb  (quotient (c-kont-engine-looped-zero-copy-bytes s.engine) (* 1024 1024))))
        (hash ("enabled" (fx> budget 0))
              ("budget_mb" budget)
              ("soft_pct" soft-p)
              ("hard_pct" hard-p)
              ("critical_pct" crit-p)
              ("policy_epoch" (memory-envelope-snapshot-policy-epoch snap))
              ("phys_footprint_mb" phys-mb)
              ("mmap_resident_mb" mmap-res-mb)
              ("reclaimable_cold_mb" (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))
              ("raw_unified_mb" (atomic-fxbox-ref %gov-raw-unified-mb (memory-order acquire)))
              ("true_unified_mb" unified-mb)
              ("looped_zero_copy_mb" zc-mb)
              ("pressure_level" (pressure-code->string lvl))
              ("thermal_cap_mw" (memory-governor-pressure->thermal-cap-mw lvl))
              ("thermal_throttles" (atomic-fxbox-ref %gov-thermal-throttles (memory-order acquire)))
              ("preempt_on_hard" (memory-envelope-snapshot-preempt-hard? snap))
              ("rolling_cold_layers" (memory-envelope-snapshot-rolling-cold-layers snap))
              ("admit_allowed" (and (not (memory-governor-closed?))
                                    (or (fx<= budget 0) (fx< lvl 3))
                                    (let ((fg (atomic-box-ref %gov-floor-gov (memory-order acquire))))
                                      (or (not fg) (floor-governor-admit-allowed? fg)))))
              ("floor_governor_attached" (if (atomic-box-ref %gov-floor-gov (memory-order acquire)) #t #f))
              ("floor_governor" (let ((fg (atomic-box-ref %gov-floor-gov (memory-order acquire))))
                                  (and fg (floor-governor-snapshot fg))))
              ("arbitrator_attached" (if (atomic-box-ref %gov-arbitrator (memory-order acquire)) #t #f))
              ("arbitrator" (let ((arb (atomic-box-ref %gov-arbitrator (memory-order acquire))))
                              (and arb (with-catch (lambda (_e) #f) (lambda () (.call arb .snapshot))))))
              ("kv_compactor_attached" (if (atomic-box-ref %gov-kv-compactor (memory-order acquire)) #t #f))
              ("kv_compactor" (let ((cmp (atomic-box-ref %gov-kv-compactor (memory-order acquire))))
                                (and cmp (with-catch (lambda (_e) #f) (lambda () (.call cmp .snapshot))))))
              ("dram_fabric_attached" (if (atomic-box-ref %gov-dram-fabric (memory-order acquire)) #t #f))
              ("dram_fabric" (let ((df (atomic-box-ref %gov-dram-fabric (memory-order acquire))))
                               (and df (with-catch (lambda (_e) #f) (lambda () (.call df .snapshot))))))
              ("compositional_fabric_attached" (if (atomic-box-ref %gov-comp-fabric (memory-order acquire)) #t #f))
              ("compositional_fabric" (let ((cf (atomic-box-ref %gov-comp-fabric (memory-order acquire))))
                                        (and cf (with-catch (lambda (_e) #f) (lambda () (.call cf .snapshot))))))
              ("tier_cascade_attached" (if (atomic-box-ref %gov-tier-cascade (memory-order acquire)) #t #f))
              ("tier_cascade" (let ((tc (atomic-box-ref %gov-tier-cascade (memory-order acquire))))
                                (and tc (with-catch (lambda (_e) #f) (lambda () (.call tc .snapshot))))))
              ("shadow_anchor_attached" (if (atomic-box-ref %gov-shadow-anchor (memory-order acquire)) #t #f))
              ("shadow_anchor" (let ((sc (atomic-box-ref %gov-shadow-anchor (memory-order acquire))))
                                 (and sc (with-catch (lambda (_e) #f) (lambda () (.call sc .snapshot))))))
              ("soft_triggers" (atomic-fxbox-ref %gov-soft-triggers (memory-order acquire)))
              ("hard_triggers" (atomic-fxbox-ref %gov-hard-triggers (memory-order acquire)))
              ("critical_triggers" (atomic-fxbox-ref %gov-crit-triggers (memory-order acquire)))
              ("critical_rejects" (atomic-fxbox-ref %gov-crit-rejects (memory-order acquire)))
              ("idle_reclaims" (atomic-fxbox-ref %gov-idle-reclaims (memory-order acquire)))
              ("probe_chunks_saved" (atomic-fxbox-ref %gov-probe-chunks-saved (memory-order acquire)))
              ("zero_syscall_skips" (atomic-fxbox-ref %gov-zero-syscall-skips (memory-order acquire)))
              ("cold_weight_advised_mb" (quotient (memory-governor-advised-kb) 1024)))))))
