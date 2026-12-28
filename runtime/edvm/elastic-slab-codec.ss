;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/elastic-slab-codec
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Row-Major AXPY Unboxed-Cell Deterministic Pythagorean EoRA Residual Fit and
;;; Full `Q2 + EoRA` Matrix Reconstruction (< 400 LOC, composing `./elastic-slab-lut-core.ss`).

(import "./elastic-slab-lut-core.ss")

(export
  (import: "./elastic-slab-lut-core.ss")
  fit-eora-residual!
  drop-eora-factors!
  dequant-q2-eora-matrix-f32)

(declare (block) (standard-bindings) (extended-bindings))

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
                          (begin (##f64vector-set! accv 1 (##f64vector-ref accv 0)) (rlp (##fx+ r 1) r))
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
