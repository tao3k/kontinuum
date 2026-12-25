;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme-Configured Apple Silicon AMX Tile Algebra for `kont_mtl_graph`
;;; (`kernel/tile-pipeline/features/graph-ast/graph-amx-algebra.ss`).
;;;
;;; Migrates dynamic AMX tile configuration (`BM in {32,64}`, `BN = 64`, `BK = 32`,
;;; 16B-aligned `stride = BK + pad = 40` halfs = 80B, quant dequantizers across
;;; Q4_0 / Q8_0 / Q4_K / Q5_K / Q6_K / IQ4_XS / F16 / BF16 / F32, and graph
;;; epilogues `qmm` / `lmhead-argmax`) out of hand-written C/MSL strings into
;;; pure homoiconic Scheme S-expression ASTs compiled via `finalize-staged-kernel`
;;; and statically verified by `msl-sexpr-audit-0ulp-clean?` + `c4-tile-layout-injective?`.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/contracts/gpu-prog-staging-capability
                 make-gpu-prog-staging-capability
                 register-gpu-prog-staging-capability!
                 gpu-prog-staging-load-library!
                 gpu-prog-staging-register-amx-pso!)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-moe-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-hc-ssm-algebra)

(export
  +graph-amx-quant-table+
  ggml-type->graph-quant-sym
  graph-quant-sym->ggml-type
  compose-graph-amx-qmm
  compose-graph-amx-lmhead
  compose-graph-base-msl-library
  compose-graph-batch-msl-library
  register-gpu-prog-staging-hooks!
  %invoke-gpu-prog-load-library!
  %invoke-gpu-prog-register-amx-pso!
  stage-graph-msl-libraries!
  stage-graph-amx-suite!)

;; Tier-1 `:clan/poo/mop` `GpuProgStagingCap.` facade docked downward by
;; `runtime/wavefront/device-program` (single atomic validated slice publication;
;; zero torn writes and zero upward `runtime/` imports).
(def (register-gpu-prog-staging-hooks! load-lib-fn reg-amx-fn)
  (register-gpu-prog-staging-capability!
    (make-gpu-prog-staging-capability
      'runtime-gpu-prog-staging
      load-lib-fn
      reg-amx-fn))
  (void))

(def (%invoke-gpu-prog-load-library! graph slot src)
  (gpu-prog-staging-load-library! graph slot src))

(def (%invoke-gpu-prog-register-amx-pso! graph slot tt src fn-name)
  (gpu-prog-staging-register-amx-pso! graph slot tt src fn-name))

;; Canonical ggml_type <-> Scheme quant symbol table (strictly model-blind).
(def +graph-amx-quant-table+
  '((f32    . 0)
    (f16    . 1)
    (q4_0   . 2)
    (q8_0   . 8)
    (q4_k   . 12)
    (q5_k   . 13)
    (q6_k   . 14)
    (iq4_xs . 23)
    (bf16   . 30)))

(def (ggml-type->graph-quant-sym (tt : :fixnum))
  (let lp ((xs +graph-amx-quant-table+))
    (cond ((null? xs) 'f32)
          ((fx= (cdar xs) tt) (caar xs))
          (else (lp (cdr xs))))))

(def (graph-quant-sym->ggml-type (sym : :symbol)) => :fixnum
  (let ((p (assq sym +graph-amx-quant-table+)))
    (if p (cdr p) 0)))

;; -------------------------------------------------------------------------
;; 1. Pure-AST Quantization Dequant Helpers (16B-aligned stride=40 half4)
;; -------------------------------------------------------------------------

(def +k-scale-min-helper-ir+
  '(inline-fn void mg_sc_k_scale_min (((device const uchar*) sc) (uint ib)
                                      ((thread float&) d_sc) ((thread float&) d_m))
     (if (< ib 4)
       ((set! d_sc (call float (bit-and (ref sc ib) 63)))
        (set! d_m  (call float (bit-and (ref sc (+ ib 4)) 63))))
       ((decl uint j (- ib 4))
        (set! d_sc (call float (bit-or (bit-and (ref sc (+ j 8)) 15)
                                       (shl (shr (ref sc j) 6) 4))))
        (set! d_m  (call float (bit-or (shr (ref sc (+ j 8)) 4)
                                       (shl (shr (ref sc (+ j 4)) 6) 4))))))))

(def +iq4-lut-helper-ir+
  '(inline-fn float mg_sc_iq4_lut ((uint idx))
     (const-static-array float lut 16
       (-127.0 -104.0 -83.0 -65.0 -49.0 -35.0 -22.0 -10.0
          1.0   13.0  25.0  38.0  53.0  69.0  89.0 113.0))
     (return (ref lut (bit-and idx 15)))))

(def +bf16-helper-ir+
  '(inline-fn float mg_sc_bf16 (((device const uchar*) p))
     (decl ushort bits (deref-cast (device const ushort*) p))
     (return (call-t as_type (float) (shl (call uint bits) 16)))))

(def (%quant-helpers-ir (qsym : :symbol))
  (case qsym
    ((q4_k q5_k) (list +k-scale-min-helper-ir+))
    ((iq4_xs)    (list +iq4-lut-helper-ir+))
    ((bf16)      (list +bf16-helper-ir+))
    (else        '())))

;; Pure-AST 4-threads/row weight block decoder into 16B-aligned `dst` (half4 stores).
;; Note: Q4_0 widens to float before narrowing to half (0-ULP subnormal safety);
;;       Q6_K uses 2B-aligned `ushort2` loads (210B blocks are 2B-aligned, NOT 4B).
(def (%emit-weight-unpack-body (qsym : :symbol))
  (case qsym
    ((q4_0)
     '((decl ulong rb (* (call ulong (shr K 5)) (ul 18)))
       (decl (device const uchar*) bp (+ W (* (call ulong gr) rb) (* (call ulong (shr k0 5)) (ul 18))))
       (decl float d (call float (deref-cast (device const half*) bp)))
       (decl ushort w0 (deref-cast (device const ushort*) (+ bp 2 off4)))
       (decl ushort w1 (deref-cast (device const ushort*) (+ bp 4 off4)))
       (decl uint q0 (bit-and (call uint w0) 255))
       (decl uint q1 (shr (call uint w0) 8))
       (decl uint q2 (bit-and (call uint w1) 255))
       (decl uint q3 (shr (call uint w1) 8))
       (set! (deref-cast (threadgroup half4*) (+ dst off4))
             (call half4 (* (- (call float4 (bit-and q0 15) (bit-and q1 15) (bit-and q2 15) (bit-and q3 15)) 8.0) d)))
       (set! (deref-cast (threadgroup half4*) (+ dst 16 off4))
             (call half4 (* (- (call float4 (shr q0 4) (shr q1 4) (shr q2 4) (shr q3 4)) 8.0) d)))))
    ((q8_0)
     '((decl ulong rb (* (call ulong (shr K 5)) (ul 34)))
       (decl (device const uchar*) bp (+ W (* (call ulong gr) rb) (* (call ulong (shr k0 5)) (ul 34))))
       (decl float d (call float (deref-cast (device const half*) bp)))
       (decl (device const char*) qs (cast (device const char*) (+ bp 2 off8)))
       (set! (deref-cast (threadgroup half4*) (+ dst off8))
             (call half4 (* d (call float4 (ref qs 0) (ref qs 1) (ref qs 2) (ref qs 3)))))
       (set! (deref-cast (threadgroup half4*) (+ dst off8 4))
             (call half4 (* d (call float4 (ref qs 4) (ref qs 5) (ref qs 6) (ref qs 7)))))))
    ((q4_k)
     '((decl ulong rb (* (call ulong (shr K 8)) (ul 144)))
       (decl uint ib (bit-and (shr k0 5) 7))
       (decl (device const uchar*) p (+ W (* (call ulong gr) rb) (* (call ulong (shr k0 8)) (ul 144))))
       (decl float d (call float (deref-cast (device const half*) p)))
       (decl float dm (call float (deref-cast (device const half*) (+ p 2))))
       (decl float sc 0.0) (decl float mv 0.0)
       (call-stmt mg_sc_k_scale_min (+ p 4) ib sc mv)
       (decl float ds (* d sc)) (decl float dmv (* dm mv))
       (decl (device const uchar*) qs (+ p 16 (* (shr ib 1) 32) off8))
       (decl uint q0 (deref-cast (device const uint*) qs))
       (decl uint q1 (deref-cast (device const uint*) (+ qs 4)))
       (decl uint s0 (?: (== (bit-and ib 1) 0) (bit-and q0 #x0F0F0F0F) (bit-and (shr q0 4) #x0F0F0F0F)))
       (decl uint s1 (?: (== (bit-and ib 1) 0) (bit-and q1 #x0F0F0F0F) (bit-and (shr q1 4) #x0F0F0F0F)))
       (set! (deref-cast (threadgroup half4*) (+ dst off8))
             (call half4 (- (* ds (call float4 (bit-and s0 15) (bit-and (shr s0 8) 15) (bit-and (shr s0 16) 15) (bit-and (shr s0 24) 15))) dmv)))
       (set! (deref-cast (threadgroup half4*) (+ dst off8 4))
             (call half4 (- (* ds (call float4 (bit-and s1 15) (bit-and (shr s1 8) 15) (bit-and (shr s1 16) 15) (bit-and (shr s1 24) 15))) dmv)))))
    ((q5_k)
     '((decl ulong rb (* (call ulong (shr K 8)) (ul 176)))
       (decl uint ib (bit-and (shr k0 5) 7))
       (decl (device const uchar*) p (+ W (* (call ulong gr) rb) (* (call ulong (shr k0 8)) (ul 176))))
       (decl float d (call float (deref-cast (device const half*) p)))
       (decl float dm (call float (deref-cast (device const half*) (+ p 2))))
       (decl float sc 0.0) (decl float mv 0.0)
       (call-stmt mg_sc_k_scale_min (+ p 4) ib sc mv)
       (decl float ds (* d sc)) (decl float dmv (* dm mv))
       (decl (device const uchar*) qs (+ p 48 (* (shr ib 1) 32) off8))
       (decl (device const uchar*) qh (+ p 16 off8))
       (decl uint q0 (deref-cast (device const uint*) qs))
       (decl uint q1 (deref-cast (device const uint*) (+ qs 4)))
       (decl uint h0 (deref-cast (device const uint*) qh))
       (decl uint h1 (deref-cast (device const uint*) (+ qh 4)))
       (decl uint s0 (?: (== (bit-and ib 1) 0) (bit-and q0 #x0F0F0F0F) (bit-and (shr q0 4) #x0F0F0F0F)))
       (decl uint s1 (?: (== (bit-and ib 1) 0) (bit-and q1 #x0F0F0F0F) (bit-and (shr q1 4) #x0F0F0F0F)))
       (set! (deref-cast (threadgroup half4*) (+ dst off8))
             (call half4 (- (* ds (call float4
               (bit-or (bit-and s0 15)          (shl (bit-and (shr h0 ib) 1) 4))
               (bit-or (bit-and (shr s0 8) 15)  (shl (bit-and (shr (shr h0 8) ib) 1) 4))
               (bit-or (bit-and (shr s0 16) 15) (shl (bit-and (shr (shr h0 16) ib) 1) 4))
               (bit-or (bit-and (shr s0 24) 15) (shl (bit-and (shr (shr h0 24) ib) 1) 4)))) dmv)))
       (set! (deref-cast (threadgroup half4*) (+ dst off8 4))
             (call half4 (- (* ds (call float4
               (bit-or (bit-and s1 15)          (shl (bit-and (shr h1 ib) 1) 4))
               (bit-or (bit-and (shr s1 8) 15)  (shl (bit-and (shr (shr h1 8) ib) 1) 4))
               (bit-or (bit-and (shr s1 16) 15) (shl (bit-and (shr (shr h1 16) ib) 1) 4))
               (bit-or (bit-and (shr s1 24) 15) (shl (bit-and (shr (shr h1 24) ib) 1) 4)))) dmv)))))
    ((q6_k)
     '((decl ulong rb (* (call ulong (shr K 8)) (ul 210)))
       (decl uint rem (bit-and k0 255))
       (decl uint hi_i (shr rem 7))
       (decl uint qd (bit-and (shr rem 5) 3))
       (decl (device const uchar*) p (+ W (* (call ulong gr) rb) (* (call ulong (shr k0 8)) (ul 210))))
       (decl float d (call float (deref-cast (device const half*) (+ p 208))))
       (decl (device const uchar*) ql (+ p (* hi_i 64) (?: (!= (bit-and qd 1) 0) 32 0) off8))
       (decl (device const uchar*) qh (+ p 128 (* hi_i 32) off8))
       (decl float ds (* d (call float (ref (cast (device const char*) (+ p 192 (* hi_i 8))) (+ (shr off8 4) (* qd 2))))))
       (decl ushort2 qlp0 (deref-cast (device const ushort2*) ql))
       (decl ushort2 qlp1 (deref-cast (device const ushort2*) (+ ql 4)))
       (decl ushort2 qhp0 (deref-cast (device const ushort2*) qh))
       (decl ushort2 qhp1 (deref-cast (device const ushort2*) (+ qh 4)))
       (decl uint ql0 (bit-or (call uint (field qlp0 x)) (shl (call uint (field qlp0 y)) 16)))
       (decl uint ql1 (bit-or (call uint (field qlp1 x)) (shl (call uint (field qlp1 y)) 16)))
       (decl uint qh0 (bit-or (call uint (field qhp0 x)) (shl (call uint (field qhp0 y)) 16)))
       (decl uint qh1 (bit-or (call uint (field qhp1 x)) (shl (call uint (field qhp1 y)) 16)))
       (decl uint qsh (* qd 2))
       (decl uint lo0 (?: (< qd 2) (bit-and ql0 #x0F0F0F0F) (bit-and (shr ql0 4) #x0F0F0F0F)))
       (decl uint lo1 (?: (< qd 2) (bit-and ql1 #x0F0F0F0F) (bit-and (shr ql1 4) #x0F0F0F0F)))
       (set! (deref-cast (threadgroup half4*) (+ dst off8))
             (call half4 (* (call float4
               (- (call int (bit-or (bit-and lo0 15)          (shl (bit-and (shr qh0 qsh) 3) 4))) (int 32))
               (- (call int (bit-or (bit-and (shr lo0 8) 15)  (shl (bit-and (shr (shr qh0 8) qsh) 3) 4))) (int 32))
               (- (call int (bit-or (bit-and (shr lo0 16) 15) (shl (bit-and (shr (shr qh0 16) qsh) 3) 4))) (int 32))
               (- (call int (bit-or (bit-and (shr lo0 24) 15) (shl (bit-and (shr (shr qh0 24) qsh) 3) 4))) (int 32))) ds)))
       (set! (deref-cast (threadgroup half4*) (+ dst off8 4))
             (call half4 (* (call float4
               (- (call int (bit-or (bit-and lo1 15)          (shl (bit-and (shr qh1 qsh) 3) 4))) (int 32))
               (- (call int (bit-or (bit-and (shr lo1 8) 15)  (shl (bit-and (shr (shr qh1 8) qsh) 3) 4))) (int 32))
               (- (call int (bit-or (bit-and (shr lo1 16) 15) (shl (bit-and (shr (shr qh1 16) qsh) 3) 4))) (int 32))
               (- (call int (bit-or (bit-and (shr lo1 24) 15) (shl (bit-and (shr (shr qh1 24) qsh) 3) 4))) (int 32))) ds)))))
    ((iq4_xs)
     '((decl ulong rb (* (call ulong (shr K 8)) (ul 136)))
       (decl uint ib (bit-and (shr k0 5) 7))
       (decl (device const uchar*) p (+ W (* (call ulong gr) rb) (* (call ulong (shr k0 8)) (ul 136))))
       (decl float d (call float (deref-cast (device const half*) p)))
       (decl uint sl32 (deref-cast (device const uint*) (+ p 4)))
       (decl ushort sh (deref-cast (device const ushort*) (+ p 2)))
       (decl float dl (* d (call float (- (call int (bit-or (bit-and (shr sl32 (* ib 4)) 15)
                                                            (shl (bit-and (shr (call uint sh) (* 2 ib)) 3) 4))) (int 32)))))
       (decl uint q32 (deref-cast (device const uint*) (+ p 8 (* ib 16) off4)))
       (set! (deref-cast (threadgroup half4*) (+ dst off4))
             (call half4 (* dl (call float4 (call mg_sc_iq4_lut q32) (call mg_sc_iq4_lut (shr q32 8))
                                            (call mg_sc_iq4_lut (shr q32 16)) (call mg_sc_iq4_lut (shr q32 24))))))
       (set! (deref-cast (threadgroup half4*) (+ dst 16 off4))
             (call half4 (* dl (call float4 (call mg_sc_iq4_lut (shr q32 4)) (call mg_sc_iq4_lut (shr q32 12))
                                            (call mg_sc_iq4_lut (shr q32 20)) (call mg_sc_iq4_lut (shr q32 28))))))))
    ((f16)
     '((decl ulong idx (+ (* (call ulong gr) (call ulong K)) (call ulong (+ k0 off8))))
       (set! (deref-cast (threadgroup half4*) (+ dst off8))     (deref-cast (device const half4*) (+ W (* idx (ul 2)))))
       (set! (deref-cast (threadgroup half4*) (+ dst off8 4))   (deref-cast (device const half4*) (+ W (* (+ idx (ul 4)) (ul 2)))))))
    ((bf16)
     '((decl ulong idx (+ (* (call ulong gr) (call ulong K)) (call ulong (+ k0 off8))))
       (set! (deref-cast (threadgroup half4*) (+ dst off8))
             (call half4 (call mg_sc_bf16 (+ W (* idx (ul 2))))
                         (call mg_sc_bf16 (+ W (* (+ idx (ul 1)) (ul 2))))
                         (call mg_sc_bf16 (+ W (* (+ idx (ul 2)) (ul 2))))
                         (call mg_sc_bf16 (+ W (* (+ idx (ul 3)) (ul 2))))))
       (set! (deref-cast (threadgroup half4*) (+ dst off8 4))
             (call half4 (call mg_sc_bf16 (+ W (* (+ idx (ul 4)) (ul 2))))
                         (call mg_sc_bf16 (+ W (* (+ idx (ul 5)) (ul 2))))
                         (call mg_sc_bf16 (+ W (* (+ idx (ul 6)) (ul 2))))
                         (call mg_sc_bf16 (+ W (* (+ idx (ul 7)) (ul 2))))))))
    (else ;; f32
     '((decl ulong idx (+ (* (call ulong gr) (call ulong K)) (call ulong (+ k0 off8))))
       (set! (deref-cast (threadgroup half4*) (+ dst off8))   (call half4 (deref-cast (device const float4*) (+ (cast (device const float*) W) idx))))
       (set! (deref-cast (threadgroup half4*) (+ dst off8 4)) (call half4 (deref-cast (device const float4*) (+ (cast (device const float*) W) idx (ul 4)))))))))

(def (%emit-w32-loader-fn (qsym : :symbol))
  `(inline-fn void mg_sc_load_w32 (((device const uchar*) W) (uint gr) (uint N) (uint K)
                                   (uint k0) (uint wt) ((threadgroup half*) dst))
     (decl uint off4 (* wt 4))
     (decl uint off8 (* wt 8))
     (if (>= gr N)
       ((set! (deref-cast (threadgroup half4*) (+ dst off8))   (call half4 (half 0.0)))
        (set! (deref-cast (threadgroup half4*) (+ dst off8 4)) (call half4 (half 0.0)))
        (return)))
     ,@(%emit-weight-unpack-body qsym)))

(def +a32-loader-fn-ir+
  '(inline-fn void mg_sc_load_a32 (((device const float*) X) (uint ar) (uint B) (uint K)
                                   (uint k0) (uint wt) ((threadgroup half*) dst))
     (decl uint off8 (* wt 8))
     (if (< ar B)
       ((set! (deref-cast (threadgroup half4*) (+ dst off8))
              (call half4 (deref-cast (device const float4*) (+ X (* ar K) k0 off8))))
        (set! (deref-cast (threadgroup half4*) (+ dst off8 4))
              (call half4 (deref-cast (device const float4*) (+ X (* ar K) k0 off8 4)))))
       ((set! (deref-cast (threadgroup half4*) (+ dst off8))   (call half4 (half 0.0)))
        (set! (deref-cast (threadgroup half4*) (+ dst off8 4)) (call half4 (half 0.0)))))))

;; Pure-Scheme hygienic AMX BN=64 x BK=32 MMA step over BM in {16,32} slice (<=8 accs, 0-spill!).
(def (%emit-amx-n64-step stride lim-sym bm c00 c01 c10 c11 c20 c21 c30 c31)
  `(for (decl uint kk 0) (< kk 32) (+= kk 8)
     (decl simdgroup_half8x8 mb0) (decl simdgroup_half8x8 mb1)
     (decl simdgroup_half8x8 ma0) (decl simdgroup_half8x8 ma1)
     (call-stmt simdgroup_load mb0 sB (int ,stride) (call ulong2 kk (* sg 16)) true)
     (call-stmt simdgroup_load mb1 sB (int ,stride) (call ulong2 kk (+ (* sg 16) 8)) true)
     (call-stmt simdgroup_load ma0 sA (int ,stride) (call ulong2 kk 0) false)
     (call-stmt simdgroup_multiply_accumulate ,c00 ma0 mb0 ,c00)
     (call-stmt simdgroup_multiply_accumulate ,c01 ma0 mb1 ,c01)
     (if (> ,lim-sym 8)
       ((call-stmt simdgroup_load ma1 sA (int ,stride) (call ulong2 kk 8) false)
        (call-stmt simdgroup_multiply_accumulate ,c10 ma1 mb0 ,c10)
        (call-stmt simdgroup_multiply_accumulate ,c11 ma1 mb1 ,c11)))
     ,@(if (fx> bm 16)
         `((if (> ,lim-sym 16)
             ((call-stmt simdgroup_load ma0 sA (int ,stride) (call ulong2 kk 16) false)
              (call-stmt simdgroup_multiply_accumulate ,c20 ma0 mb0 ,c20)
              (call-stmt simdgroup_multiply_accumulate ,c21 ma0 mb1 ,c21)))
           (if (> ,lim-sym 24)
             ((call-stmt simdgroup_load ma1 sA (int ,stride) (call ulong2 kk 24) false)
              (call-stmt simdgroup_multiply_accumulate ,c30 ma1 mb0 ,c30)
              (call-stmt simdgroup_multiply_accumulate ,c31 ma1 mb1 ,c31))))
         '())))

(def (%emit-qmm-store16 base m0 m1 m2 m3)
  `(scope
     (call-stmt simdgroup_store ,m0 sC (int 64) (call ulong2 (* sg 16) 0) false)
     (call-stmt simdgroup_store ,m1 sC (int 64) (call ulong2 (+ (* sg 16) 8) 0) false)
     (if (> bm ,(+ base 8))
       ((call-stmt simdgroup_store ,m2 sC (int 64) (call ulong2 (* sg 16) 8) false)
        (call-stmt simdgroup_store ,m3 sC (int 64) (call ulong2 (+ (* sg 16) 8) 8) false)))
     (tg-barrier)
     (decl uint bb (+ b0 ,base wr))
     (if (< bb B)
       ((for (decl uint j 0) (< j 8) (++ j)
          (decl uint r (+ n0 wc j))
          (if (< r N)
            ((decl uint idx (+ (* bb N) r))
             (decl float v (ref sC (+ (* wr 64) wc j)))
             (set! (ref Y idx) (?: (!= add_y 0) (+ (ref Y idx) v) v)))))))
     (tg-barrier)))

(def (%emit-lmhead-store16 base m0 m1 m2 m3)
  `(scope
     (call-stmt simdgroup_store ,m0 sC (int 64) (call ulong2 (* sg 16) 0) false)
     (call-stmt simdgroup_store ,m1 sC (int 64) (call ulong2 (+ (* sg 16) 8) 0) false)
     (if (> bm ,(+ base 8))
       ((call-stmt simdgroup_store ,m2 sC (int 64) (call ulong2 (* sg 16) 8) false)
        (call-stmt simdgroup_store ,m3 sC (int 64) (call ulong2 (+ (* sg 16) 8) 8) false)))
     (tg-barrier)
     (if (< tid (call min (- bm ,base) (call uint 16)))
       ((decl float bv -1.0e30)
        (decl uint bi n0)
        (for (decl uint j 0) (< j 64) (++ j)
          (decl uint row (+ n0 j))
          (if (< row V)
            ((decl float raw_v (ref sC (+ (* tid 64) j)))
             (decl float v (?: (> softcap 0.0) (* softcap (call tanh (call clamp (/ raw_v softcap) -20.0 20.0))) raw_v))
             (if (> v bv) ((set! bv v) (set! bi row))))))
        (set! (ref blk_val (+ (* (+ b0 ,base tid) n_blks) (field tgid x))) bv)
        (set! (ref blk_idx (+ (* (+ b0 ,base tid) n_blks) (field tgid x))) bi)))
     (tg-barrier)))

(def (%validated-stride (tgt-id : :symbol))
  (let* ((tgt (lookup-tile-target tgt-id))
         (pad (if tgt (tile-target-desc-sram-pad-elems tgt) 8))
         (stride (fx+ 32 pad)))
    ;; Enforce 16-byte alignment (`(stride * 2) mod 16 == 0`) & C4-Tile layout injectivity!
    (unless (and (fx= (fxmodulo (fx* stride 2) 16) 0)
                 (c4-tile-layout-injective? 64 32 stride 1))
      (error "graph-amx-algebra: non-16B-aligned or non-injective AMX stride" tgt-id stride))
    stride))

;; -------------------------------------------------------------------------
;; 2. Synthesizers for Zero-Spill 2D-Grid Graph QMM & LM-Head (`BM=16` / `BM=32`)
;;    Lean Theorem 12: <= 8 simdgroup_float8x8 accumulators per TG, 2D grid covers B.
;; -------------------------------------------------------------------------

(def (compose-graph-amx-qmm (qsym : :symbol)
                            (bm : :fixnum := 32)
                            (tgt-id : :symbol := 'metal-amx))
  => staged-msl-kernel
  (let* ((eff-bm  (if (fx<= bm 16) 16 32))
         (stride  (%validated-stride tgt-id))
         (sram-b  (fx* (fx+ eff-bm 64) (fx* stride 2)))
         (fn-name (string-append "kont_sc_amx_qmm_" (symbol->string qsym) "_bm" (number->string eff-bm)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (include <metal_simdgroup_matrix>)
              (using metal)
              ,@(%quant-helpers-ir qsym)
              ,(%emit-w32-loader-fn qsym)
              ,+a32-loader-fn-ir+
              (kernel ,fn-name
                (((device const uchar*) W (buffer 0))
                 ((device const float*) X (buffer 1))
                 ((device float*) Y (buffer 2))
                 ((constant uint&) N (buffer 3))
                 ((constant uint&) K (buffer 4))
                 ((constant uint&) B (buffer 5))
                 ((constant uint&) add_y (buffer 6))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup)
                 (uint sg simdgroup_index_in_threadgroup))
                (decl uint n0 (* (field tgid x) 64))
                (decl uint b0 (* (field tgid y) ,eff-bm))
                (if (>= n0 N) ((return)))
                (if (>= b0 B) ((return)))
                (decl uint bm (call min (call uint ,eff-bm) (- B b0)))
                (tg-array float4 rawA ,(fxquotient (fx* eff-bm stride) 8))
                (tg-array float4 rawB ,(fxquotient (fx* 64 stride) 8))
                (decl (threadgroup half*) sA (cast (threadgroup half*) rawA))
                (decl (threadgroup half*) sB (cast (threadgroup half*) rawB))
                (decl simdgroup_float8x8 c00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                ,@(if (fx> eff-bm 16)
                    '((decl simdgroup_float8x8 c20 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                      (decl simdgroup_float8x8 c21 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                      (decl simdgroup_float8x8 c30 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                      (decl simdgroup_float8x8 c31 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
                    '())
                (decl uint lr (shr tid 2))
                (decl uint wt (bit-and tid 3))
                (for (decl uint k0 0) (< k0 K) (+= k0 32)
                  ,@(if (fx<= eff-bm 16)
                      `((if (< lr 16)
                          ((call-stmt mg_sc_load_a32 X (+ b0 lr) B K k0 wt (+ sA (* lr ,stride))))))
                      `((call-stmt mg_sc_load_a32 X (+ b0 lr) B K k0 wt (+ sA (* lr ,stride)))))
                  (call-stmt mg_sc_load_w32 W (+ n0 lr) N K k0 wt (+ sB (* lr ,stride)))
                  (call-stmt mg_sc_load_w32 W (+ n0 lr 32) N K k0 wt (+ sB (* (+ lr 32) ,stride)))
                  (tg-barrier)
                  ,(%emit-amx-n64-step stride 'bm eff-bm 'c00 'c01 'c10 'c11 'c20 'c21 'c30 'c31)
                  (tg-barrier))
                (decl (threadgroup float*) sC (cast (threadgroup float*) rawB))
                (decl uint wr (shr tid 3))
                (decl uint wc (* (bit-and tid 7) 8))
                ,(%emit-qmm-store16 0 'c00 'c01 'c10 'c11)
                ,@(if (fx> eff-bm 16)
                    `((if (> bm 16) (,(%emit-qmm-store16 16 'c20 'c21 'c30 'c31))))
                    '())))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "compose-graph-amx-qmm failed Audit0ULP static lint" fn-name))
    (finalize-staged-kernel "graph_amx_qmm" fn-name eff-bm sram-b ir #t)))

(def (compose-graph-amx-lmhead (qsym : :symbol)
                               (bm : :fixnum := 32)
                               (tgt-id : :symbol := 'metal-amx))
  => staged-msl-kernel
  (let* ((eff-bm  (if (fx<= bm 16) 16 32))
         (stride  (%validated-stride tgt-id))
         (sram-b  (fx* (fx+ eff-bm 64) (fx* stride 2)))
         (fn-name (string-append "kont_sc_amx_lmhead_" (symbol->string qsym) "_bm" (number->string eff-bm)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (include <metal_simdgroup_matrix>)
              (using metal)
              ,@(%quant-helpers-ir qsym)
              ,(%emit-w32-loader-fn qsym)
              ,+a32-loader-fn-ir+
              (kernel ,fn-name
                (((device const uchar*) W (buffer 0))
                 ((device const float*) X (buffer 1))
                 ((device float*) blk_val (buffer 2))
                 ((device uint*) blk_idx (buffer 3))
                 ((constant uint&) V (buffer 4))
                 ((constant uint&) H (buffer 5))
                 ((constant uint&) B (buffer 6))
                 ((constant float&) softcap (buffer 7))
                 ((constant uint&) n_blks (buffer 8))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup)
                 (uint sg simdgroup_index_in_threadgroup))
                (decl uint n0 (* (field tgid x) 64))
                (decl uint b0 (* (field tgid y) ,eff-bm))
                (if (>= n0 V) ((return)))
                (if (>= b0 B) ((return)))
                (decl uint bm (call min (call uint ,eff-bm) (- B b0)))
                (tg-array float4 rawA ,(fxquotient (fx* eff-bm stride) 8))
                (tg-array float4 rawB ,(fxquotient (fx* 64 stride) 8))
                (decl (threadgroup half*) sA (cast (threadgroup half*) rawA))
                (decl (threadgroup half*) sB (cast (threadgroup half*) rawB))
                (decl simdgroup_float8x8 c00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                (decl simdgroup_float8x8 c11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                ,@(if (fx> eff-bm 16)
                    '((decl simdgroup_float8x8 c20 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                      (decl simdgroup_float8x8 c21 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                      (decl simdgroup_float8x8 c30 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                      (decl simdgroup_float8x8 c31 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
                    '())
                (decl uint lr (shr tid 2))
                (decl uint wt (bit-and tid 3))
                (for (decl uint k0 0) (< k0 H) (+= k0 32)
                  ,@(if (fx<= eff-bm 16)
                      `((if (< lr 16)
                          ((call-stmt mg_sc_load_a32 X (+ b0 lr) B H k0 wt (+ sA (* lr ,stride))))))
                      `((call-stmt mg_sc_load_a32 X (+ b0 lr) B H k0 wt (+ sA (* lr ,stride)))))
                  (call-stmt mg_sc_load_w32 W (+ n0 lr) V H k0 wt (+ sB (* lr ,stride)))
                  (call-stmt mg_sc_load_w32 W (+ n0 lr 32) V H k0 wt (+ sB (* (+ lr 32) ,stride)))
                  (tg-barrier)
                  ,(%emit-amx-n64-step stride 'bm eff-bm 'c00 'c01 'c10 'c11 'c20 'c21 'c30 'c31)
                  (tg-barrier))
                (decl (threadgroup float*) sC (cast (threadgroup float*) rawB))
                ,(%emit-lmhead-store16 0 'c00 'c01 'c10 'c11)
                ,@(if (fx> eff-bm 16)
                    `((if (> bm 16) (,(%emit-lmhead-store16 16 'c20 'c21 'c30 'c31))))
                    '())))))
    (unless (msl-sexpr-audit-0ulp-clean? ir)
      (error "compose-graph-amx-lmhead failed Audit0ULP static lint" fn-name))
    (finalize-staged-kernel "graph_amx_lmhead" fn-name eff-bm sram-b ir #t)))

;; Per-process striped concurrent memo tables of compiled libraries &
;; `(slot-kind . ggml-type)` so ALL Metal graph shaders compile ONCE per process
;; safely across concurrent threads directly from pure Scheme.
(def +staged-graph-amx-cache+ (make-concurrent-table 32 equal? equal?-hash))
(def +staged-graph-libs-ready+ (make-concurrent-table 16 equal? equal?-hash))

(def (compose-graph-base-msl-library)
  (let ((u (sexpr->c-tree
             (cons 'msl-unit
                   (append (emit-graph-quant-helpers-ast)
                           (emit-graph-base-gemv-ast)
                           (emit-graph-base-ops-ast)
                           (emit-graph-base-ssm-ast)))
             #f)))
    (c-tree-validate! u)
    (c-tree->string u)))

(def (compose-graph-batch-msl-library)
  (let ((u (sexpr->c-tree
             (cons 'msl-unit
                   (append (emit-graph-quant-helpers-ast)
                           (emit-graph-batch-core-ast)
                           (emit-graph-moe-ast)
                           (emit-graph-hc-ssm-ast)))
             #f)))
    (c-tree-validate! u)
    (c-tree->string u)))

(def (stage-graph-msl-libraries! graph (force? #f))
  (when (or force? (not (concurrent-table-ref +staged-graph-libs-ready+ (cons graph 0) #f)))
    (let ((rc0 (%invoke-gpu-prog-load-library! graph 0 (compose-graph-base-msl-library))))
      (unless (= rc0 0)
        (error "stage-graph-msl-libraries!: slot 0 (base B=1) MSL compile failed" rc0))
      (concurrent-table-set! +staged-graph-libs-ready+ (cons graph 0) #t)))
  (when (or force? (not (concurrent-table-ref +staged-graph-libs-ready+ (cons graph 1) #f)))
    (let ((rc1 (%invoke-gpu-prog-load-library! graph 1 (compose-graph-batch-msl-library))))
      (unless (= rc1 0)
        (error "stage-graph-msl-libraries!: slot 1 (batch/MoE/HC/GDN) MSL compile failed" rc1))
      (concurrent-table-set! +staged-graph-libs-ready+ (cons graph 1) #t)))
  #t)

(def (stage-graph-amx-suite! graph
                             (qsyms '(q4_0 q8_0 q4_k q5_k q6_k iq4_xs))
                             (tgt-id 'metal-amx)
                             (enable-small-tile? #t))
  (stage-graph-msl-libraries! graph)
  (let ((installed 0))
    (for-each
      (lambda (qsym)
        (let ((tt (graph-quant-sym->ggml-type qsym)))
          (for-each
            (lambda (entry)
              (let* ((slot (car entry))
                     (fn   (cadr entry))
                     (bm   (caddr entry))
                     (key  (list graph slot tt tgt-id)))
                (unless (concurrent-table-ref +staged-graph-amx-cache+ key #f)
                  (let* ((k  (fn qsym bm tgt-id))
                         (rc (%invoke-gpu-prog-register-amx-pso!
                               graph slot tt
                               (staged-msl-kernel-msl-source k)
                               (staged-msl-kernel-fn-name k))))
                    (when (= rc 0)
                      (concurrent-table-set! +staged-graph-amx-cache+ key (staged-msl-kernel-digest-hex k))
                      (set! installed (fx+ installed 1)))))))
            (append
              (list (list 0 compose-graph-amx-qmm 32)
                    (list 2 compose-graph-amx-lmhead 32))
              (if enable-small-tile?
                (list (list 5 compose-graph-amx-qmm 16)
                      (list 6 compose-graph-amx-lmhead 16))
                '())))))
      qsyms)
    installed))
