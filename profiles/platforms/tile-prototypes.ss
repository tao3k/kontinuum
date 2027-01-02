;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Open C4 Prototype Algebra for Cross-Backend GPU Tile Staging
;;; (`profiles/platforms/tile-prototypes.ss`):
;;;   Re-exports the 3-axis POO tile prototypes (`DequantProto.`, `AccumProto.`,
;;;   `EpilogueProto.`) from `kernels.ss` and pairs them with `SiliconTargetContract`
;;;   prototypes (`AppleM2ProTargetProto.`, `AppleM3M4TargetProto.`,
;;;   `CudaSm89TargetProto.`, `CudaSm90TargetProto.`) for full 4-axis composition.

(import (only-in :clan/poo/object .def .@ .cc .o object? .has? force-object)
        (only-in :clan/poo/type define-type Type. Record Symbol List element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/kernels
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia)

(export SiliconTargetContract
        silicon-target-contract-valid?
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
  .element?: (lambda (v)
               (and (object? v)
                    (.has? v max-tg-sram-bytes)
                    (let ((sram (.@ v max-tg-sram-bytes)))
                      (and (fixnum? sram) (fx> sram 0))))))

(define-type SiliconTargetRecord
  (.cc (Record axis: [Symbol]
               target-id: [Symbol]
               max-tg-sram-bytes: [Integer]
               dispatch-rules: [KernelRuleListType])
       identity: 'kontinuum.silicon-target.record))

(define-type (SiliconTargetContract @ Type.)
  identity: 'kontinuum.silicon-target
  .element?: (lambda (v)
               (and (element? SiliconTargetRecord v)
                    (element? PositiveSramConstraint v))))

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

;; Eagerly materialize all POO types and canonical target prototypes at module
;; load for tear-free multicore reads and O(1) eq? direct path contract checks.
(for-each force-object
          (list KernelRuleListType
                PositiveSramConstraint
                SiliconTargetRecord
                SiliconTargetContract
                SiliconTargetProto.
                AppleM2ProTargetProto.
                AppleM3M4TargetProto.
                CudaSm89TargetProto.
                CudaSm90TargetProto.))

;; Load-time immutable O(1) eq? set of pre-validated canonical silicon targets.
(def +canonical-silicon-targets+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht p #t))
              (list SiliconTargetProto.
                    AppleM2ProTargetProto.
                    AppleM3M4TargetProto.
                    CudaSm89TargetProto.
                    CudaSm90TargetProto.))
    ht))

(def (silicon-target-contract-valid? v) => :boolean
  (if (hash-get +canonical-silicon-targets+ v)
    #t
    (if (element? SiliconTargetContract v) #t #f)))

(def (validate-msl-tile deq-proto acc-proto epi-proto tgt-proto
                        dim: (dim : :fixnum := 512)
                        require-0ulp?: (req0 : :boolean := #t))
  => tile-validation
  (cond
    ((fx<= dim 0)
     (make-tile-validation #f 'invalid-tile-dim 0
                           "Tile dimension must be strictly positive"))
    ((not (silicon-target-contract-valid? tgt-proto))
     (make-tile-validation #f 'invalid-silicon-target 0
                           "Target prototype violated SiliconTargetContract"))
    (else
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
           dim req0))))))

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

(def (compose-ptq1-amx-tile deq-proto acc-proto epi-proto tgt-proto
                            dim: (dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (fx> dim 0)
    (error "compose-ptq1-amx-tile: dim must be positive" dim))
  (unless (silicon-target-contract-valid? tgt-proto)
    (error "Target prototype violated SiliconTargetContract" 'kontinuum.silicon-target))
  (compose-tile-kernel deq-proto acc-proto epi-proto tgt-proto dim: dim))

(def (select-target-dispatch-rule tgt-proto
                                  (op : :symbol) (dtype : :symbol)
                                  (regime : :symbol) (b : :fixnum) (n : :fixnum)
                                  require-0ulp?: (req0 : :boolean := #t))
  => kernel-dispatch-rule
  (unless (and (fx> b 0) (fx> n 0))
    (error "select-target-dispatch-rule: batch and output dim must be positive" b n))
  (unless (silicon-target-contract-valid? tgt-proto)
    (error "Target prototype violated SiliconTargetContract" 'kontinuum.silicon-target))
  (select-kernel-dispatch-rule
    (.@ tgt-proto dispatch-rules)
    op dtype regime b n
    (.@ tgt-proto max-tg-sram-bytes)
    req0))

(def (stage-target-27b-suite tgt-proto
                             hidden-dim: (h : :fixnum := 5120)
                             head-dim: (d : :fixnum := 256)
                             bm: (bm : :fixnum := 8))
  => :list
  (unless (and (fx> h 0) (fx> d 0) (fx> bm 0))
    (error "stage-target-27b-suite: hidden-dim, head-dim, and bm must be positive" h d bm))
  (unless (silicon-target-contract-valid? tgt-proto)
    (error "Target prototype violated SiliconTargetContract" 'kontinuum.silicon-target))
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
