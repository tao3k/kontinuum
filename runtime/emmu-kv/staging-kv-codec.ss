;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Allocation EMUU-KV Shannon-Stratified Staging Codec (`StagingKvCodec.`)
;;; (`runtime/emmu-kv/staging-kv-codec.ss`, `48.02`).
;;; Strictly under `Runtime.EmmuKv` (ZERO C/FFI, ZERO hot-path heap alloc), inheriting
;;; `AlgorithmEngineBase.`: 16B `KVC1` header + direct in-place encode/decode into caller
;;; `still` buffers: Audit0ULP (0, bit-exact), Q8_0 (1, 3.76x), MXFP4 (2, 7.53x), PTQ1 (3, 18.29x).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.))

(export +kv-codec-magic+ +kv-codec-hdr-bytes+ +kv-codec-audit-0ulp+ +kv-codec-q8-0+
        +kv-codec-mxfp4+ +kv-codec-ptq1+ staging-kv-stratum->id staging-kv-id->stratum
        staging-kv-codec-for-stratum staging-kv-encoded-size staging-kv-header-valid?
        staging-kv-encode-into! staging-kv-decode-into! staging-kv-decode-prevalidated-into! StagingKvCodec.)

(def +kv-codec-magic+ #x3143564B) (def +kv-codec-hdr-bytes+ 16)
(def +kv-codec-audit-0ulp+ 0) (def +kv-codec-q8-0+ 1)
(def +kv-codec-mxfp4+ 2) (def +kv-codec-ptq1+ 3)

;; Pre-allocated E2M1 & Q8_0 integer LUTs (0 flonum allocs, 100% bit-exact with IEEE-754).
;; `%skc-e2m1-qlut` has 18 entries (`0..17`): for any finite block with `eb >= 3`, `idx <= 17` is proven.
;; `%skc-e2m1-dec-b2/b3` (8 KiB L1d) encode exact `(eb << 4) | nib -> (b2, b3)` branchlessly.
;; `%skc-q8-msb/nmag` (512B L1d) normalize every `int8` byte `1..255` (`0` `fxlength` calls in Q8_0 decode).
(def %skc-e2m1-dexp (s8vector 0 -1 0 0 1 1 2 2))
(def %skc-e2m1-mb2  (u8vector 0 0 0 #x40 0 #x40 0 #x40))
(def %skc-e2m1-qlut (u8vector 1 1 1 1 1 1 2 2 2 3 3 4 4 5 5 6 6 7))
(def %skc-e2m1-dec-b2 (make-u8vector 4096 0)) (def %skc-e2m1-dec-b3 (make-u8vector 4096 0))
(def %skc-q8-msb      (make-u8vector 256 0))  (def %skc-q8-nmag     (make-u8vector 256 0))
(let lp-q8 ((r 1))
  (when (fx< r 256)
    (let* ((mag (if (fx>= r 128) (fx- 256 r) r)) (b (fx- (fxlength mag) 1)))
      (u8vector-set! %skc-q8-msb r b) (u8vector-set! %skc-q8-nmag r (fxarithmetic-shift-left mag (fx- 7 b))))
    (lp-q8 (fx+ r 1))))
(let lp-eb ((eb 0))
  (when (fx< eb 256)
    (let ((base (fxarithmetic-shift-left eb 4)))
      (let lp-n ((nib 0))
        (when (fx< nib 16)
          (let* ((k (fxior base nib)) (mag (fxand nib 7)) (sgn (if (fx= (fxand nib 8) 0) 0 #x80)))
            (if (or (fx= mag 0) (fx= eb 0) (fx>= eb 255))
              (u8vector-set! %skc-e2m1-dec-b3 k sgn)
              (let ((e32 (fx+ eb (s8vector-ref %skc-e2m1-dexp mag))))
                (when (and (fx> e32 0) (fx< e32 255))
                  (u8vector-set! %skc-e2m1-dec-b2 k (fxior (fxarithmetic-shift-left (fxand e32 1) 7) (u8vector-ref %skc-e2m1-mb2 mag)))
                  (u8vector-set! %skc-e2m1-dec-b3 k (fxior sgn (fxarithmetic-shift-right e32 1)))))))
          (lp-n (fx+ nib 1)))))
    (lp-eb (fx+ eb 1))))

(def (staging-kv-stratum->id (stratum : :symbol)) => :fixnum
  (case stratum ((zero-ulp-exact) 0) ((argmax-invariant) 1) ((active) 2) ((calm) 3) ((ultra-calm) 4) (else -1)))
(def (staging-kv-id->stratum (sid : :fixnum)) => :symbol
  (cond ((fx= sid 0) 'zero-ulp-exact) ((fx= sid 1) 'argmax-invariant) ((fx= sid 2) 'active)
        ((fx= sid 3) 'calm) ((fx= sid 4) 'ultra-calm) (else 'unknown)))
(def (staging-kv-codec-for-stratum (stratum : :symbol)) => :fixnum
  (case stratum ((zero-ulp-exact argmax-invariant) +kv-codec-audit-0ulp+)
        ((active) +kv-codec-q8-0+) ((calm) +kv-codec-mxfp4+) ((ultra-calm) +kv-codec-ptq1+) (else +kv-codec-audit-0ulp+)))
(def (%codec-block-elems (cid : :fixnum)) => :fixnum
  (cond ((or (fx= cid +kv-codec-q8-0+) (fx= cid +kv-codec-mxfp4+)) 32) ((fx= cid +kv-codec-ptq1+) 128) (else 0)))

(def (%codec-packed-bytes (cid : :fixnum) (orig-bytes : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (cond
      ((##fx< orig-bytes 0) -1)
      ((##fx= cid +kv-codec-audit-0ulp+) orig-bytes)
      ((##fx= cid +kv-codec-q8-0+)  (##fx+ (##fx* (##fxarithmetic-shift-right orig-bytes 7) 34) (##fxand orig-bytes 127)))
      ((##fx= cid +kv-codec-mxfp4+) (##fx+ (##fx* (##fxarithmetic-shift-right orig-bytes 7) 17) (##fxand orig-bytes 127)))
      ((##fx= cid +kv-codec-ptq1+)
       (let* ((n512 (##fxarithmetic-shift-right orig-bytes 9)) (r512 (##fxand orig-bytes 511)))
         (##fx+ (##fx* n512 28) (##fx+ (##fx* (##fxarithmetic-shift-right r512 7) 17) (##fxand r512 127)))))
      (else -1))))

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

(defrules %zero-fill! ()
  ((_ dst start end)
   (let ((e end)) (let lp ((d start)) (when (##fx< d e) (##u8vector-set! dst d 0) (lp (##fx+ d 1)))))))

(defrules %hi15-at ()
  ((_ src p)
   (##fxior (##fxarithmetic-shift-left (##fxand (##u8vector-ref src (##fx+ p 3)) #x7F) 8)
            (##u8vector-ref src (##fx+ p 2)))))

(defrules %scan-raw-hi15 ()
  ((_ src soff end)
   (let lp ((p soff) (m 0))
     (if (##fx>= p end) m
       (let* ((h0 (%hi15-at src p))            (m (if (##fx> h0 m) h0 m))
              (h1 (%hi15-at src (##fx+ p 4)))  (m (if (##fx> h1 m) h1 m))
              (h2 (%hi15-at src (##fx+ p 8)))  (m (if (##fx> h2 m) h2 m))
              (h3 (%hi15-at src (##fx+ p 12))) (m (if (##fx> h3 m) h3 m)))
         (lp (##fx+ p 16) m))))))

(defrules %scan-fin-hi15 ()
  ((_ src soff end)
   (let lp ((p soff) (m 0))
     (if (##fx>= p end) m
       (let ((h (%hi15-at src p))) (lp (##fx+ p 4) (if (and (##fx< h #x7F80) (##fx> h m)) h m)))))))

(defrules %scan-max-mag ()
  ((_ src soff n-elems)
   (let ((end (##fx+ soff (##fxarithmetic-shift-left n-elems 2))))
     (let lp ((p soff) (m 0))
       (if (##fx>= p end) m
         (let* ((a (##fxand (%ref-u32 src p) #x7FFFFFFF))            (m (if (and (##fx< a #x7F800000) (##fx> a m)) a m))
                (b (##fxand (%ref-u32 src (##fx+ p 4)) #x7FFFFFFF))  (m (if (and (##fx< b #x7F800000) (##fx> b m)) b m))
                (c (##fxand (%ref-u32 src (##fx+ p 8)) #x7FFFFFFF))  (m (if (and (##fx< c #x7F800000) (##fx> c m)) c m))
                (d (##fxand (%ref-u32 src (##fx+ p 12)) #x7FFFFFFF)) (m (if (and (##fx< d #x7F800000) (##fx> d m)) d m)))
           (lp (##fx+ p 16) m)))))))

(def (%f32-bits->f16-pos (bits : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (let ((mag (##fxand bits #x7FFFFFFF)))
      (if (or (##fx= mag 0) (##fx>= mag #x7F800000)) 0
        (let* ((e32 (##fxarithmetic-shift-right mag 23)) (m32 (##fxand mag #x7FFFFF)) (e16 (##fx- e32 112)))
          (cond
            ((##fx<= e16 0)
             (let ((sh (##fx- 1 e16)))
               (if (##fx> sh 10) 0 (##fxarithmetic-shift-right (##fxior #x400 (##fxarithmetic-shift-right m32 13)) sh))))
            ((##fx>= e16 31) #x7BFF)
            (else
             (let ((m16 (##fxarithmetic-shift-right (##fx+ m32 #x1000) 13)))
               (if (##fx>= m16 #x400)
                 (let ((ne (##fx+ e16 1))) (if (##fx>= ne 31) #x7BFF (##fxarithmetic-shift-left ne 10)))
                 (##fxior (##fxarithmetic-shift-left e16 10) m16))))))))))

(def (%f16->f32-bits (h : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (let* ((s (##fxarithmetic-shift-left (##fxand (##fxarithmetic-shift-right h 15) 1) 31))
           (e16 (##fxand (##fxarithmetic-shift-right h 10) 31)) (m16 (##fxand h #x3FF)))
      (cond
        ((##fx= e16 0)
         (if (##fx= m16 0) s
           (let* ((sh (##fx- 10 (##fx- (##fxlength m16) 1)))
                  (m32 (##fxand (##fxarithmetic-shift-left m16 (##fx+ sh 13)) #x7FFFFF)))
             (##fxior s (##fxarithmetic-shift-left (##fx- 113 sh) 23) m32))))
        ((##fx= e16 31) (##fxior s #x7F800000 (##fxarithmetic-shift-left m16 13)))
        (else (##fxior s (##fxarithmetic-shift-left (##fx+ e16 112) 23) (##fxarithmetic-shift-left m16 13)))))))

(def (%fixed->f32-bits (sign-bit : :fixnum) (val : :fixnum) (exp-at-bit23 : :fixnum)) => :fixnum
  (let () (declare (not safe))
    (if (##fx<= val 0) sign-bit
      (let* ((msb (##fx- (##fxlength val) 1)) (e32 (##fx+ exp-at-bit23 (##fx- msb 23))))
        (cond ((##fx<= e32 0) sign-bit) ((##fx>= e32 255) (##fxior sign-bit #x7F7FFFFF))
              (else (##fxior sign-bit (##fxarithmetic-shift-left e32 23)
                      (if (##fx>= msb 23) (##fxand (##fxarithmetic-shift-right val (##fx- msb 23)) #x7FFFFF)
                        (##fxand (##fxarithmetic-shift-left val (##fx- 23 msb)) #x7FFFFF)))))))))

;; --- Codec 1: Q8_0 (128B F32 -> 34B: u16 f16-scale + 32 x int8, 0 B/op alloc) ---
(defrules %quant-q8-elem ()
  ((_ src p e-s recip)
   (let* ((bits (%ref-u32 src p)) (mag (##fxand bits #x7FFFFFFF)))
     (if (or (##fx= mag 0) (##fx>= mag #x7F800000)) 0
       (let* ((ev (##fxarithmetic-shift-right mag 23))
              (sh (##fx- e-s (if (##fx= ev 0) 1 ev))))
         (if (##fx>= sh 2) 0
           (let* ((q0 (if (##fx<= sh -9) 127
                        (let* ((mv  (if (##fx= ev 0) (##fxand mag #x7FFFFF) (##fxior #x800000 (##fxand mag #x7FFFFF))))
                               (rsh (##fx+ 48 sh)))
                          (##fxarithmetic-shift-right
                            (##fx+ (##fx* mv recip) (##fxarithmetic-shift-left 1 (##fx- rsh 1))) rsh))))
                  (qc (if (##fx> q0 127) 127 q0)))
             (##fxand (if (##fx= (##fxand bits #x80000000) 0) qc (##fx- qc)) #xFF))))))))

(def (%encode-q8-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let ((max-mag (%scan-max-mag src soff 32)))
      (if (##fx= max-mag 0)
        (%zero-fill! dst doff (##fx+ doff 34))
        (let* ((em (##fxarithmetic-shift-right max-mag 23))
               (mm (if (##fx= em 0) (##fxand max-mag #x7FFFFF) (##fxior #x800000 (##fxand max-mag #x7FFFFF))))
               (sc-val (##fxquotient (##fx+ (##fxarithmetic-shift-left mm 8) 63) 127))
               (scale-f16 (%f32-bits->f16-pos (%fixed->f32-bits 0 sc-val (##fx- (if (##fx= em 0) 1 em) 8))))
               (eff-bits (%f16->f32-bits scale-f16))
               (e-s (##fxarithmetic-shift-right eff-bits 23)))
          (##u8vector-set! dst doff (##fxand scale-f16 #xFF))
          (##u8vector-set! dst (##fx+ doff 1) (##fxand (##fxarithmetic-shift-right scale-f16 8) #xFF))
          (if (##fx= e-s 0)
            (%zero-fill! dst (##fx+ doff 2) (##fx+ doff 34))
            ;; Single per-block reciprocal (`2^35 / m16f`, `mv * recip < 2^49` in 62-bit fixnum): 0 inner divisions!
            (let* ((m16f  (##fxior #x400 (##fxarithmetic-shift-right (##fxand eff-bits #x7FFFFF) 13)))
                   (recip (##fxquotient #x800000000 m16f)) (end (##fx+ soff 128)))
              (let lp ((p soff) (d (##fx+ doff 2)))
                (when (##fx< p end)
                  (##u8vector-set! dst d           (%quant-q8-elem src p e-s recip))
                  (##u8vector-set! dst (##fx+ d 1) (%quant-q8-elem src (##fx+ p 4) e-s recip))
                  (##u8vector-set! dst (##fx+ d 2) (%quant-q8-elem src (##fx+ p 8) e-s recip))
                  (##u8vector-set! dst (##fx+ d 3) (%quant-q8-elem src (##fx+ p 12) e-s recip))
                  (lp (##fx+ p 16) (##fx+ d 4))))))))))
  (void))

;; Proven bit-exact Q8_0 decode primitive for all finite non-zero F16 scales (`es in [103..142]`).
(defrules %put-q8-elem! ()
  ((_ dst d raw-expr es m16f msbt nmagt)
   (let ((raw raw-expr))
     (if (##fx= raw 0)
       (%put-u32! dst d 0)
       (let* ((p   (##fx* (##u8vector-ref nmagt raw) m16f))
              (sgn (##fxarithmetic-shift-left (##fxand raw #x80) 24))
              (e0  (##fx+ es (##u8vector-ref msbt raw))))
         (%put-u32! dst d
           (if (##fx>= p #x40000)
             (##fxior sgn (##fxarithmetic-shift-left (##fx+ e0 1) 23) (##fxarithmetic-shift-left (##fxand p #x3FFFF) 5))
             (##fxior sgn (##fxarithmetic-shift-left e0 23) (##fxarithmetic-shift-left (##fxand p #x1FFFF) 6)))))))))

(def (%decode-q8-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((sbits (%f16->f32-bits (##fxior (##u8vector-ref src soff) (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ soff 1)) 8))))
           (es (##fxand (##fxarithmetic-shift-right sbits 23) #xFF)) (send (##fx+ soff 34)))
      (cond
        ((##fx= es 0) (%zero-fill! dst doff (##fx+ doff 128)))
        ((##fx< es 247)
         (let ((m16f (##fxior #x400 (##fxarithmetic-shift-right (##fxand sbits #x7FFFFF) 13))) (msbt %skc-q8-msb) (nmagt %skc-q8-nmag))
           (let lp ((s (##fx+ soff 2)) (d doff))
             (when (##fx< s send)
               (%put-q8-elem! dst d           (##u8vector-ref src s) es m16f msbt nmagt)
               (%put-q8-elem! dst (##fx+ d 4) (##u8vector-ref src (##fx+ s 1)) es m16f msbt nmagt)
               (lp (##fx+ s 2) (##fx+ d 8))))))
        (else
         (let ((ms (##fxior #x800000 (##fxand sbits #x7FFFFF))))
           (let lp ((s (##fx+ soff 2)) (d doff))
             (when (##fx< s send)
               (let* ((raw (##u8vector-ref src s)) (neg? (##fx>= raw 128)))
                 (%put-u32! dst d (if (##fx= raw 0) 0 (%fixed->f32-bits (if neg? #x80000000 0) (##fx* (if neg? (##fx- 256 raw) raw) ms) es))))
               (lp (##fx+ s 1) (##fx+ d 4)))))))))
  (void))

;; --- Codec 2: OCP MXFP4 E2M1 (128B F32 -> 17B: u8 ue8m0-exp + 16B nibbles, 0 B/op alloc) ---
(defrules %quant-e2m1-at ()
  ((_ src p eb eb-off)
   (let* ((b3 (##u8vector-ref src (##fx+ p 3)))
          (hi15 (##fxior (##fxarithmetic-shift-left (##fxand b3 #x7F) 8) (##u8vector-ref src (##fx+ p 2)))))
     (cond
       ((##fx>= hi15 #x7F80) 0)
       ((##fx= hi15 0)
        (if (or (##fx>= eb 3) (and (##fx= (##u8vector-ref src p) 0) (##fx= (##u8vector-ref src (##fx+ p 1)) 0)))
          0 (if (##fx>= b3 128) 9 1)))
       (else
        (let* ((idx (##fx- (##fxarithmetic-shift-right hi15 5) eb-off))
               (nmag (if (##fx< idx 0) 0 (if (##fx> idx 17) 7 (##u8vector-ref %skc-e2m1-qlut idx)))))
          (##fxior nmag (##fxarithmetic-shift-right (##fxand b3 #x80) 4))))))))

;; Proven finite fast-path quantizer (`max-raw < #x7F80` & `eb >= 3` => `idx <= 17`, 0 upper-bound/sign branches).
(defrules %quant-e2m1-fast-at ()
  ((_ src p eb-off)
   (let* ((b3 (##u8vector-ref src (##fx+ p 3)))
          (hi15 (##fxior (##fxarithmetic-shift-left (##fxand b3 #x7F) 8) (##u8vector-ref src (##fx+ p 2))))
          (idx (##fx- (##fxarithmetic-shift-right hi15 5) eb-off)))
     (if (##fx>= idx 0)
       (##fxior (##u8vector-ref %skc-e2m1-qlut idx) (##fxarithmetic-shift-right (##fxand b3 #x80) 4))
       (if (##fx= hi15 0) 0 (##fxarithmetic-shift-right (##fxand b3 #x80) 4))))))

(def (%encode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((end (##fx+ soff 128)) (raw-max (%scan-raw-hi15 src soff end)) (has-spec? (##fx>= raw-max #x7F80))
           (max-hi15 (if (not has-spec?) raw-max (%scan-fin-hi15 src soff end)))
           (eb (if (##fx= max-hi15 0)
                 (let slp ((p soff))
                   (cond ((##fx>= p end) 0)
                         ((and (##fx< (%hi15-at src p) #x7F80)
                               (or (not (##fx= (##u8vector-ref src p) 0)) (not (##fx= (##u8vector-ref src (##fx+ p 1)) 0)))) 1)
                         (else (slp (##fx+ p 4)))))
                 (let* ((em (##fxarithmetic-shift-right max-hi15 7))
                        (e0 (if (not (##fx= (##fxand max-hi15 #x40) 0)) (##fx- em 1) (##fx- em 2))))
                   (if (##fx< e0 1) 1 (if (##fx> e0 254) 254 e0))))))
      (##u8vector-set! dst doff eb)
      (cond
        ((##fx= eb 0) (%zero-fill! dst (##fx+ doff 1) (##fx+ doff 17)))
        ((and (not has-spec?) (##fx>= eb 3))
         (let ((eb-off (##fx- (##fxarithmetic-shift-left eb 2) 8)))
           (let lp ((p soff) (d (##fx+ doff 1)))
             (when (##fx< p end)
               (let ((n0 (%quant-e2m1-fast-at src p eb-off)) (n1 (%quant-e2m1-fast-at src (##fx+ p 4) eb-off))
                     (n2 (%quant-e2m1-fast-at src (##fx+ p 8) eb-off)) (n3 (%quant-e2m1-fast-at src (##fx+ p 12) eb-off)))
                 (##u8vector-set! dst d (##fxior n0 (##fxarithmetic-shift-left n1 4)))
                 (##u8vector-set! dst (##fx+ d 1) (##fxior n2 (##fxarithmetic-shift-left n3 4))))
               (lp (##fx+ p 16) (##fx+ d 2))))))
        (else
         (let ((eb-off (##fx- (##fxarithmetic-shift-left eb 2) 8)))
           (let lp ((p soff) (d (##fx+ doff 1)))
             (when (##fx< p end)
               (let ((n0 (%quant-e2m1-at src p eb eb-off)) (n1 (%quant-e2m1-at src (##fx+ p 4) eb eb-off)))
                 (##u8vector-set! dst d (##fxior n0 (##fxarithmetic-shift-left n1 4))))
               (lp (##fx+ p 8) (##fx+ d 1)))))))))
  (void))

;; Branchless 2x-unrolled 8 KiB L1d LUT decoder (bit-exact across all 4096 `(eb, nib)` pairs).
(defrules %put-e2m1-lut! ()
  ((_ dst off b2t b3t idx)
   (begin (##u8vector-set! dst off 0) (##u8vector-set! dst (##fx+ off 1) 0)
          (##u8vector-set! dst (##fx+ off 2) (##u8vector-ref b2t idx))
          (##u8vector-set! dst (##fx+ off 3) (##u8vector-ref b3t idx)))))

(def (%decode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let ((base (##fxarithmetic-shift-left (##u8vector-ref src soff) 4))
          (b2t %skc-e2m1-dec-b2) (b3t %skc-e2m1-dec-b3) (send (##fx+ soff 17)))
      (let lp ((s (##fx+ soff 1)) (d doff))
        (when (##fx< s send)
          (let ((b0 (##u8vector-ref src s)) (b1 (##u8vector-ref src (##fx+ s 1))))
            (%put-e2m1-lut! dst d           b2t b3t (##fxior base (##fxand b0 #x0F)))
            (%put-e2m1-lut! dst (##fx+ d 4) b2t b3t (##fxior base (##fxarithmetic-shift-right b0 4)))
            (%put-e2m1-lut! dst (##fx+ d 8) b2t b3t (##fxior base (##fxand b1 #x0F)))
            (%put-e2m1-lut! dst (##fx+ d 12) b2t b3t (##fxior base (##fxarithmetic-shift-right b1 4))))
          (lp (##fx+ s 2) (##fx+ d 16))))))
  (void))

;; --- Codec 3: PTQ1_0 Ternary (512B F32 -> 28B: u16 f16-scale + 26B base-3 5-trit/B, 0 B/op) ---
(defrules %ptq1-trit-at ()
  ((_ src p thr-hi15 thr-lo16)
   (let* ((b3 (##u8vector-ref src (##fx+ p 3)))
          (hi15 (##fxior (##fxarithmetic-shift-left (##fxand b3 #x7F) 8) (##u8vector-ref src (##fx+ p 2)))))
     (cond
       ((##fx> hi15 thr-hi15) (if (##fx< hi15 #x7F80) (if (##fx= (##fxand b3 #x80) 0) 2 0) 1))
       ((and (##fx= hi15 thr-hi15)
             (##fx> (##fxior (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ p 1)) 8) (##u8vector-ref src p)) thr-lo16))
        (if (##fx= (##fxand b3 #x80) 0) 2 0))
       (else 1)))))

(defrules %ptq1-acc-hi15 ()
  ((_ s h-expr e-ref)
   (let ((h h-expr))
     (if (or (##fx= h 0) (##fx>= h #x7F80)) s
       (let* ((ev (##fxarithmetic-shift-right h 7)) (sh (##fx- e-ref (if (##fx= ev 0) 1 ev))))
         (if (##fx>= sh 8) s (##fx+ s (##fxarithmetic-shift-right (if (##fx= ev 0) (##fxand h #x7F) (##fxior #x80 (##fxand h #x7F))) sh))))))))

(def (%encode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((end (##fx+ soff 512)) (raw-max (%scan-raw-hi15 src soff end))
           (max-hi15 (if (##fx< raw-max #x7F80) raw-max (%scan-fin-hi15 src soff end))))
      (if (##fx= max-hi15 0)
        (begin (##u8vector-set! dst doff 0) (##u8vector-set! dst (##fx+ doff 1) 0)
               (let ((dend (##fx+ doff 28))) (let lp ((d (##fx+ doff 2))) (when (##fx< d dend) (##u8vector-set! dst d 121) (lp (##fx+ d 1))))))
        (let* ((em (##fxarithmetic-shift-right max-hi15 7)) (e-ref (if (##fx= em 0) 1 em))
               (sum15
                 (let lp ((p soff) (s 0))
                   (if (##fx>= p end) s
                     (let* ((s (%ptq1-acc-hi15 s (%hi15-at src p) e-ref))
                            (s (%ptq1-acc-hi15 s (%hi15-at src (##fx+ p 4)) e-ref))
                            (s (%ptq1-acc-hi15 s (%hi15-at src (##fx+ p 8)) e-ref))
                            (s (%ptq1-acc-hi15 s (%hi15-at src (##fx+ p 12)) e-ref)))
                       (lp (##fx+ p 16) s)))))
               (scale-f16 (%f32-bits->f16-pos (%fixed->f32-bits 0 sum15 (##fx+ e-ref 9))))
               (eff-bits (%f16->f32-bits scale-f16))
               (thr-mag (if (##fx<= (##fxarithmetic-shift-right eff-bits 23) 1) 0 (##fx- eff-bits #x800000)))
               (thr-hi15 (##fxarithmetic-shift-right thr-mag 16)) (thr-lo16 (##fxand thr-mag #xFFFF))
               (end25 (##fx+ soff 500)))
          (##u8vector-set! dst doff (##fxand scale-f16 #xFF))
          (##u8vector-set! dst (##fx+ doff 1) (##fxand (##fxarithmetic-shift-right scale-f16 8) #xFF))
          (let lp ((p soff) (d (##fx+ doff 2)))
            (when (##fx< p end25)
              (let* ((t0 (%ptq1-trit-at src p thr-hi15 thr-lo16)) (t1 (%ptq1-trit-at src (##fx+ p 4) thr-hi15 thr-lo16))
                     (t2 (%ptq1-trit-at src (##fx+ p 8) thr-hi15 thr-lo16)) (t3 (%ptq1-trit-at src (##fx+ p 12) thr-hi15 thr-lo16))
                     (t4 (%ptq1-trit-at src (##fx+ p 16) thr-hi15 thr-lo16)))
                (##u8vector-set! dst d (##fx+ t0 (##fx* 3 (##fx+ t1 (##fx* 3 (##fx+ t2 (##fx* 3 (##fx+ t3 (##fx* 3 t4))))))))))
              (lp (##fx+ p 20) (##fx+ d 1))))
          (let ((t0 (%ptq1-trit-at src end25 thr-hi15 thr-lo16))
                (t1 (%ptq1-trit-at src (##fx+ end25 4) thr-hi15 thr-lo16))
                (t2 (%ptq1-trit-at src (##fx+ end25 8) thr-hi15 thr-lo16)))
            (##u8vector-set! dst (##fx+ doff 27) (##fx+ t0 (##fx* 3 (##fx+ t1 (##fx* 3 (##fx+ t2 12)))))))))))
  (void))

(defrules %put-ptq1-trit! ()
  ((_ dst d trit p1 p2 p3 n3)
   (begin (##u8vector-set! dst d 0)
          (cond ((##fx= trit 2) (##u8vector-set! dst (##fx+ d 1) p1) (##u8vector-set! dst (##fx+ d 2) p2) (##u8vector-set! dst (##fx+ d 3) p3))
                ((##fx= trit 0) (##u8vector-set! dst (##fx+ d 1) p1) (##u8vector-set! dst (##fx+ d 2) p2) (##u8vector-set! dst (##fx+ d 3) n3))
                (else (##u8vector-set! dst (##fx+ d 1) 0) (##u8vector-set! dst (##fx+ d 2) 0) (##u8vector-set! dst (##fx+ d 3) 0))))))

;; Division-free unrolled 5-trit unpacker (`(rem * 171) >> 9 == rem / 3` exact for `0..255`).
(def (%decode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let () (declare (not safe))
    (let* ((pos-b (%f16->f32-bits (##fxior (##u8vector-ref src soff) (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ soff 1)) 8))))
           (p1 (##fxand (##fxarithmetic-shift-right pos-b 8) #xFF)) (p2 (##fxand (##fxarithmetic-shift-right pos-b 16) #xFF))
           (p3 (##fxand (##fxarithmetic-shift-right pos-b 24) #xFF)) (n3 (##fxior p3 #x80)) (send (##fx+ soff 27)))
      (let lp ((s (##fx+ soff 2)) (d doff))
        (when (##fx< s send)
          (let* ((r0 (##u8vector-ref src s)) (r1 (##fxarithmetic-shift-right (##fx* r0 171) 9))
                 (r2 (##fxarithmetic-shift-right (##fx* r1 171) 9)) (r3 (##fxarithmetic-shift-right (##fx* r2 171) 9))
                 (r4 (##fxarithmetic-shift-right (##fx* r3 171) 9)))
            (%put-ptq1-trit! dst d (##fx- r0 (##fx* r1 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 4) (##fx- r1 (##fx* r2 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 8) (##fx- r2 (##fx* r3 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 12) (##fx- r3 (##fx* r4 3)) p1 p2 p3 n3)
            (%put-ptq1-trit! dst (##fx+ d 16) r4 p1 p2 p3 n3))
          (lp (##fx+ s 1) (##fx+ d 20))))
      (let* ((r0 (##u8vector-ref src send)) (r1 (##fxarithmetic-shift-right (##fx* r0 171) 9))
             (r2 (##fxarithmetic-shift-right (##fx* r1 171) 9)) (r3 (##fxarithmetic-shift-right (##fx* r2 171) 9)) (d (##fx+ doff 500)))
        (%put-ptq1-trit! dst d (##fx- r0 (##fx* r1 3)) p1 p2 p3 n3)
        (%put-ptq1-trit! dst (##fx+ d 4) (##fx- r1 (##fx* r2 3)) p1 p2 p3 n3)
        (%put-ptq1-trit! dst (##fx+ d 8) (##fx- r2 (##fx* r3 3)) p1 p2 p3 n3))))
  (void))

(def (staging-kv-header-valid? (src : :u8vector) (soff : :fixnum) (slen : :fixnum)) => :boolean
  (if (or (fx< soff 0) (fx< slen +kv-codec-hdr-bytes+) (fx> (fx+ soff slen) (u8vector-length src))) #f
    (let () (declare (not safe))
      (let* ((magic  (%ref-u32 src soff)) (cid (##u8vector-ref src (##fx+ soff 4))) (sid (##u8vector-ref src (##fx+ soff 5)))
             (belems (##fxior (##u8vector-ref src (##fx+ soff 6)) (##fxarithmetic-shift-left (##u8vector-ref src (##fx+ soff 7)) 8)))
             (orig (%ref-u32 src (##fx+ soff 8))) (packed (%ref-u32 src (##fx+ soff 12))))
        (and (##fx= magic +kv-codec-magic+) (##fx>= cid 0) (##fx<= cid +kv-codec-ptq1+) (##fx>= sid 0) (##fx<= sid 4)
             (or (##fx>= sid 2) (##fx= cid +kv-codec-audit-0ulp+)) (##fx= belems (%codec-block-elems cid))
             (##fx= packed (%codec-packed-bytes cid orig)) (##fx<= (##fx+ +kv-codec-hdr-bytes+ packed) slen))))))

(defrules %run-128b-blocks! ()
  ((_ fn src soff dst doff nbytes sstep dstep tail-src-off tail-dst-off)
   (let ((nblk (##fxarithmetic-shift-right nbytes 7)) (tail (##fxand nbytes 127)))
     (let lp ((b 0) (sp soff) (dp doff))
       (when (##fx< b nblk) (fn src sp dst dp) (lp (##fx+ b 1) (##fx+ sp sstep) (##fx+ dp dstep))))
     (when (##fx> tail 0)
       (##subu8vector-move! src (##fx+ soff (##fx* nblk tail-src-off)) (##fx+ soff (##fx+ (##fx* nblk tail-src-off) tail))
                            dst (##fx+ doff (##fx* nblk tail-dst-off)))))))

;; Zero-allocation encode directly into `dst` at `doff`. Returns total bytes written or `-1`.
(def (staging-kv-encode-into!
       (stratum : :symbol) (src : :u8vector) (soff : :fixnum) (orig-bytes : :fixnum)
       (dst : :u8vector) (doff : :fixnum)) => :fixnum
  (let* ((sid (staging-kv-stratum->id stratum)) (cid (staging-kv-codec-for-stratum stratum))
         (packed (%codec-packed-bytes cid orig-bytes)) (total (if (fx< packed 0) -1 (fx+ +kv-codec-hdr-bytes+ packed))))
    (if (or (fx< sid 0) (fx< total 0) (fx< soff 0) (fx< doff 0)
            (fx> (fx+ soff orig-bytes) (u8vector-length src)) (fx> (fx+ doff total) (u8vector-length dst)))
      -1
      (let () (declare (not safe))
        (let ((belems (%codec-block-elems cid)) (pbase (##fx+ doff +kv-codec-hdr-bytes+)))
          (%put-u32! dst doff +kv-codec-magic+)
          (##u8vector-set! dst (##fx+ doff 4) cid) (##u8vector-set! dst (##fx+ doff 5) sid)
          (##u8vector-set! dst (##fx+ doff 6) (##fxand belems #xFF))
          (##u8vector-set! dst (##fx+ doff 7) (##fxand (##fxarithmetic-shift-right belems 8) #xFF))
          (%put-u32! dst (##fx+ doff 8) orig-bytes) (%put-u32! dst (##fx+ doff 12) packed)
          (cond
            ((##fx= cid +kv-codec-audit-0ulp+) (##subu8vector-move! src soff (##fx+ soff orig-bytes) dst pbase))
            ((##fx= cid +kv-codec-q8-0+)  (%run-128b-blocks! %encode-q8-block! src soff dst pbase orig-bytes 128 34 128 34))
            ((##fx= cid +kv-codec-mxfp4+) (%run-128b-blocks! %encode-mxfp4-block! src soff dst pbase orig-bytes 128 17 128 17))
            ((##fx= cid +kv-codec-ptq1+)
             (let* ((n512 (##fxarithmetic-shift-right orig-bytes 9)) (r512 (##fxand orig-bytes 511))
                    (s128 (##fx+ soff (##fxarithmetic-shift-left n512 9))) (p128 (##fx+ pbase (##fx* n512 28))))
               (let lp ((b 0) (sp soff) (dp pbase))
                 (when (##fx< b n512) (%encode-ptq1-block! src sp dst dp) (lp (##fx+ b 1) (##fx+ sp 512) (##fx+ dp 28))))
               (%run-128b-blocks! %encode-mxfp4-block! src s128 dst p128 r512 128 17 128 17)))))
        total))))

;; Fast decode for frames whose `KVC1` header was already verified by `staging-kv-header-valid?`.
(def (staging-kv-decode-prevalidated-into! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum))
  (let () (declare (not safe))
    (let* ((cid (##u8vector-ref src (##fx+ soff 4))) (sid (##u8vector-ref src (##fx+ soff 5)))
           (orig (%ref-u32 src (##fx+ soff 8))) (pbase (##fx+ soff +kv-codec-hdr-bytes+)))
      (if (or (##fx< doff 0) (##fx> (##fx+ doff orig) (##u8vector-length dst))) (values -1 'reject -1)
        (begin
          (cond
            ((##fx= cid +kv-codec-audit-0ulp+) (##subu8vector-move! src pbase (##fx+ pbase orig) dst doff))
            ((##fx= cid +kv-codec-q8-0+)  (%run-128b-blocks! %decode-q8-block! src pbase dst doff orig 34 128 34 128))
            ((##fx= cid +kv-codec-mxfp4+) (%run-128b-blocks! %decode-mxfp4-block! src pbase dst doff orig 17 128 17 128))
            ((##fx= cid +kv-codec-ptq1+)
             (let* ((n512 (##fxarithmetic-shift-right orig 9)) (r512 (##fxand orig 511))
                    (p128 (##fx+ pbase (##fx* n512 28))) (d128 (##fx+ doff (##fxarithmetic-shift-left n512 9))))
               (let lp ((b 0) (sp pbase) (dp doff))
                 (when (##fx< b n512) (%decode-ptq1-block! src sp dst dp) (lp (##fx+ b 1) (##fx+ sp 28) (##fx+ dp 512))))
               (%run-128b-blocks! %decode-mxfp4-block! src p128 dst d128 r512 17 128 17 128))))
          (values orig (staging-kv-id->stratum sid) cid))))))

(def (staging-kv-decode-into! (src : :u8vector) (soff : :fixnum) (slen : :fixnum) (dst : :u8vector) (doff : :fixnum))
  (if (or (not (staging-kv-header-valid? src soff slen)) (fx< doff 0)) (values -1 'reject -1)
    (staging-kv-decode-prevalidated-into! src soff dst doff)))

(.def (StagingKvCodec. self [AlgorithmEngineBase.])
  engine-id: 'staging-kv-codec role: 'zero-alloc-shannon-kv-capsule-codec
  header-bytes: +kv-codec-hdr-bytes+ codec-for-stratum: staging-kv-codec-for-stratum
  encoded-size: staging-kv-encoded-size header-valid?: staging-kv-header-valid?
  encode-into!: staging-kv-encode-into! decode-into!: staging-kv-decode-into!)
