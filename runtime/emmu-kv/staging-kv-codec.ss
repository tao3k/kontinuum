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
                 u8-ref-u16-le u8-ref-u32-le u8-put-u16-le! u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32))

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

;; Pre-allocated E2M1 LUT & base-3 powers (zero hot-path alloc).
(def %skc-e2m1-lut
  (f32vector 0.0 0.5 1.0 1.5 2.0 3.0 4.0 6.0
             -0.0 -0.5 -1.0 -1.5 -2.0 -3.0 -4.0 -6.0))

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

;; Zero-alloc little-endian IEEE-754 F32 load/store over `u8vector`.
(def (%u8-ref-f32-le (u : :u8vector) (off : :fixnum)) => :flonum
  (##ieee754-32->flonum (fxand (u8-ref-u32-le u off) #xFFFFFFFF)))

(def (%u8-put-f32-le! (u : :u8vector) (off : :fixnum) (x : :flonum)) => :void
  (u8-put-u32-le! u off (fxand (##flonum->ieee754-32 x) #xFFFFFFFF))
  (void))

(def (%quantize-e2m1-nibble (x : :flonum)) => :fixnum
  (let* ((neg? (fl< x 0.0))
         (ax   (if neg? (fl- x) x))
         (mag  (cond
                 ((fl< ax 0.25) 0)
                 ((fl< ax 0.75) 1)
                 ((fl< ax 1.25) 2)
                 ((fl< ax 1.75) 3)
                 ((fl< ax 2.50) 4)
                 ((fl< ax 3.50) 5)
                 ((fl< ax 5.00) 6)
                 (else          7))))
    (if neg? (fxior mag 8) mag)))

;; --- Codec 1: Q8_0 (128B F32 -> 34B: u16 f16-scale + 32 x int8) ---
(def (%encode-q8-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let ((amax (let lp ((i 0) (m 0.0))
                (if (fx>= i 32)
                  m
                  (let* ((v  (%u8-ref-f32-le src (fx+ soff (fx* i 4))))
                         (av (if (flfinite? v) (flabs v) 0.0)))
                    (lp (fx+ i 1) (if (fl> av m) av m)))))))
    (let* ((scale     (if (fl> amax 0.0) (fl/ amax 127.0) 0.0))
           (scale-f16 (f32->f16-rn scale))
           (eff-scale (f16->f32 scale-f16))
           (inv-scale (if (fl> eff-scale 0.0) (fl/ 1.0 eff-scale) 0.0)))
      (u8-put-u16-le! dst doff scale-f16)
      (let lp ((i 0))
        (when (fx< i 32)
          (let* ((v  (%u8-ref-f32-le src (fx+ soff (fx* i 4))))
                 (fv (if (flfinite? v) v 0.0))
                 (q0 (inexact->exact (flround (fl* fv inv-scale))))
                 (q  (fxmax -127 (fxmin 127 q0))))
            (u8vector-set! dst (fx+ doff (fx+ 2 i)) (fxand q #xFF)))
          (lp (fx+ i 1))))))
  (void))

(def (%decode-q8-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let ((scale (f16->f32 (u8-ref-u16-le src soff))))
    (let lp ((i 0))
      (when (fx< i 32)
        (let* ((raw (u8vector-ref src (fx+ soff (fx+ 2 i))))
               (s8  (if (fx>= raw 128) (fx- raw 256) raw)))
          (%u8-put-f32-le! dst (fx+ doff (fx* i 4)) (fl* (exact->inexact s8) scale)))
        (lp (fx+ i 1)))))
  (void))

;; --- Codec 2: OCP MXFP4 E2M1 (128B F32 -> 17B: u8 ue8m0-exp + 16B nibbles) ---
(def (%encode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let ((amax (let lp ((i 0) (m 0.0))
                (if (fx>= i 32)
                  m
                  (let* ((v  (%u8-ref-f32-le src (fx+ soff (fx* i 4))))
                         (av (if (flfinite? v) (flabs v) 0.0)))
                    (lp (fx+ i 1) (if (fl> av m) av m)))))))
    (let* ((exp-biased (if (fl<= amax 0.0)
                         0
                         (let* ((u  (##flonum->ieee754-32 (fl/ amax 6.0)))
                                (eb (fxand (fxarithmetic-shift-right u 23) #xFF)))
                           (fxmax 1 (fxmin 254 (fx+ eb 1))))))
           (inv-scale  (if (fx= exp-biased 0)
                         0.0
                         (fl/ 1.0 (##ieee754-32->flonum (fxarithmetic-shift-left exp-biased 23))))))
      (u8vector-set! dst doff exp-biased)
      (let lp ((i 0))
        (when (fx< i 16)
          (let* ((v0 (%u8-ref-f32-le src (fx+ soff (fx* (fx* i 2) 4))))
                 (v1 (%u8-ref-f32-le src (fx+ soff (fx* (fx+ (fx* i 2) 1) 4))))
                 (n0 (%quantize-e2m1-nibble (fl* (if (flfinite? v0) v0 0.0) inv-scale)))
                 (n1 (%quantize-e2m1-nibble (fl* (if (flfinite? v1) v1 0.0) inv-scale))))
            (u8vector-set! dst (fx+ doff (fx+ 1 i)) (fxior n0 (fxarithmetic-shift-left n1 4))))
          (lp (fx+ i 1))))))
  (void))

(def (%decode-mxfp4-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let* ((eb    (u8vector-ref src soff))
         (scale (if (or (fx= eb 0) (fx>= eb 255))
                  0.0
                  (##ieee754-32->flonum (fxarithmetic-shift-left eb 23)))))
    (let lp ((i 0))
      (when (fx< i 16)
        (let* ((b  (u8vector-ref src (fx+ soff (fx+ 1 i))))
               (n0 (fxand b #x0F))
               (n1 (fxand (fxarithmetic-shift-right b 4) #x0F)))
          (%u8-put-f32-le! dst (fx+ doff (fx* (fx* i 2) 4)) (fl* (f32vector-ref %skc-e2m1-lut n0) scale))
          (%u8-put-f32-le! dst (fx+ doff (fx* (fx+ (fx* i 2) 1) 4)) (fl* (f32vector-ref %skc-e2m1-lut n1) scale)))
        (lp (fx+ i 1)))))
  (void))

;; --- Codec 3: PTQ1_0 Ternary (512B F32 -> 28B: u16 f16-scale + 26B base-3 5-trit/B) ---
(def (%encode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let ((sum-abs (let lp ((i 0) (s 0.0))
                   (if (fx>= i 128)
                     s
                     (let* ((v  (%u8-ref-f32-le src (fx+ soff (fx* i 4))))
                            (av (if (flfinite? v) (flabs v) 0.0)))
                       (lp (fx+ i 1) (fl+ s av)))))))
    (let* ((scale     (fl/ sum-abs 128.0))
           (scale-f16 (f32->f16-rn scale))
           (eff-scale (f16->f32 scale-f16))
           (thr       (fl* eff-scale 0.5)))
      (u8-put-u16-le! dst doff scale-f16)
      (let lp ((bi 0))
        (when (fx< bi 26)
          (let ((packed
                  (let tlp ((k 0) (acc 0))
                    (if (fx>= k 5)
                      acc
                      (let ((idx (fx+ (fx* bi 5) k)))
                        (if (fx>= idx 128)
                          (tlp (fx+ k 1) (fx+ acc (u8vector-ref %skc-pow3 k)))
                          (let* ((v    (%u8-ref-f32-le src (fx+ soff (fx* idx 4))))
                                 (fv   (if (flfinite? v) v 0.0))
                                 (trit (cond ((fl> fv thr) 2)
                                             ((fl< fv (fl- thr)) 0)
                                             (else 1))))
                            (tlp (fx+ k 1) (fx+ acc (fx* trit (u8vector-ref %skc-pow3 k)))))))))))
            (u8vector-set! dst (fx+ doff (fx+ 2 bi)) packed))
          (lp (fx+ bi 1))))))
  (void))

(def (%decode-ptq1-block! (src : :u8vector) (soff : :fixnum) (dst : :u8vector) (doff : :fixnum)) => :void
  (let ((scale (f16->f32 (u8-ref-u16-le src soff))))
    (let lp ((bi 0))
      (when (fx< bi 26)
        (let ((v0 (u8vector-ref src (fx+ soff (fx+ 2 bi)))))
          (let tlp ((k 0) (rem v0))
            (when (fx< k 5)
              (let ((idx (fx+ (fx* bi 5) k)))
                (when (fx< idx 128)
                  (let* ((trit (fx- (fxmodulo rem 3) 1))
                         (val  (fl* (exact->inexact trit) scale)))
                    (%u8-put-f32-le! dst (fx+ doff (fx* idx 4)) val))))
              (tlp (fx+ k 1) (fxquotient rem 3)))))
        (lp (fx+ bi 1)))))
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
             (let ((nblk (fxquotient orig-bytes 128))
                   (tail (fxmodulo orig-bytes 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%encode-q8-block! src (fx+ soff (fx* b 128)) dst (fx+ pbase (fx* b 34)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ soff (fx* nblk 128)) (fx+ soff orig-bytes)
                                    dst (fx+ pbase (fx* nblk 34))))))
            ((fx= cid +kv-codec-mxfp4+)
             (let ((nblk (fxquotient orig-bytes 128))
                   (tail (fxmodulo orig-bytes 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%encode-mxfp4-block! src (fx+ soff (fx* b 128)) dst (fx+ pbase (fx* b 17)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ soff (fx* nblk 128)) (fx+ soff orig-bytes)
                                    dst (fx+ pbase (fx* nblk 17))))))
            ((fx= cid +kv-codec-ptq1+)
             (let* ((nblk512 (fxquotient orig-bytes 512))
                    (rem512  (fxmodulo orig-bytes 512))
                    (nblk128 (fxquotient rem512 128))
                    (tail    (fxmodulo rem512 128))
                    (s128    (fx+ soff (fx* nblk512 512)))
                    (p128    (fx+ pbase (fx* nblk512 28))))
               (let lp ((b 0))
                 (when (fx< b nblk512)
                   (%encode-ptq1-block! src (fx+ soff (fx* b 512)) dst (fx+ pbase (fx* b 28)))
                   (lp (fx+ b 1))))
               (let lp2 ((b 0))
                 (when (fx< b nblk128)
                   (%encode-mxfp4-block! src (fx+ s128 (fx* b 128)) dst (fx+ p128 (fx* b 17)))
                   (lp2 (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ s128 (fx* nblk128 128)) (fx+ soff orig-bytes)
                                    dst (fx+ p128 (fx* nblk128 17))))))))
        total))))

;; Zero-allocation fail-closed decode directly into Plane-A `dst` at `doff`.
;; Returns `(values orig-bytes stratum codec-id)` or `(values -1 'reject -1)`.
(def (staging-kv-decode-into!
       (src : :u8vector) (soff : :fixnum) (slen : :fixnum)
       (dst : :u8vector) (doff : :fixnum))
  (if (or (not (staging-kv-header-valid? src soff slen))
          (fx< doff 0))
    (values -1 'reject -1)
    (let* ((cid   (u8vector-ref src (fx+ soff 4)))
           (sid   (u8vector-ref src (fx+ soff 5)))
           (orig  (:- (u8-ref-u32-le src (fx+ soff 8)) :fixnum))
           (pbase (fx+ soff +kv-codec-hdr-bytes+)))
      (if (fx> (fx+ doff orig) (u8vector-length dst))
        (values -1 'reject -1)
        (begin
          (cond
            ((fx= cid +kv-codec-audit-0ulp+)
             (subu8vector-move! src pbase (fx+ pbase orig) dst doff))
            ((fx= cid +kv-codec-q8-0+)
             (let ((nblk (fxquotient orig 128))
                   (tail (fxmodulo orig 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%decode-q8-block! src (fx+ pbase (fx* b 34)) dst (fx+ doff (fx* b 128)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ pbase (fx* nblk 34)) (fx+ pbase (fx+ (fx* nblk 34) tail))
                                    dst (fx+ doff (fx* nblk 128))))))
            ((fx= cid +kv-codec-mxfp4+)
             (let ((nblk (fxquotient orig 128))
                   (tail (fxmodulo orig 128)))
               (let lp ((b 0))
                 (when (fx< b nblk)
                   (%decode-mxfp4-block! src (fx+ pbase (fx* b 17)) dst (fx+ doff (fx* b 128)))
                   (lp (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ pbase (fx* nblk 17)) (fx+ pbase (fx+ (fx* nblk 17) tail))
                                    dst (fx+ doff (fx* nblk 128))))))
            ((fx= cid +kv-codec-ptq1+)
             (let* ((nblk512 (fxquotient orig 512))
                    (rem512  (fxmodulo orig 512))
                    (nblk128 (fxquotient rem512 128))
                    (tail    (fxmodulo rem512 128))
                    (p128    (fx+ pbase (fx* nblk512 28)))
                    (d128    (fx+ doff (fx* nblk512 512))))
               (let lp ((b 0))
                 (when (fx< b nblk512)
                   (%decode-ptq1-block! src (fx+ pbase (fx* b 28)) dst (fx+ doff (fx* b 512)))
                   (lp (fx+ b 1))))
               (let lp2 ((b 0))
                 (when (fx< b nblk128)
                   (%decode-mxfp4-block! src (fx+ p128 (fx* b 17)) dst (fx+ d128 (fx* b 128)))
                   (lp2 (fx+ b 1))))
               (when (fx> tail 0)
                 (subu8vector-move! src (fx+ p128 (fx* nblk128 17)) (fx+ p128 (fx+ (fx* nblk128 17) tail))
                                    dst (fx+ d128 (fx* nblk128 128)))))))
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
