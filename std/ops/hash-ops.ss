;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Performance Zero-FFI Hash, Checksum & PRNG Primitives
;;; (`std/ops/hash-ops.ss`, ADR-0187 Wave-8).
;;;
;;; Single source of truth eliminating duplicate SplitMix64, Murmur3 fmix64,
;;; FNV-1a 64, and Castagnoli CRC32C implementations scattered across `std/`,
;;; `runtime/`, `compiler/`, and `server/`. ZERO C FFI dependencies.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256
                 host-crypto-blake2s256
                 host-crypto-blake2b512)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-entropy-bytes)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.))

(export sha256
        blake2s256
        blake2b512
        random-bytes
        +u64-mask+
        +u32-mask+
        +fnv64-offset+
        +fnv64-prime+
        +sm64-gamma+
        splitmix64-mix
        splitmix64-step
        splitmix64-uniform-open01
        fmix64
        fnv64-mix-u8
        fnv64-mix-u32
        fnv64-mix-u64
        fnv64-mix-le-bytes
        fnv64-mix-int-le
        fnv64-u8vector-range
        fnv64-u8vector
        fnv64-u32vector
        fnv64-f32vector-seeded
        fnv64-string
        fnv64-mix-string
        fnv64-dual-lane-128
        fnv64-int-vector
        fnv64-int-vector-salted
        fnv64-prefix-blocks-s32!
        +crc32c-table+
        crc32c-step-u8
        crc32c-subu8vector
        crc32c-u8vector
        crc32c-4lane-digest64
        HashOps.)

(def (sha256 data) (host-crypto-sha256 data))
(def (blake2s256 data) (host-crypto-blake2s256 data))
(def (blake2b512 data) (host-crypto-blake2b512 data))

(def +u64-mask+     #xFFFFFFFFFFFFFFFF)
(def +u32-mask+     #xFFFFFFFF)
(def +fnv64-offset+ #xCBF29CE484222325)
(def +fnv64-prime+  #x100000001B3)
(def +sm64-gamma+   #x9E3779B97F4A7C15)

;; ============================================================================
;; 1. SplitMix64 & Murmur3 fmix64
;; ============================================================================

(def (splitmix64-mix x)
  (let* ((a (bitwise-and (bitwise-xor x (arithmetic-shift x -30)) +u64-mask+))
         (b (bitwise-and (* a #xBF58476D1CE4E5B9) +u64-mask+))
         (c (bitwise-and (bitwise-xor b (arithmetic-shift b -27)) +u64-mask+))
         (d (bitwise-and (* c #x94D049BB133111EB) +u64-mask+)))
    (bitwise-and (bitwise-xor d (arithmetic-shift d -31)) +u64-mask+)))

(def (splitmix64-step state)
  (let ((next (bitwise-and (+ state +sm64-gamma+) +u64-mask+)))
    (values (splitmix64-mix next) next)))

;; Uniform double strictly in (0, 1) using top 53 bits of SplitMix64.
(def (splitmix64-uniform-open01 state)
  (let-values (((r next) (splitmix64-step state)))
    (let* ((top53 (arithmetic-shift r -11))
           (u (/ (+ (exact->inexact top53) 0.5) 9007199254740992.0)))
      (values u next))))

(def (fmix64 h)
  (let* ((h (bitwise-and (bitwise-xor h (arithmetic-shift h -33)) +u64-mask+))
         (h (bitwise-and (* h #xFF51AFD7ED558CCD) +u64-mask+))
         (h (bitwise-and (bitwise-xor h (arithmetic-shift h -33)) +u64-mask+))
         (h (bitwise-and (* h #xC4CEB9FE1A85EC53) +u64-mask+)))
    (bitwise-and (bitwise-xor h (arithmetic-shift h -33)) +u64-mask+)))

;; ============================================================================
;; 2. Canonical FNV-1a 64-bit
;; ============================================================================

(def (fnv64-mix-u8 h (b : :fixnum))
  (bitwise-and (* (bitwise-xor h (fxand b #xFF)) +fnv64-prime+) +u64-mask+))

(def (fnv64-mix-u32 h v)
  (bitwise-and (* (bitwise-xor h (bitwise-and v +u32-mask+)) +fnv64-prime+) +u64-mask+))

(def (fnv64-mix-u64 h v)
  (bitwise-and (* (bitwise-xor h (bitwise-and v +u64-mask+)) +fnv64-prime+) +u64-mask+))

(def +fnv64-prime-lo+    435)        ;; #x1B3; prime = 2^40 + 435
(def +fnv64-low24-mask+  #xFFFFFF)
(def +fnv64-canon-nan+   #x7FC00000)
;; 64-bit Gambit signed fixnums cover [-2^61, 2^61 - 1]; worst-case split-limb
;; intermediates are tlo < 2^41 and thi < 2^42 (19+ bits of headroom).
(def +fnv64-fixnum-fast?+
  (and (fixnum? #xFFFFFFFF) (fixnum? #x3FFFFFFFFFF)))

(defrules %fnv64-limb-step ()
  ((_ hi lo byte (nh nl) body ...)
   (let* ((lx (fxxor lo byte))
          (tl (fx* +fnv64-prime-lo+ lx))
          (nl (fxand tl +u32-mask+))
          (nh (fxand (fx+ (fx* +fnv64-prime-lo+ hi)
                          (fx+ (fxarithmetic-shift-left (fxand lx +fnv64-low24-mask+) 8)
                               (fxarithmetic-shift-right tl 32)))
                     +u32-mask+)))
     body ...)))

;; Byte-by-byte Little-Endian FNV-1a 64-bit integer mix (`nbytes` bytes: 2, 4, or 8).
(def (fnv64-mix-le-bytes h (v : :integer) (nbytes : :fixnum)) => :integer
  (let lp ((k 0) (cur (bitwise-and h +u64-mask+)) (x (bitwise-and v +u64-mask+)))
    (if (fx>= k nbytes) cur
      (lp (fx+ k 1) (fnv64-mix-u8 cur (bitwise-and x #xFF)) (arithmetic-shift x -8)))))

;; Byte-by-byte 8-byte Little-Endian FNV-1a 64-bit integer mix.
(def (fnv64-mix-int-le h (v : :integer)) => :integer
  (fnv64-mix-le-bytes h v 8))

(def (fnv64-int-vector (vec : :vector) (seed +fnv64-offset+) (mask +u64-mask+))
  (let ((n (vector-length vec)))
    (let lp ((i 0) (h (bitwise-and seed mask)))
      (if (fx>= i n) h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (vector-ref vec i)) +fnv64-prime+) mask))))))

(def (fnv64-int-vector-salted (salt : :string) (vec : :vector)
                              (seed +fnv64-offset+) (mask +u64-mask+))
  (let* ((sn (string-length salt))
         (h0 (let slp ((i 0) (h (bitwise-and seed mask)))
               (if (fx< i sn)
                 (slp (fx+ i 1)
                      (bitwise-and (* (bitwise-xor h (char->integer (string-ref salt i))) +fnv64-prime+) mask))
                 (bitwise-and (* (bitwise-xor h 124) +fnv64-prime+) mask)))))
    (fnv64-int-vector vec h0 mask)))

;; Zero-bignum 2x32-bit split-limb FNV-1a 64-bit over `bv[start .. end)`.
(def (fnv64-u8vector-range (bv : :u8vector) (start : :fixnum) (end : :fixnum)
                           (seed +fnv64-offset+))
  (let ((n (u8vector-length bv)))
    (when (or (fx< start 0) (fx> end n))
      (error "fnv64-u8vector-range: range out of bounds" start end n))
    (let ((s (bitwise-and seed +u64-mask+)))
      (cond
       ((fx>= start end) s)
       (+fnv64-fixnum-fast?+
        (let ((hi0 (bitwise-and (arithmetic-shift s -32) +u32-mask+))
              (lo0 (bitwise-and s +u32-mask+)))
          (let lp ((i start) (hi hi0) (lo lo0))
            (if (fx>= i end)
              (bitwise-ior (arithmetic-shift hi 32) lo)
              (%fnv64-limb-step hi lo (u8vector-ref bv i) (nh nl)
                (lp (fx+ i 1) nh nl))))))
       (else
        (let lp ((i start) (h s))
          (if (fx>= i end)
            h
            (lp (fx+ i 1) (fnv64-mix-u8 h (u8vector-ref bv i))))))))))

(def (fnv64-u8vector (bv : :u8vector) (seed +fnv64-offset+))
  (fnv64-u8vector-range bv 0 (u8vector-length bv) seed))

(def (fnv64-u32vector (v : :u32vector) (seed +fnv64-offset+))
  (let ((n (u32vector-length v)))
    (let lp ((i 0) (h (bitwise-and seed +u64-mask+)))
      (if (fx>= i n) h
        (lp (fx+ i 1) (fnv64-mix-u32 h (u32vector-ref v i)))))))

;; Zero-bignum 2x32-bit split-limb IEEE-754 FNV-1a 64-bit with canonical NaN (`#x7FC00000`).
;; Proven bit-exact mod 2^64 (`SplitLimbFnvSealingSafety.lean`); shared across all planes.
(def (fnv64-f32vector-seeded (v : :f32vector) (seed +fnv64-offset+))
  (let ((n (f32vector-length v))
        (s (bitwise-and seed +u64-mask+)))
    (cond
     ((fx= n 0) s)
     (+fnv64-fixnum-fast?+
      (let ((hi0 (bitwise-and (arithmetic-shift s -32) +u32-mask+))
            (lo0 (bitwise-and s +u32-mask+)))
        (let lp ((i 0) (hi hi0) (lo lo0))
          (if (fx>= i n)
            (bitwise-ior (arithmetic-shift hi 32) lo)
            (let* ((x (f32vector-ref v i))
                   (w (if (flnan? x) +fnv64-canon-nan+ (##flonum->ieee754-32 x))))
              (%fnv64-limb-step hi lo (fxand w #xFF) (nh0 nl0)
                (%fnv64-limb-step nh0 nl0 (fxand (fxarithmetic-shift-right w 8) #xFF) (nh1 nl1)
                  (%fnv64-limb-step nh1 nl1 (fxand (fxarithmetic-shift-right w 16) #xFF) (nh2 nl2)
                    (%fnv64-limb-step nh2 nl2 (fxand (fxarithmetic-shift-right w 24) #xFF) (nh3 nl3)
                      (lp (fx+ i 1) nh3 nl3))))))))))
     (else
      (let lp ((i 0) (h (bitwise-and seed +u64-mask+)))
        (if (fx>= i n) h
          (let* ((x (f32vector-ref v i))
                 (w (if (flnan? x) +fnv64-canon-nan+ (##flonum->ieee754-32 x))))
            (lp (fx+ i 1) (fnv64-mix-le-bytes h w 4)))))))))

(def (fnv64-mix-string seed (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0) (h (bitwise-and seed +u64-mask+)))
      (if (fx>= i n)
        h
        (lp (fx+ i 1) (fnv64-mix-u8 h (char->integer (string-ref s i))))))))

(def (fnv64-string (s : :string) (seed +fnv64-offset+))
  (fnv64-mix-string seed s))

;; Dual-lane 128-bit FNV-1a digest over a string returning `(values lane-a lane-b)`.
(def (fnv64-dual-lane-128 (text : :string) (off-b : :integer)
                          (idx-bias : :fixnum) (idx-mul : :fixnum))
  (let ((len (string-length text)))
    (let lp ((i 0) (ha +fnv64-offset+) (hb (bitwise-and off-b +u64-mask+)))
      (if (fx>= i len)
        (values ha hb)
        (let* ((c  (char->integer (string-ref text i)))
               (na (bitwise-and (* (bitwise-xor ha c) +fnv64-prime+) +u64-mask+))
               (nb (bitwise-and (* (bitwise-xor hb (bitwise-xor c (fxand (fx* (fx+ i idx-bias) idx-mul) #xFF)))
                                   +fnv64-prime+)
                                +u64-mask+)))
          (lp (fx+ i 1) na nb))))))

;; Chained FNV-1a 64-bit prefix-block Merkle hashing over `all-toks-s32[tok-off ..]`.
;; Writes `nb = min(quotient(tok-len, tpb), blk-stride)` hashes into `out-hashes[out-off ..]`.
(def (fnv64-prefix-blocks-s32! (all-toks-s32 : :s32vector)
                               (tok-off : :fixnum)
                               (tok-len : :fixnum)
                               (tpb : :fixnum)
                               salt
                               (out-hashes : :u64vector)
                               (out-off : :fixnum)
                               (blk-stride : :fixnum)) => :fixnum
  (let* ((tcap (s32vector-length all-toks-s32))
         (ocap (u64vector-length out-hashes))
         (nb (if (or (fx<= tpb 0) (fx<= blk-stride 0) (fx<= tok-len 0)
                     (fx< tok-off 0) (fx>= tok-off tcap)
                     (fx< out-off 0) (fx>= out-off ocap))
               0
               (let ((avail-toks (fxmin tok-len (fx- tcap tok-off)))
                     (avail-out  (fxmin blk-stride (fx- ocap out-off))))
                 (fxmin (fxquotient avail-toks tpb) avail-out)))))
    (when (fx> nb 0)
      (let ((h0 (bitwise-and (bitwise-xor +fnv64-offset+ salt) +u64-mask+)))
        (let blp ((b 0) (h h0))
          (when (fx< b nb)
            (let* ((hb (bitwise-and (* (bitwise-xor h b) +fnv64-prime+) +u64-mask+))
                   (tb (fx+ tok-off (fx* b tpb)))
                   (h-end
                    (let tlp ((j 0) (cur hb))
                      (if (fx>= j tpb)
                        cur
                        (tlp (fx+ j 1)
                             (fnv64-mix-u32 cur (s32vector-ref all-toks-s32 (fx+ tb j))))))))
              (u64vector-set! out-hashes (fx+ out-off b) h-end)
              (blp (fx+ b 1) h-end))))))
    nb))

;; ============================================================================
;; 3. Reflected Castagnoli CRC32C (0x82F63B78) & 4-Lane Hardware-Parity Digest64
;; ============================================================================

(def +crc32c-table+
  (let ((tbl (make-u32vector 256 0)))
    (let lp ((i 0))
      (when (fx< i 256)
        (let bit ((k 0) (c i))
          (if (fx< k 8)
            (let ((shifted (arithmetic-shift c -1)))
              (bit (fx+ k 1)
                   (if (fx= (bitwise-and c 1) 1)
                     (bitwise-xor shifted #x82F63B78)
                     shifted)))
            (u32vector-set! tbl i c)))
        (lp (fx+ i 1))))
    tbl))

(def (crc32c-step-u8 c (b : :fixnum))
  (bitwise-xor (u32vector-ref +crc32c-table+ (fxand (bitwise-xor c b) #xFF))
               (arithmetic-shift c -8)))

(def (%crc32c-u32 c w)
  (let* ((c (crc32c-step-u8 c (bitwise-and w #xFF)))
         (c (crc32c-step-u8 c (bitwise-and (arithmetic-shift w -8) #xFF)))
         (c (crc32c-step-u8 c (bitwise-and (arithmetic-shift w -16) #xFF))))
    (crc32c-step-u8 c (bitwise-and (arithmetic-shift w -24) #xFF))))

(def (%crc32c-u64 c w)
  (%crc32c-u32 (%crc32c-u32 c (bitwise-and w +u32-mask+))
               (bitwise-and (arithmetic-shift w -32) +u32-mask+)))

(def (%crc32c-slice8 c (src : :u8vector) (off : :fixnum))
  (let lp ((k 0) (acc c))
    (if (fx< k 8)
      (lp (fx+ k 1) (crc32c-step-u8 acc (u8vector-ref src (fx+ off k))))
      acc)))

(def (crc32c-subu8vector (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :fixnum
  (let ((n (u8vector-length buf)))
    (when (or (fx< start 0) (fx> end n))
      (error "crc32c-subu8vector: range out of bounds" start end n))
    (let lp ((i start) (crc #xFFFFFFFF))
      (if (fx>= i end)
        (:- (bitwise-xor crc #xFFFFFFFF) :fixnum)
        (lp (fx+ i 1) (crc32c-step-u8 crc (u8vector-ref buf i)))))))

(def (crc32c-u8vector (buf : :u8vector) (len : :fixnum := -1)) => :fixnum
  (let ((n (if (fx< len 0) (u8vector-length buf) (fxmin len (u8vector-length buf)))))
    (crc32c-subu8vector buf 0 n)))

;; Bit-exact 4-lane Castagnoli CRC32C-64 + Murmur3 fmix64 matching ARM64/SSE4.2 HW.
(def (crc32c-4lane-digest64 (src : :u8vector) (len : :fixnum := -1))
  (let ((n (if (fx< len 0) (u8vector-length src) (fxmin len (u8vector-length src)))))
    (let lp ((i 0) (c0 #xFFFFFFFF) (c1 #xA5A55A5A) (c2 #x3C6EF372) (c3 #x510E527F))
      (if (fx<= (fx+ i 32) n)
        (lp (fx+ i 32)
            (%crc32c-slice8 c0 src i)
            (%crc32c-slice8 c1 src (fx+ i 8))
            (%crc32c-slice8 c2 src (fx+ i 16))
            (%crc32c-slice8 c3 src (fx+ i 24)))
        (let lp8 ((j i) (a0 c0))
          (if (fx<= (fx+ j 8) n)
            (lp8 (fx+ j 8) (%crc32c-slice8 a0 src j))
            (let lp1 ((k j) (b0 a0))
              (if (fx< k n)
                (lp1 (fx+ k 1) (crc32c-step-u8 b0 (u8vector-ref src k)))
                (let* ((lo (%crc32c-u32 (%crc32c-u64 b0 n) c2))
                       (hi (%crc32c-u32 (%crc32c-u64 c1 (bitwise-xor n +sm64-gamma+)) c3)))
                  (fmix64 (bitwise-ior (arithmetic-shift hi 32) lo)))))))))))

;; ============================================================================
;; 4. POO Prototype (Zero Slot Self-Shadowing)
;; ============================================================================

(def (random-bytes (len : :fixnum)) => :u8vector
  (when (fx< len 0)
    (error "random-bytes: length must be non-negative" len))
  (host-entropy-bytes len))

(def %ho-sha256 sha256)
(def %ho-blake2s256 blake2s256)
(def %ho-blake2b512 blake2b512)
(def %ho-random-bytes random-bytes)
(def %ho-splitmix64-mix splitmix64-mix)
(def %ho-splitmix64-step splitmix64-step)
(def %ho-splitmix64-u01 splitmix64-uniform-open01)
(def %ho-fmix64 fmix64)
(def %ho-fnv64-u8 fnv64-u8vector)
(def %ho-fnv64-f32 fnv64-f32vector-seeded)
(def %ho-fnv64-str fnv64-string)
(def %ho-fnv64-dual128 fnv64-dual-lane-128)
(def %ho-fnv64-prefix! fnv64-prefix-blocks-s32!)
(def %ho-crc32c-sub crc32c-subu8vector)
(def %ho-crc32c crc32c-u8vector)
(def %ho-crc32c-4lane crc32c-4lane-digest64)

(.def (HashOps. self [AlgorithmEngineBase.])
  feature-name: 'hash-ops
  implementation-name: 'zero-ffi-split-limb-hash-checksum-prng-ops
  sha256: %ho-sha256
  blake2s256: %ho-blake2s256
  blake2b512: %ho-blake2b512
  random-bytes: %ho-random-bytes
  splitmix64-mix: %ho-splitmix64-mix
  splitmix64-step: %ho-splitmix64-step
  splitmix64-uniform-open01: %ho-splitmix64-u01
  fmix64: %ho-fmix64
  fnv64-u8vector: %ho-fnv64-u8
  fnv64-f32vector-seeded: %ho-fnv64-f32
  fnv64-string: %ho-fnv64-str
  fnv64-dual-lane-128: %ho-fnv64-dual128
  fnv64-prefix-blocks-s32!: %ho-fnv64-prefix!
  crc32c-subu8vector: %ho-crc32c-sub
  crc32c-u8vector: %ho-crc32c
  crc32c-4lane-digest64: %ho-crc32c-4lane)
