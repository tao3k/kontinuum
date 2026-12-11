;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; First-Class POO Tile Operator Prototype Lattice & Single-Source-of-Truth
;;; Registry (`kernel/tile-pipeline/tile-op-prototypes.ss`).
;;;
;;; Pure Native POO Composition (`.mix` C3-MRO + `.cc` override, ZERO nested
;;; indirection, ZERO custom composition wrapper, ZERO MOP, ZERO `Any`):
;;;   (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8Pad4Schedule.
;;;         LinearStoreEpilogue. PairedKVerifyMatrixOp.)
;;;
;;; Every operator prototype satisfies `TileOpContract` (composable `Record`
;;; contract) and unifies 5-backend GPU Tile AST emission (`TileLoweringBase.`)
;;; with algebraic Roofline/SRAM/Occupancy descriptors (`tile-dispatch-solver`).
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .call .mix .cc)
        (only-in :clan/poo/type validate element?)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/tile-op-mixins
        :tao3k/kontinuum/kernel/tile-schedule/tile-engine-contract)

(export
  (import: :tao3k/kontinuum/kernel/tile-pipeline/tile-op-mixins)
  TileOpBase.
  PairedKVerifyMatrixOp.
  PairedKMegaMatrixOp.
  ZeroShiftHoistedGemvOp.
  RecurrentGdnTileOp.
  AttentionSuperTileOp.
  tile-op-content-key
  validate-tile-op
  +paired-k-verify-op-catalog+
  +paired-k-shortlist-op-catalog+
  +paired-k-mega-op-catalog+
  +zshift-hoisted-op-catalog+
  tile-op-catalog-descriptors
  emit-tile-op-catalog-ast)

;; ---------------------------------------------------------------------------
;; 1. Deterministic Content-Addressed Key (64-bit FNV-1a over canonical tuple)
;; ---------------------------------------------------------------------------

(def (%fnv1a-str (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0) (h #xcbf29ce484222325))
      (if (fx>= i n)
        (number->string (bitwise-and h #xfffffffffffffff) 16)
        (let* ((b  (char->integer (string-ref s i)))
               (h1 (bitwise-xor h b))
               (h2 (bitwise-and (* h1 #x100000001b3) #xffffffffffffffff)))
          (lp (fx+ i 1) h2))))))

(def (tile-op-content-key op) => :string
  (let ((sig (string-append
               (symbol->string (.@ op op-family)) "|"
               (symbol->string (.@ op epilogue-id)) "|"
               (.@ op qname) "|"
               (number->string (.@ op bm)) "x"
               (number->string (.@ op bn)) "x"
               (number->string (.@ op bk)) "+p"
               (number->string (.@ op bank-pad)) "w"
               (number->string (.@ op warps)) "|"
               (symbol->string (.@ op accum-prec)) "|"
               (call-with-output-string (lambda (p) (write (.@ op transforms) p))))))
    (%fnv1a-str sig)))

(def (validate-tile-op op)
  (validate TileOpContract op))

;; ---------------------------------------------------------------------------
;; 2. Core POO Tile Operator Prototypes (Native `.mix` C3 Inheritance!)
;; ---------------------------------------------------------------------------

(.def (TileOpBase. self [PrecisionBase. QuantizerBase. ScheduleProfileBase. EpilogueBase.])
  op-family:              'paired-k-verify
  feature-name:           'paired-k-zerospill-mma
  tile-family:            'compact-sram-mma
  warp-size:              32
  batch-coverage-mode:    'multi-pass-tiled
  requires-half-staging?: #t
  uses-matrix-engine?:    #t
  custom-tag:             #f
  ;; Auto-derived algebraic physics & canonical identity (recomputed on any `.mix`/`.cc`!)
  stride-k:        (fx+ (.@ self bk) (.@ self bank-pad))
  tg-threads:      (fx* (.@ self warps) (.@ self warp-size))
  operand-a-reuse: (if (fx= (.@ self staged-weights) 2) 2 4)
  impl-name:       (if (eq? (.@ self accum-prec) 'fp16-high-throughput)
                     'paired-k-zerospill-verify-mma-fp16
                     'paired-k-zerospill-verify-mma-fp32)
  sram-bytes:      (compute-tile-sram-bytes
                     (.@ self tile-family) (.@ self bm) (.@ self bn) (.@ self bk)
                     (.@ self bank-pad) (.@ self staged-weights) 2)
  live-mmas:       (compute-live-mma-accumulators
                     (.@ self tile-family) (.@ self bm) (.@ self bn) (.@ self warps)
                     (.@ self staged-weights) 8 8 (.@ self accum-prec))
  content-key:     (tile-op-content-key self)
  pso-name:        (let* ((tag  (if (eq? (.@ self accum-prec) 'fp16-high-throughput) "f16" "f32"))
                          (base (string-append (.@ self pso-prefix) "_pk_v"
                                               (number->string (.@ self bm)) "_"
                                               tag "_" (.@ self qname)))
                          (ct   (.@ self custom-tag)))
                     (cond
                       (ct (string-append base "_" ct))
                       ((pair? (.@ self transforms))
                        (string-append base "_c" (substring (.@ self content-key) 0 8)))
                       (else base)))
  .to-descriptor:
    (lambda ()
      (make-algebraic-tile-descriptor
        (.@ self feature-name) (.@ self impl-name) (.@ self tile-family)
        (.@ self op-kind) (.@ self dtype-sym) (.@ self pso-name)
        (.@ self bm) (.@ self bn) (.@ self bk) (.@ self tg-threads)
        stripe-n: (.@ self bn)
        bank-pad: (.@ self bank-pad)
        staged-weights: (.@ self staged-weights)
        warps-per-tg: (.@ self warps)
        accumulator-precision: (.@ self accum-prec)
        operand-a-reuse: (.@ self operand-a-reuse)
        batch-coverage-mode: (.@ self batch-coverage-mode)
        min-batch: (.@ self min-batch)
        max-batch: (.@ self max-batch)
        requires-half-staging?: (.@ self requires-half-staging?)
        uses-matrix-engine?: (.@ self uses-matrix-engine?)))
  .emit-ast:
    (lambda (L)
      (error "TileOpBase.: abstract .emit-ast must be overridden" (.@ self op-family))))

;; Unified Narrow-M Verify Matrix-Engine Prototype (`Linear`, `SwiGLU`, `LMHead`, `ClosedSetShortlist`).
(.def (PairedKVerifyMatrixOp. self [TileOpBase.])
  op-family: 'paired-k-verify
  .emit-load-sa:
    (lambda (L x-sym k-sym)
      (let* ((bm   (.@ self bm))
             (sk   (.@ self stride-k))
             (m32? (fx= bm 32))
             (one-pass
               (lambda (r-expr)
                 (tile-ir-stmts L
                   (if (and (< ,r-expr bm) (< (+ k0 mc4) ,k-sym))
                     ((st-local half4 (+ sA (+ (* ,r-expr (u ,sk)) mc4))
                        (f32x4->f16x4
                          (ld-ro float4
                            (+ (+ ,x-sym (* (call ulong (+ b0 ,r-expr)) (call ulong ,k-sym)))
                               (+ k0 mc4))))))
                     ((st-local half4 (+ sA (+ (* ,r-expr (u ,sk)) mc4))
                        (call half4 (f16-lit 0.0)))))))))
        (cond
          ((fx= bm 8) (tile-ir-stmts L (if (< tid (u 128)) ((splice (one-pass 'mr0))))))
          (m32?       (append (one-pass 'mr0) (one-pass '(+ mr0 (u 16)))))
          (else       (one-pass 'mr0)))))
  .emit-ast:
    (lambda (L)
      (let* ((bm    (.@ self bm))
             (bn    (.@ self bn))
             (sk    (.@ self stride-k))
             (m8?   (fx= bm 8))
             (m32?  (fx= bm 32))
             (f16?  (eq? (.@ self accum-prec) 'fp16-high-throughput))
             (dual? (fx= (.@ self staged-weights) 2))
             (ndim  (.@ self n-dim-sym))
             (kdim  (.@ self k-dim-sym))
             (ridx  (.call self .row-index-expr L))
             (nm    (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((splice-args (.call self .epilogue-args L)))
          (decl uint n0 (* (gid-x) (u ,bn)))
          (decl uint b0 (* (gid-y) (u ,bm)))
          (if (or (>= n0 ,ndim) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,bm) (- B b0)))
          (decl uint nk64 (shr ,kdim (u 6)))
          (local-array half sA (* bm sk))
          (if-compile dual?
            ((local-array half sBg (* bn sk))
             (local-array half sBu (* bn sk)))
            ((local-array half sB  (* bn sk))))
          (if-compile dual?
            ((if-compile m8?
               ((mma-acc-typed f16? c0)
                (decl uint is_u_sg (shr sg (u 2)))
                (decl uint sg_n (* (bit-and sg (u 3)) (u 8))))
               ((if-compile m32?
                  ((mma-acc-typed f16? g0)
                   (mma-acc-typed f16? g1)
                   (mma-acc-typed f16? u0)
                   (mma-acc-typed f16? u1)
                   (decl uint sg_m (* (shr sg (u 1)) (u 8)))
                   (decl uint sg_n (* (bit-and sg (u 1)) (u 16))))
                  ((mma-acc-typed f16? g0)
                   (mma-acc-typed f16? u0)
                   (decl uint sg_m (* (shr sg (u 2)) (u 8)))
                   (decl uint sg_n (* (bit-and sg (u 3)) (u 8))))))))
            ((if-compile m8?
               ((mma-acc-typed f16? c0)
                (decl uint sg_n (* sg (u 8))))
               ((if-compile m32?
                  ((mma-acc-typed f16? c0)
                   (mma-acc-typed f16? c1)
                   (mma-acc-typed f16? c2)
                   (mma-acc-typed f16? c3)
                   (decl uint sg_m (* (shr sg (u 1)) (u 8)))
                   (decl uint sg_n (* (bit-and sg (u 1)) (u 32))))
                  ((mma-acc-typed f16? c0)
                   (mma-acc-typed f16? c1)
                   (decl uint sg_m (* (shr sg (u 2)) (u 8)))
                   (decl uint sg_n (* (bit-and sg (u 3)) (u 16)))))))))
          (decl uint mr0 (shr tid (u 4)))
          (decl uint mc4 (shl (bit-and tid (u 15)) (u 2)))
          (if-compile dual?
            ((decl uint is_up (shr tid (u 7)))
             (decl uint t128  (bit-and tid (u 127)))
             (decl uint lr    (shr t128 (u 2)))
             (decl uint wq    (bit-and t128 (u 3)))
             (decl (gptr-ro uchar) wptr (?: (== is_up (u 0)) Wg Wu))
             (decl (lptr-rw half)  wdst (?: (== is_up (u 0)) sBg sBu)))
            ((decl uint lr (shr tid (u 2)))
             (decl uint wq (bit-and tid (u 3)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (u 6)))
            (splice (.call self .emit-load-sa L 'X kdim))
            (if-compile dual?
              ((splice (.call self .emit-pk-stage-w L 'wptr ridx ndim 'nk64 'kp 'wq `(+ wdst (* lr (u ,sk))))))
              ((if-compile (.@ self shortlist?)
                 ((if (< (+ n0 lr) ,ndim)
                    ((splice (.call self .emit-pk-stage-w L 'W ridx '(u 1073741824) 'nk64 'kp 'wq `(+ sB (* lr (u ,sk))))))
                    ((for (decl uint zi (u 0)) (< zi (u 16)) (++ zi)
                       (set! (ref sB (+ (* lr (u ,sk)) (+ (* wq (u 16)) zi))) (f16-lit 0.0))))))
                 ((splice (.call self .emit-pk-stage-w L 'W ridx ndim 'nk64 'kp 'wq `(+ sB (* lr (u ,sk)))))))))
            (barrier)
            (if-compile dual?
              ((if-compile m8?
                 ((if (== is_u_sg (u 0))
                    ((pragma-unroll)
                     (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                       (mma-frag a0) (mma-frag b0)
                       (mma-load a0 sA sk kk (u 0) #f)
                       (mma-load b0 sBg sk kk sg_n #t)
                       (mma-mulacc c0 a0 b0)))
                    ((pragma-unroll)
                     (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                       (mma-frag a0) (mma-frag b0)
                       (mma-load a0 sA sk kk (u 0) #f)
                       (mma-load b0 sBu sk kk sg_n #t)
                       (mma-mulacc c0 a0 b0)))))
                 ((if-compile m32?
                    ((if (< sg_m bm)
                       ((pragma-unroll)
                        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                          (mma-frag a0) (mma-frag bg0) (mma-frag bg1) (mma-frag bu0) (mma-frag bu1)
                          (mma-load a0 sA sk kk sg_m #f)
                          (mma-load bg0 sBg sk kk sg_n #t)
                          (mma-load bg1 sBg sk kk (+ sg_n (u 8)) #t)
                          (mma-load bu0 sBu sk kk sg_n #t)
                          (mma-load bu1 sBu sk kk (+ sg_n (u 8)) #t)
                          (mma-mulacc g0 a0 bg0) (mma-mulacc g1 a0 bg1)
                          (mma-mulacc u0 a0 bu0) (mma-mulacc u1 a0 bu1)))))
                    ((if (< sg_m bm)
                       ((pragma-unroll)
                        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                          (mma-frag a0) (mma-frag bg0) (mma-frag bu0)
                          (mma-load a0 sA sk kk sg_m #f)
                          (mma-load bg0 sBg sk kk sg_n #t)
                          (mma-load bu0 sBu sk kk sg_n #t)
                          (mma-mulacc g0 a0 bg0)
                          (mma-mulacc u0 a0 bu0)))))))))
              ((if-compile m8?
                 ((pragma-unroll)
                  (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                    (mma-frag a0) (mma-frag b0)
                    (mma-load a0 sA sk kk (u 0) #f)
                    (mma-load b0 sB sk kk sg_n #t)
                    (mma-mulacc c0 a0 b0)))
                 ((if-compile m32?
                    ((if (< sg_m bm)
                       ((pragma-unroll)
                        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                          (mma-frag a0) (mma-frag b0) (mma-frag b1)
                          (mma-load a0 sA sk kk sg_m #f)
                          (mma-load b0 sB sk kk sg_n #t)
                          (mma-load b1 sB sk kk (+ sg_n (u 8)) #t)
                          (mma-mulacc c0 a0 b0) (mma-mulacc c1 a0 b1)
                          (mma-load b0 sB sk kk (+ sg_n (u 16)) #t)
                          (mma-load b1 sB sk kk (+ sg_n (u 24)) #t)
                          (mma-mulacc c2 a0 b0) (mma-mulacc c3 a0 b1)))))
                    ((if (< sg_m bm)
                       ((pragma-unroll)
                        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
                          (mma-frag a0) (mma-frag b0) (mma-frag b1)
                          (mma-load a0 sA sk kk sg_m #f)
                          (mma-load b0 sB sk kk sg_n #t)
                          (mma-load b1 sB sk kk (+ sg_n (u 8)) #t)
                          (mma-mulacc c0 a0 b0)
                          (mma-mulacc c1 a0 b1))))))))))
            (barrier))
          (splice (.call self .emit-epilogue L))))))

;; BM=64 Mega-Wave Prefill Prototype.
(.def (PairedKMegaMatrixOp. self [TileOpBase.])
  op-family: 'paired-k-mega
  impl-name: (if (eq? (.@ self accum-prec) 'fp16-high-throughput)
               'paired-k-zerospill-mma-fp16
               'paired-k-zerospill-mma-fp32)
  pso-name:  (let ((tag (if (eq? (.@ self accum-prec) 'fp16-high-throughput) "f16" "f32")))
               (string-append (.@ self pso-prefix) "_pk_m64_" tag "_" (.@ self qname))))

;; B=1/2/4 Compressed-Weight Zero-Shift Hoisted GEMV Prototype.
(.def (ZeroShiftHoistedGemvOp. self [TileOpBase.])
  op-family:              'zero-shift-hoisted
  feature-name:           'compressed-weight-zero-shift-tiles
  tile-family:            'zero-shift-hoisted-gemv
  batch-coverage-mode:    'exact-single-pass
  requires-half-staging?: #f
  uses-matrix-engine?:    #f
  impl-name:              'two-lane-coalesced-hoisted-nibble-gemv
  operand-a-reuse:        (if (fx= (.@ self bm) 1) 1 4)
  pso-name:               (string-append (.@ self pso-prefix) "_zshift_"
                                         (.@ self qname) "_m" (number->string (.@ self bm))))

;; First-Class Recurrent GDN / SSM Prototype.
(.def (RecurrentGdnTileOp. self [TileOpBase.])
  op-family: 'recurrent-gdn feature-name: 'fused-gdn-recurrence
  tile-family: 'register-specialized-gemv
  head-dim: 128 unroll-float4s: 8 chunk-size: 8
  bm: 1 bn: 128 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 1
  requires-half-staging?: #f uses-matrix-engine?: #f
  reg-floats-per-lane: (fx* 4 (.@ self unroll-float4s))
  pso-name: (string-append "mg_gdn_rec_d" (number->string (.@ self head-dim))
                           "_c" (number->string (.@ self chunk-size))))

;; First-Class Epistemic Super32 Attention Prototype.
(.def (AttentionSuperTileOp. self [TileOpBase.])
  op-family: 'epistemic-super-attention feature-name: 'sram-q-flash-super-attention
  tile-family: 'compact-sram-mma
  head-dim: 128 super-stride: 32 sram-q-rows: 16
  bm: 16 bn: 64 bk: 128 bank-pad: 4 warps: 4 min-batch: 1 max-batch: 4096
  pso-name: (string-append "mg_super_attn_d" (number->string (.@ self head-dim))
                           "_s" (number->string (.@ self super-stride))))

;; ---------------------------------------------------------------------------
;; 3. Native `.mix` / `.cc` Canonical Single-Source-of-Truth Catalogs
;; ---------------------------------------------------------------------------

(def (%mix-verify-catalog ep quants profs)
  (apply append
    (map (lambda (prof)
           (apply append
             (map (lambda (prec-m)
                    (map (lambda (q)
                           (.mix prec-m q prof ep PairedKVerifyMatrixOp.))
                         quants))
                  (list Fp16HighThroughput. Fp32ZeroUlp.))))
         profs)))

(def +paired-k-verify-op-catalog+
  (let ((profs    (list NarrowVerify8Pad4Schedule. NarrowVerify16Pad4Schedule. NarrowVerify32Pad4Schedule.))
        (lm-profs (list NarrowVerify8Pad4Schedule.
                        NarrowVerify16Pad4Schedule.
                        (.cc NarrowVerify32Pad4Schedule. max-batch: 4096))))
    (append
      (%mix-verify-catalog LinearStoreEpilogue.
        (list QuantQ4_0. QuantQ8_0. QuantQ4_K. QuantQ5_K. QuantQ6_K.) profs)
      (%mix-verify-catalog SwiGluEpilogue.
        (list QuantQ4_0. QuantQ8_0.) profs)
      (%mix-verify-catalog WarpArgmaxEpilogue.
        (list QuantQ4_0. QuantQ6_K.) lm-profs))))

(def +paired-k-shortlist-op-catalog+
  (list
    (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8Pad4Schedule. ClosedSetShortlistEpilogue. PairedKVerifyMatrixOp.)
    (.mix Fp16HighThroughput. QuantQ6_K. NarrowVerify8Pad4Schedule. ClosedSetShortlistEpilogue. PairedKVerifyMatrixOp.)))

(def (%mix-mega-catalog ep quants)
  (apply append
    (map (lambda (q)
           (map (lambda (prec-m)
                  (.mix prec-m q MegaPrefill64Schedule. ep PairedKMegaMatrixOp.))
                (list Fp16HighThroughput. Fp32ZeroUlp.)))
         quants)))

(def (%mix-moe-mega-catalog ep kind pso-pfx quants)
  (apply append
    (map (lambda (q)
           (map (lambda (prec-m)
                  (let* ((tag (if (eq? (.@ prec-m accum-prec) 'fp16-high-throughput) "f16" "f32"))
                         (nm  (string-append pso-pfx tag "_" (.@ q qname))))
                    (.cc (.mix prec-m q MegaPrefill64Schedule. ep PairedKMegaMatrixOp.)
                      op-kind: kind pso-name: nm)))
                (list Fp16HighThroughput. Fp32ZeroUlp.)))
         quants)))

(def +paired-k-mega-op-catalog+
  (append
    (%mix-mega-catalog LinearStoreEpilogue.
      (list QuantQ4_0. QuantQ8_0. QuantQ4_K. QuantQ5_K. QuantQ6_K.))
    (%mix-mega-catalog SwiGluEpilogue.
      (list QuantQ4_0. QuantQ8_0.))
    (%mix-moe-mega-catalog SwiGluEpilogue.      'moe-gate-up "mg_moe_gu_pk_" (list QuantQ4_0. QuantIQ4_XS.))
    (%mix-moe-mega-catalog LinearStoreEpilogue. 'moe-down    "mg_moe_dn_pk_" (list QuantQ4_0. QuantQ4_K.))))

(def (%mix-zshift-catalog ep kind pso-pfx q bm-bn-specs)
  (let lp ((xs bm-bn-specs) (prev 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((bm-v (caar xs)) (bn-v (cdar xs)) (lo-v (fx+ prev 1))
             (ws-v (if (and (eq? (.@ q dtype-sym) 'q4_0) (fx>= bm-v 4) (fx>= bn-v 8)) 4 2))
             (nm-v (string-append pso-pfx (.@ q qname) "_m" (number->string bm-v)))
             (op   (.cc (.mix Fp32ZeroUlp. q HoistedGemv1Schedule. ep ZeroShiftHoistedGemvOp.)
                     op-kind: kind bm: bm-v bn: bn-v warps: ws-v
                     min-batch: lo-v max-batch: bm-v pso-name: nm-v)))
        (lp (cdr xs) bm-v (cons op acc))))))

(def +zshift-hoisted-op-catalog+
  (append
    ;; Q4_0 compressed-weight hoisting: Linear/LMHead cover `B=1..4` (`M=4` uses shared `half4`
    ;; weight hoist -> 30.1ms); dual-weight GLU covers `B=1..2` (14.2/18.7ms) and hands `B=3..4`
    ;; to `mg_glu_spec_q4_0_m4` (30.1ms vs 40.4ms).
    (%mix-zshift-catalog LinearStoreEpilogue. 'linear               "mg_qmm_zshift_"     QuantQ4_0. '((1 . 4) (2 . 8) (4 . 8)))
    (%mix-zshift-catalog SwiGluEpilogue.      'gated-linear-unit    "mg_glu_zshift_"     QuantQ4_0. '((1 . 4) (2 . 4)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'hyperconnection-down "mg_hc_down_zshift_" QuantQ8_0. '((1 . 2) (2 . 2) (4 . 2) (8 . 2)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'hyperconnection-up   "mg_hc_up_zshift_"   QuantQ6_K. '((1 . 4) (2 . 4) (4 . 4) (8 . 2)))
    (%mix-zshift-catalog WarpArgmaxEpilogue.  'lm-head              "mg_lmhead_zshift_"  QuantQ4_0. '((1 . 8) (2 . 8) (4 . 8)))))

(def (tile-op-catalog-descriptors catalog) => :list
  (map (lambda (op) (.call op .to-descriptor)) catalog))

(def (emit-tile-op-catalog-ast catalog (L MetalTileLowering.)) => :list
  (map (lambda (op) (.call op .emit-ast L)) catalog))
