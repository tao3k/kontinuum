;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Single-CB In-Place `Plan(m)` Miss-Resume Soundness
;;; (`InPlacePlanMissResumeLaw.lean` & `in_place_plan_miss_resume_spec.qnt`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
        :tao3k/kontinuum/runtime/wavefront/wavefront-residency-algebra
        :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind)

(export in-place-plan-miss-resume-pbt-test)

(def in-place-plan-miss-resume-pbt-test
  (test-suite "Single-CB In-Place Plan(m) Miss-Resume & RateDistortion POO Composition PBT"

    (test-case "RateDistortionContractMixin composes cleanly into WavefrontResidencyStratumPolicy & WavefrontResidencyAlgebra"
      (check (wavefront-residency-stratum-spec-valid? WavefrontResidencyStratumPolicy.) => #t)
      (check (.@ WavefrontResidencyStratumPolicy. require-residency-contract) => #t)
      (check (.@ WavefrontResidencyStratumPolicy. min-calm-margin-milli) => 250)
      (check (.@ WavefrontResidencyAlgebra. ultra-calm-root-floor-q16) => 32768)
      (check (.@ WavefrontResidencyAlgebra. keep-floor-min-q16) => 39322))

    (test-case "IPMR-ATK-1 & IPMR-ATK-4: single-shot guard and ring capacity bounds"
      ;; Admitted on first miss at layer mk=7 with valid planRec & need <= stageCap
      (check (split-ind-plan-resume-admissible? #t #t #f 7 -1 42 640 2 32) => #t)
      ;; IPMR-ATK-1: repeat miss on same layer mk == last-resumed strictly rejected
      (check (split-ind-plan-resume-admissible? #t #t #f 7 7 42 640 2 32) => #f)
      ;; IPMR-ATK-4: ring overflow (need > stageCap) or zero need strictly rejected
      (check (split-ind-plan-resume-admissible? #t #t #f 7 -1 42 640 33 32) => #f)
      (check (split-ind-plan-resume-admissible? #t #t #f 7 -1 42 640 0 32) => #f)
      ;; Non-compact, non-indirect, concurrent, or out-of-bounds planRec rejected
      (check (split-ind-plan-resume-admissible? #f #t #f 7 -1 42 640 2 32) => #f)
      (check (split-ind-plan-resume-admissible? #t #f #f 7 -1 42 640 2 32) => #f)
      (check (split-ind-plan-resume-admissible? #t #t #t 7 -1 42 640 2 32) => #f)
      (check (split-ind-plan-resume-admissible? #t #t #f 7 -1 1 640 2 32) => #f)
      (check (split-ind-plan-resume-admissible? #t #t #f 7 -1 640 640 2 32) => #f))

    (test-case "IPMR-ATK-5: bit-exact Plan(m) admission floor and minimal non-Tier-1 staging parity"
      (check (split-ind-plan-admit-floor #t 65536) => 65536)
      (check (split-ind-plan-admit-floor #t 52429) => 52429)
      (check (split-ind-plan-admit-floor #t 45430) => 45430)
      (check (split-ind-plan-admit-floor #f 45430) => 22715)
      (check (split-ind-plan-admit-floor #t 39322) => 39322)
      (check (split-ind-plan-admit-floor #f 39322) => 19661)
      (check (split-ind-plan-admit-floor #t 32768) => 32768)
      (check (split-ind-plan-admit-floor #t 24576) => 24576)
      (check (split-ind-plan-admit-floor #f 16384) => 8192)

      ;; B=2, K=4, E=16: Tier-1 resident = [0..3], cold = [4..15].
      ;; Row 0 (root): cold Top-1=10 (0.45), hot=1 (0.25), cold=11 (0.20), cold=12 (0.10)
      ;;   -> needs ONLY Top-1 cold=10 (res_k becomes 2 >= kmin=2, res_w becomes 0.70 >= 0.50!)
      ;; Row 1 (spec): all 4 cold [13..15, 9] -> res_k=0 -> needs ONLY Top-1 cold=13 (res_k becomes 1 >= 1!)
      (let* ((B 2) (K 4) (E 16)
             (e2s (make-s32vector E -1))
             (ids (u32vector 10 1 11 12   13 14 15 9))
             (ws  (f32vector 0.45 0.25 0.20 0.10   0.40 0.30 0.20 0.10)))
        (do ((e 0 (+ e 1))) ((>= e 4)) (s32vector-set! e2s e e))
        (let ((picked (split-ind-plan-select-non-t1 B K E 0 32768 16384 2 ids ws e2s)))
          ;; Minimal set: ONLY expert 10 (root Top-1) and expert 13 (spec Top-1)!
          (check picked => '(10 13))
          ;; After binding `picked` into e2s, EVERY row MUST pass `split-ind-plan-row-admitted?`!
          (for-each (lambda (e) (s32vector-set! e2s e 99)) picked)
          (check (split-ind-plan-select-non-t1 B K E 0 32768 16384 2 ids ws e2s) => '())))

      ;; ZeroUlpExact (fl = 65536) MUST select ALL non-Tier-1 positive experts
      (let* ((B 1) (K 4) (E 16)
             (e2s (make-s32vector E -1))
             (ids (u32vector 10 1 11 12))
             (ws  (f32vector 0.45 0.25 0.20 0.10)))
        (s32vector-set! e2s 1 0)
        (check (split-ind-plan-select-non-t1 B K E 0 65536 65536 4 ids ws e2s) => '(10 11 12))))))
