;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Open C4 Prototype Algebra for Cross-Backend GPU Tile Staging
;;; (`kernel/tile-pipeline/tile-prototypes.ss`):
;;;
;;; Demonstrates algebraic compounding of Prototype-Oriented Objects (`:clan/poo/object`)
;;; with Kontinuum's homoiconic S-expr MSL staging compiler (`tile-algebra.ss`):
;;;   - Adding 1 new Dequant prototype (5 lines of `.def`) immediately unlocks
;;;     all `AccumProto x EpilogueProto` fused Apple Silicon MSL kernels.
;;;   - Adding 1 new Epilogue prototype immediately unlocks all `Dequant x Accum`
;;;     quantized matmul kernels — turning `O(D * A * E)` shader maintenance into
;;;     `O(D + A + E)` with static 32 KiB TG SRAM & Audit0ULP AST proofs.

(import (only-in :clan/poo/object .def .@ .cc .o object?)
        (only-in :clan/poo/type define-type Type. Symbol List element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        "./msl-staging.ss"
        "./cross-backend-ast.ss"
        "./ptq1-amx-ast.ss"
        "./tile-algebra.ss"
        :tao3k/kontinuum/profiles/inference-profiles/runtime-core
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia)

(export SiliconTargetContract
        DequantProto.
        Q4_0DequantProto.
        Q8_0DequantProto.
        F16DequantProto.
        BF16DequantProto.
        MXFP4DequantProto.
        Q2tDequantProto.
        Ptq1DequantProto.
        AccumProto.
        Amx8x64AccumProto.
        Amx8x32AccumProto.
        Amx16x32AccumProto.
        Amx24x32AccumProto.
        Amx16x64AccumProto.
        TgLutBm4AccumProto.
        TgLutBm8AccumProto.
        CudaSmemBm8AccumProto.
        EpilogueProto.
        IdentityEpilogueProto.
        SiLUEpilogueProto.
        ResidualAddEpilogueProto.
        ScaleBiasEpilogueProto.
        FusedSwiGLUEpilogueProto.
        FusedSwiGLUUpBiasEpilogueProto.
        SiliconTargetProto.
        AppleM2ProTargetProto.
        AppleM3M4TargetProto.
        CudaSm89TargetProto.
        CudaSm90TargetProto.
        validate-msl-tile
        compose-msl-tile
        compose-ptq1-amx-tile
        select-target-dispatch-rule
        stage-target-27b-suite)

(define-type (KernelRuleListType @ Type.)
  .element?: (lambda (xs) (and (list? xs) (andmap kernel-dispatch-rule? xs))))

(define-type (PositiveSramConstraint @ Type.)
  .element?: (lambda (v) (and (object? v) (> (.@ v max-tg-sram-bytes) 0))))

;; Strict Contract-First POO contract shared across Apple Silicon & NVIDIA CUDA targets.
(def SiliconTargetContract
  (.cc ObjectContract.
       identity: 'kontinuum.silicon-target
       extra-fields: 'delegate
       constraints: (list PositiveSramConstraint)
       responsibilities:
       (.o axis: Symbol
           target-id: Symbol
           max-tg-sram-bytes: Integer
           dispatch-rules: KernelRuleListType)))

;;; =========================================================================
;;; Open 4-Axis POO Prototype Hierarchies (C4 Linearization)
;;; =========================================================================

(.def DequantProto.
  axis: 'dequant
  dtype-id: 'q4_0
  audit-0ulp?: #t)

(.def (Q4_0DequantProto.  @ DequantProto.) dtype-id: 'q4_0)
(.def (Q8_0DequantProto.  @ DequantProto.) dtype-id: 'q8_0)
(.def (F16DequantProto.   @ DequantProto.) dtype-id: 'f16)
(.def (BF16DequantProto.  @ DequantProto.) dtype-id: 'bf16)
(.def (MXFP4DequantProto. @ DequantProto.) dtype-id: 'mxfp4)
(.def (Q2tDequantProto.   @ DequantProto.) dtype-id: 'q2t)
(.def (Ptq1DequantProto.  @ DequantProto.)
  dtype-id: 'ptq1_0
  helpers-cst: +ptq1-tglut-helpers-cst+
  init-lut-fn: emit-ptq1-tglut-init-cst
  unpack-row-fn: emit-ptq1-tglut-unpack-cst)

(.def AccumProto.
  axis: 'accum
  accum-id: 'amx-8x64
  tile-m: 8
  tile-n: 64
  mt-tiles: 1
  audit-0ulp?: #t)

(.def (Amx8x64AccumProto.  @ AccumProto.) accum-id: 'amx-8x64  tile-m: 8  tile-n: 64 mt-tiles: 1)
(.def (Amx8x32AccumProto.  @ AccumProto.) accum-id: 'amx-8x32  tile-m: 8  tile-n: 32 mt-tiles: 1)
(.def (Amx16x32AccumProto. @ AccumProto.) accum-id: 'amx-16x32 tile-m: 16 tile-n: 32 mt-tiles: 2 audit-0ulp?: #f)
(.def (Amx24x32AccumProto. @ AccumProto.) accum-id: 'amx-24x32 tile-m: 24 tile-n: 32 mt-tiles: 3 audit-0ulp?: #f)
(.def (Amx16x64AccumProto. @ AccumProto.) accum-id: 'amx-16x64 tile-m: 16 tile-n: 64 mt-tiles: 2)
(.def (TgLutBm4AccumProto.    @ AccumProto.) accum-id: 'tglut-bm4 tile-m: 4 tile-n: 16 mt-tiles: 1)
(.def (TgLutBm8AccumProto.    @ AccumProto.) accum-id: 'tglut-bm8 tile-m: 8 tile-n: 8  mt-tiles: 1)
(.def (CudaSmemBm8AccumProto. @ AccumProto.) accum-id: 'cuda-smem-bm8 tile-m: 8 tile-n: 8 mt-tiles: 1)

(.def EpilogueProto.
  axis: 'epilogue
  epilogue-id: 'identity
  dual-weight?: #f
  audit-0ulp?: #t
  epilogue-fn: emit-amx-identity-epilogue-cst)

(.def (IdentityEpilogueProto.    @ EpilogueProto.)
  epilogue-id: 'identity
  dual-weight?: #f
  epilogue-fn: emit-amx-identity-epilogue-cst)
(.def (SiLUEpilogueProto.        @ EpilogueProto.) epilogue-id: 'silu)
(.def (ResidualAddEpilogueProto. @ EpilogueProto.) epilogue-id: 'residual-add)
(.def (ScaleBiasEpilogueProto.   @ EpilogueProto.) epilogue-id: 'scale-bias)
(.def (FusedSwiGLUEpilogueProto. @ EpilogueProto.)
  epilogue-id: 'fused-swiglu
  dual-weight?: #t
  epilogue-fn: emit-amx-swiglu-upbias-epilogue-cst)
(.def (FusedSwiGLUUpBiasEpilogueProto. @ EpilogueProto.)
  epilogue-id: 'fused-swiglu-upbias
  dual-weight?: #t
  audit-0ulp?: #f
  epilogue-fn: emit-amx-swiglu-upbias-epilogue-cst)

(.def SiliconTargetProto.
  axis: 'target
  target-id: 'apple8-m2pro
  max-tg-sram-bytes: +apple-max-tg-sram-bytes+
  dispatch-rules: +apple8-m2pro-q2t-rules+)

(.def (AppleM2ProTargetProto. @ SiliconTargetProto.)
  target-id: 'apple8-m2pro
  dispatch-rules: +apple8-m2pro-q2t-rules+)

(.def (AppleM3M4TargetProto. @ SiliconTargetProto.)
  target-id: 'apple9-m3m4
  dispatch-rules: +apple8-m2pro-q2t-rules+)

(.def (CudaSm89TargetProto. @ SiliconTargetProto.)
  target-id: 'cuda-sm89
  max-tg-sram-bytes: 49152
  dispatch-rules: +cuda-sm89-q2t-rules+)

(.def (CudaSm90TargetProto. @ SiliconTargetProto.)
  target-id: 'cuda-sm90
  max-tg-sram-bytes: 49152
  dispatch-rules: +cuda-sm90-h100-rules+)

;;; =========================================================================
;;; POO -> Homoiconic S-Expr MSL Tile Composition Entrypoints
;;; =========================================================================

(def (validate-msl-tile deq-proto acc-proto epi-proto tgt-proto
                        dim: (dim : :fixnum := 512)
                        require-0ulp?: (req0 : :boolean := #t))
  => tile-validation
  (let* ((d-id (.@ deq-proto dtype-id))
         (a-id (.@ acc-proto accum-id))
         (e-id (.@ epi-proto epilogue-id))
         (t-id (.@ tgt-proto target-id))
         (p-0ulp (and (.@ deq-proto audit-0ulp?)
                      (.@ acc-proto audit-0ulp?)
                      (.@ epi-proto audit-0ulp?))))
    (if (and req0 (not p-0ulp))
      (make-tile-validation #f 'audit-0ulp-custody-violation 0
                            "Prototype declares audit-0ulp?: #f under require-0ulp?: #t")
      (validate-tile-composition
        (lookup-tile-dequant d-id)
        (lookup-tile-accum a-id)
        (lookup-tile-epilogue e-id)
        (lookup-tile-target t-id)
        dim req0))))

(def (compose-msl-tile deq-proto acc-proto epi-proto tgt-proto
                       dim: (dim : :fixnum := 512)
                       require-0ulp?: (req0 : :boolean := #t))
  => staged-msl-kernel
  (let ((v (validate-msl-tile deq-proto acc-proto epi-proto tgt-proto
                              dim: dim require-0ulp?: req0)))
    (unless (tile-validation-ok? v)
      (error "MSL tile composition rejected"
             (tile-validation-reason v) (tile-validation-detail v)))
    (compose-msl-tile-kernel
      (.@ deq-proto dtype-id)
      (.@ acc-proto accum-id)
      (.@ epi-proto epilogue-id)
      (.@ tgt-proto target-id)
      dim req0)))

;;; Compose Raw PTQ1_0 Direct-A `(8*MT)x32` AMX GEMM & Fused SwiGLU (+ UpBias)
;;; 100% dynamically via POO slots (ZERO `case` dispatch on tile/epilogue IDs!).
(def (compose-ptq1-amx-tile deq-proto acc-proto epi-proto tgt-proto
                            dim: (dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (element? SiliconTargetContract tgt-proto)
    (error "Target prototype violated SiliconTargetContract"
           (diagnose SiliconTargetContract tgt-proto)))
  (let* ((mt     (.@ acc-proto mt-tiles))
         (tm     (.@ acc-proto tile-m))
         (tn     (.@ acc-proto tile-n))
         (dual?  (.@ epi-proto dual-weight?))
         (budget (.@ tgt-proto max-tg-sram-bytes))
         (op-str (string-append "ptq1_amx_" (if dual? "swiglu_" "gemm_")
                                (number->string tm) "x" (number->string tn)))
         (fn-str (string-append "kont_ast_ptq1_amx_" (if dual? "fused_swiglu_" "")
                                (number->string tm) "x" (number->string tn)
                                "_tglut_dirA_k" (number->string dim)))
         (gk     (synthesize-ptq1-amx-mx32-kernel
                   mt dim dual?
                   (.@ deq-proto helpers-cst)
                   (.@ deq-proto init-lut-fn)
                   (.@ deq-proto unpack-row-fn)
                   (.@ epi-proto epilogue-fn)
                   op-str fn-str budget)))
    (using (g gk :- staged-gpu-kernel)
      (make-staged-msl-kernel
        g.op g.fn-name g.dim g.sram-bytes
        g.digest-hex
        (string-append g.fn-name "-" g.digest-hex)
        g.source '(typed-gpu-ast) #t))))

;;; Query the target prototype's declarative `dispatch-rules:` under SRAM & Audit0ULP custody.
(def (select-target-dispatch-rule tgt-proto
                                  (op : :symbol) (dtype : :symbol)
                                  (regime : :symbol) (b : :fixnum) (n : :fixnum)
                                  require-0ulp?: (req0 : :boolean := #t))
  => kernel-dispatch-rule
  (unless (element? SiliconTargetContract tgt-proto)
    (error "Target prototype violated SiliconTargetContract" (diagnose SiliconTargetContract tgt-proto)))
  (select-kernel-dispatch-rule
    (.@ tgt-proto dispatch-rules)
    op dtype regime b n
    (.@ tgt-proto max-tg-sram-bytes)
    req0))

;;; Synthesize the 5-kernel 27B cross-backend suite (Apple Metal MSL or NVIDIA CUDA C++)
;;; directly from any `SiliconTargetContract`-conforming target config, verifying
;;; each typed AST's derived SRAM bytes against the target's `max-tg-sram-bytes` ceiling.
(def (stage-target-27b-suite tgt-proto
                             hidden-dim: (h : :fixnum := 5120)
                             head-dim: (d : :fixnum := 256)
                             bm: (bm : :fixnum := 8))
  => :list
  (unless (element? SiliconTargetContract tgt-proto)
    (error "Target prototype violated SiliconTargetContract" (diagnose SiliconTargetContract tgt-proto)))
  (let ((budget (.@ tgt-proto max-tg-sram-bytes))
        (suite  (stage-gpu-27b-suite (.@ tgt-proto target-id) h d bm)))
    (for-each
      (lambda (k)
        (when (fx> (staged-gpu-kernel-sram-bytes k) budget)
          (error "Staged typed AST exceeded SiliconTargetContract SRAM ceiling"
                 (.@ tgt-proto target-id) (staged-gpu-kernel-fn-name k)
                 (staged-gpu-kernel-sram-bytes k) budget)))
      suite)
    suite))
