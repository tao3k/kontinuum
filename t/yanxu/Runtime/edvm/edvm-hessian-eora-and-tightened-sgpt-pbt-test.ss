;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Integration Test Suite for Activation-Covariance Hessian EoRA
;;; Calibration, Dual-Bound (`Box ∩ Centroid-Ball`) `SGPT` Attention Envelopes,
;;; Inductive Ritter Enclosing-Ball Updates, and `QK-Norm`/Softcap Open-Weight Profiling.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32)
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/manifold-block-envelope
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/forward-manifold
        :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/open-weight-leverage
        :tao3k/kontinuum/runtime/edvm/hessian-eora-calibration
        :tao3k/kontinuum/runtime/inference-engine/model-objects)

(export edvm-hessian-eora-and-tightened-sgpt-pbt-test)

(def (%lcg-next s) (bitwise-and (+ (* s 1103515245) 12345) #x7FFFFFFF))
(def (%lcg-unit s) (- (* 2.0 (/ (exact->inexact s) 2147483647.0)) 1.0))

(def (%vec-l2-dist a a-off b b-off n)
  (let lp ((i 0) (s 0.0))
    (if (fx>= i n) (flsqrt s)
      (let ((d (fl- (f32vector-ref a (fx+ a-off i)) (f32vector-ref b (fx+ b-off i)))))
        (lp (fx+ i 1) (fl+ s (fl* d d)))))))

(def edvm-hessian-eora-and-tightened-sgpt-pbt-test
  (test-suite "edvm-hessian-eora-and-tightened-sgpt-pbt"

    (test-case "EdvmScopeType remains sealed with Hessian EoRA and Dual-Bound SGPT exports"
      (let ((exps (.@ (.@ Edvm core) exports)))
        (check (element? EdvmScopeType exps) => #t)
        (check (procedure? (.@ exps fit-eora-hessian-residual!)) => #t)
        (check (procedure? (.@ exps edvm-sgpt-dual-upper-dot/cell!)) => #t)
        (check (procedure? (.@ exps edvm-calibrate-store-hessian-eora!)) => #t)))

    (test-case "Ritter enclosing ball contains all keys and dual SGPT bound strictly tightens box bound"
      (let* ((hd    64)
             (tpb   16)
             (pol   (make-edvm-manifold-policy-from-proto EdvmManifoldPolicyProto.))
             (lenvs (vector (make-hash-table)))
             (base  (make-f32vector hd 0.0))
             (keys  (make-vector tpb #f))
             (vzero (make-f32vector hd 0.0))
             (seed  42))
        (let blp ((d 0))
          (when (fx< d hd)
            (set! seed (%lcg-next seed))
            (f32vector-set! base d (fl* 1.5 (%lcg-unit seed)))
            (blp (fx+ d 1))))
        ;; Populate 16 clustered keys in block 0, head 0 with small radius around `base`.
        (let tlp ((si 0))
          (when (fx< si tpb)
            (let ((kv (make-f32vector hd 0.0)))
              (let dlp ((d 0))
                (when (fx< d hd)
                  (set! seed (%lcg-next seed))
                  (f32vector-set! kv d (fl+ (f32vector-ref base d) (fl* 0.12 (%lcg-unit seed))))
                  (dlp (fx+ d 1))))
              (vector-set! keys si kv)
              (edvm-encode-head-block-env! lenvs pol 0 0 si tpb 1 hd kv vzero 0 10000.0))
            (tlp (fx+ si 1))))
        (let* ((env  (hash-ref (vector-ref lenvs 0) 0 #f))
               (kctr (sgpt-head-block-env-k-center env))
               (krad (sgpt-head-block-env-k-radius env))
               (kmin (sgpt-head-block-env-k-min env))
               (kmax (sgpt-head-block-env-k-max env)))
          (check (sgpt-head-block-env? env) => #t)
          (check (fl> krad 0.0) => #t)
          ;; 1. Inductive Ritter containment: every key must lie within `k-radius` of `k-center`.
          (let clp ((si 0))
            (when (fx< si tpb)
              (check (fl<= (%vec-l2-dist (vector-ref keys si) 0 kctr 0 hd) (fl+ krad 1.0e-5)) => #t)
              (clp (fx+ si 1))))
          ;; 2. Dual-bound soundness & strict tightening over axis-aligned box on 16 dense queries.
          (let ((acc (make-f64vector 8 0.0))
                (strict-tight-count 0))
            (let qlp ((qi 0))
              (when (fx< qi 16)
                (let ((qv (make-f32vector hd 0.0)))
                  (let dlp ((d 0))
                    (when (fx< d hd)
                      (set! seed (%lcg-next seed))
                      (f32vector-set! qv d (%lcg-unit seed))
                      (dlp (fx+ d 1))))
                  (let* ((qn   (flsqrt (dot-f32 qv 0 qv 0 hd)))
                         (ubox (let blp ((d 0) (s 0.0))
                                 (if (fx>= d hd) s
                                   (let* ((qd (f32vector-ref qv d))
                                          (p1 (fl* qd (f32vector-ref kmin d)))
                                          (p2 (fl* qd (f32vector-ref kmax d))))
                                     (blp (fx+ d 1) (fl+ s (if (fl>= p1 p2) p1 p2))))))))
                    (f64vector-set! acc 2 qn)
                    (edvm-sgpt-dual-upper-dot/cell! qv 0 env hd acc)
                    (let ((udual (f64vector-ref acc 0)))
                      ;; Soundness against every key in the block:
                      (let klp ((si 0))
                        (when (fx< si tpb)
                          (check (fl<= (dot-f32 qv 0 (vector-ref keys si) 0 hd) (fl+ udual 1.0e-5)) => #t)
                          (klp (fx+ si 1))))
                      (when (fl< udual ubox)
                        (set! strict-tight-count (fx+ strict-tight-count 1))))))
                (qlp (fx+ qi 1))))
            (check (fx>= strict-tight-count 12) => #t)))))

    (test-case "Hessian EoRA strictly dominates unweighted SVD on calibration manifold and never expands OOD"
      (let* ((rows  64)
             (cols  64)
             (w     (make-f32vector (fx* rows cols) 0.0))
             (seed  1337))
        ;; Construct W with strong high-energy rows in cols 0..31 (captured by unweighted SVD)
        ;; and distinct structured weights in cols 32..63 where activations X concentrate.
        (let rlp ((r 0))
          (when (fx< r rows)
            (let clp ((c 0))
              (when (fx< c cols)
                (set! seed (%lcg-next seed))
                (let ((v (if (fx< c 32)
                           (fl* 3.5 (%lcg-unit seed))
                           (fl* 0.9 (fl+ (fl* 0.7 (sin (exact->inexact (fx+ r 1))))
                                         (fl* 0.3 (%lcg-unit seed)))))))
                  (f32vector-set! w (fx+ (fx* r cols) c) v))
                (clp (fx+ c 1))))
            (rlp (fx+ r 1))))
        ;; Calibration activations live in cols 32..63; OOD activations live in cols 0..31.
        (let ((calib-xs (make-vector 12 #f))
              (ood-xs   (make-vector 8 #f)))
          (let klp ((k 0))
            (when (fx< k 12)
              (let ((xv (make-f32vector cols 0.0)))
                (let clp ((c 32))
                  (when (fx< c cols)
                    (set! seed (%lcg-next seed))
                    (f32vector-set! xv c (fl* 1.5 (%lcg-unit seed)))
                    (clp (fx+ c 1))))
                (vector-set! calib-xs k xv))
              (klp (fx+ k 1))))
          (let klp ((k 0))
            (when (fx< k 8)
              (let ((xv (make-f32vector cols 0.0)))
                (let clp ((c 0))
                  (when (fx< c 32)
                    (set! seed (%lcg-next seed))
                    (f32vector-set! xv c (%lcg-unit seed))
                    (clp (fx+ c 1))))
                (vector-set! ood-xs k xv))
              (klp (fx+ k 1))))
          (let* ((q2-base (pack-matrix-q2-0-emmu w 0 rows cols))
                 (q2-unw  (pack-matrix-q2-0-emmu w 0 rows cols))
                 (q2-hess (pack-matrix-q2-0-emmu w 0 rows cols))
                 (r-unw   (fit-eora-residual! q2-unw w 0 2 iters: 4 enforce-q4-bound?: #f))
                 (r-hess  (fit-eora-hessian-residual! q2-hess w 0 calib-xs 2 iters: 4 enforce-q4-bound?: #f))
                 (e-base-cal (edvm-hessian-eora-output-error-sq w 0 q2-base calib-xs rows cols))
                 (e-unw-cal  (edvm-hessian-eora-output-error-sq w 0 q2-unw  calib-xs rows cols))
                 (e-hess-cal (edvm-hessian-eora-output-error-sq w 0 q2-hess calib-xs rows cols))
                 (e-base-ood (edvm-hessian-eora-output-error-sq w 0 q2-base ood-xs   rows cols))
                 (e-hess-ood (edvm-hessian-eora-output-error-sq w 0 q2-hess ood-xs   rows cols)))
            (check r-unw => 2)
            (check r-hess => 2)
            (check (verify-q2-eora-matrix-seal? q2-hess) => #t)
            ;; Strict calibration dominance over both Q2-only and unweighted Frobenius SVD:
            (check (fl< e-hess-cal e-unw-cal) => #t)
            (check (fl< e-hess-cal (fl* 0.80 e-base-cal)) => #t)
            ;; Universal OOD Pythagorean non-expansion: never degrades unseen orthogonal inputs!
            (check (fl<= e-hess-ood (fl+ e-base-ood 1.0e-3)) => #t)
            ;; Fail-closed rejection on tampered Q2 seal:
            (let ((tampered (pack-matrix-q2-0-emmu w 0 rows cols)))
              (u8vector-set! (q2-eora-matrix-q2-u8 tampered) 0
                             (bitwise-xor (u8vector-ref (q2-eora-matrix-q2-u8 tampered) 0) #xFF))
              (check (fit-eora-hessian-residual! tampered w 0 calib-xs 2 enforce-q4-bound?: #f) => 0))))))

    (test-case "Softcap + QK-Norm open-weight profiling prevents raw-logit overshoot and calibrates store"
      (let* ((nl 2) (hdim 64) (nh 2) (nkv 2) (nexp 4) (topk 2) (moed 64) (vsz 128) (tpb 16)
             (m   (model-create-gqa-moe nl hdim nh nkv 0 nexp topk moed 0 vsz tpb 20260702))
             (lw0 (vector-ref (model-prop m 'layers) 0)))
        ;; Amplify W_Q and W_K to simulate extreme un-softcapped raw dot products,
        ;; and enable active softcap = 3.0.
        (let ((wq (layer-weights-wq lw0)) (wk (layer-weights-wk lw0)))
          (let lp ((i 0))
            (when (fx< i (f32vector-length wq))
              (f32vector-set! wq i (fl* 8.0 (f32vector-ref wq i)))
              (lp (fx+ i 1))))
          (let lp ((i 0))
            (when (fx< i (f32vector-length wk))
              (f32vector-set! wk i (fl* 8.0 (f32vector-ref wk i)))
              (lp (fx+ i 1)))))
        (model-set-scalar-controls! m 1.0 3.0 0.0)
        (let* ((prof-cap (edvm-profile-open-weight-model m budget-avg-rank: 2 risk-lcb-mnats: 45))
               (prof-ex  (edvm-profile-open-weight-model m budget-avg-rank: 2 exact-lossless?: #t)))
          ;; Softcap = 3.0 strictly bounds empirical attention spread <= 2 * 3.0 = 6.0!
          (check (fl<= (open-weight-spectral-profile-attn-logit-spread prof-cap) 6.01) => #t)
          (check (fl< (open-weight-spectral-profile-calibrated-theta-ulp prof-cap) 10.0) => #t)
          ;; Exact-lossless still reverts fail-closed to 18.0:
          (check (fl= (open-weight-spectral-profile-calibrated-theta-ulp prof-ex) 18.0) => #t)
          ;; End-to-end store Hessian EoRA calibration:
          (let* ((dev   (make-hermetic-host-block-device-capability))
                 (bpath (string-append "/tmp/edvm-hessian-pbt-" (number->string (random-integer 1000000)) ".slab"))
                 (bank  (create-intent-moe-bank nl nexp base-core-cap: 0 cap-per-layer: nexp
                                                expert-bytes: (* 3 moed hdim 4) exact-lossless?: #f))
                 (lxs   (edvm-collect-open-weight-layer-activations m '(1 2 3 4 5 6))))
            (with-host-block-device-capability dev
              (lambda ()
                (let ((store (create-physical-elastic-moe-store
                               nl nexp hdim moed eora-rank: 2 backing-path: bpath)))
                  (try
                    (physical-elastic-moe-bind-model-weights!
                      store bank (model-prop m 'layers)
                      layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
                    (let llp ((l 0))
                      (when (fx< l nl)
                        (let elp ((e 0))
                          (when (fx< e nexp)
                            (intent-moe-hot-reload-expert! bank l e intent-id: 1 clause-id: 0 source: 'intent)
                            (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank l e))
                            (elp (fx+ e 1))))
                        (llp (fx+ l 1))))
                    (let ((n-fit (edvm-calibrate-store-hessian-eora!
                                   store m lxs
                                   ranks-by-layer: (open-weight-spectral-profile-waterfill-ranks prof-cap)
                                   enforce-q4-bound?: #f)))
                      (check n-fit => 8))
                    (finally (physical-elastic-moe-store-close! store))))))))))))
