;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/elastic-slab-lut-core
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Process-Global F16/Quad-LUT Tables, Split-Lane 64-Bit Word-Wide Sealing, and
;;; `Q2_0_EMMU` Matrix Packing / Dequantization Core (< 400 LOC, zero C/FFI).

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
  dequant-q2-into!)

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
                       (f32->f16-rn (##fl/ (##f64vector-ref cell 0) 3.0)) 0)))
            (##f64vector-set! cell 1 (if (##fl> (##f32vector-ref f16l h16) 0.0)
                                       (##fl/ 1.0 (##f32vector-ref f16l h16)) 0.0))
            (##u8vector-set! buf obase (##fxand h16 #xFF))
            (##u8vector-set! buf (##fx+ obase 1) (##fxand (##fxarithmetic-shift-right h16 8) #xFF))
            (let byte-lp ((k 0))
              (when (##fx< k 8)
                (let ((j0 (##fx+ wbase (##fxarithmetic-shift-left k 2))))
                  (let qlp ((q 0) (pk 0))
                    (if (##fx>= q 4)
                      (##u8vector-set! buf (##fx+ obase (##fx+ 2 k)) pk)
                      (let ((jq (##fx+ j0 q)))
                        (##f64vector-set! cell 2
                          (if (##fx< jq total)
                            (##fl* (##f32vector-ref w-f32 (##fx+ w-off jq)) (##f64vector-ref cell 1)) 0.0))
                        (let ((c (if (##fl< (##f64vector-ref cell 2) -2.0) 0
                                   (if (##fl< (##f64vector-ref cell 2) 0.0) 1
                                     (if (##fl< (##f64vector-ref cell 2) 2.0) 2 3)))))
                          (qlp (##fx+ q 1) (##fxior pk (##fxarithmetic-shift-left c (##fx* q 2)))))))))
                (byte-lp (##fx+ k 1)))))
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
                    (when (##fx< j0 total) (##f32vector-set! out j0 (##fl* d (##f32vector-ref qlut lbase))))
                    (when (##fx< (##fx+ j0 1) total) (##f32vector-set! out (##fx+ j0 1) (##fl* d (##f32vector-ref qlut (##fx+ lbase 1)))))
                    (when (##fx< (##fx+ j0 2) total) (##f32vector-set! out (##fx+ j0 2) (##fl* d (##f32vector-ref qlut (##fx+ lbase 2)))))
                    (when (##fx< (##fx+ j0 3) total) (##f32vector-set! out (##fx+ j0 3) (##fl* d (##f32vector-ref qlut (##fx+ lbase 3))))))
                  (byte-lp (##fx+ k 1))))))
          (blk-lp (##fx+ b 1))))))
  (void))
