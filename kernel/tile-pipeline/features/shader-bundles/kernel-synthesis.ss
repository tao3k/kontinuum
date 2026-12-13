;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Open CLOS-MOP GPU-DSL Codegen Methods (`kernel/tile-pipeline/features/shader-bundles/kernel-synthesis.ss`):
;;;   Plugs compile-time hygienic GPU-DSL / MSL / CUDA emitters into the open
;;;   CLOS-MOP generics declared in `kernel/tile-pipeline/features/msl-staging/kernels.ss` via
;;;   `.defmethod` — ZERO closure slots on pure prototypes and ZERO `gpu-dsl`
;;;   macro expansion inside `Profiles.platforms`.

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/qwen-hybrid-ops-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-roofline-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/kernels
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/kernel-pipeline)

(export +kernel-synthesis-methods-loaded+)

(def +kernel-synthesis-methods-loaded+ #t)

(def (%sym->c-ident (sym : :symbol)) => :string
  (list->string
    (map (lambda (ch) (if (char=? ch #\-) #\_ ch))
         (string->list (symbol->string sym)))))

(def (%gpu-kernel->staged-msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

;;; =========================================================================
;;; 1. Multi-Dispatch `emit-tile-kernel` Methods on `(Dequant x Accum x Epilogue)`
;;; =========================================================================

;; Direct-A TG-LUT PTQ1_0 AMX GEMM (IdentityEpilogueProto.)
(.defmethod (emit-tile-kernel
              (deq (prototype Ptq1DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype IdentityEpilogueProto.))
              target &key ((dim: dim) 5120) ((op-str: op-str) "") ((fn-prefix: fn-prefix) ""))
  (let* ((eff-op (if (fx> (string-length op-str) 0) op-str (%sym->c-ident (tile-kernel-op-key deq acc epi))))
         (eff-fn (if (fx> (string-length fn-prefix) 0)
                   (string-append fn-prefix "_k" (number->string dim))
                   (string-append "kont_ast_" eff-op "_k" (number->string dim)))))
    (%gpu-kernel->staged-msl
      (synthesize-ptq1-amx-mx32-kernel
        (.@ acc mt-tiles) dim #f
        +ptq1-tglut-helpers-cst+ emit-ptq1-tglut-init-cst emit-ptq1-tglut-unpack-cst
        emit-amx-identity-epilogue-cst
        eff-op eff-fn (.@ target max-tg-sram-bytes)))))

;; Direct-A TG-LUT PTQ1_0 AMX Fused SwiGLU + UpBias (FusedSwiGLUEpilogueProto.)
(.defmethod (emit-tile-kernel
              (deq (prototype Ptq1DequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype FusedSwiGLUEpilogueProto.))
              target &key ((dim: dim) 5120) ((op-str: op-str) "") ((fn-prefix: fn-prefix) ""))
  (let* ((eff-op (if (fx> (string-length op-str) 0) op-str (%sym->c-ident (tile-kernel-op-key deq acc epi))))
         (eff-fn (if (fx> (string-length fn-prefix) 0)
                   (string-append fn-prefix "_k" (number->string dim))
                   (string-append "kont_ast_" eff-op "_k" (number->string dim)))))
    (%gpu-kernel->staged-msl
      (synthesize-ptq1-amx-mx32-kernel
        (.@ acc mt-tiles) dim #t
        +ptq1-tglut-helpers-cst+ emit-ptq1-tglut-init-cst emit-ptq1-tglut-unpack-cst
        emit-amx-swiglu-upbias-epilogue-cst
        eff-op eff-fn (.@ target max-tg-sram-bytes)))))

;; Stage XVIII-1 2x-Occupancy CLUT AMX GEMM (Ptq1ClutDequantProto. x IdentityEpilogueProto.)
(.defmethod (emit-tile-kernel
              (deq (prototype Ptq1ClutDequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype IdentityEpilogueProto.))
              _target &key ((dim: dim) 5120) ((op-str: _op) "") ((fn-prefix: _pfx) ""))
  (stage-msl-ptq1-amx-clut-gemm (.@ acc tile-m) (.@ acc tile-n) dim))

;; Stage XVIII-1 2x-Occupancy CLUT AMX SwiGLU (Ptq1ClutDequantProto. x FusedSwiGLUEpilogueProto.)
(.defmethod (emit-tile-kernel
              (deq (prototype Ptq1ClutDequantProto.))
              (acc (prototype AccumProto.))
              (epi (prototype FusedSwiGLUEpilogueProto.))
              _target &key ((dim: dim) 5120) ((op-str: _op) "") ((fn-prefix: _pfx) ""))
  (stage-msl-ptq1-amx-clut-swiglu (.@ acc tile-m) dim))

;;; =========================================================================
;;; 2. Single-Dispatch `synthesize-gpu-kernel` Methods for B=1 NR=4 & Audit0ULP
;;; =========================================================================

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype Ptq1B1GemvNr4.)) _target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (stage-msl-ptq1-b1-nr4-gemv dim))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype Ptq1B1SwiGLUNr4.)) _target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (stage-msl-ptq1-b1-nr4-swiglu dim))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype Ptq1B1MultiNr4.)) _target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (stage-msl-ptq1-b1-nr4-multi dim))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype SsmF32AbBm8.)) _target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (stage-msl-ssm-f32-ab-bm-0ulp 8 48 dim))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype SsmConv1dD4Par.)) _target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (stage-msl-ssm-conv1d-d4-par-0ulp dim))

;; Cross-Backend Metal MSL + NVIDIA CUDA C++ Single-Dispatch Methods
(.defmethod (synthesize-gpu-kernel
              (kernel (prototype Qwen35SplitQg.)) target &key ((dim: dim) 256) ((bm: _bm) 0))
  (%gpu-kernel->staged-msl (stage-gpu-qwen35-split-qg-0ulp (.@ target target-id) dim)))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype Qwen35SigmoidGate.)) target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (%gpu-kernel->staged-msl (stage-gpu-qwen35-sigmoid-gate-0ulp (.@ target target-id) dim)))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype AssembledGpuKernel.)) target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (assemble-gpu-kernel kernel target dim))

(.defmethod (synthesize-gpu-kernel
              (kernel (prototype Qwen35GdnVPerm.)) target &key ((dim: dim) 5120) ((bm: _bm) 0))
  (%gpu-kernel->staged-msl (stage-gpu-qwen35-gdn-v-perm-0ulp (.@ target target-id) dim)))
