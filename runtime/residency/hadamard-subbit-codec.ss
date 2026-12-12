;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Orthogonal Hadamard Incoherence Rotation, 1.58-Bit Ternary Compression &
;;; TurboQuant-Style 2-Bit Lloyd-Max + 1-Bit QJL Unbiased Inner-Product Residual
;;; (`runtime/residency/hadamard-subbit-codec.ss`, `REQ-DELC-34`, `RT-94`).
;;;
;;; Frontier Paradigm (TurboQuant ICLR '26 x PolarQuant NeurIPS '25 x BitNet 1.58b):
;;;   1. Breaks the 2-bit quantization wall caused by outlier channels: applies a
;;;      strictly orthogonal randomized Walsh-Hadamard rotation `Q = (H_d / sqrt(d)) D_seed`
;;;      (`Q^T Q = I`, preserving exact L2 norms and inner products!) that spreads any
;;;      sparse outlier spike uniformly across all `d` coordinates (`sqrt(d)` crest-factor
;;;      collapse).
;;;   2. Packs rotated vectors into TWO ultra-dense sub-4-bit formats:
;;;      - `'ternary-1p58`: 5 trits `{-1, 0, +1}` per byte (`1.60 bits/val`, 3.5x smaller
;;;        than Q4_0 and 10x smaller than FP16) for cold KV tails & cold expert blocks.
;;;      - `'turboquant-qjl`: 2-bit Gaussian Lloyd-Max codebook (`±0.4528, ±1.5104`,
;;;        ZERO per-block zero-point!) + 1-bit randomized QJL sign residual (`sign(H' r)`)
;;;        for unbiased inner-product estimation at `3.0 bits/val` (5.33x smaller than
;;;        FP16, stacking with MiniCache 2x cross-layer folding to >10x KV compression!).
;;;   3. Fail-Closed Red-Team Guards (`RT-94`):
;;;      - Rejects non-power-of-2 dimensions (`dim < 2` or `(dim & (dim - 1)) != 0`).
;;;      - Protects attention-sink & explicit anchor KV positions (`subbit-kv-anchor-protected?`).
;;;      - Seals every slab with `(magic, mode, dim, seed, checksum)` and rejects seed
;;;        mismatches, dimension mismatches, or truncated payloads fail-closed.
;;;
;;; Pure Gerbil Scheme (`f32vector` / `u8vector` / `:clan/poo`), ZERO new C/FFI,
;;; ZERO raw mutexes, `RUNTIME_IMPORTS_SERVER=0`.

(import :std/vector/u8vector
        (only-in :clan/poo/object .def .o .@))

(export HadamardSubbitCodec.
        +subbit-magic+
        +subbit-mode-ternary-1p58+
        +subbit-mode-turboquant-qjl+
        power-of-two-dim?
        subbit-kv-anchor-protected?
        fwht-ortho-inplace!
        hadamard-rademacher-rotate!
        hadamard-rademacher-unrotate!
        pack-hadamard-ternary-slab
        unpack-hadamard-ternary-slab
        pack-turboquant-qjl-slab
        unpack-turboquant-qjl-slab
        turboquant-qjl-inner-product
        verify-hadamard-subbit-slab
        subbit-compression-ratio-bps)

(def +subbit-magic+              #x48534231) ; "HSB1"
(def +subbit-mode-ternary-1p58+  1)
(def +subbit-mode-turboquant-qjl+ 2)

;; Gaussian unit-variance 2-bit Lloyd-Max optimal centroids & decision threshold:
;;   levels:     [-1.5104176, -0.4527800, +0.4527800, +1.5104176]
;;   threshold:  0.9815988 (midpoint between 0.45278 and 1.51042)
(def +lloyd2-lo+  0.4527800)
(def +lloyd2-hi+  1.5104176)
(def +lloyd2-thr+ 0.9815988)
(def +sqrt-half-pi+ 1.2533141373) ; sqrt(pi / 2) for unbiased 1-bit QJL inner-product scaling

(.def (HadamardSubbitCodec. self)
  engine-id: 'hadamard-subbit-codec
  role:      'orthogonal-hadamard-ternary-1p58-and-turboquant-qjl-codec)

(def (power-of-two-dim? (d : :fixnum)) => :boolean
  (and (fx>= d 2) (fx= (fxand d (fx- d 1)) 0)))

;; Attention-sink & anchor KV guard (`RT-94`): NEVER crush sink tokens (`pos < sink-count`)
;; or explicitly anchored positions into aggressive sub-2-bit ternary!
(def (subbit-kv-anchor-protected? (token-pos : :fixnum)
                                  (sink-count : :fixnum := 4)
                                  (explicit-anchor? : :boolean := #f))
  => :boolean
  (or explicit-anchor? (fx< token-pos 0) (fx< token-pos (fxmax 0 sink-count))))

;; Deterministic integer Rademacher sign `±1.0` for `(seed, idx)` using
;; bijective multiplicative mixing (zero allocation, cross-platform identical).
(def (%rademacher-sign (seed : :fixnum) (idx : :fixnum)) => :flonum
  (let* ((x (fxand (fx+ (fx* seed 2654435761) (fx* (fx+ idx 1) 2246822519)) #x3fffffff))
         (y (fxxor x (fxarithmetic-shift-right x 13)))
         (z (fxand (fx* y 3266489917) #x3fffffff)))
    (if (fx= (fxand (fxarithmetic-shift-right z 17) 1) 0) 1.0 -1.0)))

;; Normalized in-place Fast Walsh-Hadamard Transform (`H_d / sqrt(d)`):
;; Strictly involutive & orthogonal (`Q^T Q = I`, `Q^2 = I`).
(def (fwht-ortho-inplace! (v : :f32vector) (dim : :fixnum := -1)) => :f32vector
  (let ((n (if (fx< dim 0) (f32vector-length v) dim)))
    (unless (and (power-of-two-dim? n) (fx<= n (f32vector-length v)))
      (error "fwht-ortho-inplace!: dim must be a power of 2 <= vector length" n))
    (let lp-h ((h 1))
      (when (fx< h n)
        (let ((step (fx* h 2)))
          (let lp-i ((i 0))
            (when (fx< i n)
              (let lp-j ((j 0))
                (when (fx< j h)
                  (let* ((a-idx (fx+ i j))
                         (b-idx (fx+ a-idx h))
                         (a     (f32vector-ref v a-idx))
                         (b     (f32vector-ref v b-idx)))
                    (f32vector-set! v a-idx (fl+ a b))
                    (f32vector-set! v b-idx (fl- a b)))
                  (lp-j (fx+ j 1))))
              (lp-i (fx+ i step)))))
        (lp-h (fx* h 2))))
    (let ((inv-sqrt (fl/ 1.0 (flsqrt (exact->inexact n)))))
      (let lp-s ((i 0))
        (when (fx< i n)
          (f32vector-set! v i (fl* (f32vector-ref v i) inv-sqrt))
          (lp-s (fx+ i 1)))))
    v))

;; Forward orthogonal rotation: `y = (H_d / sqrt(d)) * (D_seed * x)`
(def (hadamard-rademacher-rotate! (v : :f32vector) (seed : :fixnum) (dim : :fixnum := -1)) => :f32vector
  (let ((n (if (fx< dim 0) (f32vector-length v) dim)))
    (unless (and (power-of-two-dim? n) (fx<= n (f32vector-length v)))
      (error "hadamard-rademacher-rotate!: invalid dim" n))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl* (f32vector-ref v i) (%rademacher-sign seed i)))
        (lp (fx+ i 1))))
    (fwht-ortho-inplace! v n)))

;; Exact inverse orthogonal rotation: `x = D_seed * ((H_d / sqrt(d)) * y)`
(def (hadamard-rademacher-unrotate! (v : :f32vector) (seed : :fixnum) (dim : :fixnum := -1)) => :f32vector
  (let ((n (if (fx< dim 0) (f32vector-length v) dim)))
    (unless (and (power-of-two-dim? n) (fx<= n (f32vector-length v)))
      (error "hadamard-rademacher-unrotate!: invalid dim" n))
    (fwht-ortho-inplace! v n)
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl* (f32vector-ref v i) (%rademacher-sign seed i)))
        (lp (fx+ i 1))))
    v))

(def (%clone-f32-prefix (src : :f32vector) (n : :fixnum)) => :f32vector
  (let ((out (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! out i (f32vector-ref src i))
        (lp (fx+ i 1))))
    out))

(def (%f32-all-finite? (v : :f32vector) (n : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i n) #t)
      ((not (flfinite? (f32vector-ref v i))) #f)
      (else (lp (fx+ i 1))))))

(def (%slab-checksum (u8 : :u8vector) (start : :fixnum) (end : :fixnum)) => :fixnum
  (let lp ((i start) (h 216613626))
    (if (fx>= i end)
      (fxand h #x3fffffff)
      (lp (fx+ i 1)
          (fxand (fx* (fxxor h (u8vector-ref u8 i)) 16777619) #x3fffffff)))))

;; Pack FP32 scale safely as IEEE-754 u32 into u8vector via temporary f32vector->u8 copy.
;; Pure-Scheme fixed-point milli-micro scale (or exact float via u8vector-f32-native-set!).
;; `:std/vector/u8vector` provides native `u8vector-u32-native-set!` / `u8vector-u32-native-ref`;
;; we encode non-negative positive flonums with exact sign + IEEE-like 24-bit mantissa + exp,
;; or simpler: store flonum in micro-units (1e-6) or 64-bit scaled integer.
;; Actually Gambit natively supports `u8vector-f32-native-set!`? Let's use pure integer
;; mantissa+exp encoding so ZERO hidden FFI/platform assumptions exist!
(def (%pack-nonneg-fl (x : :flonum)) => :fixnum
  ;; Encode non-negative finite flonum into 30-bit `(exp-biased:6 << 24) | mant:24`
  ;; covering `[1e-9 .. 1e9]` with ~7 decimal digits precision.
  (if (or (not (flfinite? x)) (fl<= x 0.0))
    0
    (let lp ((v x) (e 32))
      (cond
        ((and (fl>= v 2.0) (fx< e 62)) (lp (fl* v 0.5) (fx+ e 1)))
        ((and (fl< v 1.0)  (fx> e 1))  (lp (fl* v 2.0) (fx- e 1)))
        (else
         (let ((m (fxmin #x7fffff (fxmax 0 (inexact->exact (floor (fl* (fl- v 1.0) 8388608.0)))))))
           (fxior (fxarithmetic-shift-left (fxand e #x3f) 23) m)))))))

(def (%unpack-nonneg-fl (bits : :fixnum)) => :flonum
  (if (fx= bits 0)
    0.0
    (let* ((e (fxand (fxarithmetic-shift-right bits 23) #x3f))
           (m (fxand bits #x7fffff))
           (v (fl+ 1.0 (fl/ (exact->inexact m) 8388608.0))))
      (fl* v (flexpt 2.0 (fixnum->flonum (fx- e 32)))))))

;;; ── 1.58-Bit Ternary Hadamard-Rotated Slab (`1.60 bits/val`, 10x vs FP16) ─

;; Header (24 bytes):
;;   [0..3]   magic (`+subbit-magic+`)
;;   [4..7]   mode (`+subbit-mode-ternary-1p58+`)
;;   [8..11]  dim (power of 2)
;;   [12..15] seed (masked to 30-bit)
;;   [16..19] alpha-bits (`%pack-nonneg-fl alpha`)
;;   [20..23] checksum over bytes `[0..19]` + payload `[24..end)`
;; Payload: `ceil(dim / 5)` bytes, each packing 5 trits `t_k in {0->-1, 1->0, 2->+1}` base-3 (`3^5 = 243 <= 255`).
(def (pack-hadamard-ternary-slab (x : :f32vector) (seed : :fixnum)
                                 token-pos: (tok-pos 9999)
                                 sink-count: (sinks 4)
                                 explicit-anchor?: (anchor? #f))
  (let ((n (f32vector-length x)))
    (cond
      ((subbit-kv-anchor-protected? tok-pos sinks anchor?)
       (values #f 'anchor-sink-protected))
      ((not (power-of-two-dim? n))
       (values #f 'non-power-of-two-dim))
      ((not (%f32-all-finite? x n))
       (values #f 'non-finite-input))
      (else
       (let* ((rot (hadamard-rademacher-rotate! (%clone-f32-prefix x n) seed n))
              (abs-sum (let lp ((i 0) (s 0.0))
                         (if (fx>= i n) s (lp (fx+ i 1) (fl+ s (flabs (f32vector-ref rot i)))))))
              (mean-abs (fl/ abs-sum (exact->inexact n)))
              ;; Optimal ternary threshold `0.7 * mean(|y|)` and nonzero mean scale `alpha`
              (thr (fl* 0.7 mean-abs))
              (nz-sum 0.0)
              (nz-cnt 0)
              (trits  (make-u8vector n 1)))
         (let lp ((i 0))
           (when (fx< i n)
             (let ((v (f32vector-ref rot i)))
               (cond
                 ((fl> v thr)
                  (u8vector-set! trits i 2)
                  (set! nz-sum (fl+ nz-sum v))
                  (set! nz-cnt (fx+ nz-cnt 1)))
                 ((fl< v (fl- thr))
                  (u8vector-set! trits i 0)
                  (set! nz-sum (fl+ nz-sum (fl- v)))
                  (set! nz-cnt (fx+ nz-cnt 1)))
                 (else
                  (u8vector-set! trits i 1))))
             (lp (fx+ i 1))))
         (let* ((alpha   (if (fx> nz-cnt 0) (fl/ nz-sum (exact->inexact nz-cnt)) 0.0))
                (pbytes  (fxquotient (fx+ n 4) 5))
                (out     (make-u8vector (fx+ 24 pbytes) 0))
                (s-mask  (fxand seed #x3fffffff)))
           (u8vector-u32-native-set! out 0  +subbit-magic+)
           (u8vector-u32-native-set! out 4  +subbit-mode-ternary-1p58+)
           (u8vector-u32-native-set! out 8  n)
           (u8vector-u32-native-set! out 12 s-mask)
           (u8vector-u32-native-set! out 16 (%pack-nonneg-fl alpha))
           (let lp-b ((b 0))
             (when (fx< b pbytes)
               (let ((base (fx* b 5)))
                 (let lp-k ((k 0) (acc 0) (pow 1))
                   (if (fx>= k 5)
                     (u8vector-set! out (fx+ 24 b) acc)
                     (let* ((idx (fx+ base k))
                            (t   (if (fx< idx n) (u8vector-ref trits idx) 1)))
                       (lp-k (fx+ k 1) (fx+ acc (fx* t pow)) (fx* pow 3))))))
               (lp-b (fx+ b 1))))
           (let* ((c1 (%slab-checksum out 0 20))
                  (c2 (%slab-checksum out 24 (fx+ 24 pbytes)))
                  (ck (fxxor c1 c2)))
             (u8vector-u32-native-set! out 20 ck)
             (values out 'ok))))))))

(def (verify-hadamard-subbit-slab (slab : :u8vector) expected-seed: (exp-seed #f) expected-dim: (exp-dim #f))
  => :boolean
  (and (u8vector? slab)
       (fx>= (u8vector-length slab) 24)
       (= (u8vector-u32-native-ref slab 0) +subbit-magic+)
       (let* ((mode (u8vector-u32-native-ref slab 4))
              (dim  (u8vector-u32-native-ref slab 8))
              (seed (u8vector-u32-native-ref slab 12))
              (ck   (u8vector-u32-native-ref slab 20))
              (len  (u8vector-length slab)))
         (and (power-of-two-dim? dim)
              (or (not exp-dim) (fx= dim exp-dim))
              (or (not exp-seed) (fx= seed (fxand exp-seed #x3fffffff)))
              (cond
                ((fx= mode +subbit-mode-ternary-1p58+)
                 (and (fx= len (fx+ 24 (fxquotient (fx+ dim 4) 5)))
                      (fx= ck (fxxor (%slab-checksum slab 0 20) (%slab-checksum slab 24 len)))))
                ((fx= mode +subbit-mode-turboquant-qjl+)
                 (let ((q2b (fxquotient (fx+ dim 3) 4))
                       (q1b (fxquotient (fx+ dim 7) 8)))
                   (and (fx= len (fx+ 28 q2b q1b))
                        (fx= ck (fxxor (%slab-checksum slab 0 20) (%slab-checksum slab 24 len))))))
                (else #f))))))

(def (unpack-hadamard-ternary-slab (slab : :u8vector) (seed : :fixnum))
  (if (not (and (verify-hadamard-subbit-slab slab expected-seed: seed)
                (fx= (u8vector-u32-native-ref slab 4) +subbit-mode-ternary-1p58+)))
    (values #f 'invalid-or-seed-mismatch)
    (let* ((n      (u8vector-u32-native-ref slab 8))
           (alpha  (%unpack-nonneg-fl (u8vector-u32-native-ref slab 16)))
           (pbytes (fxquotient (fx+ n 4) 5))
           (out    (make-f32vector n 0.0)))
      (let lp-b ((b 0))
        (when (fx< b pbytes)
          (let ((byte (u8vector-ref slab (fx+ 24 b)))
                (base (fx* b 5)))
            (let lp-k ((k 0) (rem byte))
              (when (and (fx< k 5) (fx< (fx+ base k) n))
                (let ((t (fxmodulo rem 3)))
                  (f32vector-set! out (fx+ base k)
                                  (cond ((fx= t 2) alpha)
                                        ((fx= t 0) (fl- alpha))
                                        (else 0.0)))
                  (lp-k (fx+ k 1) (fxquotient rem 3))))))
          (lp-b (fx+ b 1))))
      (hadamard-rademacher-unrotate! out seed n)
      (values out 'ok))))

;;; ── TurboQuant-Style 2-Bit Gaussian Lloyd-Max + 1-Bit QJL Residual (3.0 b/val) ─

;; Header (28 bytes):
;;   [0..3]   magic
;;   [4..7]   mode (`+subbit-mode-turboquant-qjl+`)
;;   [8..11]  dim (power of 2)
;;   [12..15] seed (30-bit)
;;   [16..19] rms-bits (`sigma = ||x||_2 / sqrt(dim)`)
;;   [20..23] checksum over `[0..19]` XOR `[24..end)`
;;   [24..27] res-norm-bits (`||r||_2` of quantization residual `r = y - y_hat`)
;; Payload:
;;   [28 .. 28+dim/4)            : 2-bit Lloyd-Max codes (4 per byte)
;;   [28+dim/4 .. 28+dim/4+dim/8): 1-bit QJL sign bits of `(H_d / sqrt(d)) * (D_{seed+7919} * r)`
(def (pack-turboquant-qjl-slab (x : :f32vector) (seed : :fixnum)
                               token-pos: (tok-pos 9999)
                               sink-count: (sinks 4)
                               explicit-anchor?: (anchor? #f))
  (let ((n (f32vector-length x)))
    (cond
      ((subbit-kv-anchor-protected? tok-pos sinks anchor?)
       (values #f 'anchor-sink-protected))
      ((not (power-of-two-dim? n))
       (values #f 'non-power-of-two-dim))
      ((not (%f32-all-finite? x n))
       (values #f 'non-finite-input))
      (else
       (let* ((rot (hadamard-rademacher-rotate! (%clone-f32-prefix x n) seed n))
              (l2sq (let lp ((i 0) (s 0.0))
                      (if (fx>= i n) s
                          (let ((v (f32vector-ref rot i))) (lp (fx+ i 1) (fl+ s (fl* v v)))))))
              (sigma (flsqrt (fl/ l2sq (exact->inexact n))))
              (inv-s (if (fl> sigma 1e-12) (fl/ 1.0 sigma) 0.0))
              (q2b   (fxquotient (fx+ n 3) 4))
              (q1b   (fxquotient (fx+ n 7) 8))
              (out   (make-u8vector (fx+ 28 q2b q1b) 0))
              (resid (make-f32vector n 0.0))
              (r2sq  0.0))
         ;; Stage 1: 2-bit Lloyd-Max Gaussian codebook quantization in rotated coordinates
         (let lp ((i 0))
           (when (fx< i n)
             (let* ((v   (f32vector-ref rot i))
                    (z   (fl* v inv-s))
                    (code (cond
                            ((fl< z (fl- +lloyd2-thr+)) 0)
                            ((fl< z 0.0)                1)
                            ((fl< z +lloyd2-thr+)       2)
                            (else                       3)))
                    (qval (fl* sigma
                               (cond ((fx= code 0) (fl- +lloyd2-hi+))
                                     ((fx= code 1) (fl- +lloyd2-lo+))
                                     ((fx= code 2) +lloyd2-lo+)
                                     (else         +lloyd2-hi+))))
                    (r    (fl- v qval))
                    (bi   (fx+ 28 (fxarithmetic-shift-right i 2)))
                    (sh   (fx* (fxand i 3) 2)))
               (u8vector-set! out bi (fxior (u8vector-ref out bi) (fxarithmetic-shift-left code sh)))
               (f32vector-set! resid i r)
               (set! r2sq (fl+ r2sq (fl* r r))))
             (lp (fx+ i 1))))
         ;; Stage 2: 1-bit QJL sign projection of residual `r` under independent seed `seed + 7919`
         (let ((qjl-seed (fxand (fx+ seed 7919) #x3fffffff))
               (rnorm    (flsqrt r2sq))
               (q1-off   (fx+ 28 q2b)))
           (hadamard-rademacher-rotate! resid qjl-seed n)
           (let lp ((i 0))
             (when (fx< i n)
               (when (fl>= (f32vector-ref resid i) 0.0)
                 (let ((bi (fx+ q1-off (fxarithmetic-shift-right i 3)))
                       (sh (fxand i 7)))
                   (u8vector-set! out bi (fxior (u8vector-ref out bi) (fxarithmetic-shift-left 1 sh)))))
               (lp (fx+ i 1))))
           (u8vector-u32-native-set! out 0  +subbit-magic+)
           (u8vector-u32-native-set! out 4  +subbit-mode-turboquant-qjl+)
           (u8vector-u32-native-set! out 8  n)
           (u8vector-u32-native-set! out 12 (fxand seed #x3fffffff))
           (u8vector-u32-native-set! out 16 (%pack-nonneg-fl sigma))
           (u8vector-u32-native-set! out 24 (%pack-nonneg-fl rnorm))
           (let ((ck (fxxor (%slab-checksum out 0 20) (%slab-checksum out 24 (u8vector-length out)))))
             (u8vector-u32-native-set! out 20 ck)
             (values out 'ok))))))))

(def (%unpack-turboquant-rotated (slab : :u8vector))
  (let* ((n     (u8vector-u32-native-ref slab 8))
         (sigma (%unpack-nonneg-fl (u8vector-u32-native-ref slab 16)))
         (rot   (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((bi   (fx+ 28 (fxarithmetic-shift-right i 2)))
               (sh   (fx* (fxand i 3) 2))
               (code (fxand (fxarithmetic-shift-right (u8vector-ref slab bi) sh) 3))
               (qval (fl* sigma
                          (cond ((fx= code 0) (fl- +lloyd2-hi+))
                                ((fx= code 1) (fl- +lloyd2-lo+))
                                ((fx= code 2) +lloyd2-lo+)
                                (else         +lloyd2-hi+)))))
          (f32vector-set! rot i qval))
        (lp (fx+ i 1))))
    rot))

(def (unpack-turboquant-qjl-slab (slab : :u8vector) (seed : :fixnum))
  (if (not (and (verify-hadamard-subbit-slab slab expected-seed: seed)
                (fx= (u8vector-u32-native-ref slab 4) +subbit-mode-turboquant-qjl+)))
    (values #f 'invalid-or-seed-mismatch)
    (let* ((n   (u8vector-u32-native-ref slab 8))
           (rot (%unpack-turboquant-rotated slab)))
      (hadamard-rademacher-unrotate! rot seed n)
      (values rot 'ok))))

;; Unbiased TurboQuant + 1-bit QJL inner-product estimator `<q, k_hat + r_qjl>`:
;;   1. Rotates query `q_rot = Q_seed * q`
;;   2. Computes exact Stage-1 dot `<q_rot, k_hat_rot>`
;;   3. Rotates `q_qjl = Q_{seed+7919} * q_rot`, adds QJL residual correction
;;      `(sqrt(pi/2) * ||r||_2 / sqrt(d)) * <q_qjl, sign(Q_{seed+7919} * r)>`
(def (turboquant-qjl-inner-product (q : :f32vector) (k-slab : :u8vector) (seed : :fixnum))
  (let ((n (f32vector-length q)))
    (if (not (and (verify-hadamard-subbit-slab k-slab expected-seed: seed expected-dim: n)
                  (fx= (u8vector-u32-native-ref k-slab 4) +subbit-mode-turboquant-qjl+)
                  (%f32-all-finite? q n)))
      (values #f 'invalid-or-seed-mismatch)
      (let* ((q-rot (hadamard-rademacher-rotate! (%clone-f32-prefix q n) seed n))
             (k-rot (%unpack-turboquant-rotated k-slab))
             (dot1  (let lp ((i 0) (s 0.0))
                      (if (fx>= i n) s
                          (lp (fx+ i 1) (fl+ s (fl* (f32vector-ref q-rot i) (f32vector-ref k-rot i)))))))
             (rnorm (%unpack-nonneg-fl (u8vector-u32-native-ref k-slab 24)))
             (q2b   (fxquotient (fx+ n 3) 4))
             (q1-off (fx+ 28 q2b))
             (qjl-seed (fxand (fx+ seed 7919) #x3fffffff))
             (q-qjl (hadamard-rademacher-rotate! (%clone-f32-prefix q-rot n) qjl-seed n))
             (qjl-dot (let lp ((i 0) (s 0.0))
                        (if (fx>= i n) s
                            (let* ((bi  (fx+ q1-off (fxarithmetic-shift-right i 3)))
                                   (sh  (fxand i 7))
                                   (sgn (if (fx= (fxand (fxarithmetic-shift-right (u8vector-ref k-slab bi) sh) 1) 1)
                                          1.0 -1.0)))
                              (lp (fx+ i 1) (fl+ s (fl* (f32vector-ref q-qjl i) sgn)))))))
             (corr (fl* +sqrt-half-pi+ rnorm (fl/ qjl-dot (flsqrt (exact->inexact n))))))
        (values (fl+ dot1 corr) 'ok)))))

;; Effective compression ratio vs FP16 (`2 * dim` bytes) in basis points (`10000 = 1.0x`).
(def (subbit-compression-ratio-bps (dim : :fixnum) (packed-payload-bytes : :fixnum)) => :fixnum
  (if (or (fx<= dim 0) (fx<= packed-payload-bytes 0))
    0
    (let ((fp16-bytes (fx* dim 2)))
      (:- (quotient (* fp16-bytes 10000) packed-payload-bytes) :fixnum))))
