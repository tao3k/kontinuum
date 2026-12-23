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

(export +kv-codec-magic+ +kv-codec-hdr-bytes+ +kv-codec-audit-0ulp+ +kv-codec-q8-0+
        +kv-codec-mxfp4+ +kv-codec-ptq1+ staging-kv-stratum->id staging-kv-id->stratum
        staging-kv-codec-for-stratum staging-kv-encoded-size staging-kv-header-valid?
        staging-kv-encode-into! staging-kv-decode-into! staging-kv-decode-prevalidated-into! StagingKvCodec.)

(def +kv-codec-magic+ #x3143564B) (def +kv-codec-hdr-bytes+ 16)
(def +kv-codec-audit-0ulp+ 0) (def +kv-codec-q8-0+ 1)
(def +kv-codec-mxfp4+ 2) (def +kv-codec-ptq1+ 3)

;; Pre-allocated E2M1 integer LUTs (0 flonum allocs, 100% bit-exact with IEEE-754 thresholds).
(def %skc-e2m1-dexp (s8vector 0 -1 0 0 1 1 2 2))
(def %skc-e2m1-mb2  (u8vector 0 0 0 #x40 0 #x40 0 #x40))
(def %skc-e2m1-qlut (u8vector 1 1 1 1 1 1 2 2 2 3 3 4 4 5 5 6 6))

(def (staging-kv-stratum->id (stratum : :symbol)) => :fixnum
  (case stratum ((zero-ulp-exact) 0) ((argmax-invariant) 1) ((active) 2) ((calm) 3) ((ultra-calm) 4) (else -1)))

(def (staging-kv-id->stratum (sid : :fixnum)) => :symbol
  (cond ((fx= sid 0) 'zero-ulp-exact) ((fx= sid 1) 'argmax-invariant) ((fx= sid 2) 'active)
        ((fx= sid 3) 'calm) ((fx= sid 4) 'ultra-calm) (else 'unknown)))

(def (staging-kv-codec-for-stratum (stratum : :symbol)) => :fixnum
  (case stratum
    ((zero-ulp-exact argmax-invariant) +kv-codec-audit-0ulp+)
    ((active) +kv-codec-q8-0+) ((calm) +kv-codec-mxfp4+) ((ultra-calm) +kv-codec-ptq1+)
    (else +kv-codec-audit-0ulp+)))

(def (%codec-block-elems (cid : :fixnum)) => :fixnum
  (cond ((or (fx= cid +kv-codec-q8-0+) (fx= cid +kv-codec-mxfp4+)) 32)
        ((fx= cid +kv-codec-ptq1+) 128) (else 0)))

(def (%codec-packed-bytes (cid : :fixnum) (orig-bytes : :fixnum)) => :fixnum
  (cond
    ((fx< orig-bytes 0) -1)
    ((fx= cid +kv-codec-audit-0ulp+) orig-bytes)
    ((fx= cid +kv-codec-q8-0+)  (fx+ (fx* (fxquotient orig-bytes 128) 34) (fxmodulo orig-bytes 128)))
    ((fx= cid +kv-codec-mxfp4+) (fx+ (fx* (fxquotient orig-bytes 128) 17) (fxmodulo orig-bytes 128)))
    ((fx= cid +kv-codec-ptq1+)
     (let* ((n512 (fxquotient orig-bytes 512)) (r512 (fxmodulo orig-bytes 512)))
       (fx+ (fx* n512 28) (fx+ (fx* (fxquotient r512 128) 17) (fxmodulo r512 128)))))
    (else -1)))

;; Exact deterministic encoded wire size (16B `KVC1` header + packed payload).
(def (staging-kv-encoded-size (stratum : :symbol) (orig-bytes : :fixnum)) => :fixnum
  (let ((packed (%codec-packed-bytes (staging-kv-codec-for-stratum stratum) orig-bytes)))
    (if (fx< packed 0) -1 (fx+ +kv-codec-hdr-bytes+ packed))))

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
   (let ((end (##fx+ soff (##fxarithmetic-shift-left n-elems 2))))
     (let lp ((p soff) (m 0))
       (if (##fx>= p end) m
         (let* ((a (##fxand (%ref-u32 src p) #x7FFFFFFF)) (m (if (and (##fx< a #x7F800000) (##fx> a m)) a m))
                (b (##fxand (%ref-u32 src (##fx+ p 4)) #x7FFFFFFF)) (m (if (and (##fx< b #x7F800000) (##fx> b m)) b m))
                (c (##fxand (%ref-u32 src (##fx+ p 8)) #x7FFFFFFF)) (m (if (and (##fx< c #x7F800000) (##fx> c m)) c m))
                (d (##fxand (%ref-u32 src (##fx+ p 12)) #x7FFFFFFF)) (m (if (and (##fx< d #x7F800000) (##fx> d m)) d m)))
           (lp (##fx+ p 16) m)))))))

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
          (let ((end (##fx+ soff 128)))
            (let lp ((p soff) (d (##fx+ doff 2)))
              (when (##fx< p end)
                (let* ((bits (%ref-u32 src p))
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
                  (##u8vector-set! dst d (##fxand q #xFF)))
                (lp (##fx+ p 4) (##fx+ d 1)))))))))
  (void))

(def (%decode-q8-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((sbits (%f16->f32-bits (##fxior (##u8vector-ref src soff)
                                           (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ soff 1)) 8))))
           (es    (##fxand (##fxarithmetic-shift-right sbits 23) #xFF))
           (ms    (##fxior #x800000 (##fxand sbits #x7FFFFF)))
           (send  (##fx+ soff 34)))
      (let lp ((s (##fx+ soff 2)) (d doff))
        (when (##fx< s send)
          (let* ((raw  (##u8vector-ref src s))
                 (bits (if (or (##fx= es 0) (##fx= raw 0)) 0
                         (let* ((neg? (##fx>= raw 128)) (mag (if neg? (##fx- 256 raw) raw)))
                           (%fixed->f32-bits (if neg? #x80000000 0) (##fx* mag ms) es)))))
            (%put-u32! dst d bits))
          (lp (##fx+ s 1) (##fx+ d 4))))))
  (void))

;; --- Codec 2: OCP MXFP4 E2M1 (128B F32 -> 17B: u8 ue8m0-exp + 16B nibbles, 0 B/op alloc) ---
;; Hi16 + 17-entry LUT quantizer (bit-exact with full IEEE-754 thresholds; reads 2B/float).
(defrules %quant-e2m1-at ()
  ((_ src p eb eb-off)
   (let* ((b3   (##u8vector-ref src (##fx+ p 3)))
          (hi15 (##fxior (##fxarithmetic-shift-left (##fxand b3 #x7F) 8)
                         (##u8vector-ref src (##fx+ p 2)))))
     (cond
       ((##fx>= hi15 #x7F80) 0)
       ((##fx= hi15 0)
        (if (or (##fx>= eb 3)
                (and (##fx= (##u8vector-ref src p) 0) (##fx= (##u8vector-ref src (##fx+ p 1)) 0)))
          0
          (if (##fx>= b3 128) 9 1)))
       (else
        (let* ((idx  (##fx- (##fxarithmetic-shift-right hi15 5) eb-off))
               (nmag (if (##fx< idx 0) 0
                       (if (##fx> idx 16) 7 (##u8vector-ref %skc-e2m1-qlut idx)))))
          (if (##fx>= b3 128) (##fxior nmag 8) nmag)))))))

(def (%encode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((end (##fx+ soff 128))
           (max-hi15
             (let lp ((p soff) (m 0))
               (if (##fx>= p end) m
                 (let* ((h0 (##fxior (##fxarithmetic-shift-left (##fxand (##u8vector-ref src (##fx+ p 3)) #x7F) 8) (##u8vector-ref src (##fx+ p 2))))
                        (m  (if (and (##fx< h0 #x7F80) (##fx> h0 m)) h0 m))
                        (h1 (##fxior (##fxarithmetic-shift-left (##fxand (##u8vector-ref src (##fx+ p 7)) #x7F) 8) (##u8vector-ref src (##fx+ p 6))))
                        (m  (if (and (##fx< h1 #x7F80) (##fx> h1 m)) h1 m))
                        (h2 (##fxior (##fxarithmetic-shift-left (##fxand (##u8vector-ref src (##fx+ p 11)) #x7F) 8) (##u8vector-ref src (##fx+ p 10))))
                        (m  (if (and (##fx< h2 #x7F80) (##fx> h2 m)) h2 m))
                        (h3 (##fxior (##fxarithmetic-shift-left (##fxand (##u8vector-ref src (##fx+ p 15)) #x7F) 8) (##u8vector-ref src (##fx+ p 14))))
                        (m  (if (and (##fx< h3 #x7F80) (##fx> h3 m)) h3 m)))
                   (lp (##fx+ p 16) m)))))
           (eb (if (##fx= max-hi15 0)
                 (let slp ((p soff))
                   (cond ((##fx>= p end) 0)
                         ((and (##fx< (##fxior (##fxarithmetic-shift-left (##fxand (##u8vector-ref src (##fx+ p 3)) #x7F) 8)
                                               (##u8vector-ref src (##fx+ p 2))) #x7F80)
                               (or (not (##fx= (##u8vector-ref src p) 0)) (not (##fx= (##u8vector-ref src (##fx+ p 1)) 0)))) 1)
                         (else (slp (##fx+ p 4)))))
                 (let* ((em (##fxarithmetic-shift-right max-hi15 7))
                        (e0 (if (not (##fx= (##fxand max-hi15 #x40) 0)) (##fx- em 1) (##fx- em 2))))
                   (if (##fx< e0 1) 1 (if (##fx> e0 254) 254 e0))))))
      (##u8vector-set! dst doff eb)
      (if (##fx= eb 0)
        (let ((dend (##fx+ doff 17)))
          (let lp ((d (##fx+ doff 1))) (when (##fx< d dend) (##u8vector-set! dst d 0) (lp (##fx+ d 1)))))
        (let ((eb-off (##fx- (##fxarithmetic-shift-left eb 2) 8)))
          (let lp ((p soff) (d (##fx+ doff 1)))
            (when (##fx< p end)
              (let ((n0 (%quant-e2m1-at src p eb eb-off)) (n1 (%quant-e2m1-at src (##fx+ p 4) eb eb-off)))
                (##u8vector-set! dst d (##fxior n0 (##fxarithmetic-shift-left n1 4))))
              (lp (##fx+ p 8) (##fx+ d 1))))))))
  (void))

;; E2M1 F32 outputs always have bytes 0..1 == 0; write bytes 2..3 directly without bit-packing shifts.
(defrules %put-e2m1-f32! ()
  ((_ dst d nib-expr eb)
   (let* ((nib nib-expr) (mag (##fxand nib 7)))
     (##u8vector-set! dst d 0) (##u8vector-set! dst (##fx+ d 1) 0)
     (if (or (##fx= mag 0) (##fx= eb 0) (##fx>= eb 255))
       (begin (##u8vector-set! dst (##fx+ d 2) 0)
              (##u8vector-set! dst (##fx+ d 3) (if (##fx= (##fxand nib 8) 0) 0 #x80)))
       (let ((e32 (##fx+ eb (##s8vector-ref %skc-e2m1-dexp mag))))
         (if (or (##fx<= e32 0) (##fx>= e32 255))
           (begin (##u8vector-set! dst (##fx+ d 2) 0) (##u8vector-set! dst (##fx+ d 3) 0))
           (begin
             (##u8vector-set! dst (##fx+ d 2) (##fxior (##fxarithmetic-shift-left (##fxand e32 1) 7) (##u8vector-ref %skc-e2m1-mb2 mag)))
             (##u8vector-set! dst (##fx+ d 3) (##fxior (if (##fx= (##fxand nib 8) 0) 0 #x80) (##fxarithmetic-shift-right e32 1))))))))))

(def (%decode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let ((eb (##u8vector-ref src soff))
          (send (##fx+ soff 17)))
      (let lp ((s (##fx+ soff 1)) (d doff))
        (when (##fx< s send)
          (let ((b (##u8vector-ref src s)))
            (%put-e2m1-f32! dst d (##fxand b #x0F) eb)
            (%put-e2m1-f32! dst (##fx+ d 4) (##fxarithmetic-shift-right b 4) eb))
          (lp (##fx+ s 1) (##fx+ d 8))))))
  (void))

;; --- Codec 3: PTQ1_0 Ternary (512B F32 -> 28B: u16 f16-scale + 26B base-3 5-trit/B, 0 B/op) ---
(defrules %ptq1-trit-at ()
  ((_ src p thr-mag)
   (let* ((bits (%ref-u32 src p)) (mag (##fxand bits #x7FFFFFFF)))
     (if (and (##fx< mag #x7F800000) (##fx> mag thr-mag))
       (if (##fx= (##fxand bits #x80000000) 0) 2 0)
       1))))

(def (%encode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let ((max-mag (%scan-max-mag src soff 128)))
      (if (##fx= max-mag 0)
        (begin
          (##u8vector-set! dst doff 0) (##u8vector-set! dst (##fx+ doff 1) 0)
          (let ((dend (##fx+ doff 28)))
            (let lp ((d (##fx+ doff 2))) (when (##fx< d dend) (##u8vector-set! dst d 121) (lp (##fx+ d 1))))))
        (let* ((em    (##fxarithmetic-shift-right max-mag 23))
               (e-ref (if (##fx= em 0) 1 em))
               (end   (##fx+ soff 512))
               (sum-abs
                 (let lp ((p soff) (s 0))
                   (if (##fx>= p end) s
                     (let ((mag (##fxand (%ref-u32 src p) #x7FFFFFFF)))
                       (if (or (##fx= mag 0) (##fx>= mag #x7F800000)) (lp (##fx+ p 4) s)
                         (let* ((ev (##fxarithmetic-shift-right mag 23))
                                (mv (if (##fx= ev 0) (##fxand mag #x7FFFFF) (##fxior #x800000 (##fxand mag #x7FFFFF))))
                                (sh (##fx- e-ref (if (##fx= ev 0) 1 ev))))
                           (lp (##fx+ p 4) (if (##fx>= sh 24) s (##fx+ s (##fxarithmetic-shift-right mv sh))))))))))
               (scale-f16 (%f32-bits->f16-pos (%fixed->f32-bits 0 sum-abs (##fx- e-ref 7))))
               (eff-bits  (%f16->f32-bits scale-f16))
               (thr-mag   (if (##fx<= (##fxarithmetic-shift-right eff-bits 23) 1) 0 (##fx- eff-bits #x800000)))
               (end25     (##fx+ soff 500)))
          (##u8vector-set! dst doff (##fxand scale-f16 #xFF))
          (##u8vector-set! dst (##fx+ doff 1) (##fxand (##fxarithmetic-shift-right scale-f16 8) #xFF))
          ;; Unrolled 5-trit Horner packer (25 full bytes = 125 elems + final 3 elems with 2 pad trits).
          (let lp ((p soff) (d (##fx+ doff 2)))
            (when (##fx< p end25)
              (let* ((t0 (%ptq1-trit-at src p thr-mag))
                     (t1 (%ptq1-trit-at src (##fx+ p 4) thr-mag))
                     (t2 (%ptq1-trit-at src (##fx+ p 8) thr-mag))
                     (t3 (%ptq1-trit-at src (##fx+ p 12) thr-mag))
                     (t4 (%ptq1-trit-at src (##fx+ p 16) thr-mag))
                     (pk (##fx+ t0 (##fx* 3 (##fx+ t1 (##fx* 3 (##fx+ t2 (##fx* 3 (##fx+ t3 (##fx* 3 t4))))))))))
                (##u8vector-set! dst d pk))
              (lp (##fx+ p 20) (##fx+ d 1))))
          (let* ((t0 (%ptq1-trit-at src end25 thr-mag))
                 (t1 (%ptq1-trit-at src (##fx+ end25 4) thr-mag))
                 (t2 (%ptq1-trit-at src (##fx+ end25 8) thr-mag)))
            (##u8vector-set! dst (##fx+ doff 27)
              (##fx+ t0 (##fx* 3 (##fx+ t1 (##fx* 3 (##fx+ t2 12)))))))))))
  (void))

(defrules %put-ptq1-trit! ()
  ((_ dst d trit p1 p2 p3 n3)
   (begin
     (##u8vector-set! dst d 0)
     (cond
       ((##fx= trit 2)
        (##u8vector-set! dst (##fx+ d 1) p1) (##u8vector-set! dst (##fx+ d 2) p2) (##u8vector-set! dst (##fx+ d 3) p3))
       ((##fx= trit 0)
        (##u8vector-set! dst (##fx+ d 1) p1) (##u8vector-set! dst (##fx+ d 2) p2) (##u8vector-set! dst (##fx+ d 3) n3))
       (else
        (##u8vector-set! dst (##fx+ d 1) 0) (##u8vector-set! dst (##fx+ d 2) 0) (##u8vector-set! dst (##fx+ d 3) 0))))))

;; Division-free unrolled 5-trit unpacker (`(rem * 171) >> 9 == rem / 3` exact for `0..255`).
(def (%decode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((pos-b (%f16->f32-bits (##fxior (##u8vector-ref src soff)
                                           (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ soff 1)) 8))))
           (p1    (##fxand (##fxarithmetic-shift-right pos-b 8) #xFF))
           (p2    (##fxand (##fxarithmetic-shift-right pos-b 16) #xFF))
           (p3    (##fxand (##fxarithmetic-shift-right pos-b 24) #xFF))
           (n3    (##fxior p3 #x80))
           (send  (##fx+ soff 27)))
      (let lp ((s (##fx+ soff 2)) (d doff))
        (when (##fx< s send)
          (let* ((r0 (##u8vector-ref src s))
                 (r1 (##fxarithmetic-shift-right (##fx* r0 171) 9))
                 (r2 (##fxarithmetic-shift-right (##fx* r1 171) 9))
                 (r3 (##fxarithmetic-shift-right (##fx* r2 171) 9))
                 (r4 (##fxarithmetic-shift-right (##fx* r3 171) 9)))
            (%put-ptq1-trit! dst d          (##fx- r0 (##fx* r1 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 4)  (##fx- r1 (##fx* r2 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 8)  (##fx- r2 (##fx* r3 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 12) (##fx- r3 (##fx* r4 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 16) r4 p1 p2 p3 n3))
          (lp (##fx+ s 1) (##fx+ d 20))))
      (let* ((r0 (##u8vector-ref src send))
             (r1 (##fxarithmetic-shift-right (##fx* r0 171) 9))
             (r2 (##fxarithmetic-shift-right (##fx* r1 171) 9))
             (r3 (##fxarithmetic-shift-right (##fx* r2 171) 9))
             (d  (##fx+ doff 500)))
        (%put-ptq1-trit! dst d          (##fx- r0 (##fx* r1 3)) p1 p2 p3 n3)
        (%put-ptq1-trit! dst (##fx+ d 4)  (##fx- r1 (##fx* r2 3)) p1 p2 p3 n3)
        (%put-ptq1-trit! dst (##fx+ d 8)  (##fx- r2 (##fx* r3 3)) p1 p2 p3 n3))))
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
            ((fx= cid +kv-codec-audit-0ulp+) (subu8vector-move! src soff (fx+ soff orig-bytes) dst pbase))
            ((fx= cid +kv-codec-q8-0+)
             (let ((nblk (fxquotient orig-bytes 128)) (tail (fxmodulo orig-bytes 128)))
               (let lp ((b 0))
                 (when (fx< b nblk) (%encode-q8-block! src (fx+ soff (fx* b 128)) dst (fx+ pbase (fx* b 34))) (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ soff (fx* nblk 128)) (fx+ soff orig-bytes) dst (fx+ pbase (fx* nblk 34))))))
            ((fx= cid +kv-codec-mxfp4+)
             (let ((nblk (fxquotient orig-bytes 128)) (tail (fxmodulo orig-bytes 128)))
               (let lp ((b 0))
                 (when (fx< b nblk) (%encode-mxfp4-block! src (fx+ soff (fx* b 128)) dst (fx+ pbase (fx* b 17))) (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ soff (fx* nblk 128)) (fx+ soff orig-bytes) dst (fx+ pbase (fx* nblk 17))))))
            ((fx= cid +kv-codec-ptq1+)
             (let* ((n512 (fxquotient orig-bytes 512)) (r512 (fxmodulo orig-bytes 512))
                    (n128 (fxquotient r512 128)) (tail (fxmodulo r512 128))
                    (s128 (fx+ soff (fx* n512 512))) (p128 (fx+ pbase (fx* n512 28))))
               (let lp ((b 0))
                 (when (fx< b n512) (%encode-ptq1-block! src (fx+ soff (fx* b 512)) dst (fx+ pbase (fx* b 28))) (lp (fx+ b 1))))
               (let lp2 ((b 0))
                 (when (fx< b n128) (%encode-mxfp4-block! src (fx+ s128 (fx* b 128)) dst (fx+ p128 (fx* b 17))) (lp2 (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ s128 (fx* n128 128)) (fx+ soff orig-bytes) dst (fx+ p128 (fx* n128 17))))))))
        total))))

;; Fast decode for frames whose `KVC1` header was already verified by `staging-kv-header-valid?`.
(def (staging-kv-decode-prevalidated-into!
       (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum))
  (let* ((cid (##u8vector-ref src (##fx+ soff 4))) (sid (##u8vector-ref src (##fx+ soff 5)))
         (orig (:- (u8-ref-u32-le src (##fx+ soff 8)) :fixnum)) (pbase (##fx+ soff +kv-codec-hdr-bytes+)))
    (if (or (##fx< doff 0) (##fx> (##fx+ doff orig) (##u8vector-length dst)))
      (values -1 'reject -1)
      (begin
        (cond
          ((##fx= cid +kv-codec-audit-0ulp+) (##subu8vector-move! src pbase (##fx+ pbase orig) dst doff))
          ((##fx= cid +kv-codec-q8-0+)
           (let ((nblk (fxquotient orig 128)) (tail (fxmodulo orig 128)))
             (let lp ((b 0))
               (when (##fx< b nblk) (%decode-q8-block! src (##fx+ pbase (##fx* b 34)) dst (##fx+ doff (##fx* b 128))) (lp (##fx+ b 1))))
             (when (##fx> tail 0)
               (##subu8vector-move! src (##fx+ pbase (##fx* nblk 34)) (##fx+ pbase (##fx+ (##fx* nblk 34) tail)) dst (##fx+ doff (##fx* nblk 128))))))
          ((##fx= cid +kv-codec-mxfp4+)
           (let ((nblk (fxquotient orig 128)) (tail (fxmodulo orig 128)))
             (let lp ((b 0))
               (when (##fx< b nblk) (%decode-mxfp4-block! src (##fx+ pbase (##fx* b 17)) dst (##fx+ doff (##fx* b 128))) (lp (##fx+ b 1))))
             (when (##fx> tail 0)
               (##subu8vector-move! src (##fx+ pbase (##fx* nblk 17)) (##fx+ pbase (##fx+ (##fx* nblk 17) tail)) dst (##fx+ doff (##fx* nblk 128))))))
          ((##fx= cid +kv-codec-ptq1+)
           (let* ((n512 (fxquotient orig 512)) (r512 (fxmodulo orig 512))
                  (n128 (fxquotient r512 128)) (tail (fxmodulo r512 128))
                  (p128 (##fx+ pbase (##fx* n512 28))) (d128 (##fx+ doff (##fx* n512 512))))
             (let lp ((b 0))
               (when (##fx< b n512) (%decode-ptq1-block! src (##fx+ pbase (##fx* b 28)) dst (##fx+ doff (##fx* b 512))) (lp (##fx+ b 1))))
             (let lp2 ((b 0))
               (when (##fx< b n128) (%decode-mxfp4-block! src (##fx+ p128 (##fx* b 17)) dst (##fx+ d128 (##fx* b 128))) (lp2 (##fx+ b 1))))
             (when (##fx> tail 0)
               (##subu8vector-move! src (##fx+ p128 (##fx* n128 17)) (##fx+ p128 (##fx+ (##fx* n128 17) tail)) dst (##fx+ d128 (##fx* n128 128)))))))
        (values orig (staging-kv-id->stratum sid) cid)))))

;; Zero-allocation fail-closed decode directly into Plane-A `dst` at `doff`.
;; Returns `(values orig-bytes stratum codec-id)` or `(values -1 'reject -1)`.
(def (staging-kv-decode-into!
       (src : :u8vector) (soff : :fixnum) (slen : :fixnum) (dst : :u8vector) (doff : :fixnum))
  (if (or (not (staging-kv-header-valid? src soff slen)) (fx< doff 0))
    (values -1 'reject -1)
    (staging-kv-decode-prevalidated-into! src soff dst doff)))

(.def (StagingKvCodec. self [AlgorithmEngineBase.])
  engine-id: 'staging-kv-codec role: 'zero-alloc-shannon-kv-capsule-codec
  header-bytes: +kv-codec-hdr-bytes+ codec-for-stratum: staging-kv-codec-for-stratum
  encoded-size: staging-kv-encoded-size header-valid?: staging-kv-header-valid?
  encode-into!: staging-kv-encode-into! decode-into!: staging-kv-decode-into!)
