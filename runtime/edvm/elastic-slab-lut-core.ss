;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/elastic-slab-lut-core
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Process-Global F16/Quad-LUT Tables, Split-Lane 64-Bit Word-Wide Sealing, and
;;; `Q2_0_EMMU` Matrix Packing / Dequantization Core (< 400 LOC, zero C/FFI).

(import (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops host-little-endian?))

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
                                   (buf : :u8vector) (start : :fixnum) (end : :fixnum)
                                   (opt-u32 #f))
  (let* ((n       (##fx- end start))
         (nb      (##fxarithmetic-shift-right n 10))
         (blk-end (##fx+ start (##fxarithmetic-shift-left nb 10))))
    (let-values (((lo1 hi1)
                  (if (##fx> nb 0)
                    (let* ((u32 (if (and (u32vector? opt-u32) (##fx>= (##u32vector-length opt-u32) 256))
                                  opt-u32
                                  (make-u32vector 256 0)))
                           (u32-cap-blks (##fxarithmetic-shift-right (##u32vector-length u32) 8)))
                      (let seg ((pos start) (rem nb) (lo lo0) (hi hi0))
                        (if (##fx<= rem 0)
                          (values lo hi)
                          (let* ((take-b     (if (##fx< rem u32-cap-blks) rem u32-cap-blks))
                                 (take-bytes (##fxarithmetic-shift-left take-b 10))
                                 (take-words (##fxarithmetic-shift-left take-b 8)))
                            (if host-little-endian?
                              (##subu8vector-move! buf pos (##fx+ pos take-bytes) u32 0)
                              (let fill ((wi 0))
                                (when (##fx< wi take-words)
                                  (let ((bi (##fx+ pos (##fxarithmetic-shift-left wi 2))))
                                    (##u32vector-set! u32 wi
                                      (##fxior (##u8vector-ref buf bi)
                                               (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ bi 1)) 8)
                                               (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ bi 2)) 16)
                                               (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ bi 3)) 24))))
                                  (fill (##fx+ wi 1)))))
                            (let blp ((b 0) (blo lo) (bhi hi))
                              (if (##fx>= b take-b)
                                (seg (##fx+ pos take-bytes) (##fx- rem take-b) blo bhi)
                                (let* ((w0   (##fxarithmetic-shift-left b 8))
                                       (wend (##fx+ w0 256)))
                                  (let lp ((i w0)
                                           (h0 blo) (h1 bhi)
                                           (h2 (##fxxor blo #x9E3779B9)) (h3 (##fxxor bhi #x85EBCA6B))
                                           (h4 (##fxxor blo #xC2B2AE35)) (h5 (##fxxor bhi #x27D4EB2F))
                                           (h6 (##fxxor blo #x165667B1)) (h7 (##fxxor bhi #x94D049BB)))
                                    (if (##fx< i wend)
                                      (lp (##fx+ i 32)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h0 (##u32vector-ref u32 i))             (##u32vector-ref u32 (##fx+ i 8)))  (##u32vector-ref u32 (##fx+ i 16))) (##u32vector-ref u32 (##fx+ i 24))) +seal-fnv32-prime+) +seal-u32-mask+)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h1 (##u32vector-ref u32 (##fx+ i 1)))   (##u32vector-ref u32 (##fx+ i 9)))  (##u32vector-ref u32 (##fx+ i 17))) (##u32vector-ref u32 (##fx+ i 25))) +seal-fnv32-prime+) +seal-u32-mask+)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h2 (##u32vector-ref u32 (##fx+ i 2)))   (##u32vector-ref u32 (##fx+ i 10))) (##u32vector-ref u32 (##fx+ i 18))) (##u32vector-ref u32 (##fx+ i 26))) +seal-fnv32-prime+) +seal-u32-mask+)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h3 (##u32vector-ref u32 (##fx+ i 3)))   (##u32vector-ref u32 (##fx+ i 11))) (##u32vector-ref u32 (##fx+ i 19))) (##u32vector-ref u32 (##fx+ i 27))) +seal-fnv32-prime+) +seal-u32-mask+)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h4 (##u32vector-ref u32 (##fx+ i 4)))   (##u32vector-ref u32 (##fx+ i 12))) (##u32vector-ref u32 (##fx+ i 20))) (##u32vector-ref u32 (##fx+ i 28))) +seal-fnv32-prime+) +seal-u32-mask+)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h5 (##u32vector-ref u32 (##fx+ i 5)))   (##u32vector-ref u32 (##fx+ i 13))) (##u32vector-ref u32 (##fx+ i 21))) (##u32vector-ref u32 (##fx+ i 29))) +seal-fnv32-prime+) +seal-u32-mask+)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h6 (##u32vector-ref u32 (##fx+ i 6)))   (##u32vector-ref u32 (##fx+ i 14))) (##u32vector-ref u32 (##fx+ i 22))) (##u32vector-ref u32 (##fx+ i 30))) +seal-fnv32-prime+) +seal-u32-mask+)
                                          (##fxand (##fx* (##fxxor (##fx+ (##fxxor (##fx+ h7 (##u32vector-ref u32 (##fx+ i 7)))   (##u32vector-ref u32 (##fx+ i 15))) (##u32vector-ref u32 (##fx+ i 23))) (##u32vector-ref u32 (##fx+ i 31))) +seal-fnv32-prime+) +seal-u32-mask+))
                                      (let* ((a0  (##fxand (##fx* (##fxxor h0 h4) +seal-fnv32-prime+) +seal-u32-mask+))
                                             (a1  (##fxand (##fx* (##fxxor h1 h5) +seal-fnv32-prime+) +seal-u32-mask+))
                                             (a2  (##fxand (##fx* (##fxxor h2 h6) +seal-fnv32-prime+) +seal-u32-mask+))
                                             (a3  (##fxand (##fx* (##fxxor h3 h7) +seal-fnv32-prime+) +seal-u32-mask+))
                                             (nlo (##fxand (##fx* (##fxxor a0 (##fxxor a2 (##fxarithmetic-shift-right a2 16))) +seal-fnv32-prime+) +seal-u32-mask+))
                                             (nhi (##fxand (##fx* (##fxxor a1 (##fxxor a3 (##fxarithmetic-shift-right a3 16))) +seal-fnv32-prime+) +seal-u32-mask+)))
                                        (blp (##fx+ b 1) nlo nhi)))))))))))
                    (values lo0 hi0))))
      (let* ((rem-n (##fx- end blk-end))
             (n4    (##fx+ blk-end (##fxand rem-n -4))))
        (let wlp ((i blk-end) (lo lo1) (hi hi1))
          (if (##fx< i n4)
            (let* ((w   (##fxior (##u8vector-ref buf i)
                                 (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 1)) 8)
                                 (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 2)) 16)
                                 (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 3)) 24)))
                   (lo2 (##fxand (##fx* (##fxxor lo w) +seal-fnv32-prime+) +seal-u32-mask+))
                   (w2  (##fxxor (##fxior (##fxarithmetic-shift-right w 16)
                                          (##fxarithmetic-shift-left (##fxand w #xFFFF) 16)) lo2))
                   (hi2 (##fxand (##fx* (##fxxor hi w2) +seal-fnv32-prime+) +seal-u32-mask+)))
              (wlp (##fx+ i 4) lo2 hi2))
            (let tlp ((j i) (tlo lo) (thi hi))
              (if (##fx>= j end) (values tlo thi)
                (let* ((b    (##u8vector-ref buf j))
                       (tlo2 (##fxand (##fx* (##fxxor tlo b) +seal-fnv32-prime+) +seal-u32-mask+))
                       (thi2 (##fxand (##fx* (##fxxor thi (##fxxor b (##fxand tlo2 #xFF))) +seal-fnv32-prime+)
                                      +seal-u32-mask+)))
                  (tlp (##fx+ j 1) tlo2 thi2))))))))))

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

(def (elastic-slab-q2-u8-seal (rows : :fixnum) (cols : :fixnum) (nb : :fixnum) (buf : :u8vector)
                              (opt-u32 #f)) => :integer
  (let* ((lo0 (%mix-u32-lane (%mix-u32-lane (%mix-u32-lane +seal-fnv32-lo-seed+ rows) cols) nb))
         (hi0 (%mix-u32-lane (%mix-u32-lane (%mix-u32-lane +seal-fnv32-hi-seed+ nb) cols) rows)))
    (let-values (((lo hi) (elastic-slab-word-seal-lanes lo0 hi0 buf 0 (##u8vector-length buf) opt-u32)))
      (bitwise-ior (arithmetic-shift hi 32) lo))))

(def (verify-q2-eora-matrix-seal? (qm : q2-eora-matrix) (opt-u32 #f)) => :boolean
  (using (m qm :- q2-eora-matrix)
    (= (elastic-slab-q2-u8-seal m.rows m.cols m.n-blocks m.q2-u8 opt-u32) m.seal-u64)))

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
