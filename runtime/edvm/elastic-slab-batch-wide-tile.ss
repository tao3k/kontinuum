;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/elastic-slab-batch-wide-tile
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Single-Pass Wide Hoisted-LUT Quad-LUT Q2 Batch Matvec Tile (< 400 LOC,
;;; composing `./elastic-slab-row-kernels.ss`, 0-ULP bit-exact, zero spill).
;;; Uses 1-byte-per-step (`k = 0..7`, `4` hoisted weights in `cell[16..19]`)
;;; left-associated quad folding under `(declare (not safe))` to preserve exact
;;; `0-ULP` parity with `q2-eora-matvec-scalar-ref-f32!` with zero GVM flonum spill.

(import "./elastic-slab-row-kernels.ss")

(export
  (import: "./elastic-slab-row-kernels.ss")
  q2-eora-matvec-8-aligned!)

(declare (block) (standard-bindings) (extended-bindings))

(def (q2-eora-matvec-8-aligned!
       (rows : :fixnum) (bpr : :fixnum) (buf : :u8vector)
       (x0 : :f32vector) (x1 : :f32vector) (x2 : :f32vector) (x3 : :f32vector)
       (x4 : :f32vector) (x5 : :f32vector) (x6 : :f32vector) (x7 : :f32vector)
       (o0 : :f32vector) (o1 : :f32vector) (o2 : :f32vector) (o3 : :f32vector)
       (o4 : :f32vector) (o5 : :f32vector) (o6 : :f32vector) (o7 : :f32vector)
       (r-lo : :fixnum := 0) (r-hi : :fixnum := -1) (opt-cell #f)) => :void
  (declare (not safe))
  (let ((f16l +elastic-f16-to-f32-lut+) (qlut +elastic-sym2-quad-lut+)
        (hi   (if (##fx< r-hi 0) rows r-hi))
        (cell (if (and (f64vector? opt-cell) (##fx>= (##f64vector-length opt-cell) 25))
                opt-cell (make-f64vector 25 0.0))))
    (let rlp ((r r-lo))
      (when (##fx< r hi)
        (let ((b0 (##fx* r bpr)))
          (##f64vector-set! cell 0 0.0) (##f64vector-set! cell 1 0.0)
          (##f64vector-set! cell 2 0.0) (##f64vector-set! cell 3 0.0)
          (##f64vector-set! cell 4 0.0) (##f64vector-set! cell 5 0.0)
          (##f64vector-set! cell 6 0.0) (##f64vector-set! cell 7 0.0)
          (let blp ((bi 0))
            (when (##fx< bi bpr)
              (let* ((obase (##fx* (##fx+ b0 bi) +elastic-slab-q2-block-bytes+))
                     (xbase (##fxarithmetic-shift-left bi 5))
                     (h16   (##fxior (##u8vector-ref buf obase)
                                     (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase 1)) 8))))
                (##f64vector-set! cell 24 (##f32vector-ref f16l h16))
                (##f64vector-set! cell 8 0.0)  (##f64vector-set! cell 9 0.0)
                (##f64vector-set! cell 10 0.0) (##f64vector-set! cell 11 0.0)
                (##f64vector-set! cell 12 0.0) (##f64vector-set! cell 13 0.0)
                (##f64vector-set! cell 14 0.0) (##f64vector-set! cell 15 0.0)
                (let klp ((k 0))
                  (when (##fx< k 8)
                    (let* ((la0 (##fxarithmetic-shift-left (##u8vector-ref buf (##fx+ obase (##fx+ 2 k))) 2))
                           (xi  (##fx+ xbase (##fxarithmetic-shift-left k 2)))
                           (xi1 (##fx+ xi 1)) (xi2 (##fx+ xi 2)) (xi3 (##fx+ xi 3)))
                      (##f64vector-set! cell 16 (##f32vector-ref qlut la0))
                      (##f64vector-set! cell 17 (##f32vector-ref qlut (##fx+ la0 1)))
                      (##f64vector-set! cell 18 (##f32vector-ref qlut (##fx+ la0 2)))
                      (##f64vector-set! cell 19 (##f32vector-ref qlut (##fx+ la0 3)))
                      (##f64vector-set! cell 8
                        (##fl+ (##f64vector-ref cell 8)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x0 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x0 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x0 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x0 xi3))))))
                      (##f64vector-set! cell 9
                        (##fl+ (##f64vector-ref cell 9)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x1 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x1 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x1 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x1 xi3))))))
                      (##f64vector-set! cell 10
                        (##fl+ (##f64vector-ref cell 10)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x2 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x2 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x2 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x2 xi3))))))
                      (##f64vector-set! cell 11
                        (##fl+ (##f64vector-ref cell 11)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x3 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x3 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x3 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x3 xi3))))))
                      (##f64vector-set! cell 12
                        (##fl+ (##f64vector-ref cell 12)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x4 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x4 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x4 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x4 xi3))))))
                      (##f64vector-set! cell 13
                        (##fl+ (##f64vector-ref cell 13)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x5 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x5 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x5 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x5 xi3))))))
                      (##f64vector-set! cell 14
                        (##fl+ (##f64vector-ref cell 14)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x6 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x6 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x6 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x6 xi3))))))
                      (##f64vector-set! cell 15
                        (##fl+ (##f64vector-ref cell 15)
                               (##fl+ (##fl+ (##fl* (##f64vector-ref cell 16) (##f32vector-ref x7 xi))
                                             (##fl* (##f64vector-ref cell 17) (##f32vector-ref x7 xi1)))
                                      (##fl+ (##fl* (##f64vector-ref cell 18) (##f32vector-ref x7 xi2))
                                             (##fl* (##f64vector-ref cell 19) (##f32vector-ref x7 xi3)))))))
                    (klp (##fx+ k 1))))
                (##f64vector-set! cell 0 (##fl+ (##f64vector-ref cell 0) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 8))))
                (##f64vector-set! cell 1 (##fl+ (##f64vector-ref cell 1) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 9))))
                (##f64vector-set! cell 2 (##fl+ (##f64vector-ref cell 2) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 10))))
                (##f64vector-set! cell 3 (##fl+ (##f64vector-ref cell 3) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 11))))
                (##f64vector-set! cell 4 (##fl+ (##f64vector-ref cell 4) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 12))))
                (##f64vector-set! cell 5 (##fl+ (##f64vector-ref cell 5) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 13))))
                (##f64vector-set! cell 6 (##fl+ (##f64vector-ref cell 6) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 14))))
                (##f64vector-set! cell 7 (##fl+ (##f64vector-ref cell 7) (##fl* (##f64vector-ref cell 24) (##f64vector-ref cell 15)))))
              (blp (##fx+ bi 1))))
          (##f32vector-set! o0 r (##f64vector-ref cell 0))
          (##f32vector-set! o1 r (##f64vector-ref cell 1))
          (##f32vector-set! o2 r (##f64vector-ref cell 2))
          (##f32vector-set! o3 r (##f64vector-ref cell 3))
          (##f32vector-set! o4 r (##f64vector-ref cell 4))
          (##f32vector-set! o5 r (##f64vector-ref cell 5))
          (##f32vector-set! o6 r (##f64vector-ref cell 6))
          (##f32vector-set! o7 r (##f64vector-ref cell 7)))
        (rlp (##fx+ r 1)))))
  (void))
