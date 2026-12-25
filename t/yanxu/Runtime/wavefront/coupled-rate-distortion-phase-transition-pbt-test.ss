;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Coupled Rate-Distortion Phase-Transition Laws (`CRD-ATK-1..5`):
;;;   - Strictly monotone Shannon admission (`ultra-calm < calm < active < argmax < exact`)
;;;   - Monotone non-Top-1 `bkl_mass` rescue (`50% -> 57.5% -> 60%`) & decoupled `keep >= 60%`
;;;   - Tier-2 ring-aware `split-ind-plan-select-non-t1` eliminating redundant staging
;;;   - Cold-spike-immune multi-wave `OverramMtpSpeculativeRoiPolicy.` (`obs >= 2`, max-backoff = 48)
;;;   - Entropy-coupled `RateDistortionContractMixin. mtp-rollout-cap` monotonicity

(import :std/test
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder save-recur-compute-copy-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-residency-handoff handoff-victim-effective-misses)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate)

(export coupled-rate-distortion-phase-transition-pbt-test)

(def coupled-rate-distortion-phase-transition-pbt-test
  (test-suite "Coupled Rate-Distortion Phase-Transition & Multi-Component Seam PBT"
    (test-case "CRD-ATK-1/2: strictly monotone Shannon admission & non-Top-1 rescue without inversion"
      (let ((fl-uc (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #t 300))
            (fl-cm (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #t 1200))
            (fl-ac (.call SlabConvergencePolicy. admit-root-floor-q16 39322 #t 2400))
            (fl-am (.call SlabConvergencePolicy. admit-root-floor-q16 52429 #t 300))
            (fl-ex (.call SlabConvergencePolicy. admit-root-floor-q16 65536 #t 300)))
        (check fl-uc => 32768)
        (check fl-cm => 36045)
        (check fl-ac => 39322)
        (check (fx< (split-ind-plan-admit-floor #t fl-uc) (split-ind-plan-admit-floor #t fl-cm)) => #t)
        (check (fx< (split-ind-plan-admit-floor #t fl-cm) (split-ind-plan-admit-floor #t fl-ac)) => #t)
        (check (fx< (split-ind-plan-admit-floor #t fl-ac) (split-ind-plan-admit-floor #t fl-am)) => #t)
        (check (fx< (split-ind-plan-admit-floor #t fl-am) (split-ind-plan-admit-floor #t fl-ex)) => #t)
        ;; Non-Top-1 rescue (`top1-res = #f`, `res-k = 3`, `res-w = 0.56`):
        ;; admitted at ultra-calm (`55%` threshold), rejected at calm (`60%`) and active (`60%`)!
        (check (split-ind-plan-row-admitted? #t fl-uc 2 #f 3 1.0 0.56) => #t)
        (check (split-ind-plan-row-admitted? #t fl-cm 2 #f 3 1.0 0.56) => #f)
        (check (split-ind-plan-row-admitted? #t fl-ac 3 #f 3 1.0 0.56) => #f)
        ;; Antitonicity sweep across all BoundedKl strata
        (for-each
          (lambda (rw)
            (when (split-ind-plan-row-admitted? #t fl-ac 3 #t 3 1.0 rw)
              (check (split-ind-plan-row-admitted? #t fl-cm 2 #t 3 1.0 rw) => #t)
              (check (split-ind-plan-row-admitted? #t fl-uc 2 #t 3 1.0 rw) => #t)))
          '(0.30 0.38 0.46 0.51 0.62 0.85))))

    (test-case "CRD-ATK-3: Tier-2 ring-aware Plan(m) selection eliminates redundant staging"
      (let* ((B 1) (K 4) (E 16)
             (e2s    (make-s32vector E -1))
             (rlayer (s32vector 3 5 3 -1))
             (reid   (s32vector 10 11 12 -1))
             (ids    (u32vector 10 1 11 12))
             (ws     (f32vector 0.45 0.25 0.20 0.10)))
        (s32vector-set! e2s 1 0)
        ;; Without Tier-2 ring visibility, cold Top-1=10 would be selected again:
        (check (split-ind-plan-select-non-t1 B K E 0 24576 16384 2 ids ws e2s) => '(10))
        ;; With Tier-2 ring visibility at layer 3 (experts 10 & 12 already bound in ring!),
        ;; row is already admitted (`res_w = 0.45 + 0.25 + 0.10 = 0.80`) -> 0 redundant copies!
        (check (split-ind-plan-select-non-t1 B K E 0 24576 16384 2 ids ws e2s rlayer reid 3) => '())
        ;; At a different layer (layer 7), ring entries for layer 3 are NOT counted:
        (check (split-ind-plan-select-non-t1 B K E 0 24576 16384 2 ids ws e2s rlayer reid 7) => '(10))))

    (test-case "CRD-ATK-4: 1-wave oracle fast-exit stops infeasible Over-RAM MTP while preserving profitable waves"
      (check (.@ OverramMtpSpeculativeRoiPolicy. probe-waves) => 3)
      (check (.@ OverramMtpSpeculativeRoiPolicy. min-backoff) => 16)
      (check (.@ OverramMtpSpeculativeRoiPolicy. max-backoff) => 128)
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 210.0 2.0 68.0 2) => #t)
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 110.0 2.0 68.0 2) => #f)
      ;; Productive Wave-1..4 (`55ms` for 2.5 toks vs `68ms` B=1) stays active; infeasible Wave-1 (`210ms`) exits cleanly!
      (let ((g-ok (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.))
            (g-no (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g-ok #t 2 4.0 51.0 0.0 68.0 #f #t 2)
        (speculative-roi-gate-observe! g-ok #t 3 4.0 51.0 0.0 68.0 #f #t 3)
        (check (speculative-roi-gate-skip-rem g-ok) => 0)
        (speculative-roi-gate-observe! g-no #t 2 5.0 205.0 0.0 68.0 #f #t 2)
        (check (speculative-roi-gate-skip-rem g-no) => 128)))

    (test-case "CRD-ATK-5: Entropy-coupled MTP rollout cap in RateDistortionContractMixin. is monotone and bounded"
      (check (.call RateDistortionContractMixin. mtp-rollout-cap 39322 #t 300 3) => 3)
      (check (.call RateDistortionContractMixin. mtp-rollout-cap 39322 #t 1200 3) => 2)
      (check (.call RateDistortionContractMixin. mtp-rollout-cap 39322 #t 2400 3) => 1)
      (check (.call RateDistortionContractMixin. mtp-rollout-cap 39322 #f 300 3) => 1)
      (check (.call RateDistortionContractMixin. mtp-rollout-cap 39322 #t 300 2) => 2)
      (check (.call RateDistortionContractMixin. mtp-rollout-cap 65536 #t 300 3) => 1))

    (test-case "CRD-ATK-6: Cooldown-gated MTP pre/post-sync, Split-Ind zero-GPU aux decoupling & open-span snapshot elision"
      (check (.call RateDistortionContractMixin. mtp-b1-presync-admissible? #t #t) => #f)
      (check (.call RateDistortionContractMixin. mtp-b1-presync-admissible? #t #f) => #t)
      (check (.call RateDistortionContractMixin. mtp-non-mtp-postsync-admissible? #t #t 4 #f) => #f)
      (check (.call RateDistortionContractMixin. mtp-non-mtp-postsync-admissible? #t #f 2 #f) => #t)
      (check (.call RateDistortionContractMixin. mtp-cooldown-propagates-to-zero-gpu-aux? #t) => #f)
      (check (.call RateDistortionContractMixin. mtp-cooldown-propagates-to-zero-gpu-aux? #f) => #t)
      (check (.call RateDistortionContractMixin. open-span-recur-snapshot-required? #t 1) => #f)
      (check (.call RateDistortionContractMixin. open-span-recur-snapshot-required? #t 2) => #t)
      (check (.call RateDistortionContractMixin. open-span-recur-snapshot-required? #f 4) => #f))

    (test-case "CRD-ATK-7: Closed-loop Split-Ind UMA hit harvest & bounded Tier-1/Tier-2-excluding corouter lookahead"
      ;; Counterexample: blind GPU-hit (dt=0) inflates misses to decodeWaves=24; harvested (dt=1) stays 0
      (check (handoff-victim-effective-misses 0 0 24) => 24)
      (check (handoff-victim-effective-misses 1 0 24) => 0)
      (check (handoff-victim-effective-misses 1 0 200) => 0)
      ;; Bounded multi-hop corouter advise blocks Deep Over-RAM (`cold-dontneed? = #t`),
      ;; skips Tier-1, Tier-2, already-advised, and cap >= prefetch-k
      (check (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible? #t #f #f #f 0 4) => #f)
      (check (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible? #f #f #f #f 0 4) => #t)
      (check (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible? #f #t #f #f 0 4) => #f)
      (check (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible? #f #f #t #f 0 4) => #f)
      (check (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible? #f #f #f #t 0 4) => #f)
      (check (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible? #f #f #f #f 4 4) => #f)
      (check (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible? #f #f #f #f 5 4) => #f))

    (test-case "In-place Plan(m) suffix-resume dominance over serial bailout & cooldown lockout"
      (check (split-ind-in-place-resume-dominates-bailout? #t #t #f #t) => #t)
      (check (split-ind-in-place-resume-dominates-bailout? #f #t #f #t) => #f)
      (check (split-ind-in-place-resume-dominates-bailout? #t #f #f #t) => #f)
      (check (split-ind-in-place-resume-dominates-bailout? #t #t #t #t) => #f)
      (check (split-ind-in-place-resume-dominates-bailout? #t #t #f #f) => #f))

    (test-case "Zero-Blit compute save_recur_in & fused pruner recur-inputs-saved closure"
      (check (save-recur-compute-copy-admissible? 32768 #t) => #t)
      (check (save-recur-compute-copy-admissible? 256 #t) => #t)
      (check (save-recur-compute-copy-admissible? 12 #t) => #f)
      (check (save-recur-compute-copy-admissible? 0 #t) => #f)
      (check (save-recur-compute-copy-admissible? 32768 #f) => #f)
      (check (split-ind-mark-recur-saved-flag #t 420 420 #f) => 1)
      (check (split-ind-mark-recur-saved-flag #t 419 420 #f) => 0)
      (check (split-ind-mark-recur-saved-flag #t 419 420 #t) => 1)
      (check (split-ind-mark-recur-saved-flag #t 418 420 #t) => 0)
      (check (split-ind-mark-recur-saved-flag #f 419 420 #t) => 0))))
