;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Executable Reference Oracles for Core Inference & Speculative
;;; Operators (ADR-0040 — Single Source of Truth, replacing C-only verification
;;; silos by cross-checking native C11/SIMD/Metal kernels via `c-lambda` +
;;; official `:clan/poo/testing/property` PBT).
;;;
;;; Zero `:clan/poo` and zero FFI dependency so this module compiles cleanly
;;; into BOTH Yuanxu test suites AND AOT True-SMP `gsc -O` binaries.

(export oracle-rmsnorm-f32
        oracle-swiglu-f32
        oracle-softmax-f32
        oracle-rope-neox-f32
        oracle-rope-interleaved-f32
        oracle-e8m0-to-f32
        oracle-mxfp4-e2m1-to-f32
        oracle-mxfp4-pack-e2m1
        oracle-mxfp4-quantize-block
        oracle-mxfp4-dequant-block
        oracle-f16-to-f32
        oracle-f16-pack
        oracle-fp8-e4m3-to-f32
        oracle-fp8-e4m3-pack
        oracle-q8-0-quantize-block
        oracle-q8-0-dequant-block
        oracle-fp8-2d-scale-index
        oracle-fp8-2d-gcd-refine-scales
        oracle-fp8-2d-block-matvec-f32
        oracle-prefix-block-hashes
        oracle-spec-propose-ngram
        oracle-spec-propose-tree-branches
        oracle-spec-verify-greedy
        oracle-spec-keep-blocks
        oracle-splitk-gqa-combine
        oracle-dfa-bitset-intersect-popcount
        oracle-splitmix64-mix
        oracle-sampler-uniform
        oracle-sampler-choice-seed
        oracle-sample-logits-ex)

;;; =========================================================================
;;; 1. Numerics & Normalization Oracles (Batch-Invariant Canonical Order)
;;; =========================================================================

;; Canonical batch-invariant RMSNorm: sums squares strictly in index order
;; `0 .. n-1` to guarantee 0-ULP invariance across batch sizes.
(def (oracle-rmsnorm-f32 (x : :vector) (w : :vector) (eps : :real)) => :vector
  (let ((n (vector-length x)))
    (when (or (fx<= n 0) (not (fx= (vector-length w) n)))
      (error "oracle-rmsnorm-f32 invalid geometry" n (vector-length w)))
    (let* ((eps-f (exact->inexact eps))
           (ssq (let lp ((i 0) (acc 0.0))
                  (if (fx= i n)
                    acc
                    (let ((xi (exact->inexact (vector-ref x i))))
                      (lp (fx+ i 1) (+ acc (* xi xi)))))))
           (inv (/ 1.0 (sqrt (+ (/ ssq (exact->inexact n)) eps-f))))
           (out (make-vector n 0.0)))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! out i (* (exact->inexact (vector-ref x i))
                                inv
                                (exact->inexact (vector-ref w i))))
          (lp (fx+ i 1))))
      out)))

;; Exact SwiGLU activation: `silu(gate[i]) * up[i]`.
(def (oracle-swiglu-f32 (gate : :vector) (up : :vector)) => :vector
  (let ((n (vector-length gate)))
    (when (not (fx= (vector-length up) n))
      (error "oracle-swiglu-f32 length mismatch" n (vector-length up)))
    (let ((out (make-vector n 0.0)))
      (let lp ((i 0))
        (when (fx< i n)
          (let* ((g (exact->inexact (vector-ref gate i)))
                 (u (exact->inexact (vector-ref up i)))
                 (sig (/ 1.0 (+ 1.0 (exp (- g))))))
            (vector-set! out i (* (* g sig) u)))
          (lp (fx+ i 1))))
      out)))

;; Numerically stable max-shifted softmax over finite vector `logits`.
(def (oracle-softmax-f32 (logits : :vector)) => :vector
  (let ((n (vector-length logits)))
    (when (fx<= n 0)
      (error "oracle-softmax-f32 empty vector"))
    (let* ((m (let lp ((i 1) (best (exact->inexact (vector-ref logits 0))))
                (if (fx= i n)
                  best
                  (let ((v (exact->inexact (vector-ref logits i))))
                    (lp (fx+ i 1) (if (> v best) v best))))))
           (exps (make-vector n 0.0))
           (sum (let lp ((i 0) (acc 0.0))
                  (if (fx= i n)
                    acc
                    (let ((e (exp (- (exact->inexact (vector-ref logits i)) m))))
                      (vector-set! exps i e)
                      (lp (fx+ i 1) (+ acc e))))))
           (inv (/ 1.0 sum))
           (out (make-vector n 0.0)))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! out i (* (vector-ref exps i) inv))
          (lp (fx+ i 1))))
      out)))

;; Exact NeoX (split-half) RoPE over `[0 .. rope-dim - 1]`; preserves tail
;; `[rope-dim .. head-dim - 1]` bit-identically (norm-preserving rotation).
(def (oracle-rope-neox-f32 (vec : :vector) (rope-dim : :fixnum)
                           (pos : :fixnum) (theta : :real))
  => :vector
  (let ((head-dim (vector-length vec)))
    (when (or (fx<= head-dim 0) (fx< rope-dim 0) (fx> rope-dim head-dim)
              (not (fx= (fxand rope-dim 1) 0)))
      (error "oracle-rope-neox-f32 invalid geometry" head-dim rope-dim))
    (let* ((half (fxquotient rope-dim 2))
           (out (make-vector head-dim 0.0))
           (pf (exact->inexact pos))
           (th (exact->inexact theta)))
      (let lp ((i 0))
        (when (fx< i half)
          (let* ((ang (* pf (expt th (/ (- (* 2.0 (exact->inexact i)))
                                        (exact->inexact rope-dim)))))
                 (c (cos ang))
                 (s (sin ang))
                 (x0 (exact->inexact (vector-ref vec i)))
                 (x1 (exact->inexact (vector-ref vec (fx+ i half)))))
            (vector-set! out i (- (* x0 c) (* x1 s)))
            (vector-set! out (fx+ i half) (+ (* x0 s) (* x1 c))))
          (lp (fx+ i 1))))
      (let tail ((d rope-dim))
        (when (fx< d head-dim)
          (vector-set! out d (exact->inexact (vector-ref vec d)))
          (tail (fx+ d 1))))
      out)))

;; Exact Interleaved (adjacent-pair) RoPE over `[0 .. rope-dim - 1]`.
(def (oracle-rope-interleaved-f32 (vec : :vector) (rope-dim : :fixnum)
                                  (pos : :fixnum) (theta : :real))
  => :vector
  (let ((head-dim (vector-length vec)))
    (when (or (fx<= head-dim 0) (fx< rope-dim 0) (fx> rope-dim head-dim)
              (not (fx= (fxand rope-dim 1) 0)))
      (error "oracle-rope-interleaved-f32 invalid geometry" head-dim rope-dim))
    (let* ((out (make-vector head-dim 0.0))
           (pf (exact->inexact pos))
           (th (exact->inexact theta)))
      (let lp ((i 0))
        (when (fx< i rope-dim)
          (let* ((ang (* pf (expt th (/ (- (exact->inexact i))
                                        (exact->inexact rope-dim)))))
                 (c (cos ang))
                 (s (sin ang))
                 (x0 (exact->inexact (vector-ref vec i)))
                 (x1 (exact->inexact (vector-ref vec (fx+ i 1)))))
            (vector-set! out i (- (* x0 c) (* x1 s)))
            (vector-set! out (fx+ i 1) (+ (* x0 s) (* x1 c))))
          (lp (fx+ i 2))))
      (let tail ((d rope-dim))
        (when (fx< d head-dim)
          (vector-set! out d (exact->inexact (vector-ref vec d)))
          (tail (fx+ d 1))))
      out)))

;;; =========================================================================
;;; 2. OCP Microscaling MXFP4 (`E8M0` + `FP4 E2M1`, 17 B / 32 elems) Oracle
;;;    Bit-exact mirror of `csrc/core/dtype_traits.c:207-281`.
;;; =========================================================================

(def %mxfp4-e2m1-lut
  '#(0.0 0.5 1.0 1.5 2.0 3.0 4.0 6.0
     0.0 -0.5 -1.0 -1.5 -2.0 -3.0 -4.0 -6.0))

;; Exact OCP E8M0 shared exponent decoder with fail-closed `e = 255 -> 0.0`.
(def (oracle-e8m0-to-f32 (e : :fixnum)) => :flonum
  (let ((eb (fxand e #xff)))
    (cond
     ((fx= eb 255) 0.0)
     ((fx= eb 0)   (expt 2.0 -127))
     (else         (expt 2.0 (fx- eb 127))))))

(def (oracle-mxfp4-e2m1-to-f32 (nib : :fixnum)) => :flonum
  (vector-ref %mxfp4-e2m1-lut (fxand nib #xf)))

(def (oracle-mxfp4-pack-e2m1 (v : :real)) => :fixnum
  (let ((vf (exact->inexact v)))
    (if (not (finite? vf))
      0
      (let* ((sign (if (< vf 0.0) 8 0))
             (a (abs vf))
             (code (cond
                    ((<= a 0.25) 0)
                    ((<  a 0.75) 1)
                    ((<= a 1.25) 2)
                    ((<  a 1.75) 3)
                    ((<= a 2.50) 4)
                    ((<  a 3.50) 5)
                    ((<= a 5.00) 6)
                    (else        7))))
        (if (fx= code 0) 0 (fxior sign code))))))

;; Encode 32 real elements into one 17-byte `block_mxfp4` matching
;; `kont_quantize_f32_to_mxfp4_block` (`csrc/core/dtype_traits.c:240-265`) bit-for-bit.
(def (oracle-mxfp4-quantize-block (x32 : :vector)) => :vector
  (when (not (fx= (vector-length x32) 32))
    (error "oracle-mxfp4-quantize-block requires 32-element vector" (vector-length x32)))
  (let* ((amax (let lp ((i 0) (m 0.0))
                 (if (fx= i 32)
                   m
                   (let ((xi (exact->inexact (vector-ref x32 i))))
                     (lp (fx+ i 1)
                         (if (and (finite? xi) (> (abs xi) m)) (abs xi) m))))))
         (out (make-vector 17 0)))
    (if (= amax 0.0)
      (begin
        (vector-set! out 0 127)
        out)
      (let* ((raw-exp (inexact->exact (ceiling (/ (log (/ amax 6.0)) (log 2.0)))))
             (sh-exp (cond ((fx< raw-exp -127) -127)
                           ((fx> raw-exp 125) 125)
                           (else raw-exp)))
             (e (fx+ sh-exp 127))
             (scale (oracle-e8m0-to-f32 e))
             (inv-s (if (> scale 0.0) (/ 1.0 scale) 0.0)))
        (vector-set! out 0 e)
        (let lp ((j 0))
          (when (fx< j 16)
            (let ((q0 (oracle-mxfp4-pack-e2m1 (* (exact->inexact (vector-ref x32 j)) inv-s)))
                  (q1 (oracle-mxfp4-pack-e2m1 (* (exact->inexact (vector-ref x32 (fx+ j 16))) inv-s))))
              (vector-set! out (fx+ 1 j) (fxior (fxand q0 #xf) (fxarithmetic-shift-left (fxand q1 #xf) 4))))
            (lp (fx+ j 1))))
        out))))

;; Decode one 17-byte `block_mxfp4` (`byte 0 = E8M0`, `bytes 1..16 = qs`)
;; into 32 exact FP32-equivalent flonums (`lo = [0..15]`, `hi = [16..31]`).
(def (oracle-mxfp4-dequant-block (b17 : :vector)) => :vector
  (when (not (fx= (vector-length b17) 17))
    (error "oracle-mxfp4-dequant-block requires 17-byte vector" (vector-length b17)))
  (let ((s (oracle-e8m0-to-f32 (vector-ref b17 0)))
        (out (make-vector 32 0.0)))
    (let lp ((j 0))
      (when (fx< j 16)
        (let ((qb (fxand (vector-ref b17 (fx+ 1 j)) #xff)))
          (vector-set! out j (* (oracle-mxfp4-e2m1-to-f32 (fxand qb #xf)) s))
          (vector-set! out (fx+ j 16)
                       (* (oracle-mxfp4-e2m1-to-f32 (fxarithmetic-shift-right qb 4)) s)))
        (lp (fx+ j 1))))
    out))

;;; =========================================================================
;;; 2b. IEEE-754 FP16, OCP FP8 E4M3FN, and Split-SoA Q8_0 KV Oracles (ADR-0044)
;;;     Exact bit-for-bit mirror of `csrc/formats/safetensors.c:22-89`,
;;;     `csrc/core/dtype_traits.c:24-71,97-108`, and `cpu_quantize_vec_q8_0_kv`.
;;; =========================================================================

(def (%exact-floor-log2 (a : :flonum)) => :fixnum
  (let* ((e0 (inexact->exact (floor (/ (log a) (log 2.0)))))
         (e1 (let up ((e e0))
               (if (>= a (expt 2.0 (fx+ e 1))) (up (fx+ e 1)) e))))
    (let dn ((e e1))
      (if (< a (expt 2.0 e)) (dn (fx- e 1)) e))))

(def (%neg-zero? (v : :flonum)) => :boolean
  (and (= v 0.0) (< (/ 1.0 v) 0.0)))

;; Exact IEEE-754 binary16 -> flonum decoder (`kont_f16_to_f32`).
(def (oracle-f16-to-f32 (h : :fixnum)) => :flonum
  (let* ((hb   (fxand h #xffff))
         (sign (fxarithmetic-shift-right hb 15))
         (exp  (fxand (fxarithmetic-shift-right hb 10) #x1f))
         (mant (fxand hb #x3ff)))
    (cond
     ((fx= exp 0)
      (if (fx= mant 0)
        (if (fx= sign 1) -0.0 0.0)
        (let ((v (* (exact->inexact mant) (expt 2.0 -24))))
          (if (fx= sign 1) (- v) v))))
     ((fx= exp 31)
      (if (fx= mant 0)
        (if (fx= sign 1) -inf.0 +inf.0)
        +nan.0))
     (else
      (let ((v (* (+ 1.0 (/ (exact->inexact mant) 1024.0))
                  (expt 2.0 (fx- exp 15)))))
        (if (fx= sign 1) (- v) v))))))

;; Exact IEEE-754 binary16 RNE encoder (`kont_pack_f16` on finite inputs;
;; finite overflow saturates cleanly to `±65504.0` = `0x7BFF`/`0xFBFF`).
(def (oracle-f16-pack (f : :real)) => :fixnum
  (let ((vf (exact->inexact f)))
    (cond
     ((nan? vf) #x7e00)
     (else
      (let* ((neg? (or (< vf 0.0) (%neg-zero? vf)))
             (sign (if neg? #x8000 0))
             (a (abs vf)))
        (cond
         ((infinite? vf) (fxior sign #x7c00))
         ((= a 0.0) sign)
         ((>= a 65504.0) (fxior sign #x7bff))
         ((< a (expt 2.0 -14))
          (let ((q (inexact->exact (round (* a (expt 2.0 24))))))
            (cond
             ((fx<= q 0) sign)
             ((fx>= q 1024) (fxior sign #x0400))
             (else (fxior sign q)))))
         (else
          (let* ((e (%exact-floor-log2 a))
                 (m-raw (inexact->exact (round (* (/ a (expt 2.0 e)) 1024.0))))
                 (e-adj (if (fx>= m-raw 2048) (fx+ e 1) e))
                 (m-adj (if (fx>= m-raw 2048) 1024 m-raw))
                 (exp-bits (fx+ e-adj 15)))
            (if (fx>= exp-bits 31)
              (fxior sign #x7bff)
              (fxior sign (fxior (fxarithmetic-shift-left exp-bits 10)
                                 (fxand m-adj #x3ff))))))))))))

;; Exact OCP FP8 E4M3FN decoder (`kont_fp8_e4m3_to_f32`):
;; 1 sign, 4 exp (bias 7), 3 mant; no Inf, NaN = `0x7F`/`0xFF`, max = `±448.0`.
(def (oracle-fp8-e4m3-to-f32 (bits : :fixnum)) => :flonum
  (let* ((b    (fxand bits #xff))
         (sign (fxand (fxarithmetic-shift-right b 7) 1))
         (exp  (fxand (fxarithmetic-shift-right b 3) #xf))
         (mant (fxand b 7)))
    (if (and (fx= exp 15) (fx= mant 7))
      +nan.0
      (let ((v (if (fx= exp 0)
                 (* (exact->inexact mant) (expt 2.0 -9))
                 (* (+ 1.0 (* (exact->inexact mant) 0.125))
                    (expt 2.0 (fx- exp 7))))))
        (if (fx= sign 1) (- v) v)))))

;; Exact OCP FP8 E4M3FN RNE encoder (`kont_pack_fp8_e4m3`).
(def (oracle-fp8-e4m3-pack (f : :real)) => :fixnum
  (let* ((vf   (exact->inexact f))
         (neg? (and (not (nan? vf)) (or (< vf 0.0) (%neg-zero? vf))))
         (sign (if neg? #x80 0)))
    (if (nan? vf)
      #x7f
      (let ((a (abs vf)))
        (cond
         ((>= a 448.0) (fxior sign #x7e))
         ((< a (expt 2.0 -6))
          (let ((q (inexact->exact (round (* a 512.0)))))
            (cond
             ((fx<= q 0) sign)
             ((fx>= q 8) (fxior sign #x08))
             (else (fxior sign q)))))
         (else
          (let* ((e (%exact-floor-log2 a))
                 (m-raw (inexact->exact (round (* (/ a (expt 2.0 e)) 8.0))))
                 (e-adj (if (fx>= m-raw 16) (fx+ e 1) e))
                 (m-adj (if (fx>= m-raw 16) 8 m-raw))
                 (exp-fp8 (fx+ e-adj 7))
                 (code (fxior (fxarithmetic-shift-left exp-fp8 3) (fxand m-adj 7))))
            (fxior sign (if (fx> code #x7e) #x7e code)))))))))

;; Exact Split-SoA Q8_0 KV 32-element block encoder (`kont_q8_0_kv_quantize_dequant_f32`):
;; returns 34-byte vector `[d16_lo, d16_hi, q0..q31]` (two's-complement uint8).
(def (oracle-q8-0-quantize-block (x32 : :vector)) => :vector
  (when (not (fx= (vector-length x32) 32))
    (error "oracle-q8-0-quantize-block requires 32-element vector" (vector-length x32)))
  (let* ((amax (let lp ((i 0) (m 0.0))
                 (if (fx= i 32)
                   m
                   (let ((xi (exact->inexact (vector-ref x32 i))))
                     (lp (fx+ i 1)
                         (if (and (finite? xi) (> (abs xi) m)) (abs xi) m))))))
         (sc-raw (if (> amax 0.0) (/ amax 127.0) 0.0))
         (sc-clamped (if (> sc-raw 65504.0) 65504.0 sc-raw))
         (d16 (oracle-f16-pack sc-clamped))
         (df (oracle-f16-to-f32 d16))
         (inv (if (> df 0.0) (/ 1.0 df) 0.0))
         (out (make-vector 34 0)))
    (vector-set! out 0 (fxand d16 #xff))
    (vector-set! out 1 (fxand (fxarithmetic-shift-right d16 8) #xff))
    (let lp ((i 0))
      (when (fx< i 32)
        (let* ((xi (exact->inexact (vector-ref x32 i)))
               (qf (if (finite? xi) (inexact->exact (round (* xi inv))) 0))
               (qc (cond ((fx> qf 127) 127)
                         ((fx< qf -127) -127)
                         (else qf))))
          (vector-set! out (fx+ 2 i) (fxand qc #xff)))
        (lp (fx+ i 1))))
    out))

;; Exact Q8_0 34-byte block decoder (`dequant_q8_0_row`).
(def (oracle-q8-0-dequant-block (b34 : :vector)) => :vector
  (when (not (fx= (vector-length b34) 34))
    (error "oracle-q8-0-dequant-block requires 34-byte vector" (vector-length b34)))
  (let* ((lo (fxand (vector-ref b34 0) #xff))
         (hi (fxand (vector-ref b34 1) #xff))
         (d16 (fxior lo (fxarithmetic-shift-left hi 8)))
         (d (oracle-f16-to-f32 d16))
         (out (make-vector 32 0.0)))
    (let lp ((i 0))
      (when (fx< i 32)
        (let* ((ub (fxand (vector-ref b34 (fx+ 2 i)) #xff))
               (sb (if (fx>= ub 128) (fx- ub 256) ub)))
          (vector-set! out i (* (exact->inexact sb) d)))
        (lp (fx+ i 1))))
    out))

;;; =========================================================================
;;; 2c. Parametric 2D Block-Scaled FP8 & Chained FNV-64 Prefix Block Oracles
;;;     Exact mirror of `csrc/formats/safetensors_fp8_block.c:132-159` and
;;;     `kont_prefix_block_hashes_s32` (`csrc/core/scheduler.c`, ADR-0045).
;;; =========================================================================

;; Exact 2D block-scale flat index `(r / br) * scols + (c / bc)`.
(def (oracle-fp8-2d-scale-index (r : :fixnum) (c : :fixnum)
                                (br : :fixnum) (bc : :fixnum) (scols : :fixnum))
  => :fixnum
  (when (or (fx< r 0) (fx< c 0) (fx<= br 0) (fx<= bc 0) (fx<= scols 0))
    (error "oracle-fp8-2d-scale-index invalid args" r c br bc scols))
  (fx+ (fx* (fxquotient r br) scols) (fxquotient c bc)))

;; Exact GCD row-block refinement for per-expert 2D-FP8 scales when
;; `exp-rows % br != 0` (`csrc/formats/safetensors_fp8_block.c:132-159`).
;; Returns `(values g refined-scales-vector)` where `g = gcd(exp-rows, br)`.
(def (oracle-fp8-2d-gcd-refine-scales (expert-scales : :vector)
                                      (n-experts : :fixnum)
                                      (exp-rows : :fixnum)
                                      (br : :fixnum)
                                      (scols : :fixnum))
  (when (or (fx<= n-experts 0) (fx<= exp-rows 0) (fx<= br 0) (fx<= scols 0))
    (error "oracle-fp8-2d-gcd-refine-scales invalid geometry" n-experts exp-rows br scols))
  (let* ((g (let glp ((a exp-rows) (b br))
              (if (fx= b 0) a (glp b (fxremainder a b)))))
         (k-sub (fxquotient br g))
         (src-sr (fxquotient (fx+ exp-rows (fx- br 1)) br))
         (dst-sr (fxquotient exp-rows g))
         (src-per (fx* src-sr scols))
         (dst-per (fx* dst-sr scols))
         (out (make-vector (fx* n-experts dst-per) 0.0)))
    (let elp ((e 0))
      (when (fx< e n-experts)
        (let ((sbase (fx* e src-per))
              (dbase (fx* e dst-per)))
          (let jlp ((j 0))
            (when (fx< j dst-sr)
              (let ((sb (fxquotient j k-sub)))
                (let clp ((c 0))
                  (when (fx< c scols)
                    (vector-set! out (fx+ dbase (fx* j scols) c)
                                 (exact->inexact
                                  (vector-ref expert-scales (fx+ sbase (fx* sb scols) c))))
                    (clp (fx+ c 1)))))
              (jlp (fx+ j 1)))))
        (elp (fx+ e 1))))
    (values g out)))

;; Exact parametric 2D block-scaled FP8 matvec `y = (W_fp8 * scale_inv) * x`
;; in canonical column order `0 .. cols - 1`.
(def (oracle-fp8-2d-block-matvec-f32 (w-fp8 : :vector) (scale-inv : :vector)
                                     (x : :vector) (rows : :fixnum) (cols : :fixnum)
                                     (br : :fixnum) (bc : :fixnum))
  => :vector
  (when (or (fx<= rows 0) (fx<= cols 0) (fx<= br 0) (fx<= bc 0)
            (not (fx= (vector-length w-fp8) (fx* rows cols)))
            (not (fx= (vector-length x) cols)))
    (error "oracle-fp8-2d-block-matvec-f32 invalid geometry" rows cols br bc))
  (let* ((scols (fxquotient (fx+ cols (fx- bc 1)) bc))
         (out (make-vector rows 0.0)))
    (let rlp ((r 0))
      (when (fx< r rows)
        (let ((rbase (fx* r cols))
              (sr (fxquotient r br)))
          (vector-set! out r
            (let clp ((c 0) (acc 0.0))
              (if (fx= c cols)
                acc
                (let* ((w0 (oracle-fp8-e4m3-to-f32 (vector-ref w-fp8 (fx+ rbase c))))
                       (sc (exact->inexact (vector-ref scale-inv (fx+ (fx* sr scols) (fxquotient c bc)))))
                       (xc (exact->inexact (vector-ref x c))))
                  (clp (fx+ c 1) (+ acc (* (* w0 sc) xc))))))))
        (rlp (fx+ r 1))))
    out))

(def +fnv64-offset+ #xcbf29ce484222325)
(def +fnv64-prime+  #x100000001b3)
(def +u64-mask+     #xffffffffffffffff)

;; Exact 64-bit chained FNV-1a prefix-block Merkle hash oracle matching
;; `kont_prefix_block_hashes_s32` (`csrc/core/scheduler.c`) bit-for-bit.
(def (oracle-prefix-block-hashes (toks : :vector) (tpb : :fixnum) (scope-salt : :integer))
  => :vector
  (when (fx<= tpb 0)
    (error "oracle-prefix-block-hashes requires tpb > 0" tpb))
  (let* ((n-toks (vector-length toks))
         (n-blks (fxquotient n-toks tpb))
         (out (make-vector n-blks 0))
         (salt (bitwise-and scope-salt +u64-mask+)))
    (let blp ((b 0) (h (bitwise-xor +fnv64-offset+ salt)))
      (when (fx< b n-blks)
        (let* ((h1 (bitwise-and (* (bitwise-xor h b) +fnv64-prime+) +u64-mask+))
               (base (fx* b tpb))
               (h2 (let ilp ((i 0) (acc h1))
                     (if (fx= i tpb)
                       acc
                       (let ((tv (bitwise-and (vector-ref toks (fx+ base i)) #xffffffff)))
                         (ilp (fx+ i 1)
                              (bitwise-and (* (bitwise-xor acc tv) +fnv64-prime+) +u64-mask+)))))))
          (vector-set! out b h2)
          (blp (fx+ b 1) h2))))
    out))

;;; =========================================================================
;;; 3. Speculative N-Gram, Tree Branch Proposer & Greedy Verification Oracles
;;;    Exact bit-for-bit mirror of `csrc/core/speculative.c:29-195`.
;;; =========================================================================

(def (%slice-equal? (v : :vector) (a : :fixnum) (b : :fixnum) (len : :fixnum)) => :boolean
  (let lp ((k 0))
    (cond
     ((fx= k len) #t)
     ((not (fx= (vector-ref v (fx+ a k)) (vector-ref v (fx+ b k)))) #f)
     (else (lp (fx+ k 1))))))

;; Exact reference specification of `kont_spec_propose_ngram` (`csrc/core/speculative.c`).
;; Returns a vector of proposed draft token IDs (length in `0 .. max-w`).
(def (oracle-spec-propose-ngram (history : :vector)
                                (max-w : :fixnum)
                                (min-ngram : :fixnum))
  => :vector
  (let ((hist-len (vector-length history)))
    (if (or (fx<= max-w 0) (fx< hist-len 4))
      '#()
      (let* ((min-n (if (fx< min-ngram 2) 2 min-ngram))
             (max-n (if (fx> hist-len 7) 6 (fx- hist-len 2))))
        (if (fx< max-n min-n)
          '#()
          (let n-lp ((n max-n))
            (if (fx< n min-n)
              '#()
              (let ((pat-start (fx- hist-len n))
                    (limit (fx- hist-len n)))
                (let pos-lp ((pos (fx- limit 1)))
                  (if (fx< pos 0)
                    (n-lp (fx- n 1))
                    (if (and (fx= (vector-ref history pos)
                                  (vector-ref history pat-start))
                             (fx= (vector-ref history (fx+ pos (fx- n 1)))
                                  (vector-ref history (fx+ pat-start (fx- n 1))))
                             (%slice-equal? history pos pat-start n))
                      (let* ((start (fx+ pos n))
                             (avail (fx- hist-len start)))
                        (if (fx= avail 0)
                          (pos-lp (fx- pos 1))
                          (let* ((take (if (fx< avail max-w) avail max-w))
                                 (out (make-vector take 0)))
                            (let cp ((k 0))
                              (when (fx< k take)
                                (vector-set! out k (vector-ref history (fx+ start k)))
                                (cp (fx+ k 1))))
                            out)))
                      (pos-lp (fx- pos 1)))))))))))))

;; Exact reference specification of `kont_spec_propose_tree_branches`:
;; returns a list of candidate branch vectors (at most `min(max-branches, 4)`)
;; whose leading tokens are pairwise distinct (Quint Spec #8 `invUniqueOracleWinner`).
(def (oracle-spec-propose-tree-branches (history : :vector)
                                        (max-w : :fixnum)
                                        (min-ngram : :fixnum)
                                        (max-branches : :fixnum))
  => :list
  (let ((hist-len (vector-length history)))
    (if (or (fx<= max-w 0) (fx<= max-branches 0) (fx< hist-len 4))
      '()
      (let* ((cap (if (fx> max-branches 4) 4 max-branches))
             (min-n (if (fx< min-ngram 2) 2 min-ngram))
             (max-n (if (fx> hist-len 7) 6 (fx- hist-len 2))))
        (if (fx< max-n min-n)
          '()
          (let ((seen '())
                (branches '())
                (found 0))
            (let n-lp ((n max-n))
              (when (and (fx>= n min-n) (fx< found cap))
                (let ((pat-start (fx- hist-len n))
                      (limit (fx- hist-len n)))
                  (let pos-lp ((pos (fx- limit 1)))
                    (when (and (fx>= pos 0) (fx< found cap))
                      (when (and (fx= (vector-ref history pos)
                                      (vector-ref history pat-start))
                                 (fx= (vector-ref history (fx+ pos (fx- n 1)))
                                      (vector-ref history (fx+ pat-start (fx- n 1))))
                                 (%slice-equal? history pos pat-start n))
                        (let* ((start (fx+ pos n))
                               (avail (fx- hist-len start)))
                          (when (fx> avail 0)
                            (let ((lead (vector-ref history start)))
                              (unless (memv lead seen)
                                (let* ((take (if (fx< avail max-w) avail max-w))
                                       (br (make-vector take 0)))
                                  (let cp ((k 0))
                                    (when (fx< k take)
                                      (vector-set! br k (vector-ref history (fx+ start k)))
                                      (cp (fx+ k 1))))
                                  (set! seen (cons lead seen))
                                  (set! branches (cons br branches))
                                  (set! found (fx+ found 1))))))))
                      (pos-lp (fx- pos 1)))))
                (n-lp (fx- n 1))))
            (reverse branches)))))))

;; Exact greedy 0-ULP speculative verification loop (Lean Theorem 18):
;; `oracle-tokens` has length `draft-len + 1`. Always accepts `1 .. draft-len + 1`.
(def (oracle-spec-verify-greedy (drafts : :vector) (oracle-tokens : :vector)) => :vector
  (let ((dlen (vector-length drafts)))
    (when (not (fx= (vector-length oracle-tokens) (fx+ dlen 1)))
      (error "oracle-spec-verify-greedy length mismatch" dlen (vector-length oracle-tokens)))
    (let ((acc '()))
      (let lp ((i 0))
        (let ((yi (vector-ref oracle-tokens i)))
          (set! acc (cons yi acc))
          (if (or (fx= i dlen) (not (fx= yi (vector-ref drafts i))))
            (list->vector (reverse acc))
            (lp (fx+ i 1))))))))

;; Exact COW prefix block retention formula (`csrc/core/speculative.c:192-193`):
;; `keep_blks = ceil((cur_pos + accepted) / tpb)`.
(def (oracle-spec-keep-blocks (cur-pos : :fixnum) (accepted : :fixnum) (tpb : :fixnum))
  => :fixnum
  (when (or (fx< cur-pos 0) (fx< accepted 1) (fx<= tpb 0))
    (error "oracle-spec-keep-blocks invalid args" cur-pos accepted tpb))
  (fxquotient (fx+ (fx+ cur-pos accepted) (fx- tpb 1)) tpb))

;;; =========================================================================
;;; 4. Split-K Flash-Decoding Online-Softmax & Byte-DFA Bitset Oracles
;;; =========================================================================

;; Pure-Scheme reference oracle for 2-pass Split-K Flash-Decoding GQA:
;; partitions `scores` (length T) and `values` (vector of T vectors of dim D)
;; into `n-splits` disjoint contiguous chunks, runs exact online-softmax per
;; split, and combines in canonical index order `0 .. n-splits - 1`.
;; Mathematically identical to single-pass softmax-weighted average.
(def (oracle-splitk-gqa-combine (scores : :vector)
                                (values-mat : :vector)
                                (n-splits : :fixnum))
  => :vector
  (let* ((T (vector-length scores))
         (S (if (fx> n-splits 0) n-splits 1)))
    (when (or (fx<= T 0) (not (fx= (vector-length values-mat) T)))
      (error "oracle-splitk-gqa-combine invalid geometry" T (vector-length values-mat)))
    (let* ((D (vector-length (vector-ref values-mat 0)))
           (chunk (fxquotient (fx+ T (fx- S 1)) S))
           (ms (make-vector S -1.0e38))
           (ls (make-vector S 0.0))
           (os (make-vector S #f)))
      ;; Pass 1: independent online-softmax per disjoint split `[t0, t1)`.
      (let slp ((s 0))
        (when (fx< s S)
          (let* ((t0 (fx* s chunk))
                 (t1 (fxmin T (fx+ t0 chunk)))
                 (acc (make-vector D 0.0)))
            (vector-set! os s acc)
            (when (fx< t0 t1)
              (let tlp ((t t0) (m-cur -1.0e38) (l-cur 0.0))
                (if (fx= t t1)
                  (begin
                    (vector-set! ms s m-cur)
                    (vector-set! ls s l-cur))
                  (let* ((sc (exact->inexact (vector-ref scores t)))
                         (m-new (if (fx= t t0) sc (if (> sc m-cur) sc m-cur)))
                         (alpha (if (fx= t t0) 0.0 (exp (- m-cur m-new))))
                         (pv (exp (- sc m-new)))
                         (vt (vector-ref values-mat t)))
                    (let dlp ((d 0))
                      (when (fx< d D)
                        (vector-set! acc d (+ (* (vector-ref acc d) alpha)
                                              (* pv (exact->inexact (vector-ref vt d)))))
                        (dlp (fx+ d 1))))
                    (tlp (fx+ t 1) m-new (+ (* l-cur alpha) pv)))))))
          (slp (fx+ s 1))))
      ;; Pass 2: canonical order `s = 0 .. S-1` log-sum-exp combine.
      (let* ((g-max (let mlp ((s 0) (gm -1.0e38))
                      (if (fx= s S)
                        gm
                        (let ((ls-s (vector-ref ls s))
                              (ms-s (vector-ref ms s)))
                          (mlp (fx+ s 1) (if (and (> ls-s 0.0) (> ms-s gm)) ms-s gm))))))
             (g-sum (let llp ((s 0) (gs 0.0))
                      (if (fx= s S)
                        gs
                        (let ((ls-s (vector-ref ls s)))
                          (llp (fx+ s 1)
                               (if (> ls-s 0.0)
                                 (+ gs (* ls-s (exp (- (vector-ref ms s) g-max))))
                                 gs))))))
             (inv-l (if (> g-sum 0.0) (/ 1.0 g-sum) 0.0))
             (out (make-vector D 0.0)))
        (let dlp ((d 0))
          (when (fx< d D)
            (let ((sum-d
                   (let clp ((s 0) (acc 0.0))
                     (if (fx= s S)
                       acc
                       (let ((ls-s (vector-ref ls s)))
                         (clp (fx+ s 1)
                              (if (> ls-s 0.0)
                                (+ acc (* (vector-ref (vector-ref os s) d)
                                          (exp (- (vector-ref ms s) g-max))))
                                acc)))))))
              (vector-set! out d (* sum-d inv-l)))
            (dlp (fx+ d 1))))
        out))))

;; Pure-Scheme reference oracle for fail-closed vocab bitset intersection
;; `(allow ∩ ~ban)` over `[0, vocab-size)`. Out-of-bounds indices are ignored
;; fail-closed (never wrap or corrupt adjacent words); returns exact popcount.
(def (oracle-dfa-bitset-intersect-popcount (vocab-size : :fixnum)
                                           (allow-list : :list)
                                           (ban-list : :list))
  => :fixnum
  (if (fx<= vocab-size 0)
    0
    (let ((bits (make-u8vector vocab-size 0)))
      (for-each (lambda (tok)
                  (when (and (fixnum? tok) (fx>= tok 0) (fx< tok vocab-size))
                    (u8vector-set! bits tok 1)))
                allow-list)
      (for-each (lambda (tok)
                  (when (and (fixnum? tok) (fx>= tok 0) (fx< tok vocab-size))
                    (u8vector-set! bits tok 0)))
                ban-list)
      (let lp ((i 0) (cnt 0))
        (if (fx= i vocab-size)
          cnt
          (lp (fx+ i 1) (fx+ cnt (u8vector-ref bits i))))))))

;;; =========================================================================
;;; 6. Deterministic Multi-Mode Sampler Reference Oracles (Matches `sampler.c`)
;;; =========================================================================

(def +oracle-u64-mask+ #xffffffffffffffff)

;; Exact 64-bit unsigned SplitMix64 mixer matching `csrc/core/sampler.c`.
(def (oracle-splitmix64-mix (z-in : :integer)) => :integer
  (let* ((z0 (bitwise-and (+ z-in #x9e3779b97f4a7c15) +oracle-u64-mask+))
         (z1 (bitwise-and (* (bitwise-xor z0 (arithmetic-shift z0 -30)) #xbf58476d1ce4e5b9)
                          +oracle-u64-mask+))
         (z2 (bitwise-and (* (bitwise-xor z1 (arithmetic-shift z1 -27)) #x94d049bb133111eb)
                          +oracle-u64-mask+)))
    (bitwise-and (bitwise-xor z2 (arithmetic-shift z2 -31)) +oracle-u64-mask+)))

;; Exact 53-bit IEEE-754 uniform double in `[0, 1)` keyed solely by `(seed, step)`.
(def (oracle-sampler-uniform (seed : :integer) (step : :integer)) => :flonum
  (let* ((s64 (bitwise-and seed +oracle-u64-mask+))
         (st64 (bitwise-and (* (bitwise-and step #xffffffff) #x9e3779b97f4a7c15)
                            +oracle-u64-mask+))
         (z (oracle-splitmix64-mix
              (bitwise-xor (bitwise-xor s64 st64) #x517cc1b727220a95))))
    (* (exact->inexact (arithmetic-shift z -11))
       (/ 1.0 9007199254740992.0))))

;; Exact bijective multi-choice sub-seed matching `kont_sampler_choice_seed`.
(def (oracle-sampler-choice-seed (base-seed : :integer) (choice-idx : :integer)) => :integer
  (let ((b64 (bitwise-and base-seed +oracle-u64-mask+))
        (c32 (bitwise-and choice-idx #xffffffff)))
    (if (= c32 0)
      b64
      (let* ((raw (oracle-splitmix64-mix
                    (bitwise-and (* c32 #x9e3779b97f4a7c15) +oracle-u64-mask+)))
             (salt (if (= raw 0) 1 raw)))
        (bitwise-xor b64 salt)))))

;; Simple deterministic merge-sort for `(cons score tok-id)` descending by score,
;; ascending by `tok-id` (exact match to `cmp_cand_desc` in `csrc/core/sampler.c`).
(def (%oracle-cand-better? a b) => :boolean
  (let ((va (car a)) (vb (car b)))
    (cond ((> va vb) #t)
          ((< va vb) #f)
          (else (fx< (cdr a) (cdr b))))))

(def (%oracle-sort-cands (xs : :list)) => :list
  (letrec ((merge (lambda (a b)
                    (cond ((null? a) b)
                          ((null? b) a)
                          ((%oracle-cand-better? (car a) (car b))
                           (cons (car a) (merge (cdr a) b)))
                          (else
                           (cons (car b) (merge a (cdr b)))))))
           (msort (lambda (lst n)
                    (cond ((fx<= n 1) lst)
                          (else
                           (let* ((h (fxquotient n 2))
                                  (left (let lp ((k h) (p lst) (acc '()))
                                          (if (fx= k 0) (reverse acc)
                                            (lp (fx- k 1) (cdr p) (cons (car p) acc)))))
                                  (right (let lp ((k h) (p lst))
                                           (if (fx= k 0) p (lp (fx- k 1) (cdr p))))))
                             (merge (msort left h) (msort right (fx- n h)))))))))
    (msort xs (length xs))))

;; Pure-Scheme reference oracle matching `kont_sample_logits_ex` in `csrc/core/sampler.c`:
;;   - `logits`: vector or f32vector of raw logits (`length = V`)
;;   - `allowed-mask`: `#f` (all allowed) or `u8vector` of length `V` (`1` = allowed)
;;   - `hist-list`: list of previously generated token IDs (multiplicity preserved)
;;   - `bias-alist`: list of `(cons tok-id bias)` (clamped `[-100, 100]`, last-write-wins)
;;   - returns `(vector chosen-tok chosen-logprob top-ids-vec top-lps-vec)`.
(def (oracle-sample-logits-ex logits
                              allowed-mask
                              (hist-list : :list)
                              (bias-alist : :list)
                              (temperature : :real)
                              (top-p : :real)
                              (min-p : :real)
                              (top-k : :fixnum)
                              (rep-pen : :real)
                              (pres-pen : :real)
                              (freq-pen : :real)
                              (seed : :integer)
                              (step : :fixnum)
                              (top-n : :fixnum)
                              (need-logprobs? : :boolean))
  => :vector
  (let* ((V (if (f32vector? logits) (f32vector-length logits) (vector-length logits)))
         (get-logit (if (f32vector? logits)
                      (lambda (i) (exact->inexact (f32vector-ref logits i)))
                      (lambda (i) (exact->inexact (vector-ref logits i)))))
         (temp (exact->inexact temperature))
         (do-stoch? (> temp 0.0))
         (inv-temp (if do-stoch? (/ 1.0 temp) 1.0))
         (tp-raw (exact->inexact top-p))
         (eff-top-p (if (or (<= tp-raw 0.0) (> tp-raw 1.0)) 1.0 tp-raw))
         (mp-raw (exact->inexact min-p))
         (eff-min-p (cond ((< mp-raw 0.0) 0.0) ((> mp-raw 1.0) 1.0) (else mp-raw)))
         (rp (exact->inexact rep-pen))
         (pp (exact->inexact pres-pen))
         (fp (exact->inexact freq-pen))
         (eff-top-n (cond ((fx< top-n 0) 0) ((fx> top-n 20) 20) (else top-n)))
         (want-lp? (or need-logprobs? (fx> eff-top-n 0)))
         (bias-ht (make-hash-table))
         (hist-ht (make-hash-table)))
    (for-each
      (lambda (e)
        (let ((tid (car e)) (bv (exact->inexact (cdr e))))
          (when (and (fixnum? tid) (fx>= tid 0) (fx< tid V))
            (let ((cb (cond ((< bv -100.0) -100.0) ((> bv 100.0) 100.0) (else bv))))
              (hash-put! bias-ht tid cb)))))
      bias-alist)
    (when (or (> rp 1.0) (not (= pp 0.0)) (not (= fp 0.0)))
      (for-each
        (lambda (tid)
          (when (fixnum? tid)
            (hash-put! hist-ht tid (fx+ (or (hash-get hist-ht tid) 0) 1))))
        hist-list))
    (let* ((adjust
            (lambda (v)
              (let* ((lv0 (get-logit v))
                     (bv (hash-get bias-ht v))
                     (lv1 (if bv (+ lv0 bv) lv0))
                     (cnt (hash-get hist-ht v)))
                (if (and cnt (fx> cnt 0))
                  (let* ((lv2 (if (> rp 1.0)
                                (if (> lv1 0.0) (/ lv1 rp) (* lv1 rp))
                                lv1))
                         (lv3 (if (not (= fp 0.0)) (- lv2 (* fp (exact->inexact cnt))) lv2)))
                    (if (not (= pp 0.0)) (- lv3 pp) lv3))
                  lv1))))
           (allowed?
            (lambda (v)
              (or (not allowed-mask) (not (fx= (u8vector-ref allowed-mask v) 0)))))
           ;; Pass 1: max adjusted logit, greedy winner, and top-N candidates.
           (max-adj 0.0)
           (best-tok -1)
           (allowed-cnt 0)
           (all-cands '()))
      (let lp ((v 0))
        (when (fx< v V)
          (when (allowed? v)
            (let ((lv (adjust v)))
              (when (finite? lv)
                (set! allowed-cnt (fx+ allowed-cnt 1))
                (when (or (fx< best-tok 0) (> lv max-adj))
                  (set! max-adj lv)
                  (set! best-tok v))
                (when (fx> eff-top-n 0)
                  (set! all-cands (cons (cons lv v) all-cands))))))
          (lp (fx+ v 1))))
      (if (or (fx= allowed-cnt 0) (fx< best-tok 0))
        (vector -1 0.0 '#() '#())
        (let* ((lse-raw
                (if (not want-lp?)
                  0.0
                  (let lp ((v 0) (se 0.0))
                    (if (fx= v V)
                      (+ max-adj (log (if (> se 0.0) se 1.0)))
                      (if (allowed? v)
                        (let ((lv (adjust v)))
                          (lp (fx+ v 1) (if (finite? lv) (+ se (exp (- lv max-adj))) se)))
                        (lp (fx+ v 1) se))))))
               (chosen-tok best-tok)
               (chosen-adj max-adj))
          ;; Pass 3: stochastic min_p + top_k + top_p + SplitMix64 sampling.
          (when (and do-stoch? (fx> allowed-cnt 1))
            (let* ((max-scaled (* max-adj inv-temp))
                   (thresh0 (- max-scaled 24.0))
                   (thresh (if (> eff-min-p 0.0)
                             (let ((mp-t (if (>= eff-min-p 1.0)
                                           max-scaled
                                           (+ max-scaled (log eff-min-p)))))
                               (if (> mp-t thresh0) mp-t thresh0))
                             thresh0))
                   (raw-sc
                    (let lp ((v 0) (acc '()))
                      (if (fx= v V)
                        acc
                        (if (allowed? v)
                          (let ((lv (adjust v)))
                            (if (finite? lv)
                              (let ((sv (* lv inv-temp)))
                                (lp (fx+ v 1) (if (>= sv thresh) (cons (cons sv v) acc) acc)))
                              (lp (fx+ v 1) acc)))
                          (lp (fx+ v 1) acc))))))
              (when (pair? raw-sc)
                (let* ((sorted (%oracle-sort-cands raw-sc))
                       (n-all (length sorted))
                       (keep0 (if (and (fx> top-k 0) (fx< top-k n-all)) top-k n-all))
                       (cvec (make-vector keep0 #f))
                       (pvec (make-f64vector keep0 0.0))
                       (sum-p 0.0))
                  (let lp ((i 0) (xs sorted))
                    (when (fx< i keep0)
                      (let* ((c (car xs))
                             (pv (exp (- (car c) max-scaled))))
                        (vector-set! cvec i (cdr c))
                        (f64vector-set! pvec i pv)
                        (set! sum-p (+ sum-p pv))
                        (lp (fx+ i 1) (cdr xs)))))
                  (when (> sum-p 0.0)
                    (let ((keep keep0))
                      (when (< eff-top-p 1.0)
                        (let lp ((i 0) (cum 0.0))
                          (when (fx< i keep)
                            (let ((ncum (+ cum (/ (f64vector-ref pvec i) sum-p))))
                              (if (>= ncum eff-top-p)
                                (set! keep (fx+ i 1))
                                (lp (fx+ i 1) ncum)))))
                        (set! sum-p 0.0)
                        (let lp ((i 0))
                          (when (fx< i keep)
                            (set! sum-p (+ sum-p (f64vector-ref pvec i)))
                            (lp (fx+ i 1)))))
                      (let* ((u (* (oracle-sampler-uniform seed step) sum-p))
                             (pick (let lp ((i 0) (acc 0.0))
                                     (if (fx>= i (fx- keep 1))
                                       (fx- keep 1)
                                       (let ((nacc (+ acc (f64vector-ref pvec i))))
                                         (if (< u nacc) i (lp (fx+ i 1) nacc)))))))
                        (set! chosen-tok (vector-ref cvec pick))
                        (set! chosen-adj (adjust chosen-tok)))))))))
          (let* ((clp (if want-lp?
                        (let ((d (- chosen-adj lse-raw))) (if (> d 0.0) 0.0 d))
                        0.0))
                 (top-sorted (if (fx> eff-top-n 0) (%oracle-sort-cands all-cands) '()))
                 (tcnt (fxmin eff-top-n (length top-sorted)))
                 (tids (make-vector tcnt 0))
                 (tlps (make-vector tcnt 0.0)))
            (let lp ((i 0) (xs top-sorted))
              (when (fx< i tcnt)
                (let* ((c (car xs))
                       (d (- (car c) lse-raw)))
                  (vector-set! tids i (cdr c))
                  (vector-set! tlps i (if (> d 0.0) 0.0 d))
                  (lp (fx+ i 1) (cdr xs)))))
            (vector chosen-tok clp tids tlps)))))))
