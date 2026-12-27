;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/elastic-slab-codec
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Process-Global F16/Quad-LUT Tables, Split-Lane 64-Bit Word-Wide Sealing,
;;; `Q2_0_EMMU` Matrix Packing/Dequantization, and Row-Major AXPY Deterministic
;;; Pythagorean EoRA Residual Fit (< 400 LOC, zero C/FFI, zero hotpath alloc).

(import (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32))

(export
  +elastic-slab-block-weights+
  +elastic-slab-f32-block-bytes+
  +elastic-slab-q4-block-bytes+
  +elastic-slab-q2-block-bytes+
  +elastic-f16-to-f32-lut+
  +elastic-sym2-quad-lut+
  elastic-sym2-level-f64
  (struct-out q2-eora-matrix)
  elastic-slab-q2-bytes
  elastic-slab-q4-equiv-bytes
  elastic-slab-eora-factor-bytes
  elastic-slab-eora-rank-admissible?
  elastic-slab-select-exec-path
  elastic-slab-matrix-live-bytes
  elastic-slab-word-seal-lanes
  elastic-slab-word-seal-u8
  elastic-slab-q2-u8-seal
  verify-q2-eora-matrix-seal?
  pack-matrix-q2-0-emmu
  dequant-q2-into!
  fit-eora-residual!
  drop-eora-factors!
  dequant-q2-eora-matrix-f32)

(declare (block) (standard-bindings) (extended-bindings))

(def +elastic-slab-block-weights+   32)
(def +elastic-slab-f32-block-bytes+ 128)
(def +elastic-slab-q4-block-bytes+  18)
(def +elastic-slab-q2-block-bytes+  10)

(def +seal-fnv32-prime+   16777619)
(def +seal-fnv32-lo-seed+ 2166136261)
(def +seal-fnv32-hi-seed+ 331804471)
(def +seal-u32-mask+      #xFFFFFFFF)

(def (elastic-sym2-level-f64 (code : :fixnum)) => :flonum
  (cond ((##fx= code 0) -3.0) ((##fx= code 1) -1.0) ((##fx= code 2) 1.0) (else 3.0)))

(def +elastic-f16-to-f32-lut+
  (let ((lut (make-f32vector 65536 0.0)))
    (let lp ((h 0))
      (when (##fx< h 65536)
        (let ((exp5 (##fxand (##fxarithmetic-shift-right h 10) #x1F)))
          (##f32vector-set! lut h (if (##fx= exp5 #x1F) 0.0 (f16->f32 h))))
        (lp (##fx+ h 1))))
    lut))

(def +elastic-sym2-quad-lut+
  (let ((lut (make-f32vector 1024 0.0)))
    (let lp ((pk 0))
      (when (##fx< pk 256)
        (let ((base (##fxarithmetic-shift-left pk 2)))
          (##f32vector-set! lut base           (elastic-sym2-level-f64 (##fxand pk 3)))
          (##f32vector-set! lut (##fx+ base 1) (elastic-sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 2) 3)))
          (##f32vector-set! lut (##fx+ base 2) (elastic-sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 4) 3)))
          (##f32vector-set! lut (##fx+ base 3) (elastic-sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 6) 3))))
        (lp (##fx+ pk 1))))
    lut))

(def (elastic-slab-q2-bytes (n-blocks : :fixnum)) => :fixnum
  (fx* (fxmax 0 n-blocks) +elastic-slab-q2-block-bytes+))

(def (elastic-slab-q4-equiv-bytes (n-blocks : :fixnum)) => :fixnum
  (fx* (fxmax 0 n-blocks) +elastic-slab-q4-block-bytes+))

(def (elastic-slab-eora-factor-bytes (rows : :fixnum) (cols : :fixnum)
                                     (rank : :fixnum) (elem-bytes : :fixnum := 4)) => :fixnum
  (fx* (fxmax 0 rank) (fx* (fx+ (fxmax 0 rows) (fxmax 0 cols)) (fxmax 0 elem-bytes))))

(def (elastic-slab-eora-rank-admissible? (n-blocks : :fixnum) (rows : :fixnum) (cols : :fixnum)
                                         (rank : :fixnum) (elem-bytes : :fixnum := 4)) => :boolean
  (and (fx> rank 0)
       (fx< (fx+ (elastic-slab-q2-bytes n-blocks)
                 (elastic-slab-eora-factor-bytes rows cols rank elem-bytes))
            (elastic-slab-q4-equiv-bytes n-blocks))))

(def (elastic-slab-select-exec-path (tier : :symbol) (exact-lossless? : :boolean)
                                    (grammar-constrained? : :boolean) (seal-valid? : :boolean)) => :symbol
  (cond ((not seal-valid?) 'fail-closed)
        ((or exact-lossless? grammar-constrained?) 'exact-fp32)
        ((eq? tier 'q2-eora) 'fused-q2-eora)
        ((eq? tier 'q2-warm) 'fused-q2-warm)
        (else 'exact-fp32)))

(def (%mix-u32-lane (h : :fixnum) (v : :fixnum)) => :fixnum
  (##fxand (##fx* (##fxxor h (##fxand v +seal-u32-mask+)) +seal-fnv32-prime+) +seal-u32-mask+))

(def (elastic-slab-word-seal-lanes (lo0 : :fixnum) (hi0 : :fixnum)
                                   (buf : :u8vector) (start : :fixnum) (end : :fixnum))
  (let* ((n  (##fx- end start)) (n4 (##fx+ start (##fxand n -4))))
    (let wlp ((i start) (lo lo0) (hi hi0))
      (if (##fx< i n4)
        (let* ((w   (##fxior (##u8vector-ref buf i)
                             (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 1)) 8)
                             (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 2)) 16)
                             (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 3)) 24)))
               (lo1 (##fxand (##fx* (##fxxor lo w) +seal-fnv32-prime+) +seal-u32-mask+))
               (w2  (##fxxor (##fxior (##fxarithmetic-shift-right w 16)
                                      (##fxarithmetic-shift-left (##fxand w #xFFFF) 16)) lo1))
               (hi1 (##fxand (##fx* (##fxxor hi w2) +seal-fnv32-prime+) +seal-u32-mask+)))
          (wlp (##fx+ i 4) lo1 hi1))
        (let tlp ((j i) (tlo lo) (thi hi))
          (if (##fx>= j end) (values tlo thi)
            (let* ((b    (##u8vector-ref buf j))
                   (tlo1 (##fxand (##fx* (##fxxor tlo b) +seal-fnv32-prime+) +seal-u32-mask+))
                   (thi1 (##fxand (##fx* (##fxxor thi (##fxxor b (##fxand tlo1 #xFF))) +seal-fnv32-prime+)
                                  +seal-u32-mask+)))
              (tlp (##fx+ j 1) tlo1 thi1))))))))

(def (elastic-slab-word-seal-u8 (seed-a : :fixnum) (seed-b : :fixnum)
                                (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :integer
  (let* ((lo0 (%mix-u32-lane (%mix-u32-lane +seal-fnv32-lo-seed+ seed-a) seed-b))
         (hi0 (%mix-u32-lane (%mix-u32-lane +seal-fnv32-hi-seed+ seed-b) seed-a)))
    (let-values (((lo hi) (elastic-slab-word-seal-lanes lo0 hi0 buf start end)))
      (bitwise-ior (arithmetic-shift hi 32) lo))))

(defstruct q2-eora-matrix
  ((rows : :fixnum) (cols : :fixnum) (n-blocks : :fixnum) (rank : :fixnum)
   (q2-u8 : :u8vector) (eora-u : :t) (eora-v : :t) (seal-u64 : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#q2-eora-matrix)

(def (elastic-slab-matrix-live-bytes (qm : q2-eora-matrix)) => :fixnum
  (using (m qm :- q2-eora-matrix)
    (fx+ (u8vector-length m.q2-u8)
         (fx+ (if (f32vector? m.eora-u) (fx* (f32vector-length m.eora-u) 4) 0)
              (if (f32vector? m.eora-v) (fx* (f32vector-length m.eora-v) 4) 0)))))

(def (elastic-slab-q2-u8-seal (rows : :fixnum) (cols : :fixnum) (nb : :fixnum) (buf : :u8vector)) => :integer
  (let* ((lo0 (%mix-u32-lane (%mix-u32-lane (%mix-u32-lane +seal-fnv32-lo-seed+ rows) cols) nb))
         (hi0 (%mix-u32-lane (%mix-u32-lane (%mix-u32-lane +seal-fnv32-hi-seed+ nb) cols) rows)))
    (let-values (((lo hi) (elastic-slab-word-seal-lanes lo0 hi0 buf 0 (##u8vector-length buf))))
      (bitwise-ior (arithmetic-shift hi 32) lo))))

(def (verify-q2-eora-matrix-seal? (qm : q2-eora-matrix)) => :boolean
  (using (m qm :- q2-eora-matrix)
    (= (elastic-slab-q2-u8-seal m.rows m.cols m.n-blocks m.q2-u8) m.seal-u64)))

(def (%dot-slice-cell! (a : :f32vector) (a-off : :fixnum)
                       (b : :f32vector) (b-off : :fixnum)
                       (n : :fixnum) (accv : :f64vector)) => :void
  (##f64vector-set! accv 0 0.0)
  (let ((n4 (##fxand n -4)))
    (let lp ((i 0))
      (when (##fx< i n4)
        (let ((ai (##fx+ a-off i)) (bi (##fx+ b-off i)))
          (##f64vector-set! accv 0
            (##fl+
              (##fl+
                (##fl+
                  (##fl+ (##f64vector-ref accv 0)
                         (##fl* (##f32vector-ref a ai) (##f32vector-ref b bi)))
                  (##fl* (##f32vector-ref a (##fx+ ai 1)) (##f32vector-ref b (##fx+ bi 1))))
                (##fl* (##f32vector-ref a (##fx+ ai 2)) (##f32vector-ref b (##fx+ bi 2))))
              (##fl* (##f32vector-ref a (##fx+ ai 3)) (##f32vector-ref b (##fx+ bi 3))))))
        (lp (##fx+ i 4))))
    (let tlp ((i n4))
      (when (##fx< i n)
        (##f64vector-set! accv 0
          (##fl+ (##f64vector-ref accv 0)
                 (##fl* (##f32vector-ref a (##fx+ a-off i)) (##f32vector-ref b (##fx+ b-off i)))))
        (tlp (##fx+ i 1)))))
  (void))

(def (%axpy-slice-4x! (alpha : :flonum)
                      (x : :f32vector) (x-off : :fixnum)
                      (y : :f32vector) (y-off : :fixnum) (n : :fixnum)) => :void
  (let ((n4 (##fxand n -4)))
    (let lp ((i 0))
      (when (##fx< i n4)
        (let ((xi (##fx+ x-off i)) (yi (##fx+ y-off i)))
          (##f32vector-set! y yi (##fl+ (##f32vector-ref y yi) (##fl* alpha (##f32vector-ref x xi))))
          (##f32vector-set! y (##fx+ yi 1) (##fl+ (##f32vector-ref y (##fx+ yi 1)) (##fl* alpha (##f32vector-ref x (##fx+ xi 1)))))
          (##f32vector-set! y (##fx+ yi 2) (##fl+ (##f32vector-ref y (##fx+ yi 2)) (##fl* alpha (##f32vector-ref x (##fx+ xi 2)))))
          (##f32vector-set! y (##fx+ yi 3) (##fl+ (##f32vector-ref y (##fx+ yi 3)) (##fl* alpha (##f32vector-ref x (##fx+ xi 3))))))
        (lp (##fx+ i 4))))
    (let tlp ((i n4))
      (when (##fx< i n)
        (let ((xi (##fx+ x-off i)) (yi (##fx+ y-off i)))
          (##f32vector-set! y yi (##fl+ (##f32vector-ref y yi) (##fl* alpha (##f32vector-ref x xi)))))
        (tlp (##fx+ i 1)))))
  (void))

(def (pack-matrix-q2-0-emmu (w-f32 : :f32vector) (w-off : :fixnum)
                            (rows : :fixnum) (cols : :fixnum)) => q2-eora-matrix
  (let* ((total (fx* rows cols))
         (nb    (fxquotient (fx+ total (fx- +elastic-slab-block-weights+ 1)) +elastic-slab-block-weights+))
         (buf   (make-u8vector (fx* nb +elastic-slab-q2-block-bytes+) 0))
         (f16l  +elastic-f16-to-f32-lut+)
         (cell  (make-f64vector 3 0.0)))
    (let blk-lp ((b 0))
      (when (##fx< b nb)
        (let* ((wbase (##fx* b +elastic-slab-block-weights+))
               (obase (##fx* b +elastic-slab-q2-block-bytes+))
               (full? (##fx<= (##fx+ wbase +elastic-slab-block-weights+) total))
               (base  (##fx+ w-off wbase)))
          (##f64vector-set! cell 0 0.0)
          (if full?
            (let mlp ((j 0))
              (when (##fx< j +elastic-slab-block-weights+)
                (let ((p (##fx+ base j)))
                  (when (##fl> (##flabs (##f32vector-ref w-f32 p)) (##f64vector-ref cell 0))
                    (##f64vector-set! cell 0 (##flabs (##f32vector-ref w-f32 p))))
                  (when (##fl> (##flabs (##f32vector-ref w-f32 (##fx+ p 1))) (##f64vector-ref cell 0))
                    (##f64vector-set! cell 0 (##flabs (##f32vector-ref w-f32 (##fx+ p 1)))))
                  (when (##fl> (##flabs (##f32vector-ref w-f32 (##fx+ p 2))) (##f64vector-ref cell 0))
                    (##f64vector-set! cell 0 (##flabs (##f32vector-ref w-f32 (##fx+ p 2)))))
                  (when (##fl> (##flabs (##f32vector-ref w-f32 (##fx+ p 3))) (##f64vector-ref cell 0))
                    (##f64vector-set! cell 0 (##flabs (##f32vector-ref w-f32 (##fx+ p 3))))))
                (mlp (##fx+ j 4))))
            (let mlp ((j 0))
              (when (and (##fx< j +elastic-slab-block-weights+) (##fx< (##fx+ wbase j) total))
                (let ((p (##fx+ base j)))
                  (when (##fl> (##flabs (##f32vector-ref w-f32 p)) (##f64vector-ref cell 0))
                    (##f64vector-set! cell 0 (##flabs (##f32vector-ref w-f32 p)))))
                (mlp (##fx+ j 1)))))
          (let ((h16 (if (##fl> (##fl/ (##f64vector-ref cell 0) 3.0) 0.0)
                       (f32->f16-rn (##fl/ (##f64vector-ref cell 0) 3.0))
                       0)))
            (##f64vector-set! cell 1 (if (##fl> (##f32vector-ref f16l h16) 0.0)
                                       (##fl/ 1.0 (##f32vector-ref f16l h16))
                                       0.0))
            (##u8vector-set! buf obase (##fxand h16 #xFF))
            (##u8vector-set! buf (##fx+ obase 1) (##fxand (##fxarithmetic-shift-right h16 8) #xFF))
            (if full?
              (let byte-lp ((k 0))
                (when (##fx< k 8)
                  (let ((p (##fx+ base (##fxarithmetic-shift-left k 2))))
                    (##f64vector-set! cell 2 (##fl* (##f32vector-ref w-f32 p) (##f64vector-ref cell 1)))
                    (let ((c0 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                  (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                      (##f64vector-set! cell 2 (##fl* (##f32vector-ref w-f32 (##fx+ p 1)) (##f64vector-ref cell 1)))
                      (let ((c1 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                  (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                    (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                        (##f64vector-set! cell 2 (##fl* (##f32vector-ref w-f32 (##fx+ p 2)) (##f64vector-ref cell 1)))
                        (let ((c2 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                    (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                      (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                          (##f64vector-set! cell 2 (##fl* (##f32vector-ref w-f32 (##fx+ p 3)) (##f64vector-ref cell 1)))
                          (let ((c3 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                      (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                        (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                            (##u8vector-set! buf (##fx+ obase (##fx+ 2 k))
                              (##fxior c0 (##fxarithmetic-shift-left c1 2)
                                       (##fxarithmetic-shift-left c2 4)
                                       (##fxarithmetic-shift-left c3 6))))))))
                  (byte-lp (##fx+ k 1))))
              (let byte-lp ((k 0))
                (when (##fx< k 8)
                  (let ((j0 (##fx+ wbase (##fxarithmetic-shift-left k 2))))
                    (##f64vector-set! cell 2
                      (if (##fx< j0 total)
                        (##fl* (##f32vector-ref w-f32 (##fx+ w-off j0)) (##f64vector-ref cell 1)) 0.0))
                    (let ((c0 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                  (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                      (##f64vector-set! cell 2
                        (if (##fx< (##fx+ j0 1) total)
                          (##fl* (##f32vector-ref w-f32 (##fx+ w-off (##fx+ j0 1))) (##f64vector-ref cell 1)) 0.0))
                      (let ((c1 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                  (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                    (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                        (##f64vector-set! cell 2
                          (if (##fx< (##fx+ j0 2) total)
                            (##fl* (##f32vector-ref w-f32 (##fx+ w-off (##fx+ j0 2))) (##f64vector-ref cell 1)) 0.0))
                        (let ((c2 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                    (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                      (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                          (##f64vector-set! cell 2
                            (if (##fx< (##fx+ j0 3) total)
                              (##fl* (##f32vector-ref w-f32 (##fx+ w-off (##fx+ j0 3))) (##f64vector-ref cell 1)) 0.0))
                          (let ((c3 (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                      (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                        (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                            (##u8vector-set! buf (##fx+ obase (##fx+ 2 k))
                              (##fxior c0 (##fxarithmetic-shift-left c1 2)
                                       (##fxarithmetic-shift-left c2 4)
                                       (##fxarithmetic-shift-left c3 6))))))))
                  (byte-lp (##fx+ k 1))))))
          (blk-lp (##fx+ b 1)))))
    (make-q2-eora-matrix rows cols nb 0 buf #f #f (elastic-slab-q2-u8-seal rows cols nb buf))))

(def (dequant-q2-into! (qm : q2-eora-matrix) (out : :f32vector)) => :void
  (using (m qm :- q2-eora-matrix)
    (let ((total (fx* m.rows m.cols)) (buf m.q2-u8)
          (f16l +elastic-f16-to-f32-lut+) (qlut +elastic-sym2-quad-lut+))
      (let blk-lp ((b 0))
        (when (##fx< b m.n-blocks)
          (let* ((obase (##fx* b +elastic-slab-q2-block-bytes+))
                 (wbase (##fx* b +elastic-slab-block-weights+))
                 (h16   (##fxior (##u8vector-ref buf obase)
                                 (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8)))
                 (d     (##f32vector-ref f16l h16)))
            (if (##fx<= (##fx+ wbase +elastic-slab-block-weights+) total)
              (let byte-lp ((k 0))
                (when (##fx< k 8)
                  (let* ((pk    (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))))
                         (lbase (##fxarithmetic-shift-left pk 2))
                         (j0    (##fx+ wbase (##fxarithmetic-shift-left k 2))))
                    (##f32vector-set! out j0           (##fl* d (##f32vector-ref qlut lbase)))
                    (##f32vector-set! out (##fx+ j0 1) (##fl* d (##f32vector-ref qlut (##fx+ lbase 1))))
                    (##f32vector-set! out (##fx+ j0 2) (##fl* d (##f32vector-ref qlut (##fx+ lbase 2))))
                    (##f32vector-set! out (##fx+ j0 3) (##fl* d (##f32vector-ref qlut (##fx+ lbase 3)))))
                  (byte-lp (##fx+ k 1))))
              (let byte-lp ((k 0))
                (when (##fx< k 8)
                  (let* ((pk    (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))))
                         (lbase (##fxarithmetic-shift-left pk 2))
                         (j0    (##fx+ wbase (##fxarithmetic-shift-left k 2))))
                    (when (##fx< j0 total)
                      (##f32vector-set! out j0 (##fl* d (##f32vector-ref qlut lbase))))
                    (when (##fx< (##fx+ j0 1) total)
                      (##f32vector-set! out (##fx+ j0 1) (##fl* d (##f32vector-ref qlut (##fx+ lbase 1)))))
                    (when (##fx< (##fx+ j0 2) total)
                      (##f32vector-set! out (##fx+ j0 2) (##fl* d (##f32vector-ref qlut (##fx+ lbase 2)))))
                    (when (##fx< (##fx+ j0 3) total)
                      (##f32vector-set! out (##fx+ j0 3) (##fl* d (##f32vector-ref qlut (##fx+ lbase 3))))))
                  (byte-lp (##fx+ k 1))))))
          (blk-lp (##fx+ b 1))))))
  (void))

(def (%normalize-f32-cell! (v : :f32vector) (n : :fixnum) (accv : :f64vector)) => :boolean
  (%dot-slice-cell! v 0 v 0 n accv)
  (let ((n2 (##f64vector-ref accv 0)))
    (if (##fl<= n2 1e-24) #f
      (let ((inv (##fl/ 1.0 (##flsqrt n2))) (n4 (##fxand n -4)))
        (let lp ((i 0))
          (when (##fx< i n4)
            (##f32vector-set! v i           (##fl* (##f32vector-ref v i) inv))
            (##f32vector-set! v (##fx+ i 1) (##fl* (##f32vector-ref v (##fx+ i 1)) inv))
            (##f32vector-set! v (##fx+ i 2) (##fl* (##f32vector-ref v (##fx+ i 2)) inv))
            (##f32vector-set! v (##fx+ i 3) (##fl* (##f32vector-ref v (##fx+ i 3)) inv))
            (lp (##fx+ i 4))))
        (let tlp ((i n4))
          (when (##fx< i n)
            (##f32vector-set! v i (##fl* (##f32vector-ref v i) inv))
            (tlp (##fx+ i 1))))
        #t))))

(def (%rt-mul-u-row-major! (res : :f32vector) (u : :f32vector) (v : :f32vector)
                           (rows : :fixnum) (cols : :fixnum)) => :void
  (let zlp ((c 0)) (when (##fx< c cols) (##f32vector-set! v c 0.0) (zlp (##fx+ c 1))))
  (let rlp ((r 0))
    (when (##fx< r rows)
      (let ((ur (##f32vector-ref u r)))
        (when (not (##fl= ur 0.0)) (%axpy-slice-4x! ur res (##fx* r cols) v 0 cols)))
      (rlp (##fx+ r 1))))
  (void))

(def (%matvec-res-cell! (res : :f32vector) (x : :f32vector) (x-off : :fixnum) (out : :f32vector)
                        (rows : :fixnum) (cols : :fixnum) (accv : :f64vector)) => :void
  (let ((c4 (##fxand cols -4)))
    (let rlp ((r 0))
      (when (##fx< r rows)
        (let ((ro (##fx* r cols)))
          (##f64vector-set! accv 0 0.0)
          (let clp ((c 0))
            (when (##fx< c c4)
              (let ((ri (##fx+ ro c)) (xi (##fx+ x-off c)))
                (##f64vector-set! accv 0
                  (##fl+
                    (##fl+
                      (##fl+
                        (##fl+ (##f64vector-ref accv 0)
                               (##fl* (##f32vector-ref res ri) (##f32vector-ref x xi)))
                        (##fl* (##f32vector-ref res (##fx+ ri 1)) (##f32vector-ref x (##fx+ xi 1))))
                      (##fl* (##f32vector-ref res (##fx+ ri 2)) (##f32vector-ref x (##fx+ xi 2))))
                    (##fl* (##f32vector-ref res (##fx+ ri 3)) (##f32vector-ref x (##fx+ xi 3))))))
              (clp (##fx+ c 4))))
          (let tlp ((c c4))
            (when (##fx< c cols)
              (##f64vector-set! accv 0
                (##fl+ (##f64vector-ref accv 0)
                       (##fl* (##f32vector-ref res (##fx+ ro c)) (##f32vector-ref x (##fx+ x-off c)))))
              (tlp (##fx+ c 1))))
          (##f32vector-set! out r (##f64vector-ref accv 0)))
        (rlp (##fx+ r 1)))))
  (void))

(def (%orthog-against-prev-cell! (u : :f32vector) (um : :f32vector)
                                 (rows : :fixnum) (rk : :fixnum) (actual : :fixnum)
                                 (accv : :f64vector)) => :void
  (let glp ((p 0))
    (when (##fx< p actual)
      (##f64vector-set! accv 0 0.0)
      (let dlp ((r 0))
        (when (##fx< r rows)
          (##f64vector-set! accv 0
            (##fl+ (##f64vector-ref accv 0)
                   (##fl* (##f32vector-ref u r)
                          (##f32vector-ref um (##fx+ (##fx* r rk) p)))))
          (dlp (##fx+ r 1))))
      (let ((proj (##f64vector-ref accv 0)))
        (let slp ((r 0))
          (when (##fx< r rows)
            (##f32vector-set! u r (##fl- (##f32vector-ref u r)
                                         (##fl* proj (##f32vector-ref um (##fx+ (##fx* r rk) p)))))
            (slp (##fx+ r 1)))))
      (glp (##fx+ p 1))))
  (void))

(def (fit-eora-residual! (qm : q2-eora-matrix) (w-f32 : :f32vector) (w-off : :fixnum)
                         (req-rank : :fixnum) iters: (iters 3) enforce-q4-bound?: (enforce-q4? #f)
                         scratch-res: (scratch-res #f)) => :fixnum
  (using (m qm :- q2-eora-matrix)
    (let* ((rows m.rows) (cols m.cols) (total (fx* rows cols))
           (q2-b  (u8vector-length m.q2-u8))
           (lim-b (if enforce-q4? (elastic-slab-q4-equiv-bytes m.n-blocks) (fx* total 4)))
           (rk    (let clamp ((r (fxmin req-rank (fxmin rows cols))))
                    (cond ((fx<= r 0) 0)
                          ((fx< (fx+ q2-b (elastic-slab-eora-factor-bytes rows cols r 4)) lim-b) r)
                          (else (clamp (fx- r 1)))))))
      (if (fx<= rk 0)
        (begin (set! m.rank 0) (set! m.eora-u #f) (set! m.eora-v #f) 0)
        (let ((res (if (and (f32vector? scratch-res) (fx>= (f32vector-length scratch-res) total))
                     scratch-res (make-f32vector total 0.0)))
              (um   (make-f32vector (fx* rows rk) 0.0))
              (vm   (make-f32vector (fx* rk cols) 0.0))
              (u-c  (make-f32vector rows 0.0))
              (v-c  (make-f32vector cols 0.0))
              (accv (make-f64vector 2 0.0)))
          (dequant-q2-into! qm res)
          (##f64vector-set! accv 1 0.0)
          (let* ((c4 (##fxand cols -4))
                 (init-best-r
                  (let rlp ((r 0) (br 0))
                    (if (##fx>= r rows) br
                      (let ((ro (##fx* r cols)))
                        (##f64vector-set! accv 0 0.0)
                        (let clp ((c 0))
                          (when (##fx< c c4)
                            (let ((ri (##fx+ ro c)) (wi (##fx+ w-off (##fx+ ro c))))
                              (##f32vector-set! res ri           (##fl- (##f32vector-ref w-f32 wi)           (##f32vector-ref res ri)))
                              (##f32vector-set! res (##fx+ ri 1) (##fl- (##f32vector-ref w-f32 (##fx+ wi 1)) (##f32vector-ref res (##fx+ ri 1))))
                              (##f32vector-set! res (##fx+ ri 2) (##fl- (##f32vector-ref w-f32 (##fx+ wi 2)) (##f32vector-ref res (##fx+ ri 2))))
                              (##f32vector-set! res (##fx+ ri 3) (##fl- (##f32vector-ref w-f32 (##fx+ wi 3)) (##f32vector-ref res (##fx+ ri 3))))
                              (##f64vector-set! accv 0
                                (##fl+
                                  (##fl+
                                    (##fl+
                                      (##fl+ (##f64vector-ref accv 0)
                                             (##fl* (##f32vector-ref res ri) (##f32vector-ref res ri)))
                                      (##fl* (##f32vector-ref res (##fx+ ri 1)) (##f32vector-ref res (##fx+ ri 1))))
                                    (##fl* (##f32vector-ref res (##fx+ ri 2)) (##f32vector-ref res (##fx+ ri 2))))
                                  (##fl* (##f32vector-ref res (##fx+ ri 3)) (##f32vector-ref res (##fx+ ri 3))))))
                            (clp (##fx+ c 4))))
                        (let tlp ((c c4))
                          (when (##fx< c cols)
                            (let ((ri (##fx+ ro c)) (wi (##fx+ w-off (##fx+ ro c))))
                              (##f32vector-set! res ri (##fl- (##f32vector-ref w-f32 wi) (##f32vector-ref res ri)))
                              (##f64vector-set! accv 0
                                (##fl+ (##f64vector-ref accv 0)
                                       (##fl* (##f32vector-ref res ri) (##f32vector-ref res ri)))))
                            (tlp (##fx+ c 1))))
                        (if (##fl> (##f64vector-ref accv 0) (##f64vector-ref accv 1))
                          (begin (##f64vector-set! accv 1 (##f64vector-ref accv 0))
                                 (rlp (##fx+ r 1) r))
                          (rlp (##fx+ r 1) br)))))))
            (let klp ((k 0) (actual 0) (best-r init-best-r))
              (if (fx>= k rk)
                (begin (set! m.rank actual)
                       (set! m.eora-u (if (fx> actual 0) um #f))
                       (set! m.eora-v (if (fx> actual 0) vm #f))
                       actual)
                (if (##fl<= (##f64vector-ref accv 1) 1e-18)
                  (klp rk actual best-r)
                  (begin
                    (%matvec-res-cell! res res (##fx* best-r cols) u-c rows cols accv)
                    (let itlp ((it 0))
                      (when (##fx< it (fxmax 1 iters))
                        (%normalize-f32-cell! u-c rows accv)
                        (%rt-mul-u-row-major! res u-c v-c rows cols)
                        (%matvec-res-cell! res v-c 0 u-c rows cols accv)
                        (%orthog-against-prev-cell! u-c um rows rk actual accv)
                        (itlp (##fx+ it 1))))
                    (if (not (%normalize-f32-cell! u-c rows accv))
                      (klp rk actual best-r)
                      (begin
                        (%rt-mul-u-row-major! res u-c v-c rows cols)
                        (let rlp ((r 0))
                          (when (##fx< r rows)
                            (##f32vector-set! um (##fx+ (##fx* r rk) actual) (##f32vector-ref u-c r))
                            (rlp (##fx+ r 1))))
                        (subf32vector-move! v-c 0 cols vm (##fx* actual cols))
                        (if (fx< (fx+ k 1) rk)
                          (begin
                            (##f64vector-set! accv 1 0.0)
                            (let ((next-best-r
                                   (let rlp ((r 0) (br 0))
                                     (if (##fx>= r rows) br
                                       (let ((ro (##fx* r cols)) (ur (##f32vector-ref u-c r)))
                                         (when (not (##fl= ur 0.0))
                                           (%axpy-slice-4x! (##fl- ur) v-c 0 res ro cols))
                                         (%dot-slice-cell! res ro res ro cols accv)
                                         (if (##fl> (##f64vector-ref accv 0) (##f64vector-ref accv 1))
                                           (begin (##f64vector-set! accv 1 (##f64vector-ref accv 0))
                                                  (rlp (##fx+ r 1) r))
                                           (rlp (##fx+ r 1) br)))))))
                              (klp (##fx+ k 1) (##fx+ actual 1) next-best-r)))
                          (klp (##fx+ k 1) (##fx+ actual 1) best-r))))))))))))))

(def (drop-eora-factors! (qm : q2-eora-matrix)) => :fixnum
  (using (m qm :- q2-eora-matrix)
    (let ((freed (fx+ (if (f32vector? m.eora-u) (fx* (f32vector-length m.eora-u) 4) 0)
                      (if (f32vector? m.eora-v) (fx* (f32vector-length m.eora-v) 4) 0))))
      (set! m.rank 0) (set! m.eora-u #f) (set! m.eora-v #f) freed)))

(def (dequant-q2-eora-matrix-f32 (qm : q2-eora-matrix)) => :f32vector
  (using (m qm :- q2-eora-matrix)
    (let* ((rows m.rows) (cols m.cols) (out (make-f32vector (fx* rows cols) 0.0)))
      (dequant-q2-into! qm out)
      (when (and (fx> m.rank 0) (f32vector? m.eora-u) (f32vector? m.eora-v))
        (let ((um m.eora-u) (vm m.eora-v) (rk m.rank)
              (ustr (fxquotient (f32vector-length m.eora-u) rows)))
          (let rlp ((r 0))
            (when (##fx< r rows)
              (let ((ro (##fx* r cols)) (uo (##fx* r ustr)))
                (let klp ((k 0))
                  (when (##fx< k rk)
                    (%axpy-slice-4x! (##f32vector-ref um (##fx+ uo k)) vm (##fx* k cols) out ro cols)
                    (klp (##fx+ k 1)))))
              (rlp (##fx+ r 1))))))
      out)))
