;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Reference Oracles (`models/oracles/frontier-tiered-and-cuda-oracles.ss`):
;;;   1. Exact Pure-Scheme FIPS 180-4 SHA-256 over arbitrary `u8vector` payloads
;;;      (cross-validated bit-exact against C11 64-byte block-aligned `kont_sha256_hash_bytes`).
;;;   2. Tier-3 Content-Addressed Disk KV Speculative Parallel Hydrate Prefix Cutoff
;;;      & Zero-Leak Trailing Slab Conservation Oracle.
;;;   3. Frontier OCP MXFP4 Paired (`*.blocks` + `*.scales`) Span Bounds Oracle &
;;;      2D Block-Scaled FP8 `weight_block_size` Strict Parser Oracle.
;;;   4. NVIDIA CUDA Split-8 Bounded-SMEM Flash-MLA Partition / SMEM Ceiling
;;;      (`2,320 B <= 49,152 B`) & FastCommodity Split-SoA `Q8_0` GDN State
;;;      (`17/64` byte compression = 3.76x) + Scheme DAG Bits 25--26 Oracles.
;;;
;;; Strictly concrete v0.19 types so this
;;; module compiles cleanly into both Yuanxu host tests and Actor-Fanout AOT binaries.

(export +oracle-fp8-max-block-dim+
        +oracle-cu-mla-splits+
        +oracle-cu-splitk-mla-smem-bytes+
        +oracle-cuda-smem-limit-bytes+
        oracle-sha256-u8vector
        oracle-ceil-div-u32
        oracle-mxfp4-pair-valid?
        oracle-parse-fp8-block-size
        oracle-tier3-assemble-prefix-and-leaks
        oracle-cuda-splitk-mla-partition
        oracle-cuda-gdn-q8-head-bytes
        oracle-cuda-gdn-q8-allowed?)

(def +oracle-fp8-max-block-dim+       65536)
(def +oracle-cu-mla-splits+           8)
(def +oracle-cu-splitk-mla-smem-bytes+ 2320)
(def +oracle-cuda-smem-limit-bytes+   49152)
(def +u32-mask+ #xffffffff)

;;; =========================================================================
;;; 1. Pure-Scheme FIPS 180-4 SHA-256 Reference Oracle
;;; =========================================================================

(def +sha256-k+
  '#(#x428a2f98 #x71374491 #xb5c0fbcf #xe9b5dba5
     #x3956c25b #x59f111f1 #x923f82a4 #xab1c5ed5
     #xd807aa98 #x12835b01 #x243185be #x550c7dc3
     #x72be5d74 #x80deb1fe #x9bdc06a7 #xc19bf174
     #xe49b69c1 #xefbe4786 #x0fc19dc6 #x240ca1cc
     #x2de92c6f #x4a7484aa #x5cb0a9dc #x76f988da
     #x983e5152 #xa831c66d #xb00327c8 #xbf597fc7
     #xc6e00bf3 #xd5a79147 #x06ca6351 #x14292967
     #x27b70a85 #x2e1b2138 #x4d2c6dfc #x53380d13
     #x650a7354 #x766a0abb #x81c2c92e #x92722c85
     #xa2bfe8a1 #xa81a664b #xc24b8b70 #xc76c51a3
     #xd192e819 #xd6990624 #xf40e3585 #x106aa070
     #x19a4c116 #x1e376c08 #x2748774c #x34b0bcb5
     #x391c0cb3 #x4ed8aa4a #x5b9cca4f #x682e6ff3
     #x748f82ee #x78a5636f #x84c87814 #x8cc70208
     #x90befffa #xa4506ceb #xbef9a3f7 #xc67178f2))

(def (%u32 x) (bitwise-and x +u32-mask+))

(def (%rotr32 x n)
  (bitwise-and
    (bitwise-ior (arithmetic-shift x (- n))
                 (arithmetic-shift x (- 32 n)))
    +u32-mask+))

(def (%shr32 x n)
  (arithmetic-shift (bitwise-and x +u32-mask+) (- n)))

(def (oracle-sha256-u8vector (msg : :u8vector) (len : :fixnum := -1))
  => :u8vector
  (let ((mlen (u8vector-length msg)))
    (when (or (fx< len -1) (fx> len mlen))
      (error "oracle-sha256-u8vector: explicit length out of bounds" len mlen))
    (let* ((n (if (fx= len -1) mlen len))
         (rem (modulo (+ n 9) 64))
         (pad-len (+ n 9 (if (= rem 0) 0 (- 64 rem))))
         (buf (make-u8vector pad-len 0))
         (bit-len (* n 8)))
    (let copy-lp ((i 0))
      (when (fx< i n)
        (u8vector-set! buf i (u8vector-ref msg i))
        (copy-lp (fx+ i 1))))
    (u8vector-set! buf n #x80)
    (let len-lp ((k 0))
      (when (fx< k 8)
        (u8vector-set! buf (- pad-len 1 k) (bitwise-and (arithmetic-shift bit-len (* -8 k)) #xff))
        (len-lp (fx+ k 1))))
    (let ((h (vector #x6a09e667 #xbb67ae85 #x3c6ef372 #xa54ff53a
                     #x510e527f #x9b05688c #x1f83d9ab #x5be0cd19))
          (w (make-vector 64 0)))
      (let blk-lp ((off 0))
        (when (fx< off pad-len)
          (let w0-lp ((i 0))
            (when (fx< i 16)
              (let ((j (+ off (* i 4))))
                (vector-set! w i
                  (bitwise-ior (arithmetic-shift (u8vector-ref buf j) 24)
                               (arithmetic-shift (u8vector-ref buf (+ j 1)) 16)
                               (arithmetic-shift (u8vector-ref buf (+ j 2)) 8)
                               (u8vector-ref buf (+ j 3)))))
              (w0-lp (fx+ i 1))))
          (let w1-lp ((i 16))
            (when (fx< i 64)
              (let* ((x15 (vector-ref w (- i 15)))
                     (x2  (vector-ref w (- i 2)))
                     (s0  (bitwise-xor (%rotr32 x15 7) (%rotr32 x15 18) (%shr32 x15 3)))
                     (s1  (bitwise-xor (%rotr32 x2 17) (%rotr32 x2 19) (%shr32 x2 10))))
                (vector-set! w i (%u32 (+ (vector-ref w (- i 16)) s0 (vector-ref w (- i 7)) s1))))
              (w1-lp (fx+ i 1))))
          (let rnd-lp ((i 0)
                       (a (vector-ref h 0)) (b (vector-ref h 1))
                       (c (vector-ref h 2)) (d (vector-ref h 3))
                       (e (vector-ref h 4)) (f (vector-ref h 5))
                       (g (vector-ref h 6)) (hh (vector-ref h 7)))
            (if (fx>= i 64)
              (begin
                (vector-set! h 0 (%u32 (+ (vector-ref h 0) a)))
                (vector-set! h 1 (%u32 (+ (vector-ref h 1) b)))
                (vector-set! h 2 (%u32 (+ (vector-ref h 2) c)))
                (vector-set! h 3 (%u32 (+ (vector-ref h 3) d)))
                (vector-set! h 4 (%u32 (+ (vector-ref h 4) e)))
                (vector-set! h 5 (%u32 (+ (vector-ref h 5) f)))
                (vector-set! h 6 (%u32 (+ (vector-ref h 6) g)))
                (vector-set! h 7 (%u32 (+ (vector-ref h 7) hh))))
              (let* ((S1 (bitwise-xor (%rotr32 e 6) (%rotr32 e 11) (%rotr32 e 25)))
                     (ch (bitwise-xor (bitwise-and e f) (bitwise-and (bitwise-xor e +u32-mask+) g)))
                     (t1 (%u32 (+ hh S1 ch (vector-ref +sha256-k+ i) (vector-ref w i))))
                     (S0 (bitwise-xor (%rotr32 a 2) (%rotr32 a 13) (%rotr32 a 22)))
                     (maj (bitwise-xor (bitwise-and a b) (bitwise-and a c) (bitwise-and b c)))
                     (t2 (%u32 (+ S0 maj))))
                (rnd-lp (fx+ i 1) (%u32 (+ t1 t2)) a b c (%u32 (+ d t1)) e f g))))
          (blk-lp (fx+ off 64))))
      (let ((out (make-u8vector 32 0)))
        (let out-lp ((i 0))
          (when (fx< i 8)
            (let ((v (vector-ref h i)))
              (u8vector-set! out (+ (* i 4) 0) (bitwise-and (%shr32 v 24) #xff))
              (u8vector-set! out (+ (* i 4) 1) (bitwise-and (%shr32 v 16) #xff))
              (u8vector-set! out (+ (* i 4) 2) (bitwise-and (%shr32 v 8) #xff))
              (u8vector-set! out (+ (* i 4) 3) (bitwise-and v #xff)))
            (out-lp (fx+ i 1))))
        out)))))

;;; =========================================================================
;;; 2. Frontier MXFP4 Pair & FP8 2D Block-Size Security Oracles
;;; =========================================================================

(def (oracle-ceil-div-u32 (n : :integer) (d : :integer))
  => :integer
  (if (or (<= d 0) (<= n 0))
    0
    (+ 1 (quotient (- n 1) d))))

(def (oracle-mxfp4-pair-valid? (b0 : :integer) (b1 : :integer) (b-size : :integer)
                               (s0 : :integer) (s1 : :integer) (s-size : :integer)
                               (rows : :integer) (cols : :integer))
  => :boolean
  (and (> rows 0)
       (> cols 0)
       (= (modulo cols 32) 0)
       (>= b0 0) (<= b0 b1) (<= b1 b-size)
       (>= s0 0) (<= s0 s1) (<= s1 s-size)
       (= (- b1 b0) (* rows (quotient cols 2)))
       (= (- s1 s0) (* rows (quotient cols 32)))))

(def (%ascii-ws? c)
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%ascii-digit? c)
  (and (char>=? c #\0) (char<=? c #\9)))

(def (%skip-ws (s : :string) (i : :fixnum) (n : :fixnum))
  => :fixnum
  (let lp ((k i))
    (if (and (fx< k n) (%ascii-ws? (string-ref s k)))
      (lp (fx+ k 1))
      k)))

(def (%parse-pos-u32-at (s : :string) (i : :fixnum) (n : :fixnum) (cap : :fixnum))
  (let ((k (%skip-ws s i n)))
    (if (or (fx>= k n) (not (%ascii-digit? (string-ref s k))))
      (values #f k)
      (let lp ((j k) (acc 0))
        (if (and (fx< j n) (%ascii-digit? (string-ref s j)))
          (let ((nxt (+ (* acc 10) (- (char->integer (string-ref s j)) (char->integer #\0)))))
            (if (> nxt cap)
              (values #f j)
              (lp (fx+ j 1) nxt)))
          (if (> acc 0) (values acc j) (values #f j)))))))

(def (%find-substr (hay : :string) (needle : :string))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (let lp ((i 0))
      (cond
        ((fx> (fx+ i nn) hn) #f)
        ((let chk ((k 0))
           (cond
             ((fx>= k nn) #t)
             ((char=? (string-ref hay (fx+ i k)) (string-ref needle k)) (chk (fx+ k 1)))
             (else #f)))
         i)
        (else (lp (fx+ i 1)))))))

;; Exact mirror of `kont_st_parse_fp8_block_size_checked` in `kont_container_bounds.h`.
;; Returns `(cons br bc)` on valid positive `[br, bc]` within `[1, 65536]`, else `#f`.
(def (oracle-parse-fp8-block-size (cfg-json : :string))
  (let* ((key "\"weight_block_size\"")
         (pos (%find-substr cfg-json key)))
    (if (not pos)
      #f
      (let* ((n (string-length cfg-json))
             (i (%skip-ws cfg-json (fx+ pos (string-length key)) n)))
        (if (or (fx>= i n) (not (char=? (string-ref cfg-json i) #\:)))
          #f
          (let ((i2 (%skip-ws cfg-json (fx+ i 1) n)))
            (if (or (fx>= i2 n) (not (char=? (string-ref cfg-json i2) #\[)))
              #f
              (let-values (((br e1) (%parse-pos-u32-at cfg-json (fx+ i2 1) n +oracle-fp8-max-block-dim+)))
                (if (not br)
                  #f
                  (let ((i3 (%skip-ws cfg-json e1 n)))
                    (if (or (fx>= i3 n) (not (char=? (string-ref cfg-json i3) #\,)))
                      #f
                      (let-values (((bc e2) (%parse-pos-u32-at cfg-json (fx+ i3 1) n +oracle-fp8-max-block-dim+)))
                        (if (not bc)
                          #f
                          (let ((i4 (%skip-ws cfg-json e2 n)))
                            (if (and (fx< i4 n) (char=? (string-ref cfg-json i4) #\]))
                              (cons br bc)
                              #f)))))))))))))))

;;; =========================================================================
;;; 3. Tier-3 Speculative Hydrate Contiguous-Prefix & Zero-Leak Oracle
;;; =========================================================================

;; Given speculative load outcomes `bids-vec` (`>= 0` = allocated HBM slab, `< 0` = miss/corrupt),
;; returns `(values prefix-len released-trailing-count total-allocated-count)` verifying
;; `prefix-len + released-trailing-count == total-allocated-count` (zero HBM leaks).
(def (oracle-tier3-assemble-prefix-and-leaks (bids-vec : :vector) (max-blocks : :fixnum))
  (when (fx< max-blocks 0)
    (error "oracle-tier3-assemble-prefix-and-leaks: max-blocks must be non-negative" max-blocks))
  (let ((n (vector-length bids-vec)))
    (let chk ((i 0))
      (when (fx< i n)
        (unless (fixnum? (vector-ref bids-vec i))
          (error "oracle-tier3-assemble-prefix-and-leaks: non-fixnum bid entry" i))
        (chk (fx+ i 1))))
    (let* ((lim (fxmin n max-blocks))
           (prefix-len
            (let lp ((i 0))
              (if (and (fx< i lim) (fx>= (vector-ref bids-vec i) 0))
                (lp (fx+ i 1))
                i)))
           (released
            (let lp ((j prefix-len) (acc 0))
              (if (fx>= j n) acc
                (lp (fx+ j 1) (if (fx>= (vector-ref bids-vec j) 0) (fx+ acc 1) acc)))))
           (total-alloc
            (let lp ((i 0) (acc 0))
              (if (fx>= i n) acc
                (lp (fx+ i 1) (if (fx>= (vector-ref bids-vec i) 0) (fx+ acc 1) acc))))))
      (values prefix-len released total-alloc))))

;;; =========================================================================
;;; 4. CUDA Split-8 Flash-MLA & Split-SoA Q8_0 GDN State Oracles
;;; =========================================================================

;; Returns a vector of 8 `(start . end)` half-open intervals forming a disjoint
;; exact partition of `[0, kv-len)`.
(def (oracle-cuda-splitk-mla-partition (kv-len : :fixnum))
  => :vector
  (when (fx< kv-len 0)
    (error "oracle-cuda-splitk-mla-partition: kv-len must be non-negative" kv-len))
  (let* ((splits +oracle-cu-mla-splits+)
         (chunk (if (fx<= kv-len 0) 0 (quotient (+ kv-len (- splits 1)) splits)))
         (out (make-vector splits '(0 . 0))))
    (let lp ((s 0))
      (when (fx< s splits)
        (let* ((t0 (* s chunk))
               (t1 (min (+ t0 chunk) kv-len)))
          (vector-set! out s (if (< t0 t1) (cons t0 t1) (cons t1 t1))))
        (lp (fx+ s 1))))
    out))

(def (oracle-cuda-gdn-q8-head-bytes (d-k : :fixnum) (d-v : :fixnum))
  => :integer
  (if (and (fx> d-k 0) (fx> d-v 0))
    (let ((elems (* d-k d-v)))
      (if (= (modulo elems 32) 0)
        (* (quotient elems 32) 34)
        0))
    0))

(def (oracle-cuda-gdn-q8-allowed? (flags : :integer) (det-gemm? : :boolean)
                                  (req0-bit : :integer) (gdn-q8-bit : :integer))
  => :boolean
  (and (not det-gemm?)
       (>= flags 0)
       (> req0-bit 0)
       (> gdn-q8-bit 0)
       (= (bitwise-and req0-bit gdn-q8-bit) 0)
       (= (bitwise-and flags req0-bit) 0)
       (not (= (bitwise-and flags gdn-q8-bit) 0))))
