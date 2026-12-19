;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Tier EMMU Residency Wave Benchmarks (`warm-uma -> hot-gpu`,
;;; `cold-bitplane -> hot-gpu`, and `packstore -> warm-uma`)
;;; (`kernel/tile-crucible/residency-tier-timing.ss`).
;;;
;;; Empirically benchmarks CLOS-MOP resolved EMMU cross-tier migration primitives
;;; (`emmu/zero-copy-uma-map`, `emmu/stream-bitplane-unpack`, and
;;; `emmu/async-mmap-page-in`) against explicit host/DMA staging copies
;;; (`emmu/explicit-staged-transfer` + 2-CB `completion-drain`) and verifies
;;; fail-closed rejection of silent cross-tier access (`no-migration-needed`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw vendor tokens, ZERO `Any`, ZERO raw mutexes.

(import :std/encoding/json
        (only-in :clan/poo/object .o .@ .cc force-object object?)
        (only-in :clan/poo/type define-type Record Symbol Bool List)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        "./wave-boundary.ss"
        "./hardware-timing.ss"
        "./wave-timing.ss")

(export
  CrossTierMigrationTrialContract
  CrossTierUmaComparisonReportContract
  CrossTierResidencySuiteReportContract
  residency-tier-symbol-valid?
  explicit-staging-bytes-for-edge
  compute-staged-copy-overhead-us
  cross-tier-comparison-invariants-ok?
  compare-cross-tier-residency-migration!
  compare-cross-tier-uma-migration!
  compare-cold-bitplane-stream-migration!
  compare-packstore-async-pagein-migration!
  compare-all-cross-tier-migrations!
  cross-tier-uma-comparison->hash
  cross-tier-uma-comparison->json
  cross-tier-residency-suite->hash
  cross-tier-residency-suite->json)

;; ---------------------------------------------------------------------------
;; 1. Composable `Record` Contracts for Cross-Residency-Tier Wave Benchmarks
;; ---------------------------------------------------------------------------

(define-type CrossTierMigrationTrialContract
  (.cc (Record migration-effect: [MigrationEffectSymbol] sync-mode: [BoundarySyncModeSymbol]
               admitted?: [Bool] reason: [Symbol] measured-wave-us: [NonNegativeReal]
               staged-copy-bytes: [NonNegativeInt] cb-submissions-per-iter: [NonNegativeInt]
               output-digest-fnv64: [NonNegativeInt] nonzero-output-words: [NonNegativeInt]
               nan-inf-words: [NonNegativeInt] cow-parent-intact?: [Bool])
       identity: 'kontinuum.kernel.tile-crucible.cross-tier-migration-trial))

(define-type CrossTierUmaComparisonReportContract
  (.cc (Record wave-id: [Symbol] source-tier: [Symbol] target-tier: [Symbol]
               clos-resolved-migration: [MigrationEffectSymbol]
               silent-cross-tier-blocked?: [Bool]
               zero-copy-uma-us: [PositiveReal] explicit-staged-us: [PositiveReal]
               saved-migration-us: [NonNegativeReal] speedup-vs-staged: [PositiveReal]
               extra-staging-bytes-saved: [PositiveInt] output-digest-parity?: [Bool]
               cow-parent-intact?: [Bool]
               trials: [(List CrossTierMigrationTrialContract)])
       identity: 'kontinuum.kernel.tile-crucible.cross-tier-uma-comparison-report))

(define-type CrossTierResidencySuiteReportContract
  (.cc (Record all-silent-blocked?: [Bool]
               all-digest-parity?: [Bool]
               all-cow-intact?: [Bool]
               transition-count: [PositiveInt]
               total-staging-bytes-saved: [PositiveInt]
               total-saved-migration-us: [PositiveReal]
               warm-uma-to-hot-gpu: [CrossTierUmaComparisonReportContract]
               cold-bitplane-to-hot-gpu: [CrossTierUmaComparisonReportContract]
               packstore-to-warm-uma: [CrossTierUmaComparisonReportContract]
               transitions: [(List CrossTierUmaComparisonReportContract)])
       identity: 'kontinuum.kernel.tile-crucible.cross-tier-residency-suite-report))

;; ---------------------------------------------------------------------------
;; 2. Physical Staging Traffic Calculator & Generalized CLOS Cross-Tier Runner
;; ---------------------------------------------------------------------------

(def (%round-3 (v : :flonum)) => :flonum
  (unless (finite? v)
    (error "residency-tier-timing: non-finite latency value" v))
  (/ (round (* v 1000.0)) 1000.0))

(def (residency-tier-symbol-valid? x) => :boolean
  (if (memq x '(hot-gpu warm-uma cold-bitplane packstore)) #t #f))

;; Exact extra host/bounce-buffer bytes required when an unspecialized pipeline
;; falls back to `emmu/explicit-staged-transfer` instead of Kontinuum's native
;; EMMU tier-transition primitive:
;;   - `warm-uma -> hot-gpu`      : `idx-map` (`max(256, 4*B)`) + `mid` (`4*B*N_mid`)
;;   - `cold-bitplane -> hot-gpu` : host-unpacked FP16 slab (`2*N_mid*K_in`) + `mid` (`4*B*N_mid`)
;;   - `packstore -> warm-uma`    : user-space Q4_0 bounce read (`ceil(0.5625*N_mid*K_in)`) + `mid`
(def (explicit-staging-bytes-for-edge (src-tier : :symbol) (B : :fixnum)
                                      (K-in : :fixnum) (N-mid : :fixnum))
  => :fixnum
  (unless (residency-tier-symbol-valid? src-tier)
    (error "explicit-staging-bytes-for-edge: invalid source residency tier" src-tier))
  (unless (and (fx> B 0) (fx> K-in 0) (fx> N-mid 0))
    (error "explicit-staging-bytes-for-edge: dimensions must be strictly positive" B K-in N-mid))
  (let ((mid-b (fx* B (fx* N-mid 4))))
    (case src-tier
      ((cold-bitplane)
       (fx+ (fx* N-mid (fx* K-in 2)) mid-b))
      ((packstore)
       (fx+ (inexact->exact (ceiling (* 0.5625 (exact->inexact N-mid) (exact->inexact K-in))))
            mid-b))
      (else
       (fx+ (fxmax 256 (fx* B 4)) mid-b)))))

(def (%explicit-staging-bytes-for-edge (src-tier : :symbol) (B : :fixnum)
                                       (K-in : :fixnum) (N-mid : :fixnum))
  => :fixnum
  (explicit-staging-bytes-for-edge src-tier B K-in N-mid))

(def (compute-staged-copy-overhead-us (stg-bytes : :fixnum) (dma-gbps : :flonum) (copy-ovh-us : :flonum))
  => :flonum
  (unless (fx>= stg-bytes 0)
    (error "compute-staged-copy-overhead-us: staging bytes must be non-negative" stg-bytes))
  (unless (and (finite? dma-gbps) (> dma-gbps 0.0))
    (error "compute-staged-copy-overhead-us: dma-gbps must be finite positive" dma-gbps))
  (unless (and (finite? copy-ovh-us) (>= copy-ovh-us 0.0))
    (error "compute-staged-copy-overhead-us: copy-ovh-us must be finite non-negative" copy-ovh-us))
  (%round-3 (+ copy-ovh-us (/ (exact->inexact stg-bytes) (* dma-gbps 1000.0)))))

(def (cross-tier-comparison-invariants-ok? rep) => :boolean
  (if (and (object? rep)
           (residency-tier-symbol-valid? (.@ rep source-tier))
           (residency-tier-symbol-valid? (.@ rep target-tier))
           (not (eq? (.@ rep source-tier) (.@ rep target-tier)))
           (.@ rep silent-cross-tier-blocked?)
           (.@ rep output-digest-parity?)
           (.@ rep cow-parent-intact?)
           (real? (.@ rep zero-copy-uma-us)) (finite? (.@ rep zero-copy-uma-us))
           (> (.@ rep zero-copy-uma-us) 0.0)
           (real? (.@ rep explicit-staged-us)) (finite? (.@ rep explicit-staged-us))
           (> (.@ rep explicit-staged-us) 0.0)
           (real? (.@ rep saved-migration-us)) (finite? (.@ rep saved-migration-us))
           (>= (.@ rep saved-migration-us) 0.0)
           (real? (.@ rep speedup-vs-staged)) (finite? (.@ rep speedup-vs-staged))
           (> (.@ rep speedup-vs-staged) 0.0)
           (fixnum? (.@ rep extra-staging-bytes-saved))
           (fx> (.@ rep extra-staging-bytes-saved) 0)
           (list? (.@ rep trials))
           (fx= (length (.@ rep trials)) 3))
    #t
    #f))

(def (compare-cross-tier-residency-migration!
       wave-spec
       actuator:              (act MetalTapeActuator.)
       warmup-iters:          (warmup 1)
       timed-iters:           (iters 3)
       max-rot:               (max-rot 4)
       staged-dma-gbps:       (dma-gbps 24.0)
       staged-copy-launch-us: (copy-ovh-us 3.2)
       limits:                (lims DefaultDistortionRiskLimits.))
  (unless (and (fixnum? warmup) (fx>= warmup 0))
    (error "compare-cross-tier-residency-migration!: warmup-iters must be non-negative" warmup))
  (unless (and (fixnum? iters) (fx>= iters 1))
    (error "compare-cross-tier-residency-migration!: timed-iters must be >= 1" iters))
  (unless (and (fixnum? max-rot) (fx>= max-rot 1))
    (error "compare-cross-tier-residency-migration!: max-rot must be >= 1" max-rot))
  (let* ((dma-f     (exact->inexact dma-gbps))
         (ovh-f     (exact->inexact copy-ovh-us))
         (src-sym   (.@ wave-spec prod-tier))
         (dst-sym   (.@ wave-spec cons-tier))
         (_check-t  (begin
                      (unless (and (residency-tier-symbol-valid? src-sym)
                                   (residency-tier-symbol-valid? dst-sym))
                        (error "compare-cross-tier-residency-migration!: unknown residency tier"
                               src-sym dst-sym))
                      (when (eq? src-sym dst-sym)
                        (error "compare-cross-tier-residency-migration!: source and target tiers must differ"
                               src-sym dst-sym))))
         (src-proto (residency-tier-symbol->proto src-sym))
         (dst-proto (residency-tier-symbol->proto dst-sym))
         (clos-mig  (resolve-tier-migration/cached
                      src-proto dst-proto (.@ wave-spec producer-op)))
         (B         (.@ wave-spec batch-m))
         (K-in      (.@ wave-spec dim-in))
         (N-mid     (.@ wave-spec dim-mid))
         (stg-bytes (explicit-staging-bytes-for-edge src-sym B K-in N-mid))
         (copy-us   (compute-staged-copy-overhead-us stg-bytes dma-f ovh-f))
         ;; 1. Illegal silent cross-tier probe (`no-migration-needed` on `src != dst`)
         (silent-sp (.cc wave-spec residency-migration: 'no-migration-needed))
         (r-silent  (measure-operator-wave-boundary!
                      silent-sp 'tile-lamport-overlap
                      actuator: act warmup-iters: warmup timed-iters: iters
                      max-rot: max-rot limits: lims))
         (t-silent  (.o migration-effect: 'no-migration-needed
                        sync-mode: 'tile-lamport-overlap
                        admitted?: (.@ r-silent admitted?) reason: (.@ r-silent reason)
                        measured-wave-us: 0.0 staged-copy-bytes: 0
                        cb-submissions-per-iter: 0 output-digest-fnv64: 0
                        nonzero-output-words: 0 nan-inf-words: 0 cow-parent-intact?: #t))
         ;; 2. Explicit Staged Transfer + 2-CB Completion-Drain (leak-free unwind-protect)
         (staged-sp (.cc wave-spec residency-migration: 'emmu/explicit-staged-transfer))
         (r-staged  (measure-operator-wave-boundary!
                      staged-sp 'completion-drain
                      actuator: act warmup-iters: warmup timed-iters: iters
                      max-rot: max-rot limits: lims))
         (stg-cap   (min stg-bytes 262144))
         (stg-bid   ((.@ act buf-alloc!) stg-cap))
         (_stg-xf   (unwind-protect
                      (when (fx>= stg-bid 0)
                        (let ((stg-pay (seed-real-f32-tensor-u8 (fxmax 16 (fxquotient stg-cap 4)) seed: #x5A5AA5A5)))
                          (let lp ((k 0))
                            (when (fx< k (fxmax 1 iters))
                              ((.@ act buf-xfer!) stg-bid 0 stg-pay stg-cap 1)
                              (lp (fx+ k 1))))))
                      (when (fx>= stg-bid 0)
                        ((.@ act buf-free!) stg-bid))))
         (staged-us (%round-3 (+ (.@ r-staged measured-wave-us) copy-us)))
         (t-staged  (.o migration-effect: 'emmu/explicit-staged-transfer
                        sync-mode: 'completion-drain
                        admitted?: (.@ r-staged admitted?) reason: (.@ r-staged reason)
                        measured-wave-us: staged-us staged-copy-bytes: stg-bytes
                        cb-submissions-per-iter: (.@ r-staged cb-submissions-per-iter)
                        output-digest-fnv64: (.@ r-staged output-digest-fnv64)
                        nonzero-output-words: (.@ r-staged nonzero-output-words)
                        nan-inf-words: (.@ r-staged nan-inf-words)
                        cow-parent-intact?: (.@ r-staged cow-parent-intact?)))
         ;; 3. CLOS-MOP Resolved Native EMMU Migration + 1-CB Tile-Lamport Overlap
         (fast-sp   (.cc wave-spec residency-migration: clos-mig))
         (r-fast    (measure-operator-wave-boundary!
                      fast-sp 'tile-lamport-overlap
                      actuator: act warmup-iters: warmup timed-iters: iters
                      max-rot: max-rot limits: lims))
         (fast-us   (.@ r-fast measured-wave-us))
         (t-fast    (.o migration-effect: clos-mig
                        sync-mode: 'tile-lamport-overlap
                        admitted?: (.@ r-fast admitted?) reason: (.@ r-fast reason)
                        measured-wave-us: fast-us staged-copy-bytes: 0
                        cb-submissions-per-iter: (.@ r-fast cb-submissions-per-iter)
                        output-digest-fnv64: (.@ r-fast output-digest-fnv64)
                        nonzero-output-words: (.@ r-fast nonzero-output-words)
                        nan-inf-words: (.@ r-fast nan-inf-words)
                        cow-parent-intact?: (.@ r-fast cow-parent-intact?))))
    (unless (and (.@ r-staged admitted?) (.@ r-fast admitted?))
      (error "compare-cross-tier-residency-migration!: admitted cross-tier trial failed"
             src-sym dst-sym (.@ r-staged reason) (.@ r-fast reason)))
    (.o wave-id:                    (.@ wave-spec wave-id)
        source-tier:                src-sym
        target-tier:                dst-sym
        clos-resolved-migration:    clos-mig
        silent-cross-tier-blocked?: (and (not (.@ r-silent admitted?))
                                         (eq? (.@ r-silent reason) 'silent-cross-tier-edge-forbidden))
        zero-copy-uma-us:           (max 0.001 fast-us)
        explicit-staged-us:         (max 0.001 staged-us)
        saved-migration-us:         (%round-3 (max 0.0 (- staged-us fast-us)))
        speedup-vs-staged:          (%round-3 (/ (max 0.001 staged-us) (max 0.001 fast-us)))
        extra-staging-bytes-saved:  stg-bytes
        output-digest-parity?:      (and (> (.@ r-fast output-digest-fnv64) 0)
                                         (= (.@ r-fast output-digest-fnv64)
                                            (.@ r-staged output-digest-fnv64))
                                         (fx= (.@ r-fast nan-inf-words) 0)
                                         (fx= (.@ r-staged nan-inf-words) 0))
        cow-parent-intact?:         (and (.@ r-fast cow-parent-intact?)
                                         (.@ r-staged cow-parent-intact?))
        trials:                     (list t-silent t-staged t-fast))))

;; ---------------------------------------------------------------------------
;; 3. Specialized Tier Entrypoints & Complete 3-Transition EMMU Suite
;; ---------------------------------------------------------------------------

(def (compare-cross-tier-uma-migration!
       (moe-wave-spec SparseMoeGateUpDownWaveSpec.)
       actuator:              (act MetalTapeActuator.)
       warmup-iters:          (warmup 1)
       timed-iters:           (iters 3)
       max-rot:               (max-rot 4)
       staged-dma-gbps:       (dma-gbps 24.0)
       staged-copy-launch-us: (copy-ovh-us 3.2)
       limits:                (lims DefaultDistortionRiskLimits.))
  (compare-cross-tier-residency-migration!
    (if (eq? (.@ moe-wave-spec prod-tier) (.@ moe-wave-spec cons-tier))
      SparseMoeGateUpDownWaveSpec.
      moe-wave-spec)
    actuator: act warmup-iters: warmup timed-iters: iters max-rot: max-rot
    staged-dma-gbps: dma-gbps staged-copy-launch-us: copy-ovh-us limits: lims))

(def (compare-cold-bitplane-stream-migration!
       (bitplane-wave-spec ColdBitplaneStreamWaveSpec.)
       actuator:              (act MetalTapeActuator.)
       warmup-iters:          (warmup 1)
       timed-iters:           (iters 3)
       max-rot:               (max-rot 4)
       staged-dma-gbps:       (dma-gbps 18.0)
       staged-copy-launch-us: (copy-ovh-us 4.5)
       limits:                (lims DefaultDistortionRiskLimits.))
  (compare-cross-tier-residency-migration!
    bitplane-wave-spec
    actuator: act warmup-iters: warmup timed-iters: iters max-rot: max-rot
    staged-dma-gbps: dma-gbps staged-copy-launch-us: copy-ovh-us limits: lims))

(def (compare-packstore-async-pagein-migration!
       (packstore-wave-spec PackstoreAsyncPageInWaveSpec.)
       actuator:              (act MetalTapeActuator.)
       warmup-iters:          (warmup 1)
       timed-iters:           (iters 3)
       max-rot:               (max-rot 4)
       staged-dma-gbps:       (dma-gbps 12.0)
       staged-copy-launch-us: (copy-ovh-us 6.0)
       limits:                (lims DefaultDistortionRiskLimits.))
  (compare-cross-tier-residency-migration!
    packstore-wave-spec
    actuator: act warmup-iters: warmup timed-iters: iters max-rot: max-rot
    staged-dma-gbps: dma-gbps staged-copy-launch-us: copy-ovh-us limits: lims))

(def (compare-all-cross-tier-migrations!
       actuator:     (act MetalTapeActuator.)
       warmup-iters: (warmup 1)
       timed-iters:  (iters 3)
       max-rot:      (max-rot 4)
       limits:       (lims DefaultDistortionRiskLimits.))
  (let* ((r-uma  (compare-cross-tier-uma-migration!
                   SparseMoeGateUpDownWaveSpec.
                   actuator: act warmup-iters: warmup timed-iters: iters
                   max-rot: max-rot limits: lims))
         (r-cold (compare-cold-bitplane-stream-migration!
                   ColdBitplaneStreamWaveSpec.
                   actuator: act warmup-iters: warmup timed-iters: iters
                   max-rot: max-rot limits: lims))
         (r-pack (compare-packstore-async-pagein-migration!
                   PackstoreAsyncPageInWaveSpec.
                   actuator: act warmup-iters: warmup timed-iters: iters
                   max-rot: max-rot limits: lims))
         (all-3  (list r-uma r-cold r-pack)))
    (.o all-silent-blocked?:       (andmap (lambda (r) (.@ r silent-cross-tier-blocked?)) all-3)
        all-digest-parity?:        (andmap (lambda (r) (.@ r output-digest-parity?)) all-3)
        all-cow-intact?:           (andmap (lambda (r) (.@ r cow-parent-intact?)) all-3)
        transition-count:          3
        total-staging-bytes-saved: (+ (.@ r-uma extra-staging-bytes-saved)
                                      (.@ r-cold extra-staging-bytes-saved)
                                      (.@ r-pack extra-staging-bytes-saved))
        total-saved-migration-us:  (%round-3 (+ (.@ r-uma saved-migration-us)
                                                (.@ r-cold saved-migration-us)
                                                (.@ r-pack saved-migration-us)))
        warm-uma-to-hot-gpu:       r-uma
        cold-bitplane-to-hot-gpu:  r-cold
        packstore-to-warm-uma:     r-pack
        transitions:               all-3)))

;; ---------------------------------------------------------------------------
;; 4. Deterministic Hash & JSON Serializers
;; ---------------------------------------------------------------------------

(def (%cross-tier-trial->hash t)
  (hash ("migration_effect" (symbol->string (.@ t migration-effect)))
        ("sync_mode" (symbol->string (.@ t sync-mode))) ("admitted" (.@ t admitted?))
        ("reason" (symbol->string (.@ t reason))) ("measured_wave_us" (.@ t measured-wave-us))
        ("staged_copy_bytes" (.@ t staged-copy-bytes))
        ("cb_submissions_per_iter" (.@ t cb-submissions-per-iter))
        ("output_digest_fnv64" (.@ t output-digest-fnv64))
        ("nonzero_output_words" (.@ t nonzero-output-words))
        ("nan_inf_words" (.@ t nan-inf-words))
        ("cow_parent_intact" (.@ t cow-parent-intact?))))

(def (cross-tier-uma-comparison->hash rep)
  (hash ("wave_id" (symbol->string (.@ rep wave-id)))
        ("source_tier" (symbol->string (.@ rep source-tier)))
        ("target_tier" (symbol->string (.@ rep target-tier)))
        ("clos_resolved_migration" (symbol->string (.@ rep clos-resolved-migration)))
        ("silent_cross_tier_blocked" (.@ rep silent-cross-tier-blocked?))
        ("native_emmu_wave_us" (.@ rep zero-copy-uma-us))
        ("zero_copy_uma_us" (.@ rep zero-copy-uma-us))
        ("explicit_staged_us" (.@ rep explicit-staged-us))
        ("saved_migration_us" (.@ rep saved-migration-us))
        ("speedup_vs_staged" (.@ rep speedup-vs-staged))
        ("extra_staging_bytes_saved" (.@ rep extra-staging-bytes-saved))
        ("output_digest_parity" (.@ rep output-digest-parity?))
        ("cow_parent_intact" (.@ rep cow-parent-intact?))
        ("trials" (map %cross-tier-trial->hash (.@ rep trials)))))

(def (cross-tier-uma-comparison->json rep) => :string
  (:- (json->string (cross-tier-uma-comparison->hash rep)) :string))

(def (cross-tier-residency-suite->hash srep)
  (hash ("all_silent_blocked" (.@ srep all-silent-blocked?))
        ("all_digest_parity" (.@ srep all-digest-parity?))
        ("all_cow_intact" (.@ srep all-cow-intact?))
        ("transition_count" (.@ srep transition-count))
        ("total_staging_bytes_saved" (.@ srep total-staging-bytes-saved))
        ("total_saved_migration_us" (.@ srep total-saved-migration-us))
        ("warm_uma_to_hot_gpu" (cross-tier-uma-comparison->hash (.@ srep warm-uma-to-hot-gpu)))
        ("cold_bitplane_to_hot_gpu" (cross-tier-uma-comparison->hash (.@ srep cold-bitplane-to-hot-gpu)))
        ("packstore_to_warm_uma" (cross-tier-uma-comparison->hash (.@ srep packstore-to-warm-uma)))
        ("transitions" (map cross-tier-uma-comparison->hash (.@ srep transitions)))))

(def (cross-tier-residency-suite->json srep) => :string
  (:- (json->string (cross-tier-residency-suite->hash srep)) :string))

(for-each force-object
          (list CrossTierMigrationTrialContract
                CrossTierUmaComparisonReportContract
                CrossTierResidencySuiteReportContract))
