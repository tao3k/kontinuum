;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Macro & Contract-First POO Kernel Slot System
;;; (`kernel/tile-pipeline/kernel-slots.ss`):
;;;   Replaces hardcoded Scheme kernel wiring & `case` switches with formal
;;;   Gerbil-POO `ObjectContract.`s + declarative hygienic macros:
;;;     - `DequantAxisContract`, `AccumAxisContract`, `EpilogueAxisContract`
;;;     - `GpuKernelSlotContract` (strict `ObjectContract.`, ZERO `Any` types)
;;;     - `def-gpu-kernel-slot` (declarative hygienic macro expanding to `.def`
;;;       POO objects with `@` C4 delta inheritance & contract verification)
;;;     - `compose-tile-slot` (100% slot-driven CST synthesis: reads `mt-tiles:`,
;;;       `dual-weight?:`, `helpers-cst:`, `init-lut-fn:`, `unpack-row-fn:`,
;;;       `epilogue-fn:` directly from POO prototypes — ZERO `case` dispatch!)
;;;     - `lower-kernel-slot->spec` (projects any `GpuKernelSlotContract` object
;;;       into a zero-POO AOT `staged-kernel-spec` for `KernelProfile.`).

(import (only-in :clan/poo/object .def .@ .cc .o object?)
        (only-in :clan/poo/type define-type Type. Symbol String Bool List element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/profiles/inference-profiles/kernel-profile
        "./msl-staging.ss"
        "./cross-backend-ast.ss"
        "./ssm-ast.ss"
        "./qwen35-ops-ast.ss"
        "./ptq1-amx-ast.ss"
        "./tile-prototypes.ss")

(export ProcedureType
        DequantAxisContract
        AccumAxisContract
        EpilogueAxisContract
        GpuKernelSlotContract
        def-gpu-kernel-slot
        validate-gpu-kernel-slot!
        compose-tile-slot
        lower-kernel-slot->spec
        synthesize-kernel-slot
        GpuKernelSlot.
        Ptq1AmxKernelSlot.
        SsmGqa0UlpKernelSlot.
        Ptq1Amx8x32GemmSlot.
        Ptq1Amx16x32GemmSlot.
        Ptq1Amx24x32GemmSlot.
        Ptq1Amx8x32SwiGLUSlot.
        Ptq1Amx16x32SwiGLUSlot.
        Ptq1Amx24x32SwiGLUSlot.
        SsmF32AbBm8Slot.
        SsmConv1dD4ParSlot.
        Qwen35SplitQgSlot.
        Qwen35SigmoidGateSlot.
        Qwen35GdnVPermSlot.
        +ptq1-amx-kernel-slots+
        +ssm-gqa-kernel-slots+
        +all-stage18-kernel-slots+)

;;; =========================================================================
;;; 1. Strict `ObjectContract.` Definitions (ZERO `Any` Types)
;;; =========================================================================

(define-type (ProcedureType @ Type.)
  .element?: procedure?)

(define-type (CNodeType @ Type.)
  .element?: c-node?)

(define-type (PositiveTileConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (> (.@ v mt-tiles) 0)
                    (> (.@ v tile-m) 0)
                    (> (.@ v tile-n) 0))))

(define-type (KernelSlotGeometryConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (>= (.@ v min-dim) 0)
                    (> (.@ v dim-align) 0)
                    (> (.@ v default-bm) 0)
                    (> (.@ v max-sram-bytes) 0))))

(define-type (DequantAxisValidConstraint @ Type.)
  .element?: (lambda (v) (and (object? v) (eq? (.@ v axis) 'dequant))))

(define-type (EpilogueAxisValidConstraint @ Type.)
  .element?: (lambda (v) (and (object? v) (eq? (.@ v axis) 'epilogue))))

(def DequantAxisContract
  (.cc ObjectContract.
       identity: 'kontinuum.tile-axis.dequant
       extra-fields: 'delegate
       constraints: (list DequantAxisValidConstraint)
       responsibilities:
       (.o axis: Symbol
           dtype-id: Symbol
           audit-0ulp?: Bool
           helpers-cst: (List CNodeType)
           init-lut-fn: ProcedureType
           unpack-row-fn: ProcedureType)))

(def AccumAxisContract
  (.cc ObjectContract.
       identity: 'kontinuum.tile-axis.accum
       extra-fields: 'delegate
       constraints: (list PositiveTileConstraint)
       responsibilities:
       (.o axis: Symbol
           accum-id: Symbol
           tile-m: Integer
           tile-n: Integer
           mt-tiles: Integer
           audit-0ulp?: Bool)))

(def EpilogueAxisContract
  (.cc ObjectContract.
       identity: 'kontinuum.tile-axis.epilogue
       extra-fields: 'delegate
       constraints: (list EpilogueAxisValidConstraint)
       responsibilities:
       (.o axis: Symbol
           epilogue-id: Symbol
           dual-weight?: Bool
           audit-0ulp?: Bool
           epilogue-fn: ProcedureType)))

(def GpuKernelSlotContract
  (.cc ObjectContract.
       identity: 'kontinuum.gpu-kernel-slot
       extra-fields: 'delegate
       constraints: (list KernelSlotGeometryConstraint)
       responsibilities:
       (.o op-key: Symbol
           eval-op: String
           dim-role: Symbol
           min-dim: Integer
           dim-align: Integer
           default-bm: Integer
           require-0ulp?: Bool
           promotable?: Bool
           max-sram-bytes: Integer
           synthesize: ProcedureType)))

;;; =========================================================================
;;; 2. Declarative Hygienic POO Kernel Slot Macro (`def-gpu-kernel-slot`)
;;; =========================================================================

(defsyntax (def-gpu-kernel-slot stx)
  (syntax-case stx (@)
    ((_ name (@ base ...) slot ...)
     #'(.def (name @ [base ...]) slot ...))
    ((_ name slot ...)
     #'(.def name slot ...))))

;;; =========================================================================
;;; 3. Contract-Checked Slot Composition, Synthesis & Zero-POO Lowering
;;; =========================================================================

(def (validate-gpu-kernel-slot! slot) => :boolean
  (unless (element? GpuKernelSlotContract slot)
    (error "GPU kernel slot violated GpuKernelSlotContract"
           (diagnose GpuKernelSlotContract slot)))
  #t)

;; 100% Slot-Driven Tile Composition (ZERO `case` dispatch on tile/epilogue IDs!).
(def (compose-tile-slot deq-proto acc-proto epi-proto tgt-proto
                        dim: (dim : :fixnum := 5120)
                        op-str: (op-str : :string := "")
                        fn-prefix: (fn-prefix : :string := ""))
  => staged-msl-kernel
  (unless (element? DequantAxisContract deq-proto)
    (error "Dequant prototype violated DequantAxisContract" (diagnose DequantAxisContract deq-proto)))
  (unless (element? AccumAxisContract acc-proto)
    (error "Accum prototype violated AccumAxisContract" (diagnose AccumAxisContract acc-proto)))
  (unless (element? EpilogueAxisContract epi-proto)
    (error "Epilogue prototype violated EpilogueAxisContract" (diagnose EpilogueAxisContract epi-proto)))
  (unless (element? SiliconTargetContract tgt-proto)
    (error "Target prototype violated SiliconTargetContract" (diagnose SiliconTargetContract tgt-proto)))
  (let* ((mt       (.@ acc-proto mt-tiles))
         (tm       (.@ acc-proto tile-m))
         (tn       (.@ acc-proto tile-n))
         (dual?    (.@ epi-proto dual-weight?))
         (budget   (.@ tgt-proto max-tg-sram-bytes))
         (eff-op   (if (fx> (string-length op-str) 0)
                     op-str
                     (string-append (symbol->string (.@ deq-proto dtype-id)) "_"
                                    (symbol->string (.@ epi-proto epilogue-id)) "_"
                                    (number->string tm) "x" (number->string tn))))
         (eff-fn   (if (fx> (string-length fn-prefix) 0)
                     (string-append fn-prefix "_k" (number->string dim))
                     (string-append "kont_ast_" eff-op "_k" (number->string dim))))
         (gk       (synthesize-ptq1-amx-mx32-kernel
                     mt dim dual?
                     (.@ deq-proto helpers-cst)
                     (.@ deq-proto init-lut-fn)
                     (.@ deq-proto unpack-row-fn)
                     (.@ epi-proto epilogue-fn)
                     eff-op eff-fn budget)))
    (using (g gk :- staged-gpu-kernel)
      (make-staged-msl-kernel
        g.op g.fn-name g.dim g.sram-bytes
        g.digest-hex
        (string-append g.fn-name "-" g.digest-hex)
        g.source '(typed-gpu-ast) #t))))

(def (lower-kernel-slot->spec slot) => staged-kernel-spec
  (validate-gpu-kernel-slot! slot)
  (make-staged-kernel-spec
    (.@ slot op-key)
    (.@ slot dim-role)
    (.@ slot min-dim)
    (.@ slot dim-align)
    (.@ slot default-bm)
    (.@ slot require-0ulp?)
    (.@ slot promotable?)))

(def (synthesize-kernel-slot slot tgt-proto
                             dim: (dim : :fixnum := 5120)
                             bm: (bm : :fixnum := 0))
  => staged-msl-kernel
  (validate-gpu-kernel-slot! slot)
  (unless (element? SiliconTargetContract tgt-proto)
    (error "Target prototype violated SiliconTargetContract" (diagnose SiliconTargetContract tgt-proto)))
  (let* ((eff-bm (if (fx> bm 0) bm (.@ slot default-bm)))
         (sk     ((.@ slot synthesize) slot tgt-proto dim eff-bm))
         (budget (fxmin (.@ slot max-sram-bytes) (.@ tgt-proto max-tg-sram-bytes))))
    (using (s sk :- staged-msl-kernel)
      (when (fx> s.param1 budget)
        (error "Synthesized GPU kernel slot exceeded SRAM ceiling"
               (.@ slot op-key) s.fn-name s.param1 budget))
      s)))

;;; =========================================================================
;;; 4. Declarative POO Kernel Slot Hierarchies (C4 Delta Inheritance)
;;; =========================================================================

(def-gpu-kernel-slot GpuKernelSlot.
  op-key: 'unknown
  eval-op: ""
  dim-role: 'hidden
  min-dim: 4
  dim-align: 4
  default-bm: 8
  require-0ulp?: #t
  promotable?: #t
  max-sram-bytes: 32768
  synthesize: (lambda (self _tgt _dim _bm)
                (error "Abstract GpuKernelSlot. must override synthesize:" (.@ self op-key))))

(def-gpu-kernel-slot Ptq1AmxKernelSlot.
  (@ GpuKernelSlot.)
  min-dim: 128
  dim-align: 128
  require-0ulp?: #f
  dequant-proto: Ptq1DequantProto.
  accum-proto: Amx8x32AccumProto.
  epilogue-proto: IdentityEpilogueProto.
  fn-prefix: "kont_ast_ptq1_amx_8x32_tglut_dirA"
  synthesize: (lambda (self tgt dim _bm)
                (compose-tile-slot
                  (.@ self dequant-proto)
                  (.@ self accum-proto)
                  (.@ self epilogue-proto)
                  tgt
                  dim: dim
                  op-str: (.@ self eval-op)
                  fn-prefix: (.@ self fn-prefix))))

(def-gpu-kernel-slot Ptq1Amx8x32GemmSlot.
  (@ Ptq1AmxKernelSlot.)
  op-key: 'ptq1-amx-gemm-8x32
  eval-op: "ptq1_amx_gemm_8x32"
  default-bm: 8
  accum-proto: Amx8x32AccumProto.
  fn-prefix: "kont_ast_ptq1_amx_8x32_tglut_dirA")

(def-gpu-kernel-slot Ptq1Amx16x32GemmSlot.
  (@ Ptq1AmxKernelSlot.)
  op-key: 'ptq1-amx-gemm-16x32
  eval-op: "ptq1_amx_gemm_16x32"
  default-bm: 16
  accum-proto: Amx16x32AccumProto.
  fn-prefix: "kont_ast_ptq1_amx_16x32_tglut_dirA")

(def-gpu-kernel-slot Ptq1Amx24x32GemmSlot.
  (@ Ptq1AmxKernelSlot.)
  op-key: 'ptq1-amx-gemm-24x32
  eval-op: "ptq1_amx_gemm_24x32"
  default-bm: 24
  accum-proto: Amx24x32AccumProto.
  fn-prefix: "kont_ast_ptq1_amx_24x32_tglut_dirA")

(def-gpu-kernel-slot Ptq1Amx8x32SwiGLUSlot.
  (@ Ptq1AmxKernelSlot.)
  op-key: 'ptq1-amx-swiglu-8x32
  eval-op: "ptq1_amx_swiglu_8x32"
  default-bm: 8
  accum-proto: Amx8x32AccumProto.
  epilogue-proto: FusedSwiGLUUpBiasEpilogueProto.
  fn-prefix: "kont_ast_ptq1_amx_fused_swiglu_8x32_tglut_dirA")

(def-gpu-kernel-slot Ptq1Amx16x32SwiGLUSlot.
  (@ Ptq1AmxKernelSlot.)
  op-key: 'ptq1-amx-swiglu-16x32
  eval-op: "ptq1_amx_swiglu_16x32"
  default-bm: 16
  accum-proto: Amx16x32AccumProto.
  epilogue-proto: FusedSwiGLUUpBiasEpilogueProto.
  fn-prefix: "kont_ast_ptq1_amx_fused_swiglu_16x32_tglut_dirA")

(def-gpu-kernel-slot Ptq1Amx24x32SwiGLUSlot.
  (@ Ptq1AmxKernelSlot.)
  op-key: 'ptq1-amx-swiglu-24x32
  eval-op: "ptq1_amx_swiglu_24x32"
  default-bm: 24
  accum-proto: Amx24x32AccumProto.
  epilogue-proto: FusedSwiGLUUpBiasEpilogueProto.
  fn-prefix: "kont_ast_ptq1_amx_fused_swiglu_24x32_tglut_dirA")

(def-gpu-kernel-slot SsmGqa0UlpKernelSlot.
  (@ GpuKernelSlot.)
  require-0ulp?: #t
  promotable?: #t)

(def-gpu-kernel-slot SsmF32AbBm8Slot.
  (@ SsmGqa0UlpKernelSlot.)
  op-key: 'ssm-f32-ab-bm-0ulp
  eval-op: "ssm_f32_ab_bm_0ulp"
  dim-role: 'hidden
  min-dim: 4
  dim-align: 4
  default-bm: 8
  synthesize: (lambda (_self _tgt dim _bm) (stage-msl-ssm-f32-ab-bm-0ulp 8 48 dim)))

(def-gpu-kernel-slot SsmConv1dD4ParSlot.
  (@ SsmGqa0UlpKernelSlot.)
  op-key: 'ssm-conv1d-d4-par-0ulp
  eval-op: "ssm_conv1d_d4_par_0ulp"
  dim-role: 'hidden
  min-dim: 4
  dim-align: 4
  default-bm: 4
  synthesize: (lambda (_self _tgt dim _bm) (stage-msl-ssm-conv1d-d4-par-0ulp dim)))

(def-gpu-kernel-slot Qwen35SplitQgSlot.
  (@ SsmGqa0UlpKernelSlot.)
  op-key: 'qwen35-split-qg-0ulp
  eval-op: "qwen35_split_qg_0ulp"
  dim-role: 'head
  min-dim: 32
  dim-align: 32
  default-bm: 8
  synthesize: (lambda (_self _tgt dim _bm) (stage-msl-qwen35-split-qg-0ulp dim)))

(def-gpu-kernel-slot Qwen35SigmoidGateSlot.
  (@ SsmGqa0UlpKernelSlot.)
  op-key: 'qwen35-sigmoid-gate-0ulp
  eval-op: "qwen35_sigmoid_gate_0ulp"
  dim-role: 'hidden
  min-dim: 4
  dim-align: 4
  default-bm: 8
  synthesize: (lambda (_self _tgt dim _bm) (stage-msl-qwen35-sigmoid-gate-0ulp dim)))

(def-gpu-kernel-slot Qwen35GdnVPermSlot.
  (@ SsmGqa0UlpKernelSlot.)
  op-key: 'qwen35-gdn-v-perm-0ulp
  eval-op: "qwen35_gdn_v_perm_0ulp"
  dim-role: 'hidden
  min-dim: 4
  dim-align: 4
  default-bm: 8
  synthesize: (lambda (_self _tgt dim _bm) (stage-msl-qwen35-gdn-v-perm-0ulp dim)))

(def +ptq1-amx-kernel-slots+
  (list Ptq1Amx8x32GemmSlot.
        Ptq1Amx16x32GemmSlot.
        Ptq1Amx24x32GemmSlot.
        Ptq1Amx8x32SwiGLUSlot.
        Ptq1Amx16x32SwiGLUSlot.
        Ptq1Amx24x32SwiGLUSlot.))

(def +ssm-gqa-kernel-slots+
  (list SsmF32AbBm8Slot.
        SsmConv1dD4ParSlot.
        Qwen35SplitQgSlot.
        Qwen35SigmoidGateSlot.
        Qwen35GdnVPermSlot.))

(def +all-stage18-kernel-slots+
  (append +ssm-gqa-kernel-slots+ +ptq1-amx-kernel-slots+))
