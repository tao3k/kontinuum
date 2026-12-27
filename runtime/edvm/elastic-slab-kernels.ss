;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Vectorized Quad-LUT Low-Bit + EoRA Kernels, Process-Global F16 Decode LUT,
;;; Zero-Bignum Split-Lane 64-Bit Word-Wide Sealing, Row-Major AXPY EoRA Fit,
;;; and Tri-Backend (Metal/CUDA/Ascend) 256B Indirect MoE Dispatch Packing.
;;; Pure Gerbil Scheme, zero C/FFI, zero heap allocation on hot decode paths.

(import (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u16-le! pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 axpy-f32!))

(export
  +elastic-slab-block-weights+
  +elastic-slab-f32-block-bytes+
  +elastic-slab-q4-block-bytes+
  +elastic-slab-q2-block-bytes+
  +elastic-f16-to-f32-lut+
  +elastic-sym2-quad-lut+
  (struct-out q2-eora-matrix)
  (struct-out elastic-gpu-dispatch-plan)
  (struct-out elastic-layer-moe-tape-receipt)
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
  dequant-q2-eora-matrix-f32
  q2-eora-matvec-scalar-ref-f32!
  q2-eora-matvec-f32!
  q2-eora-matvec-batch-f32!
  elastic-slab-backend-tile-width
  elastic-slab-plan-gpu-dispatch
  elastic-slab-pack-gpu-dispatch-256b!
  elastic-slab-pack-layer-moe-tape-256b!)

(declare (block) (standard-bindings) (extended-bindings))

(def +elastic-slab-block-weights+   32)
(def +elastic-slab-f32-block-bytes+ 128)
(def +elastic-slab-q4-block-bytes+  18)
(def +elastic-slab-q2-block-bytes+  10)

(def +seal-fnv32-prime+    16777619)
(def +seal-fnv32-lo-seed+  2166136261)
(def +seal-fnv32-hi-seed+  331804471)
(def +seal-u32-mask+       #xFFFFFFFF)

;; ── Process-Global Static Decode LUTs (Zero Per-Slab Memory Overhead) ────────

(def (%sym2-level-f64 (code : :fixnum)) => :flonum
  (cond ((##fx= code 0) -3.0)
        ((##fx= code 1) -1.0)
        ((##fx= code 2)  1.0)
        (else            3.0)))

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
          (##f32vector-set! lut base             (%sym2-level-f64 (##fxand pk 3)))
          (##f32vector-set! lut (##fx+ base 1)   (%sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 2) 3)))
          (##f32vector-set! lut (##fx+ base 2)   (%sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 4) 3)))
          (##f32vector-set! lut (##fx+ base 3)   (%sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 6) 3))))
        (lp (##fx+ pk 1))))
    lut))

;; ── Formally Verified Guards (Bit-Exact with Lean 4) ─────────────────────────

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
  (cond
    ((not seal-valid?) 'fail-closed)
    ((or exact-lossless? grammar-constrained?) 'exact-fp32)
    ((eq? tier 'q2-eora) 'fused-q2-eora)
    ((eq? tier 'q2-warm) 'fused-q2-warm)
    (else 'exact-fp32)))

;; ── Zero-Bignum Split-Lane 64-Bit Word-Wide Seal ─────────────────────────────

(def (%mix-u32-lane (h : :fixnum) (v : :fixnum)) => :fixnum
  (##fxand (##fx* (##fxxor h (##fxand v +seal-u32-mask+)) +seal-fnv32-prime+) +seal-u32-mask+))

(def (elastic-slab-word-seal-lanes (lo0 : :fixnum) (hi0 : :fixnum)
                                   (buf : :u8vector) (start : :fixnum) (end : :fixnum))
  (let* ((n  (##fx- end start))
         (n4 (##fx+ start (##fxand n -4))))
    (let wlp ((i start) (lo lo0) (hi hi0))
      (if (##fx< i n4)
        (let* ((w   (##fxior (##u8vector-ref buf i)
                             (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 1)) 8)
                             (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 2)) 16)
                             (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ i 3)) 24)))
               (lo1 (##fxand (##fx* (##fxxor lo w) +seal-fnv32-prime+) +seal-u32-mask+))
               (w2  (##fxxor (##fxior (##fxarithmetic-shift-right w 16)
                                      (##fxarithmetic-shift-left (##fxand w #xFFFF) 16))
                             lo1))
               (hi1 (##fxand (##fx* (##fxxor hi w2) +seal-fnv32-prime+) +seal-u32-mask+)))
          (wlp (##fx+ i 4) lo1 hi1))
        (let tlp ((j i) (tlo lo) (thi hi))
          (if (##fx>= j end)
            (values tlo thi)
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

;; ── Pure-Scheme Low-Bit + EoRA Matrix Struct & Vectorized Codec ──────────────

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

(def (%q2-sym-code (x : :flonum) (inv-d : :flonum)) => :fixnum
  (let ((q (##fl* x inv-d)))
    (cond ((##fl< q -2.0) 0) ((##fl< q 0.0) 1) ((##fl< q 2.0) 2) (else 3))))

(def (pack-matrix-q2-0-emmu (w-f32 : :f32vector) (w-off : :fixnum)
                            (rows : :fixnum) (cols : :fixnum)) => q2-eora-matrix
  (let* ((total (fx* rows cols))
         (nb    (fxquotient (fx+ total (fx- +elastic-slab-block-weights+ 1)) +elastic-slab-block-weights+))
         (buf   (make-u8vector (fx* nb +elastic-slab-q2-block-bytes+) 0))
         (f16l  +elastic-f16-to-f32-lut+))
    (let blk-lp ((b 0))
      (when (##fx< b nb)
        (let* ((wbase (##fx* b +elastic-slab-block-weights+))
               (obase (##fx* b +elastic-slab-q2-block-bytes+))
               (mabs  (let m-lp ((j 0) (mx 0.0))
                        (if (##fx>= j +elastic-slab-block-weights+) mx
                          (let ((idx (##fx+ wbase j)))
                            (if (##fx>= idx total) mx
                              (let ((a (##flabs (##f32vector-ref w-f32 (##fx+ w-off idx)))))
                                (m-lp (##fx+ j 1) (if (##fl> a mx) a mx))))))))
               (d-raw (##fl/ mabs 3.0))
               (h16   (if (##fl> d-raw 0.0) (f32->f16-rn d-raw) 0))
               (d-f16 (##f32vector-ref f16l h16))
               (inv-d (if (##fl> d-f16 0.0) (##fl/ 1.0 d-f16) 0.0)))
          (u8-put-u16-le! buf obase h16)
          (let byte-lp ((k 0))
            (when (##fx< k 8)
              (let* ((j0 (##fx+ wbase (##fxarithmetic-shift-left k 2)))
                     (v0 (if (##fx< j0 total) (##f32vector-ref w-f32 (##fx+ w-off j0)) 0.0))
                     (v1 (if (##fx< (##fx+ j0 1) total) (##f32vector-ref w-f32 (##fx+ w-off (##fx+ j0 1))) 0.0))
                     (v2 (if (##fx< (##fx+ j0 2) total) (##f32vector-ref w-f32 (##fx+ w-off (##fx+ j0 2))) 0.0))
                     (v3 (if (##fx< (##fx+ j0 3) total) (##f32vector-ref w-f32 (##fx+ w-off (##fx+ j0 3))) 0.0)))
                (##u8vector-set! buf (##fx+ obase (##fx+ 2 k))
                  (##fxior (%q2-sym-code v0 inv-d)
                           (##fxarithmetic-shift-left (%q2-sym-code v1 inv-d) 2)
                           (##fxarithmetic-shift-left (%q2-sym-code v2 inv-d) 4)
                           (##fxarithmetic-shift-left (%q2-sym-code v3 inv-d) 6)))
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
                    (##f32vector-set! out (##fx+ j0 3) (##fl* d (##f32vector-ref qlut (##fx+ lbase 3)))))
                  (byte-lp (##fx+ k 1)))))
            (blk-lp (##fx+ b 1)))))))
  (void))

;; ── Row-Major AXPY Accelerated Deterministic Pythagorean EoRA Fit ────────────

(def (%normalize-f32! (v : :f32vector) (n : :fixnum)) => :boolean
  (let ((n2 (dot-f32 v 0 v 0 n)))
    (if (fl<= n2 1e-24)
      #f
      (let ((inv (fl/ 1.0 (flsqrt n2))))
        (let lp ((i 0))
          (when (##fx< i n) (##f32vector-set! v i (##fl* (##f32vector-ref v i) inv)) (lp (##fx+ i 1))))
        #t))))

;; Row-major `v = R^T * u` via sequential `axpy-f32!` (eliminates cache-hostile column-major scan).
(def (%rt-mul-u-row-major! (res : :f32vector) (u : :f32vector) (v : :f32vector)
                           (rows : :fixnum) (cols : :fixnum)) => :void
  (let zlp ((c 0)) (when (##fx< c cols) (##f32vector-set! v c 0.0) (zlp (##fx+ c 1))))
  (let rlp ((r 0))
    (when (##fx< r rows)
      (let ((ur (##f32vector-ref u r)))
        (when (not (##fl= ur 0.0))
          (axpy-f32! ur res (##fx* r cols) v 0 cols)))
      (rlp (##fx+ r 1))))
  (void))

(def (%orthog-against-prev! (u : :f32vector) (um : :f32vector) (rows : :fixnum) (rk : :fixnum) (actual : :fixnum)) => :void
  (let glp ((p 0))
    (when (##fx< p actual)
      (let ((proj (let dlp ((r 0) (s 0.0))
                    (if (##fx>= r rows) s
                      (dlp (##fx+ r 1) (##fl+ s (##fl* (##f32vector-ref u r)
                                                       (##f32vector-ref um (##fx+ (##fx* r rk) p)))))))))
        (let slp ((r 0))
          (when (##fx< r rows)
            (##f32vector-set! u r (##fl- (##f32vector-ref u r)
                                         (##fl* proj (##f32vector-ref um (##fx+ (##fx* r rk) p)))))
            (slp (##fx+ r 1)))))
      (glp (##fx+ p 1))))
  (void))

(def (fit-eora-residual! (qm : q2-eora-matrix) (w-f32 : :f32vector) (w-off : :fixnum)
                         (req-rank : :fixnum)
                         iters: (iters 3)
                         enforce-q4-bound?: (enforce-q4? #f)) => :fixnum
  (using (m qm :- q2-eora-matrix)
    (let* ((rows  m.rows) (cols m.cols) (total (fx* rows cols))
           (q2-b  (u8vector-length m.q2-u8))
           (lim-b (if enforce-q4? (elastic-slab-q4-equiv-bytes m.n-blocks) (fx* total 4)))
           (rk    (let clamp ((r (fxmin req-rank (fxmin rows cols))))
                    (cond ((fx<= r 0) 0)
                          ((fx< (fx+ q2-b (elastic-slab-eora-factor-bytes rows cols r 4)) lim-b) r)
                          (else (clamp (fx- r 1)))))))
      (if (fx<= rk 0)
        (begin (set! m.rank 0) (set! m.eora-u #f) (set! m.eora-v #f) 0)
        (let ((res (make-f32vector total 0.0)) (um (make-f32vector (fx* rows rk) 0.0))
              (vm  (make-f32vector (fx* rk cols) 0.0)) (u-c (make-f32vector rows 0.0))
              (v-c (make-f32vector cols 0.0)))
          (dequant-q2-into! qm res)
          (let lp ((i 0))
            (when (##fx< i total)
              (##f32vector-set! res i (##fl- (##f32vector-ref w-f32 (##fx+ w-off i)) (##f32vector-ref res i)))
              (lp (##fx+ i 1))))
          (let klp ((k 0) (actual 0))
            (if (fx>= k rk)
              (begin
                (set! m.rank actual)
                (set! m.eora-u (if (fx> actual 0) um #f))
                (set! m.eora-v (if (fx> actual 0) vm #f))
                actual)
              (let-values (((best-r best-n2)
                            (let rlp ((r 0) (br 0) (bn 0.0))
                              (if (##fx>= r rows) (values br bn)
                                (let ((n2 (dot-f32 res (##fx* r cols) res (##fx* r cols) cols)))
                                  (if (##fl> n2 bn) (rlp (##fx+ r 1) r n2) (rlp (##fx+ r 1) br bn)))))))
                (if (fl<= best-n2 1e-18)
                  (klp rk actual)
                  (begin
                    (let rlp ((r 0))
                      (when (##fx< r rows)
                        (##f32vector-set! u-c r (dot-f32 res (##fx* r cols) res (##fx* best-r cols) cols))
                        (rlp (##fx+ r 1))))
                    (let itlp ((it 0))
                      (when (##fx< it (fxmax 1 iters))
                        (%normalize-f32! u-c rows)
                        (%rt-mul-u-row-major! res u-c v-c rows cols)
                        (let rlp ((r 0))
                          (when (##fx< r rows)
                            (##f32vector-set! u-c r (dot-f32 res (##fx* r cols) v-c 0 cols))
                            (rlp (##fx+ r 1))))
                        (%orthog-against-prev! u-c um rows rk actual)
                        (itlp (##fx+ it 1))))
                    (if (not (%normalize-f32! u-c rows))
                      (klp rk actual)
                      (begin
                        (%rt-mul-u-row-major! res u-c v-c rows cols)
                        (let rlp ((r 0))
                          (when (##fx< r rows)
                            (##f32vector-set! um (##fx+ (##fx* r rk) actual) (##f32vector-ref u-c r))
                            (rlp (##fx+ r 1))))
                        (subf32vector-move! v-c 0 cols vm (##fx* actual cols))
                        (let rlp ((r 0))
                          (when (##fx< r rows)
                            (let ((ur (##f32vector-ref u-c r)))
                              (when (not (##fl= ur 0.0))
                                (axpy-f32! (##fl- ur) v-c 0 res (##fx* r cols) cols)))
                            (rlp (##fx+ r 1))))
                        (klp (##fx+ k 1) (##fx+ actual 1))))))))))))))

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
                    (axpy-f32! (##f32vector-ref um (##fx+ uo k)) vm (##fx* k cols) out ro cols)
                    (klp (##fx+ k 1)))))
              (rlp (##fx+ r 1))))))
      out)))

;; ── Canonical Scalar Block Reference & Row-Aligned Quad-LUT Fused Matvec ─────

(def (%apply-eora-epilogue! (m : q2-eora-matrix) (x : :f32vector)
                            (out : :f32vector) (scratch-vx : :f32vector)) => :void
  (using (qm m :- q2-eora-matrix)
    (when (and (##fx> qm.rank 0) (f32vector? qm.eora-u) (f32vector? qm.eora-v))
      (let* ((rows qm.rows) (cols qm.cols) (rk qm.rank)
             (um qm.eora-u) (vm qm.eora-v) (ustr (##fxquotient (##f32vector-length um) rows)))
        (let klp ((k 0))
          (when (##fx< k rk)
            (##f32vector-set! scratch-vx k (dot-f32 vm (##fx* k cols) x 0 cols))
            (klp (##fx+ k 1))))
        (let rlp ((r 0))
          (when (##fx< r rows)
            (let ((uo (##fx* r ustr)))
              (let acc ((k 0) (s (##f32vector-ref out r)))
                (if (##fx>= k rk) (##f32vector-set! out r s)
                  (acc (##fx+ k 1)
                       (##fl+ s (##fl* (##f32vector-ref um (##fx+ uo k))
                                       (##f32vector-ref scratch-vx k)))))))
            (rlp (##fx+ r 1)))))))
  (void))

;; Canonical factored-scale scalar reference (bit-exact oracle for Quad-LUT kernel).
(def (q2-eora-matvec-scalar-ref-f32! (qm : q2-eora-matrix) (x : :f32vector)
                                     (out : :f32vector) (scratch-vx : :f32vector)) => :void
  (using (m qm :- q2-eora-matrix)
    (let ((rows m.rows) (cols m.cols) (buf m.q2-u8) (f16l +elastic-f16-to-f32-lut+))
      (if (##fx= (##fxand cols 31) 0)
        (let ((bpr (##fxarithmetic-shift-right cols 5)))
          (let rlp ((r 0))
            (when (##fx< r rows)
              (let ((b0 (##fx* r bpr)))
                (let blp ((bi 0) (acc 0.0))
                  (if (##fx>= bi bpr)
                    (##f32vector-set! out r acc)
                    (let* ((obase (##fx* (##fx+ b0 bi) +elastic-slab-q2-block-bytes+))
                           (xbase (##fxarithmetic-shift-left bi 5))
                           (h16   (##fxior (##u8vector-ref buf obase)
                                           (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8)))
                           (d     (##f32vector-ref f16l h16)))
                      (let klp ((k 0) (bdot 0.0))
                        (if (##fx>= k 8)
                          (blp (##fx+ bi 1) (##fl+ acc (##fl* d bdot)))
                          (let* ((pk (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))))
                                 (xi (##fx+ xbase (##fxarithmetic-shift-left k 2)))
                                 (s0 (##fl* (%sym2-level-f64 (##fxand pk 3)) (##f32vector-ref x xi)))
                                 (s1 (##fl* (%sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 2) 3))
                                            (##f32vector-ref x (##fx+ xi 1))))
                                 (s2 (##fl* (%sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 4) 3))
                                            (##f32vector-ref x (##fx+ xi 2))))
                                 (s3 (##fl* (%sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk 6) 3))
                                            (##f32vector-ref x (##fx+ xi 3)))))
                            (klp (##fx+ k 1) (##fl+ bdot (##fl+ (##fl+ s0 s1) (##fl+ s2 s3)))))))))))
              (rlp (##fx+ r 1)))))
        (begin
          (let zlp ((r 0)) (when (##fx< r rows) (##f32vector-set! out r 0.0) (zlp (##fx+ r 1))))
          (let blk-lp ((b 0) (r 0) (c 0))
            (when (##fx< b m.n-blocks)
              (let* ((obase (##fx* b +elastic-slab-q2-block-bytes+))
                     (h16   (##fxior (##u8vector-ref buf obase)
                                     (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8)))
                     (d     (##f32vector-ref f16l h16)))
                (let byte-lp ((k 0) (rr r) (cc c))
                  (if (##fx>= k 8) (blk-lp (##fx+ b 1) rr cc)
                    (let ((pk (##u8vector-ref buf (##fx+ obase (##fx+ 2 k)))))
                      (let sub-lp ((q 0) (cr rr) (cc2 cc))
                        (if (or (##fx>= q 4) (##fx>= cr rows)) (byte-lp (##fx+ k 1) cr cc2)
                          (let ((wv (##fl* d (%sym2-level-f64 (##fxand (##fxarithmetic-shift-right pk (##fx* q 2)) 3)))))
                            (##f32vector-set! out cr (##fl+ (##f32vector-ref out cr) (##fl* wv (##f32vector-ref x cc2))))
                            (let ((nc (##fx+ cc2 1)))
                              (if (##fx>= nc cols)
                                (sub-lp (##fx+ q 1) (##fx+ cr 1) 0)
                                (sub-lp (##fx+ q 1) cr nc))))))))))))))
      (%apply-eora-epilogue! qm x out scratch-vx)))
  (void))

;; Zero-Allocation Row-Aligned Quad-LUT Fused Low-Bit + EoRA Matvec.
(def (q2-eora-matvec-f32! (qm : q2-eora-matrix) (x : :f32vector)
                          (out : :f32vector) (scratch-vx : :f32vector)) => :void
  (using (m qm :- q2-eora-matrix)
    (let ((rows m.rows) (cols m.cols) (buf m.q2-u8)
          (f16l +elastic-f16-to-f32-lut+) (qlut +elastic-sym2-quad-lut+))
      (if (##fx= (##fxand cols 31) 0)
        (let ((bpr (##fxarithmetic-shift-right cols 5)))
          (let rlp ((r 0))
            (when (##fx< r rows)
              (let ((b0 (##fx* r bpr)))
                (let blp ((bi 0) (acc 0.0))
                  (if (##fx>= bi bpr)
                    (##f32vector-set! out r acc)
                    (let* ((obase (##fx* (##fx+ b0 bi) +elastic-slab-q2-block-bytes+))
                           (xbase (##fxarithmetic-shift-left bi 5))
                           (h16   (##fxior (##u8vector-ref buf obase)
                                           (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8)))
                           (d     (##f32vector-ref f16l h16)))
                      (let klp ((k 0) (bdot 0.0))
                        (if (##fx>= k 8)
                          (blp (##fx+ bi 1) (##fl+ acc (##fl* d bdot)))
                          (let* ((pk (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))))
                                 (lb (##fxarithmetic-shift-left pk 2))
                                 (xi (##fx+ xbase (##fxarithmetic-shift-left k 2)))
                                 (s0 (##fl* (##f32vector-ref qlut lb)             (##f32vector-ref x xi)))
                                 (s1 (##fl* (##f32vector-ref qlut (##fx+ lb 1))   (##f32vector-ref x (##fx+ xi 1))))
                                 (s2 (##fl* (##f32vector-ref qlut (##fx+ lb 2))   (##f32vector-ref x (##fx+ xi 2))))
                                 (s3 (##fl* (##f32vector-ref qlut (##fx+ lb 3))   (##f32vector-ref x (##fx+ xi 3)))))
                            (klp (##fx+ k 1) (##fl+ bdot (##fl+ (##fl+ s0 s1) (##fl+ s2 s3)))))))))))
              (rlp (##fx+ r 1)))))
        (q2-eora-matvec-scalar-ref-f32! qm x out scratch-vx))
      (when (##fx= (##fxand cols 31) 0)
        (%apply-eora-epilogue! qm x out scratch-vx))))
  (void))

;; Multi-row EoRA epilogue: reuses each `V[k,:]` and `U[r,:]` row across all `m` inputs.
(def (%apply-eora-epilogue-batch! (m : q2-eora-matrix) (xs-vec : :vector)
                                  (outs-vec : :vector) (bsz : :fixnum)) => :void
  (using (qm m :- q2-eora-matrix)
    (when (and (##fx> qm.rank 0) (f32vector? qm.eora-u) (f32vector? qm.eora-v))
      (let* ((rows qm.rows) (cols qm.cols) (rk qm.rank)
             (um qm.eora-u) (vm qm.eora-v) (ustr (##fxquotient (##f32vector-length um) rows))
             (vx-all (make-f32vector (##fx* bsz rk) 0.0)))
        (let klp ((k 0))
          (when (##fx< k rk)
            (let ((voff (##fx* k cols)))
              (let jlp ((j 0))
                (when (##fx< j bsz)
                  (##f32vector-set! vx-all (##fx+ (##fx* j rk) k)
                                    (dot-f32 vm voff (##vector-ref xs-vec j) 0 cols))
                  (jlp (##fx+ j 1)))))
            (klp (##fx+ k 1))))
        (let rlp ((r 0))
          (when (##fx< r rows)
            (let ((uo (##fx* r ustr)))
              (let jlp ((j 0))
                (when (##fx< j bsz)
                  (let ((outj (##vector-ref outs-vec j))
                        (vxo  (##fx* j rk)))
                    (let acc ((k 0) (s (##f32vector-ref outj r)))
                      (if (##fx>= k rk)
                        (##f32vector-set! outj r s)
                        (acc (##fx+ k 1)
                             (##fl+ s (##fl* (##f32vector-ref um (##fx+ uo k))
                                             (##f32vector-ref vx-all (##fx+ vxo k))))))))
                  (jlp (##fx+ j 1)))))
            (rlp (##fx+ r 1)))))))
  (void))

;; Register-unrolled 2-row Quad-LUT Q2 kernel (single Q2 block read pass, 0-ULP).
(def (%q2-matvec-2! (rows : :fixnum) (bpr : :fixnum) (buf : :u8vector)
                    (x0 : :f32vector) (x1 : :f32vector)
                    (o0 : :f32vector) (o1 : :f32vector)) => :void
  (let ((f16l +elastic-f16-to-f32-lut+) (qlut +elastic-sym2-quad-lut+))
    (let rlp ((r 0))
      (when (##fx< r rows)
        (let ((b0 (##fx* r bpr)))
          (let blp ((bi 0) (a0 0.0) (a1 0.0))
            (if (##fx>= bi bpr)
              (begin (##f32vector-set! o0 r a0) (##f32vector-set! o1 r a1))
              (let* ((obase (##fx* (##fx+ b0 bi) +elastic-slab-q2-block-bytes+))
                     (xbase (##fxarithmetic-shift-left bi 5))
                     (h16   (##fxior (##u8vector-ref buf obase)
                                     (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8)))
                     (d     (##f32vector-ref f16l h16)))
                (let klp ((k 0) (bd0 0.0) (bd1 0.0))
                  (if (##fx>= k 8)
                    (blp (##fx+ bi 1) (##fl+ a0 (##fl* d bd0)) (##fl+ a1 (##fl* d bd1)))
                    (let* ((pk (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))))
                           (lb (##fxarithmetic-shift-left pk 2))
                           (w0 (##f32vector-ref qlut lb))
                           (w1 (##f32vector-ref qlut (##fx+ lb 1)))
                           (w2 (##f32vector-ref qlut (##fx+ lb 2)))
                           (w3 (##f32vector-ref qlut (##fx+ lb 3)))
                           (xi (##fx+ xbase (##fxarithmetic-shift-left k 2)))
                           (xi1 (##fx+ xi 1)) (xi2 (##fx+ xi 2)) (xi3 (##fx+ xi 3)))
                      (klp (##fx+ k 1)
                           (##fl+ bd0 (##fl+ (##fl+ (##fl* w0 (##f32vector-ref x0 xi))
                                                    (##fl* w1 (##f32vector-ref x0 xi1)))
                                             (##fl+ (##fl* w2 (##f32vector-ref x0 xi2))
                                                    (##fl* w3 (##f32vector-ref x0 xi3)))))
                           (##fl+ bd1 (##fl+ (##fl+ (##fl* w0 (##f32vector-ref x1 xi))
                                                    (##fl* w1 (##f32vector-ref x1 xi1)))
                                             (##fl+ (##fl* w2 (##f32vector-ref x1 xi2))
                                                    (##fl* w3 (##f32vector-ref x1 xi3)))))))))))))
        (rlp (##fx+ r 1)))))
  (void))

;; Register-unrolled 4-row Quad-LUT Q2 kernel (single Q2 block read pass, 0-ULP).
(def (%q2-matvec-4! (rows : :fixnum) (bpr : :fixnum) (buf : :u8vector)
                    (x0 : :f32vector) (x1 : :f32vector) (x2 : :f32vector) (x3 : :f32vector)
                    (o0 : :f32vector) (o1 : :f32vector) (o2 : :f32vector) (o3 : :f32vector)) => :void
  (let ((f16l +elastic-f16-to-f32-lut+) (qlut +elastic-sym2-quad-lut+))
    (let rlp ((r 0))
      (when (##fx< r rows)
        (let ((b0 (##fx* r bpr)))
          (let blp ((bi 0) (a0 0.0) (a1 0.0) (a2 0.0) (a3 0.0))
            (if (##fx>= bi bpr)
              (begin (##f32vector-set! o0 r a0) (##f32vector-set! o1 r a1)
                     (##f32vector-set! o2 r a2) (##f32vector-set! o3 r a3))
              (let* ((obase (##fx* (##fx+ b0 bi) +elastic-slab-q2-block-bytes+))
                     (xbase (##fxarithmetic-shift-left bi 5))
                     (h16   (##fxior (##u8vector-ref buf obase)
                                     (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8)))
                     (d     (##f32vector-ref f16l h16)))
                (let klp ((k 0) (bd0 0.0) (bd1 0.0) (bd2 0.0) (bd3 0.0))
                  (if (##fx>= k 8)
                    (blp (##fx+ bi 1)
                         (##fl+ a0 (##fl* d bd0)) (##fl+ a1 (##fl* d bd1))
                         (##fl+ a2 (##fl* d bd2)) (##fl+ a3 (##fl* d bd3)))
                    (let* ((pk (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))))
                           (lb (##fxarithmetic-shift-left pk 2))
                           (w0 (##f32vector-ref qlut lb))
                           (w1 (##f32vector-ref qlut (##fx+ lb 1)))
                           (w2 (##f32vector-ref qlut (##fx+ lb 2)))
                           (w3 (##f32vector-ref qlut (##fx+ lb 3)))
                           (xi (##fx+ xbase (##fxarithmetic-shift-left k 2)))
                           (xi1 (##fx+ xi 1)) (xi2 (##fx+ xi 2)) (xi3 (##fx+ xi 3)))
                      (klp (##fx+ k 1)
                           (##fl+ bd0 (##fl+ (##fl+ (##fl* w0 (##f32vector-ref x0 xi))  (##fl* w1 (##f32vector-ref x0 xi1)))
                                             (##fl+ (##fl* w2 (##f32vector-ref x0 xi2)) (##fl* w3 (##f32vector-ref x0 xi3)))))
                           (##fl+ bd1 (##fl+ (##fl+ (##fl* w0 (##f32vector-ref x1 xi))  (##fl* w1 (##f32vector-ref x1 xi1)))
                                             (##fl+ (##fl* w2 (##f32vector-ref x1 xi2)) (##fl* w3 (##f32vector-ref x1 xi3)))))
                           (##fl+ bd2 (##fl+ (##fl+ (##fl* w0 (##f32vector-ref x2 xi))  (##fl* w1 (##f32vector-ref x2 xi1)))
                                             (##fl+ (##fl* w2 (##f32vector-ref x2 xi2)) (##fl* w3 (##f32vector-ref x2 xi3)))))
                           (##fl+ bd3 (##fl+ (##fl+ (##fl* w0 (##f32vector-ref x3 xi))  (##fl* w1 (##f32vector-ref x3 xi1)))
                                             (##fl+ (##fl* w2 (##f32vector-ref x3 xi2)) (##fl* w3 (##f32vector-ref x3 xi3)))))))))))))
        (rlp (##fx+ r 1)))))
  (void))

;; General single-pass m-row Quad-LUT Q2 kernel for arbitrary group sizes (e.g. m=3,5..8+).
(def (%q2-matvec-n! (rows : :fixnum) (bpr : :fixnum) (buf : :u8vector)
                    (xs-vec : :vector) (outs-vec : :vector) (bsz : :fixnum)) => :void
  (let ((f16l +elastic-f16-to-f32-lut+) (qlut +elastic-sym2-quad-lut+)
        (accs (make-f64vector bsz 0.0)) (bdots (make-f64vector bsz 0.0)))
    (let rlp ((r 0))
      (when (##fx< r rows)
        (let ((b0 (##fx* r bpr)))
          (let z0 ((j 0)) (when (##fx< j bsz) (##f64vector-set! accs j 0.0) (z0 (##fx+ j 1))))
          (let blp ((bi 0))
            (if (##fx>= bi bpr)
              (let wr ((j 0))
                (when (##fx< j bsz)
                  (##f32vector-set! (##vector-ref outs-vec j) r (##f64vector-ref accs j))
                  (wr (##fx+ j 1))))
              (let* ((obase (##fx* (##fx+ b0 bi) +elastic-slab-q2-block-bytes+))
                     (xbase (##fxarithmetic-shift-left bi 5))
                     (h16   (##fxior (##u8vector-ref buf obase)
                                     (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8)))
                     (d     (##f32vector-ref f16l h16)))
                (let z1 ((j 0)) (when (##fx< j bsz) (##f64vector-set! bdots j 0.0) (z1 (##fx+ j 1))))
                (let klp ((k 0))
                  (when (##fx< k 8)
                    (let* ((pk (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))))
                           (lb (##fxarithmetic-shift-left pk 2))
                           (w0 (##f32vector-ref qlut lb))
                           (w1 (##f32vector-ref qlut (##fx+ lb 1)))
                           (w2 (##f32vector-ref qlut (##fx+ lb 2)))
                           (w3 (##f32vector-ref qlut (##fx+ lb 3)))
                           (xi (##fx+ xbase (##fxarithmetic-shift-left k 2)))
                           (xi1 (##fx+ xi 1)) (xi2 (##fx+ xi 2)) (xi3 (##fx+ xi 3)))
                      (let jlp ((j 0))
                        (when (##fx< j bsz)
                          (let ((xj (##vector-ref xs-vec j)))
                            (##f64vector-set!
                              bdots j
                              (##fl+ (##f64vector-ref bdots j)
                                     (##fl+ (##fl+ (##fl* w0 (##f32vector-ref xj xi))  (##fl* w1 (##f32vector-ref xj xi1)))
                                            (##fl+ (##fl* w2 (##f32vector-ref xj xi2)) (##fl* w3 (##f32vector-ref xj xi3)))))))
                          (jlp (##fx+ j 1)))))
                    (klp (##fx+ k 1))))
                (let acc-lp ((j 0))
                  (when (##fx< j bsz)
                    (##f64vector-set! accs j (##fl+ (##f64vector-ref accs j) (##fl* d (##f64vector-ref bdots j))))
                    (acc-lp (##fx+ j 1))))
                (blp (##fx+ bi 1))))))
        (rlp (##fx+ r 1)))))
  (void))

;; Multi-Row Expert-Grouped Quad-LUT Low-Bit + EoRA Matvec (0-ULP bit-exact vs single-row).
(def (q2-eora-matvec-batch-f32! (qm : q2-eora-matrix) (xs-vec : :vector)
                                (outs-vec : :vector) (bsz : :fixnum)
                                (scratch-vx : :f32vector)) => :void
  (cond
    ((##fx<= bsz 0) (void))
    ((##fx= bsz 1)
     (q2-eora-matvec-f32! qm (##vector-ref xs-vec 0) (##vector-ref outs-vec 0) scratch-vx))
    (else
     (using (m qm :- q2-eora-matrix)
       (if (##fx= (##fxand m.cols 31) 0)
         (let ((bpr (##fxarithmetic-shift-right m.cols 5)))
           (let tile ((off 0))
             (let ((rem (##fx- bsz off)))
               (cond
                 ((##fx>= rem 4)
                  (%q2-matvec-4! m.rows bpr m.q2-u8
                                 (##vector-ref xs-vec off) (##vector-ref xs-vec (##fx+ off 1))
                                 (##vector-ref xs-vec (##fx+ off 2)) (##vector-ref xs-vec (##fx+ off 3))
                                 (##vector-ref outs-vec off) (##vector-ref outs-vec (##fx+ off 1))
                                 (##vector-ref outs-vec (##fx+ off 2)) (##vector-ref outs-vec (##fx+ off 3)))
                  (tile (##fx+ off 4)))
                 ((##fx= rem 2)
                  (%q2-matvec-2! m.rows bpr m.q2-u8 (##vector-ref xs-vec off) (##vector-ref xs-vec (##fx+ off 1))
                                 (##vector-ref outs-vec off) (##vector-ref outs-vec (##fx+ off 1))))
                 ((##fx> rem 0)
                  (if (##fx= off 0)
                    (%q2-matvec-n! m.rows bpr m.q2-u8 xs-vec outs-vec rem)
                    (let ((sub-x (make-vector rem #f)) (sub-o (make-vector rem #f)))
                      (let cp ((j 0))
                        (when (##fx< j rem)
                          (##vector-set! sub-x j (##vector-ref xs-vec (##fx+ off j)))
                          (##vector-set! sub-o j (##vector-ref outs-vec (##fx+ off j)))
                          (cp (##fx+ j 1))))
                      (%q2-matvec-n! m.rows bpr m.q2-u8 sub-x sub-o rem)))))))
           (%apply-eora-epilogue-batch! qm xs-vec outs-vec bsz))
         (let jlp ((j 0))
           (when (##fx< j bsz)
             (q2-eora-matvec-scalar-ref-f32! qm (##vector-ref xs-vec j) (##vector-ref outs-vec j) scratch-vx)
             (jlp (##fx+ j 1))))))))
  (void))

;; ── Tri-Backend (Metal/CUDA/Ascend) 256B Indirect MoE Dispatch Planner ───────

(defstruct elastic-gpu-dispatch-plan
  ((backend : :symbol) (admitted? : :boolean) (dtype-code : :fixnum)
   (eora-epilogue? : :boolean) (dispatch-count : :fixnum)
   (block-x : :fixnum) (grid-x : :fixnum) (grid-y : :fixnum)
   (rows : :fixnum) (cols : :fixnum) (eora-rank : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#elastic-gpu-dispatch-plan)

(def (elastic-slab-backend-tile-width (backend : :symbol)) => :fixnum
  (if (eq? backend 'ascend) 16 32))

(def (elastic-slab-plan-gpu-dispatch (backend : :symbol) (tier : :symbol)
                                     (rows : :fixnum) (cols : :fixnum) (eora-rank : :fixnum)
                                     (exact-lossless? : :boolean) (grammar-constrained? : :boolean)
                                     (seal-valid? : :boolean)
                                     group-size: (group-size 1)) => elastic-gpu-dispatch-plan
  (let* ((bx (elastic-slab-backend-tile-width backend))
         (gx (if (fx> rows 0) (fxquotient (fx+ rows (fx- bx 1)) bx) 0)))
    (cond
      ((or (not seal-valid?) (fx<= group-size 0))
       (make-elastic-gpu-dispatch-plan backend #f 0 #f 0 bx 0 0 rows cols 0))
      ((or exact-lossless? grammar-constrained?)
       (make-elastic-gpu-dispatch-plan backend #t 0 #f 1 bx gx group-size rows cols 0))
      ((and (eq? tier 'q2-eora) (fx> eora-rank 0))
       (make-elastic-gpu-dispatch-plan backend #t 1 #t 2 bx gx group-size rows cols eora-rank))
      ((or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
       (make-elastic-gpu-dispatch-plan backend #t 1 #f 1 bx gx group-size rows cols 0))
      (else
       (make-elastic-gpu-dispatch-plan backend #t 0 #f 1 bx gx group-size rows cols 0)))))

;; Pack 0, 1, or 2 blind 256B GPU dispatch records into `tape` starting at `rec-idx`.
(def (elastic-slab-pack-gpu-dispatch-256b! (plan : elastic-gpu-dispatch-plan)
                                           (tape : :u8vector) (rec-idx : :fixnum)
                                           (pso-main : :fixnum) (pso-eora : :fixnum)
                                           (buf-weights : :fixnum) (buf-x : :fixnum)
                                           (buf-out : :fixnum) (buf-eora-u : :fixnum)
                                           (buf-eora-v : :fixnum)
                                           layer: (layer-id 0) eid: (expert-id 0)) => :fixnum
  (using (p plan :- elastic-gpu-dispatch-plan)
    (if (or (not p.admitted?) (fx<= p.grid-y 0))
      0
      (begin
        (pack-gpu-dispatch-256b!
          tape rec-idx 1 pso-main
          p.grid-x p.grid-y 1 p.block-x 1 1
          (list (list 0 buf-weights) (list 1 buf-x) (list 2 buf-out))
          (list (list 3 p.rows) (list 4 p.cols) (list 5 p.dtype-code)
                (list 6 p.eora-rank) (list 7 layer-id) (list 8 expert-id) (list 9 p.grid-y)))
        (if p.eora-epilogue?
          (begin
            (pack-gpu-dispatch-256b!
              tape (fx+ rec-idx 1) 1 pso-eora
              p.grid-x p.grid-y 1 p.block-x 1 1
              (list (list 0 buf-eora-u) (list 1 buf-eora-v) (list 2 buf-x) (list 3 buf-out))
              (list (list 4 p.rows) (list 5 p.cols) (list 6 p.eora-rank)
                    (list 7 p.dtype-code) (list 8 layer-id) (list 9 expert-id) (list 10 p.grid-y)))
            2)
          1)))))

;; Atomic Coalesced Multi-Expert Layer Superwave 256B Tape Receipt & Packer.
;; Performs two-phase preflight (verifying all active experts are admitted and
;; total records fit within `max-records`) before writing a single byte to `tape`.
(defstruct elastic-layer-moe-tape-receipt
  ((admitted? : :boolean) (backend : :symbol) (layer : :fixnum) (k-eff : :fixnum)
   (records-emitted : :fixnum) (eora-epilogues : :fixnum)
   (exact-dispatches : :fixnum) (lowbit-dispatches : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#elastic-layer-moe-tape-receipt)

(def (elastic-slab-pack-layer-moe-tape-256b!
       (backend : :symbol) (layer : :fixnum) (chosen-eids : :list) (plans : :list)
       (tape : :u8vector) (base-rec-idx : :fixnum) (max-records : :fixnum)
       (pso-main : :fixnum) (pso-eora : :fixnum)
       (buf-weights-fn : :procedure) (buf-x : :fixnum) (buf-out : :fixnum)
       (buf-eora-u-fn : :procedure) (buf-eora-v-fn : :procedure)) => elastic-layer-moe-tape-receipt
  (let* ((k-eff (length chosen-eids)) (tape-cap (fxquotient (u8vector-length tape) 256)))
    (let preflight ((ps plans) (tot 0) (ok? (fx= k-eff (length plans))))
      (if (null? ps)
        (if (or (not ok?) (fx< base-rec-idx 0) (fx> tot max-records) (fx> (fx+ base-rec-idx tot) tape-cap))
          (make-elastic-layer-moe-tape-receipt #f backend layer k-eff 0 0 0 0)
          (let emit ((es chosen-eids) (ps2 plans) (cur base-rec-idx) (emitted 0) (eora-n 0) (exact-n 0) (low-n 0))
            (if (null? es)
              (make-elastic-layer-moe-tape-receipt #t backend layer k-eff emitted eora-n exact-n low-n)
              (let* ((eid  (car es)) (p (car ps2))
                     (nrec (elastic-slab-pack-gpu-dispatch-256b!
                             p tape cur pso-main pso-eora (buf-weights-fn eid) buf-x buf-out
                             (buf-eora-u-fn eid) (buf-eora-v-fn eid) layer: layer eid: eid))
                     (low? (fx= (elastic-gpu-dispatch-plan-dtype-code p) 1))
                     (eo?  (elastic-gpu-dispatch-plan-eora-epilogue? p)))
                (emit (cdr es) (cdr ps2) (fx+ cur nrec) (fx+ emitted nrec)
                      (if eo? (fx+ eora-n 1) eora-n) (if low? exact-n (fx+ exact-n 1))
                      (if low? (fx+ low-n 1) low-n))))))
        (let ((p (car ps)))
          (preflight (cdr ps) (fx+ tot (elastic-gpu-dispatch-plan-dispatch-count p))
                     (and ok? (elastic-gpu-dispatch-plan-admitted? p)
                          (fx> (elastic-gpu-dispatch-plan-grid-y p) 0))))))))
