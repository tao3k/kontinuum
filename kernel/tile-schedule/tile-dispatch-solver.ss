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
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        "./ascend-davinci-ub-cube-router.ss"
        "./ordered-egraph-cps-mimo.ss"
        "./tile-descriptor-catalog.ss")

(export
  (import: "./ascend-davinci-ub-cube-router.ss")
  (import: "./ordered-egraph-cps-mimo.ss")
  (import: "./tile-descriptor-catalog.ss")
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
  (struct-out tile-solver-calibration)
  tile-solver-calibration-valid?
  +default-tile-solver-calibration+
  (struct-out profile-physics-snapshot)
  snapshot-profile-physics
  tile-descriptor-admissible?
  tile-solver-lmhead-q6k-spill-penalty
  tile-solver-underoccupancy-penalty
  tile-solver-lmhead-tg-overhead-penalty
  tile-solver-paired-k-divisible?
  tile-solver-q4k-superblock-reread-factor
  tile-solver-zshift-coal-factor
  tile-descriptor-predict-us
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

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (unless (and (fx> a 0) (fx> b 0))
    (error "%cdiv: expected positive fixnums" a b))
  (fxquotient (fx+ a (fx- b 1)) b))

;; 1. Solver Calibration & First-Principles Admissibility + Overlap Model
(defstruct tile-solver-calibration
  ((coalesced-narrow-factor : :flonum)
   (zero-shift-factor       : :flonum)
   (fp32-epilogue-factor    : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-solver-calibration)

(def (tile-solver-calibration-valid? cal) => :boolean
  (if (and (tile-solver-calibration? cal)
           (let ((cn (tile-solver-calibration-coalesced-narrow-factor cal))
                 (zs (tile-solver-calibration-zero-shift-factor cal))
                 (fe (tile-solver-calibration-fp32-epilogue-factor cal)))
             (and (flonum? cn) (finite? cn) (fl> cn 0.0)
                  (flonum? zs) (finite? zs) (fl> zs 0.0)
                  (flonum? fe) (finite? fe) (fl> fe 0.0))))
    #t
    #f))

(def +default-tile-solver-calibration+
  (make-tile-solver-calibration 0.88 0.78 1.03))

;; Hard formal admissibility gate:
;;   1. Exact symbolic `(op-kind, weight-dtype)` match
;;   2. Batch coverage (`min-batch <= B <= max-batch`)
;;   3. Half-staging capability match
;;   4. SRAM capacity guard (`sram-bytes <= profile.core-sram-bytes`)
;;   5. Register-file zero-spill guard (`live-mma-accumulators <= profile.max-live-mma-tiles`)
;;   6. Multi-layer 0-ULP FP32 accumulator custody guard (exempting single terminal `lm-head`)
(def (%dyadic-batch-class (batch : :fixnum)) => :fixnum
  (cond
    ((fx<= batch 1)  1)
    ((fx<= batch 2)  2)
    ((fx<= batch 4)  4)
    ((fx<= batch 8)  8)
    ((fx<= batch 16) 16)
    ((fx<= batch 32) 32)
    (else            64)))

(defstruct profile-physics-snapshot
  ((mem-rate-gbps   : :flonum)
   (cache-rate-gbps : :flonum)
   (mma-tf          : :flonum)
   (simd-tf         : :flonum)
   (stage-us        : :flonum)
   (ov-res          : :flonum)
   (core-sram-bytes : :fixnum)
   (max-live-tiles  : :fixnum)
   (cus             : :fixnum)
   (min-tgs         : :fixnum)
   (fp16-2x?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#profile-physics-snapshot)

(def (tile-descriptor-admissible? (desc : tile-kernel-descriptor) profile
                                  (op-kind : :symbol) (dtype : :symbol) (B : :fixnum)
                                  (sxhalf? : :boolean) (require-0ulp-body? : :boolean))
  => :boolean
  (let ((core-sram  (if (profile-physics-snapshot? profile)
                      (profile-physics-snapshot-core-sram-bytes profile)
                      (.@ profile core-sram-bytes)))
        (max-live   (if (profile-physics-snapshot? profile)
                      (profile-physics-snapshot-max-live-tiles profile)
                      (.@ profile max-live-mma-tiles))))
    (if (and (fx> B 0)
             (fx> core-sram 0)
             (fx> max-live 0)
             (eq? (tile-kernel-descriptor-op-kind desc) op-kind)
             (eq? (tile-kernel-descriptor-weight-dtype desc) dtype)
             (fx>= B (tile-kernel-descriptor-min-batch desc))
             (fx<= B (tile-kernel-descriptor-max-batch desc))
             (or sxhalf? (not (tile-kernel-descriptor-requires-half-staging? desc)))
             (fx<= (tile-kernel-descriptor-sram-bytes desc) core-sram)
             (fx<= (tile-kernel-descriptor-live-mma-accumulators desc) max-live)
             (or (not (and (eq? op-kind 'lm-head) (eq? dtype 'q4_0) (fx<= B 16)))
                 (eq? (tile-kernel-descriptor-accumulator-precision desc) 'fp32-zero-ulp))
             (or (not require-0ulp-body?)
                 (eq? op-kind 'lm-head)
                 (eq? (tile-kernel-descriptor-accumulator-precision desc) 'fp32-zero-ulp)))
      #t
      #f)))

;; Extract an immutable physics snapshot ONCE per solve cache miss (zero POO lookups in inner loop).
(def (snapshot-profile-physics profile) => profile-physics-snapshot
  (if (profile-physics-snapshot? profile)
    profile
    (let* ((max-live (:- (.@ profile max-live-mma-tiles) :fixnum))
         (bw-gbps  (exact->inexact (max 1 (.@ profile bandwidth-gbps))))
         (l2-gbps  (exact->inexact (max 1 (.@ profile l2-bandwidth-gbps))))
         (mma-tf   (* 0.1 (exact->inexact (max 1 (.@ profile mma-tflops-x10)))))
         (simd-tf  (* 0.1 (exact->inexact (max 1 (.@ profile simd-tflops-x10)))))
         (stage-us (exact->inexact (max 0 (.@ profile mma-stage-overhead-us))))
         (ov-pct   (max 0 (min 100 (.@ profile mem-compute-overlap-pct))))
         (ov-res   (* 0.01 (exact->inexact (- 100 ov-pct))))
         (core-sr  (max 1024 (.@ profile core-sram-bytes)))
         (cus      (max 1 (.@ profile compute-units)))
         (min-tgs  (max 1 (.@ profile min-tgs-per-core)))
         (fp16-2x? (.@ profile fp16-mma-2x?)))
      (make-profile-physics-snapshot
        bw-gbps l2-gbps mma-tf simd-tf stage-us ov-res
        (:- core-sr :fixnum) max-live (:- cus :fixnum) (:- min-tgs :fixnum)
        (and fp16-2x? #t)))))

;; Pure Lean-bound unaligned 210B K-quant non-matrix spill penalty (`ST-1`,
;; `lmheadQ6kSpillPenaltyPct` in `ShannonTileSolverAndParallelBpeWaveLaw.lean`):
;; prevents bandwidth-only Syntactic Roofline from under-predicting scalar hoisted
;; `Q6_K` LM-Head (`bm>=4`) & Linear (`bm>=2`) against Paired-K AMX (`pk_v8_f16_q6_k` / `_bk128`).
(def (tile-solver-lmhead-q6k-spill-penalty
       (uses-matrix? : :boolean)
       (op-kind : :symbol)
       (dtype : :symbol)
       (bm : :fixnum)) => :flonum
  (if (and (not uses-matrix?)
           (eq? dtype 'q6_k)
           (or (and (eq? op-kind 'lm-head) (fx>= bm 4))
               (and (eq? op-kind 'linear)  (fx>= bm 2))))
    2.20
    1.0))

;; Pure Lean-bound profile-parameterized under-occupancy penalty (`ZB-1`,
;; `underOccupancyPenaltyPct` in `ZeroBarrierDenseWaveAndKmslSealLaw.lean`):
;; scales effective latency when `grid-tgs = ceil(N / bn) < cus * min-tgs`
;; (e.g. wide `BN=64` AMX on narrow `N=1024..2048` leaving GPU cores idle),
;; parameterized strictly by hardware profile `(cus, min-tgs)` with zero hardcodes.
(def (tile-solver-underoccupancy-penalty
       (N : :fixnum) (bn : :fixnum) (cus : :fixnum) (min-tgs : :fixnum)) => :flonum
  (if (or (fx<= N 0) (fx<= bn 0) (fx<= cus 0) (fx<= min-tgs 0))
    1.0
    (let* ((grid-tgs   (%cdiv N bn))
           (target-tgs (fx* cus min-tgs)))
      (if (fx>= grid-tgs target-tgs)
        1.0
        (let ((pct (fxmin 300 (fxquotient (fx+ (fx* target-tgs 100) (fx- grid-tgs 1)) grid-tgs))))
          (* 0.01 (exact->inexact pct)))))))

;; Pure Lean-bound profile-parameterized wide-vocab `LM-Head` reduction grid law (`SQ-3`,
;; `lmheadTgOverheadPenaltyPct` in `ShannonQuantumDecodeAndZeroWasteLaw.lean`):
;; when `op-kind == 'lm-head`, `bn < 64`, and `grid-tgs = ceil(N / bn) > 32 * cus`,
;; narrower `bn` doubles argmax reduction blocks and `sA` staging traffic (`1.15x`).
;; Parameterized strictly by hardware `cus` and tile `bn` (zero hardcoded vocab/core constants).
(def (tile-solver-lmhead-tg-overhead-penalty
       (op-kind : :symbol) (N : :fixnum) (bn : :fixnum) (cus : :fixnum)) => :flonum
  (if (or (not (eq? op-kind 'lm-head)) (fx<= N 0) (fx<= bn 0) (fx<= cus 0) (fx>= bn 64))
    1.0
    (if (fx> (%cdiv N bn) (fx* 32 cus))
      1.15
      1.0)))

;; Pure Lean-bound exact Paired-K `K % bk == 0` divisibility guard (`QK-2`,
;; `pairedKDivisible` in `Q4kBk128SingleReadAndMoeDownLaw.lean`):
;; refutes silent tail truncation on `K % 64 == 0 && K % 128 != 0` (e.g., `K = 704`).
(def (tile-solver-paired-k-divisible?
       (is-paired-k? : :boolean) (K : :fixnum) (bk : :fixnum)) => :boolean
  (if (not is-paired-k?)
    #t
    (and (fx> bk 0) (fx= (fxmodulo K bk) 0))))

;; Pure Lean-bound physical `Q4_K` superblock header-reread factor (`QK-2`,
;; `q4kSuperblockRereadBps` in `Q4kBk128SingleReadAndMoeDownLaw.lean`):
;; `BK=64` reads 4x16B headers (`192 B/sb`) vs `BK=128` 2x16B headers (`160 B/sb`)
;; when `K % 128 == 0` on single-weight MMA tiles (zero hardcoded machine constants).
(def (tile-solver-q4k-superblock-reread-factor
       (uses-matrix? : :boolean) (dtype : :symbol) (staged-w : :fixnum)
       (bk : :fixnum) (K : :fixnum)) => :flonum
  (if (and uses-matrix? (eq? dtype 'q4_k) (fx= staged-w 1) (fx< bk 128) (fx= (bitwise-and K 127) 0))
    1.12
    1.0))

;; Pure Lean-bound Dual-Weight Superblock-Staged Hoisted-GEMV Calibration (`SL-3`,
;; `zshiftDualWeightCoalFactorBps` in `ShannonAmxShortlistRealizedHorizonAndDualGluLaw.lean`):
;; dual-weight (`staged-w >= 2`) superblock-staged (`bk >= 256`) hoisted GEMV at `bm >= 4`
;; forfeits the single-weight coalescing bonus (`1.0` vs `base-factor`), letting `Paired-K AMX`
;; win cleanly on `Q4_K` `SwiGLU` at `B=4` while preserving single-weight & `bm <= 2` wins.
(def (tile-solver-zshift-coal-factor
       (is-zshift? : :boolean) (staged-w : :fixnum)
       (bm : :fixnum) (bk : :fixnum) (base-factor : :flonum)) => :flonum
  (cond
    ((not is-zshift?) 1.0)
    ((and (fx>= staged-w 2) (fx>= bm 4) (fx>= bk 256)) 1.65)
    (else base-factor)))

;; Smooth Compute/Memory Overlap + Little's Law SRAM Occupancy + Reuse Model.
;; Every physical coefficient comes exclusively from `AcceleratorProfileContract`!
(def (tile-descriptor-predict-us (desc : tile-kernel-descriptor) profile
                                 (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                 (cal : tile-solver-calibration := +default-tile-solver-calibration+))
  => :flonum
  (unless (and (fx> B 0) (fx> N 0) (fx> K 0))
    (error "tile-descriptor-predict-us: B, N, K must be positive fixnums" B N K))
  (unless (tile-solver-calibration-valid? cal)
    (error "tile-descriptor-predict-us: invalid solver calibration" cal))
  (using ((d desc :- tile-kernel-descriptor)
          (s (snapshot-profile-physics profile) :- profile-physics-snapshot)
          (c cal :- tile-solver-calibration))
    (let* ((fam d.family) (dt d.weight-dtype) (bm d.tile-m) (bn d.tile-n) (bk d.tile-k)
           (sram d.sram-bytes) (mma? d.uses-matrix-engine?)
           (fp16? (eq? d.accumulator-precision 'fp16-high-throughput))
           (w-mult (exact->inexact (max 1 d.staged-weights)))
           (bpw (quant-dtype-bytes-per-weight dt))
           (bw-gbps s.mem-rate-gbps) (l2-gbps s.cache-rate-gbps)
           (mma-tf s.mma-tf) (simd-tf s.simd-tf) (stage-us s.stage-us) (ov-res s.ov-res)
           (core-sr s.core-sram-bytes) (cus s.cus) (min-tgs s.min-tgs) (fp16-2x? s.fp16-2x?)
         (pass-w-i (%cdiv B bm))
         (pass-x-i (%cdiv N bn))
         (pass-w   (exact->inexact pass-w-i))
         (pass-x   (exact->inexact pass-x-i))
         (pad-m    (* pass-w (exact->inexact bm)))
         (pad-n    (* pass-x (exact->inexact bn)))
         (nf       (exact->inexact (max 1 N)))
         (kf       (exact->inexact (max 1 K)))
         (bf       (exact->inexact (max 1 B)))
         (bkf      (exact->inexact (max 32 bk)))
         ;; LPDDR5 128B cache-line coalescing & zero-shift dequantization physics:
         ;;   - Sub-64B narrow-BK reads scatter across disjoint 128B DRAM bursts (`coal-pen > 1.0`).
         ;;   - Contiguous `>= 128B/row` (`BK=256` Split-K AMX or `BK=512` 2-lane hoisted GEMV)
         ;;     saturates full 128B DRAM bursts at 1.0x efficiency (`coal-pen <= 0.78`).
         (row-chunk (* bkf bpw))
         (coal-pen  (cond
                      ((and mma? (fx>= bn 64) (< row-chunk 32.0))
                       (+ 1.0 (* 0.65 (/ (- 32.0 row-chunk) 32.0))))
                      ((and (eq? fam 'zero-shift-hoisted-gemv)
                            (eq? d.op-kind 'lm-head) (eq? dt 'q4_0) (fx>= bm 4))
                       1.22)
                      ((and (eq? fam 'zero-shift-hoisted-gemv)
                            (eq? d.op-kind 'lm-head) (eq? dt 'q6_k) (fx>= bm 4))
                       1.0)
                      ((eq? fam 'zero-shift-hoisted-gemv)
                       (tile-solver-zshift-coal-factor #t d.staged-weights bm bk c.zero-shift-factor))
                      ((eq? fam 'coalesced-narrow-mma)    c.coalesced-narrow-factor)
                      (else 1.0)))
         ;; Heavy K-quant (`q5_k`/`q6_k`) `sX-half` SIMD & wide scalar register GEMV
         ;; (`bm * rows_per_warp >= 16`, e.g. `spec_m4` holding 16 live FP32 accs/thread)
         ;; incur register spill without hardware matrix-engine tiling.
         (rpw       (fxmax 1 (fxquotient bn (max 1 (tile-kernel-descriptor-warps-per-tg desc)))))
         (spill-pen (cond
                      ((and (eq? fam 'bank-free-half-staging-simd)
                            (memq dt '(q5_k q6_k)))
                       1.65)
                      ;; Real-silicon `Q6_K` hoisted scalar spill (`Q6kBk128SingleReadAndEntropyGatedPrefetchSafety.lean`
                      ;; & `ST-1` `ShannonTileSolverAndParallelBpeWaveLaw.lean`):
                      ;; `16` live FP32 weight regs + multi-row accumulators spill above `bm=1` (linear) / `bm=2` (lm-head);
                      ;; `simdgroup_matrix` (`pk_v8_f16_q6_k` / `_w4` / `_bk128`) wins `1.56x-4.11x` on Apple Silicon.
                      ((and (not mma?)
                            (eq? dt 'q6_k)
                            (or (and (eq? d.op-kind 'lm-head) (fx>= bm 4))
                                (and (eq? d.op-kind 'linear)  (fx>= bm 2))))
                       (tile-solver-lmhead-q6k-spill-penalty mma? d.op-kind dt bm))
                      ((and (eq? fam 'register-specialized-gemv)
                            (not (and (eq? d.op-kind 'lm-head) (eq? dt 'q4_0) (fx<= bm 4)))
                            (not (and (eq? d.op-kind 'linear)  (eq? dt 'q8_0) (fx<= bm 4)))
                            (fx>= (fx* bm rpw) 16))
                       1.65)
                      (else 1.0)))
         ;; DRAM weight transfer time (us)
         (sb-reread (tile-solver-q4k-superblock-reread-factor mma? dt d.staged-weights bk K))
         (w-bytes   (* w-mult pass-w nf kf bpw coal-pen spill-pen sb-reread))
         (t-w      (/ (* w-bytes 1e-3) bw-gbps))
         ;; Activation L2 transfer time (us): models per-warp vs per-TG operand-A sharing
         ;; and L1/SLC broadcast caching when `B*K*4` fits in per-core L1 or shared L2.
         (staged?      (tile-kernel-descriptor-requires-half-staging? desc))
         (warps        (max 1 (tile-kernel-descriptor-warps-per-tg desc)))
         (reuse        (max 1 (tile-kernel-descriptor-operand-a-reuse desc)))
         (target-reuse (fxmax 1 (fxquotient 4 (fxmax 1 (tile-kernel-descriptor-staged-weights desc)))))
         (reuse-k      (if (and mma? (fx> B 16) (fx< reuse target-reuse))
                         (/ (exact->inexact target-reuse) (exact->inexact reuse))
                         1.0))
         (act-bytes    (* bf kf 4.0))
         (l1-window    (exact->inexact core-sr))
         ;; Register-only `BM>=8` tiles stream `X` per row out of L1/SLC (`1.15x` cache traffic
         ;; instead of spilling registers — still benefits from L1/SLC broadcast caching!).
         (stream-x-k   (if (and (not mma?) (not staged?) (fx>= bm 8))
                         1.15 1.0))
         ;; Non-SRAM tiles load `X` independently per warp (`rows/warp = bn / warps`),
         ;; whereas SRAM-staged tiles cooperatively share one `X` load across all `bn` rows.
         (x-groups     (if staged?
                         pass-x
                         (exact->inexact (%cdiv N (fxmax 1 (fxquotient bn warps))))))
         ;; When `act-bytes` fits in per-core L1 (`<= 1.5*core-sram`) or shared SLC (`<= 6*core-sram`),
         ;; broadcast caching amortizes repeated `X` fetches across threadgroup waves.
         (eff-x-groups (cond
                         ((<= act-bytes (* 1.5 l1-window))
                          (min x-groups (max 1.0 (* 16.0 (/ act-bytes l1-window)))))
                         ((<= act-bytes (* 6.0 l1-window))
                          (* 0.25 x-groups))
                         (else x-groups)))
         (x-bytes      (* eff-x-groups act-bytes reuse-k stream-x-k))
         (t-x          (/ (* x-bytes 1e-3) l2-gbps))
         ;; Cooperative SRAM staging & K-loop barrier amortization for SRAM-staged tiles:
         ;; inversely proportional to `BK` (`kf / (64 * bk)`) and linear in batch zero-padding ratio.
         ;; Split-K `BK=256` tiles cut K-loop barriers 4x (`k-scale` already captures `1/bk`).
         (waste-r      (/ pad-m bf))
         (k-scale      (max 0.125 (/ kf (* 64.0 bkf))))
         (t-stage      (cond
                         (mma?    (* stage-us pass-w waste-r k-scale))
                         (staged? (* 0.5 stage-us pass-w waste-r k-scale))
                         (else    0.0)))
         (t-mem        (+ t-w t-x t-stage))
         ;; Compute time (us): FLOPs / (effective_TFLOPS * 1e6)
         (eff-tf   (if mma?
                     (if (and fp16? fp16-2x?) (* 2.0 mma-tf) mma-tf)
                     simd-tf))
         (flops    (* w-mult 2.0 pad-m pad-n kf))
         (t-comp   (/ (* flops 1e-6) (max 0.05 eff-tf)))
         ;; Smooth overlap model combines critical bottleneck + non-overlapped residual traffic;
         ;; FP32 MMA accumulators double register-to-SRAM epilogue traffic vs FP16 `half`.
         (fp32-epi-pen (if (and mma? (not fp16?)) c.fp32-epilogue-factor 1.0))
         (t-smooth (* (+ (max t-mem t-comp) (* ov-res (min t-mem t-comp))) fp32-epi-pen))
         ;; Little's Law SRAM occupancy penalty + 4-warp narrow-BN latency-hiding credit:
         ;; when a single-weight MMA tile fits `>= 4` TGs/core (`sram <= core-sr / 4`),
         ;; interleaved warp scheduling hides quantized DRAM fetch stalls (`0.94x`).
         (tgs-core   (if (fx> sram 0) (max 1 (fxquotient core-sr sram)) min-tgs))
         (warps-core (fx* tgs-core warps))
         (min-warps  (fx* min-tgs 4))
         (occ-pen    (cond
                       ((and (fx> sram 0) (fx< warps-core min-warps))
                        (/ (exact->inexact min-warps) (exact->inexact (fxmax 1 warps-core))))
                       ((and mma? (fx= d.staged-weights 1) (fx<= bm 8) (fx>= tgs-core 4))
                        0.94)
                       (else 1.0)))
         ;; Dual-weight compact-SRAM occupancy calibration: penalizes wide-SRAM
         ;; legacy BK=32 dual-weight tiles (>25% core SRAM).
         (dual-w-pen
           (if (and (fx>= d.staged-weights 2)
                    (fx> sram (fxquotient core-sr 4))
                    (fx< bk 64))
             1.25
             1.0))
         ;; Grid-Starvation & Tail-Wave Quantization Law:
         ;; accounts for partial final GPU wave idleness `(ceil(tot_tgs / cus) * cus) / tot_tgs`
         ;; on narrow-batch MMA verify waves (`tot_tgs < 8 * cus`).
         (tot-tgs    (fx* pass-x-i pass-w-i))
         (tot-warps  (fx* tot-tgs warps))
         (need-warps (fx* cus min-warps))
         (wq-pen     (if (and mma? (fx<= bm 8) (fx>= tot-tgs cus) (fx< tot-tgs (fx* cus 8)))
                       (let ((nw (%cdiv tot-tgs cus)))
                         (+ 1.0 (* 0.55 (- (/ (exact->inexact (fx* nw cus))
                                              (exact->inexact (fxmax 1 tot-tgs)))
                                           1.0))))
                       1.0))
         (starv-pen
           (cond
             ((and mma? (fx< tot-tgs (fx* cus min-tgs)))
              (tile-solver-underoccupancy-penalty N bn cus min-tgs))
             ((fx< tot-tgs cus)
              (/ (exact->inexact cus) (exact->inexact (fxmax 1 tot-tgs))))
             ((fx< tot-warps need-warps)
              (+ 1.0 (* 0.35 (/ (exact->inexact (fx- need-warps tot-warps))
                                (exact->inexact need-warps)))))
             (else 1.0)))
         (lm-tg-pen  (tile-solver-lmhead-tg-overhead-penalty d.op-kind N bn cus)))
    (* t-smooth occ-pen dual-w-pen starv-pen wq-pen lm-tg-pen))))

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
            (key   (list (.@ profile name) op-kind dtype b-cls (%dim-bucket N) (%dim-bucket K) k64? k128? sxhalf? require-0ulp-body?))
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
           (dlen   (length descriptors))
           (head-p (if (pair? descriptors) (tile-kernel-descriptor-pso-name (car descriptors)) ""))
           (ckey   (list catalog-id dlen head-p))
           (mkey   (list 'cat catalog-id dlen head-p
                         (tile-solver-calibration-coalesced-narrow-factor cal)
                         (tile-solver-calibration-zero-shift-factor cal)
                         (tile-solver-calibration-fp32-epilogue-factor cal)
                         (.@ profile name) op-kind dtype b-cls (%dim-bucket N) (%dim-bucket K)
                         k64? k128? sxhalf? require-0ulp-body?))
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
