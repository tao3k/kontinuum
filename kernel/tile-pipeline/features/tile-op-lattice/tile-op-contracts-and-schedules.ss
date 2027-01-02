;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Composable Tile-Op `Record` Contracts, Precision Mixins & Hardware-Agnostic
;;; Schedule Profiles (`kernel/tile-pipeline/features/tile-op-lattice/tile-op-contracts-and-schedules.ss`).
;;; Split from `tile-op-mixins.ss` under Vyzo `26.02` modularization with 100%
;;; export parity.

(import (only-in :clan/poo/object .def .mix .cc)
        (only-in :clan/poo/type define-type Record Symbol String Bool)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/ops/types TransformChainContract)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue)

(export
  ;; Composable `Record` contracts (open subtyping via `.mix`)
  TileQuantizerContract
  TileEpilogueContract
  TileScheduleContract
  TileOpContract
  ;; Precision mixins
  PrecisionBase.
  Fp16HighThroughput.
  Fp32ZeroUlp.
  resolve-precision-mixin
  ;; Algebraic Hardware-Agnostic Schedule Mixins
  ScheduleProfileBase.
  NarrowVerify8Pad4Schedule.
  NarrowVerify16Pad4Schedule.
  NarrowVerify32Pad4Schedule.
  MegaPrefill64Schedule.
  HoistedGemv1Schedule.
  HoistedGemv2Schedule.
  HoistedGemv4Schedule.
  NarrowVerify16Pad8Schedule.
  NarrowVerify8W4Schedule.
  NarrowVerify8Bk128W4Schedule.
  NarrowVerify8Bk128W8Schedule.
  NarrowVerify16W4Schedule.
  NarrowVerify16Bk128W4Schedule.
  NarrowVerify16Pad0Schedule.
  resolve-schedule-profile-proto)

;; ---------------------------------------------------------------------------
;; 1. Composable Algebraic `Record` Contracts (`:clan/poo/type`, ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type TileQuantizerContract
  (.cc (Record dtype-sym:     [Symbol]
               qname:         [String]
               pk-supported?: [Bool])
       identity: 'kontinuum.kernel.tile-quantizer-mixin))

(define-type TileEpilogueContract
  (.cc (.mix (Record epilogue-id:         [Symbol]
                     epilogue-sram-bytes: [NonNegativeInt]
                     epilogue-icache-ops: [PositiveInt]
                     op-kind:             [TileOperatorSymbol]
                     pso-prefix:          [String]
                     staged-weights:      [PositiveInt]
                     bn:                  [PositiveInt])
             TransformChainContract)
       identity: 'kontinuum.kernel.tile-epilogue-mixin))

(define-type TileScheduleContract
  (.cc (Record bm:        [PositiveInt]
               bk:        [PositiveInt]
               bank-pad:  [NonNegativeInt]
               warps:     [PositiveInt]
               min-batch: [PositiveInt]
               max-batch: [PositiveInt])
       identity: 'kontinuum.kernel.tile-schedule-mixin))

(define-type TileOpContract
  (.cc (.mix TilePrologueContract
             TileQuantizerContract
             TileEpilogueContract
             TileScheduleContract
             (Record op-family:       [Symbol]
                     accum-prec:      [AccumulatorPrecisionSymbol]
                     execution-track: [ExecutionTrackSymbol]
                     stride-k:        [PositiveInt]
                     tg-threads:      [PositiveInt]
                     sram-bytes:      [NonNegativeInt]
                     live-mmas:       [NonNegativeInt]
                     content-key:     [String]
                     pso-name:        [String]))
       identity: 'kontinuum.kernel.tile-op-prototype))

;; ---------------------------------------------------------------------------
;; 2. Accumulator Precision Mixins
;; ---------------------------------------------------------------------------

(.def (PrecisionBase. self)                        accum-prec: 'fp16-high-throughput)
(.def (Fp16HighThroughput. self [PrecisionBase.])  accum-prec: 'fp16-high-throughput)
(.def (Fp32ZeroUlp. self [PrecisionBase.])         accum-prec: 'fp32-zero-ulp)

(def (resolve-precision-mixin (prec : :symbol))
  (case prec
    ((fp16-high-throughput) Fp16HighThroughput.)
    ((fp32-zero-ulp)        Fp32ZeroUlp.)
    (else #f)))

;; ---------------------------------------------------------------------------
;; 3. Pure Algebraic Hardware-Agnostic Schedule Mixins (`ScheduleProfileBase.`)
;; ---------------------------------------------------------------------------

(.def (ScheduleProfileBase. self)
  profile-id: 'generic bm: 8 bk: 64 bank-pad: 4 warps: 8 min-batch: 2 max-batch: 8)

(.def (NarrowVerify8Pad4Schedule.  self [ScheduleProfileBase.]) profile-id: 'narrow-verify-8-pad4  bm: 8        bk: 64  bank-pad: 4 warps: 8 min-batch: 2  max-batch: 8)
(.def (NarrowVerify16Pad4Schedule. self [ScheduleProfileBase.]) profile-id: 'narrow-verify-16-pad4 bm: 16       bk: 64  bank-pad: 4 warps: 8 min-batch: 9  max-batch: 16)
(.def (NarrowVerify32Pad4Schedule. self [ScheduleProfileBase.]) profile-id: 'narrow-verify-32-pad4 bm: 32       bk: 64  bank-pad: 4 warps: 8 min-batch: 17 max-batch: 32)
(.def (MegaPrefill64Schedule.      self [ScheduleProfileBase.]) profile-id: 'mega-prefill-64       bm: 64       bk: 64  bank-pad: 0 warps: 8 min-batch: 33 max-batch: 4096)
(.def (HoistedGemv1Schedule.       self [ScheduleProfileBase.]) profile-id: 'hoisted-gemv-1        bm: 1  bn: 4 bk: 512 bank-pad: 0 warps: 2 min-batch: 1  max-batch: 1)
(.def (HoistedGemv2Schedule.       self [ScheduleProfileBase.]) profile-id: 'hoisted-gemv-2        bm: 2  bn: 8 bk: 512 bank-pad: 0 warps: 2 min-batch: 2  max-batch: 2)
(.def (HoistedGemv4Schedule.       self [ScheduleProfileBase.]) profile-id: 'hoisted-gemv-4        bm: 4  bn: 8 bk: 512 bank-pad: 0 warps: 4 min-batch: 3  max-batch: 4)
(.def (NarrowVerify16Pad8Schedule. self [ScheduleProfileBase.]) profile-id: 'narrow-verify-16-pad8 bm: 16       bk: 64  bank-pad: 8 warps: 8 min-batch: 2  max-batch: 16)
(.def (NarrowVerify8W4Schedule.      self [ScheduleProfileBase.]) profile-id: 'narrow-verify-8-w4       bm: 8        bk: 64  bank-pad: 4 warps: 4 min-batch: 2  max-batch: 8)
(.def (NarrowVerify8Bk128W4Schedule. self [ScheduleProfileBase.]) profile-id: 'narrow-verify-8-bk128-w4 bm: 8        bk: 128 bank-pad: 4 warps: 4 min-batch: 2  max-batch: 8)
(.def (NarrowVerify8Bk128W8Schedule. self [ScheduleProfileBase.]) profile-id: 'narrow-verify-8-bk128-w8 bm: 8        bk: 128 bank-pad: 4 warps: 8 min-batch: 2  max-batch: 8)
(.def (NarrowVerify16W4Schedule.      self [ScheduleProfileBase.]) profile-id: 'narrow-verify-16-w4       bm: 16       bk: 64  bank-pad: 4 warps: 4 min-batch: 9  max-batch: 16)
(.def (NarrowVerify16Bk128W4Schedule. self [ScheduleProfileBase.]) profile-id: 'narrow-verify-16-bk128-w4 bm: 16       bk: 128 bank-pad: 4 warps: 4 min-batch: 9  max-batch: 16)
(.def (NarrowVerify16Pad0Schedule.   self [ScheduleProfileBase.]) profile-id: 'narrow-verify-16-pad0    bm: 16       bk: 64  bank-pad: 0 warps: 8 min-batch: 2  max-batch: 16)

(def (resolve-schedule-profile-proto (id : :symbol))
  (case id
    ((narrow-verify-8-pad4)     NarrowVerify8Pad4Schedule.)
    ((narrow-verify-16-pad4)    NarrowVerify16Pad4Schedule.)
    ((narrow-verify-32-pad4)    NarrowVerify32Pad4Schedule.)
    ((mega-prefill-64)          MegaPrefill64Schedule.)
    ((hoisted-gemv-1)           HoistedGemv1Schedule.)
    ((hoisted-gemv-2)           HoistedGemv2Schedule.)
    ((hoisted-gemv-4)           HoistedGemv4Schedule.)
    ((narrow-verify-16-pad8)    NarrowVerify16Pad8Schedule.)
    ((narrow-verify-8-w4)       NarrowVerify8W4Schedule.)
    ((narrow-verify-8-bk128-w4) NarrowVerify8Bk128W4Schedule.)
    ((narrow-verify-8-bk128-w8) NarrowVerify8Bk128W8Schedule.)
    ((narrow-verify-16-w4)       NarrowVerify16W4Schedule.)
    ((narrow-verify-16-bk128-w4) NarrowVerify16Bk128W4Schedule.)
    ((narrow-verify-16-pad0)    NarrowVerify16Pad0Schedule.)
    (else #f)))
