;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Reusable Algorithmic Quantization & Core Math Codec Engine
;;; (`std/algorithms/quant-codecs.ss`, ADR-0186 Wave-7).
;;;
;;; Pure Gambit/Gerbil Scheme (ZERO C FFI!) organized under `Std.Algorithms`
;;; and inheriting `AlgorithmEngineBase.` via Gerbil-POO:
;;;   - OCP FP8 E4M3FN pack / dequant / 2D block-scaled matvec (NaN 0x7F/0xFF isolated)
;;;   - OCP MXFP4 E2M1 32-element UE8M0 block quantize + dequantize
;;;   - Split-SoA Q8_0 KV 32-element FP16-scaled symmetric int8 quantize + dequantize
;;;   - PTQ1_0 128-element 28-byte ternary block quantize + dequantize
;;;   - Core deterministic F32 tensor ops (RMSNorm, SwiGLU, Softmax, RoPE NeoX/Interleaved)
;;;   - LoopCD-Hidden contrastive depth exit blend + optional RMS matching

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32))

(export QuantCodecEngine.
        fp8-e4m3-pack
        fp8-e4m3-dequant
        fp8-e4m3-pack-dequant-f32!
        fp8-e4m3-dequant-u8-f32!
        fp8-2d-block-matvec-f32!
        mxfp4-quantize-dequant-f32!
        q8-0-kv-quantize-dequant-f32!
        ptq1-quantize-dequant-f32!
        core-ops-eval-f32!
        looped-cd-hidden-eval-f32!
        quant-mxfp4-rows-f32!
        dequant-rows-f32!)

(def %qc-e2m1-lut
  (f32vector 0.0 0.5 1.0 1.5 2.0 3.0 4.0 6.0
             -0.0 -0.5 -1.0 -1.5 -2.0 -3.0 -4.0 -6.0))

(def %qc-ptq1-pow3 (u8vector 1 3 9 27 81))

(def (%qc-f32-round x)
  (##ieee754-32->flonum (##flonum->ieee754-32 (exact->inexact x))))

(def (%qc-neg-zero? x)
  (and (fl= x 0.0)
       (not (fx= (bitwise-and (##flonum->ieee754-32 x) #x80000000) 0))))

(def (%qc-floor-log2 a)
  (let ((bits (##flonum->ieee754-32 (exact->inexact a))))
    (fx- (fxand (fxarithmetic-shift-right bits 23) #xFF) 127)))

;; --- 1. OCP FP8 E4M3FN (NaN 0x7F / 0xFF strictly isolated, max finite 448.0) ---

(def (fp8-e4m3-dequant (b : :fixnum)) => :flonum
  (let* ((u (fxand b #xFF))
         (sign (if (not (fx= (fxand u #x80) 0)) -1.0 1.0))
         (exp (fxand (fxarithmetic-shift-right u 3) #x0F))
         (man (fxand u #x07)))
    (cond
     ((and (fx= exp #x0F) (fx= man #x07)) +nan.0)
     ((fx= exp 0)
      (fl* sign (fl* (exact->inexact man) (flexpt 2.0 -9.0))))
     (else
      (fl* sign (fl* (fl+ 1.0 (fl/ (exact->inexact man) 8.0))
                     (flexpt 2.0 (exact->inexact (fx- exp 7)))))))))

(def (fp8-e4m3-pack (f : :real)) => :fixnum
  (let* ((vf (exact->inexact f))
         (neg? (and (not (flnan? vf)) (or (fl< vf 0.0) (%qc-neg-zero? vf))))
         (sign (if neg? #x80 0)))
    (if (flnan? vf)
      #x7F
      (let ((a (flabs vf)))
        (cond
         ((fl>= a 448.0) (fxior sign #x7E))
         ((fl< a (flexpt 2.0 -6.0))
          (let ((q (inexact->exact (flround (fl* a 512.0)))))
            (cond
             ((fx<= q 0) sign)
             ((fx>= q 8) (fxior sign #x08))
             (else (fxior sign q)))))
         (else
          (let* ((e (%qc-floor-log2 a))
                 (m-raw (inexact->exact (flround (fl* (fl/ a (flexpt 2.0 (exact->inexact e))) 8.0))))
                 (e-adj (if (fx>= m-raw 16) (fx+ e 1) e))
                 (m-adj (if (fx>= m-raw 16) 0 (fx- m-raw 8)))
                 (eb (fx+ e-adj 7)))
            (cond
             ((fx>= eb 15)
              (if (fx>= m-adj 7) (fxior sign #x7E) (fxior sign (fxarithmetic-shift-left 15 3) m-adj)))
             ((fx<= eb 0) sign)
             (else (fxior sign (fxarithmetic-shift-left eb 3) (fxand m-adj 7)))))))))))

(def (fp8-e4m3-dequant-u8-f32! (src : :u8vector) (deq : :f32vector) (n : :fixnum)) => :fixnum
  (if (or (fx<= n 0) (fx> n (u8vector-length src)) (fx> n (f32vector-length deq)))
    0
    (let lp ((i 0))
      (if (fx= i n)
        1
        (begin
          (f32vector-set! deq i (fp8-e4m3-dequant (u8vector-ref src i)))
          (lp (fx+ i 1)))))))

(def (fp8-e4m3-pack-dequant-f32! (src : :f32vector) (pkt : :u8vector) (deq : :f32vector) (n : :fixnum)) => :fixnum
  (if (or (fx<= n 0) (fx> n (f32vector-length src))
          (fx> n (u8vector-length pkt)) (fx> n (f32vector-length deq)))
    0
    (let lp ((i 0))
      (if (fx= i n)
        1
        (let ((code (fp8-e4m3-pack (f32vector-ref src i))))
          (u8vector-set! pkt i code)
          (f32vector-set! deq i (fp8-e4m3-dequant code))
          (lp (fx+ i 1)))))))

(def (fp8-2d-block-matvec-f32! (w : :u8vector) (scales : :f32vector) (x : :f32vector) (y : :f32vector)
                               (rows : :fixnum) (cols : :fixnum) (br : :fixnum) (bc : :fixnum)) => :fixnum
  (if (or (fx<= rows 0) (fx<= cols 0) (fx<= br 0) (fx<= bc 0)
          (fx< (u8vector-length w) (fx* rows cols))
          (fx< (f32vector-length x) cols)
          (fx< (f32vector-length y) rows))
    0
    (let* ((sc-cols (fxquotient (fx+ cols (fx- bc 1)) bc))
           (sc-rows (fxquotient (fx+ rows (fx- br 1)) br)))
      (if (fx< (f32vector-length scales) (fx* sc-rows sc-cols))
        0
        (let rlp ((r 0))
          (if (fx= r rows)
            1
            (let ((rb (fxquotient r br))
                  (row-off (fx* r cols)))
              (let clp ((c 0) (acc 0.0))
                (if (fx= c cols)
                  (begin
                    (f32vector-set! y r (%qc-f32-round acc))
                    (rlp (fx+ r 1)))
                  (let* ((cb (fxquotient c bc))
                         (sc (f32vector-ref scales (fx+ (fx* rb sc-cols) cb)))
                         (wv (fp8-e4m3-dequant (u8vector-ref w (fx+ row-off c))))
                         (xv (f32vector-ref x c))
                         (term (if (or (flnan? wv) (flnan? sc) (flnan? xv))
                                 0.0
                                 (fl* (fl* wv sc) xv))))
                    (clp (fx+ c 1) (fl+ acc term))))))))))))

;; --- 2. OCP MXFP4 E2M1 (32-element block -> 17 bytes: 1B UE8M0 + 16B packed nibbles) ---

(def (%qc-e2m1-encode-mag a)
  (cond
   ((fl< a 0.25) 0)
   ((fl< a 0.75) 1)
   ((fl< a 1.25) 2)
   ((fl< a 1.75) 3)
   ((fl< a 2.50) 4)
   ((fl< a 3.50) 5)
   ((fl< a 5.00) 6)
   (else 7)))

(def (mxfp4-quantize-dequant-f32! (src : :f32vector) (pkt : :u8vector) (deq : :f32vector) (n-blks : :fixnum)) => :fixnum
  (if (or (fx<= n-blks 0)
          (fx< (f32vector-length src) (fx* n-blks 32))
          (fx< (u8vector-length pkt) (fx* n-blks 17))
          (fx< (f32vector-length deq) (fx* n-blks 32)))
    0
    (let blp ((b 0))
      (if (fx= b n-blks)
        1
        (let* ((soff (fx* b 32))
               (poff (fx* b 17))
               (amax (let lp ((i 0) (m 0.0))
                       (if (fx= i 32)
                         m
                         (let ((xi (f32vector-ref src (fx+ soff i))))
                           (lp (fx+ i 1)
                               (if (and (flfinite? xi) (fl> (flabs xi) m)) (flabs xi) m)))))))
          (if (fl= amax 0.0)
            (begin
              (u8vector-set! pkt poff 127)
              (let zp ((i 0))
                (when (fx< i 16)
                  (u8vector-set! pkt (fx+ poff 1 i) 0)
                  (zp (fx+ i 1))))
              (let zd ((i 0))
                (when (fx< i 32)
                  (f32vector-set! deq (fx+ soff i) 0.0)
                  (zd (fx+ i 1)))))
            (let* ((raw-exp (inexact->exact (flceiling (fl/ (fllog (fl/ amax 6.0)) (fllog 2.0)))))
                   (sh-exp (cond ((fx< raw-exp -127) -127)
                                 ((fx> raw-exp 125) 125)
                                 (else raw-exp)))
                   (e (fx+ sh-exp 127))
                   (scale (flexpt 2.0 (exact->inexact sh-exp)))
                   (inv (fl/ 1.0 scale)))
              (u8vector-set! pkt poff e)
              (let plp ((i 0))
                (when (fx< i 16)
                  (let* ((x0 (f32vector-ref src (fx+ soff i)))
                         (x1 (f32vector-ref src (fx+ soff (fx+ i 16))))
                         (s0 (if (and (flfinite? x0) (fl< x0 0.0)) 8 0))
                         (s1 (if (and (flfinite? x1) (fl< x1 0.0)) 8 0))
                         (q0 (fxior s0 (%qc-e2m1-encode-mag (if (flfinite? x0) (fl* (flabs x0) inv) 0.0))))
                         (q1 (fxior s1 (%qc-e2m1-encode-mag (if (flfinite? x1) (fl* (flabs x1) inv) 0.0)))))
                    (u8vector-set! pkt (fx+ poff 1 i) (fxior q0 (fxarithmetic-shift-left q1 4)))
                    (f32vector-set! deq (fx+ soff i) (%qc-f32-round (fl* (f32vector-ref %qc-e2m1-lut q0) scale)))
                    (f32vector-set! deq (fx+ soff (fx+ i 16)) (%qc-f32-round (fl* (f32vector-ref %qc-e2m1-lut q1) scale)))
                    (plp (fx+ i 1)))))))
          (blp (fx+ b 1)))))))

;; --- 3. Split-SoA Q8_0 KV (32-element block -> 34 bytes: 2B FP16 scale + 32B int8) ---

(def (q8-0-kv-quantize-dequant-f32! (src : :f32vector) (pkt : :u8vector) (deq : :f32vector) (n-blks : :fixnum)) => :fixnum
  (if (or (fx<= n-blks 0)
          (fx< (f32vector-length src) (fx* n-blks 32))
          (fx< (u8vector-length pkt) (fx* n-blks 34))
          (fx< (f32vector-length deq) (fx* n-blks 32)))
    0
    (let blp ((b 0))
      (if (fx= b n-blks)
        1
        (let* ((soff (fx* b 32))
               (poff (fx* b 34))
               (amax (let lp ((i 0) (m 0.0))
                       (if (fx= i 32)
                         m
                         (let ((xi (f32vector-ref src (fx+ soff i))))
                           (lp (fx+ i 1)
                               (if (and (flfinite? xi) (fl> (flabs xi) m)) (flabs xi) m))))))
               (sc-raw (if (fl> amax 0.0) (fl/ amax 127.0) 0.0))
               (sc-clamped (if (fl> sc-raw 65504.0) 65504.0 sc-raw))
               (d16 (f32->f16-rn sc-clamped))
               (df (f16->f32 d16))
               (inv (if (fl> df 0.0) (fl/ 1.0 df) 0.0)))
          (u8vector-set! pkt poff (fxand d16 #xFF))
          (u8vector-set! pkt (fx+ poff 1) (fxand (fxarithmetic-shift-right d16 8) #xFF))
          (let qlp ((i 0))
            (when (fx< i 32)
              (let* ((xi (f32vector-ref src (fx+ soff i)))
                     (v (if (flfinite? xi) (fl* xi inv) 0.0))
                     (r (inexact->exact (if (fl>= v 0.0) (flfloor (fl+ v 0.5)) (flceiling (fl- v 0.5)))))
                     (q (cond ((fx> r 127) 127) ((fx< r -127) -127) (else r))))
                (u8vector-set! pkt (fx+ poff 2 i) (fxand q #xFF))
                (f32vector-set! deq (fx+ soff i) (%qc-f32-round (fl* (exact->inexact q) df)))
                (qlp (fx+ i 1)))))
          (blp (fx+ b 1)))))))

;; --- 4. PTQ1_0 Ternary (128-element block -> 28 bytes: 26B base-3 + 2B FP16 scale) ---

(def (ptq1-quantize-dequant-f32! (src : :f32vector) (pkt : :u8vector) (deq : :f32vector) (n-elems : :fixnum)) => :fixnum
  (if (or (fx<= n-elems 0) (not (fx= (fxmodulo n-elems 128) 0))
          (fx< (f32vector-length src) n-elems)
          (fx< (f32vector-length deq) n-elems)
          (fx< (u8vector-length pkt) (fx* (fxquotient n-elems 128) 28)))
    0
    (let ((n-blks (fxquotient n-elems 128)))
      (let blp ((b 0))
        (if (fx= b n-blks)
          1
          (let* ((soff (fx* b 128))
                 (poff (fx* b 28))
                 (amax (let lp ((i 0) (m 0.0))
                         (if (fx= i 128)
                           m
                           (let ((xi (f32vector-ref src (fx+ soff i))))
                             (lp (fx+ i 1)
                                 (if (and (flfinite? xi) (fl> (flabs xi) m)) (flabs xi) m))))))
                 (d16 (f32->f16-rn amax))
                 (d (f16->f32 d16))
                 (inv-d (if (fl> d 0.0) (fl/ 1.0 d) 0.0)))
            ;; Stage 1: 16 bytes x 5 trits (elems 0..79)
            (let s1 ((m 0))
              (when (fx< m 16)
                (let nlp ((n 0) (q 0))
                  (if (fx= n 5)
                    (u8vector-set! pkt (fx+ poff m) (fxquotient (fx+ (fx* q 256) 242) 243))
                    (let* ((xi (f32vector-ref src (fx+ soff m (fx* n 16))))
                           (v (if (flfinite? xi) (fl* xi inv-d) 0.0))
                           (trit (cond ((fl> v 0.5) 2) ((fl< v -0.5) 0) (else 1))))
                      (nlp (fx+ n 1) (fx+ (fx* q 3) trit)))))
                (s1 (fx+ m 1))))
            ;; Stage 2: 8 bytes x 5 trits (elems 80..119)
            (let s2 ((m 0))
              (when (fx< m 8)
                (let nlp ((n 0) (q 0))
                  (if (fx= n 5)
                    (u8vector-set! pkt (fx+ poff 16 m) (fxquotient (fx+ (fx* q 256) 242) 243))
                    (let* ((xi (f32vector-ref src (fx+ soff 80 m (fx* n 8))))
                           (v (if (flfinite? xi) (fl* xi inv-d) 0.0))
                           (trit (cond ((fl> v 0.5) 2) ((fl< v -0.5) 0) (else 1))))
                      (nlp (fx+ n 1) (fx+ (fx* q 3) trit)))))
                (s2 (fx+ m 1))))
            ;; Tail: 2 bytes x 4 trits shifted (elems 120..127)
            (let s3 ((h 0))
              (when (fx< h 2)
                (let nlp ((n 0) (q 0))
                  (if (fx= n 4)
                    (u8vector-set! pkt (fx+ poff 24 h) (fxquotient (fx+ (fx* (fx* q 3) 256) 242) 243))
                    (let* ((xi (f32vector-ref src (fx+ soff 120 h (fx* n 2))))
                           (v (if (flfinite? xi) (fl* xi inv-d) 0.0))
                           (trit (cond ((fl> v 0.5) 2) ((fl< v -0.5) 0) (else 1))))
                      (nlp (fx+ n 1) (fx+ (fx* q 3) trit)))))
                (s3 (fx+ h 1))))
            (u8vector-set! pkt (fx+ poff 26) (fxand d16 #xFF))
            (u8vector-set! pkt (fx+ poff 27) (fxand (fxarithmetic-shift-right d16 8) #xFF))
            ;; Exact dequantize matching `kont_dequant_ptq1_0_row`
            (let d1 ((n 0))
              (when (fx< n 5)
                (let ((p3 (u8vector-ref %qc-ptq1-pow3 n)))
                  (let ml ((m 0))
                    (when (fx< m 16)
                      (let* ((q (fxand (fx* (u8vector-ref pkt (fx+ poff m)) p3) #xFF))
                             (t (fx- (fxarithmetic-shift-right (fx* q 3) 8) 1)))
                        (f32vector-set! deq (fx+ soff (fx* n 16) m) (%qc-f32-round (fl* (exact->inexact t) d)))
                        (ml (fx+ m 1))))))
                (d1 (fx+ n 1))))
            (let d2 ((n 0))
              (when (fx< n 5)
                (let ((p3 (u8vector-ref %qc-ptq1-pow3 n)))
                  (let ml ((m 0))
                    (when (fx< m 8)
                      (let* ((q (fxand (fx* (u8vector-ref pkt (fx+ poff 16 m)) p3) #xFF))
                             (t (fx- (fxarithmetic-shift-right (fx* q 3) 8) 1)))
                        (f32vector-set! deq (fx+ soff 80 (fx* n 8) m) (%qc-f32-round (fl* (exact->inexact t) d)))
                        (ml (fx+ m 1))))))
                (d2 (fx+ n 1))))
            (let d3 ((n 0))
              (when (fx< n 4)
                (let ((p3 (u8vector-ref %qc-ptq1-pow3 n)))
                  (let hl ((h 0))
                    (when (fx< h 2)
                      (let* ((q (fxand (fx* (u8vector-ref pkt (fx+ poff 24 h)) p3) #xFF))
                             (t (fx- (fxarithmetic-shift-right (fx* q 3) 8) 1)))
                        (f32vector-set! deq (fx+ soff 120 (fx* n 2) h) (%qc-f32-round (fl* (exact->inexact t) d)))
                        (hl (fx+ h 1))))))
                (d3 (fx+ n 1))))
            (blp (fx+ b 1))))))))

;; --- 5. Core Deterministic F32 Ops (0=RMSNorm, 1=SwiGLU, 2=Softmax, 3=RoPE-NeoX, 4=RoPE-Interleaved) ---

(def (core-ops-eval-f32! (op : :fixnum) (a : :f32vector) (b : :f32vector) (out : :f32vector)
                         (n : :fixnum) (rdim : :fixnum) (pos : :fixnum) (param : :real)) => :fixnum
  (let ((p (exact->inexact param)))
    (cond
     ((or (fx<= n 0) (fx> n (f32vector-length a)) (fx> n (f32vector-length out))) 0)
     ((fx= op 0) ;; RMSNorm: out[i] = a[i] * inv_rms * b[i]
      (if (fx> n (f32vector-length b))
        0
        (let* ((ss (let lp ((i 0) (s 0.0))
                     (if (fx= i n) s (let ((v (f32vector-ref a i))) (lp (fx+ i 1) (fl+ s (fl* v v)))))))
               (inv (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact n)) p)))))
          (let lp ((i 0))
            (if (fx= i n) 1
                (begin
                  (f32vector-set! out i (%qc-f32-round (fl* (fl* (f32vector-ref a i) inv) (f32vector-ref b i))))
                  (lp (fx+ i 1))))))))
     ((fx= op 1) ;; SwiGLU: out[i] = silu(a[i]) * b[i]
      (if (fx> n (f32vector-length b))
        0
        (let lp ((i 0))
          (if (fx= i n) 1
              (let* ((x (f32vector-ref a i))
                     (sig (fl/ 1.0 (fl+ 1.0 (flexp (fl- 0.0 x))))))
                (f32vector-set! out i (%qc-f32-round (fl* (fl* x sig) (f32vector-ref b i))))
                (lp (fx+ i 1)))))))
     ((fx= op 2) ;; Softmax
      (let* ((mx (let lp ((i 1) (m (f32vector-ref a 0)))
                   (if (fx= i n) m (lp (fx+ i 1) (flmax m (f32vector-ref a i))))))
             (sm (let lp ((i 0) (s 0.0))
                   (if (fx= i n) s
                       (let ((e (flexp (fl- (f32vector-ref a i) mx))))
                         (f32vector-set! out i e)
                         (lp (fx+ i 1) (fl+ s e)))))))
        (let lp ((i 0))
          (if (fx= i n) 1
              (begin
                (f32vector-set! out i (%qc-f32-round (fl/ (f32vector-ref out i) sm)))
                (lp (fx+ i 1)))))))
     ((fx= op 3) ;; RoPE NeoX (half-split)
      (let ((half (fxquotient rdim 2)))
        (let cp ((i 0))
          (when (fx< i n) (f32vector-set! out i (f32vector-ref a i)) (cp (fx+ i 1))))
        (let lp ((j 0))
          (if (fx>= j half) 1
              (let* ((ang (fl* (exact->inexact pos)
                               (flexpt p (fl- 0.0 (fl/ (exact->inexact (fx* 2 j)) (exact->inexact rdim))))))
                     (c (flcos ang))
                     (s (flsin ang))
                     (x0 (f32vector-ref a j))
                     (x1 (f32vector-ref a (fx+ j half))))
                (f32vector-set! out j (%qc-f32-round (fl- (fl* x0 c) (fl* x1 s))))
                (f32vector-set! out (fx+ j half) (%qc-f32-round (fl+ (fl* x0 s) (fl* x1 c))))
                (lp (fx+ j 1)))))))
     ((fx= op 4) ;; RoPE Interleaved (adjacent pairs)
      (let ((half (fxquotient rdim 2)))
        (let cp ((i 0))
          (when (fx< i n) (f32vector-set! out i (f32vector-ref a i)) (cp (fx+ i 1))))
        (let lp ((j 0))
          (if (fx>= j half) 1
              (let* ((ang (fl* (exact->inexact pos)
                               (flexpt p (fl- 0.0 (fl/ (exact->inexact (fx* 2 j)) (exact->inexact rdim))))))
                     (c (flcos ang))
                     (s (flsin ang))
                     (idx (fx* 2 j))
                     (x0 (f32vector-ref a idx))
                     (x1 (f32vector-ref a (fx+ idx 1))))
                (f32vector-set! out idx (%qc-f32-round (fl- (fl* x0 c) (fl* x1 s))))
                (f32vector-set! out (fx+ idx 1) (%qc-f32-round (fl+ (fl* x0 s) (fl* x1 c))))
                (lp (fx+ j 1)))))))
     (else 0))))

;; --- 6. LoopCD-Hidden Contrastive Depth Exit ---

(def (looped-cd-hidden-eval-f32! (s-final : :f32vector) (s-ref : :f32vector) (out : :f32vector)
                                 (B : :fixnum) (H : :fixnum) (omega : :real) (rms-match : :fixnum)) => :fixnum
  (let ((w (exact->inexact omega))
        (total (fx* B H)))
    (if (or (fx<= B 0) (fx<= H 0)
            (fx< (f32vector-length s-final) total)
            (fx< (f32vector-length s-ref) total)
            (fx< (f32vector-length out) total))
      0
      (let blp ((b 0))
        (if (fx= b B)
          1
          (let ((off (fx* b H)))
            (let lp ((i 0) (ss-f 0.0) (ss-o 0.0))
              (if (fx= i H)
                (begin
                  (when (and (not (fx= rms-match 0)) (fl> ss-o 0.0))
                    (let ((scale (flsqrt (fl/ (fl+ ss-f 1e-12) (fl+ ss-o 1e-12)))))
                      (let slp ((j 0))
                        (when (fx< j H)
                          (f32vector-set! out (fx+ off j) (%qc-f32-round (fl* (f32vector-ref out (fx+ off j)) scale)))
                          (slp (fx+ j 1))))))
                  (blp (fx+ b 1)))
                (let* ((sf (f32vector-ref s-final (fx+ off i)))
                       (sr (f32vector-ref s-ref (fx+ off i)))
                       (v (%qc-f32-round (fl+ sf (fl* w (fl- sf sr))))))
                  (f32vector-set! out (fx+ off i) v)
                  (lp (fx+ i 1) (fl+ ss-f (fl* sf sf)) (fl+ ss-o (fl* v v))))))))))))

;; --- Gerbil-POO Prototype (aliases prevent slot self-shadowing) ---

(def %qc-fp8-pack         fp8-e4m3-pack)
(def %qc-fp8-dequant      fp8-e4m3-dequant)
(def %qc-fp8-pack-deq!    fp8-e4m3-pack-dequant-f32!)
(def %qc-fp8-deq-u8!      fp8-e4m3-dequant-u8-f32!)
(def %qc-fp8-2d-mv!       fp8-2d-block-matvec-f32!)
(def %qc-mxfp4-qd!        mxfp4-quantize-dequant-f32!)
(def %qc-q8-qd!           q8-0-kv-quantize-dequant-f32!)
(def %qc-ptq1-qd!         ptq1-quantize-dequant-f32!)
(def %qc-core-ops!        core-ops-eval-f32!)
(def %qc-looped-cd!       looped-cd-hidden-eval-f32!)

;; --- 7. Zero-FFI Multi-Row Quantize/Dequantize Dispatch (ADR-0188 Wave-9) ---
;; Exact bit-compatible row-slice codecs for F32(0), F16(1), BF16(3), FP8_E4M3(4),
;; FP8_E5M2(5), Q8_0(6), Q4_K_M(7), Q6_K(8), MXFP4(10), PTQ1_0(11); rejects
;; split-SoA Q4_0(2) and unimplemented AWQ_INT4(9) fail-closed.

(def (%qc-u16-le (buf : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref buf off)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 8)))

(def (%qc-u32-le (buf : :u8vector) (off : :fixnum))
  (bitwise-ior (u8vector-ref buf off)
               (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
               (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
               (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (%qc-s8 (b : :fixnum)) => :fixnum
  (if (fx>= b 128) (fx- b 256) b))

(def (%qc-e8m0->f32 (e : :fixnum)) => :flonum
  (cond
   ((fx= e 255) 0.0)
   ((fx= e 0)   (##ieee754-32->flonum #x00400000))
   (else        (##ieee754-32->flonum (arithmetic-shift e 23)))))

(def (%qc-dequant-mxfp4-row! (src : :u8vector) (soff : :fixnum)
                             (dst : :f32vector) (doff : :fixnum) (cols : :fixnum))
  (let ((nb (fxquotient cols 32)))
    (let lp-b ((b 0))
      (when (fx< b nb)
        (let* ((poff (fx+ soff (fx* b 17)))
               (yoff (fx+ doff (fx* b 32)))
               (sc   (%qc-e8m0->f32 (u8vector-ref src poff))))
          (let lp-i ((i 0))
            (when (fx< i 16)
              (let* ((byte (u8vector-ref src (fx+ poff 1 i)))
                     (lo   (fxand byte #x0F))
                     (hi   (fxarithmetic-shift-right byte 4)))
                (f32vector-set! dst (fx+ yoff i) (%qc-f32-round (fl* (f32vector-ref %qc-e2m1-lut lo) sc)))
                (f32vector-set! dst (fx+ yoff i 16) (%qc-f32-round (fl* (f32vector-ref %qc-e2m1-lut hi) sc)))
                (lp-i (fx+ i 1))))))
        (lp-b (fx+ b 1))))))

(def (%qc-dequant-q4k-row! (src : :u8vector) (soff : :fixnum)
                           (dst : :f32vector) (doff : :fixnum) (cols : :fixnum))
  (let ((nb (fxquotient cols 256))
        (sc (make-u8vector 8 0))
        (mn (make-u8vector 8 0)))
    (let lp-b ((b 0))
      (when (fx< b nb)
        (let* ((p    (fx+ soff (fx* b 144)))
               (yoff (fx+ doff (fx* b 256)))
               (d    (f16->f32 (%qc-u16-le src p)))
               (dmin (f16->f32 (%qc-u16-le src (fx+ p 2))))
               (sb   (fx+ p 4))
               (qs   (fx+ p 16)))
          (let lp-j ((j 0))
            (when (fx< j 4)
              (u8vector-set! sc j (fxand (u8vector-ref src (fx+ sb j)) 63))
              (u8vector-set! mn j (fxand (u8vector-ref src (fx+ sb j 4)) 63))
              (lp-j (fx+ j 1))))
          (let lp-j2 ((j 4))
            (when (fx< j 8)
              (u8vector-set! sc j
                (fxior (fxand (u8vector-ref src (fx+ sb j 4)) #x0F)
                       (fxarithmetic-shift-left (fxarithmetic-shift-right (u8vector-ref src (fx+ sb (fx- j 4))) 6) 4)))
              (u8vector-set! mn j
                (fxior (fxarithmetic-shift-right (u8vector-ref src (fx+ sb j 4)) 4)
                       (fxarithmetic-shift-left (fxarithmetic-shift-right (u8vector-ref src (fx+ sb j)) 6) 4)))
              (lp-j2 (fx+ j 1))))
          (let lp-g ((g 0))
            (when (fx< g 4)
              (let ((d1 (fl* d (exact->inexact (u8vector-ref sc (fx* 2 g)))))
                    (m1 (fl* dmin (exact->inexact (u8vector-ref mn (fx* 2 g)))))
                    (d2 (fl* d (exact->inexact (u8vector-ref sc (fx+ (fx* 2 g) 1)))))
                    (m2 (fl* dmin (exact->inexact (u8vector-ref mn (fx+ (fx* 2 g) 1)))))
                    (qg (fx+ qs (fx* g 32)))
                    (yg (fx+ yoff (fx* g 64))))
                (let lp-l ((l 0))
                  (when (fx< l 32)
                    (let ((qv (u8vector-ref src (fx+ qg l))))
                      (f32vector-set! dst (fx+ yg l)
                        (%qc-f32-round (fl- (fl* d1 (exact->inexact (fxand qv #x0F))) m1)))
                      (f32vector-set! dst (fx+ yg l 32)
                        (%qc-f32-round (fl- (fl* d2 (exact->inexact (fxarithmetic-shift-right qv 4))) m2)))
                      (lp-l (fx+ l 1))))))
              (lp-g (fx+ g 1)))))
        (lp-b (fx+ b 1))))))

(def (%qc-dequant-q6k-row! (src : :u8vector) (soff : :fixnum)
                           (dst : :f32vector) (doff : :fixnum) (cols : :fixnum))
  (let ((nb (fxquotient cols 256)))
    (let lp-b ((b 0))
      (when (fx< b nb)
        (let* ((p    (fx+ soff (fx* b 210)))
               (yoff (fx+ doff (fx* b 256)))
               (d    (f16->f32 (%qc-u16-le src (fx+ p 208)))))
          (let lp-h ((half 0))
            (when (fx< half 2)
              (let ((qlh (fx+ p (fx* half 64)))
                    (qhh (fx+ p 128 (fx* half 32)))
                    (sch (fx+ p 192 (fx* half 8)))
                    (yh  (fx+ yoff (fx* half 128))))
                (let lp-l ((l 0))
                  (when (fx< l 32)
                    (let* ((is  (fxarithmetic-shift-right l 4))
                           (ql0 (u8vector-ref src (fx+ qlh l)))
                           (ql1 (u8vector-ref src (fx+ qlh l 32)))
                           (qh0 (u8vector-ref src (fx+ qhh l)))
                           (q1  (fx- (fxior (fxand ql0 #x0F) (fxarithmetic-shift-left (fxand qh0 3) 4)) 32))
                           (q2  (fx- (fxior (fxand ql1 #x0F) (fxarithmetic-shift-left (fxand (fxarithmetic-shift-right qh0 2) 3) 4)) 32))
                           (q3  (fx- (fxior (fxarithmetic-shift-right ql0 4) (fxarithmetic-shift-left (fxand (fxarithmetic-shift-right qh0 4) 3) 4)) 32))
                           (q4  (fx- (fxior (fxarithmetic-shift-right ql1 4) (fxarithmetic-shift-left (fxand (fxarithmetic-shift-right qh0 6) 3) 4)) 32)))
                      (f32vector-set! dst (fx+ yh l) (%qc-f32-round (fl* d (exact->inexact (%qc-s8 (u8vector-ref src (fx+ sch is)))) (exact->inexact q1))))
                      (f32vector-set! dst (fx+ yh l 32) (%qc-f32-round (fl* d (exact->inexact (%qc-s8 (u8vector-ref src (fx+ sch is 2)))) (exact->inexact q2))))
                      (f32vector-set! dst (fx+ yh l 64) (%qc-f32-round (fl* d (exact->inexact (%qc-s8 (u8vector-ref src (fx+ sch is 4)))) (exact->inexact q3))))
                      (f32vector-set! dst (fx+ yh l 96) (%qc-f32-round (fl* d (exact->inexact (%qc-s8 (u8vector-ref src (fx+ sch is 6)))) (exact->inexact q4))))
                      (lp-l (fx+ l 1))))))
              (lp-h (fx+ half 1)))))
        (lp-b (fx+ b 1))))))

(def (%qc-dequant-ptq1-row! (src : :u8vector) (soff : :fixnum)
                            (dst : :f32vector) (doff : :fixnum) (cols : :fixnum))
  (let ((nb (fxquotient cols 128)))
    (let lp-b ((b 0))
      (when (fx< b nb)
        (let* ((poff (fx+ soff (fx* b 28)))
               (yoff (fx+ doff (fx* b 128)))
               (d    (f16->f32 (%qc-u16-le src (fx+ poff 26)))))
          (let d1 ((n 0))
            (when (fx< n 5)
              (let ((p3 (u8vector-ref %qc-ptq1-pow3 n)))
                (let ml ((m 0))
                  (when (fx< m 16)
                    (let* ((q (fxand (fx* (u8vector-ref src (fx+ poff m)) p3) #xFF))
                           (t (fx- (fxarithmetic-shift-right (fx* q 3) 8) 1)))
                      (f32vector-set! dst (fx+ yoff (fx* n 16) m) (%qc-f32-round (fl* (exact->inexact t) d)))
                      (ml (fx+ m 1))))))
              (d1 (fx+ n 1))))
          (let d2 ((n 0))
            (when (fx< n 5)
              (let ((p3 (u8vector-ref %qc-ptq1-pow3 n)))
                (let ml ((m 0))
                  (when (fx< m 8)
                    (let* ((q (fxand (fx* (u8vector-ref src (fx+ poff 16 m)) p3) #xFF))
                           (t (fx- (fxarithmetic-shift-right (fx* q 3) 8) 1)))
                      (f32vector-set! dst (fx+ yoff 80 (fx* n 8) m) (%qc-f32-round (fl* (exact->inexact t) d)))
                      (ml (fx+ m 1))))))
              (d2 (fx+ n 1))))
          (let d3 ((n 0))
            (when (fx< n 4)
              (let ((p3 (u8vector-ref %qc-ptq1-pow3 n)))
                (let hl ((h 0))
                  (when (fx< h 2)
                    (let* ((q (fxand (fx* (u8vector-ref src (fx+ poff 24 h)) p3) #xFF))
                           (t (fx- (fxarithmetic-shift-right (fx* q 3) 8) 1)))
                      (f32vector-set! dst (fx+ yoff 120 (fx* n 2) h) (%qc-f32-round (fl* (exact->inexact t) d)))
                      (hl (fx+ h 1))))))
              (d3 (fx+ n 1)))))
        (lp-b (fx+ b 1))))))

(def (quant-mxfp4-rows-f32! (src : :f32vector) (dst : :u8vector)
                            (row-lo : :fixnum) (row-hi : :fixnum) (cols : :fixnum)) => :fixnum
  (if (or (fx< row-lo 0) (fx> row-lo row-hi) (fx<= cols 0) (not (fx= (fxand cols 31) 0)))
    0
    (let* ((nb (fxquotient cols 32))
           (row-bytes (fx* nb 17)))
      (if (or (fx< (f32vector-length src) (fx* row-hi cols))
              (fx< (u8vector-length dst) (fx* row-hi row-bytes)))
        0
        (let lp-r ((r row-lo))
          (if (fx>= r row-hi)
            1
            (let ((xrow (fx* r cols))
                  (drow (fx* r row-bytes)))
              (let lp-b ((b 0))
                (when (fx< b nb)
                  (let* ((soff (fx+ xrow (fx* b 32)))
                         (poff (fx+ drow (fx* b 17)))
                         (amax (let lp ((i 0) (m 0.0))
                                 (if (fx= i 32)
                                   m
                                   (let ((xi (f32vector-ref src (fx+ soff i))))
                                     (lp (fx+ i 1)
                                         (if (and (flfinite? xi) (fl> (flabs xi) m)) (flabs xi) m)))))))
                    (if (fl= amax 0.0)
                      (begin
                        (u8vector-set! dst poff 127)
                        (let zp ((i 0))
                          (when (fx< i 16)
                            (u8vector-set! dst (fx+ poff 1 i) 0)
                            (zp (fx+ i 1)))))
                      (let* ((raw-exp (inexact->exact (flceiling (fl/ (fllog (fl/ amax 6.0)) (fllog 2.0)))))
                             (sh-exp (cond ((fx< raw-exp -127) -127)
                                           ((fx> raw-exp 125) 125)
                                           (else raw-exp)))
                             (e (fx+ sh-exp 127))
                             (inv (fl/ 1.0 (flexpt 2.0 (exact->inexact sh-exp)))))
                        (u8vector-set! dst poff e)
                        (let plp ((i 0))
                          (when (fx< i 16)
                            (let* ((x0 (f32vector-ref src (fx+ soff i)))
                                   (x1 (f32vector-ref src (fx+ soff i 16)))
                                   (s0 (if (and (flfinite? x0) (fl< x0 0.0)) 8 0))
                                   (s1 (if (and (flfinite? x1) (fl< x1 0.0)) 8 0))
                                   (m0 (%qc-e2m1-encode-mag (if (flfinite? x0) (fl* (flabs x0) inv) 0.0)))
                                   (m1 (%qc-e2m1-encode-mag (if (flfinite? x1) (fl* (flabs x1) inv) 0.0)))
                                   (q0 (if (fx= m0 0) 0 (fxior s0 m0)))
                                   (q1 (if (fx= m1 0) 0 (fxior s1 m1))))
                              (u8vector-set! dst (fx+ poff 1 i) (fxior q0 (fxarithmetic-shift-left q1 4)))
                              (plp (fx+ i 1))))))))
                  (lp-b (fx+ b 1))))
              (lp-r (fx+ r 1)))))))))

(def (%qc-dtype-row-spec (dtype-int : :fixnum))
  (case dtype-int
    ((0)  (values 1 4))
    ((1)  (values 1 2))
    ((3)  (values 1 2))
    ((4)  (values 1 1))
    ((5)  (values 1 1))
    ((6)  (values 32 34))
    ((7)  (values 256 144))
    ((8)  (values 256 210))
    ((10) (values 32 17))
    ((11) (values 128 28))
    (else (values 0 0))))

(def (dequant-rows-f32! (dtype-int : :fixnum) (src : :u8vector) (dst : :f32vector)
                        (row-lo : :fixnum) (row-hi : :fixnum) (cols : :fixnum)) => :fixnum
  (let-values (((be bb) (%qc-dtype-row-spec dtype-int)))
    (if (or (fx= be 0) (fx< row-lo 0) (fx> row-lo row-hi) (fx<= cols 0)
            (not (fx= (fxmodulo cols be) 0)))
      0
      (let ((row-bytes (fx* (fxquotient cols be) bb)))
        (if (or (fx< (u8vector-length src) (fx* row-hi row-bytes))
                (fx< (f32vector-length dst) (fx* row-hi cols)))
          0
          (let lp-r ((r row-lo))
            (if (fx>= r row-hi)
              1
              (let ((soff (fx* r row-bytes))
                    (doff (fx* r cols)))
                (case dtype-int
                  ((0)
                   (let lp ((i 0))
                     (when (fx< i cols)
                       (f32vector-set! dst (fx+ doff i) (##ieee754-32->flonum (%qc-u32-le src (fx+ soff (fx* i 4)))))
                       (lp (fx+ i 1)))))
                  ((1)
                   (let lp ((i 0))
                     (when (fx< i cols)
                       (f32vector-set! dst (fx+ doff i) (f16->f32 (%qc-u16-le src (fx+ soff (fx* i 2)))))
                       (lp (fx+ i 1)))))
                  ((3)
                   (let lp ((i 0))
                     (when (fx< i cols)
                       (let ((u16 (%qc-u16-le src (fx+ soff (fx* i 2)))))
                         (f32vector-set! dst (fx+ doff i) (##ieee754-32->flonum (arithmetic-shift u16 16))))
                       (lp (fx+ i 1)))))
                  ((4)
                   (let lp ((i 0))
                     (when (fx< i cols)
                       (f32vector-set! dst (fx+ doff i) (fp8-e4m3-dequant (u8vector-ref src (fx+ soff i))))
                       (lp (fx+ i 1)))))
                  ((5)
                   (let lp ((i 0))
                     (when (fx< i cols)
                       (f32vector-set! dst (fx+ doff i) (f16->f32 (fxarithmetic-shift-left (u8vector-ref src (fx+ soff i)) 8)))
                       (lp (fx+ i 1)))))
                  ((6)
                   (let ((nb (fxquotient cols 32)))
                     (let lp-b ((b 0))
                       (when (fx< b nb)
                         (let* ((poff (fx+ soff (fx* b 34)))
                                (yoff (fx+ doff (fx* b 32)))
                                (d    (f16->f32 (%qc-u16-le src poff))))
                           (let lp-i ((i 0))
                             (when (fx< i 32)
                               (f32vector-set! dst (fx+ yoff i)
                                 (%qc-f32-round (fl* (exact->inexact (%qc-s8 (u8vector-ref src (fx+ poff 2 i)))) d)))
                               (lp-i (fx+ i 1)))))
                         (lp-b (fx+ b 1))))))
                  ((7)  (%qc-dequant-q4k-row! src soff dst doff cols))
                  ((8)  (%qc-dequant-q6k-row! src soff dst doff cols))
                  ((10) (%qc-dequant-mxfp4-row! src soff dst doff cols))
                  ((11) (%qc-dequant-ptq1-row! src soff dst doff cols)))
                (lp-r (fx+ r 1))))))))))

(def %qc-quant-mxfp4-rows! quant-mxfp4-rows-f32!)
(def %qc-dequant-rows!     dequant-rows-f32!)

(.def (QuantCodecEngine. self [AlgorithmEngineBase.])
  feature-name: 'quant-codecs
  implementation-name: 'ieee754-fp8-mxfp4-q8-ptq1-core-math-codec
  zero-ulp-exact?: #t
  zero-ffi?: #t
  fp8-e4m3-pack: (lambda (f) (%qc-fp8-pack f))
  fp8-e4m3-dequant: (lambda (b) (%qc-fp8-dequant b))
  fp8-e4m3-pack-dequant!: (lambda (src pkt deq n) (%qc-fp8-pack-deq! src pkt deq n))
  fp8-e4m3-dequant-u8!: (lambda (src deq n) (%qc-fp8-deq-u8! src deq n))
  fp8-2d-block-matvec!: (lambda (w sc x y r c br bc) (%qc-fp8-2d-mv! w sc x y r c br bc))
  mxfp4-quantize-dequant!: (lambda (src pkt deq nb) (%qc-mxfp4-qd! src pkt deq nb))
  q8-0-kv-quantize-dequant!: (lambda (src pkt deq nb) (%qc-q8-qd! src pkt deq nb))
  ptq1-quantize-dequant!: (lambda (src pkt deq n) (%qc-ptq1-qd! src pkt deq n))
  core-ops-eval!: (lambda (op a b out n rdim pos param) (%qc-core-ops! op a b out n rdim pos param))
  looped-cd-hidden-eval!: (lambda (sf sr out B H omega rm) (%qc-looped-cd! sf sr out B H omega rm))
  quant-mxfp4-rows!: (lambda (src dst lo hi cols) (%qc-quant-mxfp4-rows! src dst lo hi cols))
  dequant-rows!: (lambda (dt src dst lo hi cols) (%qc-dequant-rows! dt src dst lo hi cols)))
