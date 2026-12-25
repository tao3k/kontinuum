;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Data Multi-Operator Wave Blind-Tape Profiler & Six Canonical Subgraph
;;; Wave Presets (`kernel/tile-crucible/wave-timing.ss`).
;;;
;;; Profiles real-data multi-operator waves across Kontinuum's 4 closed-alphabet
;;; Shannon boundary cut modes (`fused-in-register`, `tile-lamport-overlap`,
;;; `completion-drain`, `anti-preempt-delayed`) on the 256-byte blind GPU tape:
;;;   1. `DefaultDecodeSubgraphWaveSpec.` (`hot-gpu -> hot-gpu`):
;;;      Fused RMSNorm + Q4_0 GEMM -> Fused RoPE + Q6_K Closed-Set Shortlist.
;;;   2. `SparseMoeGateUpDownWaveSpec.` (`warm-uma -> hot-gpu`):
;;;      `warm-uma` `idx-map` (`emmu/zero-copy-uma-map`) -> Dual-Weight
;;;      Sparse-Gather `SwiGLU` (`Wg` + `Wu`) -> `Down` Linear Projection.
;;;   3. `RecurrentGdnCowEvolutionWaveSpec.` (`hot-gpu -> hot-gpu`, `CoW x CoW`):
;;;      2-step `RecurrentGdnTileOp.` Copy-on-Write (`'cow-state`) evolution
;;;      `(X_0, S_0) -> (Y_1, S_1) -> (Y_2, S_2)` with `S_0` immutability audit.
;;;   4. `AttentionSuperIntervalPruneWaveSpec.` (`hot-gpu -> hot-gpu`, Super32 + GQA):
;;;      `AttentionSuperTileOp.` (`super32-interval-cumulant`, `8x` GQA fold across
;;;      `2` disjoint M-Cone holes = `16` rows crossing matrix knee, CoW `KV_in`)
;;;      -> `PairedKVerifyMatrixOp.` `O-Proj` (`QuantQ4_0.`).
;;;   5. `ColdBitplaneStreamWaveSpec.` (`cold-bitplane -> hot-gpu`):
;;;      `QuantQ2Lm64.` bitplane-streamed `AttentionSuperTileOp.`
;;;      (`emmu/stream-bitplane-unpack`) -> `QuantQ4_0.` `O-Proj`.
;;;   6. `PackstoreAsyncPageInWaveSpec.` (`packstore -> warm-uma`):
;;;      `emmu/async-mmap-page-in` sparse-gather `QuantQ4_0.` projection -> `QuantQ8_0.`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        (only-in :clan/poo/object .def .o .@ .call .cc .mix .has? object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool List element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        "./crucible.ss"
        "./wave-boundary.ss"
        "./hardware-timing.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  +wave-timing-preset-ids+
  WaveSingleModeReceiptContract
  WaveBoundaryComparisonReportContract
  DefaultDecodeSubgraphWaveSpec.
  SparseMoeGateUpDownWaveSpec.
  RecurrentGdnCowEvolutionWaveSpec.
  AttentionSuperIntervalPruneWaveSpec.
  ColdBitplaneStreamWaveSpec.
  PackstoreAsyncPageInWaveSpec.
  resolve-wave-timing-preset
  measure-operator-wave-boundary!
  compare-wave-boundary-modes!
  wave-single-mode-receipt->hash
  wave-boundary-comparison->hash
  wave-boundary-comparison->json
  wave-timing-sync-mode-valid?
  wave-timing-preset-count
  wave-timing-sealed?)

;; ---------------------------------------------------------------------------
;; 1. Composable `Record` Contracts for Multi-Operator Wave Timing
;; ---------------------------------------------------------------------------

(define-type WaveSingleModeReceiptContract
  (.cc (Record sync-mode: [BoundarySyncModeSymbol] admitted?: [Bool] reason: [Symbol]
               measured-wave-us: [NonNegativeReal] cb-submissions-per-iter: [NonNegativeInt]
               ops-per-wave: [NonNegativeInt] rotation-slots: [PositiveInt]
               uploaded-bytes: [NonNegativeInt] materialized-mid-bytes: [NonNegativeInt]
               epistemic-min-bytes: [NonNegativeInt] input-digest-fnv64: [NonNegativeInt]
               output-digest-fnv64: [NonNegativeInt] nonzero-output-words: [NonNegativeInt]
               nan-inf-words: [NonNegativeInt] cow-parent-intact?: [Bool])
       identity: 'kontinuum.kernel.tile-crucible.wave-single-mode-receipt))

(define-type WaveBoundaryComparisonReportContract
  (.cc (Record wave-id: [Symbol] batch-m: [PositiveInt] dim-in: [PositiveInt]
               dim-mid: [PositiveInt] dim-out: [PositiveInt] actuator-id: [Symbol]
               hardware-healthy?: [Bool] mode-receipts: [(List WaveSingleModeReceiptContract)]
               winner-sync-mode: [BoundarySyncModeSymbol] drain-baseline-us: [NonNegativeReal]
               winner-wave-us: [NonNegativeReal] saved-boundary-us: [NonNegativeReal]
               speedup-vs-drain: [NonNegativeReal]
               priced-boundary-receipt: [WaveBoundaryValidationReceiptContract])
       identity: 'kontinuum.kernel.tile-crucible.wave-boundary-comparison-report))

;; ---------------------------------------------------------------------------
;; 2. Six Built-In Multi-Operator Wave Presets
;; ---------------------------------------------------------------------------

;; Preset 1: 2-Stage Fused RMSNorm+Q4_0 GEMM -> RoPE+Q6_K Closed-Set Shortlist Decode
(.def (DefaultDecodeSubgraphWaveSpec. self [])
  wave-id:                 'rmsnorm-gemm-to-shortlist-decode-wave
  producer-op:             (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  consumer-op:             (.mix Fp16HighThroughput. RopeRotatePrologue. QuantQ6_K.
                                 NarrowVerify8Pad4Schedule. ClosedSetShortlistEpilogue. TiledMmaSkeleton.)
  fused-op:                (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                                 NarrowVerify16Pad4Schedule. ClosedSetShortlistEpilogue. TiledMmaSkeleton.)
  aux-op:                  (.mix Fp16HighThroughput. IdentityPrologue. QuantQ8_0.
                                 NarrowVerify8Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  batch-m:                 8
  dim-in:                  512
  dim-mid:                 512
  dim-out:                 1024
  aux-dim-out:             64
  shortlist-k:             64
  overlap-sufficient-stat: 'closed-set-shortlist
  cache-regime:            'cold-dram
  slc-bytes:               4194304
  prod-tier:               'hot-gpu
  cons-tier:               'hot-gpu
  residency-migration:     'no-migration-needed
  prod-cow?:               #f
  cons-cow?:               #f
  combined-sram-bytes:     24576
  combined-icache-ops:     36
  concurrent-sm-thrash-us: 6.5)

;; Preset 2: Sparse-Routed MoE Expert Wave (`warm-uma -> hot-gpu`)
(.def (SparseMoeGateUpDownWaveSpec. self [DefaultDecodeSubgraphWaveSpec.])
  wave-id:                 'sparse-moe-warm-uma-swiglu-down-wave
  producer-op:             (.mix Fp16HighThroughput. SparseIndexGatherPrologue. QuantQ4_0.
                                 NarrowVerify16Pad4Schedule. SwiGluEpilogue. TiledMmaSkeleton.)
  consumer-op:             (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  fused-op:                #f
  aux-op:                  (.mix Fp16HighThroughput. IdentityPrologue. QuantQ8_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  batch-m:                 16
  dim-in:                  512
  dim-mid:                 1024
  dim-out:                 512
  aux-dim-out:             64
  shortlist-k:             128
  overlap-sufficient-stat: 'sparse-u32-index-map
  prod-tier:               'warm-uma
  cons-tier:               'hot-gpu
  residency-migration:     'emmu/zero-copy-uma-map
  prod-cow?:               #f
  cons-cow?:               #f
  combined-sram-bytes:     38912
  combined-icache-ops:     58
  concurrent-sm-thrash-us: 7.5)

;; Preset 3: 2-Step Stateful `RecurrentGdnTileOp.` Copy-on-Write (CoW) Evolution Wave
(.def (RecurrentGdnCowEvolutionWaveSpec. self [DefaultDecodeSubgraphWaveSpec.])
  wave-id:                 'recurrent-gdn-cow-state-evolution-wave
  producer-op:             (.cc (.mix Fp32ZeroUlp. RmsNormQ8Prologue. QuantQ8_0.
                                      HoistedGemv1Schedule. LinearStoreEpilogue. RecurrentGdnTileOp.)
                                bm: 1 bn: 128 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4)
  consumer-op:             (.cc (.mix Fp32ZeroUlp. IdentityPrologue. QuantQ8_0.
                                      HoistedGemv1Schedule. LinearStoreEpilogue. RecurrentGdnTileOp.)
                                bm: 1 bn: 128 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4)
  fused-op:                (.cc (.mix Fp32ZeroUlp. RmsNormQ8Prologue. QuantQ8_0.
                                      HoistedGemv1Schedule. LinearStoreEpilogue. RecurrentGdnTileOp.)
                                bm: 1 bn: 128 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4)
  aux-op:                  (.mix Fp16HighThroughput. IdentityPrologue. QuantQ8_0.
                                 NarrowVerify8Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  batch-m:                 1
  dim-in:                  128
  dim-mid:                 128
  dim-out:                 128
  aux-dim-out:             64
  shortlist-k:             32
  overlap-sufficient-stat: 'wy-lemma-cut
  slc-bytes:               2097152
  prod-tier:               'hot-gpu
  cons-tier:               'hot-gpu
  residency-migration:     'no-migration-needed
  prod-cow?:               #t
  cons-cow?:               #t
  combined-sram-bytes:     12288
  combined-icache-ops:     28
  concurrent-sm-thrash-us: 4.5)

;; Preset 4: Super32 Exact Interval-Pruning & GQA-Folded Epistemic Attention Wave
;;   `AttentionSuperTileOp.` (`B=16` = 2 disjoint M-Cone holes x 8 GQA query heads,
;;   crossing the 16-row matrix-engine knee; `super32-interval-cumulant` sufficient
;;   statistic; `prod-cow?: #t` immutable `KV_in`) -> `PairedKVerifyMatrixOp.` `O-Proj`
;;   (`cons-cow?: #f`, combined SRAM `36,864 B > 32,768 B` -> `fused-in-register`
;;   blocked by `megakernel-codebook-ceiling-exceeded`, 1-CB `tile-lamport-overlap` wins!).
(.def (AttentionSuperIntervalPruneWaveSpec. self [DefaultDecodeSubgraphWaveSpec.])
  wave-id:                 'attention-super-interval-prune-gqa-wave
  producer-op:             (.cc (.mix Fp32ZeroUlp. RmsNormQ8Prologue. QuantQ8_0.
                                      NarrowVerify16Pad4Schedule. LinearStoreEpilogue. AttentionSuperTileOp.)
                                bm: 16 bn: 64 bk: 128 bank-pad: 4 warps: 8 min-batch: 1 max-batch: 64)
  consumer-op:             (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  fused-op:                #f
  aux-op:                  (.mix Fp16HighThroughput. IdentityPrologue. QuantQ8_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  batch-m:                 16
  dim-in:                  128
  dim-mid:                 128
  dim-out:                 512
  aux-dim-out:             64
  shortlist-k:             32
  overlap-sufficient-stat: 'super32-interval-cumulant
  prod-tier:               'hot-gpu
  cons-tier:               'hot-gpu
  residency-migration:     'no-migration-needed
  prod-cow?:               #t
  cons-cow?:               #f
  combined-sram-bytes:     36864
  combined-icache-ops:     52
  concurrent-sm-thrash-us: 5.5)

;; Preset 5: `cold-bitplane -> hot-gpu` On-the-Fly Bitplane Stream Unpack Wave
;;   CLOS `(plan-tier-migration ColdBitplaneTier. HotGpuTier. QuantQ2Lm64.)`
;;   resolves `'emmu/stream-bitplane-unpack`, streaming 2-bit bitplane KV/weights
;;   directly into `AttentionSuperTileOp.` -> `QuantQ4_0.` `O-Proj` without host FP16 staging!
(.def (ColdBitplaneStreamWaveSpec. self [AttentionSuperIntervalPruneWaveSpec.])
  wave-id:                 'cold-bitplane-stream-unpack-super-attn-wave
  producer-op:             (.cc (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ2Lm64.
                                      NarrowVerify16Pad4Schedule. LinearStoreEpilogue. AttentionSuperTileOp.)
                                bm: 16 bn: 64 bk: 128 bank-pad: 4 warps: 8 min-batch: 1 max-batch: 64)
  consumer-op:             (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  batch-m:                 16
  dim-in:                  256
  dim-mid:                 256
  dim-out:                 512
  shortlist-k:             64
  overlap-sufficient-stat: 'super32-interval-cumulant
  prod-tier:               'cold-bitplane
  cons-tier:               'hot-gpu
  residency-migration:     'emmu/stream-bitplane-unpack
  prod-cow?:               #t
  cons-cow?:               #f
  combined-sram-bytes:     36864
  combined-icache-ops:     56
  concurrent-sm-thrash-us: 6.0)

;; Preset 6: `packstore -> warm-uma` Asynchronous `mmap` Page-In Expert/Engram Wave
;;   CLOS `(plan-tier-migration PackStoreTier. WarmUmaTier. QuantQ4_0.)`
;;   resolves `'emmu/async-mmap-page-in`, remapping cold PackStore Q4_0 blocks into
;;   `warm-uma` without user-space bounce-buffer staging copies.
(.def (PackstoreAsyncPageInWaveSpec. self [DefaultDecodeSubgraphWaveSpec.])
  wave-id:                 'packstore-async-mmap-pagein-expert-wave
  producer-op:             (.mix Fp16HighThroughput. SparseIndexGatherPrologue. QuantQ4_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  consumer-op:             (.mix Fp16HighThroughput. IdentityPrologue. QuantQ8_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  fused-op:                #f
  aux-op:                  (.mix Fp16HighThroughput. IdentityPrologue. QuantQ8_0.
                                 NarrowVerify16Pad4Schedule. LinearStoreEpilogue. TiledMmaSkeleton.)
  batch-m:                 16
  dim-in:                  512
  dim-mid:                 512
  dim-out:                 512
  aux-dim-out:             64
  shortlist-k:             128
  overlap-sufficient-stat: 'sparse-u32-index-map
  prod-tier:               'packstore
  cons-tier:               'warm-uma
  residency-migration:     'emmu/async-mmap-page-in
  prod-cow?:               #f
  cons-cow?:               #f
  combined-sram-bytes:     28672
  combined-icache-ops:     44
  concurrent-sm-thrash-us: 6.8)

(force-object DefaultDecodeSubgraphWaveSpec.)
(force-object SparseMoeGateUpDownWaveSpec.)
(force-object RecurrentGdnCowEvolutionWaveSpec.)
(force-object AttentionSuperIntervalPruneWaveSpec.)
(force-object ColdBitplaneStreamWaveSpec.)
(force-object PackstoreAsyncPageInWaveSpec.)

(def +wave-timing-preset-ids+
  '("decode-shortlist"
    "sparse-moe-gate-up-down"
    "recurrent-gdn-cow"
    "attention-super-prune"
    "cold-bitplane-stream"
    "packstore-async-mmap"))

(def +wave-timing-preset-lut+
  (let ((ht (make-hash-table)))
    (hash-put! ht "decode-shortlist" DefaultDecodeSubgraphWaveSpec.)
    (hash-put! ht "rmsnorm-gemm-to-shortlist-decode-wave" DefaultDecodeSubgraphWaveSpec.)
    (hash-put! ht "sparse-moe-gate-up-down" SparseMoeGateUpDownWaveSpec.)
    (hash-put! ht "sparse-moe" SparseMoeGateUpDownWaveSpec.)
    (hash-put! ht "sparse-moe-warm-uma-swiglu-down-wave" SparseMoeGateUpDownWaveSpec.)
    (hash-put! ht "recurrent-gdn-cow" RecurrentGdnCowEvolutionWaveSpec.)
    (hash-put! ht "gdn-cow" RecurrentGdnCowEvolutionWaveSpec.)
    (hash-put! ht "recurrent-gdn-cow-state-evolution-wave" RecurrentGdnCowEvolutionWaveSpec.)
    (hash-put! ht "attention-super-prune" AttentionSuperIntervalPruneWaveSpec.)
    (hash-put! ht "super-attention" AttentionSuperIntervalPruneWaveSpec.)
    (hash-put! ht "attention-super-interval-prune-gqa-wave" AttentionSuperIntervalPruneWaveSpec.)
    (hash-put! ht "cold-bitplane-stream" ColdBitplaneStreamWaveSpec.)
    (hash-put! ht "cold-bitplane" ColdBitplaneStreamWaveSpec.)
    (hash-put! ht "cold-bitplane-stream-unpack-super-attn-wave" ColdBitplaneStreamWaveSpec.)
    (hash-put! ht "packstore-async-mmap" PackstoreAsyncPageInWaveSpec.)
    (hash-put! ht "packstore-pagein" PackstoreAsyncPageInWaveSpec.)
    (hash-put! ht "packstore-async-mmap-pagein-expert-wave" PackstoreAsyncPageInWaveSpec.)
    ht))

(def +wave-timing-sync-mode-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'fused-in-register #t)
    (hash-put! ht 'tile-lamport-overlap #t)
    (hash-put! ht 'completion-drain #t)
    (hash-put! ht 'anti-preempt-delayed #t)
    ht))

(def +wave-timing-cow-op-family-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'recurrent-gdn #t)
    (hash-put! ht 'epistemic-super-attention #t)
    ht))

(def (wave-timing-sync-mode-valid? mode) => :boolean
  (and (symbol? mode) (hash-ref +wave-timing-sync-mode-set+ mode #f) #t))

(def (wave-timing-preset-count) => :fixnum
  (length +wave-timing-preset-ids+))

(def (wave-timing-sealed?) => :boolean
  (and (fx= (wave-timing-preset-count) 6)
       (fx= (hash-length +wave-timing-sync-mode-set+) 4)
       (fx= (hash-length +wave-timing-cow-op-family-set+) 2)))

(def (resolve-wave-timing-preset name-or-sym)
  (cond
    ((symbol? name-or-sym) (hash-ref +wave-timing-preset-lut+ (symbol->string name-or-sym) #f))
    ((string? name-or-sym) (hash-ref +wave-timing-preset-lut+ name-or-sym #f))
    (else #f)))

;; ---------------------------------------------------------------------------
;; 3. Internal Buffer Allocation, Real-Data Upload & CoW State Chaining Helpers
;; ---------------------------------------------------------------------------

(def (%round-3 (v : :flonum)) => :flonum
  (fl/ (flround (fl* v 1000.0)) 1000.0))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxmax 1 (fxquotient (fx+ a (fx- b 1)) (fxmax 1 b))))

(def (%stateful-cow-op? op) => :boolean
  (and (hash-ref +wave-timing-cow-op-family-set+ (.@ op op-family) #f) #t))

(def (%concat-u32-tapes (tapes : :list)) => :u32vector
  (let* ((tot (let lp ((xs tapes) (n 0))
                (if (null? xs) n (lp (cdr xs) (fx+ n (u32vector-length (car xs)))))))
         (out (make-u32vector tot 0)))
    (let lp ((xs tapes) (off 0))
      (when (pair? xs)
        (let* ((v  (car xs))
               (vn (u32vector-length v)))
          (let cp ((i 0))
            (when (fx< i vn)
              (u32vector-set! out (fx+ off i) (u32vector-ref v i))
              (cp (fx+ i 1))))
          (lp (cdr xs) (fx+ off vn)))))
    out))

(def (%interleave-pair-tapes (t-prod : :u32vector) (t-cons : :u32vector) (rot : :fixnum))
  => :u32vector
  (let ((out (make-u32vector (fx* rot 64) 0)))
    (let lp ((r 0))
      (when (fx< r rot)
        (let ((src (fx* r 32))
              (dst (fx* r 64)))
          (let cp ((i 0))
            (when (fx< i 32)
              (u32vector-set! out (fx+ dst i) (u32vector-ref t-prod (fx+ src i)))
              (u32vector-set! out (fx+ dst 32 i) (u32vector-ref t-cons (fx+ src i)))
              (cp (fx+ i 1))))
          (lp (fx+ r 1)))))
    out))

(def (%stage-op-with-real-data! act op (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                (rot : :fixnum) x-in-bid-opt (seed-base : :integer)
                                s-in-bid-opt: (s-in-opt #f))
  (let* ((msl (with-catch
                (lambda (e)
                  (display "[wave-timing] stage-tile-op-metal-msl failed: " (host-console-error-port))
                  (display-exception e (host-console-error-port))
                  #f)
                (lambda () (stage-tile-op-metal-msl op))))
         (pid (if (string? msl) ((.@ act compile-pso!) msl (.@ op pso-name)) -1)))
    (if (fx< pid 0)
      (values #f 0 0 -1 -1 0 -1 -1 0)
      (let* ((cow?   (%stateful-cow-op? op))
             (dt     (.@ op dtype-sym))
             (st-w   (fxmax 1 (.@ op staged-weights)))
             (pro    (.@ op prologue-id))
             (bpw    (if (eq? dt 'q2_lm64) 0.28125 (quant-dtype-bytes-per-weight dt)))
             (wb-sz  (max 256 (inexact->exact (ceiling (* (exact->inexact N) (exact->inexact K) bpw)))))
             (xb-sz  (max 256 (* B K 4)))
             (yb-sz  (max 256 (* B N 4)))
             (up-cnt 0)
             (alloc-up!
               (lambda (sz payload)
                 (let ((bid ((.@ act buf-alloc!) (max 64 sz))))
                   (when (and (fx>= bid 0) (u8vector? payload))
                     (let* ((plen (min (max 64 sz) (u8vector-length payload)))
                            (rc   ((.@ act buf-xfer!) bid 0 payload plen 1)))
                       (when (fx> rc 0) (set! up-cnt (+ up-cnt plen)))))
                   bid)))
             (w-seed  (seed-real-quant-weights-u8 dt (min wb-sz 65536) seed-base))
             (wu-seed (and (fx>= st-w 2)
                           (seed-real-quant-weights-u8 dt (min wb-sz 65536) (fx+ seed-base 101))))
             (x-seed  (and (not x-in-bid-opt)
                           (seed-real-f32-tensor-u8 (min (* B K) 16384) seed: (fx+ seed-base 17))))
             (s-seed  (and cow? (not s-in-opt)
                           (seed-real-f32-tensor-u8 (min (* B N) 16384) seed: (fx+ seed-base 53))))
             (in-dig  (if (u8vector? x-seed)
                        (let-values (((d _nz _bad) (audit-f32-output-buffer-u8 x-seed))) d)
                        0))
             (sin-dig (if (u8vector? s-seed)
                        (let-values (((d _nz _bad) (audit-f32-output-buffer-u8 s-seed))) d)
                        0))
             (w-vec   (make-vector rot -1))
             (wu-vec  (make-vector rot -1))
             (ok?     #t))
        (let lp ((r 0))
          (when (fx< r rot)
            (let ((b0 (alloc-up! wb-sz w-seed))
                  (b1 (if (fx>= st-w 2) (alloc-up! wb-sz wu-seed) 0)))
              (if (or (fx< b0 0) (and (fx>= st-w 2) (fx< b1 0)))
                (set! ok? #f)
                (begin
                  (vector-set! w-vec r b0)
                  (vector-set! wu-vec r (if (fx>= st-w 2) b1 b0))))
              (lp (fx+ r 1)))))
        (let* ((x-bid     (if x-in-bid-opt x-in-bid-opt (alloc-up! xb-sz x-seed)))
               (y-bid     (alloc-up! yb-sz #f))
               ;; For stateful CoW (`recurrent-gdn` / `epistemic-super-attention`):
               ;; `idx-bid` = `S_in`/`KV_in` (`ro` parent CoW state), `blk-i-bid` = `S_out`/`KV_out` (`rw` child CoW state)
               (idx-bid   (if cow?
                            (if s-in-opt s-in-opt (alloc-up! yb-sz s-seed))
                            (alloc-up! (max 256 (* N 4))
                                       (seed-real-u32-indices-u8 (min N 4096) N (fx+ seed-base 31)))))
               (blk-i-bid (alloc-up! (if cow? yb-sz (max 256 (* B (%cdiv N 32) 4))) #f))
               (pro-bids  (case pro
                            ((rmsnorm-q8)
                             (list (alloc-up! (max 256 (* B 4))
                                              (seed-real-f32-tensor-u8 (max 16 B) positive-only?: #t))
                                   (alloc-up! (max 256 (* K 4))
                                              (seed-real-f32-tensor-u8 (min K 16384) positive-only?: #t))))
                            ((rope-rotate)
                             (list (alloc-up! xb-sz (seed-real-rope-table-u8 (min (* B K) 16384) #f))
                                   (alloc-up! xb-sz (seed-real-rope-table-u8 (min (* B K) 16384) #t))))
                            ((sparse-index-gather)
                             (list (alloc-up! (max 256 (* B 4))
                                              (seed-real-u32-indices-u8 (max 16 B) (max 1 B)))))
                            (else '()))))
          (if (or (not ok?) (fx< x-bid 0) (fx< y-bid 0)
                  (fx< idx-bid 0) (fx< blk-i-bid 0)
                  (let lp ((ps pro-bids))
                    (and (pair? ps) (or (fx< (car ps) 0) (lp (cdr ps))))))
            (values #f 0 0 -1 -1 0 -1 -1 0)
            (let ((tape (pack-tile-op-dispatch-words!
                          op pid B N K w-vec wu-vec x-bid y-bid idx-bid blk-i-bid pro-bids)))
              (values tape up-cnt in-dig x-bid y-bid yb-sz idx-bid blk-i-bid sin-dig))))))))

(def (%verify-cow-parent-intact? act (s-in-bid : :fixnum) (s-sz : :fixnum)
                                 (expected-fnv64 : :integer))
  => :boolean
  (if (or (fx< s-in-bid 0) (<= expected-fnv64 0))
    #t
    (let* ((rb-len (min 65536 (max 64 s-sz)))
           (rb-u8  (make-u8vector rb-len 0))
           (rc     ((.@ act buf-xfer!) s-in-bid 0 rb-u8 rb-len 0)))
      (and (fx> rc 0)
           (let-values (((got-d _nz bad-w) (audit-f32-output-buffer-u8 rb-u8)))
             (and (fx= bad-w 0) (= got-d expected-fnv64)))))))

(def (%rejected-mode-receipt (mode : :symbol) (rej-reason : :symbol) (rot : :fixnum)
                             (ep-min-b : :fixnum))
  (.o sync-mode: mode admitted?: #f reason: rej-reason measured-wave-us: 0.0
      cb-submissions-per-iter: 0 ops-per-wave: 0 rotation-slots: rot
      uploaded-bytes: 0 materialized-mid-bytes: 0 epistemic-min-bytes: ep-min-b
      input-digest-fnv64: 0 output-digest-fnv64: 0 nonzero-output-words: 0
      nan-inf-words: 0 cow-parent-intact?: #t))

(def (%finalize-admitted-mode-receipt!
       act (mode : :symbol) (tot-ns : :integer) (rot : :fixnum) (eff-it : :fixnum)
       (cbs : :fixnum) (ops : :fixnum) (up-b : :integer) (mid-b : :fixnum)
       (ep-min : :fixnum) (in-d : :integer) (y-bid : :fixnum) (y-sz : :fixnum)
       (check-cow? : :boolean) (s0-b : :fixnum) (s0-sz : :fixnum) (s0-d : :integer))
  (let* ((rb-len  (fxmin 512 y-sz))
         (rb-u8   (make-u8vector rb-len 0))
         (rc      ((.@ act buf-xfer!) y-bid 0 rb-u8 rb-len 0))
         (cow-ok? (if check-cow? (%verify-cow-parent-intact? act s0-b s0-sz s0-d) #t)))
    (let-values (((out-d nz-w bad-w) (audit-f32-output-buffer-u8 rb-u8)))
      (if (or (fx<= rc 0) (<= tot-ns 0) (fx> bad-w 0) (not cow-ok?))
        (%rejected-mode-receipt mode 'numerical-or-cow-canary-fault rot ep-min)
        (.o sync-mode: mode admitted?: #t reason: 'admitted
            measured-wave-us: (%round-3 (/ (exact->inexact tot-ns)
                                           (* 1000.0 (exact->inexact rot) (exact->inexact eff-it))))
            cb-submissions-per-iter: cbs ops-per-wave: ops rotation-slots: rot
            uploaded-bytes: up-b materialized-mid-bytes: mid-b epistemic-min-bytes: ep-min
            input-digest-fnv64: in-d output-digest-fnv64: out-d
            nonzero-output-words: nz-w nan-inf-words: bad-w cow-parent-intact?: cow-ok?)))))

;; ---------------------------------------------------------------------------
;; 4. Single-Mode Real-Data Multi-Operator Wave Measurement
;; ---------------------------------------------------------------------------

(def (measure-operator-wave-boundary!
       wave-spec (sync-mode : :symbol)
       actuator: (act MetalTapeActuator.) warmup-iters: (warmup 1)
       timed-iters: (iters 3) max-rot: (max-rot 4) limits: (lims DefaultDistortionRiskLimits.))
  (unless (and (fixnum? warmup) (fx>= warmup 0)
               (fixnum? iters) (fx> iters 0)
               (fixnum? max-rot) (fx> max-rot 0))
    (error "measure-operator-wave-boundary!: invalid warmup/iters/max-rot" warmup iters max-rot))
  (let* ((B         (.@ wave-spec batch-m))    (K-in    (.@ wave-spec dim-in))
         (N-mid     (.@ wave-spec dim-mid))    (N-out   (.@ wave-spec dim-out))
         (N-aux     (.@ wave-spec aux-dim-out)) (short-k (.@ wave-spec shortlist-k)))
    (unless (and (fixnum? B) (fx> B 0) (fixnum? K-in) (fx> K-in 0)
                 (fixnum? N-mid) (fx> N-mid 0) (fixnum? N-out) (fx> N-out 0)
                 (fixnum? short-k) (fx> short-k 0))
      (error "measure-operator-wave-boundary!: wave dimensions must be positive" B K-in N-mid N-out short-k))
    (let* ((prod-op   (.@ wave-spec producer-op)) (cons-op (.@ wave-spec consumer-op))
         (fus-op    (.@ wave-spec fused-op))    (aux-op  (.@ wave-spec aux-op))
         (prod-cow? (%stateful-cow-op? prod-op))
         (ov-stat   (if (.has? wave-spec overlap-sufficient-stat)
                      (.@ wave-spec overlap-sufficient-stat) 'closed-set-shortlist))
         (raw-mid   (fx* B (fx* N-mid 4)))
         (ep-min    (fxmin raw-mid (fxmax 64 (fx* B (fx* short-k 4)))))
         (proj-b    (case sync-mode
                      ((fused-in-register) 0)
                      ((tile-lamport-overlap anti-preempt-delayed) ep-min)
                      (else raw-mid)))
         (stat      (case sync-mode
                      ((fused-in-register) 'zero-bit-elided)
                      ((tile-lamport-overlap anti-preempt-delayed) ov-stat)
                      (else 'full-tile)))
         (rot       (fxmax 1 (fxmin max-rot
                               (compute-cold-dram-rotation-slots
                                 (.@ wave-spec cache-regime) (.@ prod-op dtype-sym)
                                 N-mid K-in (.@ wave-spec slc-bytes) (.@ prod-op staged-weights)))))
         (edge-ht   (hash ("sync_mode" (symbol->string sync-mode))
                          ("prod_tier" (symbol->string (.@ wave-spec prod-tier)))
                          ("cons_tier" (symbol->string (.@ wave-spec cons-tier)))
                          ("residency_migration" (symbol->string (.@ wave-spec residency-migration)))
                          ("sufficient_stat" (symbol->string stat))
                          ("prod_cow" (.@ wave-spec prod-cow?)) ("cons_cow" (.@ wave-spec cons-cow?))
                          ("combined_sram_bytes" (.@ wave-spec combined-sram-bytes))
                          ("combined_icache_ops" (.@ wave-spec combined-icache-ops))
                          ("raw_bytes" raw-mid) ("projected_bytes" proj-b)
                          ("epistemic_min_bytes" ep-min) ("preserved_epistemic_bytes" ep-min)
                          ("num_tiles" (%cdiv N-mid (.@ prod-op bn))) ("per_tile_us" 4.0)
                          ("sm_contention_us" (if (eq? sync-mode 'anti-preempt-delayed)
                                                (.@ wave-spec concurrent-sm-thrash-us) 0.0)))))
    (let-values (((edge-ok? edge-why _row) (validate-boundary-cut-edge edge-ht lims)))
      (cond
        ((not edge-ok?) (%rejected-mode-receipt sync-mode edge-why rot ep-min))
        ((not (fx= ((.@ act is-healthy)) 1))
         (%rejected-mode-receipt sync-mode 'hardware-actuator-unavailable rot ep-min))
        (else
         (let ((eff-it (fxmax 1 iters)))
           (case sync-mode
             ((fused-in-register)
              (if (not (object? fus-op))
                (%rejected-mode-receipt sync-mode 'no-fused-operator-supplied rot ep-min)
                (let-values (((t-fus up-b in-d _xb yb y-sz s0-b _s1-b s0-d)
                              (%stage-op-with-real-data! act fus-op B N-out K-in rot #f #x517CC1B7)))
                  (if (not t-fus)
                    (%rejected-mode-receipt sync-mode 'msl-stage-or-alloc-failed rot ep-min)
                    (begin
                      (when (fx> warmup 0) ((.@ act dispatch-ns!) t-fus rot warmup))
                      (%finalize-admitted-mode-receipt!
                        act sync-mode ((.@ act dispatch-ns!) t-fus rot eff-it)
                        rot eff-it 1 1 up-b 0 ep-min in-d yb y-sz #t s0-b y-sz s0-d))))))

             ((tile-lamport-overlap completion-drain)
              (let-values (((t-prod up-p in-d _xb y-mid ym-sz s0-b s1-b s0-d)
                            (%stage-op-with-real-data! act prod-op B N-mid K-in rot #f #x517CC1B7)))
                (if (not t-prod)
                  (%rejected-mode-receipt sync-mode 'producer-stage-failed rot ep-min)
                  (let ((next-s-in (and prod-cow? (%stateful-cow-op? cons-op) s1-b)))
                    (let-values (((t-cons up-c _cd _xc y-out yo-sz _cs0 _s2-b _csd)
                                  (%stage-op-with-real-data!
                                    act cons-op B N-out N-mid rot y-mid #x778899AA
                                    s-in-bid-opt: next-s-in)))
                      (if (not t-cons)
                        (%rejected-mode-receipt sync-mode 'consumer-stage-failed rot ep-min)
                        (let* ((overlap? (eq? sync-mode 'tile-lamport-overlap))
                               (chained  (and overlap? (%interleave-pair-tapes t-prod t-cons rot)))
                               (_warm    (when (fx> warmup 0)
                                           (if overlap?
                                             ((.@ act dispatch-ns!) chained (fx* 2 rot) warmup)
                                             (begin ((.@ act dispatch-ns!) t-prod rot warmup)
                                                    ((.@ act dispatch-ns!) t-cons rot warmup)))))
                               (tot-ns   (if overlap?
                                           ((.@ act dispatch-ns!) chained (fx* 2 rot) eff-it)
                                           (let lp ((it 0) (acc 0))
                                             (if (fx>= it eff-it) acc
                                               (lp (fx+ it 1)
                                                   (+ acc ((.@ act dispatch-ns!) t-prod rot 1)
                                                      ((.@ act dispatch-ns!) t-cons rot 1))))))))
                          (%finalize-admitted-mode-receipt!
                            act sync-mode tot-ns rot eff-it (if overlap? 1 2) 2
                            (+ up-p up-c) proj-b ep-min in-d y-out yo-sz prod-cow? s0-b ym-sz s0-d))))))))

             ((anti-preempt-delayed)
              (let-values (((t-main up-m in-d xb y-main ym-sz s0-b _s1-b s0-d)
                            (%stage-op-with-real-data! act prod-op B N-mid K-in rot #f #x517CC1B7)))
                (if (not t-main)
                  (%rejected-mode-receipt sync-mode 'main-op-stage-failed rot ep-min)
                  (let-values (((t-aux up-a _ad _xa _y-aux _ya-sz _as0 _as1 _asd)
                                (%stage-op-with-real-data! act aux-op B N-aux K-in rot xb #x33445566)))
                    (if (not t-aux)
                      (%rejected-mode-receipt sync-mode 'aux-op-stage-failed rot ep-min)
                      (let ((dtape (%concat-u32-tapes (list t-main t-aux))))
                        (when (fx> warmup 0) ((.@ act dispatch-ns!) dtape (fx* 2 rot) warmup))
                        (%finalize-admitted-mode-receipt!
                          act sync-mode ((.@ act dispatch-ns!) dtape (fx* 2 rot) eff-it)
                          rot eff-it 1 2 (+ up-m up-a) ep-min ep-min in-d
                          y-main ym-sz prod-cow? s0-b ym-sz s0-d)))))))
             (else
              (%rejected-mode-receipt sync-mode 'unknown-boundary-sync-mode rot ep-min))))))))))

;; ---------------------------------------------------------------------------
;; 5. Full 4-Mode Empirical Wave Boundary Sweep & Shannon Ledger Pricing
;; ---------------------------------------------------------------------------

(def (compare-wave-boundary-modes!
       (wave-spec DefaultDecodeSubgraphWaveSpec.)
       actuator:     (act MetalTapeActuator.)
       modes:        (modes '(completion-drain tile-lamport-overlap anti-preempt-delayed fused-in-register))
       warmup-iters: (warmup 1)
       timed-iters:  (iters 3)
       max-rot:      (max-rot 4)
       limits:       (lims DefaultDistortionRiskLimits.))
  (unless (and (pair? modes)
               (fixnum? warmup) (fx>= warmup 0)
               (fixnum? iters) (fx> iters 0)
               (fixnum? max-rot) (fx> max-rot 0))
    (error "compare-wave-boundary-modes!: invalid modes/warmup/iters/max-rot" modes warmup iters max-rot))
  (let* ((rcpts    (map (lambda (m)
                          (measure-operator-wave-boundary!
                            wave-spec m
                            actuator: act warmup-iters: warmup timed-iters: iters
                            max-rot: max-rot limits: lims))
                        modes))
         (admitted (let lp ((xs rcpts) (acc '()))
                     (cond ((null? xs) (reverse acc))
                           ((.@ (car xs) admitted?) (lp (cdr xs) (cons (car xs) acc)))
                           (else (lp (cdr xs) acc))))))
    (unless (pair? admitted)
      (error "compare-wave-boundary-modes!: zero boundary modes admitted"
             (.@ wave-spec wave-id)
             (map (lambda (r) (cons (.@ r sync-mode) (.@ r reason))) rcpts)))
    (let* ((winner   (let lp ((xs (cdr admitted)) (best (car admitted)))
                       (if (null? xs) best
                         (lp (cdr xs)
                             (if (< (.@ (car xs) measured-wave-us) (.@ best measured-wave-us))
                               (car xs) best)))))
           (drain-r  (let lp ((xs admitted))
                       (cond ((null? xs) #f)
                             ((eq? (.@ (car xs) sync-mode) 'completion-drain) (car xs))
                             (else (lp (cdr xs))))))
           (base-us  (if drain-r (.@ drain-r measured-wave-us) (.@ winner measured-wave-us)))
           (win-us   (.@ winner measured-wave-us))
           (saved-us (%round-3 (max 0.0 (- base-us win-us))))
           (speedup  (%round-3 (/ (max 0.001 base-us) (max 0.001 win-us))))
           (B        (.@ wave-spec batch-m))
           (N-mid    (.@ wave-spec dim-mid))
           (raw-mid  (fx* B (fx* N-mid 4)))
           (ep-min   (.@ winner epistemic-min-bytes))
           (win-mode (.@ winner sync-mode))
           (ov-stat  (if (.has? wave-spec overlap-sufficient-stat)
                       (symbol->string (.@ wave-spec overlap-sufficient-stat))
                       "closed-set-shortlist"))
           (win-stat (case win-mode
                       ((fused-in-register) "zero-bit-elided")
                       ((tile-lamport-overlap anti-preempt-delayed) ov-stat)
                       (else "full-tile")))
           (ntiles   (fxmax 2 (%cdiv N-mid (.@ (.@ wave-spec producer-op) bn))))
           (ptile-us (%round-3 (/ (max 0.4 base-us) (exact->inexact ntiles))))
           (wb-spec  (hash ("schema" "dsl/wave-boundary-spec")
                           ("boundary_edges"
                            (list (hash ("sync_mode" (symbol->string win-mode))
                                        ("prod_tier" (symbol->string (.@ wave-spec prod-tier)))
                                        ("cons_tier" (symbol->string (.@ wave-spec cons-tier)))
                                        ("residency_migration" (symbol->string (.@ wave-spec residency-migration)))
                                        ("sufficient_stat" win-stat)
                                        ("prod_cow" (.@ wave-spec prod-cow?))
                                        ("cons_cow" (.@ wave-spec cons-cow?))
                                        ("combined_sram_bytes" (.@ wave-spec combined-sram-bytes))
                                        ("combined_icache_ops" (.@ wave-spec combined-icache-ops))
                                        ("raw_bytes" raw-mid)
                                        ("projected_bytes" (.@ winner materialized-mid-bytes))
                                        ("epistemic_min_bytes" ep-min)
                                        ("preserved_epistemic_bytes" ep-min)
                                        ("num_tiles" ntiles)
                                        ("per_tile_us" ptile-us)
                                        ("sm_contention_us" (if (eq? win-mode 'anti-preempt-delayed)
                                                              (.@ wave-spec concurrent-sm-thrash-us) 0.0)))))
                           ("distortion_envelope"
                            (hash ("batch_ulp_diff" 0) ("cow_ulp_diff" 0)
                                  ("ln_z_drift_milli" 6) ("risk_milli_nats" 58)
                                  ("ttft_regression_bps" 10000)
                                  ("vsync_slice_us" (min 1450 (max 100 (inexact->exact (round win-us)))))
                                  ("inflight_cmdbufs" 2) ("host_jitter_pct" 4)))))
           (priced   (validate-and-price-wave-boundary-spec wb-spec lims)))
      (.o wave-id: (.@ wave-spec wave-id) batch-m: B
          dim-in: (.@ wave-spec dim-in) dim-mid: N-mid dim-out: (.@ wave-spec dim-out)
          actuator-id: (.@ act actuator-id) hardware-healthy?: (fx= ((.@ act is-healthy)) 1)
          mode-receipts: rcpts winner-sync-mode: win-mode
          drain-baseline-us: base-us winner-wave-us: win-us
          saved-boundary-us: saved-us speedup-vs-drain: speedup
          priced-boundary-receipt: priced))))

;; ---------------------------------------------------------------------------
;; 6. Deterministic JSON / Hash Serializers
;; ---------------------------------------------------------------------------

(def (wave-single-mode-receipt->hash r)
  (hash ("sync_mode" (symbol->string (.@ r sync-mode))) ("admitted" (.@ r admitted?))
        ("reason" (symbol->string (.@ r reason))) ("measured_wave_us" (.@ r measured-wave-us))
        ("cb_submissions_per_iter" (.@ r cb-submissions-per-iter)) ("ops_per_wave" (.@ r ops-per-wave))
        ("rotation_slots" (.@ r rotation-slots)) ("uploaded_bytes" (.@ r uploaded-bytes))
        ("materialized_mid_bytes" (.@ r materialized-mid-bytes))
        ("epistemic_min_bytes" (.@ r epistemic-min-bytes))
        ("input_digest_fnv64" (.@ r input-digest-fnv64)) ("output_digest_fnv64" (.@ r output-digest-fnv64))
        ("nonzero_output_words" (.@ r nonzero-output-words)) ("nan_inf_words" (.@ r nan-inf-words))
        ("cow_parent_intact" (.@ r cow-parent-intact?))))

(def (wave-boundary-comparison->hash rep)
  (hash ("wave_id" (symbol->string (.@ rep wave-id))) ("batch_m" (.@ rep batch-m))
        ("dim_in" (.@ rep dim-in)) ("dim_mid" (.@ rep dim-mid)) ("dim_out" (.@ rep dim-out))
        ("actuator_id" (symbol->string (.@ rep actuator-id))) ("hardware_healthy" (.@ rep hardware-healthy?))
        ("winner_sync_mode" (symbol->string (.@ rep winner-sync-mode)))
        ("drain_baseline_us" (.@ rep drain-baseline-us)) ("winner_wave_us" (.@ rep winner-wave-us))
        ("saved_boundary_us" (.@ rep saved-boundary-us)) ("speedup_vs_drain" (.@ rep speedup-vs-drain))
        ("mode_receipts" (map wave-single-mode-receipt->hash (.@ rep mode-receipts)))
        ("priced_boundary_receipt" (wave-boundary-receipt->hash (.@ rep priced-boundary-receipt)))))

(def (wave-boundary-comparison->json rep) => :string
  (:- (json->string (wave-boundary-comparison->hash rep)) :string))
