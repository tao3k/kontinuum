;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for:
;;;   - Pillar C+D: Exact Fréchet-Coupled Non-Autoregressive Block-Diffusion Survival
;;;   - Pillar E: Qwen4-35B Native `blk.40` MTP Live-HTTP 3-Bug Unlock
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/FrechetCoupledSurvivalAndMtpLiveUnlockSafety.lean`
;;;   - Quint:  `dev/proofs/quint/shannon-entropy-bpat/frechet_coupled_survival_and_mtp_live_unlock_spec.qnt`

(import :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver)

(def (assert-eq! label got exp)
  (unless (equal? got exp)
    (error (string-append "[PBT-FAIL] " label ": got=" (object->string got) " exp=" (object->string exp)))))

(def (assert-true! label pred)
  (unless pred
    (error (string-append "[PBT-FAIL] " label))))

;; 1. Fréchet-Coupled Non-Autoregressive Survival Laws (Theorems 1-7)
(for-each
  (lambda (pp)
    (for-each
      (lambda (ps)
        (for-each
          (lambda (ep)
            (let ((nx (dflash-frechet-coupled-step pp ps ep)))
              (assert-true! "frechet-monotone" (<= nx (+ pp 1e-12)))
              (assert-true! "frechet-marginal" (<= nx (+ ps 1e-12)))
              (assert-true! "frechet-dominates-indep" (>= (+ nx 1e-12) (* pp ps)))))
          '(0.35 0.55 0.81 0.90)))
      '(0.0 0.15 0.43 0.66 0.81 0.95)))
  '(0.20 0.50 0.81 1.0))

;; Zero-slot collapses immediately
(assert-true! "frechet-zero" (= (dflash-frechet-coupled-step 0.85 0.0 0.90) 0.0))

;; Real EN Technical geometric marginals (`p0[r] ≈ 0.81^r`, `emp_p = 0.81`, `tau(4)=1.97`, `tau(8)=2.20`):
;; Legacy independence product (`emp-p = 0.0`) right-censors at B=4;
;; Fréchet-coupled (`emp-p = 0.81`) strictly unlocks B=8!
(let* ((bd 12)
       (ht (make-u32vector (* bd 2) 0))
       (hm (make-f32vector (* bd 4) 0.0))
       (ot1 (make-s32vector 16 0)) (op1 (make-s32vector 16 -1))
       (ot2 (make-s32vector 16 0)) (op2 (make-s32vector 16 -1))
       (sc  (create-dflash-tree-scratch 16 16))
       (tau (lambda (b) (cond ((<= b 2) 1.35) ((<= b 4) 1.97) ((<= b 8) 2.20) (else 2.85))))
       (ps  '#(1.0 0.81 0.656 0.531 0.430 0.349 0.282 0.229 0.185 0.150 0.121 0.098)))
  (do ((r 1 (+ r 1))) ((>= r bd))
    (u32vector-set! ht (* r 2) (+ 100 r))
    (u32vector-set! ht (+ (* r 2) 1) (+ 200 r))
    (f32vector-set! hm (* r 4) (vector-ref ps r))
    (f32vector-set! hm (+ (* r 4) 1) 0.05))
  (let-values (((n-leg _b1 el-leg)
                (dflash-build-entropy-tree! 42 ht hm bd ot1 op1 12 4.0 24.5 tau #t #f 0.02 0.35 1.0 65536 #f #t sc 0.0))
               ((n-frc _b2 el-frc)
                (dflash-build-entropy-tree! 42 ht hm bd ot2 op2 12 4.0 24.5 tau #t #f 0.02 0.35 1.0 65536 #f #t sc 0.81)))
    (assert-true! "legacy-trapped-le-4" (<= n-leg 4))
    (assert-true! "frechet-unlocks-b8"  (>= n-frc 8))
    (assert-true! "frechet-higher-el"   (> el-frc (+ el-leg 1.0)))))

;; Mid-block OOD slot (`p0[2] = 0.05`) strictly stops runaway over-drafting
(let* ((bd 8)
       (ht (make-u32vector (* bd 2) 0))
       (hm (make-f32vector (* bd 4) 0.0))
       (ot (make-s32vector 16 0)) (op (make-s32vector 16 -1))
       (tau (lambda (b) (cond ((<= b 2) 1.35) ((<= b 4) 1.97) (else 2.20))))
       (ps  '#(1.0 0.81 0.05 0.75 0.75 0.75 0.75 0.75)))
  (do ((r 1 (+ r 1))) ((>= r bd))
    (u32vector-set! ht (* r 2) (+ 100 r))
    (u32vector-set! ht (+ (* r 2) 1) (+ 200 r))
    (f32vector-set! hm (* r 4) (vector-ref ps r))
    (f32vector-set! hm (+ (* r 4) 1) 0.02))
  (let-values (((n-ood _b el-ood)
                (dflash-build-entropy-tree! 42 ht hm bd ot op 8 4.0 24.5 tau #t #f 0.02 0.35 1.0 65536 #f #t #f 0.81)))
    (assert-true! "ood-capped-at-b2" (<= n-ood 2))))

;; 2. Qwen4-35B Live-HTTP Native MTP 3-Bug Unlock Laws (Theorems 8-12)
(assert-eq! "mtp-wave0-aligned-admit" (jacobi-mtp-roi-admit-policy? #f #t 0) #t)
(assert-eq! "mtp-cooldown-blocks"     (jacobi-mtp-roi-admit-policy? #t #t 16) #f)
(assert-eq! "mtp-uncal-unaligned"     (jacobi-mtp-roi-admit-policy? #f #f 0) #f)
(assert-eq! "mtp-first-pso-cold"      (mtp-effective-roi-cold? #t #t #t #f) #t)
(assert-eq! "mtp-post-pso-overram"    (mtp-effective-roi-cold? #t #t #t #t) #f)
(assert-eq! "mtp-inram-cold"          (mtp-effective-roi-cold? #t #t #f #t) #t)
(assert-eq! "mtp-warm-not-cold"       (mtp-effective-roi-cold? #f #t #t #f) #f)

(displayln "[PASS] frechet-coupled-survival-and-mtp-live-unlock-pbt-test")
