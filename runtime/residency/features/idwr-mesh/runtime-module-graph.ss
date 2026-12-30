;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
;;;
;;; NixOS-Style Declarative Feature Module Composition for Live IDWR Serving.
;;;
;;; Unifies cross-module coupling across:
;;;   - `inram-strided`        (Full-residency zero-copy 1-CB MoE)
;;;   - `oopp-prefill`         (Pyramidal compaction + 2048 super-wave prefill)
;;;   - `idwr-tape-prewarm`    (B=320 OOPP warm-prime + comp?=#t tape closure)
;;;   - `idwr-context-folding` (ICS Org-GQL folding + bounded archive grounding)
;;;   - `jacobi-lookahead`     (Unified multi-branch speculative wave driver)
;;;   - `native-blk40-mtp`     (Zero-duplicate-weight shared-mmap GGUF MTP)
;;;   - `dflash-speculation`   (Block-diffusion drafter, mutually exclusive with MTP)
;;;   - `wave-cert-governor`   (BoundedKl calm prose + 0-wave ZeroUlp span guard)
;;;   - `dynamical-stability`  (Abliterated phase-space & CJK recurrence guard)
;;;
;;; Bound to Shannon Information Theory formal laws:
;;;   `dev/proofs/lean/ShannonEntropyBpat/ShannonSyntacticRooflineRefutationAndLayerLaw.lean`
;;;   (refuting Syntactic Roofline as a formal counterexample and proving universal
;;;    adaptive host-budget scale invariance & sufficient-statistic folding).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model-name hardcodes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in "../bpat-wave-solver/solver.ss"
                 create-bpat-wave-solver
                 bpat-wave-record-telemetry!
                 bpat-wave-solver-stats)
        (only-in "../silence-warm/lifecycle.ss"
                 +silence-warm-phase-idle+
                 +silence-warm-phase-core+
                 +silence-warm-phase-aux+
                 +silence-warm-phase-yielded+
                 +silence-warm-phase-ready+
                 silence-warm-phase-should-yield?
                 silence-warm-request-action
                 silence-warm-perceived-wait-ms
                 silence-warm-post-turn-resume-admissible?
                 silence-warm-phase2-order-ttft-safe?)
        "./thermodynamic-residency-policy.ss"
        "./runtime-module-graph-specs.ss"
        :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
        (only-in :tao3k/kontinuum/runtime/wavefront/temporal-scope-choice-engine
                 TemporalScopeChoiceEngine.
                 ascent-classify-lexicographic-phase-order)
        :tao3k/kontinuum/std/protocols/syntax)

(export
  +idwr-os-floor-bps+
  +idwr-emuu-cap-bps+
  +idwr-emuu-max-bps+
  +idwr-warm-headroom-bps+
  +idwr-mtp-shared-headroom-bps+
  +idwr-default-staging-slots+
  +idwr-decoupled-mtp-kv-floor-mib+
  +idwr-oopp-tail-len+
  +idwr-cold-topology-options+
  +silence-warm-phase-idle+
  +silence-warm-phase-core+
  +silence-warm-phase-aux+
  +silence-warm-phase-yielded+
  +silence-warm-phase-ready+
  silence-warm-phase-should-yield?
  silence-warm-request-action
  silence-warm-perceived-wait-ms
  silence-warm-post-turn-resume-admissible?
  silence-warm-phase2-order-ttft-safe?
  silence-warm-lossless-prime-batch
  idwr-plan-silence-warm-enabled?
  idwr-plan-silence-boot-autowarm?
  idwr-plan-silence-yield-on-live-turn?
  idwr-plan-silence-resume-after-turn?
  idwr-plan-lexicographic-lcb-tiering?
  idwr-plan-tiering-policy
  idwr-plan-classify-reasoning-phase
  idwr-plan-partition-reasoning-experts
  adaptive-ratio-mib
  adaptive-os-floor-mib
  adaptive-emuu-cap-mib
  adaptive-emuu-max-mib
  adaptive-stage-mib
  adaptive-warm-headroom-mib
  thermodynamic-stratum-ledger-feasible?
  thermodynamic-stratum-avail-for-s2-mib
  thermodynamic-stratum-use-inram?
  thermodynamic-stratum-stage-mib
  thermodynamic-stratum-hot-core-mib
  thermodynamic-stratum-cbf-margin-mib
  idwr-expert-tile-density-min-gg-batch
  thermodynamic-stratum-fisher-boundary-cap
  thermodynamic-stratum-fisher-middle-cap
  thermodynamic-stratum-fisher-layer-caps
  thermodynamic-stratum-warm-prime-batch
  oopp-compile-only-prewarm-required?
  adaptive-arena-floor-mib
  routed-full-mib-from-file-and-dense
  quiescent-cold-stream-dflash-attach-admissible?
  emuu-kv-lend-mib
  elastic-pool-concurrency-cap
  elastic-vmm-auto-admissible?
  elastic-vmm-expected-cold-misses
  elastic-vmm-optimal-concurrency
  idwr-runtime-graph-hot-reload-decision
  build-idwr-runtime-module-specs
  resolve-idwr-runtime-module-plan
  publish-active-idwr-runtime-module-plan!
  active-idwr-runtime-module-plan
  active-idwr-runtime-module-plan-gen
  active-idwr-runtime-module-plan-history-depth
  idwr-runtime-graph-hot-reload-check
  idwr-runtime-graph-apply!
  idwr-runtime-graph-rollback!
  idwr-plan-warm-prime-batch
  idwr-plan-effective-warm-prime-batch
  idwr-plan-oopp-compile-only-prewarm?
  idwr-plan-min-verify-gg-batch
  idwr-plan-fisher-boundary-cap
  idwr-plan-fisher-middle-cap
  idwr-plan-prewarm-oopp-compacted?
  idwr-plan-prefill-chunk-cap
  idwr-plan-prewarm-moe-tmp-batch
  idwr-plan-prewarm-token-batch-cap
  idwr-plan-mtp-min-avail-mib
  idwr-plan-aux-drafter-kind
  idwr-plan-decode-cert-floor-rank
  idwr-plan-warm-full-splitk?
  idwr-plan-decouple-slab-cert-bridge?
  idwr-plan-stratum2-regime
  idwr-plan-overram-quiescent-residency?
  idwr-plan-elastic-vmm-pool?
  idwr-plan-vmm-lend-free-kv?
  idwr-plan-bpat-cold-miss-prune?
  idwr-plan-cold-tail-simd-max-load
  idwr-plan-online-gamma-fit?
  idwr-plan-cbf-min-os-headroom-mib
  idwr-plan-hot-core-mib
  idwr-plan-staging-mib
  idwr-plan-cbf-margin-mib
  idwr-plan-bpat-wave-solver?
  idwr-plan-bpat-max-observer-bps
  active-idwr-bpat-wave-solver
  idwr-bpat-wave-solver-observe-wave!
  idwr-bpat-wave-solver-stats
  idwr-plan-hot-reload-safe?
  idwr-plan->summary-alist
  IdwrRuntimeModuleGraph.)

;; Pure mathematical thermodynamic residency / Fisher-CBF / Elastic-VMM laws live in
;; `./thermodynamic-residency-policy.ss` and are re-exported above to keep this declarative
;; feature module graph concise (< 900 lines).

;; Lock-free generational live publication cell + bounded rollback ring (`<= 16` plans).
(def +idwr-plan-history-max+ 16)
(def *active-idwr-runtime-plan-box* (make-atomic-box #f))
(def *active-idwr-runtime-plan-gen* (make-atomic-fxbox 0))
(def *active-idwr-runtime-plan-hist-box* (make-atomic-box '()))
(def *active-idwr-runtime-plan-gate* (make-completion-fifo-gate 'idwr-runtime-plan-gate))

(def (%take-at-most (xs : :list) (n : :fixnum)) => :list
  (if (or (null? xs) (fx<= n 0))
    '()
    (cons (car xs) (%take-at-most (cdr xs) (fx- n 1)))))

(def (publish-active-idwr-runtime-module-plan! (plan : feature-module-plan)) => :fixnum
  (with-completion-fifo-gate *active-idwr-runtime-plan-gate*
    (let ((prev (atomic-box-ref *active-idwr-runtime-plan-box*)))
      (when (feature-module-plan? prev)
        (let ((hist (atomic-box-ref *active-idwr-runtime-plan-hist-box*)))
          (atomic-box-set! *active-idwr-runtime-plan-hist-box*
                           (%take-at-most (cons prev hist) +idwr-plan-history-max+))))
      (atomic-box-set! *active-idwr-runtime-plan-box* plan)
      (fx+ (atomic-fxbox-fetch-add! *active-idwr-runtime-plan-gen* 1 (memory-order acquire-release)) 1))))

(def (active-idwr-runtime-module-plan)
  (atomic-box-ref *active-idwr-runtime-plan-box*))

(def (active-idwr-runtime-module-plan-gen) => :fixnum
  (atomic-fxbox-ref *active-idwr-runtime-plan-gen* (memory-order acquire)))

(def (active-idwr-runtime-module-plan-history-depth) => :fixnum
  (length (atomic-box-ref *active-idwr-runtime-plan-hist-box*)))

;; Pure transport-agnostic hot-reload evaluator:
;; returns `(values verdict active-gen plan-or-reason tainted-keys)` with ZERO HTTP status codes
;; or wire-format JSON dicts inside `runtime/`.
(def (idwr-runtime-graph-hot-reload-check (candidate-specs : :list))
  (let ((cur (active-idwr-runtime-module-plan))
        (gen (active-idwr-runtime-module-plan-gen)))
    (if (not (feature-module-plan? cur))
      (values 'no-active-plan gen #f '())
      (let-values (((ok? cand) (eval-feature-module-graph candidate-specs)))
        (if (not ok?)
          (values 'candidate-rejected gen (feature-module-plan-error-reason cand) '())
          (let* ((tainted (feature-module-plan-cold-tainted-keys +idwr-cold-topology-options+ cur cand))
                 (dec     (idwr-runtime-graph-hot-reload-decision #t #t (length tainted))))
            (values dec gen cand tainted)))))))

;; Pure transport-agnostic optimistic-CAS atomic `apply!` (`elastic_vmm_auto_cbf_cas_apply_and_gamma_lending_sound`):
;; serializes shadow eval + `expected-gen` check + cold-option firewall + atomic publication + history push.
;; Returns `(values verdict gen-after plan-or-reason tainted-keys)` — NEVER mutates active gen on failure!
(def (idwr-runtime-graph-apply! (candidate-specs : :list)
                                (expected-gen : :fixnum := 0)
                                (allow-cold-switch? : :boolean := #f))
  (with-completion-fifo-gate *active-idwr-runtime-plan-gate*
    (let ((cur (atomic-box-ref *active-idwr-runtime-plan-box*))
          (gen (atomic-fxbox-ref *active-idwr-runtime-plan-gen* (memory-order acquire))))
      (if (not (feature-module-plan? cur))
        (values 'no-active-plan gen #f '())
        (let-values (((ok? cand) (eval-feature-module-graph candidate-specs)))
          (cond
            ((not ok?)
             (values 'candidate-rejected gen (feature-module-plan-error-reason cand) '()))
            ((and (fx> expected-gen 0) (not (fx= expected-gen gen)))
             (values 'gen-conflict gen cur '()))
            (else
             (let ((tainted (if allow-cold-switch?
                              '()
                              (feature-module-plan-cold-tainted-keys +idwr-cold-topology-options+ cur cand))))
               (if (pair? tainted)
                 (values 'cold-option-tainted gen cand tainted)
                 (let ((hist (atomic-box-ref *active-idwr-runtime-plan-hist-box*)))
                   (atomic-box-set! *active-idwr-runtime-plan-hist-box*
                                    (%take-at-most (cons cur hist) +idwr-plan-history-max+))
                   (atomic-box-set! *active-idwr-runtime-plan-box* cand)
                   (let ((ng (fx+ (atomic-fxbox-fetch-add! *active-idwr-runtime-plan-gen* 1 (memory-order acquire-release)) 1)))
                     (values 'applied ng cand '()))))))))))))

;; Pure transport-agnostic O(1) atomic `rollback!` (`nixos-rebuild --rollback` semantics):
;; restores previous verified plan from bounded history ring with monotonic generation bump.
(def (idwr-runtime-graph-rollback!)
  (with-completion-fifo-gate *active-idwr-runtime-plan-gate*
    (let ((hist (atomic-box-ref *active-idwr-runtime-plan-hist-box*))
          (gen  (atomic-fxbox-ref *active-idwr-runtime-plan-gen* (memory-order acquire))))
      (if (or (null? hist) (not (feature-module-plan? (car hist))))
        (values 'no-history gen #f)
        (let ((prev (car hist)))
          (atomic-box-set! *active-idwr-runtime-plan-hist-box* (cdr hist))
          (atomic-box-set! *active-idwr-runtime-plan-box* prev)
          (let ((ng (fx+ (atomic-fxbox-fetch-add! *active-idwr-runtime-plan-gen* 1 (memory-order acquire-release)) 1)))
            (values 'rolled-back ng prev)))))))

;; Build the canonical NixOS-style list of `feature-module-spec` declarations for
;; Declarative module spec builder `build-idwr-runtime-module-specs` lives in
;; `./runtime-module-graph-specs.ss` and is re-exported above.

(def (resolve-idwr-runtime-module-plan
       inram-strided?:    (inram? : :boolean := #f)
       elastic-vmm-pool?: (elastic-pool? #f)
       oopp-enabled?:     (oopp? : :boolean := #t)
       prewarm-enabled?:  (prewarm? : :boolean := #t)
       ics-enabled?:      (ics? : :boolean := #t)
       jacobi-enabled?:   (jacobi? : :boolean := #t)
       has-nextn-mtp?:    (has-mtp? : :boolean := #f)
       has-dflash-ckpt?:  (has-df? : :boolean := #f)
       mtp-slice-mmap?:   (mtp-slice? : :boolean := #t)
       avail-ram-mib:     (avail-opt #f)
       swap-used-mib:     (swap-mib : :fixnum := 0)
       delta-swapouts:    (delta-swaps : :fixnum := 0)
       pressure-level:    (prs : :fixnum := 0)
       abliterated?:      (ablit? : :boolean := #f)
       mtp-min-avail-mib: (mtp-min : :fixnum := +idwr-decoupled-mtp-kv-floor-mib+)
       default-pf-cap:    (def-pf-cap : :fixnum := 512)
       min-gg-batch:      (min-gg : :fixnum := 8)
       uma-ceiling-mib:   (uma-opt #f)
       gpu-cap-mib:       (gcap-opt #f)
       os-floor-mib:      (os-floor-opt #f)
       cbf-min-os-headroom-mib: (cbf-os-opt #f)
       cold-tail-host-simd-max-load: (cold-tail-max : :fixnum := 0)
       spine-mib:         (spine-opt #f)
       emuu-cap-mib:      (emuu-opt #f)
       routed-full-mib:   (routed-opt #f)
       engram-disk-mib:   (engram-m : :fixnum := 0)
       n-layers:          (n-lays : :fixnum := 40)
       n-experts:         (n-exps : :fixnum := 128)
       top-k:             (tk : :fixnum := 8)
       boundary-layers:   (b-lays : :fixnum := 4)
       staging-slots:     (stg-slots : :fixnum := +idwr-default-staging-slots+)
       slice-bytes:       (sbytes : :integer := 2097152)) => feature-module-plan
  (eval-feature-module-graph!
    (build-idwr-runtime-module-specs
      inram-strided?: inram?
      elastic-vmm-pool?: elastic-pool?
      oopp-enabled?: oopp?
      prewarm-enabled?: prewarm?
      ics-enabled?: ics?
      jacobi-enabled?: jacobi?
      has-nextn-mtp?: has-mtp?
      has-dflash-ckpt?: has-df?
      mtp-slice-mmap?: mtp-slice?
      avail-ram-mib: avail-opt
      swap-used-mib: swap-mib
      delta-swapouts: delta-swaps
      pressure-level: prs
      abliterated?: ablit?
      mtp-min-avail-mib: mtp-min
      default-pf-cap: def-pf-cap
      min-gg-batch: min-gg
      uma-ceiling-mib: uma-opt
      gpu-cap-mib: gcap-opt
      os-floor-mib: os-floor-opt
      cbf-min-os-headroom-mib: cbf-os-opt
      cold-tail-host-simd-max-load: cold-tail-max
      spine-mib: spine-opt
      emuu-cap-mib: emuu-opt
      routed-full-mib: routed-opt
      engram-disk-mib: engram-m
      n-layers: n-lays
      n-experts: n-exps
      top-k: tk
      boundary-layers: b-lays
      staging-slots: stg-slots
      slice-bytes: sbytes)))

(def (idwr-plan-warm-prime-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'warm-prime-batch 4) :fixnum))

(def (idwr-plan-effective-warm-prime-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'effective-warm-prime-batch
        (idwr-plan-warm-prime-batch plan)) :fixnum))

(def (idwr-plan-oopp-compile-only-prewarm? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'oopp-compile-only-prewarm #f) #t))

(def (idwr-plan-min-verify-gg-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'min-verify-gg-batch 8) :fixnum))

(def (idwr-plan-fisher-boundary-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'fisher-boundary-cap 0) :fixnum))

(def (idwr-plan-fisher-middle-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'fisher-middle-cap 0) :fixnum))

(def (idwr-plan-prewarm-oopp-compacted? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'prewarm-oopp-compacted #f) #t))

(def (idwr-plan-prefill-chunk-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prefill-chunk-cap 512) :fixnum))

(def (idwr-plan-prewarm-moe-tmp-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prewarm-moe-tmp-batch 64) :fixnum))

(def (idwr-plan-prewarm-token-batch-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prewarm-token-cap 64) :fixnum))

(def (idwr-plan-mtp-min-avail-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'mtp-min-avail-mib +idwr-decoupled-mtp-kv-floor-mib+) :fixnum))

(def (idwr-plan-aux-drafter-kind (plan : feature-module-plan)) => :symbol
  (:- (feature-module-plan-option plan 'aux-drafter-kind 'none) :symbol))

(def (idwr-plan-decode-cert-floor-rank (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'decode-cert-floor-rank 1) :fixnum))

;; Pure Lean-bound In-RAM Split-K prewarm decoupling (`inram_warm_full_splitk_and_hook_order_closure_sound`):
;; returns `#t` whenever `inram-strided` is enabled OR `allow-sync-pack?` is `#t`.
(def (idwr-plan-warm-full-splitk? (plan : feature-module-plan) (allow-sync-pack? : :boolean := #f)) => :boolean
  (or allow-sync-pack?
      (and (feature-module-plan-option plan 'warm-full-splitk #f) #t)))

;; Pure Lean-bound In-RAM slab cert-bridge decoupling (`inram_decoupled_slab_bridge_and_dflash_tau_priors_sound`):
;; In-RAM Strided models hold 100% of experts resident in UMA (0 Tier-2 staging copies);
;; decoupling `slab-drv-opt` in non-thinking `BoundedKl` mode avoids 20-30x benign prose morphs,
;; `+35` `ind-cache` misses, and `DFlash` canary starvation while keeping thinking/ZeroUlp coupled.
(def (idwr-plan-decouple-slab-cert-bridge?
       (plan : feature-module-plan)
       (thinking? : :boolean := #f)
       (caller-floor-rank : :fixnum := 0)) => :boolean
  (and (feature-module-plan-option plan 'decouple-slab-cert-bridge #f)
       (not thinking?)
       (fx= caller-floor-rank 0)))

(def (idwr-plan-stratum2-regime (plan : feature-module-plan)) => :symbol
  (:- (feature-module-plan-option plan 'stratum2-regime 'overram-capsule-ring) :symbol))

;; Unified Over-RAM quiescent residency regime (`SMH-2d`,
;; `OverramResidencyWakeAndRecurrentOpenSpanLaw.lean`):
;; admits BOTH healthy `'elastic-overram-vmm-pool` and degraded `'overram-capsule-ring`
;; for WARM hydrated premount and post-turn quiescent promotion (skipping strictly `'inram-strided`).
(def (idwr-plan-overram-quiescent-residency? plan) => :boolean
  (and (feature-module-plan? plan)
       (let ((reg (idwr-plan-stratum2-regime (:- plan feature-module-plan))))
         (or (eq? reg 'elastic-overram-vmm-pool)
             (eq? reg 'overram-capsule-ring)))))

(def (idwr-plan-elastic-vmm-pool? (plan : feature-module-plan)) => :boolean
  (feature-module-plan-enabled? plan 'elastic-overram-vmm-pool))

(def (idwr-plan-vmm-lend-free-kv? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'vmm-lend-free-kv-to-experts #f) #t))

(def (idwr-plan-bpat-cold-miss-prune? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'bpat-cold-miss-prune-tree #f) #t))

(def (idwr-plan-cold-tail-simd-max-load (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'cold-tail-host-simd-max-load 0) :fixnum))

(def (idwr-plan-online-gamma-fit? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'online-gamma-concurrency-fit #f) #t))

(def (idwr-plan-cbf-min-os-headroom-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'cbf-min-os-headroom-mib
        (feature-module-plan-option plan 'os-floor-mib 0)) :fixnum))

(def (idwr-plan-hot-core-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'stratum2-hot-core-mib 0) :fixnum))

(def (idwr-plan-staging-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'stratum2-staging-mib 0) :fixnum))

(def (idwr-plan-cbf-margin-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'cbf-margin-mib 0) :fixnum))

(def (idwr-plan-bpat-wave-solver? (plan : feature-module-plan)) => :boolean
  (feature-module-plan-enabled? plan 'bpat-wave-solver))

(def (idwr-plan-bpat-max-observer-bps (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'bpat-solver-max-observer-bps 900) :fixnum))

(def (idwr-plan-silence-warm-enabled? (plan : feature-module-plan)) => :boolean
  (feature-module-plan-enabled? plan 'silence-background-warm))

(def (idwr-plan-silence-boot-autowarm? (plan : feature-module-plan)) => :boolean
  (and (idwr-plan-silence-warm-enabled? plan)
       (and (feature-module-plan-option plan 'silence-boot-autowarm #t) #t)))

(def (idwr-plan-silence-yield-on-live-turn? (plan : feature-module-plan)) => :boolean
  (and (idwr-plan-silence-warm-enabled? plan)
       (and (feature-module-plan-option plan 'silence-yield-on-live-turn #t) #t)))

(def (idwr-plan-silence-resume-after-turn? (plan : feature-module-plan)) => :boolean
  (and (idwr-plan-silence-warm-enabled? plan)
       (and (feature-module-plan-option plan 'silence-resume-after-turn #t) #t)))

(def (idwr-plan-lexicographic-lcb-tiering? (plan : feature-module-plan)) => :boolean
  (feature-module-plan-enabled? plan 'lexicographic-lcb-tiering))

(def (idwr-plan-tiering-policy (plan : feature-module-plan))
  (feature-module-plan-option plan 'lexicographic-lcb-tiering-policy LexicographicLcbTieringPolicy.))

(def (idwr-plan-classify-reasoning-phase
       (has-ascent-alert? : :boolean)
       (has-lineage-cut? : :boolean)
       (has-temporal-chain? : :boolean)
       (has-multi-world? : :boolean)) => :symbol
  (ascent-classify-lexicographic-phase-order
    has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?
    engine: TemporalScopeChoiceEngine.))

(def (idwr-plan-partition-reasoning-experts
       (plan : feature-module-plan)
       (candidates : :list)
       (cap-per-layer : :fixnum)
       (floor-req : :fixnum)
       (phase-sym : :symbol)
       (cbf-deficit-mib : :fixnum := 0))
  (tiering-policy-partition-candidates
    (idwr-plan-tiering-policy plan)
    candidates cap-per-layer floor-req phase-sym cbf-deficit-mib))

;; Process-scoped SRFI-230 BpatWaveSolver telemetry hub (zero-lock relaxed wave counters).
(def *active-idwr-bpat-wave-solver* (create-bpat-wave-solver))

(def (active-idwr-bpat-wave-solver)
  *active-idwr-bpat-wave-solver*)

(def (idwr-bpat-wave-solver-observe-wave!
       (cold-misses : :fixnum) (dma-experts : :fixnum)
       (simd-experts : :fixnum) (simd-toks : :fixnum)
       (simd-us : :fixnum) (dma-us : :fixnum)
       (acc-mtok : :fixnum) (obs-bytes : :fixnum := 64)) => :void
  (bpat-wave-record-telemetry!
    *active-idwr-bpat-wave-solver*
    cold-misses dma-experts simd-experts simd-toks simd-us dma-us acc-mtok obs-bytes))

(def (idwr-bpat-wave-solver-stats) => :list
  (bpat-wave-solver-stats *active-idwr-bpat-wave-solver*))

(def (idwr-plan-hot-reload-safe?
       (old-plan : feature-module-plan)
       (new-plan : feature-module-plan)) => :boolean
  (null? (feature-module-plan-cold-tainted-keys +idwr-cold-topology-options+ old-plan new-plan)))

(def (idwr-plan->summary-alist (plan : feature-module-plan)) => :list
  `((enabled-modules . ,(feature-module-plan-enabled-ids plan))
    (aux-drafter-kind . ,(idwr-plan-aux-drafter-kind plan))
    (prefill-chunk-cap . ,(idwr-plan-prefill-chunk-cap plan))
    (warm-prime-batch . ,(idwr-plan-warm-prime-batch plan))
    (effective-warm-prime-batch . ,(idwr-plan-effective-warm-prime-batch plan))
    (oopp-compile-only-prewarm? . ,(idwr-plan-oopp-compile-only-prewarm? plan))
    (min-verify-gg-batch . ,(idwr-plan-min-verify-gg-batch plan))
    (fisher-boundary-cap . ,(idwr-plan-fisher-boundary-cap plan))
    (fisher-middle-cap . ,(idwr-plan-fisher-middle-cap plan))
    (warm-full-splitk? . ,(idwr-plan-warm-full-splitk? plan #f))
    (decouple-slab-cert-bridge? . ,(idwr-plan-decouple-slab-cert-bridge? plan #f 0))
    (prewarm-oopp-compacted? . ,(idwr-plan-prewarm-oopp-compacted? plan))
    (stratum2-regime . ,(idwr-plan-stratum2-regime plan))
    (elastic-vmm-pool? . ,(idwr-plan-elastic-vmm-pool? plan))
    (vmm-lend-free-kv? . ,(idwr-plan-vmm-lend-free-kv? plan))
    (bpat-cold-miss-prune? . ,(idwr-plan-bpat-cold-miss-prune? plan))
    (cold-tail-host-simd-max-load . ,(idwr-plan-cold-tail-simd-max-load plan))
    (online-gamma-concurrency-fit? . ,(idwr-plan-online-gamma-fit? plan))
    (cbf-min-os-headroom-mib . ,(idwr-plan-cbf-min-os-headroom-mib plan))
    (stratum2-hot-core-mib . ,(idwr-plan-hot-core-mib plan))
    (stratum2-staging-mib . ,(idwr-plan-staging-mib plan))
    (cbf-margin-mib . ,(idwr-plan-cbf-margin-mib plan))
    (bpat-wave-solver? . ,(idwr-plan-bpat-wave-solver? plan))
    (bpat-max-observer-bps . ,(idwr-plan-bpat-max-observer-bps plan))
    (silence-background-warm? . ,(idwr-plan-silence-warm-enabled? plan))
    (silence-boot-autowarm? . ,(idwr-plan-silence-boot-autowarm? plan))
    (silence-yield-on-live-turn? . ,(idwr-plan-silence-yield-on-live-turn? plan))
    (silence-resume-after-turn? . ,(idwr-plan-silence-resume-after-turn? plan))
    (lexicographic-lcb-tiering? . ,(idwr-plan-lexicographic-lcb-tiering? plan))))

(.def (IdwrRuntimeModuleGraph. self [])
  role:                   'nixos-declarative-idwr-module-graph
  build-specs:            build-idwr-runtime-module-specs
  resolve-plan:           resolve-idwr-runtime-module-plan
  publish-active-plan!:   publish-active-idwr-runtime-module-plan!
  active-plan:            active-idwr-runtime-module-plan
  active-plan-gen:        active-idwr-runtime-module-plan-gen
  hot-reload-check:       idwr-runtime-graph-hot-reload-check
  warm-prime-batch:       idwr-plan-warm-prime-batch
  effective-warm-prime-batch: idwr-plan-effective-warm-prime-batch
  oopp-compile-only-prewarm?: idwr-plan-oopp-compile-only-prewarm?
  min-verify-gg-batch:    idwr-plan-min-verify-gg-batch
  fisher-boundary-cap:    idwr-plan-fisher-boundary-cap
  fisher-middle-cap:      idwr-plan-fisher-middle-cap
  fisher-layer-caps:      thermodynamic-stratum-fisher-layer-caps
  prewarm-oopp-compacted?: idwr-plan-prewarm-oopp-compacted?
  prefill-chunk-cap:      idwr-plan-prefill-chunk-cap
  prewarm-moe-tmp-batch:  idwr-plan-prewarm-moe-tmp-batch
  prewarm-token-batch-cap: idwr-plan-prewarm-token-batch-cap
  mtp-min-avail-mib:      idwr-plan-mtp-min-avail-mib
  aux-drafter-kind:       idwr-plan-aux-drafter-kind
  decode-cert-floor-rank: idwr-plan-decode-cert-floor-rank
  warm-full-splitk?:      idwr-plan-warm-full-splitk?
  decouple-slab-cert-bridge?: idwr-plan-decouple-slab-cert-bridge?
  stratum2-regime:        idwr-plan-stratum2-regime
  hot-core-mib:           idwr-plan-hot-core-mib
  staging-mib:            idwr-plan-staging-mib
  cbf-margin-mib:         idwr-plan-cbf-margin-mib
  bpat-wave-solver?:      idwr-plan-bpat-wave-solver?
  bpat-max-observer-bps:  idwr-plan-bpat-max-observer-bps
  silence-warm-enabled?:  idwr-plan-silence-warm-enabled?
  silence-boot-autowarm?: idwr-plan-silence-boot-autowarm?
  silence-yield-on-live-turn?: idwr-plan-silence-yield-on-live-turn?
  silence-resume-after-turn?:  idwr-plan-silence-resume-after-turn?
  lexicographic-lcb-tiering?:  idwr-plan-lexicographic-lcb-tiering?
  tiering-policy:         idwr-plan-tiering-policy
  classify-reasoning-phase:    idwr-plan-classify-reasoning-phase
  partition-reasoning-experts: idwr-plan-partition-reasoning-experts
  hot-reload-safe?:            idwr-plan-hot-reload-safe?
  plan->summary-alist:    idwr-plan->summary-alist)
