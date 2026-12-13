;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Contract-First POO & CLOS-MOP GPU Kernel Protocol (`kernel/tile-pipeline/features/msl-staging/kernels.ss`):
;;;   Pure declarative POO prototypes, strict `:clan/poo/types/object-contract`
;;;   contracts (ZERO `Any` types, ZERO closure slots), lazy fixed-point slot
;;;   inheritance, and open `:clan/poo/mop` single- & multi-dispatch generics:
;;;     - Multi-dispatch on `(DequantProto., AccumProto., EpilogueProto.)`:
;;;         `tile-kernel-op-key`, `tile-kernel-fn-prefix`, `emit-tile-kernel`
;;;         (with `:before` 3-axis contract guard).
;;;     - Single-dispatch on `GpuKernel.` ancestry:
;;;         `validate-gpu-kernel!`, `lower-gpu-kernel->spec`, and
;;;         `synthesize-gpu-kernel` (with `:around` contract + SRAM ceiling guard).
;;;
;;;   Heavy GPU-DSL / MSL / CUDA codegen `.defmethod` implementations live in
;;;   `kernel/tile-pipeline/features/shader-bundles/kernel-synthesis.ss`, keeping this leaf module
;;;   featherweight so `profiles/platforms/objects.ss` imports it directly via
;;;   Gerbil's module system with zero `gpu-dsl` expansion overhead.

(import (only-in :clan/poo/object .def .def/ctx .@ .cc .o object?)
        (only-in :clan/poo/type define-type Type. Record Symbol String Bool element?)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export DequantAxisContract
        AccumAxisContract
        EpilogueAxisContract
        GpuKernelContract
        def-gpu-kernel
        ;; 3-Axis Tile Prototypes
        DequantProto.
        Q4_0DequantProto.
        Q8_0DequantProto.
        F16DequantProto.
        BF16DequantProto.
        MXFP4DequantProto.
        Q2tDequantProto.
        Ptq1DequantProto.
        Ptq1ClutDequantProto.
        AccumProto.
        AmxClutAccumProto.
        Amx8x64AccumProto.
        Amx8x32AccumProto.
        Amx16x32AccumProto.
        Amx24x32AccumProto.
        Amx16x64AccumProto.
        Amx8x64ClutAccumProto.
        Amx16x32ClutAccumProto.
        Amx32x32ClutAccumProto.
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
        ;; Open CLOS-MOP Generics (+ `$clos-generic` bindings for cross-module `.defmethod`)
        tile-kernel-op-key tile-kernel-op-key$clos-generic
        tile-kernel-fn-prefix tile-kernel-fn-prefix$clos-generic
        emit-tile-kernel emit-tile-kernel$clos-generic
        validate-gpu-kernel! validate-gpu-kernel!$clos-generic
        lower-gpu-kernel->spec lower-gpu-kernel->spec$clos-generic
        synthesize-gpu-kernel synthesize-gpu-kernel$clos-generic
        compose-tile-kernel
        ;; Kernel Prototype Hierarchy & C4 Mixins
        GpuKernel.
        TileComposedKernel.
        AssembledGpuKernel.
        Ptq1TgLutMixin.
        SingleWeightMixin.
        DualWeightSwiGLUMixin.
        SimdLaneMixin.
        AmxWarpMixin.
        Ptq1SimdBmKernel.
        Ptq1SimdBmGemmKernel.
        Ptq1SimdBmSwiGLUKernel.
        Ptq1Amx64Kernel.
        DirectMslKernel.
        CrossBackendGpuKernel.
        Ptq1AmxKernel.
        Ptq1AmxSwiGLU.
        Ptq1ClutAmxKernel.
        Ptq1ClutSwiGLU.
        Ptq1B1Nr4Kernel.
        SsmGqa0UlpKernel.
        ;; Concrete Kernels (24 promoted POO kernels)
        Ptq1Amx8x32Gemm.
        Ptq1Amx16x32Gemm.
        Ptq1Amx24x32Gemm.
        Ptq1Amx8x32SwiGLU.
        Ptq1Amx16x32SwiGLU.
        Ptq1Amx24x32SwiGLU.
        Ptq1Amx8x64ClutGemm.
        Ptq1Amx16x32ClutGemm.
        Ptq1Amx32x32ClutGemm.
        Ptq1Amx16x32ClutSwiGLU.
        Ptq1Amx32x32ClutSwiGLU.
        Ptq1B1GemvNr4.
        Ptq1B1SwiGLUNr4.
        Ptq1B1MultiNr4.
        Ptq1FastGemmBm4Nr4.
        Ptq1FastGemmBm8Nr2.
        Ptq1FastSwiGLUBm4Nr2.
        Ptq1FastSwiGLUBm8Nr1.
        Ptq1Amx64x32SwiGLU.
        Ptq1Amx64x64Gemm.
        SsmF32AbBm8.
        SsmConv1dD4Par.
        Qwen35SplitQg.
        Qwen35SigmoidGate.
        Qwen35GdnVPerm.
        +ptq1-amx-kernels+
        +ptq1-s18-roofline-kernels+
        +ptq1-x3-fast-kernels+
        +ssm-gqa-kernels+
        +all-gpu-kernels+)

;;; =========================================================================
;;; 1. Pure Helpers & Strict `ObjectContract.` Definitions (ZERO `Any`)
;;; =========================================================================

(def (%sym->c-ident (sym : :symbol)) => :string
  (list->string
    (map (lambda (ch) (if (char=? ch #\-) #\_ ch))
         (string->list (symbol->string sym)))))

(def (%tile-dims-tag acc) => :string
  (string-append (number->string (.@ acc tile-m)) "x"
                 (number->string (.@ acc tile-n))))

(define-type (DequantAxisValidConstraint @ Type.)
  .element?: (lambda (v) (and (object? v) (eq? (.@ v axis) 'dequant))))

(define-type (PositiveTileConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (> (.@ v mt-tiles) 0)
                    (> (.@ v tile-m) 0)
                    (> (.@ v tile-n) 0))))

(define-type (EpilogueAxisValidConstraint @ Type.)
  .element?: (lambda (v) (and (object? v) (eq? (.@ v axis) 'epilogue))))

(define-type (KernelGeometryConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (>= (.@ v min-dim) 0)
                    (> (.@ v dim-align) 0)
                    (> (.@ v default-bm) 0)
                    (> (.@ v max-sram-bytes) 0))))

(define-type DequantAxisRecord
  (.cc (Record axis: [Symbol]
               dtype-id: [Symbol]
               audit-0ulp?: [Bool])
       identity: 'kontinuum.tile-axis.dequant.record))

(define-type (DequantAxisContract @ Type.)
  identity: 'kontinuum.tile-axis.dequant
  .element?: (lambda (v)
               (and (element? DequantAxisRecord v)
                    (element? DequantAxisValidConstraint v))))

(define-type AccumAxisRecord
  (.cc (Record axis: [Symbol]
               accum-id: [Symbol]
               tile-m: [Integer]
               tile-n: [Integer]
               mt-tiles: [Integer]
               audit-0ulp?: [Bool])
       identity: 'kontinuum.tile-axis.accum.record))

(define-type (AccumAxisContract @ Type.)
  identity: 'kontinuum.tile-axis.accum
  .element?: (lambda (v)
               (and (element? AccumAxisRecord v)
                    (element? PositiveTileConstraint v))))

(define-type EpilogueAxisRecord
  (.cc (Record axis: [Symbol]
               epilogue-id: [Symbol]
               dual-weight?: [Bool]
               audit-0ulp?: [Bool])
       identity: 'kontinuum.tile-axis.epilogue.record))

(define-type (EpilogueAxisContract @ Type.)
  identity: 'kontinuum.tile-axis.epilogue
  .element?: (lambda (v)
               (and (element? EpilogueAxisRecord v)
                    (element? EpilogueAxisValidConstraint v))))

(define-type GpuKernelRecord
  (.cc (Record op-key: [Symbol]
               eval-op: [String]
               dim-role: [Symbol]
               min-dim: [Integer]
               dim-align: [Integer]
               default-bm: [Integer]
               require-0ulp?: [Bool]
               promotable?: [Bool]
               max-sram-bytes: [Integer])
       identity: 'kontinuum.gpu-kernel.record))

(define-type (GpuKernelContract @ Type.)
  identity: 'kontinuum.gpu-kernel
  .element?: (lambda (v)
               (and (element? GpuKernelRecord v)
                    (element? KernelGeometryConstraint v))))

(defsyntax (def-gpu-kernel stx)
  (syntax-case stx (@)
    ((_ name (@ base ...) body ...)
     (with-syntax ((ctx stx))
       #'(.def/ctx ctx (name @ [base ...]) body ...)))
    ((_ name body ...)
     (with-syntax ((ctx stx))
       #'(.def/ctx ctx name body ...)))))

;;; =========================================================================
;;; 2. Open 3-Axis Tile POO Prototypes (Dequant x Accum x Epilogue)
;;; =========================================================================

(.def DequantProto.
  axis: 'dequant
  dtype-id: 'q4_0
  audit-0ulp?: #t)

(.def (Q4_0DequantProto.     @ DequantProto.) dtype-id: 'q4_0)
(.def (Q8_0DequantProto.     @ DequantProto.) dtype-id: 'q8_0)
(.def (F16DequantProto.      @ DequantProto.) dtype-id: 'f16)
(.def (BF16DequantProto.     @ DequantProto.) dtype-id: 'bf16)
(.def (MXFP4DequantProto.    @ DequantProto.) dtype-id: 'mxfp4)
(.def (Q2tDequantProto.      @ DequantProto.) dtype-id: 'q2t)
(.def (Ptq1DequantProto.     @ DequantProto.) dtype-id: 'ptq1_0)
(.def (Ptq1ClutDequantProto. @ DequantProto.) dtype-id: 'ptq1_0 audit-0ulp?: #f)

(.def AccumProto.
  axis: 'accum
  accum-id: 'amx-8x64
  tile-m: 8 tile-n: 64 mt-tiles: 1
  audit-0ulp?: #t)

(.def (AmxClutAccumProto.      @ AccumProto.)       audit-0ulp?: #f)
(.def (Amx8x64AccumProto.      @ AccumProto.)       accum-id: 'amx-8x64       tile-m: 8  tile-n: 64 mt-tiles: 1)
(.def (Amx8x32AccumProto.      @ AccumProto.)       accum-id: 'amx-8x32       tile-m: 8  tile-n: 32 mt-tiles: 1)
(.def (Amx16x32AccumProto.     @ AccumProto.)       accum-id: 'amx-16x32      tile-m: 16 tile-n: 32 mt-tiles: 2 audit-0ulp?: #f)
(.def (Amx24x32AccumProto.     @ AccumProto.)       accum-id: 'amx-24x32      tile-m: 24 tile-n: 32 mt-tiles: 3 audit-0ulp?: #f)
(.def (Amx16x64AccumProto.     @ AccumProto.)       accum-id: 'amx-16x64      tile-m: 16 tile-n: 64 mt-tiles: 2)
(.def (Amx8x64ClutAccumProto.  @ AmxClutAccumProto.) accum-id: 'amx-8x64-clut  tile-m: 8  tile-n: 64 mt-tiles: 1)
(.def (Amx16x32ClutAccumProto. @ AmxClutAccumProto.) accum-id: 'amx-16x32-clut tile-m: 16 tile-n: 32 mt-tiles: 2)
(.def (Amx32x32ClutAccumProto. @ AmxClutAccumProto.) accum-id: 'amx-32x32-clut tile-m: 32 tile-n: 32 mt-tiles: 4)
(.def (TgLutBm4AccumProto.     @ AccumProto.)       accum-id: 'tglut-bm4      tile-m: 4  tile-n: 16 mt-tiles: 1)
(.def (TgLutBm8AccumProto.     @ AccumProto.)       accum-id: 'tglut-bm8      tile-m: 8  tile-n: 8  mt-tiles: 1)
(.def (CudaSmemBm8AccumProto.  @ AccumProto.)       accum-id: 'cuda-smem-bm8  tile-m: 8  tile-n: 8  mt-tiles: 1)

(.def EpilogueProto.
  axis: 'epilogue
  epilogue-id: 'identity
  dual-weight?: #f
  audit-0ulp?: #t)

(.def (IdentityEpilogueProto.          @ EpilogueProto.)          epilogue-id: 'identity)
(.def (SiLUEpilogueProto.              @ EpilogueProto.)          epilogue-id: 'silu)
(.def (ResidualAddEpilogueProto.       @ EpilogueProto.)          epilogue-id: 'residual-add)
(.def (ScaleBiasEpilogueProto.         @ EpilogueProto.)          epilogue-id: 'scale-bias)
(.def (FusedSwiGLUEpilogueProto.       @ EpilogueProto.)          epilogue-id: 'fused-swiglu dual-weight?: #t)
(.def (FusedSwiGLUUpBiasEpilogueProto. @ FusedSwiGLUEpilogueProto.) epilogue-id: 'fused-swiglu-upbias audit-0ulp?: #f)

;;; =========================================================================
;;; 3. Open CLOS-MOP Multi-Dispatch on `(Dequant x Accum x Epilogue)`
;;; =========================================================================

(.defgeneric tile-kernel-op-key (deq acc epi))
(.defgeneric tile-kernel-fn-prefix (deq acc epi))
(.defgeneric emit-tile-kernel
  (deq acc epi target &key ((dim: dim)) ((op-str: op-str)) ((fn-prefix: fn-prefix))))

(.defmethod (tile-kernel-op-key
              (deq (prototype DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype EpilogueProto.)))
  (string->symbol
    (string-append (symbol->string (.@ deq dtype-id)) "-"
                   (symbol->string (.@ epi epilogue-id)) "-"
                   (%tile-dims-tag acc))))

(.defmethod (tile-kernel-op-key
              (deq (prototype Ptq1DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype IdentityEpilogueProto.)))
  (string->symbol (string-append "ptq1-amx-gemm-" (%tile-dims-tag acc))))

(.defmethod (tile-kernel-op-key
              (deq (prototype Ptq1DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype FusedSwiGLUEpilogueProto.)))
  (string->symbol (string-append "ptq1-amx-swiglu-" (%tile-dims-tag acc))))

(.defmethod (tile-kernel-op-key
              (deq (prototype Ptq1ClutDequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype IdentityEpilogueProto.)))
  (string->symbol (string-append "ptq1-amx-gemm-" (%tile-dims-tag acc) "-clut")))

(.defmethod (tile-kernel-op-key
              (deq (prototype Ptq1ClutDequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype FusedSwiGLUEpilogueProto.)))
  (string->symbol (string-append "ptq1-amx-swiglu-" (%tile-dims-tag acc) "-clut")))

(.defmethod (tile-kernel-fn-prefix
              (deq (prototype DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype EpilogueProto.)))
  "")

(.defmethod (tile-kernel-fn-prefix
              (deq (prototype Ptq1DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype IdentityEpilogueProto.)))
  (string-append "kont_ast_ptq1_amx_" (%tile-dims-tag acc) "_tglut_dirA"))

(.defmethod (tile-kernel-fn-prefix
              (deq (prototype Ptq1DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype FusedSwiGLUEpilogueProto.)))
  (string-append "kont_ast_ptq1_amx_fused_swiglu_" (%tile-dims-tag acc) "_tglut_dirA"))

;; :before contract guard runs automatically before EVERY emit-tile-kernel method
(.defmethod (emit-tile-kernel
              (deq (prototype DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype EpilogueProto.))
              _target &key ((dim: _dim) 5120) ((op-str: _op) "") ((fn-prefix: _pfx) ""))
  (qualifier (before))
  (unless (element? DequantAxisContract deq)
    (error "Dequant prototype violated DequantAxisContract" 'kontinuum.tile-axis.dequant))
  (unless (element? AccumAxisContract acc)
    (error "Accum prototype violated AccumAxisContract" 'kontinuum.tile-axis.accum))
  (unless (element? EpilogueAxisContract epi)
    (error "Epilogue prototype violated EpilogueAxisContract" 'kontinuum.tile-axis.epilogue)))

(def (compose-tile-kernel deq acc epi tgt
                          dim: (dim : :fixnum := 5120)
                          op-str: (op-str : :string := "")
                          fn-prefix: (fn-prefix : :string := ""))
  => staged-msl-kernel
  (emit-tile-kernel deq acc epi tgt dim: dim op-str: op-str fn-prefix: fn-prefix))

;;; =========================================================================
;;; 4. Kernel Prototype Hierarchy & Open CLOS-MOP Single-Dispatch
;;; =========================================================================

(def-gpu-kernel GpuKernel.
  op-key: 'unknown
  eval-op: (%sym->c-ident op-key)
  dim-role: 'hidden
  min-dim: 4
  dim-align: 4
  default-bm: 8
  require-0ulp?: #t
  promotable?: #t
  max-sram-bytes: 32768)

(def-gpu-kernel TileComposedKernel.
  (@ GpuKernel.)
  min-dim: 128
  dim-align: 128
  require-0ulp?: #f
  dequant-proto: Ptq1DequantProto.
  accum-proto: Amx8x32AccumProto.
  epilogue-proto: IdentityEpilogueProto.
  op-key: (tile-kernel-op-key dequant-proto accum-proto epilogue-proto)
  default-bm: (.@ accum-proto tile-m)
  fn-prefix: (tile-kernel-fn-prefix dequant-proto accum-proto epilogue-proto))

(def-gpu-kernel DirectMslKernel.       (@ GpuKernel.))
(def-gpu-kernel CrossBackendGpuKernel. (@ GpuKernel.))

;; ── C4 Mixins for Composable Method-Combination GPU Kernel Pipeline ──
(def-gpu-kernel AssembledGpuKernel. (@ GpuKernel.)
  min-dim: 128 dim-align: 128 require-0ulp?: #f threads-per-tg: 128 fn-prefix: "")

(def-gpu-kernel Ptq1TgLutMixin.        (@ AssembledGpuKernel.))
(def-gpu-kernel SingleWeightMixin.     (@ AssembledGpuKernel.) dual-weight?: #f)
(def-gpu-kernel DualWeightSwiGLUMixin. (@ AssembledGpuKernel.) dual-weight?: #t)
(def-gpu-kernel SimdLaneMixin.         (@ AssembledGpuKernel.))
(def-gpu-kernel AmxWarpMixin.          (@ AssembledGpuKernel.))

(def-gpu-kernel Ptq1SimdBmKernel. (@ Ptq1TgLutMixin.)
  default-bm: 4
  nr-rows: 4
  use-h2?: #t
  dual-weight?: #f
  op-key: (string->symbol
            (string-append "ptq1-" (if dual-weight? "swiglu" "gemm")
                           "-bm" (number->string default-bm)
                           "-tglut-nr" (number->string nr-rows)))
  fn-prefix: (string-append "kont_ast_ptq1_" (if dual-weight? "fused_swiglu" "gemm")
                            "_bm" (number->string default-bm)
                            "_tglut_4sg_nr" (number->string nr-rows)))

(def-gpu-kernel Ptq1SimdBmGemmKernel.   (@ SimdLaneMixin. SingleWeightMixin. Ptq1SimdBmKernel.))
(def-gpu-kernel Ptq1SimdBmSwiGLUKernel. (@ SimdLaneMixin. DualWeightSwiGLUMixin. Ptq1SimdBmKernel.))
(def-gpu-kernel Ptq1Amx64Kernel.        (@ Ptq1TgLutMixin.) default-bm: 64)

;; Open Single-Dispatch Generics on `GpuKernel.` Hierarchy
(.defgeneric validate-gpu-kernel! (kernel))
(.defgeneric lower-gpu-kernel->spec (kernel))
(.defgeneric synthesize-gpu-kernel (kernel target &key ((dim: dim)) ((bm: bm))))

(.defmethod (validate-gpu-kernel! (kernel (prototype GpuKernel.)))
  (unless (element? GpuKernelContract kernel)
    (error "GPU kernel violated GpuKernelContract" 'kontinuum.gpu-kernel))
  #t)

(.defmethod (lower-gpu-kernel->spec (kernel (prototype GpuKernel.)))
  (validate-gpu-kernel! kernel)
  (make-staged-kernel-spec
    (.@ kernel op-key)
    (.@ kernel dim-role)
    (.@ kernel min-dim)
    (.@ kernel dim-align)
    (.@ kernel default-bm)
    (.@ kernel require-0ulp?)
    (.@ kernel promotable?)))

;; :around guard validates contract & enforces SRAM budget across ALL kernel families
(.defmethod (synthesize-gpu-kernel
              (kernel (prototype GpuKernel.)) target &key ((dim: _dim) 5120) ((bm: _bm) 0))
  (qualifier (around))
  (validate-gpu-kernel! kernel)
  (let* ((sk     (call-next-method))
         (budget (fxmin (.@ kernel max-sram-bytes) (.@ target max-tg-sram-bytes))))
    (using (s sk :- staged-msl-kernel)
      (when (fx> s.param1 budget)
        (error "Synthesized GPU kernel exceeded SRAM ceiling"
               (.@ kernel op-key) s.fn-name s.param1 budget))
      s)))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype TileComposedKernel.)) target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (emit-tile-kernel
    (.@ kernel dequant-proto)
    (.@ kernel accum-proto)
    (.@ kernel epilogue-proto)
    target
    dim: dim
    op-str: (.@ kernel eval-op)
    fn-prefix: (.@ kernel fn-prefix)))

;;; =========================================================================
;;; 5. Concrete Declarative POO Kernels (1-Line C4 Inheritance Declarations)
;;; =========================================================================

;; ── Family A: Direct-A TG-LUT Raw PTQ1_0 (8/16/24)x32 AMX ──
(def-gpu-kernel Ptq1AmxKernel.  (@ TileComposedKernel.))
(def-gpu-kernel Ptq1AmxSwiGLU.  (@ Ptq1AmxKernel.) epilogue-proto: FusedSwiGLUUpBiasEpilogueProto.)

(def-gpu-kernel Ptq1Amx8x32Gemm.    (@ Ptq1AmxKernel.) accum-proto: Amx8x32AccumProto.)
(def-gpu-kernel Ptq1Amx16x32Gemm.   (@ Ptq1AmxKernel.) accum-proto: Amx16x32AccumProto.)
(def-gpu-kernel Ptq1Amx24x32Gemm.   (@ Ptq1AmxKernel.) accum-proto: Amx24x32AccumProto.)
(def-gpu-kernel Ptq1Amx8x32SwiGLU.  (@ Ptq1AmxSwiGLU.) accum-proto: Amx8x32AccumProto.)
(def-gpu-kernel Ptq1Amx16x32SwiGLU. (@ Ptq1AmxSwiGLU.) accum-proto: Amx16x32AccumProto.)
(def-gpu-kernel Ptq1Amx24x32SwiGLU. (@ Ptq1AmxSwiGLU.) accum-proto: Amx24x32AccumProto.)

;; ── Family B1: Stage XVIII-1 2x-Occupancy CLUT AMX Roofline ──
(def-gpu-kernel Ptq1ClutAmxKernel. (@ TileComposedKernel.) dequant-proto: Ptq1ClutDequantProto.)
(def-gpu-kernel Ptq1ClutSwiGLU.    (@ Ptq1ClutAmxKernel.)  epilogue-proto: FusedSwiGLUUpBiasEpilogueProto.)

(def-gpu-kernel Ptq1Amx8x64ClutGemm.   (@ Ptq1ClutAmxKernel.) accum-proto: Amx8x64ClutAccumProto.)
(def-gpu-kernel Ptq1Amx16x32ClutGemm.  (@ Ptq1ClutAmxKernel.) accum-proto: Amx16x32ClutAccumProto.)
(def-gpu-kernel Ptq1Amx32x32ClutGemm.  (@ Ptq1ClutAmxKernel.) accum-proto: Amx32x32ClutAccumProto.)
(def-gpu-kernel Ptq1Amx16x32ClutSwiGLU.(@ Ptq1ClutSwiGLU.)    accum-proto: Amx16x32ClutAccumProto.)
(def-gpu-kernel Ptq1Amx32x32ClutSwiGLU.(@ Ptq1ClutSwiGLU.)    accum-proto: Amx32x32ClutAccumProto.)

;; ── Family B2: Stage XVIII-1 B=1 NR=4 Roofline ──
(def-gpu-kernel Ptq1B1Nr4Kernel. (@ DirectMslKernel.)
  min-dim: 128 dim-align: 128 default-bm: 1 require-0ulp?: #f)

(def-gpu-kernel Ptq1B1GemvNr4.   (@ Ptq1B1Nr4Kernel.) op-key: 'ptq1-b1-gemv-nr4)
(def-gpu-kernel Ptq1B1SwiGLUNr4. (@ Ptq1B1Nr4Kernel.) op-key: 'ptq1-b1-swiglu-nr4)
(def-gpu-kernel Ptq1B1MultiNr4.  (@ Ptq1B1Nr4Kernel.) op-key: 'ptq1-b1-multi-nr4)

;; ── Family B3: Stage XX MOP-Pipeline Fast PTQ1_0 Pareto KDT (slots 109..114) ──
(def-gpu-kernel Ptq1FastGemmBm4Nr4.   (@ Ptq1SimdBmGemmKernel.)   default-bm: 4 nr-rows: 4 use-h2?: #t)
(def-gpu-kernel Ptq1FastGemmBm8Nr2.   (@ Ptq1SimdBmGemmKernel.)   default-bm: 8 nr-rows: 2 use-h2?: #f)
(def-gpu-kernel Ptq1FastSwiGLUBm4Nr2. (@ Ptq1SimdBmSwiGLUKernel.) default-bm: 4 nr-rows: 2 use-h2?: #t)
(def-gpu-kernel Ptq1FastSwiGLUBm8Nr1. (@ Ptq1SimdBmSwiGLUKernel.) default-bm: 8 nr-rows: 1 use-h2?: #f)
(def-gpu-kernel Ptq1Amx64x32SwiGLU.   (@ AmxWarpMixin. DualWeightSwiGLUMixin. Ptq1Amx64Kernel.)
  op-key: 'ptq1-amx-swiglu-64x32 fn-prefix: "kont_ast_ptq1_amx_fused_swiglu_64x32_tglut_dirA")
(def-gpu-kernel Ptq1Amx64x64Gemm.     (@ AmxWarpMixin. SingleWeightMixin. Ptq1Amx64Kernel.)
  op-key: 'ptq1-amx-gemm-64x64 threads-per-tg: 256 fn-prefix: "kont_ast_ptq1_amx_64x64_tglut_dirA")

;; ── Family C: Strict Audit0ULP Hybrid-SSM & Cross-Backend Qwen3.5 (Metal + CUDA) ──
(def-gpu-kernel SsmGqa0UlpKernel. (@ GpuKernel.) require-0ulp?: #t promotable?: #t)

(def-gpu-kernel SsmF32AbBm8.      (@ DirectMslKernel. SsmGqa0UlpKernel.) op-key: 'ssm-f32-ab-bm-0ulp)
(def-gpu-kernel SsmConv1dD4Par.   (@ DirectMslKernel. SsmGqa0UlpKernel.) op-key: 'ssm-conv1d-d4-par-0ulp default-bm: 4)

(def-gpu-kernel Qwen35SplitQg.    (@ CrossBackendGpuKernel. SsmGqa0UlpKernel.)
  op-key: 'qwen35-split-qg-0ulp dim-role: 'head min-dim: 32 dim-align: 32)
(def-gpu-kernel Qwen35SigmoidGate.(@ CrossBackendGpuKernel. SsmGqa0UlpKernel.) op-key: 'qwen35-sigmoid-gate-0ulp)
(def-gpu-kernel Qwen35GdnVPerm.   (@ CrossBackendGpuKernel. SsmGqa0UlpKernel.) op-key: 'qwen35-gdn-v-perm-0ulp)

(def +ptq1-amx-kernels+
  (list Ptq1Amx8x32Gemm. Ptq1Amx16x32Gemm. Ptq1Amx24x32Gemm.
        Ptq1Amx8x32SwiGLU. Ptq1Amx16x32SwiGLU. Ptq1Amx24x32SwiGLU.))

(def +ptq1-s18-roofline-kernels+
  (list Ptq1Amx16x32ClutGemm. Ptq1Amx32x32ClutGemm.
        Ptq1Amx16x32ClutSwiGLU. Ptq1Amx32x32ClutSwiGLU.
        Ptq1B1GemvNr4. Ptq1B1SwiGLUNr4. Ptq1B1MultiNr4.))

(def +ptq1-x3-fast-kernels+
  (list Ptq1FastGemmBm4Nr4. Ptq1FastGemmBm8Nr2.
        Ptq1FastSwiGLUBm4Nr2. Ptq1FastSwiGLUBm8Nr1.
        Ptq1Amx64x32SwiGLU. Ptq1Amx64x64Gemm.))

(def +ssm-gqa-kernels+
  (list SsmF32AbBm8. SsmConv1dD4Par.
        Qwen35SplitQg. Qwen35SigmoidGate. Qwen35GdnVPerm.))

(def +all-gpu-kernels+
  (append +ssm-gqa-kernels+ +ptq1-amx-kernels+
          +ptq1-s18-roofline-kernels+ +ptq1-x3-fast-kernels+))
