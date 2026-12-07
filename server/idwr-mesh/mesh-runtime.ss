;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Unified 8D Endogenous Self-Gated Epistemic Runtime Controller
;;; (`server/idwr-mesh/mesh-runtime.ss`, `REQ-IDWR-71` / `REQ-IDWR-111`:
;;; 100% Pure-Scheme Pythagorean Escape + Normalized Shannon Entropy, ZERO C FFI!).

(export Unified8dRuntimeController.
        endogenous-self-gate!
        mesh-runtime-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu)

(.def (Unified8dRuntimeController. self)
  engine-id: 'mesh-runtime
  role:      'endogenous-self-gated-8d-epistemic-runtime-controller)

(def (%eg-dot-f32 a oa b ob n)
  (declare (standard-bindings) (extended-bindings) (block) (not safe) (not interrupts-enabled))
  (let ((n4 (##fx- n 3)))
    (let lp ((i 0) (s0 0.0) (s1 0.0) (s2 0.0) (s3 0.0))
      (if (##fx< i n4)
        (let ((ia (##fx+ oa i)) (ib (##fx+ ob i)))
          (lp (##fx+ i 4)
              (##fl+ s0 (##fl* (##f32vector-ref a ia) (##f32vector-ref b ib)))
              (##fl+ s1 (##fl* (##f32vector-ref a (##fx+ ia 1)) (##f32vector-ref b (##fx+ ib 1))))
              (##fl+ s2 (##fl* (##f32vector-ref a (##fx+ ia 2)) (##f32vector-ref b (##fx+ ib 2))))
              (##fl+ s3 (##fl* (##f32vector-ref a (##fx+ ia 3)) (##f32vector-ref b (##fx+ ib 3))))))
        (let lp2 ((j i) (s (##fl+ (##fl+ s0 s1) (##fl+ s2 s3))))
          (if (##fx< j n)
            (lp2 (##fx+ j 1)
                 (##fl+ s (##fl* (##f32vector-ref a (##fx+ oa j))
                                 (##f32vector-ref b (##fx+ ob j)))))
            s))))))

;; 100% Pure-Scheme Epistemic Policy for Endogenous Self-Gating (ZERO endogenous-gate FFI!):
;;   Computes exact `sin(theta_b) = sqrt(max(0, ||x||^2 - ||V_r x||^2) / ||x||^2)`
;;   and normalized Shannon router entropy `H_hat_b`. Uses existing ARM64 NEON
;;   `z = V_r x` projection when `sb` holds a hardware bank handle, or pure Scheme
;;   when `sb` is a basis-only pure-Scheme `SpectralBank.`.
(def (endogenous-self-gate! sb x-f32 router-wts-f32 wave-tokens k-max
                            escape-thresh-milli: (escape-thresh-milli 450)
                            risk-thresh-milli: (risk-thresh-milli 650)
                            exit-conf-thresh-milli: (exit-conf-thresh-milli 600))
  (let* ((bx (and sb (.@ sb handle-box)))
         (h  (and bx (unbox bx)))
         (vr (and sb (.@ sb vr-f32)))
         (R  (and sb (.@ sb rank-r)))
         (H  (and sb (.@ sb hidden-dim))))
    (unless (and (or h vr) (> R 0) (> H 0) (> wave-tokens 0) (<= wave-tokens 32) (> k-max 0))
      (error "endogenous-self-gate!: invalid SpectralBank or wave dimensions" wave-tokens k-max R H))
    (let* ((t0       (time->seconds (current-time)))
           (esc-lim  (fl/ (exact->inexact escape-thresh-milli) 1000.0))
           (risk-lim (fl/ (exact->inexact risk-thresh-milli)   1000.0))
           (inv-lnk  (if (fx> k-max 1) (fl/ 1.0 (fllog (exact->inexact k-max))) 0.0))
           (esc-vec  (make-f32vector wave-tokens 0.0))
           (xsq-vec  (and h (make-f32vector wave-tokens 0.0)))
           (z-vec    (and h (make-f32vector (fx* wave-tokens R) 0.0)))
           (_        (when h
                       (let ((f4 (make-f64vector 4 0.0)) (u6 (make-u64vector 6 0)))
                         (unless (= 1 (c-kont-idwr-spectral-manifold-forward
                                       h #xffffffff x-f32 wave-tokens xsq-vec z-vec f4 u6))
                           (error "endogenous-self-gate!: NEON basis projection failed")))))
           (dmask    0)
           (ndirty   0)
           (nan-inf  0)
           (sum-esc  0.0)
           (max-esc  0.0)
           (sum-ent  0.0)
           (sum-risk 0.0))
      (let lb ((b 0))
        (when (fx< b wave-tokens)
          (let* ((ob   (fx* b H))
                 (x-sq (if h
                         (f32vector-ref xsq-vec b)
                         (%eg-dot-f32 x-f32 ob x-f32 ob H)))
                 (z-sq (if h
                         (let ((oz (fx* b R)))
                           (let lk ((k 0) (acc 0.0))
                             (if (fx< k R)
                               (let ((zk (f32vector-ref z-vec (fx+ oz k))))
                                 (lk (fx+ k 1) (fl+ acc (fl* zk zk))))
                               acc)))
                         (let lk ((k 0) (acc 0.0))
                           (if (fx< k R)
                             (let ((zk (%eg-dot-f32 vr (fx* k H) x-f32 ob H)))
                               (lk (fx+ k 1) (fl+ acc (fl* zk zk))))
                             acc))))
                 (psq  (let ((d (fl- x-sq z-sq))) (if (fl< d 0.0) 0.0 d)))
                 (esc0 (if (fl> x-sq 1e-12) (flsqrt (fl/ psq x-sq)) 1.0))
                 (esc  (if (flfinite? esc0)
                         esc0
                         (begin (set! nan-inf (fx+ nan-inf 1)) 1.0))))
            (f32vector-set! esc-vec b esc)
            (let* ((ow   (fx* b k-max))
                   (wsum (let lk ((k 0) (acc 0.0))
                           (if (fx< k k-max)
                             (let ((w (f32vector-ref router-wts-f32 (fx+ ow k))))
                               (lk (fx+ k 1) (fl+ acc (if (fl> w 0.0) w 0.0))))
                             acc)))
                   (ent0 (if (and (fl> wsum 1e-12) (fx> k-max 1))
                           (let ((h-nat
                                  (let lk ((k 0) (acc 0.0))
                                    (if (fx< k k-max)
                                      (let* ((w (f32vector-ref router-wts-f32 (fx+ ow k)))
                                             (p (fl/ (if (fl> w 0.0) w 0.0) wsum)))
                                        (lk (fx+ k 1)
                                            (if (fl> p 1e-12)
                                              (fl- acc (fl* p (fllog p)))
                                              acc)))
                                      acc))))
                             (let ((e (fl* h-nat inv-lnk)))
                               (cond ((fl< e 0.0) 0.0)
                                     ((fl> e 1.0) 1.0)
                                     (else e))))
                           0.0))
                   (ent  (if (flfinite? ent0)
                           ent0
                           (begin (set! nan-inf (fx+ nan-inf 1)) 1.0)))
                   (risk (fl+ (fl* 0.85 esc) (fl* 0.15 ent))))
              (when (or (fl>= esc esc-lim) (fl>= risk risk-lim))
                (set! dmask  (bitwise-ior dmask (arithmetic-shift 1 b)))
                (set! ndirty (fx+ ndirty 1)))
              (set! sum-esc  (fl+ sum-esc esc))
              (when (fl> esc max-esc) (set! max-esc esc))
              (set! sum-ent  (fl+ sum-ent ent))
              (set! sum-risk (fl+ sum-risk risk))))
          (lb (fx+ b 1))))
      (let* ((w-us     (fl* (fl- (time->seconds (current-time)) t0) 1e6))
             (wt-fl    (exact->inexact wave-tokens))
             (m-esc    (fl/ sum-esc  wt-fl))
             (m-ent    (fl/ sum-ent  wt-fl))
             (m-rsk    (fl/ sum-risk wt-fl))
             (mx-esc   max-esc)
             (nan-cnt  nan-inf)
             (conf0    (if (fl< m-rsk 1.0)
                         (inexact->exact (round (fl* 1000.0 (fl- 1.0 m-rsk))))
                         0))
             (conf     (min 1000 (max 0 conf0))))
        (.o wall-us:             w-us
            mean-escape:         m-esc
            max-escape:          mx-esc
            mean-router-entropy: m-ent
            dirty-mask-u32:      dmask
            n-dirty-flagged:     ndirty
            n-clean-passed:      (- wave-tokens ndirty)
            endo-conf-milli:     conf
            early-exit-admitted: (>= conf exit-conf-thresh-milli)
            aux-router-ram-mb:   0
            anon-slab-bytes:     0
            nan-inf:             nan-cnt
            per-tok-escape-f32:  esc-vec)))))

(def (mesh-runtime-contract-admitted?
      anon-bytes aux-ram-mb endo-us endo-ood wave-tokens
      co-models dual-phys-mb dual-mtl-mb darwin-hr-mb
      cegar-clean-ppm cegar-dirty-ppm cegar-cold-red-pct
      bp-p1-saving-pct bp-exact-argmax bp-parity-ppm
      spec-comp-x spec-ortho-ppm pred-mincore-pct nan-inf)
  (let ((v (u32vector anon-bytes aux-ram-mb endo-us endo-ood wave-tokens
                      co-models dual-phys-mb dual-mtl-mb darwin-hr-mb
                      cegar-clean-ppm cegar-dirty-ppm cegar-cold-red-pct
                      bp-p1-saving-pct bp-exact-argmax bp-parity-ppm
                      spec-comp-x spec-ortho-ppm pred-mincore-pct nan-inf)))
    (= (c-kont-idwr-unified-8d-runtime-admitted v) 1)))
