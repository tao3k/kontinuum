;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Composable Method-Combination GPU Kernel Pipeline (`kernel/tile-pipeline/features/shader-bundles/kernel-pipeline.ss`):
;;;   Unleashes the full ANSI CLOS-MOP architecture of `:clan/poo/mop` for
;;;   composable GPU kernel AST assembly — ZERO monolithic per-kernel functions,
;;;   ZERO `if/cond` kernel-family dispatch, ZERO manual `(append ...)` plumbing:
;;;     1. Custom Short Method Combination (`cst-append`):
;;;        Accumulates `kernel-includes`, `kernel-helpers`, and `kernel-params`
;;;        in C4 `most-specific-last` precedence order across orthogonal mixins.
;;;     2. Custom Long Method Combination (`gpu-kernel-pipeline`):
;;;        Assembles `emit-kernel-body` through 5 declarative compiler phases:
;;;          `around` -> `sram` (base->child) -> `prologue` (base->child)
;;;                   -> `kloop` (required) -> `epilogue` (required).
;;;     3. Protocol-Guarded `.defmethod-bundle`:
;;;        Packages composable kernel annotation extensions (`kernel-stage-tags`)
;;;        as first-class inspectable MOP bundles (`+gpu-pipeline-protocol+`).

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/mop
                 .defgeneric .defmethod .define-method-combination
                 .defmethod-bundle clos-generic-protocol
                 clos-compose-method-bundle clos-generic-binding-current)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-fast-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/kernels)

(export cst-append
        gpu-kernel-pipeline
        kernel-includes kernel-includes$clos-generic
        kernel-helpers kernel-helpers$clos-generic
        kernel-params kernel-params$clos-generic
        emit-kernel-body emit-kernel-body$clos-generic
        assemble-gpu-kernel
        +gpu-pipeline-protocol+
        kernel-stage-tags kernel-stage-tags$clos-generic
        ptq1-fast-tags-bundle
        activate-ptq1-fast-tags-bundle!)

;;; =========================================================================
;;; 1. Custom `:clan/poo/mop` Short & Long Method Combinations
;;; =========================================================================

(.define-method-combination cst-append
  (short append)
  (order most-specific-last)
  (documentation "Accumulate GPU CST declarations from base mixins to most-specific prototype"))

(.define-method-combination gpu-kernel-pipeline
  (long)
  ((around   (around))
   (sram     (sram)     (order 'most-specific-last))
   (prologue (prologue) (order 'most-specific-last))
   (kloop    (kloop)    (required #t))
   (epilogue (epilogue) (required #t)))
  (let ((assemble
          (lambda ()
            (append
              (apply append (map (lambda (m) (call-method m)) sram))
              (apply append (map (lambda (m) (call-method m)) prologue))
              (call-method (car kloop) (cdr kloop))
              (call-method (car epilogue) (cdr epilogue))))))
    (if (null? around)
      (assemble)
      (call-method (car around)
                   (append (cdr around) (list (make-method (assemble))))))))

;;; =========================================================================
;;; 2. Open `cst-append` Generics: Includes, Helpers & Kernel Parameters
;;; =========================================================================

(.defgeneric kernel-includes (kernel target)
  (method-combination cst-append))

(.defgeneric kernel-helpers (kernel target)
  (method-combination cst-append))

(.defgeneric kernel-params (kernel target)
  (method-combination cst-append))

;; Includes accumulated across C4 mixins (base Metal stdlib + AMX header if mixed in)
(.defmethod (kernel-includes (kernel (prototype AssembledGpuKernel.)) _target)
  (qualifier cst-append)
  (gpu-dsl-stmts #f (include <metal_stdlib>) (using metal)))

(.defmethod (kernel-includes (kernel (prototype AmxWarpMixin.)) _target)
  (qualifier cst-append)
  (gpu-dsl-stmts #f (include <metal_simdgroup_matrix>)))

;; Helpers accumulated across C4 mixins
(.defmethod (kernel-helpers (kernel (prototype Ptq1TgLutMixin.)) _target)
  (qualifier cst-append)
  (list +ptq1-x3-params-struct-cst+ (car +ptq1-tglut-helpers-cst+)))

(.defmethod (kernel-helpers (kernel (prototype Ptq1SimdBmKernel.)) _target)
  (qualifier cst-append)
  (list (emit-ptq1-load-yb-helper-cst (.@ kernel use-h2?))))

(.defmethod (kernel-helpers (kernel (prototype Ptq1Amx64Kernel.)) _target)
  (qualifier cst-append)
  (list (cadr +ptq1-tglut-helpers-cst+)))

;; Kernel parameters accumulated in C4 `most-specific-last` order:
;;   AssembledGpuKernel. (Ah) -> Single/DualWeightMixin. (W/Wg,Wu,C,p[,UpBias]) -> SimdLane/AmxWarpMixin.
(.defmethod (kernel-params (kernel (prototype AssembledGpuKernel.)) _target)
  (qualifier cst-append)
  '(((device const half*) Ah (buffer 0))))

(.defmethod (kernel-params (kernel (prototype SingleWeightMixin.)) _target)
  (qualifier cst-append)
  '(((device const uchar*) W (buffer 1))
    ((device float*) C (buffer 2))
    ((constant Ptq1X3Params&) p (buffer 3))))

(.defmethod (kernel-params (kernel (prototype DualWeightSwiGLUMixin.)) _target)
  (qualifier cst-append)
  '(((device const uchar*) Wg (buffer 1))
    ((device const uchar*) Wu (buffer 2))
    ((device float*) C (buffer 3))
    ((constant Ptq1X3Params&) p (buffer 4))
    ((device const float*) UpBias (buffer 5))))

(.defmethod (kernel-params (kernel (prototype SimdLaneMixin.)) _target)
  (qualifier cst-append)
  '((uint3 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sgid simdgroup_index_in_threadgroup)
    (uint lane thread_index_in_simdgroup)))

(.defmethod (kernel-params (kernel (prototype AmxWarpMixin.)) _target)
  (qualifier cst-append)
  '((uint3 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sgid simdgroup_index_in_threadgroup)))

;;; =========================================================================
;;; 3. Open `gpu-kernel-pipeline` Generic: SRAM -> Prologue -> KLoop -> Epilogue
;;; =========================================================================

(.defgeneric emit-kernel-body (kernel target dim)
  (method-combination gpu-kernel-pipeline))

;; Shared TG-LUT SRAM & Init Prologue inherited by ALL 6 Fast PTQ1_0 kernels!
(.defmethod (emit-kernel-body (kernel (prototype Ptq1TgLutMixin.)) _target _dim)
  (qualifier (sram))
  (emit-ptq1-tglut-sram-cst))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1TgLutMixin.)) _target _dim)
  (qualifier (prologue))
  (emit-ptq1-tglut-init-prologue-cst (.@ kernel threads-per-tg)))

;; Coalesced BM=4/8 TG-LUT SIMD Family (GEMM & Fused SwiGLU share prologue!)
(.defmethod (emit-kernel-body (kernel (prototype Ptq1SimdBmKernel.)) _target _dim)
  (qualifier (prologue))
  (emit-ptq1-simd-bm-prologue-cst (.@ kernel default-bm) (.@ kernel nr-rows)))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1SimdBmGemmKernel.)) _target _dim)
  (qualifier (kloop))
  (emit-ptq1-simd-bm-gemm-kloop-cst (.@ kernel default-bm) (.@ kernel nr-rows) (.@ kernel use-h2?)))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1SimdBmGemmKernel.)) _target _dim)
  (qualifier (epilogue))
  (emit-ptq1-simd-bm-gemm-epilogue-cst (.@ kernel default-bm) (.@ kernel nr-rows)))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1SimdBmSwiGLUKernel.)) _target _dim)
  (qualifier (kloop))
  (emit-ptq1-simd-bm-swiglu-kloop-cst (.@ kernel default-bm) (.@ kernel nr-rows) (.@ kernel use-h2?)))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1SimdBmSwiGLUKernel.)) _target _dim)
  (qualifier (epilogue))
  (emit-ptq1-simd-bm-swiglu-epilogue-cst (.@ kernel default-bm) (.@ kernel nr-rows)))

;; Direct-A 64x32 AMX Fused SwiGLU (inherits lut4/lut1 SRAM + 128t init prologue!)
(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x32SwiGLU.)) _target _dim)
  (qualifier (sram))
  (emit-ptq1-amx-64x32-swiglu-sram-cst))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x32SwiGLU.)) _target _dim)
  (qualifier (prologue))
  (emit-ptq1-amx-64x32-swiglu-prologue-cst))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x32SwiGLU.)) _target _dim)
  (qualifier (kloop))
  (emit-ptq1-amx-64x32-swiglu-kloop-cst))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x32SwiGLU.)) _target _dim)
  (qualifier (epilogue))
  (emit-ptq1-amx-64x32-swiglu-epilogue-cst))

;; Direct-A 64x64 AMX GEMM (inherits lut4/lut1 SRAM + 256t init prologue!)
(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x64Gemm.)) _target _dim)
  (qualifier (sram))
  (emit-ptq1-amx-64x64-gemm-sram-cst))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x64Gemm.)) _target _dim)
  (qualifier (prologue))
  (emit-ptq1-amx-64x64-gemm-prologue-cst))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x64Gemm.)) _target _dim)
  (qualifier (kloop))
  (emit-ptq1-amx-64x64-gemm-kloop-cst))

(.defmethod (emit-kernel-body (kernel (prototype Ptq1Amx64x64Gemm.)) _target _dim)
  (qualifier (epilogue))
  (emit-ptq1-amx-64x64-gemm-epilogue-cst))

;;; =========================================================================
;;; 4. Universal 12-Line MOP Kernel Assembler & Protocol-Guarded Method Bundle
;;; =========================================================================

(def (assemble-gpu-kernel kernel target (dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op       (.@ kernel eval-op))
         (fn-name  (string-append (.@ kernel fn-prefix) "_k" (number->string dim)))
         (includes (kernel-includes kernel target))
         (helpers  (kernel-helpers kernel target))
         (params   (kernel-params kernel target))
         (body     (emit-kernel-body kernel target dim))
         (cst      (gpu-dsl-unit msl #f ,@includes ,@helpers (kernel ,fn-name ,params ,@body)))
         (gk       (finalize-staged-gpu-kernel (.@ target target-id) op fn-name dim cst (.@ kernel require-0ulp?))))
    (using (g gk :- staged-gpu-kernel)
      (make-staged-msl-kernel
        g.op g.fn-name g.dim g.sram-bytes
        g.digest-hex (string-append g.fn-name "-" g.digest-hex)
        g.source (list 'c-unit g.ast) (.@ kernel promotable?)))))

;; Protocol-guarded `.defmethod-bundle` demonstrating composable MOP extension bundles
(def +gpu-pipeline-protocol+ (clos-generic-protocol 'kontinuum.gpu-pipeline))

(.defgeneric kernel-stage-tags (kernel)
  (protocol +gpu-pipeline-protocol+)
  (method-combination cst-append))

(.defmethod (kernel-stage-tags (kernel (prototype GpuKernel.)))
  (qualifier cst-append)
  '(gpu-kernel))

(.defmethod-bundle ptq1-fast-tags-bundle +gpu-pipeline-protocol+
  (.defmethod (kernel-stage-tags (kernel (prototype Ptq1TgLutMixin.)))
    (qualifier cst-append)
    '(ptq1-tglut))
  (.defmethod (kernel-stage-tags (kernel (prototype AmxWarpMixin.)))
    (qualifier cst-append)
    '(apple-amx))
  (.defmethod (kernel-stage-tags (kernel (prototype DualWeightSwiGLUMixin.)))
    (qualifier cst-append)
    '(fused-swiglu-upbias)))

(def (activate-ptq1-fast-tags-bundle!) => :void
  (clos-compose-method-bundle
    (clos-generic-binding-current kernel-stage-tags$clos-generic)
    ptq1-fast-tags-bundle)
  (void))
