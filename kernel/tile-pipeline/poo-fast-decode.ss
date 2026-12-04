;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO + `:clan/poo/mop` Parametric Fast-Decode Kernel Synthesizer
;;; (`kernel/tile-pipeline/poo-fast-decode.ss`):
;;;
;;;   Models FastCommodity zero-SRAM decode kernels as first-class composable
;;;   POO prototypes along three orthogonal axes:
;;;     1. `FastDecodeCodec.`    — weight layout, block granularity, vector width
;;;     2. `FastDecodeSchedule.` — simdgroup/row mapping, coalescing stride, SRAM=0
;;;     3. `FastDecodeOp.`       — GEMV, Fused Gate+Up+SwiGLU, Fused Multi-Proj
;;;
;;;   Construction-time invariants are enforced via `ObjectContract.` + `.new/checked`;
;;;   multi-argument CLOS dispatch `synthesize-fast-decode-kernel (codec op schedule)`
;;;   with `(qualifier around)` guarantees 0-byte static TG SRAM and valid `c/tree` CST.

(import (only-in :clan/poo/object .def .@ .call .cc .o object?)
        (only-in :clan/poo/type Type Type. Bool Symbol List define-type element?)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/types/object-contract ObjectContract.)
        (only-in :clan/poo/mop
                 .defgeneric .defmethod .new/checked prototype-instance?)
        (only-in :tao3k/kontinuum/profiles/inference-profiles/configs
                 make-checked-profile-class)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/spec-tables
        "./msl-staging-core.ss"
        "./decode-fast-ast.ss")

(export FastDecodeScheduleContract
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
        LegacySub8Schedule.
        FastDecodeOp.
        FastGemvOp.
        FastFusedSwiGLUOp.
        FastFusedMultiProjOp.
        fast-schedule-rows-per-tg
        fast-schedule-tg-threads
        synthesize-fast-decode-kernel
        synthesize-fast-decode-kernel$clos-generic
        verify-fast-decode-matrix-schedules!)

;;; =========================================================================
;;; 1. Fail-Closed ObjectContract & `.new/checked` Schedule Class
;;; =========================================================================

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

(def FastDecodeScheduleContract
  (.cc ObjectContract.
       identity: 'kontinuum.fast-decode-schedule
       extra-fields: 'delegate
       constraints: (list FastDecodeScheduleSafetyConstraint)
       responsibilities:
       (.o schedule-id: Symbol
           rows-per-sg: Integer
           sg-per-tg: Integer
           threads-per-row: Integer
           sram-bytes: Integer)))

;;; =========================================================================
;;; 2. Three Orthogonal Self-Bound POO Axes
;;; =========================================================================

(.def (FastDecodeSchedule. self [])
  schedule-id: 'legacy-sub8
  rows-per-sg: 4
  sg-per-tg: 1
  threads-per-row: 8
  sram-bytes: 0

  ;; Memoized derived dispatch geometry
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

(.def (LegacySub8Schedule. @ FastDecodeSchedule.)
  schedule-id: 'legacy-sub8
  rows-per-sg: 4
  sg-per-tg: 1
  threads-per-row: 8
  sram-bytes: 0)

(.def (Coalesced1Sg2RowSchedule. @ FastDecodeSchedule.)
  schedule-id: 'coalesced-1sg2r-uint4
  rows-per-sg: 2
  sg-per-tg: 4
  threads-per-row: 32
  sram-bytes: 0)

(def FastDecodeScheduleClass
  (make-checked-profile-class FastDecodeSchedule. FastDecodeScheduleContract 'FastDecodeScheduleClass))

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
  dtype: 'q4_0
  msl-tag: 'q4_0
  block-elems: 32
  vec-bits: 128
  uses-scale?: #t
  default-schedule: Coalesced1Sg2RowSchedule.)

(.def (Bf16FastCodec. @ FastDecodeCodec.)
  dtype: 'bf16 msl-tag: 'bf16 block-elems: 16 vec-bits: 128 uses-scale?: #f
  default-schedule: LegacySub8Schedule.)

(.def (Fp8E4m3FastCodec. @ FastDecodeCodec.)
  dtype: 'fp8_e4m3 msl-tag: 'fp8_e4m3 block-elems: 16 vec-bits: 128 uses-scale?: #t
  default-schedule: LegacySub8Schedule.)

(.def (Q80FastCodec. @ FastDecodeCodec.)
  dtype: 'q8_0 msl-tag: 'q8_0 block-elems: 32 vec-bits: 128 uses-scale?: #f
  default-schedule: LegacySub8Schedule.)

(.def (Q4KMFastCodec. @ FastDecodeCodec.)
  dtype: 'q4_k_m msl-tag: 'q4_k block-elems: 256 vec-bits: 128 uses-scale?: #f
  default-schedule: LegacySub8Schedule.)

(.def (Q6KFastCodec. @ FastDecodeCodec.)
  dtype: 'q6_k msl-tag: 'q6_k block-elems: 256 vec-bits: 128 uses-scale?: #f
  default-schedule: LegacySub8Schedule.)

(.def (Mxfp4FastCodec. @ FastDecodeCodec.)
  dtype: 'mxfp4 msl-tag: 'mxfp4 block-elems: 32 vec-bits: 128 uses-scale?: #f
  default-schedule: LegacySub8Schedule.)

(.def (Ptq1FastCodec. @ FastDecodeCodec.)
  dtype: 'ptq1_0 msl-tag: 'ptq1_0 block-elems: 128 vec-bits: 128 uses-scale?: #f
  default-schedule: LegacySub8Schedule.)

(.def (FastDecodeOp. self [])
  op-kind: 'gemv)

(.def (FastGemvOp. @ FastDecodeOp.)           op-kind: 'gemv)
(.def (FastFusedSwiGLUOp. @ FastDecodeOp.)    op-kind: 'fused-swiglu)
(.def (FastFusedMultiProjOp. @ FastDecodeOp.) op-kind: 'fused-multi)

;;; =========================================================================
;;; 3. `:clan/poo/mop` Generics & CLOS Synthesis with `(qualifier around)` Guard
;;; =========================================================================

(.defgeneric (fast-schedule-rows-per-tg sched) slot: .rows-per-tg)
(.defgeneric (fast-schedule-tg-threads sched)  slot: .tg-threads)

(.defgeneric synthesize-fast-decode-kernel (codec op schedule))

;; Fail-closed `(qualifier around)` guard: validates schedule contract before
;; synthesis and verifies 0 B static TG SRAM + clean `c/tree` CST after synthesis.
(.defmethod (synthesize-fast-decode-kernel (codec (prototype FastDecodeCodec.))
                                           (op (prototype FastDecodeOp.))
                                           (schedule (prototype FastDecodeSchedule.)))
  qualifier: 'around
  (.call schedule .validate)
  (let ((k (call-next-method)))
    (unless (and (staged-msl-kernel? k)
                 (fx= (staged-msl-kernel-param1 k) 0)
                 (fx= (c-tree-static-sram-bytes (staged-msl-kernel->c-unit k)) 0))
      (error "FastDecode kernel violated 0-SRAM invariant"
             (.@ codec dtype) (.@ op op-kind) (staged-msl-kernel-param1 k)))
    k))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype Bf16FastCodec.))
                                           (op (prototype FastGemvOp.))
                                           (schedule (prototype LegacySub8Schedule.)))
  (stage-msl-fast-gemv-bf16))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype Bf16FastCodec.))
                                           (op (prototype FastFusedSwiGLUOp.))
                                           (schedule (prototype LegacySub8Schedule.)))
  (stage-msl-fast-fused-swiglu-bf16))

(.defmethod (synthesize-fast-decode-kernel (codec (prototype Bf16FastCodec.))
                                           (op (prototype FastFusedMultiProjOp.))
                                           (schedule (prototype LegacySub8Schedule.)))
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

;;; Cross-checks every POO codec's schedule geometry against single-source
;;; `+dtype-capability-specs+` and synthesizes all 24 zero-SRAM kernels.
(def (verify-fast-decode-matrix-schedules!)
  (unless (= (length +all-fast-decode-codecs+) (length +dtype-capability-specs+))
    (error "FastDecode POO codec count diverges from +dtype-capability-specs+"))
  (let ((count 0))
    (for-each
      (lambda (codec spec-row)
        (let* ((sched (.call codec .schedule))
               (exp-rpt (if (eq? (list-ref spec-row 6) 'coalesced-1sg2r) 8 4))
               (exp-tgx (if (eq? (list-ref spec-row 6) 'coalesced-1sg2r) 128 32)))
          (unless (and (eq? (.@ codec dtype) (list-ref spec-row 1))
                       (= (fast-schedule-rows-per-tg sched) exp-rpt)
                       (= (fast-schedule-tg-threads sched) exp-tgx))
            (error "POO FastDecodeSchedule diverges from +dtype-capability-specs+"
                   (.@ codec dtype) (fast-schedule-rows-per-tg sched) exp-rpt))
          (for-each
            (lambda (op)
              (synthesize-fast-decode-kernel codec op sched)
              (set! count (fx+ count 1)))
            (list FastGemvOp. FastFusedSwiGLUOp. FastFusedMultiProjOp.))))
      +all-fast-decode-codecs+
      +dtype-capability-specs+)
    count))
