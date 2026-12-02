;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Executable Reference Oracles for Core Inference & Speculative
;;; Operators (ADR-0040 — Single Source of Truth, replacing C-only verification
;;; silos by cross-checking native C11/SIMD/Metal kernels via `c-lambda` +
;;; official `:clan/poo/testing/property` PBT).
;;;
;;; Zero `:clan/poo` and zero FFI dependency so this module compiles cleanly
;;; into BOTH Yuanxu test suites AND AOT True-SMP `gsc -O` binaries.

(export oracle-rmsnorm-f32
        oracle-swiglu-f32
        oracle-softmax-f32
        oracle-rope-neox-f32
        oracle-rope-interleaved-f32
        oracle-e8m0-to-f32
        oracle-mxfp4-e2m1-to-f32
        oracle-mxfp4-pack-e2m1
        oracle-mxfp4-quantize-block
        oracle-mxfp4-dequant-block
        oracle-spec-propose-ngram
        oracle-spec-propose-tree-branches
        oracle-spec-verify-greedy
        oracle-spec-keep-blocks)

;;; =========================================================================
;;; 1. Numerics & Normalization Oracles (Batch-Invariant Canonical Order)
;;; =========================================================================

;; Canonical batch-invariant RMSNorm: sums squares strictly in index order
;; `0 .. n-1` to guarantee 0-ULP invariance across batch sizes.
(def (oracle-rmsnorm-f32 (x : :vector) (w : :vector) (eps : :real)) => :vector
  (let ((n (vector-length x)))
    (when (or (fx<= n 0) (not (fx= (vector-length w) n)))
      (error "oracle-rmsnorm-f32 invalid geometry" n (vector-length w)))
    (let* ((eps-f (exact->inexact eps))
           (ssq (let lp ((i 0) (acc 0.0))
                  (if (fx= i n)
                    acc
                    (let ((xi (exact->inexact (vector-ref x i))))
                      (lp (fx+ i 1) (+ acc (* xi xi)))))))
           (inv (/ 1.0 (sqrt (+ (/ ssq (exact->inexact n)) eps-f))))
           (out (make-vector n 0.0)))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! out i (* (exact->inexact (vector-ref x i))
                                inv
                                (exact->inexact (vector-ref w i))))
          (lp (fx+ i 1))))
      out)))

;; Exact SwiGLU activation: `silu(gate[i]) * up[i]`.
(def (oracle-swiglu-f32 (gate : :vector) (up : :vector)) => :vector
  (let ((n (vector-length gate)))
    (when (not (fx= (vector-length up) n))
      (error "oracle-swiglu-f32 length mismatch" n (vector-length up)))
    (let ((out (make-vector n 0.0)))
      (let lp ((i 0))
        (when (fx< i n)
          (let* ((g (exact->inexact (vector-ref gate i)))
                 (u (exact->inexact (vector-ref up i)))
                 (sig (/ 1.0 (+ 1.0 (exp (- g))))))
            (vector-set! out i (* (* g sig) u)))
          (lp (fx+ i 1))))
      out)))

;; Numerically stable max-shifted softmax over finite vector `logits`.
(def (oracle-softmax-f32 (logits : :vector)) => :vector
  (let ((n (vector-length logits)))
    (when (fx<= n 0)
      (error "oracle-softmax-f32 empty vector"))
    (let* ((m (let lp ((i 1) (best (exact->inexact (vector-ref logits 0))))
                (if (fx= i n)
                  best
                  (let ((v (exact->inexact (vector-ref logits i))))
                    (lp (fx+ i 1) (if (> v best) v best))))))
           (exps (make-vector n 0.0))
           (sum (let lp ((i 0) (acc 0.0))
                  (if (fx= i n)
                    acc
                    (let ((e (exp (- (exact->inexact (vector-ref logits i)) m))))
                      (vector-set! exps i e)
                      (lp (fx+ i 1) (+ acc e))))))
           (inv (/ 1.0 sum))
           (out (make-vector n 0.0)))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! out i (* (vector-ref exps i) inv))
          (lp (fx+ i 1))))
      out)))

;; Exact NeoX (split-half) RoPE over `[0 .. rope-dim - 1]`; preserves tail
;; `[rope-dim .. head-dim - 1]` bit-identically (norm-preserving rotation).
(def (oracle-rope-neox-f32 (vec : :vector) (rope-dim : :fixnum)
                           (pos : :fixnum) (theta : :real))
  => :vector
  (let ((head-dim (vector-length vec)))
    (when (or (fx<= head-dim 0) (fx< rope-dim 0) (fx> rope-dim head-dim)
              (not (fx= (fxand rope-dim 1) 0)))
      (error "oracle-rope-neox-f32 invalid geometry" head-dim rope-dim))
    (let* ((half (fxquotient rope-dim 2))
           (out (make-vector head-dim 0.0))
           (pf (exact->inexact pos))
           (th (exact->inexact theta)))
      (let lp ((i 0))
        (when (fx< i half)
          (let* ((ang (* pf (expt th (/ (- (* 2.0 (exact->inexact i)))
                                        (exact->inexact rope-dim)))))
                 (c (cos ang))
                 (s (sin ang))
                 (x0 (exact->inexact (vector-ref vec i)))
                 (x1 (exact->inexact (vector-ref vec (fx+ i half)))))
            (vector-set! out i (- (* x0 c) (* x1 s)))
            (vector-set! out (fx+ i half) (+ (* x0 s) (* x1 c))))
          (lp (fx+ i 1))))
      (let tail ((d rope-dim))
        (when (fx< d head-dim)
          (vector-set! out d (exact->inexact (vector-ref vec d)))
          (tail (fx+ d 1))))
      out)))

;; Exact Interleaved (adjacent-pair) RoPE over `[0 .. rope-dim - 1]`.
(def (oracle-rope-interleaved-f32 (vec : :vector) (rope-dim : :fixnum)
                                  (pos : :fixnum) (theta : :real))
  => :vector
  (let ((head-dim (vector-length vec)))
    (when (or (fx<= head-dim 0) (fx< rope-dim 0) (fx> rope-dim head-dim)
              (not (fx= (fxand rope-dim 1) 0)))
      (error "oracle-rope-interleaved-f32 invalid geometry" head-dim rope-dim))
    (let* ((out (make-vector head-dim 0.0))
           (pf (exact->inexact pos))
           (th (exact->inexact theta)))
      (let lp ((i 0))
        (when (fx< i rope-dim)
          (let* ((ang (* pf (expt th (/ (- (exact->inexact i))
                                        (exact->inexact rope-dim)))))
                 (c (cos ang))
                 (s (sin ang))
                 (x0 (exact->inexact (vector-ref vec i)))
                 (x1 (exact->inexact (vector-ref vec (fx+ i 1)))))
            (vector-set! out i (- (* x0 c) (* x1 s)))
            (vector-set! out (fx+ i 1) (+ (* x0 s) (* x1 c))))
          (lp (fx+ i 2))))
      (let tail ((d rope-dim))
        (when (fx< d head-dim)
          (vector-set! out d (exact->inexact (vector-ref vec d)))
          (tail (fx+ d 1))))
      out)))

;;; =========================================================================
;;; 2. OCP Microscaling MXFP4 (`E8M0` + `FP4 E2M1`, 17 B / 32 elems) Oracle
;;;    Bit-exact mirror of `csrc/core/dtype_traits.c:207-281`.
;;; =========================================================================

(def %mxfp4-e2m1-lut
  '#(0.0 0.5 1.0 1.5 2.0 3.0 4.0 6.0
     0.0 -0.5 -1.0 -1.5 -2.0 -3.0 -4.0 -6.0))

;; Exact OCP E8M0 shared exponent decoder with fail-closed `e = 255 -> 0.0`.
(def (oracle-e8m0-to-f32 (e : :fixnum)) => :flonum
  (let ((eb (fxand e #xff)))
    (cond
     ((fx= eb 255) 0.0)
     ((fx= eb 0)   (expt 2.0 -127))
     (else         (expt 2.0 (fx- eb 127))))))

(def (oracle-mxfp4-e2m1-to-f32 (nib : :fixnum)) => :flonum
  (vector-ref %mxfp4-e2m1-lut (fxand nib #xf)))

(def (oracle-mxfp4-pack-e2m1 (v : :real)) => :fixnum
  (let ((vf (exact->inexact v)))
    (if (not (finite? vf))
      0
      (let* ((sign (if (< vf 0.0) 8 0))
             (a (abs vf))
             (code (cond
                    ((<= a 0.25) 0)
                    ((<  a 0.75) 1)
                    ((<= a 1.25) 2)
                    ((<  a 1.75) 3)
                    ((<= a 2.50) 4)
                    ((<  a 3.50) 5)
                    ((<= a 5.00) 6)
                    (else        7))))
        (if (fx= code 0) 0 (fxior sign code))))))

;; Encode 32 real elements into one 17-byte `block_mxfp4` matching
;; `kont_quantize_f32_to_mxfp4_block` (`csrc/core/dtype_traits.c:240-265`) bit-for-bit.
(def (oracle-mxfp4-quantize-block (x32 : :vector)) => :vector
  (when (not (fx= (vector-length x32) 32))
    (error "oracle-mxfp4-quantize-block requires 32-element vector" (vector-length x32)))
  (let* ((amax (let lp ((i 0) (m 0.0))
                 (if (fx= i 32)
                   m
                   (let ((xi (exact->inexact (vector-ref x32 i))))
                     (lp (fx+ i 1)
                         (if (and (finite? xi) (> (abs xi) m)) (abs xi) m))))))
         (out (make-vector 17 0)))
    (if (= amax 0.0)
      (begin
        (vector-set! out 0 127)
        out)
      (let* ((raw-exp (inexact->exact (ceiling (/ (log (/ amax 6.0)) (log 2.0)))))
             (sh-exp (cond ((fx< raw-exp -127) -127)
                           ((fx> raw-exp 125) 125)
                           (else raw-exp)))
             (e (fx+ sh-exp 127))
             (scale (oracle-e8m0-to-f32 e))
             (inv-s (if (> scale 0.0) (/ 1.0 scale) 0.0)))
        (vector-set! out 0 e)
        (let lp ((j 0))
          (when (fx< j 16)
            (let ((q0 (oracle-mxfp4-pack-e2m1 (* (exact->inexact (vector-ref x32 j)) inv-s)))
                  (q1 (oracle-mxfp4-pack-e2m1 (* (exact->inexact (vector-ref x32 (fx+ j 16))) inv-s))))
              (vector-set! out (fx+ 1 j) (fxior (fxand q0 #xf) (fxarithmetic-shift-left (fxand q1 #xf) 4))))
            (lp (fx+ j 1))))
        out))))

;; Decode one 17-byte `block_mxfp4` (`byte 0 = E8M0`, `bytes 1..16 = qs`)
;; into 32 exact FP32-equivalent flonums (`lo = [0..15]`, `hi = [16..31]`).
(def (oracle-mxfp4-dequant-block (b17 : :vector)) => :vector
  (when (not (fx= (vector-length b17) 17))
    (error "oracle-mxfp4-dequant-block requires 17-byte vector" (vector-length b17)))
  (let ((s (oracle-e8m0-to-f32 (vector-ref b17 0)))
        (out (make-vector 32 0.0)))
    (let lp ((j 0))
      (when (fx< j 16)
        (let ((qb (fxand (vector-ref b17 (fx+ 1 j)) #xff)))
          (vector-set! out j (* (oracle-mxfp4-e2m1-to-f32 (fxand qb #xf)) s))
          (vector-set! out (fx+ j 16)
                       (* (oracle-mxfp4-e2m1-to-f32 (fxarithmetic-shift-right qb 4)) s)))
        (lp (fx+ j 1))))
    out))

;;; =========================================================================
;;; 3. Speculative N-Gram, Tree Branch Proposer & Greedy Verification Oracles
;;;    Exact bit-for-bit mirror of `csrc/core/speculative.c:29-195`.
;;; =========================================================================

(def (%slice-equal? (v : :vector) (a : :fixnum) (b : :fixnum) (len : :fixnum)) => :boolean
  (let lp ((k 0))
    (cond
     ((fx= k len) #t)
     ((not (fx= (vector-ref v (fx+ a k)) (vector-ref v (fx+ b k)))) #f)
     (else (lp (fx+ k 1))))))

;; Exact reference specification of `kont_spec_propose_ngram` (`csrc/core/speculative.c`).
;; Returns a vector of proposed draft token IDs (length in `0 .. max-w`).
(def (oracle-spec-propose-ngram (history : :vector)
                                (max-w : :fixnum)
                                (min-ngram : :fixnum))
  => :vector
  (let ((hist-len (vector-length history)))
    (if (or (fx<= max-w 0) (fx< hist-len 4))
      '#()
      (let* ((min-n (if (fx< min-ngram 2) 2 min-ngram))
             (max-n (if (fx> hist-len 7) 6 (fx- hist-len 2))))
        (if (fx< max-n min-n)
          '#()
          (let n-lp ((n max-n))
            (if (fx< n min-n)
              '#()
              (let ((pat-start (fx- hist-len n))
                    (limit (fx- hist-len n)))
                (let pos-lp ((pos (fx- limit 1)))
                  (if (fx< pos 0)
                    (n-lp (fx- n 1))
                    (if (and (fx= (vector-ref history pos)
                                  (vector-ref history pat-start))
                             (fx= (vector-ref history (fx+ pos (fx- n 1)))
                                  (vector-ref history (fx+ pat-start (fx- n 1))))
                             (%slice-equal? history pos pat-start n))
                      (let* ((start (fx+ pos n))
                             (avail (fx- hist-len start)))
                        (if (fx= avail 0)
                          (pos-lp (fx- pos 1))
                          (let* ((take (if (fx< avail max-w) avail max-w))
                                 (out (make-vector take 0)))
                            (let cp ((k 0))
                              (when (fx< k take)
                                (vector-set! out k (vector-ref history (fx+ start k)))
                                (cp (fx+ k 1))))
                            out)))
                      (pos-lp (fx- pos 1)))))))))))))

;; Exact reference specification of `kont_spec_propose_tree_branches`:
;; returns a list of candidate branch vectors (at most `min(max-branches, 4)`)
;; whose leading tokens are pairwise distinct (Quint Spec #8 `invUniqueOracleWinner`).
(def (oracle-spec-propose-tree-branches (history : :vector)
                                        (max-w : :fixnum)
                                        (min-ngram : :fixnum)
                                        (max-branches : :fixnum))
  => :list
  (let ((hist-len (vector-length history)))
    (if (or (fx<= max-w 0) (fx<= max-branches 0) (fx< hist-len 4))
      '()
      (let* ((cap (if (fx> max-branches 4) 4 max-branches))
             (min-n (if (fx< min-ngram 2) 2 min-ngram))
             (max-n (if (fx> hist-len 7) 6 (fx- hist-len 2))))
        (if (fx< max-n min-n)
          '()
          (let ((seen '())
                (branches '())
                (found 0))
            (let n-lp ((n max-n))
              (when (and (fx>= n min-n) (fx< found cap))
                (let ((pat-start (fx- hist-len n))
                      (limit (fx- hist-len n)))
                  (let pos-lp ((pos (fx- limit 1)))
                    (when (and (fx>= pos 0) (fx< found cap))
                      (when (and (fx= (vector-ref history pos)
                                      (vector-ref history pat-start))
                                 (fx= (vector-ref history (fx+ pos (fx- n 1)))
                                      (vector-ref history (fx+ pat-start (fx- n 1))))
                                 (%slice-equal? history pos pat-start n))
                        (let* ((start (fx+ pos n))
                               (avail (fx- hist-len start)))
                          (when (fx> avail 0)
                            (let ((lead (vector-ref history start)))
                              (unless (memv lead seen)
                                (let* ((take (if (fx< avail max-w) avail max-w))
                                       (br (make-vector take 0)))
                                  (let cp ((k 0))
                                    (when (fx< k take)
                                      (vector-set! br k (vector-ref history (fx+ start k)))
                                      (cp (fx+ k 1))))
                                  (set! seen (cons lead seen))
                                  (set! branches (cons br branches))
                                  (set! found (fx+ found 1))))))))
                      (pos-lp (fx- pos 1)))))
                (n-lp (fx- n 1))))
            (reverse branches)))))))

;; Exact greedy 0-ULP speculative verification loop (Lean Theorem 18):
;; `oracle-tokens` has length `draft-len + 1`. Always accepts `1 .. draft-len + 1`.
(def (oracle-spec-verify-greedy (drafts : :vector) (oracle-tokens : :vector)) => :vector
  (let ((dlen (vector-length drafts)))
    (when (not (fx= (vector-length oracle-tokens) (fx+ dlen 1)))
      (error "oracle-spec-verify-greedy length mismatch" dlen (vector-length oracle-tokens)))
    (let ((acc '()))
      (let lp ((i 0))
        (let ((yi (vector-ref oracle-tokens i)))
          (set! acc (cons yi acc))
          (if (or (fx= i dlen) (not (fx= yi (vector-ref drafts i))))
            (list->vector (reverse acc))
            (lp (fx+ i 1))))))))

;; Exact COW prefix block retention formula (`csrc/core/speculative.c:192-193`):
;; `keep_blks = ceil((cur_pos + accepted) / tpb)`.
(def (oracle-spec-keep-blocks (cur-pos : :fixnum) (accepted : :fixnum) (tpb : :fixnum))
  => :fixnum
  (when (or (fx< cur-pos 0) (fx< accepted 1) (fx<= tpb 0))
    (error "oracle-spec-keep-blocks invalid args" cur-pos accepted tpb))
  (fxquotient (fx+ (fx+ cur-pos accepted) (fx- tpb 1)) tpb))
