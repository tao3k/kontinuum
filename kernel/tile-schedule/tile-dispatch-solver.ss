;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Pareto-Occupancy POO Tile Engine & Dispatch Solver
;;; (`kernel/tile-schedule/tile-dispatch-solver.ss`).
;;;
;;; Formal Feature Name:        `pareto-tile-engine`
;;; Formal Implementation Name: `pareto-sram-occupancy-dispatch-solver`
;;;
;;; Architectural Properties:
;;;   - ZERO hardcoded macOS/Apple/CUDA thresholds, ZERO raw C enum numbers,
;;;     ZERO magic SRAM byte constants, and ZERO model-specific dimension defaults.
;;;   - Every tile descriptor's SRAM footprint and live MMA accumulator count are
;;;     derived algebraically from tile geometry (`kernel/s-tile-lang/contract.ss`).
;;;   - Smooth compute/memory overlap + Little's Law SRAM Occupancy + Register-File
;;;     Live-MMA Admissibility Guard parameterized purely by the active
;;;     `AcceleratorProfileContract` JSON profile.
;;;   - Wait-free CAS-COW catalog & striped concurrent memoization (`O(1)` hot lookup).

(import (only-in :clan/poo/object .def .o .@ .call .ref force-object)
        :std/sync/atomic
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
                 +cbn-verify-op-catalog+)
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        "./ascend-davinci-ub-cube-router.ss"
        "./ordered-egraph-cps-mimo.ss"
        "./tile-descriptor-catalog.ss"
        "./tile-dispatch-cost-model.ss"
        "./superwave-dispatch-planner.ss")

(export
  (import: "./ascend-davinci-ub-cube-router.ss")
  (import: "./ordered-egraph-cps-mimo.ss")
  (import: "./tile-descriptor-catalog.ss")
  (import: "./tile-dispatch-cost-model.ss")
  (import: "./superwave-dispatch-planner.ss")
  ;; Tile-engine contract vocabulary (owned by `kernel/s-tile-lang/contract.ss`), re-exported
  ;; by name only so dispatch consumers keep one import without pulling the whole language.
  QuantDtypeSymbol TileOperatorSymbol TileFamilySymbol AccumulatorPrecisionSymbol
  BatchCoverageModeSymbol RecurrentCommitPolicySymbol
  ggml-wire-dtype->symbol symbol->ggml-wire-dtype
  quant-dtype-block-spec quant-dtype-bytes-per-weight
  compute-tile-sram-bytes compute-live-mma-accumulators
  TileKernelDescriptorContract TileEngineContract
  (struct-out tile-kernel-descriptor)
  (struct-out tile-dispatch-plan)
  (struct-out c-tree-resource-report)
  analyze-tile-op-resources
  tile-resource-static-penalty
  make-algebraic-tile-descriptor
  UnifiedTileEngine.
  solve-tile-dispatch-plan
  solve-tile-dispatch-plan-for-catalog
  solve-q4-gpu-dispatch-plan
  solve-cake-verified-tile-plan
  solve-moe-hot-tile-name
  select-recurrent-commit-policy
  profile-prefer-snap-over-ro-gdn?
  flush-tile-dispatch-cache!
  tile-dispatch-vsync-admissible?
  solve-vsync-microquantum-plan
  solve-mimo-dark-slot-wave-plan
  solve-cps-megakernel-wave-plan)

;; 3. Unified Thread-Safe Memoized POO Tile Engine (`UnifiedTileEngine.`)
(defstruct %tile-engine-catalog-state
  ((extra-descs : :list) index-table catalog-indexes)
  final: #t)

(def +tile-engine-cache+ (.call ParetoOverlapOptimizer. make-memo-cache))
(def +tile-engine-catalog-box+
  (make-atomic-box (%tile-engine-catalog-state '() #f (make-hash-table))))

(def (%build-descriptor-index descs)
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (d)
        (let ((k (cons (tile-kernel-descriptor-op-kind d)
                       (tile-kernel-descriptor-weight-dtype d))))
          (hash-put! ht k (cons d (or (hash-get ht k) '())))))
      descs)
    (hash-for-each (lambda (k v) (hash-put! ht k (reverse v))) ht)
    ht))

(def (%catalog-candidates-for catalog-key descs op-kind dtype)
  (let* ((st0 (:- (atomic-box-ref +tile-engine-catalog-box+ (memory-order acquire))
                  %tile-engine-catalog-state))
         (idx (or (hash-get (%tile-engine-catalog-state-catalog-indexes st0) catalog-key)
                  (let ((built (%build-descriptor-index descs)))
                    (let lp ()
                      (let* ((st  (:- (atomic-box-ref +tile-engine-catalog-box+ (memory-order acquire))
                                      %tile-engine-catalog-state))
                             (cix (%tile-engine-catalog-state-catalog-indexes st))
                             (hit (hash-get cix catalog-key)))
                        (if hit
                          hit
                          (let ((nxt (if (fx>= (hash-length cix) 64)
                                       (make-hash-table)
                                       (hash-copy cix))))
                            (hash-put! nxt catalog-key built)
                            (if (eq? (atomic-box-compare-and-swap!
                                       +tile-engine-catalog-box+ st
                                       (%tile-engine-catalog-state
                                         (%tile-engine-catalog-state-extra-descs st)
                                         (%tile-engine-catalog-state-index-table st)
                                         nxt)
                                       (memory-order acquire-release))
                                     st)
                              built
                              (lp))))))))))
    (or (hash-get idx (cons op-kind dtype)) '())))

(def (%descriptor-candidates-for self op-kind dtype)
  (let ((idx (let lp ()
               (let* ((st (:- (atomic-box-ref +tile-engine-catalog-box+ (memory-order acquire))
                              %tile-engine-catalog-state))
                      (it (%tile-engine-catalog-state-index-table st)))
                 (if it
                   it
                   (let ((built (%build-descriptor-index
                                  (append (%tile-engine-catalog-state-extra-descs st)
                                          (.@ self base-catalog)))))
                     (if (eq? (atomic-box-compare-and-swap!
                                +tile-engine-catalog-box+ st
                                (%tile-engine-catalog-state
                                  (%tile-engine-catalog-state-extra-descs st)
                                  built
                                  (%tile-engine-catalog-state-catalog-indexes st))
                                (memory-order acquire-release))
                              st)
                       built
                       (lp))))))))
    (or (hash-get idx (cons op-kind dtype)) '())))

(def (flush-tile-dispatch-cache!)
  (let lp ()
    (let ((st (:- (atomic-box-ref +tile-engine-catalog-box+ (memory-order acquire))
                  %tile-engine-catalog-state)))
      (unless (eq? (atomic-box-compare-and-swap!
                     +tile-engine-catalog-box+ st
                     (%tile-engine-catalog-state
                       (%tile-engine-catalog-state-extra-descs st)
                       #f
                       (make-hash-table))
                     (memory-order acquire-release))
                   st)
        (lp))))
  (flush-superwave-dispatch-cache!)
  (.call ParetoOverlapOptimizer. memo-clear! +tile-engine-cache+))

;; Exact integer power-of-2 dimension bucket (`O(1)` bit-length) for bounded cache keys
(def (%dim-bucket (d : :fixnum)) => :fixnum
  (let ((clamped (fxmax 64 d)))
    (fxarithmetic-shift-left 1 (fx- (integer-length clamped) 1))))

(def (%regrid-plan cached (B : :fixnum))
  (if (eq? cached 'none)
    #f
    (let* ((tm (tile-dispatch-plan-tile-m cached))
           (gy (%cdiv B tm)))
      (if (fx= gy (tile-dispatch-plan-grid-y cached))
        cached
        (make-tile-dispatch-plan
          (tile-dispatch-plan-feature-name cached)
          (tile-dispatch-plan-implementation-name cached)
          (tile-dispatch-plan-pso-name cached)
          (tile-dispatch-plan-rows-per-tg cached)
          gy
          (tile-dispatch-plan-tg-threads cached)
          (tile-dispatch-plan-estimated-us cached)
          tm
          (tile-dispatch-plan-sram-bytes cached)
          (tile-dispatch-plan-live-mma-accumulators cached))))))

(.def (UnifiedTileEngine. self [ParetoOverlapOptimizer.])
  feature-name:        'pareto-tile-engine
  implementation-name: 'pareto-sram-occupancy-dispatch-solver
  dag-algorithm:       'csr-tarjan-scc-critical-path
  zero-ulp-exact?:     #t
  base-catalog:        +unified-tile-descriptors+

  .descriptors:
   (lambda ()
     (let ((st (:- (atomic-box-ref +tile-engine-catalog-box+ (memory-order acquire))
                   %tile-engine-catalog-state)))
       (append (%tile-engine-catalog-state-extra-descs st) (.@ self base-catalog))))

  .register-descriptor!:
   (lambda (desc)
     (unless (tile-kernel-descriptor? desc)
       (error "UnifiedTileEngine.register-descriptor!: expected tile-kernel-descriptor" desc))
     (let lp ()
       (let ((st (:- (atomic-box-ref +tile-engine-catalog-box+ (memory-order acquire))
                     %tile-engine-catalog-state)))
         (unless (eq? (atomic-box-compare-and-swap!
                        +tile-engine-catalog-box+ st
                        (%tile-engine-catalog-state
                          (cons desc (%tile-engine-catalog-state-extra-descs st))
                          #f
                          (%tile-engine-catalog-state-catalog-indexes st))
                        (memory-order acquire-release))
                      st)
           (lp))))
     (.call self memo-clear! +tile-engine-cache+)
     desc)

  .admissible?:
   (lambda (desc profile op-kind dtype B (sxhalf? #t) (require-0ulp-body? #t))
     (tile-descriptor-admissible? desc profile op-kind (ggml-wire-dtype->symbol dtype) B sxhalf? require-0ulp-body?))

  .predict-latency-us:
   (lambda (desc profile B N K)
     (tile-descriptor-predict-us desc profile B N K))

  .select-recurrent-commit-policy:
   (lambda (profile)
     (if (fx< (.@ profile async-blit-us) (.@ profile recur-replay-base-us))
       'async-snapshot-zero-replay
       'readonly-prefix-replay))

  .solve-plan:
   (lambda (profile op-kind dtype-or-id B N K (sxhalf? #t) (require-0ulp-body? #t))
     (unless (and (fixnum? B) (fx> B 0) (fixnum? N) (fx> N 0) (fixnum? K) (fx> K 0))
       (error "UnifiedTileEngine.solve-plan: B, N, K must be positive fixnums" B N K))
     (let* ((dtype (ggml-wire-dtype->symbol dtype-or-id))
            (b-cls (if (and (fx>= B 1) (fx<= B 64)) (%dyadic-batch-class B) B))
            (k64?  (fx= (bitwise-and K 63) 0))
            (k128? (fx= (bitwise-and K 127) 0))
            (k256? (fx= (bitwise-and K 255) 0))
            (key   (list (.@ profile name) op-kind dtype b-cls (%dim-bucket N) (%dim-bucket K) k64? k128? k256? sxhalf? require-0ulp-body?))
            (cached
              (.call self memo-ref-or-compute +tile-engine-cache+ key
                (lambda ()
                  (let* ((snap  (snapshot-profile-physics profile))
                         (cands (%descriptor-candidates-for self op-kind dtype)))
                    (let-values (((best best-us)
                                  (.call self select-pareto cands
                                    (lambda (c)
                                      (and (tile-descriptor-admissible? c snap op-kind dtype b-cls sxhalf? require-0ulp-body?)
                                           (tile-solver-paired-k-divisible?
                                             (eq? (tile-kernel-descriptor-feature-name c) 'paired-k-zerospill-mma)
                                             K (tile-kernel-descriptor-tile-k c))
                                           (or (not (memq (tile-kernel-descriptor-feature-name c)
                                                          '(kmajor-prefetch-q4k-mma kmajor-prefetch-q6k-mma)))
                                               (fx= (bitwise-and K 255) 0))
                                           (or (not (eq? (tile-kernel-descriptor-feature-name c) 'kmajor-prefetch-dense-mma))
                                               (fx= (bitwise-and K 63) 0))
                                           (tile-descriptor-predict-us c snap b-cls N K))))))
                      (if (not best)
                        'none
                        (make-tile-dispatch-plan
                          (tile-kernel-descriptor-feature-name best)
                          (tile-kernel-descriptor-implementation-name best)
                          (tile-kernel-descriptor-pso-name best)
                          (tile-kernel-descriptor-tile-n best)
                          (%cdiv b-cls (tile-kernel-descriptor-tile-m best))
                          (tile-kernel-descriptor-tg-threads best)
                          best-us
                          (tile-kernel-descriptor-tile-m best)
                          (tile-kernel-descriptor-sram-bytes best)
                          (tile-kernel-descriptor-live-mma-accumulators best)))))))))
       (%regrid-plan cached B)))

  .solve-vsync-microquantum-plan:
   (lambda (profile op-kind dtype-or-id B N K
            (requested-slice-us 1200)
            (fixed-overhead-us 60)
            (in-flight-cmdbufs 1)
            (proposed-tree-width 16)
            (sxhalf? #t)
            (require-0ulp-body? #t))
     (unless (and (fixnum? B) (fx> B 0) (fixnum? N) (fx> N 0) (fixnum? K) (fx> K 0)
                  (fixnum? requested-slice-us) (fx> requested-slice-us 0)
                  (fixnum? fixed-overhead-us) (fx>= fixed-overhead-us 0)
                  (fixnum? in-flight-cmdbufs) (fx> in-flight-cmdbufs 0)
                  (fixnum? proposed-tree-width) (fx> proposed-tree-width 0))
       (error "UnifiedTileEngine.solve-vsync-microquantum-plan: invalid domain parameters"
              B N K requested-slice-us fixed-overhead-us in-flight-cmdbufs proposed-tree-width))
     (let* ((slice-us  (clamp-vsync-slice-us requested-slice-us))
            (clamped-w (vsync-tree-width-clamp proposed-tree-width
                         (fxmax 1 (fxquotient slice-us (fxmax 1 (fxmin 16 proposed-tree-width))))))
            (eff-b     (fxmax 1 (fxmin B clamped-w)))
            (plan      (.call self .solve-plan profile op-kind dtype-or-id eff-b N K sxhalf? require-0ulp-body?))
            (admit?    (and plan
                            (vsync-microquantum-admissible? slice-us in-flight-cmdbufs fixed-overhead-us)))
            (no-alloc? (l3-dispatch-no-allocate? (fxmax 0 (fxquotient (fx* N K) 2)))))
       (list (cons 'plan plan)
             (cons 'admissible? admit?)
             (cons 'slice-us slice-us)
             (cons 'tree-width clamped-w)
             (cons 'l3-no-allocate? no-alloc?)))))

;; 4. Clean Functional Entrypoints Delegating to `UnifiedTileEngine.`
(def (solve-tile-dispatch-plan-for-catalog profile catalog-id descriptors
                                           (cal : tile-solver-calibration)
                                           (op-kind : :symbol) dtype-or-id
                                           (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                           (sxhalf? #t) (require-0ulp-body? #t))
  (unless (and (symbol? catalog-id) (fx> (string-length (symbol->string catalog-id)) 0))
    (error "solve-tile-dispatch-plan-for-catalog: catalog-id must be non-empty symbol" catalog-id))
  (unless (and (list? descriptors) (andmap tile-kernel-descriptor? descriptors))
    (error "solve-tile-dispatch-plan-for-catalog: descriptors must be list of tile-kernel-descriptor"))
  (unless (and (fx> N 0) (fx> K 0) (tile-solver-calibration-valid? cal))
    (error "solve-tile-dispatch-plan-for-catalog: invalid dimensions or calibration" B N K cal))
  (if (fx<= B 0)
    #f
    (let* ((dtype  (ggml-wire-dtype->symbol dtype-or-id))
           (b-cls  (if (and (fx>= B 1) (fx<= B 64)) (%dyadic-batch-class B) B))
           (k64?   (fx= (bitwise-and K 63) 0))
           (k128?  (fx= (bitwise-and K 127) 0))
           (k256?  (fx= (bitwise-and K 255) 0))
           (dlen   (length descriptors))
           (head-p (if (pair? descriptors) (tile-kernel-descriptor-pso-name (car descriptors)) ""))
           (ckey   (list catalog-id dlen head-p))
           (mkey   (list 'cat catalog-id dlen head-p
                         (tile-solver-calibration-coalesced-narrow-factor cal)
                         (tile-solver-calibration-zero-shift-factor cal)
                         (tile-solver-calibration-fp32-epilogue-factor cal)
                         (.@ profile name) op-kind dtype b-cls (%dim-bucket N) (%dim-bucket K)
                         k64? k128? k256? sxhalf? require-0ulp-body?))
           (cached
             (.call UnifiedTileEngine. memo-ref-or-compute +tile-engine-cache+ mkey
               (lambda ()
                 (let* ((snap  (snapshot-profile-physics profile))
                        (cands (%catalog-candidates-for ckey descriptors op-kind dtype)))
                   (let-values (((best best-us)
                                 (.call UnifiedTileEngine. select-pareto cands
                                   (lambda (c)
                                     (and (tile-descriptor-admissible? c snap op-kind dtype b-cls sxhalf? require-0ulp-body?)
                                          (tile-solver-paired-k-divisible?
                                            (eq? (tile-kernel-descriptor-feature-name c) 'paired-k-zerospill-mma)
                                            K (tile-kernel-descriptor-tile-k c))
                                          (or (not (memq (tile-kernel-descriptor-feature-name c)
                                                         '(kmajor-prefetch-q4k-mma kmajor-prefetch-q6k-mma)))
                                              (fx= (bitwise-and K 255) 0))
                                          (or (not (eq? (tile-kernel-descriptor-feature-name c) 'kmajor-prefetch-dense-mma))
                                              (fx= (bitwise-and K 63) 0))
                                          (tile-descriptor-predict-us c snap b-cls N K cal))))))
                     (if (not best)
                       'none
                       (make-tile-dispatch-plan
                         (tile-kernel-descriptor-feature-name best)
                         (tile-kernel-descriptor-implementation-name best)
                         (tile-kernel-descriptor-pso-name best)
                         (tile-kernel-descriptor-tile-n best)
                         (%cdiv b-cls (tile-kernel-descriptor-tile-m best))
                         (tile-kernel-descriptor-tg-threads best)
                         best-us
                         (tile-kernel-descriptor-tile-m best)
                         (tile-kernel-descriptor-sram-bytes best)
                         (tile-kernel-descriptor-live-mma-accumulators best)))))))))
      (%regrid-plan cached B))))

(force-object UnifiedTileEngine.)
(for-each (lambda (s) (.ref UnifiedTileEngine. s))
          '(.descriptors .register-descriptor! .admissible? .predict-latency-us
            .select-recurrent-commit-policy .solve-plan .solve-vsync-microquantum-plan
            memo-ref-or-compute memo-clear! select-pareto))

(def (solve-tile-dispatch-plan profile (op-kind : :symbol) dtype-or-id
                               (B : :fixnum) (N : :fixnum) (K : :fixnum)
                               (sxhalf? #t) (require-0ulp-body? #t))
  (.call UnifiedTileEngine. .solve-plan profile op-kind dtype-or-id B N K sxhalf? require-0ulp-body?))

(def (solve-moe-hot-tile-name profile (op-kind : :symbol) dtype-or-id
                              (B : :fixnum) (N : :fixnum) (K : :fixnum)
                              (sxhalf? #t) (require-0ulp-body? #t))
  (let ((sol (solve-tile-dispatch-plan profile op-kind dtype-or-id B N K sxhalf? require-0ulp-body?)))
    (and sol (tile-dispatch-plan-pso-name sol))))

(def (select-recurrent-commit-policy profile)
  (.call UnifiedTileEngine. .select-recurrent-commit-policy profile))

(def (profile-prefer-snap-over-ro-gdn? profile) => :boolean
  (eq? (select-recurrent-commit-policy profile) 'async-snapshot-zero-replay))

(def (tile-dispatch-vsync-admissible? (slice-us : :fixnum)
                                      (fixed-overhead-us : :fixnum)
                                      (in-flight-cmdbufs : :fixnum)) => :boolean
  (vsync-microquantum-admissible? slice-us in-flight-cmdbufs fixed-overhead-us))

(def (solve-vsync-microquantum-plan profile (op-kind : :symbol) dtype-or-id
                                    (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                    (requested-slice-us 1200)
                                    (fixed-overhead-us 60)
                                    (in-flight-cmdbufs 1)
                                    (proposed-tree-width 16)
                                    (sxhalf? #t)
                                    (require-0ulp-body? #t))
  (.call UnifiedTileEngine. .solve-vsync-microquantum-plan
         profile op-kind dtype-or-id B N K
         requested-slice-us fixed-overhead-us in-flight-cmdbufs
         proposed-tree-width sxhalf? require-0ulp-body?))

;; 5. CAKE Pre-Compile Resource Gate + Pre-Swizzled `Q4_0_GPU` Solver
(def +cake-resource-report-cache-box+ (make-atomic-box (make-hash-table)))

(def (%cached-op-resource-report op lowering (core-sram : :fixnum))
  (let ((key (list (.@ op pso-name) (.@ lowering backend-id) core-sram)))
    (or (hash-get (atomic-box-ref +cake-resource-report-cache-box+ (memory-order acquire)) key)
        (let ((rep (analyze-tile-op-resources op lowering
                     max-sram-bytes: core-sram
                     forbid-indirect-core?: #t)))
          (let lp ()
            (let* ((cur (atomic-box-ref +cake-resource-report-cache-box+ (memory-order acquire)))
                   (nxt (if (fx>= (hash-length cur) 256) (make-hash-table) (hash-copy cur))))
              (hash-put! nxt key rep)
              (unless (eq? (atomic-box-compare-and-swap! +cake-resource-report-cache-box+ cur nxt (memory-order acquire-release)) cur)
                (lp))))
          rep))))

;; Multiplicative static bottleneck penalty derived purely from lowered `c-node` CST:
;;   - Hard pre-compile rejection (`+inf.0`) on any CAKE hazard / spill / routing violation
;;   - GPR occupancy-cliff penalty when `estimated-gprs >= 64` (catches `cbn_m8` 64+ GPR cliff)
;;   - Unaligned `18B`/`144B` block-stride + ALU unpack ops/DRAM-byte penalty
(def (tile-resource-static-penalty (rep : c-tree-resource-report)) => :flonum
  (if (not (c-tree-resource-report-admitted? rep))
    +inf.0
    (let* ((gprs     (c-tree-resource-report-estimated-gprs rep))
           (cliff?   (c-tree-resource-report-occupancy-cliff? rep))
           (unalign? (c-tree-resource-report-unaligned-block-stride? rep))
           (rho      (c-tree-resource-report-alu-ops-per-dram-byte rep)))
      (if (not (and (flonum? rho) (finite? rho) (fl>= rho 0.0)))
        +inf.0
        (let ((gpr-pen (if cliff?
                         (+ 1.25 (* 0.025 (exact->inexact (fxmax 0 (fx- gprs 64)))))
                         1.0))
              (alu-pen (* (if unalign? 1.28 1.0)
                          (+ 1.0 (* 2.5 (max 0.0 (- rho 0.012)))))))
          (* gpr-pen alu-pen))))))

(def (solve-q4-gpu-dispatch-plan profile (op-kind : :symbol)
                                        (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                        (sxhalf? #t) (require-0ulp-body? #t))
  (solve-tile-dispatch-plan-for-catalog
    profile 'q4-gpu-native-1152b +q4-gpu-tile-descriptors+
    +default-tile-solver-calibration+
    op-kind 'q4_0 B N K sxhalf? require-0ulp-body?))

(def (solve-cake-verified-tile-plan profile (op-kind : :symbol) dtype-or-id
                                    (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                    candidates:
                                    (candidates (append +q4-gpu-compute-ops+
                                                        +cbn-verify-op-catalog+
                                                        +paired-k-verify-op-catalog+
                                                        +zshift-hoisted-op-catalog+))
                                    lowering: (lowering MetalTileLowering.)
                                    sxhalf?: (sxhalf? #t)
                                    require-0ulp-body?: (require-0ulp-body? #t))
  (let* ((dtype (ggml-wire-dtype->symbol dtype-or-id))
         (b-cls (if (and (fx>= B 1) (fx<= B 64)) (%dyadic-batch-class B) B))
         (snap  (snapshot-profile-physics profile))
         (sram  (profile-physics-snapshot-core-sram-bytes snap)))
    (let lp ((rem candidates) (best-d #f) (best-op #f) (best-rep #f) (best-us +inf.0))
      (if (null? rem)
        (and best-d
             (list (cons 'plan
                         (make-tile-dispatch-plan
                           (tile-kernel-descriptor-feature-name best-d)
                           (tile-kernel-descriptor-implementation-name best-d)
                           (tile-kernel-descriptor-pso-name best-d)
                           (tile-kernel-descriptor-tile-n best-d)
                           (%cdiv B (tile-kernel-descriptor-tile-m best-d))
                           (tile-kernel-descriptor-tg-threads best-d)
                           best-us
                           (tile-kernel-descriptor-tile-m best-d)
                           (tile-kernel-descriptor-sram-bytes best-d)
                           (tile-kernel-descriptor-live-mma-accumulators best-d)))
                   (cons 'op-proto best-op)
                   (cons 'resource-report best-rep)))
        (let* ((op   (car rem))
               (desc (.call op .to-descriptor)))
          (if (not (and (tile-descriptor-admissible? desc snap op-kind dtype b-cls sxhalf? require-0ulp-body?)
                        (or (not (eq? (tile-kernel-descriptor-feature-name desc) 'paired-k-zerospill-mma))
                            (fx= (bitwise-and K 63) 0))))
            (lp (cdr rem) best-d best-op best-rep best-us)
            (let* ((rep (%cached-op-resource-report op lowering sram))
                   (pen (tile-resource-static-penalty rep)))
              (if (not (c-tree-resource-report-admitted? rep))
                (lp (cdr rem) best-d best-op best-rep best-us)
                (let ((eff-us (* (tile-descriptor-predict-us desc snap b-cls N K) pen)))
                  (if (< eff-us best-us)
                    (lp (cdr rem) desc op rep eff-us)
                    (lp (cdr rem) best-d best-op best-rep best-us)))))))))))

;; 6. Profile-Driven Phase-Split MIMO Dark-Slot & CPS Megakernel Wave Solvers
(def (solve-mimo-dark-slot-wave-plan
      profile (op-kind : :symbol) dtype-or-id
      (N : :fixnum) (K : :fixnum)
      (phase : :symbol)
      (primary-rows : :fixnum)
      (same-parent-tree-wy-rows : :fixnum)
      (dirty-kv-scrub-blocks : :fixnum)
      (alien-session-dense-rows : :fixnum)
      (alien-session-kv-rows : :fixnum)
      (row-expert-mask : :fixnum)
      (primary-spine-expert-mask : :fixnum)
      (sxhalf? #t)
      (require-0ulp-body? #t))
  (let ((mimo (schedule-phase-split-mimo-wave
                phase primary-rows same-parent-tree-wy-rows dirty-kv-scrub-blocks
                alien-session-dense-rows alien-session-kv-rows
                row-expert-mask primary-spine-expert-mask)))
    (if (not (.@ mimo admitted?))
      mimo
      (let* ((eff-b (.@ mimo active-mma-rows))
             (plan  (solve-tile-dispatch-plan
                      profile op-kind dtype-or-id eff-b N K sxhalf? require-0ulp-body?)))
        (.o bind-these: #f
            admitted?:                 #t
            reason:                    (.@ mimo reason)
            phase:                     (.@ mimo phase)
            effective-batch:           eff-b
            baseline-siso-rows:        (.@ mimo baseline-siso-rows)
            matrix-utilization-pct:    (.@ mimo matrix-utilization-pct)
            extra-weight-dram-bytes:   (.@ mimo extra-weight-dram-bytes)
            extra-alien-kv-dram-bytes: (.@ mimo extra-alien-kv-dram-bytes)
            extra-off-spine-moe-bytes: (.@ mimo extra-off-spine-moe-bytes)
            mimo:                      mimo
            dispatch-plan:             plan)))))

(def (solve-cps-megakernel-wave-plan
      profile ast
      (k-resident : :fixnum := 2)
      (supports-setmaxnreg? : :boolean := #f)
      (coherent-device-fence? : :boolean := #t)
      (step-epoch : :fixnum := 1)
      (deps-per-stage : :fixnum := 64)
      (estimated-slice-us : :fixnum := 1200)
      (launched-tgs-override : :fixnum := -1))
  (unless (and (fx> k-resident 0) (fx>= step-epoch 0) (fx> deps-per-stage 0) (fx>= estimated-slice-us 0))
    (error "solve-cps-megakernel-wave-plan: invalid wave parameters"
           k-resident step-epoch deps-per-stage estimated-slice-us))
  (let* ((snap     (snapshot-profile-physics profile))
         (gpu-cus  (fxmax 1 (profile-physics-snapshot-cus snap)))
         (sram-max (fxmax 16384 (profile-physics-snapshot-core-sram-bytes snap)))
         (tgs      (if (fx> launched-tgs-override 0)
                     launched-tgs-override
                     (fx* gpu-cus (fxmax 1 k-resident))))
         (eg       (make-ordered-tile-egraph))
         (root-id  (egraph-add-expr! eg ast))
         (merges   (egraph-saturate-ordered-zero-ulp! eg sram-max -1))
         (compiled (compile-egraph-to-cps-megakernel
                     eg root-id gpu-cus k-resident tgs
                     supports-setmaxnreg? coherent-device-fence?
                     step-epoch deps-per-stage estimated-slice-us sram-max)))
    (list (cons 'egraph-merges merges)
          (cons 'profile-cus gpu-cus)
          (cons 'profile-sram-bytes sram-max)
          (cons 'megakernel compiled))))
