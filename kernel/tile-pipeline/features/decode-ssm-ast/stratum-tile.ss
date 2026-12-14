;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `C4-Tile` — Unified Certifying Tile Algebra & Kernel Synthesizer
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/stratum-tile.ss`, ADR-0073 §3.4, replaces orphaned `poo-fast-decode.ss`).
;;;
;;; Unifies build-time shader codegen (`shader-bundles-core.ss` / `metal-shader-gen.ss`)
;;; and runtime algebraic staging (`tile-algebra.ss`) behind ONE contract-checked
;;; POO/MOP (`:clan/poo/object` + `:clan/poo/mop`) certifying synthesizer:
;;;   1. Tiled AMX algebra (`D x A x E x T`) + certifying primitives (`tile-algebra.ss`):
;;;        - Algebraic 2D layout injectivity & unbounded `2^p`-bank XOR swizzle (zero pad)
;;;        - Split-SoA 16-byte `uint4` alignment guard (`16 | base_off` and `32 | K`)
;;;        - Structural `RedTree` `Audit0ULP` equivalence (no trust-me boolean flags)
;;;        - `S >= 2` software-pipeline overlap & exact minimal barrier contract
;;;   2. Zero-SRAM `FastDecode` algebra (`Codec x Op x Schedule`, 24 concrete MSL kernels):
;;;        - Verified against single-source `+dtype-capability-specs+`
;;;        - Fail-closed CLOS `(qualifier around)` guard enforcing `0 B` static TG SRAM
;;;          via `c-tree-static-sram-bytes` on the emitted `compiler/abi/c/tree` CST.
;;;
;;; Formally verified by:
;;;   - `dev/proofs/lean/CertifyingTileAlgebra.lean` (7/7 zero-axiom theorems)
;;;   - `dev/proofs/quint/tile-pipeline-barriers/tile_pipeline_barriers.qnt`
;;;     (6/6 transition-rule mutants, exhaustive 17-step Apalache 16 VCs NoError)
;;;   - `dev/sysml/compiler/structural-context/escape-velocity-formal-challenges.sysml`

(import (only-in :clan/poo/object .def .@ .call .cc .o .has? object?)
        (only-in :clan/poo/type Type Type. Record Bool Symbol List define-type element?)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/mop
                 .defgeneric .defmethod .new/checked prototype-instance?)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/spec-tables
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/decode-fast-ast)

(export (import: :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra)
        C4TilePipelineContract
        StratumTilePipelineSpec.
        StratumTileDoubleBufSpec.
        C4TileSwizzleContract
        StratumTileSwizzleLayout.
        C4TileAmx8BankSwizzle.
        C4TileCuda32BankSwizzle.
        FastDecodeScheduleContract
        FastDecodeScheduleClass
        FastDecodeCodec.
        Q40CoalescedUint4Codec.
        Q80FastCodec.
        Bf16FastCodec.
        Fp8E4m3FastCodec.
        Q4KMFastCodec.
        Q6KFastCodec.
        Mxfp4FastCodec.
        Ptq1FastCodec.
        FastDecodeSchedule.
        Coalesced1Sg2RowSchedule.
        Sub8ZeroSramSchedule.
        FastDecodeOp.
        FastGemvOp.
        FastFusedSwiGLUOp.
        FastFusedMultiProjOp.
        +all-fast-decode-codecs+
        fast-schedule-rows-per-tg
        fast-schedule-tg-threads
        synthesize-fast-decode-kernel
        synthesize-fast-decode-kernel$clos-generic
        c4-tile-emit-decode-fast-kernels
        c4-tile-certify-contracts!
        c4-tile-certify-kernel-suite!
        verify-fast-decode-matrix-schedules!)

;;; =========================================================================
;;; 1. Fail-Closed Contracts for Swizzle Layout, Pipeline & FastDecode
;;; =========================================================================

(define-type (C4TileSwizzleSafetyConstraint @ Type.)
  .element?:
  (lambda (x)
    (and (object? x)
         (let ((bw   (.@ x bank-width))
               (rows (.@ x rows))
               (cols (.@ x cols))
               (eb   (.@ x elem-bytes))
               (pad  (.@ x sram-pad-elems)))
           (and (fixnum? bw) (c4-tile-power-of-two? bw)
                (fixnum? rows) (fx> rows 0)
                (fixnum? cols) (fx> cols 0)
                (fixnum? eb) (fx> eb 0)
                (fixnum? pad) (fx= pad 0))))))

(define-type C4TileSwizzleRecord
  (.cc (Record layout-id: [Symbol]
               bank-width: [Integer]
               rows: [Integer]
               cols: [Integer]
               elem-bytes: [Integer]
               sram-pad-elems: [Integer])
       identity: 'kontinuum.c4-tile.swizzle-layout.record))

(define-type (C4TileSwizzleContract @ Type.)
  identity: 'kontinuum.c4-tile.swizzle-layout
  .element?: (lambda (x)
               (and (element? C4TileSwizzleRecord x)
                    (element? C4TileSwizzleSafetyConstraint x))))

(.def (StratumTileSwizzleLayout. self [])
  layout-id: 'xor-swizzle-8
  bank-width: 8
  rows: 64
  cols: 64
  elem-bytes: 2
  sram-pad-elems: 0
  .sram-bytes: (c4-tile-swizzled-sram-bytes rows cols elem-bytes)
  .validate: (lambda ()
               (unless (element? C4TileSwizzleContract self)
                 (error "C4TileSwizzleContract violation"
                        (.@ self layout-id) (.@ self bank-width) (.@ self sram-pad-elems)))
               self))

(.def (C4TileAmx8BankSwizzle. @ StratumTileSwizzleLayout.)
  layout-id: 'apple-amx-xor8
  bank-width: 8 rows: 64 cols: 64 elem-bytes: 2 sram-pad-elems: 0)

(.def (C4TileCuda32BankSwizzle. @ StratumTileSwizzleLayout.)
  layout-id: 'cuda-smem-xor32
  bank-width: 32 rows: 64 cols: 64 elem-bytes: 2 sram-pad-elems: 0)

(define-type (C4TilePipelineSafetyConstraint @ Type.)
  .element?:
  (lambda (x)
    (and (object? x)
         (let ((st   (.@ x stages))
               (ov?  (.@ x overlaps?))
               (kt   (.@ x k-tiles))
               (pb   (.@ x prod-barriers))
               (cb   (.@ x cons-barriers)))
           (and (fixnum? st) (boolean? ov?) (fixnum? kt) (fixnum? pb) (fixnum? cb)
                (c4-tile-pipeline-contract-ok? st ov? kt pb cb))))))

(define-type C4TilePipelineRecord
  (.cc (Record pipeline-id: [Symbol]
               stages: [Integer]
               overlaps?: [Bool]
               k-tiles: [Integer]
               prod-barriers: [Integer]
               cons-barriers: [Integer])
       identity: 'kontinuum.c4-tile.pipeline.record))

(define-type (C4TilePipelineContract @ Type.)
  identity: 'kontinuum.c4-tile.pipeline
  .element?: (lambda (x)
               (and (element? C4TilePipelineRecord x)
                    (element? C4TilePipelineSafetyConstraint x))))

(.def (StratumTilePipelineSpec. self [])
  pipeline-id: 'double-buffer-s2
  stages: 2
  overlaps?: #t
  k-tiles: 4
  prod-barriers: 4
  cons-barriers: 4
  .validate: (lambda ()
               (unless (element? C4TilePipelineContract self)
                 (error "C4TilePipelineContract violation"
                        (.@ self pipeline-id) (.@ self stages) (.@ self overlaps?)))
               self))

(.def (StratumTileDoubleBufSpec. @ StratumTilePipelineSpec.)
  pipeline-id: 'double-buffer-s2
  stages: 2 overlaps?: #t k-tiles: 4 prod-barriers: 4 cons-barriers: 4)

(define-type (FastDecodeScheduleSafetyConstraint @ Type.)
  .element?:
  (lambda (x)
    (and (object? x)
         (let ((rps  (.@ x rows-per-sg))
               (spt  (.@ x sg-per-tg))
               (tpr  (.@ x threads-per-row))
               (sram (.@ x sram-bytes)))
           (and (fixnum? rps) (fx>= rps 1) (fx<= rps 8)
                (fixnum? spt) (fx>= spt 1) (fx<= spt 8)
                (or (fx= tpr 8) (fx= tpr 32))
                (fixnum? sram) (fx= sram 0))))))

(define-type FastDecodeScheduleRecord
  (.cc (Record schedule-id: [Symbol]
               rows-per-sg: [Integer]
               sg-per-tg: [Integer]
               threads-per-row: [Integer]
               sram-bytes: [Integer])
       identity: 'kontinuum.fast-decode-schedule.record))

(define-type (FastDecodeScheduleContract @ Type.)
  identity: 'kontinuum.fast-decode-schedule
  .element?: (lambda (x)
               (and (element? FastDecodeScheduleRecord x)
                    (element? FastDecodeScheduleSafetyConstraint x))))

;;; =========================================================================
;;; 2. Three Orthogonal Self-Bound Zero-SRAM `FastDecode` Axes
;;; =========================================================================

(.def (FastDecodeSchedule. self [])
  schedule-id: 'sub8-zero-sram
  rows-per-sg: 4
  sg-per-tg: 1
  threads-per-row: 8
  sram-bytes: 0

  .tg-threads:  (fx* sg-per-tg 32)
  .rows-per-tg: (fx* sg-per-tg rows-per-sg)

  .validate: (lambda ()
               (unless (element? FastDecodeScheduleContract self)
                 (error "FastDecodeScheduleContract violation"
                        (.@ self schedule-id) (.@ self sram-bytes)))
               self)
  .describe: (lambda ()
               (list (.@ self schedule-id)
                     (.@ self .rows-per-tg)
                     (.@ self .tg-threads)
                     (.@ self sram-bytes))))

(.def (Sub8ZeroSramSchedule. @ FastDecodeSchedule.)
  schedule-id: 'sub8-zero-sram
  rows-per-sg: 4 sg-per-tg: 1 threads-per-row: 8 sram-bytes: 0)

(.def (Coalesced1Sg2RowSchedule. @ FastDecodeSchedule.)
  schedule-id: 'coalesced-1sg2r-uint4
  rows-per-sg: 2 sg-per-tg: 4 threads-per-row: 32 sram-bytes: 0)

;; Kernel-local checked prototype class builder (avoids reverse-importing `profiles/`).
(def (%make-checked-tile-class proto contract (label 'c4-tile-contract))
  (.cc Type.
       sexp: label
       proto: proto
       .element?: (lambda (x) (element? contract x))
       .validate: (lambda (x)
                    (if (element? contract x)
                      x
                      (error "Construction-time C4-Tile contract violation"
                             label (if (and (object? contract) (.has? contract identity))
                                     (.@ contract identity)
                                     contract))))))

(def FastDecodeScheduleClass
  (%make-checked-tile-class FastDecodeSchedule. FastDecodeScheduleContract 'FastDecodeScheduleClass))

(.def (FastDecodeCodec. self [])
  dtype: 'q4_0
  msl-tag: 'q4_0
  block-elems: 32
  vec-bits: 128
  uses-scale?: #t
  default-schedule: Coalesced1Sg2RowSchedule.
  .schedule: (lambda () (.@ self default-schedule))
  .spec:     (lambda ()
               (list (.@ self dtype) (.@ self msl-tag)
                     (.@ self block-elems) (.@ self vec-bits))))

(.def (Q40CoalescedUint4Codec. @ FastDecodeCodec.)
  dtype: 'q4_0 msl-tag: 'q4_0 block-elems: 32 vec-bits: 128 uses-scale?: #t
  default-schedule: Coalesced1Sg2RowSchedule.)

(.def (Bf16FastCodec. @ FastDecodeCodec.)
  dtype: 'bf16 msl-tag: 'bf16 block-elems: 16 vec-bits: 128 uses-scale?: #f
  default-schedule: Sub8ZeroSramSchedule.)

(.def (Fp8E4m3FastCodec. @ FastDecodeCodec.)
  dtype: 'fp8_e4m3 msl-tag: 'fp8_e4m3 block-elems: 16 vec-bits: 128 uses-scale?: #t
  default-schedule: Sub8ZeroSramSchedule.)

(.def (Q80FastCodec. @ FastDecodeCodec.)
  dtype: 'q8_0 msl-tag: 'q8_0 block-elems: 32 vec-bits: 128 uses-scale?: #f
  default-schedule: Sub8ZeroSramSchedule.)

(.def (Q4KMFastCodec. @ FastDecodeCodec.)
  dtype: 'q4_k_m msl-tag: 'q4_k block-elems: 256 vec-bits: 128 uses-scale?: #f
  default-schedule: Sub8ZeroSramSchedule.)

(.def (Q6KFastCodec. @ FastDecodeCodec.)
  dtype: 'q6_k msl-tag: 'q6_k block-elems: 256 vec-bits: 128 uses-scale?: #f
  default-schedule: Sub8ZeroSramSchedule.)

(.def (Mxfp4FastCodec. @ FastDecodeCodec.)
  dtype: 'mxfp4 msl-tag: 'mxfp4 block-elems: 32 vec-bits: 128 uses-scale?: #f
  default-schedule: Sub8ZeroSramSchedule.)

(.def (Ptq1FastCodec. @ FastDecodeCodec.)
  dtype: 'ptq1_0 msl-tag: 'ptq1_0 block-elems: 128 vec-bits: 128 uses-scale?: #f
  default-schedule: Sub8ZeroSramSchedule.)

(.def (FastDecodeOp. self [])
  op-kind: 'gemv
  msl-prefix: "kont_msl_fast_gemv_")

(.def (FastGemvOp. @ FastDecodeOp.)
  op-kind: 'gemv msl-prefix: "kont_msl_fast_gemv_")
(.def (FastFusedSwiGLUOp. @ FastDecodeOp.)
  op-kind: 'fused-swiglu msl-prefix: "kont_msl_fast_fused_swiglu_")
(.def (FastFusedMultiProjOp. @ FastDecodeOp.)
  op-kind: 'fused-multi msl-prefix: "kont_msl_fast_fused_multi_")

;;; =========================================================================
;;; 3. CLOS Multi-Dispatch Synthesis with Fail-Closed `(qualifier around)`
;;; =========================================================================

(.defgeneric (fast-schedule-rows-per-tg sched) slot: .rows-per-tg)
(.defgeneric (fast-schedule-tg-threads sched)  slot: .tg-threads)
(.defgeneric synthesize-fast-decode-kernel (codec op schedule))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype FastDecodeCodec.))
                                           (op (prototype FastDecodeOp.))
                                           (schedule (prototype FastDecodeSchedule.)))
  qualifier: 'around
  (.call schedule .validate)
  (let ((k (call-next-method)))
    (unless (and (staged-msl-kernel? k)
                 (fx= (staged-msl-kernel-param1 k) 0)
                 (fx= (c-tree-static-sram-bytes (staged-msl-kernel->c-unit k)) 0))
      (error "C4-Tile FastDecode kernel violated 0-SRAM invariant"
             (.@ codec dtype) (.@ op op-kind) (staged-msl-kernel-param1 k)))
    k))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype Bf16FastCodec.))
                                           (op (prototype FastGemvOp.))
                                           (schedule (prototype Sub8ZeroSramSchedule.)))
  (stage-msl-fast-gemv-bf16))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype Bf16FastCodec.))
                                           (op (prototype FastFusedSwiGLUOp.))
                                           (schedule (prototype Sub8ZeroSramSchedule.)))
  (stage-msl-fast-fused-swiglu-bf16))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype Bf16FastCodec.))
                                           (op (prototype FastFusedMultiProjOp.))
                                           (schedule (prototype Sub8ZeroSramSchedule.)))
  (stage-msl-fast-fused-multi-bf16))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype FastDecodeCodec.))
                                           (op (prototype FastGemvOp.))
                                           (schedule (prototype FastDecodeSchedule.)))
  (stage-msl-fast-gemv (.@ codec msl-tag)))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype FastDecodeCodec.))
                                           (op (prototype FastFusedSwiGLUOp.))
                                           (schedule (prototype FastDecodeSchedule.)))
  (stage-msl-fast-fused-swiglu (.@ codec msl-tag)))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype FastDecodeCodec.))
                                           (op (prototype FastFusedMultiProjOp.))
                                           (schedule (prototype FastDecodeSchedule.)))
  (stage-msl-fast-fused-multi (.@ codec msl-tag)))

(def +all-fast-decode-codecs+
  (list Bf16FastCodec. Fp8E4m3FastCodec. Q80FastCodec. Q4KMFastCodec.
        Q6KFastCodec. Mxfp4FastCodec. Ptq1FastCodec. Q40CoalescedUint4Codec.))

(def +all-fast-decode-ops+
  (list FastGemvOp. FastFusedSwiGLUOp. FastFusedMultiProjOp.))

;;; Fail-closed build-time C4-Tile contract certification (`CertifyingTileAlgebra.lean`).
(def (c4-tile-certify-contracts!) => :boolean
  (.call C4TileAmx8BankSwizzle. .validate)
  (.call C4TileCuda32BankSwizzle. .validate)
  (.call StratumTileDoubleBufSpec. .validate)
  ;; Verify XOR swizzle involution, zero-pad dominance, Split-SoA alignment,
  ;; structural RedTree divergence rejection, and S>=2 overlap enforcement:
  (unless (and (fx= (c4-tile-xor-swizzle-col 8 5 (c4-tile-xor-swizzle-col 8 5 3)) 3)
               (fx= (c4-tile-xor-swizzle-col 32 19 (c4-tile-xor-swizzle-col 32 19 7)) 7)
               (fx< (c4-tile-swizzled-sram-bytes 64 64 2)
                    (c4-tile-padded-sram-bytes 64 64 8 2))
               (c4-tile-split-soa-uint4-aligned? 0 64)
               (not (c4-tile-split-soa-uint4-aligned? 18 64))
               (not (c4-tile-split-soa-uint4-aligned? 0 48))
               (not (c4-tile-structurally-audit-0ulp?
                      (c4-tile-redtree-left-fold 0 '(1 2 3))
                      (c4-tile-redtree-balanced '(0 1 2 3))))
               (c4-tile-pipeline-contract-ok? 2 #t 4 4 4)
               (not (c4-tile-pipeline-contract-ok? 1 #t 4 4 4))
               (not (c4-tile-pipeline-contract-ok? 2 #t 4 3 4)))
    (error "C4-Tile build-time certifying self-check failed"))
  #t)

;;; Fail-closed build-time C4-Tile suite certification gate:
;;; Verifies `c4-tile-certify-contracts!` plus every `staged-msl-kernel` in
;;; `kernels` against:
;;;   1. C9b Apple Silicon static threadgroup SRAM ceiling (`<= max-sram-bytes`)
;;;      computed directly on the canonical `compiler/abi/c/tree` CST.
;;;   2. Audit0ULP custody compliance (`staged-msl-kernel-promotable? == #t`).
(def (c4-tile-certify-kernel-suite! (suite-label : :string)
                                    (kernels : :list)
                                    (max-sram-bytes : :fixnum := 16384))
  => :boolean
  (c4-tile-certify-contracts!)
  (when (or (null? kernels) (fx< max-sram-bytes 0))
    (error "C4-Tile suite certification invalid input" suite-label max-sram-bytes))
  (for-each
    (lambda (k)
      (unless (staged-msl-kernel? k)
        (error "C4-Tile suite certification expected staged-msl-kernel" suite-label k))
      (let* ((fn-name (staged-msl-kernel-fn-name k))
             (sram    (c-tree-static-sram-bytes (staged-msl-kernel->c-unit k))))
        (unless (fx<= sram max-sram-bytes)
          (error "C4-Tile kernel violated static TG SRAM ceiling (C9b 2-TG cliff)"
                 suite-label fn-name sram max-sram-bytes))
        (unless (staged-msl-kernel-promotable? k)
          (error "C4-Tile kernel failed Audit0ULP promotable custody gate"
                 suite-label fn-name))))
    kernels)
  #t)

;;; Single-source build-time emitter for `shaders_decode_fast.gen.h`:
;;; Cross-checks every codec prototype against `+dtype-capability-specs+`, runs
;;; `c4-tile-certify-contracts!`, and synthesizes all 24 `(kernel . msl-name)`
;;; pairs through the `(qualifier around)` 0-SRAM CST guard.
(def (c4-tile-emit-decode-fast-kernels) => :list
  (c4-tile-certify-contracts!)
  (unless (= (length +all-fast-decode-codecs+) (length +dtype-capability-specs+))
    (error "C4-Tile FastDecode codec count diverges from +dtype-capability-specs+"))
  (let ((acc '()))
    (for-each
      (lambda (codec spec-row)
        (let* ((sched   (.call codec .schedule))
               (exp-rpt (if (eq? (list-ref spec-row 6) 'coalesced-1sg2r) 8 4))
               (exp-tgx (if (eq? (list-ref spec-row 6) 'coalesced-1sg2r) 128 32))
               (tag-str (symbol->string (.@ codec msl-tag))))
          (unless (and (eq? (.@ codec dtype) (list-ref spec-row 1))
                       (= (fast-schedule-rows-per-tg sched) exp-rpt)
                       (= (fast-schedule-tg-threads sched) exp-tgx))
            (error "C4-Tile FastDecodeSchedule diverges from +dtype-capability-specs+"
                   (.@ codec dtype) (fast-schedule-rows-per-tg sched) exp-rpt))
          (for-each
            (lambda (op)
              (let ((k    (synthesize-fast-decode-kernel codec op sched))
                    (name (string-append (.@ op msl-prefix) tag-str)))
                (set! acc (cons (cons k name) acc))))
            +all-fast-decode-ops+)))
      +all-fast-decode-codecs+
      +dtype-capability-specs+)
    (reverse acc)))

(def (verify-fast-decode-matrix-schedules!)
  (length (c4-tile-emit-decode-fast-kernels)))
