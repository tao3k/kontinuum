;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT & Red-Team Verification for Lever A4 (`SC-14..SC-17`,
;;; `DflashDemandHorizonWinsorTauAndSplitKOptSafety.lean`):
;;;   - SC-14: Demand-driven `bd = 8` initial active horizon + warmup-preserving escalation
;;;   - SC-15a: Silicon-calibrated double-monotone `tau(lane, B)` priors (`SQ-2c` preserved)
;;;   - SC-15b: Winsorized `tau(B)` jitter-spike guard (bounded <= +5% drift, zero normal bias)
;;;   - SC-17: Dyadic-uniform adaptive `S in {2, 4}` Split-K selection within 1 MiB scratch

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        (only-in :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler dyadic-batch-class))

(export dflash-demand-horizon-winsor-tau-and-splitk-opt-pbt-test)

(def dflash-demand-horizon-winsor-tau-and-splitk-opt-pbt-test
  (test-suite "Lever A4 (SC-14..SC-17) Demand Horizon, Winsorized Tau, & Split-K Opt PBT"

    (test-case "SC-14: Demand-driven initial active bd=8 preserves 16-slot buffers & dual warm-prime"
      (check (dflash-initial-active-block-size 16) => 8)
      (check (dflash-initial-active-block-size 8)  => 8)
      (check (dflash-initial-active-block-size 4)  => 4)
      ;; Dual warm-prime STILL compiles both 8 and 16 when initial active is 8 and max is 16!
      (check (dflash-warm-prime-block-sizes (dflash-initial-active-block-size 16) 16) => '(8 16))
      ;; Warmup (obs < 4) preserves cur=8 (no blind 16 burn!) AND preserves cur=16 (legacy compat)
      (do ((obs 0 (+ obs 1))) ((>= obs 4))
        (check (dflash-adaptive-diffusion-block-size 16 8  4 obs 0) => 8)
        (check (dflash-adaptive-diffusion-block-size 16 16 4 obs 0) => 16))
      ;; Post-warmup: escalates 8 -> 16 strictly at sat-streak >= 3; shrinks 16 -> 8 when need <= 6
      (check (dflash-adaptive-diffusion-block-size 16 8  7 4 2) => 8)
      (check (dflash-adaptive-diffusion-block-size 16 8  7 4 3) => 16)
      (check (dflash-adaptive-diffusion-block-size 16 16 6 4 0) => 8)
      (check (dflash-adaptive-diffusion-block-size 16 16 7 4 0) => 16))

    (test-case "SC-15a: Silicon-calibrated double-monotone tau(lane, B) priors"
      (for-each
        (lambda (lane)
          (let ((t2  (dflash-init-tau-for-regime #t #t lane 2))
                (t4  (dflash-init-tau-for-regime #t #t lane 4))
                (t8  (dflash-init-tau-for-regime #t #t lane 8))
                (t16 (dflash-init-tau-for-regime #t #t lane 16)))
            (check (fl>= t2 1.40) => #t)
            (check (fl<= t2 t4)   => #t)
            (check (fl<= t4 t8)   => #t)
            (check (fl<= t8 t16)  => #t)
            (check (fl>= t16 3.40) => #t)))
        '(0 1 2))
      (for-each
        (lambda (w)
          (check (fl<= (dflash-init-tau-for-regime #t #t 0 w)
                       (dflash-init-tau-for-regime #t #t 1 w)) => #t)
          (check (fl<= (dflash-init-tau-for-regime #t #t 1 w)
                       (dflash-init-tau-for-regime #t #t 2 w)) => #t))
        '(2 4 8 16))
      ;; Preserves SQ-2c ceiling on Lane 0 B=8
      (check (fl<= (dflash-init-tau-for-regime #t #t 0 8) 1.70) => #t))

    (test-case "SC-15b: Winsorized tau(B) jitter-spike guard (red-team 106ms spike + unbiased normal)"
      ;; Normal observations are strictly unbiased
      (check (fl= (dflash-robust-tau-obs-ratio 1.64 1.90) 1.90) => #t)
      (check (fl= (dflash-robust-tau-obs-ratio 1.64 1.35) 1.35) => #t)
      (check (fl= (dflash-robust-tau-obs-ratio 2.20 3.00) 3.00) => #t)
      ;; Red-team reproduction of CODE W13 (106.54ms / 16.86ms = 6.32 on tau4 = 1.64)
      (let* ((prev 1.64)
             (obs  (dflash-robust-tau-obs-ratio prev 6.32))
             (nxt  (fl+ (fl* 0.80 prev) (fl* 0.20 obs))))
        (check (fl<= obs (fl* prev 1.2501)) => #t)
        (check (fl<= nxt (fl+ prev (fl* prev 0.0501))) => #t))
      ;; Randomized 200-trial PBT: always in [0.85, 6.0], spike drift <= +5%
      (let lp ((k 0) (s 13579))
        (when (< k 200)
          (let* ((s1   (bitwise-and (+ (* s 1103515245) 12345) #x3fffffff))
                 (prev (fl+ 1.20 (fl/ (exact->inexact (modulo s1 250)) 100.0)))
                 (s2   (bitwise-and (+ (* s1 1103515245) 12345) #x3fffffff))
                 (raw  (fl/ (exact->inexact (modulo s2 1200)) 100.0))
                 (obs  (dflash-robust-tau-obs-ratio prev raw)))
            (check (and (fl>= obs 0.85) (fl<= obs 6.0)) => #t)
            (when (fl> (flmin 6.0 raw) (fl* prev 1.85))
              (let ((ewma (fl+ (fl* 0.80 prev) (fl* 0.20 obs))))
                (check (fl<= ewma (fl+ prev (fl* prev 0.0505))) => #t)))
            (lp (+ k 1) s2)))))

    (test-case "SC-17: Dyadic-uniform adaptive S in {2,4} Split-K for lin-post-rmsnorm"
      ;; Live 26B-A4B geometry checks:
      ;; O_proj (N=2816, K=4096): S=2 at B=3..4, S=4 at B=5..16
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 4096 3) => 2)
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 4096 4) => 2)
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 4096 6) => 4)
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 4096 8) => 4)
      ;; Shared-Down (N=2816, K=2112, nk64=33): S=4 at B=3..4, S=2 at B=5..16
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 2112 3) => 4)
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 2112 4) => 4)
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 2112 5) => 2)
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 2112 8) => 2)
      ;; Out-of-bounds / unaligned rejected
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 4096 2) => 0)
      (check (q4gpu-splitk-post-rmsnorm-splits 2816 4096 17) => 0)
      (check (q4gpu-splitk-post-rmsnorm-splits 4096 4096 8) => 0)
      ;; Exhaustive dyadic-class uniformity + <= 1 MiB scratch + >= 8 K-tiles/split
      (for-each
        (lambda (NK)
          (let ((N (car NK)) (K (cdr NK)))
            (do ((b1 3 (+ b1 1))) ((> b1 16))
              (let ((s1 (q4gpu-splitk-post-rmsnorm-splits N K b1)))
                (when (> s1 0)
                  (check (or (= s1 2) (= s1 4)) => #t)
                  (check (<= (* s1 b1 N 4) 1048576) => #t)
                  (check (<= (* s1 8) (quotient K 64)) => #t))
                (do ((b2 3 (+ b2 1))) ((> b2 16))
                  (when (= (dyadic-batch-class b1) (dyadic-batch-class b2))
                    (check (q4gpu-splitk-post-rmsnorm-splits N K b1)
                           => (q4gpu-splitk-post-rmsnorm-splits N K b2))))))))
        '((2048 . 2048) (2816 . 2112) (2816 . 4096) (2816 . 8192) (3072 . 3072))))))
