;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Executable Reference Oracles, 27B Memory Budget Solver, and
;;; Algebraic Kernel Lowering Descriptor for `Looped-Qwen3.8-27B` + `PTQ1_0`
;;; (`1.75` bpw) + Blockwise Signed FWHT Hadamard (`models/looped-depth/oracles.ss`).
;;;
;;; Typed AOT Single Source of Truth compiling cleanly
;;; into BOTH the Yuanxu `Models.looped-depth` mount AND AOT Actor-Fanout binaries!

(export looped-27b-memory-budget-mb
        qwen35-hybrid-cow-budget-mb
        ptq1-quantize-block-oracle
        ptq1-dequant-block-oracle
        ptq1-lut-equivalence-oracle
        fwht-block-oracle
        qwen35-gdn-v-perm-oracle
        qwen35-attn-qg-split-gate-oracle
        qwen35-partial-rope-oracle
        workspace-entry-oracle
        cross-pass-mixer-oracle
        loop-cd-hidden-oracle
        emit-ptq1-kernel-descriptor)

;; Analytical 27B memory budget solver (MB) for 32 GB macOS planning:
;;   - 24.35B backbone + 2.54B embed/lm-head in `weight-dtype`
;;   - ~240 MB `ckpt_200.safetensors` F32 adapter (0 base weight duplication)
;;   - Pass-indexed KV+DeltaNet active COW arena blocks (`kv-blocks`)
(def (looped-27b-memory-budget-mb (weight-dtype : :symbol)
                                  (max-passes : :fixnum)
                                  (kv-blocks : :fixnum))
  => :fixnum
  (when (or (fx<= max-passes 0) (fx< kv-blocks 0))
    (error "looped-27b-memory-budget-mb: invalid max-passes or kv-blocks" max-passes kv-blocks))
  (let* ((base-mb
          (cond
           ((eq? weight-dtype 'ptq1_0)  5930)  ;; 1.75 bpw exact Ternary Bonsai 2.5 27B
           ((eq? weight-dtype 'mxfp4)  14600)  ;; 4.25 bpw OCP MXFP4
           ((eq? weight-dtype 'q4_0)   15400)  ;; 4.50 bpw Q4_0
           ((eq? weight-dtype 'q8_0)   28900)  ;; 8.50 bpw Q8_0
           (else                       54000)));; FP16/BF16
         (adapter-mb (if (> max-passes 1) 240 0))
         (gqa-layers (+ 16 (* (- max-passes 1) 4)))
         (kv-mb (quotient (* kv-blocks gqa-layers 16 2 1024 2) (* 1024 1024)))
         (ssm-and-scratch-mb (+ 180 (* (- max-passes 1) 45))))
    (+ base-mb adapter-mb kv-mb ssm-and-scratch-mb)))

;; Exact live `Qwen3.5` / `Looped-Qwen3.8-27B` Pass-Indexed Hybrid COW budget (MB):
;; Models the real `Ternary-Bonsai-2.5-27B-PTQ1_0.gguf` (5,716 MiB / 5.99 GB) +
;; `v3.1/ckpt_200.safetensors` (240 MiB / 251 MB) + `hybrid-blocks` COW slabs
;; where each 64B-aligned block holds `48 + 12*(T-1)` DeltaNet recurrent snapshots
;; (`48*128*128*4 + 4*10240*4 = 3,309,568 B` each) and `16 + 4*(T-1)` GQA KV slabs
;; (`tpb * 2 * 1024 * 2 B` each): ~153.62 MB/block at T=1, ~230.44 MB/block at T=3 (`tpb=64`).
(def (qwen35-hybrid-cow-budget-mb (weight-dtype : :symbol)
                                  (max-passes : :fixnum)
                                  (hybrid-blocks : :fixnum)
                                  (tpb : :fixnum))
  => :fixnum
  (when (or (fx<= max-passes 0) (fx< hybrid-blocks 0) (fx<= tpb 0))
    (error "qwen35-hybrid-cow-budget-mb: invalid budget parameters" max-passes hybrid-blocks tpb))
  (let* ((base-mb
          (cond
           ((eq? weight-dtype 'ptq1_0)  5716)
           ((eq? weight-dtype 'mxfp4)  14600)
           ((eq? weight-dtype 'q4_0)   15400)
           ((eq? weight-dtype 'q8_0)   28900)
           (else                       54000)))
         (adapter-mb (if (> max-passes 1) 240 0))
         (ssm-slots (+ 48 (* (- max-passes 1) 12)))
         (gqa-slots (+ 16 (* (- max-passes 1) 4)))
         (ssm-snap-bytes (+ (* 48 128 128 4) (* 4 (+ (* 2 16 128) (* 48 128)) 4)))
         (gqa-slab-bytes (* tpb 2 (* 4 256) 2))
         (block-bytes (+ (* ssm-slots ssm-snap-bytes) (* gqa-slots gqa-slab-bytes)))
         (cow-mb (quotient (* hybrid-blocks block-bytes) (* 1024 1024))))
    (+ base-mb adapter-mb cow-mb)))

;;; =========================================================================
;;; Pure Scheme Executable Reference Oracles (Bit-Exact Single Source of Truth)
;;; =========================================================================

(def %pow3 '#(1 3 9 27 81))

(def (f32->f16-bits (x : :real)) => :fixnum
  (let ((xf (exact->inexact x)))
    (unless (finite? xf)
      (error "f32->f16-bits: input must be finite" x))
    (cond
     ((<= xf 0.0) 0)
     (else
      (let* ((e-raw (inexact->exact (floor (/ (log xf) (log 2.0)))))
             (exp16 (+ e-raw 15)))
        (cond
         ((<= exp16 0) 0)
         ((>= exp16 31) #x7bff)
         (else
          (let* ((scaled (/ xf (expt 2.0 e-raw)))
                 (mant (inexact->exact (round (* (- scaled 1.0) 1024.0)))))
            (if (>= mant 1024)
              (if (>= (+ exp16 1) 31)
                #x7bff
                (bitwise-ior (arithmetic-shift (+ exp16 1) 10) 0))
              (bitwise-ior (arithmetic-shift exp16 10) mant))))))))))

(def (f16-bits->f32 (bits : :fixnum)) => :flonum
  (let ((sign (if (not (= (bitwise-and bits #x8000) 0)) -1.0 1.0))
        (exp  (bitwise-and (arithmetic-shift bits -10) #x1f))
        (mant (bitwise-and bits #x3ff)))
    (cond
     ((= exp 0) (* sign (expt 2.0 -14) (/ (exact->inexact mant) 1024.0)))
     ((= exp 31) 0.0)
     (else (* sign (expt 2.0 (- exp 15)) (+ 1.0 (/ (exact->inexact mant) 1024.0)))))))

;; Pure Scheme `PTQ1_0` 128-element -> 28-byte ternary block encoder.
(def (ptq1-quantize-block-oracle (x128 : :vector)) => :vector
  (unless (= (vector-length x128) 128)
    (error "ptq1-quantize-block-oracle requires 128-element vector" (vector-length x128)))
  (let* ((amax (let lp ((i 0) (m 0.0))
                 (if (= i 128) m
                   (let ((xi (vector-ref x128 i)))
                     (unless (and (real? xi) (finite? (exact->inexact xi)))
                       (error "ptq1-quantize-block-oracle: non-finite element" i xi))
                     (lp (+ i 1) (max m (abs (exact->inexact xi))))))))
         (d-bits (f32->f16-bits amax))
         (d (f16-bits->f32 d-bits))
         (inv-d (if (> d 0.0) (/ 1.0 d) 0.0))
         (out (make-vector 28 0))
         (qtrit (lambda (idx)
                  (let ((v (* (exact->inexact (vector-ref x128 idx)) inv-d)))
                    (cond ((> v 0.5) 2) ((< v -0.5) 0) (else 1))))))
    (let m-lp ((m 0))
      (when (< m 16)
        (let ((q (let n-lp ((n 0) (acc 0))
                   (if (= n 5) acc
                     (n-lp (+ n 1) (+ (* acc 3) (qtrit (+ m (* n 16)))))))))
          (vector-set! out m (quotient (+ (* q 256) 242) 243)))
        (m-lp (+ m 1))))
    (let m-lp ((m 0))
      (when (< m 8)
        (let ((q (let n-lp ((n 0) (acc 0))
                   (if (= n 5) acc
                     (n-lp (+ n 1) (+ (* acc 3) (qtrit (+ 80 m (* n 8)))))))))
          (vector-set! out (+ 16 m) (quotient (+ (* q 256) 242) 243)))
        (m-lp (+ m 1))))
    (let h-lp ((h 0))
      (when (< h 2)
        (let* ((q0 (let n-lp ((n 0) (acc 0))
                     (if (= n 4) acc
                       (n-lp (+ n 1) (+ (* acc 3) (qtrit (+ 120 h (* n 2))))))))
               (q (* q0 3)))
          (vector-set! out (+ 24 h) (quotient (+ (* q 256) 242) 243)))
        (h-lp (+ h 1))))
    (vector-set! out 26 (bitwise-and d-bits #xff))
    (vector-set! out 27 (bitwise-and (arithmetic-shift d-bits -8) #xff))
    out))

;; Pure Scheme `PTQ1_0` 28-byte -> 128-element ternary block decoder.
(def (ptq1-dequant-block-oracle (b28 : :vector)) => :vector
  (unless (= (vector-length b28) 28)
    (error "ptq1-dequant-block-oracle requires 28-byte vector" (vector-length b28)))
  (let chk ((i 0))
    (when (< i 28)
      (let ((b (vector-ref b28 i)))
        (unless (and (fixnum? b) (fx>= b 0) (fx<= b 255))
          (error "ptq1-dequant-block-oracle: byte out of [0,255]" i b)))
      (chk (+ i 1))))
  (let* ((d-bits (bitwise-ior (vector-ref b28 26) (arithmetic-shift (vector-ref b28 27) 8)))
         (d (f16-bits->f32 d-bits))
         (y (make-vector 128 0.0))
         (decode-one (lambda (byte-q n)
                       (let* ((q (bitwise-and (* byte-q (vector-ref %pow3 n)) #xff))
                              (t (- (arithmetic-shift (* q 3) -8) 1)))
                         (* (exact->inexact t) d)))))
    (let n-lp ((n 0))
      (when (< n 5)
        (let m-lp ((m 0))
          (when (< m 16)
            (vector-set! y (+ (* n 16) m) (decode-one (vector-ref b28 m) n))
            (m-lp (+ m 1))))
        (n-lp (+ n 1))))
    (let n-lp ((n 0))
      (when (< n 5)
        (let m-lp ((m 0))
          (when (< m 8)
            (vector-set! y (+ 80 (* n 8) m) (decode-one (vector-ref b28 (+ 16 m)) n))
            (m-lp (+ m 1))))
        (n-lp (+ n 1))))
    (let n-lp ((n 0))
      (when (< n 4)
        (let h-lp ((h 0))
          (when (< h 2)
            (vector-set! y (+ 120 (* n 2) h) (decode-one (vector-ref b28 (+ 24 h)) n))
            (h-lp (+ h 1))))
        (n-lp (+ n 1))))
    y))

;; Pure Scheme blockwise signed Fast Walsh-Hadamard Transform (`fwht`).
(def (fwht-block-oracle (x : :vector) (signs : :vector) (block : :fixnum) (inverse? : :boolean))
  => :vector
  (let* ((w (vector-length x)))
    (when (or (<= w 0) (<= block 0) (not (= (bitwise-and block (- block 1)) 0))
              (not (= (modulo w block) 0)) (not (= (vector-length signs) w)))
      (error "invalid fwht geometry" w block (vector-length signs)))
    (let chk ((i 0))
      (when (< i w)
        (let ((s (vector-ref signs i)))
          (unless (and (real? s) (finite? (exact->inexact s)) (= (abs (exact->inexact s)) 1.0))
            (error "fwht-block-oracle: sign must be +1 or -1" i s)))
        (chk (+ i 1))))
    (let* ((out (make-vector w 0.0))
           (inv-sqrt (/ 1.0 (sqrt (exact->inexact block)))))
    (let cp ((i 0))
      (when (< i w)
        (let ((xi (exact->inexact (vector-ref x i))))
          (vector-set! out i (if inverse? xi (* xi (exact->inexact (vector-ref signs i))))))
        (cp (+ i 1))))
    (let blk-lp ((base 0))
      (when (< base w)
        (let len-lp ((len 1))
          (when (< len block)
            (let ((step (* len 2)))
              (let i-lp ((i 0))
                (when (< i block)
                  (let j-lp ((j 0))
                    (when (< j len)
                      (let* ((ia (+ base i j))
                             (ib (+ ia len))
                             (a (vector-ref out ia))
                             (b (vector-ref out ib)))
                        (vector-set! out ia (+ a b))
                        (vector-set! out ib (- a b)))
                      (j-lp (+ j 1))))
                  (i-lp (+ i step)))))
            (len-lp (* len 2))))
        (let sc-lp ((k 0))
          (when (< k block)
            (vector-set! out (+ base k) (* (vector-ref out (+ base k)) inv-sqrt))
            (sc-lp (+ k 1))))
        (blk-lp (+ base block))))
    (when inverse?
      (let sp ((i 0))
        (when (< i w)
          (vector-set! out i (* (vector-ref out i) (exact->inexact (vector-ref signs i))))
          (sp (+ i 1)))))
    out)))

(def (vec-rms-norm (v : :vector) (w : :vector) (eps : :flonum)) => :vector
  (let ((n (vector-length v)))
    (when (or (fx<= n 0) (not (fx= (vector-length w) n)) (not (finite? eps)) (< eps 0.0))
      (error "vec-rms-norm: invalid vector geometry or eps" n (vector-length w) eps))
    (let* ((ssq (let lp ((i 0) (acc 0.0))
                  (if (= i n) acc
                    (let ((x (exact->inexact (vector-ref v i))))
                      (lp (+ i 1) (+ acc (* x x)))))))
           (inv (/ 1.0 (sqrt (+ (/ ssq (exact->inexact n)) eps))))
           (out (make-vector n 0.0)))
      (let lp ((i 0))
        (when (< i n)
          (vector-set! out i (* (exact->inexact (vector-ref v i)) inv (exact->inexact (vector-ref w i))))
          (lp (+ i 1))))
      out)))

(def (vec-rms (v : :vector) (eps : :flonum)) => :flonum
  (let ((n (vector-length v)))
    (when (or (fx<= n 0) (not (finite? eps)) (< eps 0.0))
      (error "vec-rms: invalid vector length or eps" n eps))
    (let ((ssq (let lp ((i 0) (acc 0.0))
                 (if (= i n) acc
                   (let ((x (exact->inexact (vector-ref v i))))
                     (lp (+ i 1) (+ acc (* x x))))))))
      (sqrt (+ (/ ssq (exact->inexact n)) eps)))))

(def (matvec-nt (x : :vector) (w-flat : :vector) (rows : :fixnum) (cols : :fixnum)) => :vector
  (let ((out (make-vector rows 0.0)))
    (let r-lp ((r 0))
      (when (< r rows)
        (let ((base (* r cols)))
          (vector-set! out r
            (let c-lp ((c 0) (acc 0.0))
              (if (= c cols) acc
                (c-lp (+ c 1)
                      (+ acc (* (exact->inexact (vector-ref x c))
                                (exact->inexact (vector-ref w-flat (+ base c))))))))))
        (r-lp (+ r 1))))
    out))

;; Pure Scheme exact `WorkspaceEntry` oracle (`Looped-Qwen3.8-27B` §3.2).
(def (workspace-entry-oracle (anchor : :vector) (s-prev : :vector)
                             (norm-s : :vector) (norm-a : :vector)
                             (entry-a : :vector) (entry-b : :vector)
                             (gs-eff : :vector) (gm-eff : :vector))
  => :vector
  (let* ((H (vector-length anchor))
         (two-h (* 2 H)))
    (when (or (<= H 0)
              (not (= (vector-length s-prev) H))
              (not (= (vector-length norm-s) H))
              (not (= (vector-length norm-a) H))
              (not (= (vector-length gs-eff) H))
              (not (= (vector-length gm-eff) H))
              (<= (vector-length entry-a) 0)
              (not (= (modulo (vector-length entry-a) two-h) 0)))
      (error "workspace-entry-oracle: invalid vector dimensions" H (vector-length entry-a)))
    (let ((R (quotient (vector-length entry-a) two-h)))
      (unless (= (vector-length entry-b) (* H R))
        (error "workspace-entry-oracle: entry-b length mismatch" (vector-length entry-b) (* H R)))
      (let* ((ns (vec-rms-norm s-prev norm-s 1e-5))
             (na (vec-rms-norm anchor norm-a 1e-5))
             (scale (/ (vec-rms anchor 1e-6) (vec-rms ns 1e-6)))
             (cat (make-vector two-h 0.0))
             (out (make-vector H 0.0)))
        (let lp ((i 0))
          (when (< i H)
            (vector-set! cat i (vector-ref ns i))
            (vector-set! cat (+ H i) (vector-ref na i))
            (lp (+ i 1))))
        (let* ((lat (matvec-nt cat entry-a R two-h))
               (delta (matvec-nt lat entry-b H R)))
          (let lp ((i 0))
            (when (< i H)
              (let* ((ai (exact->inexact (vector-ref anchor i)))
                     (sh (* (vector-ref ns i) scale)))
                (vector-set! out i
                  (+ ai
                     (* (exact->inexact (vector-ref gs-eff i)) (- sh ai))
                     (* (exact->inexact (vector-ref gm-eff i)) (vector-ref delta i)))))
              (lp (+ i 1)))))
        out))))

;; Pure Scheme exact `CrossPassMixer` oracle (`Looped-Qwen3.8-27B` §3.3).
(def (cross-pass-mixer-oracle (x : :vector) (m-prev : :vector)
                              (norm-w : :vector) (mix-a : :vector) (mix-b : :vector)
                              (one-plus-dk : :vector) (g-eff : :vector))
  => :vector
  (let ((H (vector-length x)))
    (when (or (<= H 0)
              (not (= (vector-length m-prev) H))
              (not (= (vector-length norm-w) H))
              (not (= (vector-length one-plus-dk) H))
              (not (= (vector-length g-eff) H))
              (<= (vector-length mix-a) 0)
              (not (= (modulo (vector-length mix-a) H) 0)))
      (error "cross-pass-mixer-oracle: invalid vector dimensions" H (vector-length mix-a)))
    (let ((R (quotient (vector-length mix-a) H)))
      (unless (= (vector-length mix-b) (* H R))
        (error "cross-pass-mixer-oracle: mix-b length mismatch" (vector-length mix-b) (* H R)))
      (let* ((u (vec-rms-norm m-prev norm-w 1e-5))
             (lat (matvec-nt u mix-a R H))
             (delta (matvec-nt lat mix-b H R))
             (out (make-vector H 0.0)))
        (let lp ((i 0))
          (when (< i H)
            (vector-set! out i
              (+ (* (exact->inexact (vector-ref x i)) (exact->inexact (vector-ref one-plus-dk i)))
                 (* (exact->inexact (vector-ref g-eff i)) (vector-ref delta i))))
            (lp (+ i 1))))
        out))))

;; Pure Scheme exact `LoopCD-Hidden` contrastive exit oracle (`Looped-Qwen3.8-27B` §3.4).
(def (loop-cd-hidden-oracle (s-final : :vector) (s-ref : :vector)
                            (omega : :real) (rms-match? : :boolean))
  => :vector
  (let* ((H (vector-length s-final))
         (om (exact->inexact omega)))
    (when (or (<= H 0) (not (= (vector-length s-ref) H)) (not (finite? om)))
      (error "loop-cd-hidden-oracle: invalid vector dimensions or omega" H (vector-length s-ref) omega))
    (let ((raw (make-vector H 0.0)))
      (let lp ((i 0))
        (when (< i H)
          (let ((sf (exact->inexact (vector-ref s-final i)))
                (sr (exact->inexact (vector-ref s-ref i))))
            (vector-set! raw i (+ sf (* om (- sf sr)))))
          (lp (+ i 1))))
      (if (not rms-match?)
        raw
        (let* ((sc (/ (vec-rms s-final 1e-6) (vec-rms raw 1e-6)))
               (out (make-vector H 0.0)))
          (let lp ((i 0))
            (when (< i H)
              (vector-set! out i (* (vector-ref raw i) sc))
              (lp (+ i 1))))
          out)))))

;; Exhaustive pure Scheme oracle for the 256-entry `PTQ1_0` Constant-LUT table
;; (`shaders_ptq1_fast.h`): verifies all 256 packed bytes x 5 trit positions
;; (1,280 entries) stay strictly in {-1, 0, +1}, AND all 243 base-3 states
;; `0..242` round-trip bit-exactly through `pack(idx) = (idx * 256 + 242) / 243`.
(def (ptq1-lut-equivalence-oracle) => :boolean
  (let ((decode-trit (lambda (byte-q p)
                       (let ((q (bitwise-and (* byte-q (vector-ref %pow3 p)) #xff)))
                         (- (arithmetic-shift (* q 3) -8) 1)))))
    (if (and
         ;; 1. Every byte 0..255 x pass 0..4 decodes into {-1, 0, +1}
         (let b-lp ((x 0))
           (if (= x 256) #t
             (if (let p-lp ((p 0))
                   (if (= p 5) #t
                     (let ((t (decode-trit x p)))
                       (and (or (= t -1) (= t 0) (= t 1))
                            (p-lp (+ p 1))))))
               (b-lp (+ x 1))
               #f)))
         ;; 2. Every 5-trit base-3 tuple idx in 0..242 round-trips bit-identically
         (let i-lp ((idx 0))
           (if (= idx 243) #t
             (let ((packed (quotient (+ (* idx 256) 242) 243)))
               (and (< packed 256)
                    (= (decode-trit packed 0) (- (quotient idx 81) 1))
                    (= (decode-trit packed 1) (- (modulo (quotient idx 27) 3) 1))
                    (= (decode-trit packed 2) (- (modulo (quotient idx 9) 3) 1))
                    (= (decode-trit packed 3) (- (modulo (quotient idx 3) 3) 1))
                    (= (decode-trit packed 4) (- (modulo idx 3) 1))
                    (i-lp (+ idx 1)))))))
      #t #f)))

;; Pure Scheme oracle for `Qwen3.5` grouped DeltaNet V-head permutation:
;;   to-grouped? = #t: GGML tiled [r, k_h, d_v] -> HuggingFace grouped [k_h, r, d_v]
;;   to-grouped? = #f: HuggingFace grouped [k_h, r, d_v] -> GGML tiled [r, k_h, d_v]
(def (qwen35-gdn-v-perm-oracle (v : :vector) (n-k : :fixnum) (n-v : :fixnum)
                               (d-v : :fixnum) (to-grouped? : :boolean))
  => :vector
  (when (or (<= n-k 0) (<= n-v 0) (<= d-v 0)
            (not (= (modulo n-v n-k) 0))
            (not (= (vector-length v) (* n-v d-v))))
    (error "invalid qwen35 gdn-v-perm geometry" (vector-length v) n-k n-v d-v))
  (let* ((rep (quotient n-v n-k))
         (out (make-vector (* n-v d-v) 0.0)))
    (let k-lp ((k 0))
      (when (< k n-k)
        (let r-lp ((r 0))
          (when (< r rep)
            (let* ((tiled-h (+ (* r n-k) k))
                   (grp-h   (+ (* k rep) r))
                   (src-h   (if to-grouped? tiled-h grp-h))
                   (dst-h   (if to-grouped? grp-h tiled-h)))
              (let d-lp ((d 0))
                (when (< d d-v)
                  (vector-set! out (+ (* dst-h d-v) d)
                               (exact->inexact (vector-ref v (+ (* src-h d-v) d))))
                  (d-lp (+ d 1)))))
            (r-lp (+ r 1))))
        (k-lp (+ k 1))))
    out))

;; Pure Scheme oracle for `Qwen3.5` interleaved `[Q, Gate]` output-gated attention:
;; Extracts `Gate` from `qg` (`2 * n_heads * head_dim`) and computes `attn_out * sigmoid(Gate)`.
(def (qwen35-attn-qg-split-gate-oracle (qg : :vector) (attn-out : :vector)
                                       (n-heads : :fixnum) (head-dim : :fixnum))
  => :vector
  (let ((q-dim (* n-heads head-dim)))
    (when (or (<= n-heads 0) (<= head-dim 0)
              (not (= (vector-length qg) (* 2 q-dim)))
              (not (= (vector-length attn-out) q-dim)))
      (error "invalid qwen35 qg split/gate geometry" (vector-length qg) (vector-length attn-out) q-dim))
    (let ((out (make-vector q-dim 0.0)))
      (let h-lp ((h 0))
        (when (< h n-heads)
          (let d-lp ((d 0))
            (when (< d head-dim)
              (let* ((dst (+ (* h head-dim) d))
                     (g   (exact->inexact (vector-ref qg (+ (* (+ (* 2 h) 1) head-dim) d))))
                     (sig (/ 1.0 (+ 1.0 (exp (- g)))))
                     (ao  (exact->inexact (vector-ref attn-out dst))))
                (vector-set! out dst (* ao sig)))
              (d-lp (+ d 1))))
          (h-lp (+ h 1))))
      out)))

;; Pure Scheme oracle for `Qwen3.5` NeoX partial RoPE:
;; Rotates `[0 .. rope-dim - 1]` and preserves `[rope-dim .. head-dim - 1]` bit-identically.
(def (qwen35-partial-rope-oracle (vec : :vector) (head-dim : :fixnum)
                                 (rope-dim : :fixnum) (pos : :fixnum) (theta : :real))
  => :vector
  (let ((th (exact->inexact theta)))
    (when (or (<= head-dim 0) (< rope-dim 0) (> rope-dim head-dim)
              (not (= (modulo rope-dim 2) 0))
              (not (= (vector-length vec) head-dim))
              (< pos 0)
              (not (finite? th))
              (<= th 0.0))
      (error "invalid qwen35 partial-rope geometry" (vector-length vec) head-dim rope-dim pos theta))
    (let* ((half (quotient rope-dim 2))
           (out (make-vector head-dim 0.0))
           (pf (exact->inexact pos)))
      (let i-lp ((i 0))
        (when (< i half)
          (let* ((ang (* pf (expt th (/ (- (* 2.0 (exact->inexact i))) (exact->inexact rope-dim)))))
                 (c (cos ang))
                 (s (sin ang))
                 (x0 (exact->inexact (vector-ref vec i)))
                 (x1 (exact->inexact (vector-ref vec (+ i half)))))
            (vector-set! out i (- (* x0 c) (* x1 s)))
            (vector-set! out (+ i half) (+ (* x0 s) (* x1 c))))
          (i-lp (+ i 1))))
      (let tail-lp ((d rope-dim))
        (when (< d head-dim)
          (vector-set! out d (exact->inexact (vector-ref vec d)))
          (tail-lp (+ d 1))))
      out)))

;; Scheme-owned algebraic kernel lowering descriptor (Single Source of Truth
;; describing the `PTQ1_0` superblock schedule across CPU SIMD, Metal LUT/AMX, CUDA).
(def (emit-ptq1-kernel-descriptor (backend : :symbol)) => :list
  `((dtype . ptq1_0)
    (ggml-type-id . 143)
    (block-elems . 128)
    (block-bytes . 28)
    (bits-per-weight . 1.75)
    (stages . ((16 5 0) (8 5 80) (2 4 120)))
    (scale-offset-bytes . 26)
    (scale-dtype . f16)
    (constant-lut-entries . 256)
    (zero-ulp-invariant . #t)
    (backend . ,backend)
    (tile-schedule
     . ,(cond
         ((eq? backend 'cpu)   '((1row 1 128) (4row 4 128) (4b4n 4 4 128)))
         ((eq? backend 'metal) '((fast-lut-b1 1 16 128) (fast-lut-b4 4 8 128)
                                 (1sg-8x16 8 16 32) (16x64 16 64 32) (32x64 32 64 32) (64x64 64 64 32)))
         ((eq? backend 'cuda)  '((matvec-warp32 1 32 128) (tiled-smem 8 16 32)))
         (else                 '((scalar-ref 1 128)))))))
