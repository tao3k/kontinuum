;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Zero-FFI Non-Cryptographic Hash, Checksum & PRNG Primitives
;;; (`std/ops/noncrypto-hash-ops.ss`).
;;;
;;; Decoupled from cryptographic/ensemble/HTTP capability modules so binary
;;; wire codecs (`binary-cursor-ops`) and cold-boot entrypoints incur ZERO
;;; OpenSSL/mTLS/SQLite/HTTP `.o1` fan-out. Re-exported by `std/ops/hash-ops.ss`.

(declare (block) (standard-bindings) (extended-bindings))

(export +u64-mask+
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
        fnv64-slice-range-valid?
        fnv64-u8vector-range-limbs
        fnv64-u8vector-range
        fnv64-u8vector-striped4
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
        crc32c-4lane-digest64)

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

;; 64-bit Gambit signed fixnums cover [-2^60, 2^60 - 1]; worst-case split-limb
;; intermediates are tlo < 2^41 and thi < 2^42 (18+ bits of headroom).
;; Uses unchecked `##fx*`/`##fx+`/`##fxand`/`##fxxor` inside bounds-checked loops
;; for 0-alloc native speed (~200x faster than generic wrappers).
(defrules %fnv64-limb-step ()
  ((_ hi lo byte (nh nl) body ...)
   (let* ((lx (##fxxor lo byte))
          (tl (##fx* 435 lx))
          (nl (##fxand tl #xFFFFFFFF))
          (nh (##fxand (##fx+ (##fx* 435 hi)
                              (##fx+ (##fxarithmetic-shift-left (##fxand lx #xFFFFFF) 8)
                                     (##fxarithmetic-shift-right tl 32)))
                       #xFFFFFFFF)))
     body ...)))

;; Fail-closed slice bounds predicate: `0 <= start <= end <= len`.
(def (fnv64-slice-range-valid? (start : :fixnum) (end : :fixnum) (len : :fixnum)) => :boolean
  (if (and (fx>= start 0) (fx<= start end) (fx<= end len)) #t #f))

;; Zero-bignum byte-by-byte Little-Endian FNV-1a 64-bit integer mix (`0 <= nbytes <= 8`).
(def (fnv64-mix-le-bytes h (v : :integer) (nbytes : :fixnum)) => :integer
  (when (or (fx< nbytes 0) (fx> nbytes 8))
    (error "fnv64-mix-le-bytes: nbytes out of bounds [0, 8]" nbytes))
  (let* ((s (bitwise-and h +u64-mask+))
         (x0 (bitwise-and v +u64-mask+))
         (hi0 (bitwise-and (arithmetic-shift s -32) +u32-mask+))
         (lo0 (bitwise-and s +u32-mask+)))
    (:- (let lp ((k 0) (hi hi0) (lo lo0) (x x0))
          (if (fx>= k nbytes)
            (bitwise-ior (arithmetic-shift hi 32) lo)
            (%fnv64-limb-step hi lo (bitwise-and x #xFF) (nh nl)
              (lp (fx+ k 1) nh nl (arithmetic-shift x -8)))))
        :integer)))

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

;; 40/24-split 2-byte-fused FNV-1a-64 step in 61-bit positive Gambit fixnums:
;; H = hi*2^40 + lo (lo < 2^40, hi < 2^24). Since P = 2^40 + 435 and 2^80 = 0 (mod 2^64):
;;   x0 = lo ^ b0 (< 2^40),  t0 = 435 * x0 (< 2^49)
;;   x1 = t0 ^ b1 (< 2^49, since b1 < 256 does not touch bits 40..48)
;;   t1 = 435 * x1 (< 435^2 * 2^40 < 2^58 < 2^60, zero overflow!)
;;   lo2 = t1 & 0xFFFFFFFFFF
;;   hi2 = (189225 * hi + t0 + x1 + (t1 >> 40)) & 0xFFFFFF  (sum < 2^51 < 2^60)
;; Mathematically bit-exact mod 2^64 with byte-by-byte FNV-1a-64, cutting critical-path
;; ops/byte by >2.5x with ZERO FFI and ZERO bignum allocation.
(defrules %fnv64-40-24-pair ()
  ((_ p435 hi lo b0 b1 (nh nl) body ...)
   (let* ((x0 (##fxxor lo b0))
          (t0 (##fxwrap* p435 x0))
          (x1 (##fxxor t0 b1))
          (t1 (##fxwrap* p435 x1))
          (nl (##fxand t1 #xFFFFFFFFFF))
          (nh (##fxand (##fxwrap+ (##fxwrap* 189225 hi)
                                  (##fxwrap+ (##fxwrap+ t0 x1)
                                             (##fxarithmetic-shift-right t1 40)))
                       #xFFFFFF)))
     body ...)))

;; Zero-bignum 8x-unrolled 40/24-split 2-byte-fused FNV-1a 64-bit over `bv[start .. end)`.
;; Returns `(values hi32 lo32)` as unboxed 32-bit fixnums (0 heap/bignum allocation).
;; Mathematically bit-exact mod 2^64 with byte-by-byte FNV-1a-64.
(def (fnv64-u8vector-range-limbs (bv : :u8vector) (start : :fixnum) (end : :fixnum)
                                 (seed +fnv64-offset+))
  (let ((n (##u8vector-length bv)))
    (when (not (fnv64-slice-range-valid? start end n))
      (error "fnv64-u8vector-range-limbs: range out of bounds" start end n))
    (let* ((def? (eq? seed +fnv64-offset+))
           (hi0  (if def? #xCBF29C (:- (bitwise-and (arithmetic-shift (bitwise-and seed +u64-mask+) -40) #xFFFFFF) :fixnum)))
           (lo0  (if def? #xE484222325 (:- (bitwise-and seed #xFFFFFFFFFF) :fixnum)))
           (end8 (##fx- end 8))
           (end2 (##fx- end 2))
           ;; Keep 435 in a register so ARM64 emits 1 single 3-cycle `mul` instead of 4 serial shifted-adds (8 cycles).
           (p435 (if (##fx>= n 0) 435 436)))
      (let ()
        (declare (not safe) (not interrupts-enabled))
        (let lp8 ((i start) (hi hi0) (lo lo0))
          (if (##fx<= i end8)
            (%fnv64-40-24-pair p435 hi lo (##u8vector-ref bv i) (##u8vector-ref bv (##fx+ i 1)) (h2 l2)
              (%fnv64-40-24-pair p435 h2 l2 (##u8vector-ref bv (##fx+ i 2)) (##u8vector-ref bv (##fx+ i 3)) (h4 l4)
                (%fnv64-40-24-pair p435 h4 l4 (##u8vector-ref bv (##fx+ i 4)) (##u8vector-ref bv (##fx+ i 5)) (h6 l6)
                  (%fnv64-40-24-pair p435 h6 l6 (##u8vector-ref bv (##fx+ i 6)) (##u8vector-ref bv (##fx+ i 7)) (h8 l8)
                    (lp8 (##fx+ i 8) h8 l8)))))
            (let lp2 ((j i) (h hi) (l lo))
              (if (##fx<= j end2)
                (%fnv64-40-24-pair p435 h l (##u8vector-ref bv j) (##u8vector-ref bv (##fx+ j 1)) (nh nl)
                  (lp2 (##fx+ j 2) nh nl))
                (if (##fx< j end)
                  (let* ((x0 (##fxxor l (##u8vector-ref bv j)))
                         (t0 (##fx* 435 x0))
                         (nl (##fxand t0 #xFFFFFFFFFF))
                         (nh (##fxand (##fx+ (##fx* 435 h)
                                             (##fx+ x0 (##fxarithmetic-shift-right t0 40)))
                                      #xFFFFFF)))
                    (values (##fxior (##fxarithmetic-shift-left nh 8) (##fxarithmetic-shift-right nl 32))
                            (##fxand nl #xFFFFFFFF)))
                  (values (##fxior (##fxarithmetic-shift-left h 8) (##fxarithmetic-shift-right l 32))
                          (##fxand l #xFFFFFFFF)))))))))))

;; Zero-bignum 2x32-bit split-limb FNV-1a 64-bit over `bv[start .. end)`.
(def (fnv64-u8vector-range (bv : :u8vector) (start : :fixnum) (end : :fixnum)
                           (seed +fnv64-offset+))
  (let-values (((hi lo) (fnv64-u8vector-range-limbs bv start end seed)))
    (bitwise-ior (arithmetic-shift hi 32) lo)))

;; Deterministic 4-way SMP parallel striped Merkle-FNV-1a-64 over `bv[start .. end)`.
;; Partitions `[start, end)` into 4 disjoint contiguous stripes covering 100% of bytes
;; with zero gaps and zero overlaps, hashing stripes in parallel when `vm-procs >= 2`
;; and `len >= 262144` (256 KiB). Output digest is 100% processor-count invariant.
(def +fnv64-striped4-seed0+ (fnv64-mix-u64 +fnv64-offset+ 0))
(def +fnv64-striped4-seed1+ (fnv64-mix-u64 +fnv64-offset+ 1))
(def +fnv64-striped4-seed2+ (fnv64-mix-u64 +fnv64-offset+ 2))
(def +fnv64-striped4-seed3+ (fnv64-mix-u64 +fnv64-offset+ 3))

(def (fnv64-u8vector-striped4 (bv : :u8vector) (start : :fixnum) (end : :fixnum))
  (let ((n (##u8vector-length bv)))
    (when (not (fnv64-slice-range-valid? start end n))
      (error "fnv64-u8vector-striped4: range out of bounds" start end n))
    (let* ((len (##fx- end start))
           (q   (##fxarithmetic-shift-right len 2))
           (s1  (##fx+ start q))
           (s2  (##fx+ s1 q))
           (s3  (##fx+ s2 q))
           (h0  0) (h1 0) (h2 0) (h3 0))
      (if (and (##fx>= len 262144) (##fx>= (##current-vm-processor-count) 2))
        (let ((t1 (thread-start! (make-thread (lambda () (fnv64-u8vector-range bv s1 s2 +fnv64-striped4-seed1+)))))
              (t2 (thread-start! (make-thread (lambda () (fnv64-u8vector-range bv s2 s3 +fnv64-striped4-seed2+)))))
              (t3 (thread-start! (make-thread (lambda () (fnv64-u8vector-range bv s3 end +fnv64-striped4-seed3+))))))
          (set! h0 (fnv64-u8vector-range bv start s1 +fnv64-striped4-seed0+))
          (set! h1 (thread-join! t1))
          (set! h2 (thread-join! t2))
          (set! h3 (thread-join! t3)))
        (begin
          (set! h0 (fnv64-u8vector-range bv start s1 +fnv64-striped4-seed0+))
          (set! h1 (fnv64-u8vector-range bv s1 s2 +fnv64-striped4-seed1+))
          (set! h2 (fnv64-u8vector-range bv s2 s3 +fnv64-striped4-seed2+))
          (set! h3 (fnv64-u8vector-range bv s3 end +fnv64-striped4-seed3+))))
      (fnv64-mix-u64
        (fnv64-mix-u64
          (fnv64-mix-u64
            (fnv64-mix-u64 (fnv64-mix-u64 +fnv64-offset+ len) h0)
            h1)
          h2)
        h3))))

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
    (if (fx= n 0)
      s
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
                      (lp (fx+ i 1) nh3 nl3))))))))))))

;; Zero-bignum 2x32-bit split-limb string mixer (bit-exact with `fnv64-mix-u8`).
(def (fnv64-mix-string seed (s : :string))
  (let ((n (##string-length s)))
    (if (##fx= n 0)
      (if (eq? seed +fnv64-offset+) +fnv64-offset+ (bitwise-and seed +u64-mask+))
      (let* ((def? (eq? seed +fnv64-offset+))
             (hi0  (if def? #xCBF29CE4 (bitwise-and (arithmetic-shift (bitwise-and seed +u64-mask+) -32) +u32-mask+)))
             (lo0  (if def? #x84222325 (bitwise-and seed +u32-mask+))))
        (let lp ((i 0) (hi hi0) (lo lo0))
          (if (##fx>= i n)
            (bitwise-ior (arithmetic-shift hi 32) lo)
            (%fnv64-limb-step hi lo (##fxand (##char->integer (##string-ref s i)) #xFF) (nh nl)
              (lp (##fx+ i 1) nh nl))))))))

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

;; Unboxed fixnum Castagnoli CRC32C primitives (32-bit state fits in 64-bit fixnum).
(def (crc32c-step-u8 (c : :fixnum) (b : :fixnum)) => :fixnum
  (fxxor (u32vector-ref +crc32c-table+ (fxand (fxxor c b) #xFF))
         (fxarithmetic-shift-right c 8)))

(def (%crc32c-u32 (c : :fixnum) (w : :fixnum)) => :fixnum
  (let* ((c (crc32c-step-u8 c (fxand w #xFF)))
         (c (crc32c-step-u8 c (fxand (fxarithmetic-shift-right w 8) #xFF)))
         (c (crc32c-step-u8 c (fxand (fxarithmetic-shift-right w 16) #xFF))))
    (crc32c-step-u8 c (fxand (fxarithmetic-shift-right w 24) #xFF))))

(def (%crc32c-u64 (c : :fixnum) w) => :fixnum
  (let ((lo (:- (bitwise-and w +u32-mask+) :fixnum))
        (hi (:- (bitwise-and (arithmetic-shift w -32) +u32-mask+) :fixnum)))
    (%crc32c-u32 (%crc32c-u32 c lo) hi)))

(def (%crc32c-slice8 (c : :fixnum) (src : :u8vector) (off : :fixnum)) => :fixnum
  (fx+ 0
    (let lp ((k 0) (acc c))
      (if (fx< k 8)
        (lp (fx+ k 1) (crc32c-step-u8 acc (u8vector-ref src (fx+ off k))))
        acc))))

(def (crc32c-subu8vector (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :fixnum
  (let ((n (u8vector-length buf)))
    (when (not (fnv64-slice-range-valid? start end n))
      (error "crc32c-subu8vector: range out of bounds" start end n))
    (fx+ 0
      (let lp ((i start) (crc #xFFFFFFFF))
        (if (fx>= i end)
          (fxxor crc #xFFFFFFFF)
          (lp (fx+ i 1) (crc32c-step-u8 crc (u8vector-ref buf i))))))))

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
