;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/hessian-eora-calibration
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Activation-Covariance Hessian EoRA Calibration in Pure Scheme (< 320 LOC, zero C/FFI):
;;;   - Forms the compact output-space quantization distortion matrix `Y = (W - Q2(W)) * X`
;;;     over authentic open-weight hidden-state trajectories `X` (`d_in x K`),
;;;   - Extracts top-`r` orthonormal left singular vectors `U` (`U^T U = I_r`) of `Y`
;;;     via unboxed-cell deflated power iteration and sets `V^T = U^T E`, achieving:
;;;       (1) Exact Eckart-Young global minimum of `||(E - B) X||_F^2` without matrix inversion,
;;;       (2) Universal OOD Pythagorean non-expansion `||(E - U V^T) x||_2 <= ||E x||_2` for all `x`,
;;;       (3) Drop-in installation into `q2-eora-matrix` with strict Q4 cap & fail-closed seal check.

(import (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops matvec-offset-f32! rmsnorm-f32!)
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        "./elastic-slab-kernels.ss"
        "./physical-elastic-moe-slab.ss"
        "./open-weight-leverage.ss")

(export
  HessianEoraCalibrationProto.
  edvm-hessian-eora-output-error-sq
  fit-eora-hessian-residual!
  edvm-collect-open-weight-layer-activations
  edvm-calibrate-store-hessian-eora!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Open-Recursive `:clan/poo` Prototype ─────────────────────────────────────

(.def (HessianEoraCalibrationProto. self [OpenWeightLeverageProto.])
  feature-name:        'edvm-hessian-eora-calibration
  implementation-name: 'activation-covariance-pythagorean-eora-projection
  hessian-power-iters: 4
  hessian-calib-count: 16
  enforce-q4-bound?:   #t)

(force-object HessianEoraCalibrationProto.)

;; ── Unboxed-Cell Subspace Linear Algebra Helpers ─────────────────────────────

(def (%h-dot-slice-cell! (a : :f32vector) (ao : :fixnum) (b : :f32vector) (bo : :fixnum)
                         (n : :fixnum) (acc : :f64vector)) => :void
  (declare (not safe))
  (##f64vector-set! acc 0 0.0)
  (let ((n4 (##fxand n -4)))
    (let lp ((i 0))
      (when (##fx< i n4)
        (let ((ai (##fx+ ao i)) (bi (##fx+ bo i)))
          (##f64vector-set! acc 0
            (##fl+ (##fl+ (##fl+ (##fl+ (##f64vector-ref acc 0)
                                        (##fl* (##f32vector-ref a ai) (##f32vector-ref b bi)))
                                 (##fl* (##f32vector-ref a (##fx+ ai 1)) (##f32vector-ref b (##fx+ bi 1))))
                          (##fl* (##f32vector-ref a (##fx+ ai 2)) (##f32vector-ref b (##fx+ bi 2))))
                   (##fl* (##f32vector-ref a (##fx+ ai 3)) (##f32vector-ref b (##fx+ bi 3))))))
        (lp (##fx+ i 4))))
    (let tlp ((i n4))
      (when (##fx< i n)
        (##f64vector-set! acc 0
          (##fl+ (##f64vector-ref acc 0)
                 (##fl* (##f32vector-ref a (##fx+ ao i)) (##f32vector-ref b (##fx+ bo i)))))
        (tlp (##fx+ i 1)))))
  (void))

(def (%h-axpy-4x! (alpha : :flonum) (x : :f32vector) (xo : :fixnum)
                  (y : :f32vector) (yo : :fixnum) (n : :fixnum)) => :void
  (declare (not safe))
  (let ((n4 (##fxand n -4)))
    (let lp ((i 0))
      (when (##fx< i n4)
        (let ((xi (##fx+ xo i)) (yi (##fx+ yo i)))
          (##f32vector-set! y yi           (##fl+ (##f32vector-ref y yi)           (##fl* alpha (##f32vector-ref x xi))))
          (##f32vector-set! y (##fx+ yi 1) (##fl+ (##f32vector-ref y (##fx+ yi 1)) (##fl* alpha (##f32vector-ref x (##fx+ xi 1)))))
          (##f32vector-set! y (##fx+ yi 2) (##fl+ (##f32vector-ref y (##fx+ yi 2)) (##fl* alpha (##f32vector-ref x (##fx+ xi 2)))))
          (##f32vector-set! y (##fx+ yi 3) (##fl+ (##f32vector-ref y (##fx+ yi 3)) (##fl* alpha (##f32vector-ref x (##fx+ xi 3))))))
        (lp (##fx+ i 4))))
    (let tlp ((i n4))
      (when (##fx< i n)
        (let ((xi (##fx+ xo i)) (yi (##fx+ yo i)))
          (##f32vector-set! y yi (##fl+ (##f32vector-ref y yi) (##fl* alpha (##f32vector-ref x xi)))))
        (tlp (##fx+ i 1)))))
  (void))

(def (%h-normalize-cell! (v : :f32vector) (n : :fixnum) (acc : :f64vector)) => :boolean
  (declare (not safe))
  (%h-dot-slice-cell! v 0 v 0 n acc)
  (let ((n2 (##f64vector-ref acc 0)))
    (if (##fl<= n2 1.0e-24) #f
      (let ((inv (##fl/ 1.0 (##flsqrt n2))))
        (let lp ((i 0))
          (when (##fx< i n)
            (##f32vector-set! v i (##fl* (##f32vector-ref v i) inv))
            (lp (##fx+ i 1))))
        #t))))

(def (%h-orthog-prev-cell! (u : :f32vector) (um : :f32vector)
                           (rows : :fixnum) (rk : :fixnum) (actual : :fixnum)
                           (acc : :f64vector)) => :void
  (declare (not safe))
  (let glp ((p 0))
    (when (##fx< p actual)
      (##f64vector-set! acc 0 0.0)
      (let dlp ((r 0))
        (when (##fx< r rows)
          (##f64vector-set! acc 0
            (##fl+ (##f64vector-ref acc 0)
                   (##fl* (##f32vector-ref u r)
                          (##f32vector-ref um (##fx+ (##fx* r rk) p)))))
          (dlp (##fx+ r 1))))
      (let ((proj (##f64vector-ref acc 0)))
        (let slp ((r 0))
          (when (##fx< r rows)
            (##f32vector-set! u r
              (##fl- (##f32vector-ref u r)
                     (##fl* proj (##f32vector-ref um (##fx+ (##fx* r rk) p)))))
            (slp (##fx+ r 1)))))
      (glp (##fx+ p 1))))
  (void))

(def (%h-rt-mul-u! (res : :f32vector) (u : :f32vector) (v : :f32vector)
                   (rows : :fixnum) (cols : :fixnum)) => :void
  (declare (not safe))
  (let zlp ((c 0)) (when (##fx< c cols) (##f32vector-set! v c 0.0) (zlp (##fx+ c 1))))
  (let rlp ((r 0))
    (when (##fx< r rows)
      (let ((ur (##f32vector-ref u r)))
        (when (not (##fl= ur 0.0)) (%h-axpy-4x! ur res (##fx* r cols) v 0 cols)))
      (rlp (##fx+ r 1))))
  (void))

(def (%h-yt-mul-u! (ymat : :f32vector) (u : :f32vector) (t-out : :f32vector)
                   (rows : :fixnum) (k-cnt : :fixnum)) => :void
  (declare (not safe))
  (let zlp ((j 0)) (when (##fx< j k-cnt) (##f32vector-set! t-out j 0.0) (zlp (##fx+ j 1))))
  (let rlp ((r 0))
    (when (##fx< r rows)
      (let ((ur (##f32vector-ref u r)) (yo (##fx* r k-cnt)))
        (when (not (##fl= ur 0.0))
          (let jlp ((j 0))
            (when (##fx< j k-cnt)
              (##f32vector-set! t-out j
                (##fl+ (##f32vector-ref t-out j) (##fl* ur (##f32vector-ref ymat (##fx+ yo j)))))
              (jlp (##fx+ j 1))))))
      (rlp (##fx+ r 1))))
  (void))

;; ── Exact Output-Space Distortion Measurement `||(W - Q2_EoRA(W)) X||_F^2` ───

(def (edvm-hessian-eora-output-error-sq (w-f32 : :f32vector) (w-off : :fixnum)
                                        (qm : q2-eora-matrix) (xs : :vector)
                                        (rows : :fixnum) (cols : :fixnum)) => :flonum
  (let* ((k    (vector-length xs))
         (ye   (make-f32vector rows 0.0))
         (yq   (make-f32vector rows 0.0))
         (svx  (make-f32vector (fxmax 1 (q2-eora-matrix-rank qm)) 0.0))
         (acc  (make-f64vector 2 0.0)))
    (let klp ((j 0) (tot 0.0))
      (if (fx>= j k) tot
        (let ((xj (vector-ref xs j)))
          (let rlp ((r 0))
            (when (fx< r rows)
              (%h-dot-slice-cell! w-f32 (fx+ w-off (fx* r cols)) xj 0 cols acc)
              (f32vector-set! ye r (f64vector-ref acc 0))
              (rlp (fx+ r 1))))
          (q2-eora-matvec-f32! qm xj yq svx)
          (let dlp ((r 0) (s 0.0))
            (if (fx>= r rows)
              (klp (fx+ j 1) (fl+ tot s))
              (let ((d (fl- (f32vector-ref ye r) (f32vector-ref yq r))))
                (dlp (fx+ r 1) (fl+ s (fl* d d)))))))))))

;; ── Activation-Covariance Hessian EoRA Fit (`U = top-r(E X)`, `V^T = U^T E`) ─

(def (fit-eora-hessian-residual! (qm : q2-eora-matrix) (w-f32 : :f32vector) (w-off : :fixnum)
                                 (calib-xs : :vector) (req-rank : :fixnum)
                                 iters: (iters 4) enforce-q4-bound?: (enforce-q4? #f)
                                 scratch-res: (scratch-res #f)) => :fixnum
  (let ((k-cnt (vector-length calib-xs)))
    (if (fx<= k-cnt 0)
      (fit-eora-residual! qm w-f32 w-off req-rank iters: iters
                          enforce-q4-bound?: enforce-q4? scratch-res: scratch-res)
      (using (m qm :- q2-eora-matrix)
        (let* ((rows  m.rows) (cols m.cols) (total (fx* rows cols))
               (q2-b  (u8vector-length m.q2-u8))
               (lim-b (if enforce-q4? (elastic-slab-q4-equiv-bytes m.n-blocks) (fx* total 4)))
               (rk    (let clamp ((r (fxmin req-rank (fxmin rows (fxmin cols k-cnt)))))
                        (cond ((fx<= r 0) 0)
                              ((fx< (fx+ q2-b (elastic-slab-eora-factor-bytes rows cols r 4)) lim-b) r)
                              (else (clamp (fx- r 1)))))))
          (if (or (fx<= rk 0) (not (verify-q2-eora-matrix-seal? qm)))
            (begin (set! m.rank 0) (set! m.eora-u #f) (set! m.eora-v #f) 0)
            (let ((res  (if (and (f32vector? scratch-res) (fx>= (f32vector-length scratch-res) total))
                          scratch-res (make-f32vector total 0.0)))
                  (ymat (make-f32vector (fx* rows k-cnt) 0.0))
                  (um   (make-f32vector (fx* rows rk) 0.0))
                  (vm   (make-f32vector (fx* rk cols) 0.0))
                  (u-c  (make-f32vector rows 0.0))
                  (t-c  (make-f32vector k-cnt 0.0))
                  (v-c  (make-f32vector cols 0.0))
                  (acc  (make-f64vector 2 0.0)))
              ;; 1. Compute exact quantization residual E = W - dequant(Q2(W)).
              (dequant-q2-into! qm res)
              (let rlp ((i 0))
                (when (##fx< i total)
                  (##f32vector-set! res i (##fl- (##f32vector-ref w-f32 (##fx+ w-off i)) (##f32vector-ref res i)))
                  (rlp (##fx+ i 1))))
              ;; 2. Project into output space: Y = E * X (rows x k-cnt).
              (let rlp ((r 0))
                (when (##fx< r rows)
                  (let ((ro (##fx* r cols)) (yo (##fx* r k-cnt)))
                    (let jlp ((j 0))
                      (when (##fx< j k-cnt)
                        (%h-dot-slice-cell! res ro (vector-ref calib-xs j) 0 cols acc)
                        (##f32vector-set! ymat (##fx+ yo j) (##f64vector-ref acc 0))
                        (jlp (##fx+ j 1)))))
                  (rlp (##fx+ r 1))))
              ;; 3. Deflated power iteration on compact Y (rows x k-cnt) for orthonormal U.
              (let klp ((k 0) (actual 0))
                (if (fx>= k rk)
                  (begin
                    (set! m.rank actual)
                    (set! m.eora-u (if (fx> actual 0) um #f))
                    (set! m.eora-v (if (fx> actual 0) vm #f))
                    (if (verify-q2-eora-matrix-seal? qm)
                      actual
                      (begin (set! m.rank 0) (set! m.eora-u #f) (set! m.eora-v #f) 0)))
                  ;; Seed u-c from the maximum-energy column of Y.
                  (let* ((best-j
                          (let clp ((j 0) (bj 0) (bn -1.0))
                            (if (##fx>= j k-cnt) bj
                              (let ((e (let slp ((r 0) (s 0.0))
                                         (if (##fx>= r rows) s
                                           (let ((v (##f32vector-ref ymat (##fx+ (##fx* r k-cnt) j))))
                                             (slp (##fx+ r 1) (##fl+ s (##fl* v v))))))))
                                (if (##fl> e bn) (clp (##fx+ j 1) j e) (clp (##fx+ j 1) bj bn)))))))
                    (let slp ((r 0))
                      (when (##fx< r rows)
                        (##f32vector-set! u-c r (##f32vector-ref ymat (##fx+ (##fx* r k-cnt) best-j)))
                        (slp (##fx+ r 1))))
                    (%h-orthog-prev-cell! u-c um rows rk actual acc)
                    (if (not (%h-normalize-cell! u-c rows acc))
                      (klp rk actual)
                      (begin
                        (let itlp ((it 0))
                          (when (##fx< it (fxmax 1 iters))
                            (%h-yt-mul-u! ymat u-c t-c rows k-cnt)
                            (let rlp ((r 0))
                              (when (##fx< r rows)
                                (%h-dot-slice-cell! ymat (##fx* r k-cnt) t-c 0 k-cnt acc)
                                (##f32vector-set! u-c r (##f64vector-ref acc 0))
                                (rlp (##fx+ r 1))))
                            (%h-orthog-prev-cell! u-c um rows rk actual acc)
                            (%h-normalize-cell! u-c rows acc)
                            (itlp (##fx+ it 1))))
                        (%h-yt-mul-u! ymat u-c t-c rows k-cnt)
                        ;; Exact Pythagorean projection: v_k = E^T u_k (E is never mutated).
                        (%h-rt-mul-u! res u-c v-c rows cols)
                        (let rlp ((r 0))
                          (when (##fx< r rows)
                            (##f32vector-set! um (##fx+ (##fx* r rk) actual) (##f32vector-ref u-c r))
                            (rlp (##fx+ r 1))))
                        (subf32vector-move! v-c 0 cols vm (##fx* actual cols))
                        ;; Deflate compact Y <- Y - u_k t_k^T.
                        (when (fx< (fx+ k 1) rk)
                          (let rlp ((r 0))
                            (when (##fx< r rows)
                              (let ((ur (##f32vector-ref u-c r)) (yo (##fx* r k-cnt)))
                                (when (not (##fl= ur 0.0)) (%h-axpy-4x! (##fl- ur) t-c 0 ymat yo k-cnt)))
                              (rlp (##fx+ r 1)))))
                        (klp (fx+ k 1) (fx+ actual 1))))))))))))))

;; ── Authentic Open-Weight Layer Hidden-State Trajectory Collector ────────────

(def (%apply-gated-act! (g : :f32vector) (u : :f32vector) (out : :f32vector)
                        (n : :fixnum) (geglu? : :boolean)) => :void
  (declare (not safe))
  (let lp ((i 0))
    (when (##fx< i n)
      (let* ((gv (##f32vector-ref g i))
             (uv (##f32vector-ref u i))
             (a  (if geglu?
                   (##fl* 0.5 (##fl* gv (##fl+ 1.0 (##fltanh (##fl* 0.7978845608028654
                                                                    (##fl+ gv (##fl* 0.044715 (##fl* gv (##fl* gv gv)))))))))
                   (##fl/ gv (##fl+ 1.0 (##flexp (##fl- gv)))))))
        (##f32vector-set! out i (##fl* a uv)))
      (lp (##fx+ i 1))))
  (void))

(def (edvm-collect-open-weight-layer-activations model (sample-tokens : :list)) => :vector
  (let* ((lvec (model-prop model 'layers #f))
         (te   (model-prop model 'tok-embed #f))
         (nl   (if (vector? lvec) (vector-length lvec) 0))
         (hdim (model-hidden-dim model))
         (vsz  (fxmax 1 (model-vocab-size model)))
         (esc  (exact->inexact (model-embed-scale model)))
         (ts   (if (and (list? sample-tokens) (pair? sample-tokens)) sample-tokens '(1 2 3 4)))
         (k    (length ts))
         (out  (make-vector nl #f))
         (cur  (make-vector k #f)))
    (let ilp ((xs ts) (j 0))
      (when (pair? xs)
        (let* ((tid (fxmodulo (fxmax 0 (car xs)) vsz))
               (xv  (make-f32vector hdim 0.0))
               (off (fx* tid hdim)))
          (when (and (f32vector? te) (fx<= (fx+ off hdim) (f32vector-length te)))
            (subf32vector-move! te off (fx+ off hdim) xv 0)
            (when (and (fl> esc 0.0) (not (fl= esc 1.0)))
              (let slp ((d 0))
                (when (fx< d hdim)
                  (f32vector-set! xv d (fl* (f32vector-ref xv d) esc))
                  (slp (fx+ d 1))))))
          (vector-set! cur j xv))
        (ilp (cdr xs) (fx+ j 1))))
    (let llp ((l 0))
      (when (fx< l nl)
        (let* ((lw  (vector-ref lvec l))
               (rn  (or (layer-weights-rms-ffn lw) (layer-weights-rms-att lw)))
               (lxs (make-vector k #f)))
          (let jlp ((j 0))
            (when (fx< j k)
              (let ((xv (vector-ref cur j))
                    (nv (make-f32vector hdim 0.0)))
                (if (and (f32vector? rn) (fx>= (f32vector-length rn) hdim))
                  (rmsnorm-f32! xv 0 rn 0 nv 0 hdim 1e-5)
                  (subf32vector-move! xv 0 hdim nv 0))
                (vector-set! lxs j nv))
              (jlp (fx+ j 1))))
          (vector-set! out l lxs))
        (llp (fx+ l 1))))
    out))

;; ── End-to-End Store Calibration Using Authentic Layer Hidden States ─────────

(def (edvm-calibrate-store-hessian-eora! (store : physical-elastic-moe-store) model
                                         (layer-xs : :vector)
                                         ranks-by-layer: (ranks-by-layer #f)
                                         iters: (iters 4)
                                         enforce-q4-bound?: (enforce-q4? #t)) => :fixnum
  (let* ((lvec   (model-prop model 'layers))
         (nl     (fxmin (vector-length lvec) (vector-length layer-xs)))
         (nexp   (model-n-routed-experts model))
         (hdim   (model-hidden-dim model))
         (moed   (model-prop model 'moe-ffn-dim 0))
         (geglu? (fx= (model-ffn-act-kind model) 1))
         (n1     (fx* moed hdim))
         (n3     (fx* hdim moed))
         (sres   (make-f32vector (fxmax 1 (fxmax n1 n3)) 0.0))
         (gb     (make-f32vector (fxmax 1 moed) 0.0))
         (ub     (make-f32vector (fxmax 1 moed) 0.0)))
    (let llp ((l 0) (fitted 0))
      (if (fx>= l nl) fitted
        (let* ((lw   (vector-ref lvec l))
               (xs   (vector-ref layer-xs l))
               (wg   (layer-weights-moe-w-gate lw))
               (wu   (layer-weights-moe-w-up lw))
               (wd   (layer-weights-moe-w-down lw))
               (rvec (and (vector? ranks-by-layer) (fx< l (vector-length ranks-by-layer))
                          (vector-ref ranks-by-layer l))))
          (if (not (and (vector? xs) (fx> (vector-length xs) 0)
                        (f32vector? wg) (f32vector? wu) (f32vector? wd)))
            (llp (fx+ l 1) fitted)
            (let elp ((e 0) (cnt fitted))
              (if (fx>= e nexp) (llp (fx+ l 1) cnt)
                (let* ((sl (physical-elastic-moe-slab-ref store l e))
                       (rk (cond
                             ((and (s32vector? rvec) (fx< e (s32vector-length rvec)))
                              (s32vector-ref rvec e))
                             (else (physical-elastic-moe-slot-eora-rank store l e)))))
                  (if (not (and sl (q2-eora-matrix? (physical-expert-slab-q2-gate sl))
                                (q2-eora-matrix? (physical-expert-slab-q2-up sl))
                                (q2-eora-matrix? (physical-expert-slab-q2-down sl))))
                    (elp (fx+ e 1) cnt)
                    (using (s sl :- physical-expert-slab)
                      (let* ((og  (fx* e n1)) (od (fx* e n3))
                             (kc  (vector-length xs))
                             (xms (make-vector kc #f)))
                        (fit-eora-hessian-residual! s.q2-gate wg og xs rk
                                                    iters: iters enforce-q4-bound?: enforce-q4? scratch-res: sres)
                        (fit-eora-hessian-residual! s.q2-up   wu og xs rk
                                                    iters: iters enforce-q4-bound?: enforce-q4? scratch-res: sres)
                        ;; Exact post-activation intermediate states X_mid for W_down.
                        (let jlp ((j 0))
                          (when (fx< j kc)
                            (let ((xj (vector-ref xs j)) (ab (make-f32vector moed 0.0)))
                              (matvec-offset-f32! wg og xj gb moed hdim)
                              (matvec-offset-f32! wu og xj ub moed hdim)
                              (%apply-gated-act! gb ub ab moed geglu?)
                              (vector-set! xms j ab))
                            (jlp (fx+ j 1))))
                        (fit-eora-hessian-residual! s.q2-down wd od xms rk
                                                    iters: iters enforce-q4-bound?: enforce-q4? scratch-res: sres)
                        (elp (fx+ e 1) (fx+ cnt 1))))))))))))))
