;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Open POO C4 Prototype Algebra for Apple Silicon MSL Tile Staging
;;; (`kernel/tile-pipeline/poo-tile-prototypes.ss`, ADR-0053 Stage III).
;;;
;;; Demonstrates algebraic compounding of Prototype-Oriented Objects (`:clan/poo/object`)
;;; with Kontinuum's homoiconic S-expr MSL staging compiler (`tile-algebra.ss`):
;;;   - Adding 1 new Dequant prototype (5 lines of `.def`) immediately unlocks
;;;     all `AccumProto x EpilogueProto` fused Apple Silicon MSL kernels.
;;;   - Adding 1 new Epilogue prototype immediately unlocks all `Dequant x Accum`
;;;     quantized matmul kernels — turning `O(D * A * E)` shader maintenance into
;;;     `O(D + A + E)` with static 32 KiB TG SRAM & Audit0ULP AST proofs.

(import (only-in :clan/poo/object .def .@)
        "./msl-staging.ss"
        "./tile-algebra.ss"
        :tao3k/kontinuum/profiles/inference-profiles/runtime-core)

(export DequantProto.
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
        Amx16x64AccumProto.
        TgLutBm4AccumProto.
        TgLutBm8AccumProto.
        EpilogueProto.
        IdentityEpilogueProto.
        SiLUEpilogueProto.
        ResidualAddEpilogueProto.
        ScaleBiasEpilogueProto.
        FusedSwiGLUEpilogueProto.
        SiliconTargetProto.
        AppleM2ProTargetProto.
        AppleM3M4TargetProto.
        CudaSm89TargetProto.
        CudaSm90TargetProto.
        poo-validate-msl-tile
        poo-compose-msl-tile
        poo-select-target-dispatch-rule)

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
(.def (Ptq1DequantProto.  @ DequantProto.) dtype-id: 'ptq1_0)

(.def AccumProto.
  axis: 'accum
  accum-id: 'amx-8x64
  audit-0ulp?: #t)

(.def (Amx8x64AccumProto.  @ AccumProto.) accum-id: 'amx-8x64)
(.def (Amx8x32AccumProto.  @ AccumProto.) accum-id: 'amx-8x32)
(.def (Amx16x64AccumProto. @ AccumProto.) accum-id: 'amx-16x64)
(.def (TgLutBm4AccumProto. @ AccumProto.) accum-id: 'tglut-bm4)
(.def (TgLutBm8AccumProto. @ AccumProto.) accum-id: 'tglut-bm8)

(.def EpilogueProto.
  axis: 'epilogue
  epilogue-id: 'identity
  audit-0ulp?: #t)

(.def (IdentityEpilogueProto.    @ EpilogueProto.) epilogue-id: 'identity)
(.def (SiLUEpilogueProto.        @ EpilogueProto.) epilogue-id: 'silu)
(.def (ResidualAddEpilogueProto. @ EpilogueProto.) epilogue-id: 'residual-add)
(.def (ScaleBiasEpilogueProto.   @ EpilogueProto.) epilogue-id: 'scale-bias)
(.def (FusedSwiGLUEpilogueProto. @ EpilogueProto.) epilogue-id: 'fused-swiglu)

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
  dispatch-rules: +cuda-sm89-q2t-rules+)

;;; =========================================================================
;;; POO -> Homoiconic S-Expr MSL Tile Composition Entrypoints
;;; =========================================================================

(def (poo-validate-msl-tile deq-proto acc-proto epi-proto tgt-proto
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
      (make-tile-validation #f 'poo-audit-0ulp-custody-violation 0
                            "POO prototype declares audit-0ulp?: #f under require-0ulp?: #t")
      (validate-tile-composition
        (lookup-tile-dequant d-id)
        (lookup-tile-accum a-id)
        (lookup-tile-epilogue e-id)
        (lookup-tile-target t-id)
        dim req0))))

(def (poo-compose-msl-tile deq-proto acc-proto epi-proto tgt-proto
                           dim: (dim : :fixnum := 512)
                           require-0ulp?: (req0 : :boolean := #t))
  => staged-msl-kernel
  (let ((v (poo-validate-msl-tile deq-proto acc-proto epi-proto tgt-proto
                                  dim: dim require-0ulp?: req0)))
    (unless (tile-validation-ok? v)
      (error "POO MSL tile composition rejected"
             (tile-validation-reason v) (tile-validation-detail v)))
    (compose-msl-tile-kernel
      (.@ deq-proto dtype-id)
      (.@ acc-proto accum-id)
      (.@ epi-proto epilogue-id)
      (.@ tgt-proto target-id)
      dim req0)))

;;; Query the POO target prototype's declarative `dispatch-rules:` under SRAM & Audit0ULP custody.
(def (poo-select-target-dispatch-rule tgt-proto
                                      (op : :symbol) (dtype : :symbol)
                                      (regime : :symbol) (b : :fixnum) (n : :fixnum)
                                      require-0ulp?: (req0 : :boolean := #t))
  => kernel-dispatch-rule
  (select-kernel-dispatch-rule
    (.@ tgt-proto dispatch-rules)
    op dtype regime b n
    (.@ tgt-proto max-tg-sram-bytes)
    req0))
