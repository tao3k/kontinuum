;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Orthogonal POO Tile Operator Mixin Prototypes & Composable `Record` Contracts
;;; (`kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins.ss`).
;;;
;;; Designed for NATIVE POO `.mix` / `.cc` C3-MRO composition (ZERO nested
;;; wrapper indirection, ZERO MOP, ZERO `Any`):
;;;   (.mix Fp16HighThroughput. QuantQ4_0. SwiGluEpilogue.
;;;         NarrowVerify8Pad4Schedule. PairedKVerifyMatrixOp.)
;;;
;;; Every mixin mixes its slots and methods directly onto `self` and conforms to
;;; its algebraic `:clan/poo/type` `Record` contract:
;;;   1. `TileQuantizerContract` (`QuantQ4_0.`, `QuantQ8_0.`, `QuantQ4_K.`, ...)
;;;   2. `TileEpilogueContract`  (`LinearStoreEpilogue.`, `SwiGluEpilogue.`,
;;;                               `WarpArgmaxEpilogue.`, `ClosedSetShortlistEpilogue.`)
;;;   3. `TileScheduleContract`  (`NarrowVerify8Pad4Schedule.`, `NarrowVerify16Pad8Schedule.`, ...)
;;;   4. Precision Mixins        (`Fp16HighThroughput.`, `Fp32ZeroUlp.`)
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .call .mix .cc)
        (only-in :clan/poo/type define-type Record Symbol String Bool Or Exactly)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/ops/types
                 AlgebraicTransformChainType TransformChainContract)
        (only-in :tao3k/kontinuum/std/ops/transform-algebra
                 TransformChainMixin.
                 eval-algebraic-transform-chain-f64
                 apply-algebraic-transform-chain-f32!)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/paired-k-dequant-helpers)

(export
  (import: :tao3k/kontinuum/kernel/s-tile-lang/objects)
  (import: :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue)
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
  ;; Quantizer mixins
  QuantizerBase.
  QuantFp16.
  QuantQ4_0. QuantQ5_0. QuantQ8_0. QuantQ4_K. QuantQ5_K. QuantQ6_K. QuantIQ4_XS. QuantQ2Lm64.
  +standard-quantizer-protos+
  resolve-quantizer-proto
  ;; Epilogue mixins & algebraic transform chain
  emit-epilogue-transform-chain
  EpilogueBase.
  LinearStoreEpilogue.
  SwiGluEpilogue.
  WarpArgmaxEpilogue.
  SoftcapArgmaxEpilogue.
  ClosedSetShortlistEpilogue.
  PeerDirectStoreEpilogue.
  resolve-epilogue-proto
  ;; Algebraic Hardware-Agnostic Schedule Mixins (zero device-specific names in pipeline!)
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
;; 3. Orthogonal Quantizer Mixins (`QuantizerBase.`)
;; ---------------------------------------------------------------------------

(.def (QuantizerBase. self)
  dtype-sym:     'q4_0
  qname:         "q4_0"
  pk-supported?: #t
  .emit-pk-stage-w:
    (lambda (L wptr row-expr n-expr nk64-expr kp-expr wq-expr dst-expr)
      (emit-pk-load-w-row (.@ self qname) L wptr row-expr n-expr nk64-expr kp-expr wq-expr dst-expr)))

(.def (QuantFp16.   self [QuantizerBase.]) dtype-sym: 'fp16    qname: "fp16"    pk-supported?: #f)
(.def (QuantQ4_0.   self [QuantizerBase.]) dtype-sym: 'q4_0    qname: "q4_0")
(.def (QuantQ5_0.   self [QuantizerBase.]) dtype-sym: 'q5_0    qname: "q5_0")
(.def (QuantQ8_0.   self [QuantizerBase.]) dtype-sym: 'q8_0    qname: "q8_0")
(.def (QuantQ4_K. self [QuantizerBase.])
  dtype-sym: 'q4_k qname: "q4_k"
  .emit-pk-stage-w:
    (lambda (L wptr row-expr n-expr nk-expr kp-expr wq-expr dst-expr)
      (if (fx= (.@ self bk) 128)
        (emit-pk-q4k-stage-bk128 L wptr row-expr n-expr nk-expr kp-expr wq-expr dst-expr)
        (emit-pk-load-w-row "q4_k" L wptr row-expr n-expr nk-expr kp-expr wq-expr dst-expr))))
(.def (QuantQ5_K.   self [QuantizerBase.]) dtype-sym: 'q5_k    qname: "q5_k")
(.def (QuantQ6_K. self [QuantizerBase.])
  dtype-sym: 'q6_k qname: "q6_k"
  .emit-pk-stage-w:
    (lambda (L wptr row-expr n-expr nk-expr kp-expr wq-expr dst-expr)
      (if (fx= (.@ self bk) 128)
        (emit-pk-q6k-stage-bk128 L wptr row-expr n-expr nk-expr kp-expr wq-expr dst-expr)
        (emit-pk-load-w-row "q6_k" L wptr row-expr n-expr nk-expr kp-expr wq-expr dst-expr))))
(.def (QuantIQ4_XS. self [QuantizerBase.]) dtype-sym: 'iq4_xs  qname: "iq4xs")
(.def (QuantQ2Lm64. self [QuantizerBase.]) dtype-sym: 'q2_lm64 qname: "q2_lm64" pk-supported?: #f)

(def +standard-quantizer-protos+
  (list QuantQ4_0. QuantQ5_0. QuantQ8_0. QuantQ4_K. QuantQ5_K. QuantQ6_K. QuantIQ4_XS. QuantQ2Lm64.))

(def (resolve-quantizer-proto (dt : :symbol))
  (case dt
    ((fp16)    QuantFp16.)
    ((q4_0)    QuantQ4_0.)
    ((q5_0)    QuantQ5_0.)
    ((q8_0)    QuantQ8_0.)
    ((q4_k)    QuantQ4_K.)
    ((q5_k)    QuantQ5_K.)
    ((q6_k)    QuantQ6_K.)
    ((iq4_xs)  QuantIQ4_XS.)
    ((q2_lm64) QuantQ2Lm64.)
    (else #f)))

;; ---------------------------------------------------------------------------
;; 4. Composable Pure Algebraic Epilogue Transform Chain (5-Backend Portable)
;; ---------------------------------------------------------------------------

(def (%emit-one-scalar-transform L val-sym spec)
  (let ((op (if (pair? spec) (car spec) spec)))
    (case op
      ((relu)    (tile-ir-stmts L (set! ,val-sym (call max ,val-sym (f 0.0)))))
      ((relu2)   (tile-ir-stmts L (set! ,val-sym (call max ,val-sym (f 0.0)))
                                  (set! ,val-sym (* ,val-sym ,val-sym))))
      ((silu)    (tile-ir-stmts L (set! ,val-sym (/ ,val-sym (+ (f 1.0) (call exp (neg ,val-sym)))))))
      ((tanh)    (tile-ir-stmts L (set! ,val-sym (call tanh ,val-sym))))
      ((scale)   (let ((a (exact->inexact (cadr spec))))
                   (tile-ir-stmts L (set! ,val-sym (* ,val-sym (f ,a))))))
      ((bias)    (let ((b (exact->inexact (cadr spec))))
                   (tile-ir-stmts L (set! ,val-sym (+ ,val-sym (f ,b))))))
      ((softcap) (let ((c (exact->inexact (cadr spec))))
                   (tile-ir-stmts L
                     (set! ,val-sym (* (f ,c) (call tanh (call clamp (/ ,val-sym (f ,c)) (neg (f 20.0)) (f 20.0))))))))
      ((clamp)   (let ((lo (exact->inexact (cadr spec))) (hi (exact->inexact (caddr spec))))
                   (tile-ir-stmts L (set! ,val-sym (call clamp ,val-sym (f ,lo) (f ,hi))))))
      (else '()))))

(def (emit-epilogue-transform-chain L val-sym transforms)
  (apply append (map (lambda (sp) (%emit-one-scalar-transform L val-sym sp)) transforms)))

(def (%emit-vec4-transform-chain L vec-sym transforms)
  (if (null? transforms)
    '()
    (apply append
      (map (lambda (fld)
             (let ((tmp (%sym "tf_" fld)))
               (append
                 (tile-ir-stmts L (decl float ,tmp (field ,vec-sym ,fld)))
                 (emit-epilogue-transform-chain L tmp transforms)
                 (tile-ir-stmts L (set! (field ,vec-sym ,fld) ,tmp)))))
           '(x y z w)))))

;; ---------------------------------------------------------------------------
;; 5. Orthogonal Epilogue Mixins (`EpilogueBase.` — Symmetric Open-Recursive `self`!)
;;    Symmetric to `PrologueBase.`, every `Epilogue.` co-derives:
;;      - `.logical-n-domain`          : effective output column domain (shrinks on shortlist)
;;      - `.resolve-logical-col`       : logical column -> physical weight column indirection
;;      - `.epilogue-port-specs`       : extra read-only/index EMMU-tracked ports (`cand-ids`)
;;      - `.epilogue-output-port-specs`: exclusive `dps-out` output ports (`y`, `blk-idx`)
;;      - `.epilogue-arg-names`        : declared port symbols audited for 1-to-1 AST bijection
;;      - `.emit-epilogue-stage-w`     : open-recursive weight-tile loader (zero `shortlist?` `cond` in Core!)
;; ---------------------------------------------------------------------------

(.def (EpilogueBase. self [TransformChainMixin.])
  epilogue-id:            'linear-store
  epilogue-sram-bytes:    0
  epilogue-icache-ops:    4
  op-kind:                'linear
  pso-prefix:             "mg_qmm"
  staged-weights:         1
  bn:                     64
  n-dim-sym:              'N
  k-dim-sym:              'K
  softcap-default:        0.0
  shortlist?:             #f
  shortlist-k:            0
  .logical-n-domain:      (lambda (phys-n) phys-n)
  .resolve-logical-col:   (lambda (_L col-expr) col-expr)
  .epilogue-port-specs:   (lambda (_bm _bn _bk) '())
  .epilogue-output-port-specs:
    (lambda (bm eff-n)
      (list (list 'y 'output 'hot-gpu 'fp32 64 (port-align-up (fx* bm (fx* eff-n 4)) 64))))
  .epilogue-arg-names:    (lambda () '(x w y))
  .epilogue-args:         (lambda (_L) '())
  .row-index-expr:        (lambda (L) (.call self .resolve-logical-col L '(+ n0 lr)))
  .emit-token-id-expr:    (lambda (_L pos-sym) pos-sym)
  .emit-epilogue-stage-w:
    (lambda (L wptr ridx ndim nk64-sym kp-sym wq-sym dst-expr)
      (.call self .emit-pk-stage-w L wptr ridx ndim nk64-sym kp-sym wq-sym dst-expr))
  .emit-epilogue-stage-w-km64:
    (lambda (L wptr ridx ndim nk64-sym kp-sym wq-sym lr-sym sb-sym sb-stride)
      (emit-pk-load-w-kmajor-bk64 (.@ self qname) L wptr ridx ndim nk64-sym kp-sym wq-sym lr-sym sb-sym sb-stride))
  .emit-epilogue:         (lambda (_L) '()))

(.def (LinearStoreEpilogue. self [EpilogueBase.])
  epilogue-id:         'linear-store
  epilogue-icache-ops: 4
  op-kind:             'linear
  pso-prefix:          "mg_qmm"
  staged-weights:      1
  bn:                  64
  .epilogue-arg-names: (lambda () '(w x y))
  .epilogue-args:
    (lambda (L)
      (tile-args L
        ((ro uchar W 0) (ro float X 1) (rw float Y 2)
         (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))))
  .emit-epilogue:
    (lambda (L)
      (let* ((bm      (.@ self bm))
             (bn      (.@ self bn))
             (grid    (.@ self mma-grid))
             (km32?   (.@ self kmajor-bk32?))
             (f16?    (eq? (.@ self accum-prec) 'fp16-high-throughput))
             (src     (cond ((and km32? f16?) 'sB) (f16? 'sA) (else 'sC)))
             (xfs     (.@ self transforms)))
        (cond
          ((.@ self split-k-warps?)
           (tile-ir-stmts L
             (when-compile (not f16?)
               (decl (lptr-rw float) sC (lcast float sB)))
             (decl uint r_off (shl sg_w (u 3)))
             (mma-store c0 ,src bn (u 0) r_off)
             (mma-store c1 ,src bn (u 8) r_off)
             (barrier)
             (decl uint r (shr tid (u 4)))
             (decl uint c (bit-and tid (u 15)))
             (if (and (< r bm) (< (+ n0 c) N))
               ((if-compile f16?
                  ((decl float sv (+ (+ (f16->f32 (ref sA tid))
                                        (f16->f32 (ref sA (+ tid (u 128)))))
                                     (+ (f16->f32 (ref sA (+ tid (u 256))))
                                        (f16->f32 (ref sA (+ tid (u 384))))))))
                  ((decl float sv (+ (+ (ref sC tid)
                                        (ref sC (+ tid (u 128))))
                                     (+ (ref sC (+ tid (u 256)))
                                        (ref sC (+ tid (u 384))))))))
                (splice (emit-epilogue-transform-chain L 'sv xfs))
                (decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) sv) sv))))))
          ((and km32? (not f16?))
           (let* ((half-m  (fxquotient bm 2))
                  (ep-copy (make-coop-copy-plan (.@ self tg-threads) half-m bn 4))
                  (wr-pass
                    (lambda (r-expr c-expr)
                      (tile-ir-stmts L
                        (scope
                          (decl uint r ,r-expr)
                          (decl uint r_abs (+ r_base r))
                          (decl uint c ,c-expr)
                          (if (< r_abs bm)
                            ((decl uint nc (+ n0 c))
                             (if (<= (+ nc (u 4)) N)
                               ((decl float4 v (ld-local float4 (+ sC (+ (* r (u ,bn)) c))))
                                (splice (%emit-vec4-transform-chain L 'v xfs))
                                (decl (gptr-rw float) yp (+ Y (+ (* (call ulong (+ b0 r_abs)) (call ulong N)) (call ulong nc))))
                                (if (!= add_y (u 0))
                                  ((set! (deref-cast (gptr-rw float4) yp) (+ (deref-cast (gptr-ro float4) yp) v)))
                                  ((set! (deref-cast (gptr-rw float4) yp) v))))
                               ((for (decl uint j (u 0)) (< j (u 4)) (++ j)
                                  (if (< (+ nc j) N)
                                    ((decl ulong idx (+ (* (call ulong (+ b0 r_abs)) (call ulong N)) (call ulong (+ nc j))))
                                     (decl float sv (ref sC (+ (+ (* r (u ,bn)) c) j)))
                                     (splice (emit-epilogue-transform-chain L 'sv xfs))
                                     (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) sv) sv))))))))))))))
             (tile-ir-stmts L
               (decl (lptr-rw float) sC (lcast float sB))
               (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
                 (decl uint r_base (* pass (u ,half-m)))
                 (if (and (>= sg_m r_base) (< sg_m (+ r_base (u ,half-m))))
                   ((splice (emit-mma-grid-store-sram! L grid 'sC bn row-base: '(- sg_m r_base) row-guard: #f))))
                 (barrier)
                 (if (< r_base bm)
                   ((splice (emit-coop-row-passes! L ep-copy wr-pass))))
                 (barrier)))))
          (else
           (let* ((ep-copy (make-coop-copy-plan (.@ self tg-threads) bm bn 4))
                  (wr-pass
                    (lambda (r-expr c-expr)
                      (tile-ir-stmts L
                        (scope
                          (decl uint r ,r-expr)
                          (decl uint c ,c-expr)
                          (if (< r bm)
                            ((decl uint nc (+ n0 c))
                             (if (<= (+ nc (u 4)) N)
                               ((if-compile f16?
                                  ((decl float4 v (call float4 (ld-local half4 (+ ,src (+ (* r (u ,bn)) c))))))
                                  ((decl float4 v (ld-local float4 (+ ,src (+ (* r (u ,bn)) c))))))
                                (splice (%emit-vec4-transform-chain L 'v xfs))
                                (decl (gptr-rw float) yp (+ Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong nc))))
                                (if (!= add_y (u 0))
                                  ((set! (deref-cast (gptr-rw float4) yp) (+ (deref-cast (gptr-ro float4) yp) v)))
                                  ((set! (deref-cast (gptr-rw float4) yp) v))))
                               ((for (decl uint j (u 0)) (< j (u 4)) (++ j)
                                  (if (< (+ nc j) N)
                                    ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ nc j))))
                                     (if-compile f16?
                                       ((decl float sv (f16->f32 (ref ,src (+ (+ (* r (u ,bn)) c) j)))))
                                       ((decl float sv (ref ,src (+ (+ (* r (u ,bn)) c) j)))))
                                     (splice (emit-epilogue-transform-chain L 'sv xfs))
                                     (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) sv) sv))))))))))))))
             (tile-ir-stmts L
               (when-compile (not f16?)
                 (decl (lptr-rw float) sC (lcast float sB)))
               (splice (emit-mma-grid-store-sram! L grid src bn))
               (barrier)
               (splice (emit-coop-row-passes! L ep-copy wr-pass)))))))))

(.def (SwiGluEpilogue. self [EpilogueBase.])
  epilogue-id:         'swiglu
  epilogue-icache-ops: 6
  op-kind:             'gated-linear-unit
  pso-prefix:          "mg_glu"
  staged-weights:      2
  bn:                  32
  .epilogue-arg-names: (lambda () '(w w-up x y))
  .epilogue-args:
    (lambda (L)
      (tile-args L
        ((ro uchar Wg 0) (ro uchar Wu 1) (ro float X 2) (rw float Y 3)
         (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))))
  .emit-epilogue:
    (lambda (L)
      (let* ((bm      (.@ self bm))
             (bn      (.@ self bn))
             (grid    (.@ self mma-grid))
             (km32?   (.@ self kmajor-bk32?))
             (f16?    (eq? (.@ self accum-prec) 'fp16-high-throughput))
             (cg      (cond ((and km32? f16?) 'sBg) (f16? 'sA) (else 'sCg)))
             (cu      (cond ((and km32? f16?) 'sBu) (f16? `(+ sA (u ,(fx* bm bn)))) (else 'sCu)))
             (xfs     (.@ self transforms)))
        (if (and km32? (not f16?))
          (let* ((half-m  (fxquotient bm 2))
                 (ep-copy (make-coop-copy-plan (.@ self tg-threads) half-m bn 4))
                 (glu-pass2
                   (lambda (r-expr c-expr)
                     (tile-ir-stmts L
                       (scope
                         (decl uint r ,r-expr)
                         (decl uint r_abs (+ r_base r))
                         (decl uint c ,c-expr)
                         (if (< r_abs bm)
                           ((decl uint nc (+ n0 c))
                            (decl uint so (+ (* r (u ,bn)) c))
                            (decl float4 gv (ld-local float4 (+ sCg so)))
                            (decl float4 uv (ld-local float4 (+ sCu so)))
                            (decl float4 ov (call float4
                                              (* (call mg_act (field gv x) act_kind) (field uv x))
                                              (* (call mg_act (field gv y) act_kind) (field uv y))
                                              (* (call mg_act (field gv z) act_kind) (field uv z))
                                              (* (call mg_act (field gv w) act_kind) (field uv w))))
                            (splice (%emit-vec4-transform-chain L 'ov xfs))
                            (if (<= (+ nc (u 4)) N)
                              ((set! (deref-cast (gptr-rw float4)
                                       (+ Y (+ (* (call ulong (+ b0 r_abs)) (call ulong N)) (call ulong nc)))) ov))
                              ((for (decl uint j (u 0)) (< j (u 4)) (++ j)
                                 (if (< (+ nc j) N)
                                   ((decl float sv (* (call mg_act (ref sCg (+ so j)) act_kind)
                                                      (ref sCu (+ so j))))
                                    (splice (emit-epilogue-transform-chain L 'sv xfs))
                                    (set! (ref Y (+ (* (call ulong (+ b0 r_abs)) (call ulong N)) (call ulong (+ nc j)))) sv)))))))))))))
            (tile-ir-stmts L
              (decl (lptr-rw float) sCg (lcast float sBg))
              (decl (lptr-rw float) sCu (lcast float sBu))
              (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
                (decl uint r_base (* pass (u ,half-m)))
                (if (and (>= sg_m r_base) (< sg_m (+ r_base (u ,half-m))))
                  ((splice (emit-mma-grid-dual-store-sram! L grid 'sCg 'sCu bn row-base: '(- sg_m r_base) row-guard: #f))))
                (barrier)
                (if (< r_base bm)
                  ((splice (emit-coop-row-passes! L ep-copy glu-pass2))))
                (barrier))))
          (let* ((ep-copy (make-coop-copy-plan (.@ self tg-threads) bm bn 4))
                 (glu-pass
                   (lambda (r-expr c-expr)
                     (tile-ir-stmts L
                       (scope
                         (decl uint r ,r-expr)
                         (decl uint c ,c-expr)
                         (if (< r bm)
                           ((decl uint nc (+ n0 c))
                            (decl uint so (+ (* r (u ,bn)) c))
                            (if-compile f16?
                              ((decl float4 gv (call float4 (ld-local half4 (+ ,cg so))))
                               (decl float4 uv (call float4 (ld-local half4 (+ ,cu so)))))
                              ((decl float4 gv (ld-local float4 (+ ,cg so)))
                               (decl float4 uv (ld-local float4 (+ ,cu so)))))
                            (decl float4 ov (call float4
                                              (* (call mg_act (field gv x) act_kind) (field uv x))
                                              (* (call mg_act (field gv y) act_kind) (field uv y))
                                              (* (call mg_act (field gv z) act_kind) (field uv z))
                                              (* (call mg_act (field gv w) act_kind) (field uv w))))
                            (splice (%emit-vec4-transform-chain L 'ov xfs))
                            (if (<= (+ nc (u 4)) N)
                              ((set! (deref-cast (gptr-rw float4)
                                       (+ Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong nc)))) ov))
                              ((for (decl uint j (u 0)) (< j (u 4)) (++ j)
                                 (if (< (+ nc j) N)
                                   ((if-compile f16?
                                      ((decl float sv (* (call mg_act (f16->f32 (ref ,cg (+ so j))) act_kind)
                                                         (f16->f32 (ref ,cu (+ so j))))))
                                      ((decl float sv (* (call mg_act (ref ,cg (+ so j)) act_kind)
                                                         (ref ,cu (+ so j))))))
                                    (splice (emit-epilogue-transform-chain L 'sv xfs))
                                    (set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ nc j)))) sv)))))))))))))
            (tile-ir-stmts L
              (when-compile (not f16?)
                (decl (lptr-rw float) sCg (lcast float sBg))
                (decl (lptr-rw float) sCu (lcast float sBu)))
              (splice (emit-mma-grid-dual-store-sram! L grid cg cu bn))
              (barrier)
              (splice (emit-coop-row-passes! L ep-copy glu-pass))))))))

(.def (WarpArgmaxEpilogue. self [EpilogueBase.])
  epilogue-id:         'warp-argmax
  epilogue-icache-ops: 7
  op-kind:             'lm-head
  pso-prefix:          "mg_lmhead"
  staged-weights:      1
  bn:                  64
  n-dim-sym:           'V
  k-dim-sym:           'H
  shortlist?:          #f
  .epilogue-output-port-specs:
    (lambda (bm eff-n)
      (let* ((n-blks (fxmax 1 (fxquotient (fx+ eff-n 63) 64)))
             (val-b  (port-align-up (fx* bm (fx* n-blks 4)) 64))
             (idx-b  (port-align-up (fx* bm (fx* n-blks 4)) 64)))
        (list (list 'y       'output 'hot-gpu 'fp32 64 val-b)
              (list 'blk-idx 'output 'hot-gpu 'u32  64 idx-b))))
  .epilogue-arg-names: (lambda () '(w x y blk-idx))
  .epilogue-args:
    (lambda (L)
      (tile-args L
        ((ro uchar W 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
         (const uint V 4) (const uint H 5) (const uint B 6)
         (const float softcap 7) (const uint n_blks 8))))
  .emit-epilogue:
    (lambda (L)
      (let* ((bm     (.@ self bm))
             (bn     (.@ self bn))
             (warps  (.@ self warps))
             (grid   (.@ self mma-grid))
             (km32?  (.@ self kmajor-bk32?))
             (f16?   (eq? (.@ self accum-prec) 'fp16-high-throughput))
             (src    (cond ((and km32? f16?) 'sB) (f16? 'sA) (else 'sC)))
             (passes (let lp ((p 0) (acc '()))
                       (if (fx>= p bm) (reverse acc) (lp (fx+ p warps) (cons p acc)))))
             (xfs    (.@ self transforms)))
        (if (and km32? (not f16?))
          (let* ((half-m  (fxquotient bm 2))
                 (passes2 (let lp ((p 0) (acc '()))
                            (if (fx>= p half-m) (reverse acc) (lp (fx+ p warps) (cons p acc))))))
            (tile-ir-stmts L
              (decl (lptr-rw float) sC (lcast float sB))
              (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
                (decl uint r_base (* pass (u ,half-m)))
                (if (and (>= sg_m r_base) (< sg_m (+ r_base (u ,half-m))))
                  ((splice (emit-mma-grid-store-sram! L grid 'sC bn row-base: '(- sg_m r_base) row-guard: #f))))
                (barrier)
                (for-unroll (poff passes2)
                  (if (< (+ r_base ,(if (fx= poff 0) 'sg `(+ sg (u ,poff)))) bm)
                    ((decl uint r_loc ,(if (fx= poff 0) 'sg `(+ sg (u ,poff))))
                     (decl uint r_abs (+ r_base r_loc))
                     (decl uint ro (* r_loc (u ,bn)))
                     (decl float lv (neg (f 1e+30)))
                     (decl uint  li (u 0))
                     (decl uint  i0 (+ n0 lane))
                     (if (< i0 V)
                       ((decl float v0 (ref sC (+ ro lane)))
                        (splice (emit-epilogue-transform-chain L 'v0 xfs))
                        (if (> softcap (f 0.0))
                          ((set! v0 (* softcap (call tanh (call clamp (/ v0 softcap) (neg (f 20.0)) (f 20.0)))))))
                        (set! lv v0)
                        (set! li ,(.call self .emit-token-id-expr L 'i0))))
                     (when-compile (fx> bn 32)
                       (decl uint i1 (+ i0 (u 32)))
                       (if (< i1 V)
                         ((decl float v1 (ref sC (+ (+ ro lane) (u 32))))
                          (splice (emit-epilogue-transform-chain L 'v1 xfs))
                          (if (> softcap (f 0.0))
                            ((set! v1 (* softcap (call tanh (call clamp (/ v1 softcap) (neg (f 20.0)) (f 20.0)))))))
                          (if (> v1 lv)
                            ((set! lv v1)
                             (set! li ,(.call self .emit-token-id-expr L 'i1)))))))
                     (decl float gmax (warp-max lv))
                     (decl uint  cand (?: (== lv gmax) li (u 4294967295)))
                     (decl uint  win  (warp-min cand))
                     (if (== lane (u 0))
                       ((decl ulong oi (+ (* (call ulong (+ b0 r_abs)) (call ulong n_blks)) (call ulong (gid-x))))
                        (set! (ref blk_val oi) gmax)
                        (set! (ref blk_idx oi) win))))))
                (barrier))))
          (tile-ir-stmts L
            (when-compile (not f16?)
              (decl (lptr-rw float) sC (lcast float sB)))
            (splice (emit-mma-grid-store-sram! L grid src bn))
            (barrier)
            (for-unroll (poff passes)
              (if (< ,(if (fx= poff 0) 'sg `(+ sg (u ,poff))) bm)
                ((decl uint r ,(if (fx= poff 0) 'sg `(+ sg (u ,poff))))
                 (decl uint ro (* r (u ,bn)))
                 (decl float lv (neg (f 1e+30)))
                 (decl uint  li (u 0))
                 (decl uint  i0 (+ n0 lane))
                 (if (< i0 V)
                   ((if-compile f16?
                      ((decl float v0 (f16->f32 (ref ,src (+ ro lane)))))
                      ((decl float v0 (ref ,src (+ ro lane)))))
                    (splice (emit-epilogue-transform-chain L 'v0 xfs))
                    (if (> softcap (f 0.0))
                      ((set! v0 (* softcap (call tanh (call clamp (/ v0 softcap) (neg (f 20.0)) (f 20.0)))))))
                    (set! lv v0)
                    (set! li ,(.call self .emit-token-id-expr L 'i0))))
                 (when-compile (fx> bn 32)
                   (decl uint i1 (+ i0 (u 32)))
                   (if (< i1 V)
                     ((if-compile f16?
                        ((decl float v1 (f16->f32 (ref ,src (+ (+ ro lane) (u 32))))))
                        ((decl float v1 (ref ,src (+ (+ ro lane) (u 32))))))
                      (splice (emit-epilogue-transform-chain L 'v1 xfs))
                      (if (> softcap (f 0.0))
                        ((set! v1 (* softcap (call tanh (call clamp (/ v1 softcap) (neg (f 20.0)) (f 20.0)))))))
                      (if (> v1 lv)
                        ((set! lv v1)
                         (set! li ,(.call self .emit-token-id-expr L 'i1)))))))
                 (decl float gmax (warp-max lv))
                 (decl uint  cand (?: (== lv gmax) li (u 4294967295)))
                 (decl uint  win  (warp-min cand))
                 (if (== lane (u 0))
                   ((decl ulong oi (+ (* (call ulong (+ b0 r)) (call ulong n_blks)) (call ulong (gid-x))))
                    (set! (ref blk_val oi) gmax)
                    (set! (ref blk_idx oi) win)))))))))))

(.def (SoftcapArgmaxEpilogue. self [WarpArgmaxEpilogue.])
  epilogue-id:     'softcap-argmax
  softcap-default: 30.0)

(.def (ClosedSetShortlistEpilogue. self [WarpArgmaxEpilogue.])
  epilogue-id:         'closed-set-shortlist
  epilogue-icache-ops: 8
  pso-prefix:          "mg_lmhead_shortlist_r1"
  shortlist?:          #t
  shortlist-k:         64
  .logical-n-domain:
    (lambda (phys-n)
      (let ((sk (.@ self shortlist-k)))
        (if (and (fixnum? sk) (fx> sk 0))
          (fxmin phys-n sk)
          phys-n)))
  .resolve-logical-col:
    (lambda (_L col-expr)
      `(?: (< ,col-expr ,(.@ self n-dim-sym)) (ref cand_ids ,col-expr) (u 0)))
  .epilogue-port-specs:
    (lambda (_bm eff-n _bk)
      (let ((k-cnt (fxmax eff-n (.@ self shortlist-k))))
        (list (list 'cand-ids 'index 'hot-gpu 'u32 64 (port-align-up (fx* k-cnt 4) 64)))))
  .epilogue-arg-names:
    (lambda () '(w x cand-ids y blk-idx))
  .epilogue-args:
    (lambda (L)
      (tile-args L
        ((ro uchar W 0) (ro float X 1) (ro uint cand_ids 2)
         (rw float blk_val 3) (rw uint blk_idx 4)
         (const uint V 5) (const uint H 6) (const uint B 7)
         (const float softcap 8) (const uint n_blks 9))))
  .row-index-expr:     (lambda (L) (.call self .resolve-logical-col L '(+ n0 lr)))
  .emit-token-id-expr: (lambda (_L pos-sym) `(ref cand_ids ,pos-sym))
  .emit-epilogue-stage-w:
    (lambda (L wptr ridx ndim nk64-sym kp-sym wq-sym dst-expr)
      (let (sk (.@ self stride-k))
        (tile-ir-stmts L
          (if (< (+ n0 lr) ,ndim)
            ((splice (.call self .emit-pk-stage-w L wptr ridx '(u 1073741824) nk64-sym kp-sym wq-sym dst-expr)))
            ((for (decl uint zi (u 0)) (< zi (u 16)) (++ zi)
               (set! (ref sB (+ (* lr (u ,sk)) (+ (* ,wq-sym (u 16)) zi))) (f16-lit 0.0))))))))
  .emit-epilogue-stage-w-km64:
    (lambda (L wptr ridx ndim nk64-sym kp-sym wq-sym lr-sym sb-sym sb-stride)
      (emit-pk-load-w-kmajor-bk64 (.@ self qname) L wptr ridx '(u 1073741824) nk64-sym kp-sym wq-sym lr-sym sb-sym sb-stride
                                  guard-expr: `(< (+ n0 ,lr-sym) ,ndim))))

;; muse-spark Tile-Level Cross-GPU NVLink Direct Store / RoCE RDMA Put Epilogue:
;; Eliminates standalone global All-to-All / NCCL kernel launches by writing each
;; completed tile directly into peer-mapped VRAM (`peer_dst`) and ringing a
;; per-tile atomic arrival counter (`peer_sig[gid_x]`) at tile epilogue time.
(.def (PeerDirectStoreEpilogue. self [LinearStoreEpilogue.])
  epilogue-id:         'peer-direct-store
  epilogue-icache-ops: 8
  pso-prefix:          "mg_qmm_p2p"
  .epilogue-output-port-specs:
    (lambda (bm eff-n)
      (let ((out-b (port-align-up (fx* bm (fx* eff-n 4)) 64))
            (sig-b (port-align-up (fx* (fxmax 1 (fxquotient (fx+ eff-n 63) 64)) 4) 64)))
        (list (list 'y        'output 'hot-gpu 'fp32 64 out-b)
              (list 'peer-dst 'output 'hot-gpu 'fp32 64 out-b)
              (list 'peer-sig 'output 'hot-gpu 'u32  64 sig-b))))
  .epilogue-arg-names:
    (lambda () '(w x y peer-dst peer-sig))
  .epilogue-args:
    (lambda (L)
      (let (( sig-arg (.call L .buf-arg (.call L .atomic-u32-ptr) 'peer_sig 4)))
        (tile-args L
          ((ro uchar W 0) (ro float X 1) (rw float Y 2) (rw float peer_dst 3)
           (splice-args (list sig-arg))
           (const uint N 5) (const uint K 6) (const uint B 7) (const uint add_y 8)))))
  .emit-epilogue:
    (lambda (L)
      (let* ((bm      (.@ self bm))
             (bn      (.@ self bn))
             (grid    (.@ self mma-grid))
             (ep-copy (make-coop-copy-plan (.@ self tg-threads) bm bn 4))
             (f16?    (eq? (.@ self accum-prec) 'fp16-high-throughput))
             (src     (if f16? 'sA 'sC))
             (xfs     (.@ self transforms))
             (p2p-pass
               (lambda (r-expr c-expr)
                 (tile-ir-stmts L
                   (scope
                     (decl uint r ,r-expr)
                     (decl uint c ,c-expr)
                     (if (< r bm)
                       ((decl uint nc (+ n0 c))
                        (if (<= (+ nc (u 4)) N)
                          ((if-compile f16?
                             ((decl float4 v (call float4 (ld-local half4 (+ ,src (+ (* r (u ,bn)) c))))))
                             ((decl float4 v (ld-local float4 (+ ,src (+ (* r (u ,bn)) c))))))
                           (splice (%emit-vec4-transform-chain L 'v xfs))
                           (decl ulong off (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong nc)))
                           (decl (gptr-rw float) yp (+ Y off))
                           (decl (gptr-rw float) pp (+ peer_dst off))
                           (decl float4 out_v (?: (!= add_y (u 0)) (+ (deref-cast (gptr-ro float4) yp) v) v))
                           (set! (deref-cast (gptr-rw float4) yp) out_v)
                           (set! (deref-cast (gptr-rw float4) pp) out_v))
                          ((for (decl uint j (u 0)) (< j (u 4)) (++ j)
                             (if (< (+ nc j) N)
                               ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ nc j))))
                                (if-compile f16?
                                  ((decl float sv (f16->f32 (ref ,src (+ (+ (* r (u ,bn)) c) j)))))
                                  ((decl float sv (ref ,src (+ (+ (* r (u ,bn)) c) j)))))
                                (splice (emit-epilogue-transform-chain L 'sv xfs))
                                (decl float out_s (?: (!= add_y (u 0)) (+ (ref Y idx) sv) sv))
                                (set! (ref Y idx) out_s)
                                (set! (ref peer_dst idx) out_s)))))))))))))
        (tile-ir-stmts L
          (when-compile (not f16?)
            (decl (lptr-rw float) sC (lcast float sB)))
          (splice (emit-mma-grid-store-sram! L grid src bn))
          (barrier)
          (splice (emit-coop-row-passes! L ep-copy p2p-pass))
          (barrier)
          (if (== tid (u 0))
            ((expr-stmt (atomic-add-u32 (+ peer_sig (gid-x)) (u 1))))))))
  .eval-epilogue-row:
    (lambda (vals add-y? n out-row env)
      (let* ((p-ent (and (list? env) (assq 'peer-dst env)))
             (peer  (and p-ent (cdr p-ent))))
        (let lp ((xs vals) (i 0))
          (when (and (pair? xs) (fx< i n))
            (let* ((v0 (car xs))
                   (v  (if add-y? (+ (vector-ref out-row i) v0) v0)))
              (vector-set! out-row i v)
              (when (and (vector? peer) (fx< i (vector-length peer)))
                (vector-set! peer i v)))
            (lp (cdr xs) (fx+ i 1)))))))

(def (resolve-epilogue-proto (id : :symbol))
  (case id
    ((linear-store)         LinearStoreEpilogue.)
    ((swiglu)               SwiGluEpilogue.)
    ((warp-argmax)          WarpArgmaxEpilogue.)
    ((softcap-argmax)       SoftcapArgmaxEpilogue.)
    ((closed-set-shortlist) ClosedSetShortlistEpilogue.)
    ((peer-direct-store)    PeerDirectStoreEpilogue.)
    (else #f)))

;; ---------------------------------------------------------------------------
;; 6. Pure Algebraic Hardware-Agnostic Schedule Mixins (`ScheduleProfileBase.`)
;;    Device/host mapping belongs in `profiles/` & `runtime/decode/platforms/`,
;;    never hardcoded inside the pure tile pipeline engine!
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
