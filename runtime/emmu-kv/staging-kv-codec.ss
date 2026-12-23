;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Allocation EMUU-KV Shannon-Stratified Staging Codec (`StagingKvCodec.`)
;;; (`runtime/emmu-kv/staging-kv-codec.ss`, `48.02`).
;;;
;;; Strictly scoped under `Runtime.EmmuKv` (ZERO C/FFI, ZERO hot-path heap alloc),
;;; inheriting `AlgorithmEngineBase.` via Gerbil-POO:
;;;   - Self-describing 16-byte `KVC1` wire header + direct in-place encode/decode
;;;     into caller-owned `still` staging/Plane-A buffers (`0` `subu8vector` allocs).
;;;   - Maps Shannon Rate-Distortion strata to real IEEE-754 F32 KV block codecs:
;;;       * `'zero-ulp-exact` / `'argmax-invariant` -> `Audit0ULP` (codec 0): bit-exact
;;;         passthrough (`memcmp == 0`, strictly non-downgradable fail-closed).
;;;       * `'active`     -> `Q8_0` (codec 1): 32-elem (128B) -> 34B (`3.76x`).
;;;       * `'calm`       -> `MXFP4` E2M1 UE8M0 (codec 2): 32-elem (128B) -> 17B (`7.53x`).
;;;       * `'ultra-calm` -> `PTQ1` ternary 5-trit/B (codec 3): 128-elem (512B) -> 28B (`18.29x`).
;;;   - Preserves any trailing `< block-bytes` tail verbatim so arbitrary byte-length
;;;     slabs round-trip with exact `orig-bytes` restoration.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-ref-u32-le u8-put-u16-le! u8-put-u32-le!))

(export
  +kv-codec-magic+
  +kv-codec-hdr-bytes+
  +kv-codec-audit-0ulp+
  +kv-codec-q8-0+
  +kv-codec-mxfp4+
  +kv-codec-ptq1+
  staging-kv-stratum->id
  staging-kv-id->stratum
  staging-kv-codec-for-stratum
  staging-kv-encoded-size
  staging-kv-header-valid?
  staging-kv-encode-into!
  staging-kv-decode-into!
  StagingKvCodec.)

(def +kv-codec-magic+      #x3143564B) ; 'KVC1'
(def +kv-codec-hdr-bytes+  16)

(def +kv-codec-audit-0ulp+ 0)
(def +kv-codec-q8-0+       1)
(def +kv-codec-mxfp4+      2)
(def +kv-codec-ptq1+       3)

;; Pre-allocated E2M1 integer LUT (delta-exp + mant23) & base-3 powers (0 flonum allocs).
(def %skc-e2m1-dexp (s8vector 0 -1 0 0 1 1 2 2))
(def %skc-e2m1-mant (u32vector 0 0 0 #x400000 0 #x400000 0 #x400000))

(def %skc-pow3 (u8vector 1 3 9 27 81))

(def (staging-kv-stratum->id (stratum : :symbol)) => :fixnum
  (case stratum
    ((zero-ulp-exact)   0)
    ((argmax-invariant) 1)
    ((active)           2)
    ((calm)             3)
    ((ultra-calm)       4)
    (else              -1)))

(def (staging-kv-id->stratum (sid : :fixnum)) => :symbol
  (cond
    ((fx= sid 0) 'zero-ulp-exact)
    ((fx= sid 1) 'argmax-invariant)
    ((fx= sid 2) 'active)
    ((fx= sid 3) 'calm)
    ((fx= sid 4) 'ultra-calm)
    (else        'unknown)))

(def (staging-kv-codec-for-stratum (stratum : :symbol)) => :fixnum
  (case stratum
    ((zero-ulp-exact argmax-invariant) +kv-codec-audit-0ulp+)
    ((active)                          +kv-codec-q8-0+)
    ((calm)                            +kv-codec-mxfp4+)
    ((ultra-calm)                      +kv-codec-ptq1+)
    (else                              +kv-codec-audit-0ulp+)))

(def (%codec-block-elems (cid : :fixnum)) => :fixnum
  (cond
    ((fx= cid +kv-codec-q8-0+)  32)
    ((fx= cid +kv-codec-mxfp4+) 32)
    ((fx= cid +kv-codec-ptq1+)  128)
    (else                       0)))

(def (%codec-packed-bytes (cid : :fixnum) (orig-bytes : :fixnum)) => :fixnum
  (cond
    ((fx< orig-bytes 0) -1)
    ((fx= cid +kv-codec-audit-0ulp+) orig-bytes)
    ((fx= cid +kv-codec-q8-0+)
     (let ((nblk (fxquotient orig-bytes 128))
           (tail (fxmodulo orig-bytes 128)))
       (fx+ (fx* nblk 34) tail)))
    ((fx= cid +kv-codec-mxfp4+)
     (let ((nblk (fxquotient orig-bytes 128))
           (tail (fxmodulo orig-bytes 128)))
       (fx+ (fx* nblk 17) tail)))
    ((fx= cid +kv-codec-ptq1+)
     (let* ((nblk512 (fxquotient orig-bytes 512))
            (rem512  (fxmodulo orig-bytes 512))
            (nblk128 (fxquotient rem512 128))
            (tail    (fxmodulo rem512 128)))
       (fx+ (fx* nblk512 28) (fx+ (fx* nblk128 17) tail))))
    (else -1)))

;; Exact deterministic encoded wire size (16B `KVC1` header + packed payload).
(def (staging-kv-encoded-size (stratum : :symbol) (orig-bytes : :fixnum)) => :fixnum
  (let* ((cid    (staging-kv-codec-for-stratum stratum))
         (packed (%codec-packed-bytes cid orig-bytes)))
    (if (fx< packed 0)
      -1
      (fx+ +kv-codec-hdr-bytes+ packed))))

;; Pure 62-bit fixnum IEEE-754 F32/F16 bit-level primitives (STRICTLY ZERO flonum boxing, 0 B/op).
(defrules %ref-u32 ()
  ((_ u off)
   (let ((o off))
     (##fxior (##u8vector-ref u o)
              (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ o 1)) 8)
              (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ o 2)) 16)
              (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ o 3)) 24)))))

(defrules %put-u32! ()
  ((_ u off bits-expr)
   (let ((o off) (bits bits-expr))
     (##u8vector-set! u o (##fxand bits #xFF))
     (##u8vector-set! u (##fx+ o 1) (##fxand (##fxarithmetic-shift-right bits 8) #xFF))
     (##u8vector-set! u (##fx+ o 2) (##fxand (##fxarithmetic-shift-right bits 16) #xFF))
     (##u8vector-set! u (##fx+ o 3) (##fxand (##fxarithmetic-shift-right bits 24) #xFF)))))

(defrules %scan-max-mag ()
  ((_ src soff n-elems)
   (let lp ((i 0) (m 0))
     (if (##fx>= i n-elems) m
       (let ((mag (##fxand (%ref-u32 src (##fx+ soff (##fxarithmetic-shift-left i 2))) #x7FFFFFFF)))
         (lp (##fx+ i 1) (if (and (##fx< mag #x7F800000) (##fx> mag m)) mag m)))))))

(def (%f32-bits->f16-pos (bits : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (let ((mag (##fxand bits #x7FFFFFFF)))
      (if (or (##fx= mag 0) (##fx>= mag #x7F800000)) 0
        (let* ((e32 (##fxarithmetic-shift-right mag 23))
               (m32 (##fxand mag #x7FFFFF)) (e16 (##fx- e32 112)))
          (cond
            ((##fx<= e16 0)
             (let ((sh (##fx- 1 e16)))
               (if (##fx> sh 10) 0
                 (##fxarithmetic-shift-right (##fxior #x400 (##fxarithmetic-shift-right m32 13)) sh))))
            ((##fx>= e16 31) #x7BFF)
            (else
             (let ((m16 (##fxarithmetic-shift-right (##fx+ m32 #x1000) 13)))
               (if (##fx>= m16 #x400)
                 (let ((ne (##fx+ e16 1))) (if (##fx>= ne 31) #x7BFF (##fxarithmetic-shift-left ne 10)))
                 (##fxior (##fxarithmetic-shift-left e16 10) m16))))))))))

(def (%f16->f32-bits (h : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (let* ((s   (##fxarithmetic-shift-left (##fxand (##fxarithmetic-shift-right h 15) 1) 31))
           (e16 (##fxand (##fxarithmetic-shift-right h 10) 31)) (m16 (##fxand h #x3FF)))
      (cond
        ((##fx= e16 0)
         (if (##fx= m16 0) s
           (let* ((sh  (##fx- 10 (##fx- (##fxlength m16) 1)))
                  (m32 (##fxand (##fxarithmetic-shift-left m16 (##fx+ sh 13)) #x7FFFFF)))
             (##fxior s (##fxarithmetic-shift-left (##fx- 113 sh) 23) m32))))
        ((##fx= e16 31) (##fxior s #x7F800000 (##fxarithmetic-shift-left m16 13)))
        (else (##fxior s (##fxarithmetic-shift-left (##fx+ e16 112) 23) (##fxarithmetic-shift-left m16 13)))))))

(def (%fixed->f32-bits (sign-bit : :fixnum) (val : :fixnum) (exp-at-bit23 : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (if (##fx<= val 0) sign-bit
      (let* ((msb (##fx- (##fxlength val) 1)) (e32 (##fx+ exp-at-bit23 (##fx- msb 23))))
        (cond
          ((##fx<= e32 0) sign-bit)
          ((##fx>= e32 255) (##fxior sign-bit #x7F7FFFFF))
          (else
           (let ((mant (if (##fx>= msb 23)
                         (##fxand (##fxarithmetic-shift-right val (##fx- msb 23)) #x7FFFFF)
                         (##fxand (##fxarithmetic-shift-left val (##fx- 23 msb)) #x7FFFFF))))
             (##fxior sign-bit (##fxarithmetic-shift-left e32 23) mant))))))))

;; --- Codec 1: Q8_0 (128B F32 -> 34B: u16 f16-scale + 32 x int8, 0 B/op alloc) ---
(def (%encode-q8-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let ((max-mag (%scan-max-mag src soff 32)))
      (if (##fx= max-mag 0)
        (let lp ((i 0))
          (when (##fx< i 34) (##u8vector-set! dst (##fx+ doff i) 0) (lp (##fx+ i 1))))
        (let* ((em        (##fxarithmetic-shift-right max-mag 23))
               (mm        (if (##fx= em 0) (##fxand max-mag #x7FFFFF) (##fxior #x800000 (##fxand max-mag #x7FFFFF))))
               (sc-val    (##fxquotient (##fx+ (##fxarithmetic-shift-left mm 8) 63) 127))
               (scale-f16 (%f32-bits->f16-pos (%fixed->f32-bits 0 sc-val (##fx- (if (##fx= em 0) 1 em) 8))))
               (eff-bits  (%f16->f32-bits scale-f16))
               (e-s       (##fxarithmetic-shift-right eff-bits 23))
               (m-s       (##fxior #x800000 (##fxand eff-bits #x7FFFFF))))
          (##u8vector-set! dst doff (##fxand scale-f16 #xFF))
          (##u8vector-set! dst (##fx+ doff 1) (##fxand (##fxarithmetic-shift-right scale-f16 8) #xFF))
          (let lp ((i 0))
            (when (##fx< i 32)
              (let* ((bits (%ref-u32 src (##fx+ soff (##fxarithmetic-shift-left i 2))))
                     (mag  (##fxand bits #x7FFFFFFF))
                     (q    (if (or (##fx= e-s 0) (##fx= mag 0) (##fx>= mag #x7F800000)) 0
                             (let* ((ev  (##fxarithmetic-shift-right mag 23))
                                    (mv  (if (##fx= ev 0) (##fxand mag #x7FFFFF) (##fxior #x800000 (##fxand mag #x7FFFFF))))
                                    (sh  (##fx- e-s (if (##fx= ev 0) 1 ev)))
                                    (q0  (cond
                                           ((##fx> sh 24) 0)
                                           ((##fx>= sh 0)
                                            (let ((den (##fxarithmetic-shift-left m-s sh)))
                                              (##fxquotient (##fx+ mv (##fxarithmetic-shift-right den 1)) den)))
                                           ((##fx< sh -20) 127)
                                           (else
                                            (let ((num (##fxarithmetic-shift-left mv (##fx- sh))))
                                              (##fxquotient (##fx+ num (##fxarithmetic-shift-right m-s 1)) m-s)))))
                                    (qc  (if (##fx> q0 127) 127 q0)))
                               (if (##fx= (##fxand bits #x80000000) 0) qc (##fx- qc))))))
                (##u8vector-set! dst (##fx+ doff (##fx+ 2 i)) (##fxand q #xFF)))
              (lp (##fx+ i 1))))))))
  (void))

(def (%decode-q8-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((sbits (%f16->f32-bits (##fxior (##u8vector-ref src soff)
                                           (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ soff 1)) 8))))
           (es    (##fxand (##fxarithmetic-shift-right sbits 23) #xFF))
           (ms    (##fxior #x800000 (##fxand sbits #x7FFFFF))))
      (let lp ((i 0))
        (when (##fx< i 32)
          (let* ((raw  (##u8vector-ref src (##fx+ soff (##fx+ 2 i))))
                 (bits (if (or (##fx= es 0) (##fx= raw 0)) 0
                         (let* ((neg? (##fx>= raw 128)) (mag (if neg? (##fx- 256 raw) raw)))
                           (%fixed->f32-bits (if neg? #x80000000 0) (##fx* mag ms) es)))))
            (%put-u32! dst (##fx+ doff (##fxarithmetic-shift-left i 2)) bits))
          (lp (##fx+ i 1))))))
  (void))

;; --- Codec 2: OCP MXFP4 E2M1 (128B F32 -> 17B: u8 ue8m0-exp + 16B nibbles, 0 B/op alloc) ---
(defrules %quant-e2m1-bits ()
  ((_ bits-expr exp-b-expr)
   (let* ((bits bits-expr) (mag (##fxand bits #x7FFFFFFF)))
     (if (or (##fx= mag 0) (##fx>= mag #x7F800000)) 0
       (let* ((ev (##fxarithmetic-shift-right mag 23)) (mv (##fxand mag #x7FFFFF))
              (de (##fx- ev exp-b-expr))
              (nmag (cond ((##fx< de -2) 0) ((##fx= de -2) 1)
                          ((##fx= de -1) (if (##fx< mv #x400000) 1 2))
                          ((##fx= de 0)  (if (##fx< mv #x200000) 2 (if (##fx< mv #x600000) 3 4)))
                          ((##fx= de 1)  (if (##fx< mv #x200000) 4 (if (##fx< mv #x600000) 5 6)))
                          ((##fx= de 2)  (if (##fx< mv #x200000) 6 7)) (else 7))))
         (if (##fx= (##fxand bits #x80000000) 0) nmag (##fxior nmag 8)))))))

(def (%encode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((max-mag (%scan-max-mag src soff 32))
           (eb      (if (##fx= max-mag 0) 0
                      (let* ((em (##fxarithmetic-shift-right max-mag 23))
                             (e0 (if (##fx>= (##fxand max-mag #x7FFFFF) #x400000) (##fx- em 1) (##fx- em 2))))
                        (if (##fx< e0 1) 1 (if (##fx> e0 254) 254 e0))))))
      (##u8vector-set! dst doff eb)
      (if (##fx= eb 0)
        (let lp ((i 0)) (when (##fx< i 16) (##u8vector-set! dst (##fx+ doff (##fx+ 1 i)) 0) (lp (##fx+ i 1))))
        (let lp ((i 0))
          (when (##fx< i 16)
            (let* ((b0 (##fx+ soff (##fxarithmetic-shift-left i 3)))
                   (n0 (%quant-e2m1-bits (%ref-u32 src b0) eb))
                   (n1 (%quant-e2m1-bits (%ref-u32 src (##fx+ b0 4)) eb)))
              (##u8vector-set! dst (##fx+ doff (##fx+ 1 i)) (##fxior n0 (##fxarithmetic-shift-left n1 4))))
            (lp (##fx+ i 1)))))))
  (void))

(defrules %decode-e2m1-bits ()
  ((_ nib-expr eb-expr)
   (let* ((nib nib-expr) (eb eb-expr) (mag (##fxand nib 7)))
     (if (or (##fx= mag 0) (##fx= eb 0) (##fx>= eb 255))
       (if (##fx= (##fxand nib 8) 0) 0 #x80000000)
       (let ((e32 (##fx+ eb (##s8vector-ref %skc-e2m1-dexp mag))))
         (if (or (##fx<= e32 0) (##fx>= e32 255)) 0
           (##fxior (if (##fx= (##fxand nib 8) 0) 0 #x80000000)
                    (##fxarithmetic-shift-left e32 23) (##u32vector-ref %skc-e2m1-mant mag))))))))

(def (%decode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let ((eb (##u8vector-ref src soff)))
      (let lp ((i 0))
        (when (##fx< i 16)
          (let* ((b  (##u8vector-ref src (##fx+ soff (##fx+ 1 i))))
                 (d0 (##fx+ doff (##fxarithmetic-shift-left i 3))))
            (%put-u32! dst d0 (%decode-e2m1-bits (##fxand b #x0F) eb))
            (%put-u32! dst (##fx+ d0 4) (%decode-e2m1-bits (##fxand (##fxarithmetic-shift-right b 4) #x0F) eb)))
          (lp (##fx+ i 1))))))
  (void))

;; --- Codec 3: PTQ1_0 Ternary (512B F32 -> 28B: u16 f16-scale + 26B base-3 5-trit/B, 0 B/op) ---
(def (%encode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let ((max-mag (%scan-max-mag src soff 128)))
      (if (##fx= max-mag 0)
        (begin
          (##u8vector-set! dst doff 0) (##u8vector-set! dst (##fx+ doff 1) 0)
          (let lp ((bi 0)) (when (##fx< bi 26) (##u8vector-set! dst (##fx+ doff (##fx+ 2 bi)) 121) (lp (##fx+ bi 1)))))
        (let* ((em    (##fxarithmetic-shift-right max-mag 23))
               (e-ref (if (##fx= em 0) 1 em))
               (sum-abs
                 (let lp ((i 0) (s 0))
                   (if (##fx>= i 128) s
                     (let ((mag (##fxand (%ref-u32 src (##fx+ soff (##fxarithmetic-shift-left i 2))) #x7FFFFFFF)))
                       (if (or (##fx= mag 0) (##fx>= mag #x7F800000)) (lp (##fx+ i 1) s)
                         (let* ((ev (##fxarithmetic-shift-right mag 23))
                                (mv (if (##fx= ev 0) (##fxand mag #x7FFFFF) (##fxior #x800000 (##fxand mag #x7FFFFF))))
                                (sh (##fx- e-ref (if (##fx= ev 0) 1 ev))))
                           (lp (##fx+ i 1) (if (##fx>= sh 24) s (##fx+ s (##fxarithmetic-shift-right mv sh))))))))))
               (scale-f16 (%f32-bits->f16-pos (%fixed->f32-bits 0 sum-abs (##fx- e-ref 7))))
               (eff-bits  (%f16->f32-bits scale-f16))
               (thr-mag   (if (##fx<= (##fxarithmetic-shift-right eff-bits 23) 1) 0 (##fx- eff-bits #x800000))))
          (##u8vector-set! dst doff (##fxand scale-f16 #xFF))
          (##u8vector-set! dst (##fx+ doff 1) (##fxand (##fxarithmetic-shift-right scale-f16 8) #xFF))
          (let lp ((bi 0))
            (when (##fx< bi 26)
              (let ((packed
                      (let tlp ((k 0) (acc 0))
                        (if (##fx>= k 5) acc
                          (let ((idx (##fx+ (##fx* bi 5) k)))
                            (if (##fx>= idx 128)
                              (tlp (##fx+ k 1) (##fx+ acc (##u8vector-ref %skc-pow3 k)))
                              (let* ((bits (%ref-u32 src (##fx+ soff (##fxarithmetic-shift-left idx 2))))
                                     (mag  (##fxand bits #x7FFFFFFF))
                                     (trit (if (and (##fx< mag #x7F800000) (##fx> mag thr-mag))
                                             (if (##fx= (##fxand bits #x80000000) 0) 2 0) 1)))
                                (tlp (##fx+ k 1) (##fx+ acc (##fx* trit (##u8vector-ref %skc-pow3 k)))))))))))
                (##u8vector-set! dst (##fx+ doff (##fx+ 2 bi)) packed))
              (lp (##fx+ bi 1))))))))
  (void))

(def (%decode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((pos-b (%f16->f32-bits (##fxior (##u8vector-ref src soff)
                                           (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ soff 1)) 8))))
           (neg-b (##fxior pos-b #x80000000)))
      (let lp ((bi 0))
        (when (##fx< bi 26)
          (let tlp ((k 0) (rem (##u8vector-ref src (##fx+ soff (##fx+ 2 bi)))))
            (when (##fx< k 5)
              (let ((idx (##fx+ (##fx* bi 5) k)))
                (when (##fx< idx 128)
                  (let* ((q (##fxquotient rem 3)) (trit (##fx- rem (##fx* q 3)))
                         (bits (cond ((##fx= trit 2) pos-b) ((##fx= trit 0) neg-b) (else 0))))
                    (%put-u32! dst (##fx+ doff (##fxarithmetic-shift-left idx 2)) bits)
                    (tlp (##fx+ k 1) q))))))
          (lp (##fx+ bi 1))))))
  (void))

;; Validate a 16-byte `KVC1` wire header (enforcing Audit0ULP non-downgrade & exact packed length).
(def (staging-kv-header-valid? (src : :u8vector) (soff : :fixnum) (slen : :fixnum)) => :boolean
  (if (or (fx< soff 0) (fx< slen +kv-codec-hdr-bytes+)
          (fx> (fx+ soff slen) (u8vector-length src)))
    #f
    (let* ((magic  (u8-ref-u32-le src soff))
           (cid    (u8vector-ref src (fx+ soff 4)))
           (sid    (u8vector-ref src (fx+ soff 5)))
           (belems (u8-ref-u16-le src (fx+ soff 6)))
           (orig   (u8-ref-u32-le src (fx+ soff 8)))
           (packed (u8-ref-u32-le src (fx+ soff 12))))
      (and (= magic +kv-codec-magic+)
           (fx>= cid 0) (fx<= cid +kv-codec-ptq1+)
           (fx>= sid 0) (fx<= sid 4)
           ;; Constitutional Audit0ULP non-downgrade invariant: strata 0/1 MUST use codec 0.
           (or (fx>= sid 2) (fx= cid +kv-codec-audit-0ulp+))
           (fx= belems (%codec-block-elems cid))
           (fixnum? orig) (fixnum? packed)
           (fx= packed (%codec-packed-bytes cid (:- orig :fixnum)))
           (fx<= (fx+ +kv-codec-hdr-bytes+ (:- packed :fixnum)) slen)))))

;; Zero-allocation encode directly into `dst` at `doff`. Returns total bytes written or `-1`.
(def (staging-kv-encode-into!
       (stratum : :symbol)
       (src : :u8vector) (soff : :fixnum) (orig-bytes : :fixnum)
       (dst : :u8vector) (doff : :fixnum)) => :fixnum
  (let* ((sid    (staging-kv-stratum->id stratum))
         (cid    (staging-kv-codec-for-stratum stratum))
         (packed (%codec-packed-bytes cid orig-bytes))
         (total  (if (fx< packed 0) -1 (fx+ +kv-codec-hdr-bytes+ packed))))
    (if (or (fx< sid 0) (fx< total 0) (fx< soff 0) (fx< doff 0)
            (fx> (fx+ soff orig-bytes) (u8vector-length src))
            (fx> (fx+ doff total) (u8vector-length dst)))
      -1
      (begin
        (u8-put-u32-le! dst doff +kv-codec-magic+)
        (u8vector-set! dst (fx+ doff 4) cid)
        (u8vector-set! dst (fx+ doff 5) sid)
        (u8-put-u16-le! dst (fx+ doff 6) (%codec-block-elems cid))
        (u8-put-u32-le! dst (fx+ doff 8) orig-bytes)
        (u8-put-u32-le! dst (fx+ doff 12) packed)
        (let ((pbase (fx+ doff +kv-codec-hdr-bytes+)))
          (cond
            ((fx= cid +kv-codec-audit-0ulp+)
             (subu8vector-move! src soff (fx+ soff orig-bytes) dst pbase))
            ((fx= cid +kv-codec-q8-0+)
             (let ((nblk (fxquotient orig-bytes 128)) (tail (fxmodulo orig-bytes 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%encode-q8-block! src (fx+ soff (fx* b 128)) dst (fx+ pbase (fx* b 34)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ soff (fx* nblk 128)) (fx+ soff orig-bytes) dst (fx+ pbase (fx* nblk 34))))))
            ((fx= cid +kv-codec-mxfp4+)
             (let ((nblk (fxquotient orig-bytes 128)) (tail (fxmodulo orig-bytes 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%encode-mxfp4-block! src (fx+ soff (fx* b 128)) dst (fx+ pbase (fx* b 17)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ soff (fx* nblk 128)) (fx+ soff orig-bytes) dst (fx+ pbase (fx* nblk 17))))))
            ((fx= cid +kv-codec-ptq1+)
             (let* ((nblk512 (fxquotient orig-bytes 512)) (rem512 (fxmodulo orig-bytes 512))
                    (nblk128 (fxquotient rem512 128)) (tail (fxmodulo rem512 128))
                    (s128 (fx+ soff (fx* nblk512 512))) (p128 (fx+ pbase (fx* nblk512 28))))
               (let lp ((b 0))
                 (when (fx< b nblk512)
                   (%encode-ptq1-block! src (fx+ soff (fx* b 512)) dst (fx+ pbase (fx* b 28)))
                   (lp (fx+ b 1))))
               (let lp2 ((b 0))
                 (when (fx< b nblk128)
                   (%encode-mxfp4-block! src (fx+ s128 (fx* b 128)) dst (fx+ p128 (fx* b 17)))
                   (lp2 (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ s128 (fx* nblk128 128)) (fx+ soff orig-bytes) dst (fx+ p128 (fx* nblk128 17))))))))
        total))))

;; Zero-allocation fail-closed decode directly into Plane-A `dst` at `doff`.
;; Returns `(values orig-bytes stratum codec-id)` or `(values -1 'reject -1)`.
(def (staging-kv-decode-into!
       (src : :u8vector) (soff : :fixnum) (slen : :fixnum)
       (dst : :u8vector) (doff : :fixnum))
  (if (or (not (staging-kv-header-valid? src soff slen)) (fx< doff 0))
    (values -1 'reject -1)
    (let* ((cid (u8vector-ref src (fx+ soff 4))) (sid (u8vector-ref src (fx+ soff 5)))
           (orig (:- (u8-ref-u32-le src (fx+ soff 8)) :fixnum)) (pbase (fx+ soff +kv-codec-hdr-bytes+)))
      (if (fx> (fx+ doff orig) (u8vector-length dst))
        (values -1 'reject -1)
        (begin
          (cond
            ((fx= cid +kv-codec-audit-0ulp+) (subu8vector-move! src pbase (fx+ pbase orig) dst doff))
            ((fx= cid +kv-codec-q8-0+)
             (let ((nblk (fxquotient orig 128)) (tail (fxmodulo orig 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%decode-q8-block! src (fx+ pbase (fx* b 34)) dst (fx+ doff (fx* b 128)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ pbase (fx* nblk 34)) (fx+ pbase (fx+ (fx* nblk 34) tail)) dst (fx+ doff (fx* nblk 128))))))
            ((fx= cid +kv-codec-mxfp4+)
             (let ((nblk (fxquotient orig 128)) (tail (fxmodulo orig 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%decode-mxfp4-block! src (fx+ pbase (fx* b 17)) dst (fx+ doff (fx* b 128)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ pbase (fx* nblk 17)) (fx+ pbase (fx+ (fx* nblk 17) tail)) dst (fx+ doff (fx* nblk 128))))))
            ((fx= cid +kv-codec-ptq1+)
             (let* ((nblk512 (fxquotient orig 512)) (rem512 (fxmodulo orig 512))
                    (nblk128 (fxquotient rem512 128)) (tail (fxmodulo rem512 128))
                    (p128 (fx+ pbase (fx* nblk512 28))) (d128 (fx+ doff (fx* nblk512 512))))
               (let lp ((b 0))
                 (when (fx< b nblk512)
                   (%decode-ptq1-block! src (fx+ pbase (fx* b 28)) dst (fx+ doff (fx* b 512)))
                   (lp (fx+ b 1))))
               (let lp2 ((b 0))
                 (when (fx< b nblk128)
                   (%decode-mxfp4-block! src (fx+ p128 (fx* b 17)) dst (fx+ d128 (fx* b 128)))
                   (lp2 (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ p128 (fx* nblk128 17)) (fx+ p128 (fx+ (fx* nblk128 17) tail)) dst (fx+ d128 (fx* nblk128 128)))))))
          (values orig (staging-kv-id->stratum sid) cid))))))

(.def (StagingKvCodec. self [AlgorithmEngineBase.])
  engine-id:        'staging-kv-codec
  role:             'zero-alloc-shannon-kv-capsule-codec
  header-bytes:     +kv-codec-hdr-bytes+
  codec-for-stratum: staging-kv-codec-for-stratum
  encoded-size:     staging-kv-encoded-size
  header-valid?:    staging-kv-header-valid?
  encode-into!:     staging-kv-encode-into!
  decode-into!:     staging-kv-decode-into!)
