;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT Suite: Above-Shannon Fréchet-Coupled DFlash Horizon Activation,
;;; Cooldown & Non-MTP-Wave-Invariant Inductive MTP KV Alignment, and Zero-Byte
;;; Over-RAM Decode Wave-Union Free-Ride Mass Recovery
;;; (bound 1-to-1 with `AboveShannonFrechetHorizonMtpCoherenceAndFreerideLaw.lean`
;;; and `above_shannon_frechet_horizon_mtp_coherence_and_freeride_spec.qnt`).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/wavefront/epistemic-collapse-moe-fastpath)

(export above-shannon-frechet-horizon-mtp-coherence-and-freeride-pbt-test)

(def above-shannon-frechet-horizon-mtp-coherence-and-freeride-pbt-test
  (test-suite "Above-Shannon Fréchet Horizon, MTP Inductive Coherence & Zero-Byte Free-Ride Recovery"
    (test-case "FR-1: Unified Fréchet calibration ceiling prevents quantum-fill double boost and lifts B=8"
      (check (dflash-effective-cal-q16-cap 0.0) => 147456)
      (check (dflash-effective-cal-q16-cap 0.55) => +dflash-frechet-cal-q16-max+)
      (check (dflash-effective-cal-q16-cap 0.75) => 88474)
      ;; OOD noise floor (`p1 < 0.30`) suppresses inflation even under high `cal-q16` & Fréchet
      (let ((el-ood (dflash-calibrated-diffusion-el 2.5 0.25 8 147456 (dflash-effective-cal-q16-cap 0.75))))
        (check (fl<= (flabs (fl- el-ood 2.5)) 1e-6) => #t))
      ;; Realistic Gemma-4-26B DFlash marginals: Fréchet `emp-p = 0.75` strictly lifts `el` and unlocks wider verify width
      (let* ((bd 8)
             (htoks (make-u32vector (* bd 2) 0))
             (hmeta (make-f32vector (* bd 4) 0.0))
             (ps    '#(1.0 0.75 0.55 0.40 0.30 0.22 0.16 0.12))
             (ot0   (make-s32vector 16 0)) (op0 (make-s32vector 16 -1))
             (ot1   (make-s32vector 16 0)) (op1 (make-s32vector 16 -1))
             (tau   (lambda (B) (cond ((<= B 2) 1.25) ((<= B 4) 1.55) (else 1.70)))))
        (do ((r 0 (+ r 1))) ((>= r bd))
          (u32vector-set! htoks (* r 2) (+ 100 r))
          (u32vector-set! htoks (+ (* r 2) 1) (+ 200 r))
          (f32vector-set! hmeta (* r 4) (vector-ref ps r))
          (f32vector-set! hmeta (+ (* r 4) 1) 0.05))
        (let-values (((vn0 _br0 el0)
                      (dflash-build-entropy-tree! 42 htoks hmeta bd ot0 op0 8 2.0 25.0 tau #f #f 0.02 0.60 1.0 88474 #f #t #f 0.0))
                     ((vn1 _br1 el1)
                      (dflash-build-entropy-tree! 42 htoks hmeta bd ot1 op1 8 2.0 25.0 tau #f #f 0.02 0.60 1.0 88474 #f #t #f 0.75)))
          (check (fl> el1 el0) => #t)
          (check (fx>= vn1 vn0) => #t)
          (check (fx>= vn1 6) => #t))))

    (test-case "MTP-1: Inductive MTP non-MTP wave post-sync count preserves basePos + 1 == mainPos"
      ;; n-acc = 1 -> strictly 0 extra post-sync tokens (zero extra GPU CBs!)
      (check (mtp-non-mtp-wave-post-sync-count #t #f #t 1 10 11 1024) => 0)
      ;; n-acc >= 2 on non-MTP linear wave -> strictly n-acc - 1 catch-up tokens
      (do ((n 2 (+ n 1))) ((> n 8))
        (let* ((base0 15) (main0 16)
               (base1 (+ base0 1)) ;; after pre-wave sync-b1-pre!
               (main1 (+ main0 n))
               (post  (mtp-non-mtp-wave-post-sync-count #t #f #t n base1 main1 1024)))
          (check post => (- n 1))
          (check (+ (+ base1 post) 1) => main1)))
      ;; MTP wave itself or non-linear tree compaction -> 0 (handled by native MTP advance)
      (check (mtp-non-mtp-wave-post-sync-count #t #t #t 3 16 19 1024) => 0)
      (check (mtp-non-mtp-wave-post-sync-count #t #f #f 3 16 19 1024) => 0)
      ;; Planner postsync callback fires only for n-acc >= 2
      (let* ((pl (create-jacobi-lookahead-planner))
             (called 0) (last-n 0))
        (check (jacobi-planner-set-non-mtp-postsync-fn! pl (lambda (_v n _p) (set! called (+ called 1)) (set! last-n n))) => #t)
        (jacobi-planner-sync-non-mtp-post! pl '#s32(7) 1 10)
        (check called => 0)
        (jacobi-planner-sync-non-mtp-post! pl '#s32(7 8 9) 3 10)
        (check called => 1)
        (check last-n => 3)))

    (test-case "MTP-2: Zero-Byte Tier-1 preservation and Over-RAM decode wave-union Free-Ride recovery"
      ;; Tier-1 experts {1, 2, 3, 4} are resident; cold experts are {10, 20, 30, 40}.
      (let* ((E 64) (K 4) (B 2)
             (e2s (make-s32vector E -1)))
        (for-each (lambda (e) (s32vector-set! e2s e e)) '(1 2 3 4))
        ;; Single-row `ect-moe-b1-prune-row` MUST preserve ALL Tier-1 resident experts (0 cold DMA!)
        (let-values (((ke _kw _zw cd _ren?)
                      (ect-moe-b1-prune-row 'bounded-kl 39322 18 E K '(1 2 3 4) '(0.40 0.30 0.20 0.10) e2s)))
          (check (length ke) => 4)
          (check cd => 0))
        ;; Cross-row Free-Ride recovery on B=2:
        ;; Row 0 routes to {10 (cold, 0.50), 20 (cold, 0.20), 1 (hot, 0.20), 2 (hot, 0.10)}
        ;;   -> initial prune keeps {10, 1, 2} (admits cold 10; drops cold 20)
        ;; Row 1 routes to {3 (hot, 0.65), 10 (cold, 0.25), 4 (hot, 0.05), 30 (cold, 0.05)}
        ;;   -> initial prune kept only {3, 4} (dropped cold 10 even though Row 0 ALREADY staged cold 10!)
        ;; Free-Ride MUST recover cold 10 into Row 1 with ZERO new cold experts (cold 20 & 30 stay dropped!).
        (let* ((orig-ids (u32vector 10 20 1 2   3 10 4 30))
               (orig-ws  (f32vector 0.50 0.20 0.20 0.10   0.65 0.25 0.05 0.05))
               ;; Simulated post-prune buffers before Free-Ride
               (ids      (u32vector 10 1 2 E    3 4 E E))
               (ws       (f32vector 0.625 0.25 0.125 0.0  0.9285 0.0715 0.0 0.0)))
          (let-values (((cd rp re ren?)
                        (ect-moe-decode-wave-freeride-recover! B K E orig-ids orig-ws ids ws e2s)))
            ;; Row 0 still drops 1 (cold 20), Row 1 still drops 1 (cold 30) -> total dropped = 2 (recovered cold 10!)
            (check cd => 2)
            (check rp => 2)
            (check re => 0)
            (check ren? => #t)
            ;; Verify Row 1 now contains cold expert 10 AND does NOT contain unadmitted cold 20 or 30!
            (let ((r1 (list (u32vector-ref ids 4) (u32vector-ref ids 5) (u32vector-ref ids 6) (u32vector-ref ids 7))))
              (check (and (memv 3 r1) #t) => #t)
              (check (and (memv 10 r1) #t) => #t)
              (check (and (memv 4 r1) #t) => #t)
              (check (memv 30 r1) => #f)
              (check (memv 20 r1) => #f))))
        ;; Exact 0-ULP restoration when Row 1 is 100% covered by Tier-1 U Row-0's cold union!
        (let* ((orig-ids (u32vector 10 1 2 3   10 1 3 4))
               (orig-ws  (f32vector 0.50 0.25 0.15 0.10  0.40 0.30 0.20 0.10))
               (ids      (u32vector 10 1 2 3   1 3 4 E))
               (ws       (f32vector 0.50 0.25 0.15 0.10  0.50 0.333 0.167 0.0)))
          (let-values (((cd rp re ren?)
                        (ect-moe-decode-wave-freeride-recover! B K E orig-ids orig-ws ids ws e2s)))
            (check cd => 0)
            (check rp => 0)
            (check re => 2)
            (check ren? => #f)
            (check (fl<= (flabs (fl- (f32vector-ref ws 4) 0.40)) 1e-5) => #t)))))))
